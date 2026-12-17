param(
    [switch]$AutoEnable
)

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
if (!('MihomoTrayDisplay' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class MihomoTrayDisplay {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("dwmapi.dll")]
    public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
}
'@
}
[void][MihomoTrayDisplay]::SetProcessDPIAware()
[Windows.Forms.Application]::EnableVisualStyles()
[Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false)

$appearanceKey = 'HKCU:\Software\MihomoKillSwitch\Appearance'
$languageChoices = @('system', 'zh-CN', 'en-US')
$installedFonts = [Drawing.Text.InstalledFontCollection]::new()
try {
    $fontNames = foreach ($fontFamily in $installedFonts.Families) {
        try { $fontFamily.Name } finally { $fontFamily.Dispose() }
    }
    $fontChoices = @('system') + @($fontNames | Where-Object { $_ -and $_ -ne 'system' } | Sort-Object -Unique)
} finally {
    $installedFonts.Dispose()
}
$fontSizes = @(9, 10, 11)
$appearance = @{ Language = 'system'; Font = 'system'; Size = 10 }
try {
    $savedAppearance = (Get-ItemPropertyValue -LiteralPath $appearanceKey -Name 'Preferences' -ErrorAction Stop) | ConvertFrom-Json
    if ($savedAppearance.Language -in $languageChoices) { $appearance.Language = $savedAppearance.Language }
    $installedName = $fontChoices | Where-Object { $_ -eq $savedAppearance.Font } | Select-Object -First 1
    if ($installedName) { $appearance.Font = $installedName }
    if ($savedAppearance.Size -in $fontSizes) { $appearance.Size = [int]$savedAppearance.Size }
} catch { }
$systemIsZh = [Globalization.CultureInfo]::CurrentUICulture.Name.StartsWith('zh', [StringComparison]::OrdinalIgnoreCase)
$script:IsZh = $appearance.Language -eq 'zh-CN' -or ($appearance.Language -eq 'system' -and $systemIsZh)
function T([string]$zh, [string]$en) { if ($script:IsZh) { return $zh } else { return $en } }

function Format-TrayUpstream([string]$summary) {
    if ($script:IsZh) {
        if ($summary -match '^Locked (\d+) host\(s\) -> (\d+) IPv4 / (\d+) IPv6 \(IPs not logged\)$') {
            return "已锁定 $($Matches[1]) 个主机 → $($Matches[2]) 个 IPv4 / $($Matches[3]) 个 IPv6（不记录 IP）"
        }
        if ($summary -eq 'Unpinned (all proxy core destinations allowed)') {
            return '未锁定（允许代理核心访问任意目标）'
        }
    }
    return $summary
}

function New-AppearanceFont([string]$family, [single]$size, [bool]$useChinese, [Drawing.FontStyle]$style = 'Regular') {
    if ($family -eq 'system') { $family = if ($useChinese) { 'Microsoft YaHei UI' } else { 'Segoe UI' } }
    try {
        $typeface = [Drawing.FontFamily]::new($family)
        try {
            foreach ($candidate in @($style, [Drawing.FontStyle]::Regular, [Drawing.FontStyle]::Bold, [Drawing.FontStyle]::Italic, 'Bold, Italic')) {
                if ($typeface.IsStyleAvailable([Drawing.FontStyle]$candidate)) {
                    return [Drawing.Font]::new($family, $size, [Drawing.FontStyle]$candidate)
                }
            }
        } finally { $typeface.Dispose() }
    } catch [System.ArgumentException] { }
    return [Drawing.Font]::new([Drawing.SystemFonts]::MessageBoxFont.FontFamily.Name, $size)
}
$savedSettings = Get-KillSwitchSettings
$state = @{
    Session               = $null
    Exiting               = $false
    ActiveSettings        = $null
    TunIfIndex            = [uint32]0
    TunChanged            = $false
    UpstreamFingerprint   = ''
    ControllerDrift       = $false
    ControllerDriftReason = ''
    ControllerCheckTick   = 0
    SessionGeneration     = 0
    ModeProtection        = $null
    ClientMode            = $null
    ModeUnavailable       = $false
    CoreCompatibility     = 'Unavailable'
    CoreRecoveryHold      = $false
    MaintenanceAttempted  = $false
    RefreshCore           = $false
    CorePromptOpen        = $false
    PreparedActivation    = $null
    ActivationHold        = $null
    Standby               = $false
    ModeTransitionHold    = $null
    LastResult            = (T '尚无操作记录' 'No actions yet')
    UpstreamSummary       = (T '点击开启或校验时解析当前固定节点' 'Resolved when protection is enabled or validated')
    AuditSummary          = (Get-SublayerAuditSummary -Chinese:$script:IsZh).Summary
}

$appName = 'Clash Kill Switch'
$appVersion = '1.5.4'
$clientLabel = if ($MihomoConfig) {
    T '通用 Mihomo 配置' 'Custom Mihomo Config'
} elseif (Test-Path -LiteralPath (Join-Path $env:APPDATA 'mihomo-party')) {
    if (Test-Path -LiteralPath (Join-Path $env:APPDATA 'io.github.clash-verge-rev.clash-verge-rev')) { 'Clash Verge Rev' } else { 'Mihomo Party' }
} elseif (Test-Path -LiteralPath (Join-Path $env:APPDATA 'FlClash')) {
    'FlClash'
} elseif (Test-Path -LiteralPath (Join-Path $env:APPDATA 'clash-nyanpasu')) {
    'Clash Nyanpasu'
} else {
    'Clash Verge Rev / Mihomo'
}
$winBg = [Drawing.Color]::FromArgb(243, 243, 243)
$cardBg = [Drawing.Color]::White
$cardBorder = [Drawing.Color]::FromArgb(226, 226, 226)
$btnBorder = [Drawing.Color]::FromArgb(209, 209, 209)
$btnHover = [Drawing.Color]::FromArgb(245, 245, 245)
$accentBlue = [Drawing.Color]::FromArgb(0, 103, 192)
$accentHover = [Drawing.Color]::FromArgb(0, 90, 168)
$textPrimary = [Drawing.Color]::FromArgb(26, 26, 26)
$textMuted = [Drawing.Color]::FromArgb(95, 95, 95)
$okGreen = [Drawing.Color]::FromArgb(15, 123, 15)
$warnAmber = [Drawing.Color]::FromArgb(157, 93, 0)
$errRed = [Drawing.Color]::FromArgb(196, 43, 28)
$idleSlate = [Drawing.Color]::FromArgb(138, 138, 138)

function Set-CardChrome([Windows.Forms.Panel]$panel) {
    $panel.BackColor = $cardBg
    $panel.Add_Paint({
        param($s, $e)
        $pen = [Drawing.Pen]::new($cardBorder, 1)
        try { $e.Graphics.DrawRectangle($pen, 0, 0, $s.Width - 1, $s.Height - 1) }
        finally { $pen.Dispose() }
    })
}

function Set-SecondaryButtonStyle([Windows.Forms.ButtonBase]$btn) {
    $btn.FlatStyle = 'Flat'
    $btn.UseVisualStyleBackColor = $false
    $btn.BackColor = $cardBg
    $btn.ForeColor = $textPrimary
    $btn.FlatAppearance.BorderSize = 1
    $btn.FlatAppearance.BorderColor = $btnBorder
    $btn.FlatAppearance.MouseOverBackColor = $btnHover
    $btn.FlatAppearance.MouseDownBackColor = [Drawing.Color]::FromArgb(235, 235, 235)
    $btn.Cursor = [Windows.Forms.Cursors]::Hand
}

$form = [Windows.Forms.Form]::new()
$form.Text = $appName
$form.ClientSize = [Drawing.Size]::new(620, 526)
$form.BackColor = $winBg
$form.ForeColor = $textPrimary
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.ShowInTaskbar = $false
$form.KeyPreview = $true
$uiFont = New-AppearanceFont $appearance.Font $appearance.Size $script:IsZh
$form.Font = $uiFont
$form.SuspendLayout()
$form.AutoScaleMode = 'None'
$form.AccessibleName = $appName
$secondaryFontSize = [Math]::Max(9, $appearance.Size - 1)
$detailsTip = [Windows.Forms.ToolTip]::new()
# Do not cover confirmation or recovery dialogs with an old status hint.
$form.Add_Deactivate({ $detailsTip.Active = $false })
$form.Add_Activated({ $detailsTip.Active = $true })
$appIconPath = Join-Path $PSScriptRoot 'MihomoGuard.ico'
$appIcon = if (Test-Path -LiteralPath $appIconPath -PathType Leaf) {
    [Drawing.Icon]::new($appIconPath)
}
$form.Icon = if ($appIcon) { $appIcon } else { [Drawing.SystemIcons]::Shield }

$form.Add_HandleCreated({
    try {
        $pref = 2 # DWMWCP_ROUND
        [void][MihomoTrayDisplay]::DwmSetWindowAttribute($form.Handle, 33, [ref]$pref, 4)
    } catch { }
})

$headerPanel = [Windows.Forms.Panel]::new()
$headerPanel.BackColor = $cardBg
$headerPanel.SetBounds(0, 0, 620, 72)
$headerPanel.Add_Paint({
    param($s, $e)
    $pen = [Drawing.Pen]::new($cardBorder, 1)
    try { $e.Graphics.DrawLine($pen, 0, $s.Height - 1, $s.Width, $s.Height - 1) }
    finally { $pen.Dispose() }
})
$form.Controls.Add($headerPanel)

function New-ShieldHeaderBitmap {
    $bmp = [Drawing.Bitmap]::new(72, 72)
    $g = [Drawing.Graphics]::FromImage($bmp)
    try {
        $g.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $g.Clear([Drawing.Color]::Transparent)
        $shieldPts = [Drawing.PointF[]]@(
            [Drawing.PointF]::new(36, 6),
            [Drawing.PointF]::new(62, 16),
            [Drawing.PointF]::new(60, 38),
            [Drawing.PointF]::new(36, 65),
            [Drawing.PointF]::new(12, 38),
            [Drawing.PointF]::new(10, 16)
        )
        $path = [Drawing.Drawing2D.GraphicsPath]::new()
        $path.AddPolygon($shieldPts)
        $brush = [Drawing.SolidBrush]::new($accentBlue)
        $g.FillPath($brush, $path)
        $pen = [Drawing.Pen]::new([Drawing.Color]::White, 5.5)
        $pen.StartCap = [Drawing.Drawing2D.LineCap]::Round
        $pen.EndCap = [Drawing.Drawing2D.LineCap]::Round
        $pen.LineJoin = [Drawing.Drawing2D.LineJoin]::Round
        $g.DrawLines($pen, [Drawing.PointF[]]@(
            [Drawing.PointF]::new(24, 36),
            [Drawing.PointF]::new(33, 45),
            [Drawing.PointF]::new(49, 27)
        ))
        $pen.Dispose(); $brush.Dispose(); $path.Dispose()
    } finally { $g.Dispose() }
    return $bmp
}

$headerIconBmp = New-ShieldHeaderBitmap
$headerIconBox = [Windows.Forms.PictureBox]::new()
$headerIconBox.SetBounds(20, 18, 36, 36)
$headerIconBox.SizeMode = 'Zoom'
$headerIconBox.Image = $headerIconBmp
$headerPanel.Controls.Add($headerIconBox)

$titleLabel = [Windows.Forms.Label]::new()
$titleLabel.Text = $appName
$titleLabel.ForeColor = $textPrimary
$titleLabel.Font = (New-AppearanceFont $appearance.Font 14.5 $script:IsZh 'Bold')
$titleLabel.SetBounds(66, 13, 390, 27)
$headerPanel.Controls.Add($titleLabel)

$clientInfoLabel = [Windows.Forms.Label]::new()
$clientInfoLabel.Text = "$clientLabel · TUN $TunAlias"
$clientInfoLabel.AutoEllipsis = $true
$clientInfoLabel.ForeColor = $textMuted
$clientInfoLabel.Font = (New-AppearanceFont $appearance.Font $secondaryFontSize $script:IsZh)
$clientInfoLabel.SetBounds(67, 42, 420, 19)
$headerPanel.Controls.Add($clientInfoLabel)

$versionLabel = [Windows.Forms.Label]::new()
$versionLabel.Text = "v$appVersion"
$versionLabel.ForeColor = $textMuted
$versionLabel.BackColor = [Drawing.Color]::FromArgb(240, 240, 240)
$versionLabel.Font = (New-AppearanceFont $appearance.Font $secondaryFontSize $script:IsZh)
$versionLabel.TextAlign = 'MiddleCenter'
$versionLabel.SetBounds(510, 24, 88, 22)
$headerPanel.Controls.Add($versionLabel)

$tabs = [Windows.Forms.TabControl]::new()
$tabs.Padding = [Drawing.Point]::new(12, 4)
$tabs.SetBounds(20, 86, 580, 394)
$homePage = [Windows.Forms.TabPage]::new((T '保护' 'Protection'))
$optionsPage = [Windows.Forms.TabPage]::new((T '防护选项' 'Options'))
$diagnosticsPage = [Windows.Forms.TabPage]::new((T '诊断' 'Diagnostics'))
$appearancePage = [Windows.Forms.TabPage]::new((T '界面设置' 'Appearance'))
$appProtectionPage = [Windows.Forms.TabPage]::new((T '应用保护' 'App Protection'))
foreach ($page in @($homePage, $optionsPage, $appProtectionPage, $diagnosticsPage, $appearancePage)) {
    $page.BackColor = $winBg
    $tabs.TabPages.Add($page)
}
$form.Controls.Add($tabs)

$networkPage = [Windows.Forms.Panel]::new()
$networkPage.Dock = 'Fill'
$homePage.Controls.Add($networkPage)
$statusGroup = [Windows.Forms.Panel]::new()
$statusGroup.SetBounds(14, 14, 544, 218)
Set-CardChrome $statusGroup
$networkPage.Controls.Add($statusGroup)

$statusAccentBar = [Windows.Forms.Panel]::new()
$statusAccentBar.SetBounds(0, 0, 5, 218)
$statusAccentBar.BackColor = $idleSlate
$statusGroup.Controls.Add($statusAccentBar)

$statusCaption = [Windows.Forms.Label]::new()
$statusCaption.Text = T '当前防护状态' 'Protection Status'
$statusCaption.ForeColor = $textMuted
$statusCaption.Font = (New-AppearanceFont $appearance.Font $secondaryFontSize $script:IsZh)
$statusCaption.TextAlign = 'MiddleLeft'
$statusCaption.SetBounds(20, 13, 200, 24)
$statusGroup.Controls.Add($statusCaption)

# Only read-back from the service may change the check mark.
$residentSwitch = [Windows.Forms.CheckBox]::new()
$residentSwitch.SetBounds(201, 305, 170, 38)
$residentSwitch.AutoCheck = $false
$residentSwitch.ThreeState = $true
$residentSwitch.Appearance = 'Button'
$residentSwitch.TextAlign = 'MiddleCenter'
Set-SecondaryButtonStyle $residentSwitch
$residentSwitch.FlatAppearance.CheckedBackColor = [Drawing.Color]::FromArgb(222, 239, 255)
$residentSwitch.Cursor = [Windows.Forms.Cursors]::Hand
$residentSwitch.Text = T '常驻严格保护' 'Always-on strict protection'
$residentSwitch.AccessibleName = $residentSwitch.Text
$residentSwitch.CheckState = 'Indeterminate'
$residentSwitch.Enabled = $false
$networkPage.Controls.Add($residentSwitch)
$residentHelp = [Windows.Forms.LinkLabel]::new()
$residentHelp.Font = $statusCaption.Font
$residentHelp.SetBounds(278, 13, 246, 24)
$residentHelp.TextAlign = 'MiddleRight'
$residentHelp.Text = T '常驻保护说明' 'Always-on protection details'
$residentHelp.LinkColor = $accentBlue
$residentHelp.AccessibleName = T '常驻严格保护使用说明' 'Always-on protection details'
$statusGroup.Controls.Add($residentHelp)
$residentChinese = @"
默认关闭。启用后，开机即限制外网，退出托盘或关闭全局保护会进入断网待命。重启后仍然生效。

请在本机操作。首次启用前先停止敏感传输。等待阻断确认后，把 Clash 切到 Global、打开 TUN，再开启全局保护。需锁定上游 IP、启用包层锁定并关闭局域网直连。节点域名可能需要缓存或手动指定 IP。

待命时远程连接也会断开。常驻期间无法选择规则保护。如需恢复，请再次点击下方的常驻按钮并确认关闭。托盘不可用时，可从开始菜单运行「解除常驻严格保护」，或以管理员身份运行安装包并附加 --emergency-release-resident。其他保护仍需分别关闭。
"@
$residentEnglish = @"
Off by default. Blocks external traffic at boot and while Global protection is off. Exiting the tray or restarting Windows keeps the block.

Use locally. Stop sensitive transfers before first activation. After the block is confirmed, select Global in Clash, start TUN and enable Global protection. Pin the upstream IP, enable packet locking and turn off LAN bypass. Use cached or explicit node IPs.

Standby disconnects remote access. Rule protection is unavailable while this is on. To recover, press the always-on button again or use Release Resident Strict Protection in Start. You can also run Setup as administrator with --emergency-release-resident. Other protections remain separate.
"@
$residentDescription = T $residentChinese $residentEnglish
$residentHelp.Add_LinkClicked({
    [void][Windows.Forms.MessageBox]::Show($form,$residentDescription,$residentSwitch.Text,'OK','Information')
})

$statusLabel = [Windows.Forms.Label]::new()
$statusLabel.Font = (New-AppearanceFont $appearance.Font 13.5 $script:IsZh 'Bold')
$statusLabel.SetBounds(18, 43, 508, 30)
$statusGroup.Controls.Add($statusLabel)

$statusHint = [Windows.Forms.Label]::new()
$statusHint.ForeColor = $textMuted
$statusHint.SetBounds(20, 79, 504, 64)
$statusGroup.Controls.Add($statusHint)

$statusDivider = [Windows.Forms.Panel]::new()
$statusDivider.BackColor = $cardBorder
$statusDivider.SetBounds(20, 146, 504, 1)
$statusGroup.Controls.Add($statusDivider)

$upstreamLabel = [Windows.Forms.Label]::new()
$upstreamLabel.ForeColor = $textPrimary
$upstreamLabel.TextAlign = 'MiddleLeft'
$upstreamLabel.SetBounds(20, 151, 504, 62)
$statusGroup.Controls.Add($upstreamLabel)

$toggleBtn = [Windows.Forms.Button]::new()
$toggleBtn.Font = (New-AppearanceFont $appearance.Font $appearance.Size $script:IsZh 'Bold')
$toggleBtn.Cursor = [Windows.Forms.Cursors]::Hand
$toggleBtn.SetBounds(14, 250, 170, 38)
$networkPage.Controls.Add($toggleBtn)
$applyBtn = [Windows.Forms.Button]::new()
Set-SecondaryButtonStyle $applyBtn
$applyBtn.SetBounds(201, 250, 170, 38)
$networkPage.Controls.Add($applyBtn)
$hideBtn = [Windows.Forms.Button]::new()
$hideBtn.Text = T '收起到托盘' 'Hide to Tray'
Set-SecondaryButtonStyle $hideBtn
$hideBtn.SetBounds(388, 250, 170, 38)
$hideBtn.Add_Click({ $form.Hide() })
$networkPage.Controls.Add($hideBtn)

$managedModeInstalled = Test-Path -LiteralPath (Join-Path $PSScriptRoot 'managed-core.sha256') -PathType Leaf
$modeBtn = [Windows.Forms.Button]::new()
Set-SecondaryButtonStyle $modeBtn
$modeBtn.ForeColor = $accentBlue
$modeBtn.FlatAppearance.BorderColor = [Drawing.Color]::FromArgb(160, 198, 232)
$modeBtn.FlatAppearance.MouseOverBackColor = [Drawing.Color]::FromArgb(235, 245, 255)
$modeBtn.SetBounds(14, 305, 170, 38)
$modeBtn.Visible = $managedModeInstalled
$networkPage.Controls.Add($modeBtn)
$retryModeBtn = [Windows.Forms.Button]::new()
$retryModeBtn.Text = T '重试全局保护' 'Retry Global'
Set-SecondaryButtonStyle $retryModeBtn
$retryModeBtn.SetBounds(20, 163, 170, 38)
$retryModeBtn.Visible = $false
$statusGroup.Controls.Add($retryModeBtn)

# Use the scaled top row for alignment, even after changing the preference at runtime.
function Set-ProtectionRow([bool]$showCompanion) {
    $gap = $applyBtn.Left - $toggleBtn.Right
    $width = if ($showCompanion) { $toggleBtn.Width } else { [int](($hideBtn.Right - $toggleBtn.Left - $gap) / 2) }
    $modeBtn.Width = $width
    $residentSwitch.Left = $modeBtn.Right + $gap
    $residentSwitch.Width = if ($showCompanion) { $applyBtn.Width } else { $hideBtn.Right - $residentSwitch.Left }
}
$optsGroup = [Windows.Forms.Panel]::new()
$optsGroup.BackColor = $winBg
$optsGroup.SetBounds(12, 10, 548, 352)
$optionsPage.Controls.Add($optsGroup)

$coreOptsCard = [Windows.Forms.Panel]::new()
$coreOptsCard.SetBounds(2, 4, 542, 232)
Set-CardChrome $coreOptsCard
$optsGroup.Controls.Add($coreOptsCard)
$coreSwitchBtn = [Windows.Forms.Button]::new()
$coreSwitchBtn.Text = T '一键启用配套核心' 'Enable Managed Core'
Set-SecondaryButtonStyle $coreSwitchBtn
$coreSwitchBtn.SetBounds(340, 6, 190, 28)
$coreOptsCard.Controls.Add($coreSwitchBtn)

$coreOptsTitle = [Windows.Forms.Label]::new()
$coreOptsTitle.Text = T '核心防护规则' 'Core protection'
$coreOptsTitle.Font = (New-AppearanceFont $appearance.Font 9 $script:IsZh 'Bold')
$coreOptsTitle.ForeColor = $textPrimary
$coreOptsTitle.SetBounds(14, 10, 128, 20)
$coreOptsCard.Controls.Add($coreOptsTitle)

$chkAutoMaintainCore = [Windows.Forms.CheckBox]::new()
$chkAutoMaintainCore.Text = T '自动维护配套核心' 'Auto-maintain core'
$chkAutoMaintainCore.AutoCheck = $false
$chkAutoMaintainCore.Checked = [bool]$savedSettings.AutoMaintainCore
$script:allowCoreUpdates = [bool]$savedSettings.AllowCoreUpdates
if ($chkAutoMaintainCore.Checked -and !$script:allowCoreUpdates) {
    $chkAutoMaintainCore.Text = T '自动维护（仅同版）' 'Maintain same build'
}
$chkAutoMaintainCore.SetBounds(146, 7, 190, 26)
$detailsTip.SetToolTip($chkAutoMaintainCore, (T '经常使用规则保护时建议开启。点击可授权下载已签名的跨版本更新。仅在保护空闲时切换，会短时断网并重启 Clash Verge。' 'For frequent Rule use. Click to authorize signed updates. Switching when idle interrupts networking and restarts Clash Verge.'))
$coreOptsCard.Controls.Add($chkAutoMaintainCore)

$chkPinUpstream = [Windows.Forms.CheckBox]::new()
$chkPinUpstream.Text = T '限制代理只连接已识别的上游 IP（严格模式，要求 GLOBAL 固定节点）' 'Pin proxy to resolved upstream IPs (Strict: GLOBAL fixed node)'
$chkPinUpstream.Checked = [bool]$savedSettings.PinUpstreamIps
$chkPinUpstream.SetBounds(14, 34, 518, 22)
$detailsTip.SetToolTip($chkPinUpstream, $chkPinUpstream.Text)
$coreOptsCard.Controls.Add($chkPinUpstream)

$chkPacketLayer = [Windows.Forms.CheckBox]::new()
$chkPacketLayer.Text = T '启用传输层和 IP 包层拦截' 'Enable transport and IP packet layer blocking'
$chkPacketLayer.Checked = ([bool]$savedSettings.PacketLayerLock -and $chkPinUpstream.Checked)
$chkPacketLayer.SetBounds(14, 60, 518, 22)
$coreOptsCard.Controls.Add($chkPacketLayer)

$packetHint = [Windows.Forms.Label]::new()
$packetHint.ForeColor = $textMuted
$packetHint.Font = (New-AppearanceFont $appearance.Font $secondaryFontSize $script:IsZh)
$packetHint.Text = T '传输层和 IP 包层拦截需要锁定上游 IP。' 'Transport & IP packet blocking requires upstream IP pinning.'
$packetHint.SetBounds(34, 84, 496, 38)
$coreOptsCard.Controls.Add($packetHint)

$chkBlockIpv6 = [Windows.Forms.CheckBox]::new()
$chkBlockIpv6.Text = T '阻止物理网卡公网 IPv6 和局域网 DNS 直连（固定）' 'Block physical public IPv6 and direct LAN DNS (required)'
$chkBlockIpv6.Checked = $true
$chkBlockIpv6.Enabled = $false
$chkBlockIpv6.SetBounds(14, 126, 518, 22)
$coreOptsCard.Controls.Add($chkBlockIpv6)

$chkAllowLan = [Windows.Forms.CheckBox]::new()
$chkAllowLan.Text = T '允许局域网直连（仍拦截 53 端口 DNS）' 'Allow LAN direct traffic (still blocks DNS port 53)'
$chkAllowLan.Checked = [bool]$savedSettings.AllowLan
$chkAllowLan.SetBounds(14, 152, 518, 22)
$coreOptsCard.Controls.Add($chkAllowLan)

$extraLabel = [Windows.Forms.Label]::new()
$extraLabel.Text = T '额外放行 IP / CIDR（可选，用逗号或空格分隔）' 'Extra allowed IPs / CIDRs (optional, comma or space separated)'
$extraLabel.ForeColor = $textMuted
$extraLabel.Font = (New-AppearanceFont $appearance.Font $secondaryFontSize $script:IsZh)
$extraLabel.SetBounds(14, 178, 514, 21)
$coreOptsCard.Controls.Add($extraLabel)

$extraBox = [Windows.Forms.TextBox]::new()
$extraBox.Text = ($savedSettings.ExtraAllowedIps -join ', ')
$extraBox.BorderStyle = 'FixedSingle'
$extraBox.SetBounds(14, 199, 514, 24)
$extraBox.AccessibleName = T '额外放行 IP 或 CIDR' 'Extra allowed IPs or CIDRs'
$coreOptsCard.Controls.Add($extraBox)

$autoStartTaskName = 'ClashKillSwitch-AutoStart'
$existingAutoTask = Get-ScheduledTask -TaskName $autoStartTaskName -ErrorAction SilentlyContinue
$initAutoStart = ($null -ne $existingAutoTask)
$initAutoEnable = ($initAutoStart -and ($existingAutoTask.Actions[0].Arguments -match '(?i)-AutoEnable\b'))

$startupCard = [Windows.Forms.Panel]::new()
$startupCard.SetBounds(2, 242, 542, 74)
Set-CardChrome $startupCard
$optsGroup.Controls.Add($startupCard)

$chkAutoStart = [Windows.Forms.CheckBox]::new()
$chkAutoStart.Text = T '登录 Windows 时自动启动托盘（高权限计划任务）' 'Auto-start tray at sign-in (elevated task)'
$chkAutoStart.Checked = $initAutoStart
$chkAutoStart.SetBounds(14, 12, 518, 22)
$startupCard.Controls.Add($chkAutoStart)

$chkAutoEnableOnStart = [Windows.Forms.CheckBox]::new()
$chkAutoEnableOnStart.Text = T '启动托盘后自动开启保护（严格模式失败时将保持断网）' 'Auto-enable on launch (strict failures keep traffic blocked)'
$chkAutoEnableOnStart.Checked = $initAutoEnable
$chkAutoEnableOnStart.Enabled = $initAutoStart
$chkAutoEnableOnStart.SetBounds(34, 40, 498, 22)
$startupCard.Controls.Add($chkAutoEnableOnStart)

$optionsApplyBtn = [Windows.Forms.Button]::new()
$optionsApplyBtn.Text = T '应用更改' 'Apply Changes'
Set-SecondaryButtonStyle $optionsApplyBtn
$optionsApplyBtn.SetBounds(382, 322, 162, 30)
$optsGroup.Controls.Add($optionsApplyBtn)

$appearanceCard = [Windows.Forms.Panel]::new()
$appearanceCard.SetBounds(14, 14, 544, 296)
Set-CardChrome $appearanceCard
$appearancePage.Controls.Add($appearanceCard)

$appearanceLabels = @(
    (T '界面语言' 'Display language'),
    (T '界面字体' 'Interface font'),
    (T '字号' 'Font size')
)
$appearanceSelectors = @()
for ($index = 0; $index -lt $appearanceLabels.Count; $index++) {
    $y = 18 + 43 * $index
    $label = [Windows.Forms.Label]::new()
    $label.Text = $appearanceLabels[$index]
    $label.SetBounds(18, ($y + 2), 175, 26)
    $appearanceCard.Controls.Add($label)
    $selector = [Windows.Forms.ComboBox]::new()
    $selector.AccessibleName = $label.Text
    $selector.DropDownStyle = 'DropDownList'
    $selector.SetBounds(200, $y, 320, 28)
    $appearanceCard.Controls.Add($selector)
    $appearanceSelectors += $selector
}
$languageSelector, $fontSelector, $sizeSelector = $appearanceSelectors
$languageSelector.Items.AddRange([object[]]@((T '跟随系统' 'System default'), '简体中文', 'English'))
$fontSelector.Items.AddRange([object[]](@((T '自动推荐' 'Recommended')) + @($fontChoices | Select-Object -Skip 1)))
$fontSelector.AutoCompleteSource = 'ListItems'
$fontSelector.AutoCompleteMode = 'SuggestAppend'
$sizeSelector.Items.AddRange([object[]]@($fontSizes | ForEach-Object { "$_ pt" }))
$languageSelector.SelectedIndex = [array]::IndexOf($languageChoices, $appearance.Language)
$fontSelector.SelectedIndex = [array]::IndexOf($fontChoices, $appearance.Font)
$sizeSelector.SelectedIndex = [array]::IndexOf($fontSizes, $appearance.Size)

$previewLabel = [Windows.Forms.Panel]::new()
$previewLabel.SetBounds(18, 158, 502, 36)
$appearanceCard.Controls.Add($previewLabel)
$appearanceHint = [Windows.Forms.Label]::new()
$appearanceHint.SetBounds(18, 202, 503, 39)
$appearanceHint.Text = T '保存后，下次打开程序时应用。保存不会重启程序或关闭保护。' 'Applies the next time the app opens. Saving leaves this session and protection running.'
$appearanceCard.Controls.Add($appearanceHint)
$saveAppearanceBtn = [Windows.Forms.Button]::new()
$saveAppearanceBtn.Text = T '保存界面设置' 'Save appearance'
$saveAppearanceBtn.SetBounds(350, 248, 170, 32)
Set-SecondaryButtonStyle $saveAppearanceBtn
$appearanceCard.Controls.Add($saveAppearanceBtn)

function Get-SelectedAppearance {
    @{
        Language = $languageChoices[$languageSelector.SelectedIndex]
        Font = $fontChoices[$fontSelector.SelectedIndex]
        Size = $fontSizes[$sizeSelector.SelectedIndex]
    }
}

$previewState = @{ Font = $null }
$previewLabel.Add_Paint({
    param($sender, $eventArgs)
    if ($previewState.Font) {
        $flags = [Windows.Forms.TextFormatFlags]::SingleLine -bor
                 [Windows.Forms.TextFormatFlags]::VerticalCenter -bor
                 [Windows.Forms.TextFormatFlags]::EndEllipsis
        [Windows.Forms.TextRenderer]::DrawText($eventArgs.Graphics, $sender.AccessibleName,
            $previewState.Font, $sender.ClientRectangle, $textPrimary, $flags)
    }
})
$updateAppearancePreview = {
    $selected = Get-SelectedAppearance
    $previewIsZh = $selected.Language -eq 'zh-CN' -or ($selected.Language -eq 'system' -and $systemIsZh)
    $font = New-AppearanceFont $selected.Font $selected.Size $previewIsZh
    if ($previewState.Font) { $previewState.Font.Dispose() }
    $previewState.Font = $font
    $previewLabel.AccessibleName = if ($previewIsZh) { '预览：断线保护已开启 · ABC 123' } else { 'Preview: Protection enabled · ABC 123' }
    $previewLabel.Invalidate()
}
foreach ($selector in $appearanceSelectors) { $selector.Add_SelectedIndexChanged($updateAppearancePreview) }
& $updateAppearancePreview
$saveAppearanceBtn.Add_Click({
    try {
        $selected = Get-SelectedAppearance
        if (!(Test-Path -LiteralPath $appearanceKey)) { [void](New-Item -Path $appearanceKey -ErrorAction Stop) }
        Set-ItemProperty -LiteralPath $appearanceKey -Name 'Preferences' -Value ($selected | ConvertTo-Json -Compress)
        $appearanceHint.ForeColor = $okGreen
        $appearanceHint.Text = T '已保存，下次打开程序时应用。' 'Saved. Changes apply the next time the app opens.'
    } catch {
        $appearanceHint.ForeColor = $errRed
        $appearanceHint.Text = T '未能保存界面设置，请重试。' 'Could not save appearance settings. Please try again.'
        $detailsTip.SetToolTip($appearanceHint, $_.Exception.Message)
    }
})

$auditGroup = [Windows.Forms.Panel]::new()
$auditGroup.SetBounds(14, 14, 544, 126)
Set-CardChrome $auditGroup
$diagnosticsPage.Controls.Add($auditGroup)

$auditTitle = [Windows.Forms.Label]::new()
$auditTitle.Text = T '防火墙子层与规则检查' 'WFP Sublayer & Filter Audit'
$auditTitle.Font = (New-AppearanceFont $appearance.Font 9 $script:IsZh 'Bold')
$auditTitle.ForeColor = $textPrimary
$auditTitle.SetBounds(16, 12, 260, 20)
$auditGroup.Controls.Add($auditTitle)

$auditLabel = [Windows.Forms.Label]::new()
$auditLabel.ForeColor = $textMuted
$auditLabel.SetBounds(16, 38, 512, 74)
$auditGroup.Controls.Add($auditLabel)
foreach ($label in @($statusLabel, $statusHint, $upstreamLabel, $auditLabel)) {
    $label.AutoEllipsis = $true
}
$validateBtn = [Windows.Forms.Button]::new()
$validateBtn.Text = T '校验规则' 'Validate'
Set-SecondaryButtonStyle $validateBtn
$validateBtn.SetBounds(14, 158, 170, 38)
$diagnosticsPage.Controls.Add($validateBtn)
$probeBtn = [Windows.Forms.Button]::new()
Set-SecondaryButtonStyle $probeBtn
$probeBtn.SetBounds(201, 158, 170, 38)
$diagnosticsPage.Controls.Add($probeBtn)
$auditBtn = [Windows.Forms.Button]::new()
$auditBtn.Text = T '刷新规则巡检' 'Refresh Audit'
Set-SecondaryButtonStyle $auditBtn
$auditBtn.SetBounds(388, 158, 170, 38)
$diagnosticsPage.Controls.Add($auditBtn)
$copyBtn = [Windows.Forms.Button]::new()
$copyBtn.Text = T '复制诊断信息' 'Copy Diagnostics'
Set-SecondaryButtonStyle $copyBtn
$copyBtn.SetBounds(14, 210, 170, 34)
$diagnosticsPage.Controls.Add($copyBtn)

$checkUpdateBtn = [Windows.Forms.Button]::new()
$checkUpdateBtn.Text = T '检查更新' 'Check Updates'
Set-SecondaryButtonStyle $checkUpdateBtn
$checkUpdateBtn.SetBounds(201, 210, 170, 34)
$diagnosticsPage.Controls.Add($checkUpdateBtn)

$footerDivider = [Windows.Forms.Panel]::new()
$footerDivider.BackColor = $cardBorder
$footerDivider.SetBounds(0, 488, 620, 1)
$form.Controls.Add($footerDivider)

if (-not ('Win11ProgressRing' -as [type])) {
    Add-Type -ReferencedAssemblies 'System.Windows.Forms', 'System.Drawing' -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

public sealed class Win11ProgressRing : Control
{
    private float angle = 0f;
    public Color AccentColor { get; set; }
    public Color TrackColor { get; set; }

    public Win11ProgressRing()
    {
        AccentColor = Color.FromArgb(0, 103, 192);
        TrackColor = Color.FromArgb(226, 226, 226);
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw | ControlStyles.UserPaint | ControlStyles.SupportsTransparentBackColor, true);
        BackColor = Color.Transparent;
    }

    public void Step(float delta)
    {
        angle = (angle + delta) % 360f;
        Invalidate();
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
        RectangleF rect = new RectangleF(2f, 2f, Width - 4f, Height - 4f);
        using (Pen track = new Pen(TrackColor, 2.2f))
        {
            e.Graphics.DrawEllipse(track, rect);
        }
        using (Pen arc = new Pen(AccentColor, 2.2f))
        {
            arc.StartCap = LineCap.Round;
            arc.EndCap = LineCap.Round;
            e.Graphics.DrawArc(arc, rect, angle, 110f);
        }
    }
}
'@ -ErrorAction SilentlyContinue
}

$progressRing = [Win11ProgressRing]::new()
$progressRing.BackColor = $winBg
$progressRing.SetBounds(20, 498, 16, 16)
$progressRing.Visible = $false
$form.Controls.Add($progressRing)

$progressPctLabel = [Windows.Forms.Label]::new()
$progressPctLabel.SetBounds(41, 496, 40, 22)
$progressPctLabel.ForeColor = $accentBlue
$progressPctLabel.Font = (New-AppearanceFont $appearance.Font $secondaryFontSize $script:IsZh 'Bold')
$progressPctLabel.TextAlign = 'MiddleLeft'
$progressPctLabel.Text = '0%'
$progressPctLabel.Visible = $false
$form.Controls.Add($progressPctLabel)
$script:ProgressPercent = 0.0

$progressLabel = [Windows.Forms.Label]::new()
$progressLabel.SetBounds(20, 496, 580, 22)
$progressLabel.ForeColor = $textMuted
$progressLabel.Font = (New-AppearanceFont $appearance.Font $secondaryFontSize $script:IsZh)
$progressLabel.TextAlign = 'MiddleLeft'
$progressLabel.AutoEllipsis = $true
$progressLabel.Text = T '就绪' 'Ready'
$form.Controls.Add($progressLabel)

function Show-ActionStage([string]$message) {
    $progressLabel.Text = $message
    $detailsTip.SetToolTip($progressLabel, $message)
    $progressLabel.Refresh()
    if ($progressRing.Visible) { $progressRing.Refresh() }
}
$detailsTip.SetToolTip($hideBtn, (T '收起后，已开启的保护继续运行。' 'Protection continues when you hide the window.'))
$detailsTip.SetToolTip($validateBtn, (T '让 Windows 校验规则并回滚验证事务。' 'Ask Windows to validate the rules and roll back the test transaction.'))
$detailsTip.SetToolTip($probeBtn, (T '请求 Cloudflare 测试页，检查当前连接。' 'Request a Cloudflare test page to check the current connection.'))
$detailsTip.SetToolTip($copyBtn, (T '复制状态摘要和最近一次操作结果到剪贴板。' 'Copy the status summary and last result to the clipboard.'))

# --- Tray icon & context menu ---
$menu = [Windows.Forms.ContextMenuStrip]::new()
$menu.ShowItemToolTips = $true
$openItem = $menu.Items.Add((T '打开控制面板' 'Open Control Panel'))
$toggleItem = $menu.Items.Add((T '开启全局保护' 'Enable Global'))
$armItem = $menu.Items.Add((T '断网待命（本次托盘有效）' 'Offline standby for this tray session'))
$applyItem = $menu.Items.Add((T '应用 / 刷新节点' 'Apply / Refresh'))
$probeItem = $menu.Items.Add((T '探活测试' 'Probe Connection'))
[void]$menu.Items.Add([Windows.Forms.ToolStripSeparator]::new())
$updateItem = $menu.Items.Add((T '检查更新' 'Check for Updates'))
$restartItem = $menu.Items.Add((T '重启托盘' 'Restart Tray'))
$restartItem.AutoToolTip = $false
$exitItem = $menu.Items.Add((T '退出' 'Exit'))

$trayIcon = [Windows.Forms.NotifyIcon]::new()
$trayIcon.Icon = $form.Icon
$trayIcon.ContextMenuStrip = $menu
$pendingAction = @{ Pipeline = $null; Async = $null; Kind = $null; Settings = $null }

function Get-UiSelectedSettings {
    $extra = @($extraBox.Text -split '[,;\s]+' | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Select-Object -Unique)
    [ordered]@{
        AutoMaintainCore  = $chkAutoMaintainCore.Checked
        AllowCoreUpdates  = ($chkAutoMaintainCore.Checked -and $script:allowCoreUpdates)
        PinUpstreamIps    = $chkPinUpstream.Checked
        PacketLayerLock   = ($chkPacketLayer.Checked -and $chkPinUpstream.Checked)
        BlockPhysicalIpv6 = $true
        AllowLan          = $chkAllowLan.Checked
        BlockLanDns53     = $true
        ExtraAllowedIps   = $extra
    }
}

function Test-SettingsEqual([hashtable]$A, [hashtable]$B) {
    if ($null -eq $A -or $null -eq $B) { return $false }
    if ($A.PinUpstreamIps -ne $B.PinUpstreamIps) { return $false }
    if ($A.PacketLayerLock -ne $B.PacketLayerLock) { return $false }
    if ($A.BlockPhysicalIpv6 -ne $B.BlockPhysicalIpv6) { return $false }
    if ($A.AllowLan -ne $B.AllowLan) { return $false }
    if (($A.ExtraAllowedIps -join ',') -ne ($B.ExtraAllowedIps -join ',')) { return $false }
    return $true
}

function Update-UiDependencies {
    if (!$chkPinUpstream.Checked) {
        $chkPacketLayer.Checked = $false
        $chkPacketLayer.Enabled = $false
        $extraBox.Enabled = $false
        $packetHint.ForeColor = $warnAmber
        $packetHint.Text = T '上游未锁定时，IPv4 包层拦截停用，核心可走 DIRECT，既有直连可能继续。' 'IPv4 packet blocking off. Core DIRECT and existing direct connections may pass.'
        $detailsTip.SetToolTip($packetHint, $packetHint.Text)
    } else {
        $chkPacketLayer.Enabled = $true
        $extraBox.Enabled = $true
        $packetHint.ForeColor = $textMuted
        $packetHint.Text = T '传输层和 IP 包层拦截需要锁定上游 IP。' 'Transport & IP packet blocking requires upstream IP pinning.'
        $detailsTip.SetToolTip($packetHint, $packetHint.Text)
    }
}

function Get-ClientModeText($view) {
    if (!$view -or $view.Mode -eq 'unknown') { return (T '模式待确认' 'Mode unavailable') }
    $mode = switch ($view.Mode) {
        'rule' { T '规则模式' 'Rule' }
        'global' { T '全局模式' 'Global' }
        'direct' { T '直连模式' 'Direct' }
    }
    $tun = if ($view.Tun) { T 'TUN 已开启' 'TUN on' } else { T 'TUN 已关闭' 'TUN off' }
    return "$mode · $tun"
}

function Get-RuleDisplay($policy, $client) {
    $label = T '规则保护待确认' 'Rule protection unverified'
    $hint = T '等待服务确认网络规则。' 'Waiting for the service to verify the network filters.'
    $level = 'warning'
    if ($policy.Held) { $label = T '规则保护 · 已断网' 'Rule protection blocked'; $level = 'blocked' }
    if ($policy.LegacySpecializedPolicy -or $policy.Claude) {
        $hint = T '仍有旧版域名拦截。请先退出受保护程序，关闭模式保护后再迁移。' 'Legacy domain filters remain. Quit protected apps and disable mode protection before migration.'
    } elseif (!$client -or $client.Mode -eq 'unknown') {
        $hint = T '未能读取运行核心。请检查代理客户端和本地控制器。' 'Cannot read the active core. Check the client and its local controller.'
    } elseif ($client.Mode -ne 'rule') {
        $hint = T '请在代理客户端选择规则模式，并开启 TUN。' 'Select Rule and enable TUN in your proxy client.'
    } elseif (!$client.Tun) {
        $hint = T '已检测到规则模式。请在代理客户端开启 TUN。' 'Rule detected. Enable TUN in the proxy client.'
    } elseif (!$client.Interlock) {
        $hint = T '已检测到规则模式和 TUN，但当前核心未提供联锁。请运行配套核心。' 'Rule and TUN detected. The running core lacks the interlock. Start the bundled core.'
    } elseif (!$policy.Held -and $policy.RuleBoundary -eq $true -and $policy.ProtectionReady -eq $true) {
        $label = T '规则保护已开启' 'Rule protection active'
        $hint = T '规则模式、TUN 和防火墙规则均已确认。' 'Rule mode, TUN and firewall filters verified.'
        $level = 'ready'
    } else {
        $hint = T '规则模式和 TUN 已开启。正在等待受信核心和服务确认防火墙规则。' 'Rule and TUN are on. Waiting for core and service confirmation.'
    }
    return @{ Label=$label; Hint=$hint; Level=$level }
}

function Sync-GlobalSession {
    # A worker can install WFP successfully and then fail to confirm a controller action.
    # Use its committed session and effective settings even in that case.
    $started = $workerState.Started
    $changed = ![object]::ReferenceEquals($state.Session, $workerState.Session)
    $state.Session = $workerState.Session
    if (!$changed) { return }
    $state.SessionGeneration++
    $state.TunChanged = $false
    $state.ControllerDrift = $false
    $state.ControllerDriftReason = ''
    $state.ControllerCheckTick = 0
    $state.ActiveSettings = $null
    $state.TunIfIndex = [uint32]0
    $state.UpstreamFingerprint = ''
    $state.UpstreamSummary = T '尚未确认' 'Unconfirmed'
    if (!$state.Session -or !$started -or ![object]::ReferenceEquals($started.Session, $state.Session)) { return }
    $state.ActiveSettings = $started.Effective
    $state.TunIfIndex = $started.TunIfIndex
    $state.UpstreamFingerprint = [string]$started.UpstreamFingerprint
    $state.UpstreamSummary = Format-TrayUpstream $started.UpstreamSummary
}

function Get-CompletedTrayAction($pipeline, $async) {
    # PS 5.1 sets HadErrors even for exceptions caught by the compatibility fallback.
    # EndInvoke still throws on termination. Only unhandled error records are failures here.
    $items = $pipeline.EndInvoke($async)
    if ($pipeline.Streams.Error.Count) { throw [string]$pipeline.Streams.Error[0] }
    if (!$items.Count -or $items[-1] -isnot [Collections.IDictionary] -or !$items[-1].Contains('Started')) {
        throw (T '操作未返回可验证的结果。' 'No verifiable result was returned.')
    }
    return $items[-1]
}

function Get-ResidentView($policy, [bool]$unavailable) {
    if ($unavailable -or !$policy -or $policy.Ok -isnot [bool] -or !$policy.Ok -or
        $policy.Resident -isnot [bool] -or $policy.ResidentVerified -isnot [bool] -or
        $policy.ResidentActive -isnot [bool]) { return 'Unknown' }
    if (!$policy.Resident) {
        if ($policy.ResidentVerified -or $policy.ResidentActive) { return 'Unknown' }
        return 'Off'
    }
    if (!$policy.ResidentVerified) { return 'Incomplete' }
    if ($policy.ResidentActive) { return 'Active' }
    return 'Standby'
}
function Test-ResidentSettings($settings) {
    return ($settings.PinUpstreamIps -and $settings.PacketLayerLock -and $settings.BlockPhysicalIpv6 -and !$settings.AllowLan)
}

function Update-TrayState {
    Update-UiDependencies
    $clientInfoLabel.Text = "$clientLabel · $(Get-ClientModeText $state.ClientMode)"
    $detailsTip.SetToolTip($clientInfoLabel, "$($clientInfoLabel.Text) · $TunAlias")
    $uiSettings = Get-UiSelectedSettings
    $hasProtection = $null -ne $state.Session
    $busy = $null -ne $pendingAction.Pipeline
    $ruleMode = $state.ModeProtection -and $state.ModeProtection.Mode -eq 'rule'
    $globalPending = $state.ModeProtection -and $state.ModeProtection.Mode -eq 'global' -and (!$hasProtection -or $state.ModeProtection.Held -or !$state.ModeProtection.ProtectionReady)
    $residentView = Get-ResidentView $state.ModeProtection $state.ModeUnavailable
    $resident = $residentView -in 'Active','Standby','Incomplete'
    $residentSwitch.CheckState = if ($residentView -in 'Unknown','Incomplete') { 'Indeterminate' } elseif ($resident) { 'Checked' } else { 'Unchecked' }
    $residentSwitch.Enabled = $managedModeInstalled -and !$busy -and $residentView -ne 'Unknown'
    $residentHint = switch ($residentView) {
        'Unknown' { T '正在等待 1.5.4 服务确认。需要安装版。' 'Waiting for the installed 1.5.4 service.' }
        'Incomplete' { T '规则不完整，请停止敏感传输并检查服务。' 'Incomplete rules. Stop sensitive transfers and check the service.' }
        'Off' { T '默认关闭。启用会阻断整机外网及远程连接，重启后仍有效。' 'Off by default. Blocks external and remote traffic, including after restart.' }
        default { T '已启用。关闭全局保护或退出托盘后，外网仍会阻断。' 'Enabled. Exiting or turning off Global keeps traffic blocked.' }
    }
    if ($detailsTip.GetToolTip($residentSwitch) -ne $residentHint) { $detailsTip.SetToolTip($residentSwitch, $residentHint) }
    $residentSwitch.Text = switch ($residentView) {
        'Off' { T '常驻严格保护 · 关' 'Always-on · Off' }
        'Unknown' { T '常驻严格保护 · 待确认' 'Always-on · Unknown' }
        'Incomplete' { T '常驻严格保护 · 异常' 'Always-on · Error' }
        default { T '常驻严格保护 · 开' 'Always-on · On' }
    }
    $residentSwitch.ForeColor = if ($residentView -eq 'Incomplete') { $errRed } elseif ($resident) { $accentBlue } else { $textPrimary }
    $modeBtn.Text = if ($resident) { T '常驻时禁用规则保护' 'Rule off · Always-on' } elseif ($ruleMode) { T '切换到全局保护' 'Switch to Global' } elseif ($hasProtection -or $globalPending) { T '切换到规则保护' 'Switch to Rule' } else { T '选择规则保护' 'Select Rule Protection' }
    $modeBtn.Visible = $managedModeInstalled
    $modeBtn.Enabled = !$busy -and !$resident -and !$state.CoreRecoveryHold -and !$state.ModeUnavailable
    $rulePending = $ruleMode -and ($state.ModeProtection.Held -or !$state.ModeProtection.ProtectionReady -or $state.ActivationHold -or $hasProtection)
    $showRestore = $managedModeInstalled -and !$busy -and ($globalPending -or $rulePending)
    $retryModeBtn.Text = if ($rulePending) { T '重试规则保护' 'Retry Rule' } else { T '重试全局保护' 'Retry Global' }
    # Early returns must not leave the last Global upstream on a new status.
    $showDetails = !$showRestore -and !$busy -and !$state.ActivationHold -and !$state.ModeUnavailable
    $statusDivider.Visible = $showRestore -or $showDetails
    $upstreamLabel.Visible = $showDetails
    if (!$showDetails) { $upstreamLabel.Text = '' }
    $retryModeBtn.Visible = $showRestore
    $retryModeBtn.Enabled = !$busy
    $dirty = $hasProtection -and !(Test-SettingsEqual $state.ActiveSettings $uiSettings)
    $applyBtn.Text = if ($dirty) { T '应用更改' 'Apply Changes' } else { T '刷新节点' 'Refresh Node' }
    $applyItem.Text = $applyBtn.Text
    $toggleBtn.Enabled = !$busy
    $toggleItem.Enabled = !$busy
    $armItem.Enabled = !$busy -and (!$resident -or $null -ne $state.ActivationHold)
    $armItem.Checked = $state.Standby
    $armItem.Text = if ($state.ActivationHold) { T '解除阻断并退出待命' 'Release block and leave standby' } else { T '断网待命（本次托盘有效）' 'Offline standby for this tray session' }
    $offLabel = if ($resident -or $state.Standby) { T '转入断网待命' 'Go offline' } else { T '关闭保护' 'Disable protection' }
    $applyBtn.Enabled = $hasProtection -and !$busy
    $applyItem.Enabled = $applyBtn.Enabled
    $canApplyOpts = (!$busy) -and ($dirty -or !$hasProtection)
    $optionsApplyBtn.Enabled = $canApplyOpts
    $optionsApplyBtn.Text = if ($hasProtection) { T '应用更改' 'Apply Changes' } else { T '保存设置' 'Save Settings' }
    if ($canApplyOpts -and $dirty) {
        $optionsApplyBtn.FlatStyle = 'Flat'
        $optionsApplyBtn.FlatAppearance.BorderSize = 0
        $optionsApplyBtn.UseVisualStyleBackColor = $false
        $optionsApplyBtn.BackColor = $accentBlue
        $optionsApplyBtn.ForeColor = [Drawing.Color]::White
        $optionsApplyBtn.FlatAppearance.MouseOverBackColor = $accentHover
    } elseif ($canApplyOpts) {
        Set-SecondaryButtonStyle $optionsApplyBtn
    } else {
        $optionsApplyBtn.FlatStyle = 'Flat'
        $optionsApplyBtn.UseVisualStyleBackColor = $false
        $optionsApplyBtn.BackColor = [Drawing.Color]::FromArgb(245, 245, 245)
        $optionsApplyBtn.ForeColor = [Drawing.Color]::FromArgb(160, 160, 160)
        $optionsApplyBtn.FlatAppearance.BorderSize = 1
        $optionsApplyBtn.FlatAppearance.BorderColor = $cardBorder
    }
    $validateBtn.Enabled = !$busy
    $probeBtn.Enabled = !$busy
    $probeItem.Enabled = !$busy
    $auditBtn.Enabled = !$busy
    $checkUpdateBtn.Enabled = !$busy
    $updateItem.Enabled = !$busy
    $restartItem.Enabled = !$busy -and !$hasProtection
    $restartItem.ToolTipText = if ($busy) {
        T '当前操作完成后即可重启。' 'Restart is available once the current operation finishes.'
    } elseif ($hasProtection) {
        T '请先关闭保护。重启会释放当前防护规则。' 'Turn off protection before restarting. Restarting releases the active protection rules.'
    } else {
        ''
    }
    $exitItem.Enabled = !$busy
    $optsGroup.Enabled = !$busy
    $chkAutoMaintainCore.Enabled = $managedModeInstalled -and !$busy
    $coreSwitchBtn.Enabled = $managedModeInstalled -and !$busy
    $coreSwitchBtn.Text = switch ($state.CoreCompatibility) {
        'Ready' { T '恢复原核心' 'Restore Original Core' }
        'Changed' { T '更新后检查配套核心' 'Check Core After Update' }
        'RecoveryPending' { T '恢复原核心' 'Recover Original Core' }
        default { T '一键启用配套核心' 'Enable Managed Core' }
    }
    if ($hasProtection -or $ruleMode -or $globalPending -or $busy) {
        Set-SecondaryButtonStyle $toggleBtn
    } else {
        $toggleBtn.FlatStyle = 'Flat'
        $toggleBtn.FlatAppearance.BorderSize = 0
        $toggleBtn.UseVisualStyleBackColor = $false
        $toggleBtn.BackColor = $accentBlue
        $toggleBtn.ForeColor = [Drawing.Color]::White
        $toggleBtn.FlatAppearance.MouseOverBackColor = $accentHover
        $toggleBtn.FlatAppearance.MouseDownBackColor = [Drawing.Color]::FromArgb(0, 78, 148)
    }

    if ($busy) {
        $toGlobal = $pendingAction.Kind -eq 'SelectGlobalProtection'
        $toRule = $pendingAction.Kind -eq 'SelectRuleProtection' -and ($hasProtection -or $pendingAction.Settings.SwitchVergeMode)
        if ($toGlobal -or $toRule) {
            $statusLabel.Text = if ($toGlobal) { T '正在切换到全局保护' 'Switching to Global' } else { T '正在切换到规则保护' 'Switching to Rule' }
            $statusHint.Text = T '切换会短暂断网，确认新保护生效后才会恢复连接。' 'Switching briefly blocks traffic. It resumes once protection is verified.'
            $toggleBtn.Text = $toggleItem.Text = T '切换中…' 'Switching...'
        } else {
            $statusLabel.Text = T '正在处理' 'Working...'
            $statusHint.Text = T '请等待此操作结束。你仍可以收起窗口。' 'Please wait for this operation to finish. You can hide this window.'
        }
        $statusLabel.ForeColor = $textPrimary
        $statusAccentBar.BackColor = $accentBlue
        $trayIcon.Text = "$appName · $(T '正在处理' 'Working')"
        return
    }
    if ($state.ActivationHold) {
        $verified = try { $state.ActivationHold.IsActivationHoldVerified() } catch { $false }
        $statusLabel.Text = if (!$verified) { T '阻断未确认' 'Block unverified' } elseif ($state.Standby) { T '外网已阻断 · 待命' 'Offline standby' } else { T '外网已临时阻断' 'External traffic blocked' }
        $statusHint.Text = if ($verified -and $state.CoreRecoveryHold) {
            T '核心回退尚未确认。请在「防护选项」恢复原核心，退出托盘会解除临时阻断。' 'Core rollback unverified. Recover the original in Protection Options. Exiting releases this block.'
        } elseif ($verified -and $resident) {
            T '临时阻断和常驻保护同时生效。请在托盘菜单解除临时阻断，常驻保护需单独关闭。' 'Both temporary and always-on blocks apply. Release the temporary block in the tray menu and turn off always-on separately.'
        } elseif ($verified) {
            if ($ruleMode -or $globalPending) {
                T '切换未完成。请核对节点和 TUN，重试或切回原保护。' 'Switch incomplete. Check the proxy and TUN. Retry or switch back.'
            } else { T '退出托盘会解除临时阻断。请用缓存或手动指定的节点 IP 开启保护。' 'Exiting releases the block. Use cached or explicit upstream IPs.' }
        } else { T '请停止敏感传输，重新建立阻断。' 'Stop sensitive transfers and re-establish the block.' }
        $statusLabel.ForeColor = $warnAmber
        $statusAccentBar.BackColor = $warnAmber
        $toggleBtn.Text = if ($hasProtection -or $ruleMode -or $globalPending) { $offLabel } else { T '开启全局保护' 'Enable Global' }
        $toggleItem.Text = $toggleBtn.Text
        $trayIcon.Text = "$appName · $($statusLabel.Text)"
        return
    }
    if ($residentView -in 'Standby','Incomplete') {
        $statusLabel.Text = if ($residentView -eq 'Incomplete') { T '常驻阻断未确认' 'Always-on block unverified' } else { T '常驻严格保护 · 断网待命' 'Always-on · offline standby' }
        $statusHint.Text = if ($residentView -eq 'Incomplete') { $residentHint }
            elseif ($globalPending) { T '常驻和全局保护都在限制联网。要恢复直连，需分别关闭全局保护和常驻严格保护。' 'Global and always-on both restrict traffic. Turn off both to restore direct access.' }
            elseif ($hasProtection) { T '常驻规则已阻断外网。请检查 TUN 和节点，刷新全局保护。' 'Traffic is blocked. Check TUN and the upstream, then refresh Global.' }
            else { T '重启后仍会阻断外网。请启用 Global 和 TUN 后开启全局保护。要恢复直连，请关闭常驻严格保护。' 'External traffic stays blocked after restart. Start Global and TUN to connect. Turn off always-on to remove this block.' }
        $statusLabel.ForeColor = if ($residentView -eq 'Incomplete') { $errRed } else { $warnAmber }
        $statusAccentBar.BackColor = $statusLabel.ForeColor
        $upstreamLabel.Text = T '仅支持全局保护。远程连接也会中断。恢复方法见右上角「常驻保护说明」。' 'Global only. Remote access is also blocked. See Always-on protection details for recovery steps.'
        $toggleBtn.Text = if ($hasProtection -or $globalPending) { T '关闭全局保护' 'Disable Global' } else { T '开启全局保护' 'Enable Global' }
        $toggleItem.Text = $toggleBtn.Text
        $trayIcon.Text = "$appName · $($statusLabel.Text)"
        $probeBtn.Enabled = $probeItem.Enabled = $false
        return
    }
    if ($state.ModeUnavailable) {
        $statusLabel.Text = T '模式保护状态待确认' 'Mode status unavailable'
        $statusHint.Text = T '无法核验服务状态。已有规则可能仍在生效，请检查 MihomoAppGuard 服务。' 'Cannot verify filters. Existing rules may still be active. Check the MihomoAppGuard service.'
        $statusLabel.ForeColor = $warnAmber
        $statusAccentBar.BackColor = $warnAmber
        $trayIcon.Text = "$appName · $($statusLabel.Text)"
        $toggleBtn.Text = if ($hasProtection -or $ruleMode -or $globalPending) { $offLabel } else { T '等待服务' 'Waiting for service' }
        $toggleItem.Text = $toggleBtn.Text
        $toggleBtn.Enabled = $toggleItem.Enabled = ($hasProtection -or $ruleMode -or $globalPending)
        $modeBtn.Enabled = $retryModeBtn.Enabled = $false
        return
    }
    if ($ruleMode -or $globalPending) {
        $held = $state.ModeProtection.Held
        if ($ruleMode) {
            $view = Get-RuleDisplay $state.ModeProtection $state.ClientMode
            $statusLabel.Text = $view.Label
            $statusHint.Text = $view.Hint
            $statusLabel.ForeColor = if ($view.Level -eq 'ready') { $okGreen } elseif ($held) { $errRed } else { $warnAmber }
        } else {
            $statusLabel.Text = if ($held) { T '全局保护 · 已断网' 'Global protection blocked' } else { T '全局保护待确认' 'Global protection unverified' }
            $statusHint.Text = T '尚未接管。请检查固定节点和 TUN，再点「重试全局保护」或切回规则保护。' 'Check the fixed proxy and TUN. Retry Global or switch back to Rule.'
            $statusLabel.ForeColor = if ($held) { $errRed } else { $warnAmber }
        }
        if (!$showRestore) {
            $upstreamLabel.Text = if ($ruleMode -and $view.Level -eq 'ready') {
                T 'Clash Verge 的分流规则决定哪些连接走代理，哪些直连。' 'Clash Verge rules decide which connections go through the proxy.'
            } else { '' }
            $statusDivider.Visible = [bool]$upstreamLabel.Text
        }
        $statusAccentBar.BackColor = $statusLabel.ForeColor
        $toggleBtn.Text = $offLabel
        $toggleItem.Text = $toggleBtn.Text
        $trayIcon.Text = "$appName · $($statusLabel.Text)"
        return
    }
    if ($null -ne $state.Session) {
        $active = $state.ActiveSettings
        $isStrongest = $active.PinUpstreamIps -and $active.PacketLayerLock -and $active.BlockPhysicalIpv6 -and !$active.AllowLan
        if ($state.TunChanged) {
            $statusLabel.Text = T 'TUN 需要刷新' 'TUN Needs Refresh'
            $statusHint.Text = T "检测到 TUN 断开或重建。恢复后点「$($applyBtn.Text)」重新绑定。" "TUN adapter changed or restarted. Click $($applyBtn.Text) to rebind."
            $statusLabel.ForeColor = $errRed
            $statusAccentBar.BackColor = $errRed
            $trayIcon.Text = "$appName · $(T 'TUN 需要刷新' 'TUN Needs Refresh')"
        } elseif ($null -ne $state.ModeTransitionHold) {
            $statusLabel.Text = T '模式冲突，网络已断开' 'Mode mismatch: network held'
            $statusHint.Text = $state.ControllerDriftReason
            $statusLabel.ForeColor = $errRed
            $statusAccentBar.BackColor = $errRed
            $trayIcon.Text = "$appName · $(T '网络已断开' 'Network held')"
        } elseif ($state.ControllerDrift) {
            $statusLabel.Text = T '节点或模式已变更' 'Controller Drift Detected'
            $statusHint.Text = $state.ControllerDriftReason
            $statusLabel.ForeColor = $errRed
            $statusAccentBar.BackColor = $errRed
            $trayIcon.Text = "$appName · $(T '节点或模式已变更' 'Drift Detected')"
        } elseif (!$active -or $active.PinUpstreamIps -isnot [bool] -or $active.PacketLayerLock -isnot [bool]) {
            $statusLabel.Text = T '全局保护设置待确认' 'Global settings unverified'
            $statusHint.Text = T '已有防护会话，未能读取实际生效选项。请刷新节点重新核验。' 'A protection session exists. Refresh the node to verify its effective settings.'
            $statusLabel.ForeColor = $warnAmber
            $statusAccentBar.BackColor = $warnAmber
            $trayIcon.Text = "$appName · $($statusLabel.Text)"
        } elseif (!$active.PinUpstreamIps) {
            $statusLabel.Text = T '全局保护 · 上游未锁定' 'Global · upstream unpinned'
            $statusHint.Text = if ($dirty) {
                T 'IPv4 包层拦截已停用，核心可走 DIRECT。另有选项改动尚未应用。' 'IPv4 packet blocking off. Core DIRECT may pass. Changes pending.'
            } else {
                T 'IPv4 包层拦截已停用，核心可走 DIRECT，既有直连可能继续。' 'IPv4 packet blocking off. Core DIRECT and existing direct connections may pass.'
            }
            $statusLabel.ForeColor = $warnAmber
            $statusAccentBar.BackColor = $warnAmber
            $trayIcon.Text = "$appName · $(T '上游未锁定' 'Upstream unpinned')"
        } elseif (!$active.PacketLayerLock) {
            $statusLabel.Text = T '全局保护 · 包层拦截已关闭' 'Global · packet blocking off'
            $statusHint.Text = T '已锁定上游 IP。请开启包层拦截并应用，减少已有直连继续传输的风险。' 'Upstream pinned. Enable packet blocking and apply to restrict existing connections.'
            $statusLabel.ForeColor = $warnAmber
            $statusAccentBar.BackColor = $warnAmber
            $trayIcon.Text = "$appName · $($statusLabel.Text)"
        } elseif ($dirty) {
            $statusLabel.Text = T '全局保护已开启' 'Global Protection Active'
            $statusHint.Text = T '当前仍使用原设置。点「应用更改」使新选项生效。' 'Using previous settings. Click Apply Changes to update.'
            $statusLabel.ForeColor = $warnAmber
            $statusAccentBar.BackColor = $warnAmber
            $trayIcon.Text = "$appName · $(T '全局保护已开启' 'Global Protection Active')"
        } elseif ($isStrongest) {
            $statusLabel.Text = T '全局保护已开启' 'Global Protection Active'
            $statusHint.Text = T '上游 IP 锁定、传输层与包层拦截、物理网卡 IPv6 限制均已开启。' 'Upstream IP pinning, transport/packet blocking, and physical IPv6 block are active.'
            $statusLabel.ForeColor = $okGreen
            $statusAccentBar.BackColor = $okGreen
            $trayIcon.Text = "$appName · $(T '全局保护已开启' 'Global Protection Active')"
        } else {
            $statusLabel.Text = T '全局保护已开启' 'Global Protection Active'
            $statusHint.Text = T '使用自定义防护选项。可以在「防护选项」查看所选配置。' 'Custom protection options active. Review settings in Options tab.'
            $statusLabel.ForeColor = $okGreen
            $statusAccentBar.BackColor = $okGreen
            $trayIcon.Text = "$appName · $(T '全局保护已开启' 'Global Protection Active')"
        }
        $toggleBtn.Text = $offLabel
        $probeBtn.Text = T '测试当前连接' 'Probe Connection'
        $detailsTip.SetToolTip($probeBtn, (T '通过当前 TUN 请求 Cloudflare，不切换保护规则。' 'Probe Cloudflare through the active TUN without changing rules.'))
    } else {
        if (!$uiSettings.PinUpstreamIps) {
            $statusLabel.Text = T '保护未开启（未选择上游锁定）' 'Protection off (upstream unpinned)'
            $statusHint.Text = T '开启后 IPv4 包层拦截将停用，核心可走 DIRECT，既有直连可能继续。' 'IPv4 packet blocking will be off. Core DIRECT and existing connections may pass.'
            $statusLabel.ForeColor = $warnAmber
            $statusAccentBar.BackColor = $warnAmber
        } else {
            $statusLabel.Text = T '保护未开启' 'Protection Off'
            $statusHint.Text = T '先在代理客户端选择 Global，并开启 TUN，再点「开启全局保护」。' 'Set your proxy client to Global and enable TUN, then choose Enable Global.'
            $statusLabel.ForeColor = $textPrimary
            $statusAccentBar.BackColor = $idleSlate
        }
        if ($state.ClientMode.Mode -eq 'rule' -and $uiSettings.PinUpstreamIps) {
            $statusLabel.Text = T '已检测到规则模式 · 保护未开启' 'Rule detected · protection off'
            $statusHint.Text = if (!$managedModeInstalled) {
                T '规则保护需要包含配套核心的安装版。' 'Rule protection needs an installation with a managed core.'
            } elseif (!$state.ClientMode.Tun) {
                T '请先在 Clash Verge 开启 TUN，再点「选择规则保护」检查核心。' 'Enable TUN in Clash Verge, then select Rule protection to check the core.'
            } elseif (!$state.ClientMode.Interlock) {
                T '点击「选择规则保护」自动检查并适配核心。需要切换时会短暂断网并重启 Clash Verge。' 'Select Rule Protection to check and set up the core. Switching briefly blocks traffic and restarts Clash Verge.'
            } else {
                T '客户端正在按规则分流。选择「规则保护」以验证核心和防火墙规则。' 'The client is routing by rule. Select Rule protection to verify the core and firewall.'
            }
        }
        $toggleBtn.Text = T '开启全局保护' 'Enable Global'
        $probeBtn.Text = T '测试开关' 'Test Switch'
        $detailsTip.SetToolTip($probeBtn, (T '通过 Cloudflare 检查开关前、临时开启时和恢复后的连接。' 'Test connectivity before, during, and after enabling protection.'))
        $trayIcon.Text = "$appName · $(T '保护未开启' 'Off')"
    }
    $toggleItem.Text = $toggleBtn.Text
    $probeItem.Text = $probeBtn.Text
    $upstreamLabel.Text = (T '直拨上游：' 'Upstream: ') + $state.UpstreamSummary
    $auditLabel.Text = (T '防火墙子层：' 'WFP Audit: ') + $state.AuditSummary
    # AutoEllipsis already exposes truncated labels. Avoid rearming a tip on every service poll.
}

function Save-UiPreferences {
    try {
        Save-KillSwitchSettings (Get-UiSelectedSettings)
    } catch {
        $progressLabel.ForeColor = [Drawing.Color]::Firebrick
        Show-ActionStage (T "设置未保存：$($_.Exception.Message)" "Settings could not be saved: $($_.Exception.Message)")
    }
}

$script:SuppressUiEvents = $false
$script:LastPinUpstreamChecked = $chkPinUpstream.Checked
$onOptionChanged = {
    if ($script:SuppressUiEvents) { return }
    $script:SuppressUiEvents = $true
    try {
        $pinChanged = ($chkPinUpstream.Checked -ne $script:LastPinUpstreamChecked)
        $script:LastPinUpstreamChecked = $chkPinUpstream.Checked
        Update-UiDependencies
        Save-UiPreferences
        Update-TrayState
        if ($pinChanged -and !$chkPinUpstream.Checked) {
            $progressLabel.ForeColor = [Drawing.Color]::Firebrick
            Show-ActionStage (T '应用后将停用上游锁定和 IPv4 包层拦截，核心可走 DIRECT，既有直连可能继续。' 'Applying this turns off IPv4 packet blocking. Core DIRECT and existing connections may pass.')
        } elseif ($pinChanged -and $chkPinUpstream.Checked -and $null -eq $pendingAction.Pipeline) {
            $progressLabel.ForeColor = [Drawing.SystemColors]::ControlText
            Show-ActionStage (T '已恢复上游 IP 锁定选项。' 'Upstream IP pinning reselected.')
        }
    } finally {
        $script:SuppressUiEvents = $false
    }
}
$chkPinUpstream.Add_CheckedChanged($onOptionChanged)
$chkPacketLayer.Add_CheckedChanged($onOptionChanged)
$chkAllowLan.Add_CheckedChanged($onOptionChanged)

$autoTaskPending = @{ Pipeline = $null; Async = $null; WantStart = $false; WantEnable = $false; Dirty = $false }
$autoTaskTimer = [Windows.Forms.Timer]::new()
$autoTaskTimer.Interval = 40
$autoTaskTimer.Add_Tick({
    if ($null -eq $autoTaskPending.Pipeline -or !$autoTaskPending.Async.IsCompleted) { return }
    $autoTaskTimer.Stop()
    $p = $autoTaskPending.Pipeline
    $asyncHandle = $autoTaskPending.Async
    $ws = $autoTaskPending.WantStart
    $we = $autoTaskPending.WantEnable
    $autoTaskPending.Pipeline = $null
    $autoTaskPending.Async = $null
    try {
        [void]$p.EndInvoke($asyncHandle)
        if ($p.Streams.Error.Count) { throw [string]$p.Streams.Error[0] }
        $tNow = Get-ScheduledTask -TaskName $autoStartTaskName -ErrorAction SilentlyContinue
        $script:SuppressUiEvents = $true
        try {
            $chkAutoStart.Checked = ($null -ne $tNow)
            $chkAutoEnableOnStart.Enabled = ($null -ne $tNow)
            $chkAutoEnableOnStart.Checked = ($null -ne $tNow -and ($tNow.Actions[0].Arguments -match '(?i)-AutoEnable\b'))
        } finally { $script:SuppressUiEvents = $false }
        $state.LastResult = if (-not $ws) { T '已关闭开机自动启动托盘。' 'Auto-start disabled.' }
            elseif ($we) { T '已设置开机自启托盘并自动开启保护。' 'Auto-start & auto-enable configured.' }
            else { T '已设置开机自启托盘（默认不自动开启保护）。' 'Auto-start configured (manual enable).' }
        $progressLabel.ForeColor = $okGreen
        Show-ActionStage $state.LastResult
    } catch {
        [void][Windows.Forms.MessageBox]::Show((T "更新开机自启任务失败：$($_.Exception.Message)" "Failed to update auto-start task: $($_.Exception.Message)"), $appName, 'OK', 'Warning')
    } finally {
        $p.Dispose()
    }
    if ($autoTaskPending.Dirty) {
        $autoTaskPending.Dirty = $false
        & $updateAutoStartTask
    }
})

$updateAutoStartTask = {
    if ($script:SuppressUiEvents) { return }
    $wantStart = $chkAutoStart.Checked
    $wantEnable = ($wantStart -and $chkAutoEnableOnStart.Checked)
    $chkAutoEnableOnStart.Enabled = $wantStart
    if ($null -ne $autoTaskPending.Pipeline) {
        $autoTaskPending.Dirty = $true
        return
    }
    $trayEntry = Join-Path $PSScriptRoot 'TrayEntry.ps1'
    $scriptTarget = if (Test-Path -LiteralPath $trayEntry -PathType Leaf) { $trayEntry } else { Join-Path $PSScriptRoot 'Clash-Kill-Switch.ps1' }
    $trustedStartup = $true
    if ($wantStart) {
        try {
            $trustedStartup = (Test-ProtectedExecutablePath $PSScriptRoot -RequireTrustedAncestors) -and (Test-ProtectedExecutablePath $scriptTarget -RequireTrustedAncestors)
            $requiredFiles = @('Clash-Kill-Switch.ps1', 'Tray.ps1', 'KillSwitch.cs')
            $optionalFiles = @('AppProtection.ps1', 'DesktopIntegration.ps1', 'ManagedCore.ps1', 'CoreUpdates.ps1', 'MihomoAppGuard.exe', 'managed-core.sha256', 'settings.json', 'client.local.json')
            if ($scriptTarget -eq $trayEntry) { $requiredFiles += 'MihomoGuard.ico' }
            else { $optionalFiles += 'MihomoGuard.ico' }
            foreach ($name in $requiredFiles + $optionalFiles) {
                $dependency = Join-Path $PSScriptRoot $name
                if ($name -in $optionalFiles -and !(Test-Path -LiteralPath $dependency)) { continue }
                if (!(Test-Path -LiteralPath $dependency -PathType Leaf) -or !(Test-ProtectedExecutablePath $dependency -RequireTrustedAncestors)) {
                    $trustedStartup = $false
                    break
                }
            }
        } catch {
            $trustedStartup = $false
        }
    }
    if (!$trustedStartup) {
        $script:SuppressUiEvents = $true
        try { $chkAutoStart.Checked = $false; $chkAutoEnableOnStart.Enabled = $false } finally { $script:SuppressUiEvents = $false }
        [void][Windows.Forms.MessageBox]::Show((T '无法确认程序文件及目录受管理员保护，已取消开机自启。请通过安装器安装到 Program Files 后重试。' 'Auto-start was canceled because the app files or folder could not be verified. Install to Program Files and try again.'), $appName, 'OK', 'Warning')
        return
    }

    $sysPs = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $argStr = if ($scriptTarget -eq $trayEntry) {
        if ($wantEnable) { "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$scriptTarget`" -AutoEnable" }
        else { "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$scriptTarget`"" }
    } else {
        if ($wantEnable) { "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$scriptTarget`" -Tray -AutoEnable" }
        else { "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$scriptTarget`" -Tray" }
    }
    $userId = [Security.Principal.WindowsIdentity]::GetCurrent().Name

    $p = [PowerShell]::Create()
    [void]$p.AddScript({
        param($tName, $ws, $psExe, $aStr, $uId)
        if (-not $ws) {
            Unregister-ScheduledTask -TaskName $tName -Confirm:$false -ErrorAction SilentlyContinue
        } else {
            $act = New-ScheduledTaskAction -Execute $psExe -Argument $aStr
            $trg = New-ScheduledTaskTrigger -AtLogOn
            $pri = New-ScheduledTaskPrincipal -UserId $uId -LogonType Interactive -RunLevel Highest
            $set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero)
            Register-ScheduledTask -TaskName $tName -Action $act -Trigger $trg -Principal $pri -Settings $set -Force | Out-Null
        }
    }).AddArgument($autoStartTaskName).AddArgument($wantStart).AddArgument($sysPs).AddArgument($argStr).AddArgument($userId)

    $autoTaskPending.Pipeline = $p
    $autoTaskPending.WantStart = $wantStart
    $autoTaskPending.WantEnable = $wantEnable
    $autoTaskPending.Async = $p.BeginInvoke()
    $progressLabel.ForeColor = $textMuted
    Show-ActionStage (T '正在后台更新开机自启设置…' 'Updating auto-start task...')
    $autoTaskTimer.Start()
}
$chkAutoStart.Add_CheckedChanged($updateAutoStartTask)
$chkAutoEnableOnStart.Add_CheckedChanged($updateAutoStartTask)
$extraBox.Add_TextChanged({ if (!$script:SuppressUiEvents) { Update-TrayState } })
$extraBox.Add_Leave({
    if (!$script:SuppressUiEvents -and $null -eq $pendingAction.Pipeline) {
        Save-UiPreferences
        Update-TrayState
    }
})

$showWindow = { $form.Show(); $form.WindowState = 'Normal'; $form.Activate() }

# The worker stays alive while protection holds its thread-owned mutex.
$workerState = @{ Session = $null; Lock = $null; Started = $null }
$workerLifetime = @{ Runspace = $null; Warmup = $null; WarmupAttempted = $false }
$watcherLifetime = @{ Runspace = $null }
$watcherPending = @{ Pipeline = $null; Async = $null; Generation = 0 }
$coreScriptPath = Join-Path $PSScriptRoot 'Clash-Kill-Switch.ps1'
$script:CoreHelperFunctions = $null

function Get-CoreHelperFunctions {
    if ($null -ne $script:CoreHelperFunctions) { return $script:CoreHelperFunctions }

    $tokens = $null
    $errors = $null
    $paths = @($coreScriptPath)
    foreach ($helper in 'ManagedCore.ps1','CoreUpdates.ps1') {
        $extra = Join-Path $PSScriptRoot $helper
        if (Test-Path -LiteralPath $extra -PathType Leaf) { $paths += $extra }
    }
    $statements = foreach ($helperPath in $paths) {
        $parsed = [Management.Automation.Language.Parser]::ParseFile($helperPath, [ref]$tokens, [ref]$errors)
        if ($errors) { throw 'Unable to parse the protection helpers.' }
        $parsed.EndBlock.Statements
    }
    if ($errors) { throw 'Unable to parse the protection helpers.' }

    $defs = [System.Collections.Generic.List[object]]::new()
    foreach ($definition in $statements) {
        if ($definition -is [Management.Automation.Language.FunctionDefinitionAst]) {
            $extent = $definition.Body.Extent.Text
            $body = $extent.Substring(1, $extent.Length - 2)
            if ($definition.Parameters) {
                $parameters = ($definition.Parameters | ForEach-Object { $_.Extent.Text }) -join ', '
                $body = "param($parameters)`n$body"
            }
            $defs.Add([pscustomobject]@{ Name = $definition.Name; Body = $body })
        }
    }
    $script:CoreHelperFunctions = $defs.ToArray()
    return $script:CoreHelperFunctions
}

function New-CoreHelperRunspace([bool]$IncludeWorkerState) {
    $initialState = [Management.Automation.Runspaces.InitialSessionState]::CreateDefault2()
    foreach ($fn in (Get-CoreHelperFunctions)) {
        $initialState.Commands.Add([Management.Automation.Runspaces.SessionStateFunctionEntry]::new(
            $fn.Name, $fn.Body))
    }
    $initialState.Variables.Add([Management.Automation.Runspaces.SessionStateVariableEntry]::new(
        'ErrorActionPreference', 'Stop', 'Propagate background errors'))
    if ($IncludeWorkerState) {
        $initialState.Variables.Add([Management.Automation.Runspaces.SessionStateVariableEntry]::new(
            'TrayWorkerState', $workerState, 'Current protection session and mutex'))
    }
    foreach ($name in @('TunAlias', 'ClashExe', 'CageExe', 'MihomoConfig', 'ExplicitClashExe', 'ExplicitCageExe', 'SettingsPath', 'IsZh')) {
        $initialState.Variables.Add([Management.Automation.Runspaces.SessionStateVariableEntry]::new(
            $name, (Get-Variable -Name $name -ValueOnly), 'Protection configuration'))
    }

    foreach ($name in @('T', 'Format-TrayUpstream')) {
        $initialState.Commands.Add([Management.Automation.Runspaces.SessionStateFunctionEntry]::new(
            $name, (Get-Item "Function:$name").Definition))
    }
    $runspace = [RunspaceFactory]::CreateRunspace($initialState)
    try {
        $runspace.ThreadOptions = 'ReuseThread'
        $runspace.Open()
        return $runspace
    } catch {
        $runspace.Dispose()
        throw
    }
}

# Prepare a private worker once, while a verified Rule session is idle.
# Import only Windows modules. Never carry a network observation into a switch.
function Start-TrayWorkerWarmup($snapshot) {
    if ($workerLifetime.WarmupAttempted -or $workerLifetime.Runspace -or $pendingAction.Pipeline -or
        $workerState.Session -or $workerState.Lock -or $snapshot.Unavailable -or
        $snapshot.CoreCompatibility -ne 'Ready' -or $snapshot.Policy.Mode -ne 'rule' -or
        (Get-RuleDisplay $snapshot.Policy $snapshot.Client).Level -ne 'ready') { return }
    $workerLifetime.WarmupAttempted = $true
    $run = $pipe = $null
    try {
        $run = New-CoreHelperRunspace $true
        $pipe = [PowerShell]::Create()
        $pipe.Runspace = $run
        [void]$pipe.AddScript({
            Import-Module -Name "$PSHOME\Modules\NetAdapter\NetAdapter.psd1","$PSHOME\Modules\NetTCPIP\NetTCPIP.psd1" -Global -ErrorAction Stop
        }.ToString(), $true)
        $workerLifetime.Warmup = @{ Pipeline=$pipe; Runspace=$run; Async=$pipe.BeginInvoke(); Discard=$false }
    } catch {
        if ($pipe) { $pipe.Dispose() }
        if ($run) { $run.Dispose() }
    }
}

function Complete-TrayWorkerWarmup([switch]$Shutdown) {
    $warm = $workerLifetime.Warmup
    if (!$warm -or (!$Shutdown -and !$warm.Async.IsCompleted)) { return }
    $workerLifetime.Warmup = $null
    try {
        if ($Shutdown) { return }
        $null = $warm.Pipeline.EndInvoke($warm.Async)
        if (!$warm.Discard -and !$warm.Pipeline.HadErrors -and !$workerLifetime.Runspace -and
            !$workerState.Session -and !$workerState.Lock) {
            $workerLifetime.Runspace = $warm.Runspace
            $warm.Runspace = $null
        }
    } catch {
        # A failed import is optional. Use the regular on-demand worker.
    } finally {
        $warm.Pipeline.Dispose()
        if ($warm.Runspace) { $warm.Runspace.Dispose() }
    }
}

function Get-TrayWorker {
    Complete-TrayWorkerWarmup
    # A click never waits for an import or lets a late result replace this worker.
    if ($workerLifetime.Warmup) { $workerLifetime.Warmup.Discard = $true }
    if ($workerLifetime.Runspace) { return $workerLifetime.Runspace }
    $workerLifetime.Runspace = New-CoreHelperRunspace $true
    return $workerLifetime.Runspace
}

function Get-DriftWatcherRunspace {
    if ($watcherLifetime.Runspace) { return $watcherLifetime.Runspace }
    $watcherLifetime.Runspace = New-CoreHelperRunspace $false
    return $watcherLifetime.Runspace
}

function Close-IdleTrayWorker($completed = $null) {
    if ($workerLifetime.Runspace -and !$workerState.Session -and !$workerState.Lock) {
        # Keep the loaded networking modules between verified switches. Each
        # action still reads the live adapter, controller and policy again.
        $policy = $completed.ModeProtection
        if ($completed.ClientMode.Mode -eq 'rule' -and $policy.Mode -eq 'rule' -and
            $policy.ProtectionReady -and $policy.RuleBoundary -and !$policy.Held) { return }
        $workerLifetime.Runspace.Dispose()
        $workerLifetime.Runspace = $null
    }
}

function Close-IdleDriftWatcher {
    if ($watcherLifetime.Runspace -and $null -eq $watcherPending.Pipeline -and $null -eq $state.Session) {
        $watcherLifetime.Runspace.Dispose()
        $watcherLifetime.Runspace = $null
    }
}

$runWorkerAction = {
    param($kind, $settings, [string]$expectedOriginal)
    $result = @{ Started = $null; Audit = $null; Message = $null; Warning = $false; ModeProtection = $null }
    # If the live switch returned but the final WFP handoff fails, keep
    # both the UI's dynamic block and a verified service-side block.
    $hotTarget = $null
    $pendingAudit = $null
    trap {
        $fault = $_
        if ($hotTarget) { Set-VerifiedModeHold $hotTarget }
        if ($pendingAudit) { try { $null = $pendingAudit.GetAwaiter().GetResult() } catch {} }
        throw $fault
    }
    $replaceGlobal = {
        Save-KillSwitchSettings $settings
        $old = $TrayWorkerState.Session
        $nextSlot = if ($old.ActiveSlot -eq 0) { 1 } else { 0 }
        # Commit the new filters before closing the old WFP session.
        $result.Started = Start-Protection $false $settings $nextSlot
        $TrayWorkerState.Started = $result.Started
        $TrayWorkerState.Session = $result.Started.Session
        $old.Dispose()
    }
    # Local to this invocation, even when the worker runspace is reused. Do
    # not hold binaries open while installing or restoring a managed core.
    $switchImageReads = $null
    if (!$expectedOriginal -and ($kind -eq 'SelectGlobalProtection' -or
        ($kind -eq 'SelectRuleProtection' -and ($TrayWorkerState.Session -or $settings.SwitchVergeMode -eq $true)))) {
        $switchImageReads = [Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    }
    try { switch ($kind) {
        'CheckRuleCore' {
            $result.RulePlan = Get-RuleCorePlan -InspectOnly
            return $result
        }
        'PrepareRuleCore' {
            $result.RulePlan = Get-RuleCorePlan
            if ($expectedOriginal -cnotmatch '^[A-F0-9]{64}$' -or $result.RulePlan -cne $expectedOriginal) { throw 'The original core changed. Retry Rule protection.' }
            return $result
        }
        { $_ -in 'EnableManagedCore','RestoreOriginalCore','MaintainManagedCore' } {
            $maintenance = $kind -eq 'MaintainManagedCore'
            if ($maintenance -and ($settings.AutoMaintainCore -isnot [bool] -or !$settings.AutoMaintainCore -or $TrayWorkerState.Session)) {
                throw (T '未授权自动维护或全局保护仍在运行。' 'Maintenance was not authorized or Global is active.')
            }
            $swap = Invoke-ManagedCoreChange ($kind -ne 'RestoreOriginalCore') -Maintenance:$maintenance
            $result.CoreChange = $swap
            $result.Warning = $swap.Outcome -in 'RolledBack','RecoveryPending'
            $result.Message = switch ($swap.Outcome) {
                'Enabled' { T '配套核心已启用，同步联锁已验证。请按需要开启保护。' 'Managed core and interlock verified. Enable protection when needed.' }
                'Restored' { T '已恢复原核心，并核对模式及 TUN。' 'Original core, mode and TUN verified.' }
                'RolledBack' { T '切换未完成，原核心已恢复。' 'Switch failed. The original core was restored.' }
                default { T '无法确认回退。临时阻断保留，请检查恢复提示。' 'Rollback unverified. The temporary block remains active.' }
            }
        }
        'ResidentOn' {
            $null = Invoke-ModeProtectionBroker resident-on
            if ($TrayWorkerState.Session -and ![ClashKillSwitch]::ResidentActive()) {
                # Rebind the previous settings. Never implicitly apply unsaved edits.
                $old = $TrayWorkerState.Session
                $slot = if ($old.ActiveSlot -eq 0) { 1 } else { 0 }
                $result.Started = Start-Protection $false $TrayWorkerState.Started.Effective $slot
                $TrayWorkerState.Started = $result.Started
                $TrayWorkerState.Session = $result.Started.Session
                $old.Dispose()
            }
            $result.ModeProtection = Invoke-ModeProtectionBroker status
            $result.Message = T '常驻严格保护已开启。关闭全局保护后将断网待命。' 'Always-on protection enabled. Turning off Global keeps traffic blocked.'
        }
        'ResidentOff' {
            $null = Invoke-ModeProtectionBroker resident-off
            $result.ModeProtection = Invoke-ModeProtectionBroker status
            $result.Message = if ($result.ModeProtection.Held -or $result.ModeProtection.Mode -eq 'global') {
                T '常驻已关闭。若要恢复直连，还需单独关闭全局保护。' 'Always-on is off. Turn off Global separately for direct access.'
            } else { T '常驻严格保护已关闭。其他保护保持原状态。' 'Always-on protection disabled. Other protection settings are unchanged.' }
        }
        'Enable' {
            $managedManifest = Join-Path (Split-Path -Parent $script:SettingsPath) 'managed-core.sha256'
            $controller = $null
            if (Test-Path -LiteralPath $managedManifest -PathType Leaf) {
                $existingMode = Invoke-ModeProtectionBroker status
                if ($existingMode.Mode -eq 'rule') {
                    $result.ModeProtection = $existingMode
                    $result.Message = T '正在使用规则保护。' 'Rule protection is selected.'
                    return $result
                }
                if ($settings.PinUpstreamIps -and $settings.PacketLayerLock) {
                    try { $controller = Get-ModeProtectionController } catch {
                        if ($existingMode.Mode -eq 'global') { throw }
                        $result.Warning = $true
                        $result.Message = T '全局保护已开启。未确认同步联锁，托盘约每 9 秒核对本地模式和节点。' 'Global on. Interlock unverified. Local mode and node checked about every 9 s.'
                    }
                }
            }
            if ($controller) { Assert-VergeMode $controller 'global' }
            Save-KillSwitchSettings $settings
            $held = Enter-NamedMutex 'Global\ClashManualKillSwitch' 'The kill switch is already running.'
            try { $result.Started = Start-Protection $false $settings -1 }
            catch { Exit-NamedMutex $held; throw }
            $TrayWorkerState.Started = $result.Started
            $TrayWorkerState.Session = $result.Started.Session
            $TrayWorkerState.Lock = $held
            if ($controller) {
                $null = Invoke-ModeProtectionBroker stage -Mode global
                Assert-VergeMode $controller 'global'
                $null = Invoke-MihomoPipeRequest $controller.Pipe '/clashkill-interlock' -Method POST -ExpectedCoreHash $controller.Hash
                $result.ModeProtection = Invoke-ModeProtectionBroker status
            }
        }
        'Disable' {
            try {
                if ($null -ne $TrayWorkerState.Session) { $TrayWorkerState.Session.Dispose() }
            } finally {
                $TrayWorkerState.Session = $null
                $TrayWorkerState.Started = $null
                $held = $TrayWorkerState.Lock
                $TrayWorkerState.Lock = $null
                Exit-NamedMutex $held
            }
        }
        'SelectRuleProtection' {
            $controller = $null
            if ($expectedOriginal) {
                if ($expectedOriginal -cnotmatch '^[A-F0-9]{64}$' -or $TrayWorkerState.Session) {
                    throw (T '切换条件已变化，现有保护保持不变。' 'Conditions changed. Existing protection was kept.')
                }
                $swap = Invoke-ManagedCoreChange $true -ExpectedOriginal $expectedOriginal
                $result.CoreChange = $swap
                if ($swap.Outcome -ne 'Enabled') {
                    $result.Warning = $true
                    $result.Message = if ($swap.Outcome -eq 'RolledBack') {
                        T '已恢复原核心。规则保护未开启，临时阻断保留，请重试或从托盘解除。' 'Original core restored. Rule is off. Retry or release the temporary block from the tray.'
                    } else {
                        T '回退未确认，规则保护未开启。已保留临时阻断，请在防护选项恢复原核心。' 'Rollback unverified. Rule is off. The temporary block remains. Recover the original core in Protection Options.'
                    }
                    return $result
                }
                $controller = Get-ModeProtectionController
            } else {
                try { $controller = Get-ModeProtectionController }
                catch {
                    $null = Get-InstalledModeProtectionCore
                    if (!(Test-ModeCoreOffline)) {
                        $client = Get-ClientModeSnapshot
                        if ($client.Mode -eq 'rule' -and !$client.Interlock) {
                            throw (T '当前核心的联锁不可用，请重新选择规则保护以检查适配。' 'Rule was detected but interlock is unavailable. Select Rule again to check compatibility.')
                        }
                        throw (T '无法确认运行核心，请重新选择规则保护以检查适配。' 'Cannot verify the running core. Select Rule again to check compatibility.')
                    }
                }
            }
            if ($controller) {
                $currentPaths = Get-ManagedCorePaths
                if (!(Test-ManagedCorePair $currentPaths (Get-ManagedCoreRecord $currentPaths) $controller.Hash)) {
                    throw (T '客户端或原核心已变化，未交接保护。' 'Client or original core changed. Handoff stopped.')
                }
            }
            $switchMode = $null -ne $TrayWorkerState.Session -or $settings.SwitchVergeMode -eq $true
            if ($switchMode) {
                if (!$controller) { throw (T '正在切换保护，请先启动配套核心。' 'Start the managed core before switching.') }
                $controller = Switch-ManagedVergeMode $controller 'rule'
                if ($controller.HotSwitch) { $hotTarget = 'rule' }
            } else { $null = Invoke-ModeProtectionBroker stage -Mode rule }
            # The system service must own a verified packet hold before the old session is closed.
            try {
                if ($null -ne $TrayWorkerState.Session) { $TrayWorkerState.Session.Dispose() }
            } finally {
                $TrayWorkerState.Session = $null
                $TrayWorkerState.Started = $null
                $mutex = $TrayWorkerState.Lock
                $TrayWorkerState.Lock = $null
                Exit-NamedMutex $mutex
            }
            if ($controller) {
                $running = (Invoke-MihomoPipeRequest $controller.Pipe '/configs' -ExpectedCoreHash $controller.Hash) | ConvertFrom-Json
                if ($running.mode -eq 'rule' -and $running.tun.enable) {
                    $null = Invoke-MihomoPipeRequest $controller.Pipe '/clashkill-interlock' -Method POST -ExpectedCoreHash $controller.Hash
                }
            }
            $result.ModeProtection = Invoke-ModeProtectionBroker status
            if ($hotTarget) { try { $pendingAudit = [ClashKillSwitch]::BeginSwitchAudit() } catch {} }
            if ($switchMode) { $result.ClientMode = Assert-VergeMode $controller 'rule' -PassThru }
            $result.Message = if (!$controller) {
                T '已选择规则保护，网络保持断开。请启动受信核心并在 Clash Verge 使用规则模式。' 'Rule protection selected. The network stays blocked until the approved core starts in Rule mode.'
            } elseif ($result.ModeProtection.Held) {
                T '已选择规则保护，网络保持阻断。请确认 Clash Verge 已选择规则模式并开启 TUN。' 'Rule selected. Traffic remains blocked. Check Rule mode and TUN in Clash Verge.'
            } else {
                T '规则保护已启用。' 'Rule protection is active.'
            }
        }
        'SelectGlobalProtection' {
            if (!$settings.PinUpstreamIps -or !$settings.PacketLayerLock) {
                throw (T '请先启用上游固定和包层锁定，再从规则保护切回全局保护。' 'Enable upstream pinning and packet layer protection before returning to Global protection.')
            }
            $controller = Get-ModeProtectionController
            $controller = Switch-ManagedVergeMode $controller 'global'
            if ($controller.HotSwitch) { $hotTarget = 'global' }
            if ($null -eq $TrayWorkerState.Session) {
                Save-KillSwitchSettings $settings
                $mutex = Enter-NamedMutex 'Global\ClashManualKillSwitch' 'The kill switch is already running.'
                try { $result.Started = Start-Protection $false $settings -1 }
                catch { Exit-NamedMutex $mutex; throw }
                $TrayWorkerState.Started = $result.Started
                $TrayWorkerState.Session = $result.Started.Session
                $TrayWorkerState.Lock = $mutex
            } else {
                # A retry may still own the filters from before the Verge restart.
                & $replaceGlobal
            }
            # Confirm the existing mode only after WFP is installed. Never patch a hidden core mode.
            Assert-VergeMode $controller 'global'
            $null = Invoke-MihomoPipeRequest $controller.Pipe '/clashkill-interlock' -Method POST -ExpectedCoreHash $controller.Hash
            if ($hotTarget) { try { $pendingAudit = [ClashKillSwitch]::BeginSwitchAudit() } catch {} }
            $result.ClientMode = Assert-VergeMode $controller 'global' -PassThru
            $result.ModeProtection = Invoke-ModeProtectionBroker status
            $result.Warning = [bool]$result.ModeProtection.Held
            $result.Message = if ($result.Warning) {
                T '全局网络闸仍闭合。请核对全局防护并重试。' 'The network remains blocked. Check Global protection and try again.'
            } else {
                T '全局保护已恢复。' 'Global protection is active.'
            }
        }
        'DisableManagedProtection' {
            $currentMode = Invoke-ModeProtectionBroker status
            $result.ModeProtection = Invoke-ModeProtectionBroker off
            if ($currentMode.Claude) {
                try {
                    $controller = Get-ModeProtectionController
                    $null = Invoke-MihomoPipeRequest $controller.Pipe '/clashkill-interlock' -Method POST -ExpectedCoreHash $controller.Hash
                } catch {
                    $result.Warning = $true
                    $result.Message = T '已关闭模式保护。若 Claude 拦截仍存在，请在 Clash Verge 重载当前配置。' 'Mode protection is off. Reload the current Clash Verge profile if the Claude rules are still present.'
                }
            }
            if ($null -ne $TrayWorkerState.Session) {
                try { $TrayWorkerState.Session.Dispose() }
                finally {
                    $TrayWorkerState.Session = $null
                    $TrayWorkerState.Started = $null
                    $mutex = $TrayWorkerState.Lock
                    $TrayWorkerState.Lock = $null
                    Exit-NamedMutex $mutex
                }
            }
            if (!$result.Message) {
                $result.Message = if ($result.ModeProtection.Resident) { T '已关闭全局保护，常驻阻断仍在。' 'Global off. Always-on protection remains.' }
                    else { T '已关闭模式保护。' 'Mode protection is off.' }
            }
        }
        'Refresh' { & $replaceGlobal }
        'Validate' {
            Save-KillSwitchSettings $settings
            $res = Start-Protection $true $settings -1
            $res.Session.Dispose()
            $result.Message = T "校验通过。上游：$(Format-TrayUpstream $res.UpstreamSummary)" "Validation passed. Upstream: $($res.UpstreamSummary)"
        }
        'Probe' {
            if ($null -eq $TrayWorkerState.Session) {
                $result.Message = Invoke-ProtectionProbe $settings -Chinese:$script:IsZh
            } else {
                & curl.exe -q -4 --noproxy '*' --connect-timeout 2 --max-time 3 --silent --fail 'https://www.cloudflare.com/cdn-cgi/trace' | Out-Null
                $result.Warning = $LASTEXITCODE -ne 0
                $result.Message = if ($result.Warning) {
                    T "TUN HTTPS 探活失败（退出码 $LASTEXITCODE）。" "TUN HTTPS probe failed (exit code $LASTEXITCODE)."
                } else { T 'TUN HTTPS 探活正常。' 'TUN HTTPS probe passed.' }
            }
        }
    } } finally {
        if ($null -ne $switchImageReads) {
            foreach ($heldImage in $switchImageReads.Values) { $heldImage.Stream.Dispose() }
            $switchImageReads.Clear()
        }
    }
    if ($hotTarget -and (!$result.ModeProtection.ProtectionReady -or $result.ModeProtection.Held)) {
        throw (T '新保护尚未就绪，已保持阻断。请检查模式和 TUN 后重试。' 'New protection is not ready. Traffic stays blocked. Check mode and TUN, then retry.')
    }
    # The broker's off reply precedes disposal of the old dynamic TUN exceptions.
    # Return the status after the session closes instead of displaying that stale receipt.
    if ($kind -in 'Disable','DisableManagedProtection' -and
        ($result.ModeProtection.Resident -or [ClashKillSwitch]::ResidentHasObjects())) {
        $result.ModeProtection = Invoke-ModeProtectionBroker status
    }
    if ($kind -ne 'Disable') {
        try { $result.Audit = (Get-SublayerAuditSummary -Chinese:$script:IsZh -PendingAudit $pendingAudit).Summary }
        catch { $result.Audit = T "巡检暂不可用：$($_.Exception.Message)" "Audit unavailable: $($_.Exception.Message)" }
    }
    $result
}

$actionTimer = [Windows.Forms.Timer]::new()
$actionTimer.Interval = 25
$ringDismissTimer = [Windows.Forms.Timer]::new()
$ringDismissTimer.Interval = 350
$ringDismissTimer.Add_Tick({
    $ringDismissTimer.Stop()
    Set-ProgressRingActive $false
})

function Set-ProgressRingActive([bool]$active) {
    $progressRing.Visible = $active
    $progressPctLabel.Visible = $active
    if ($active) {
        $progressLabel.Left = $progressPctLabel.Right + 3
    } else {
        $progressLabel.Left = $progressRing.Left
    }
    $progressLabel.Width = $form.ClientSize.Width - $progressRing.Left - $progressLabel.Left
}

function Prepare-ActivationHold {
    if (!$state.ActivationHold -and !$state.PreparedActivation) {
        # Open the dynamic session and roll back a dry run before the user requests protection.
        try { $state.PreparedActivation = [ClashKillSwitch]::HoldForModeTransition($true) }
        catch { $state.PreparedActivation = $null }
    }
}
function Enter-ActivationHold {
    if (!$state.ActivationHold) {
        if ($state.PreparedActivation) {
            try {
                $state.PreparedActivation.ArmPreparedHold()
                $state.ActivationHold = $state.PreparedActivation
            } finally { $state.PreparedActivation = $null }
        } else {
            $state.ActivationHold = [ClashKillSwitch]::HoldForModeTransition($false)
        }
    }
    if (!$state.ActivationHold.IsActivationHoldVerified()) {
        throw (T '无法确认临时阻断，已停止切换。' 'Cannot confirm the temporary block. Transition stopped.')
    }
}
function Exit-ActivationHold {
    if ($null -ne $state.ActivationHold) {
        $state.ActivationHold.Dispose()
        $state.ActivationHold = $null
        if ($workerState) { $workerState.ActivationHold = $null }
    }
}
function Start-ActivationGuard([string]$kind) {
    if ($kind -eq 'ResidentOn' -or ($state.Standby -and $kind -in 'Disable','DisableManagedProtection') -or
        $kind -in 'SelectRuleProtection','SelectGlobalProtection' -or
        ($kind -eq 'Enable' -and ($state.Standby -or $state.ActivationHold -or
            ($chkPinUpstream.Checked -and $chkPacketLayer.Checked)))) {
        Enter-ActivationHold
        if ($workerState) { $workerState.ActivationHold = $state.ActivationHold }
    }
}
function Test-ActivationReplacement([string]$kind, $result) {
    $mode = $result.ModeProtection
    if ($null -ne $mode) {
        if ($mode.Ok -isnot [bool] -or !$mode.Ok -or $mode.Held -isnot [bool] -or
            $mode.ProtectionReady -isnot [bool] -or $mode.Mode -isnot [string] -or
            $mode.Mode -notin 'rule','global' -or
            ($kind -eq 'SelectRuleProtection' -and $mode.Mode -ne 'rule') -or
            ($kind -eq 'SelectGlobalProtection' -and $mode.Mode -ne 'global') -or
            ($result.Started -and $mode.Mode -ne 'global')) { return $false }
        if ($mode.Held) { return (!$mode.ProtectionReady -and [ClashKillSwitch]::PersistentModeHoldVerified()) }
        if (!$mode.ProtectionReady) { return $false }
        if ($mode.Mode -eq 'rule') {
            return ($mode.RuleBoundary -is [bool] -and $mode.RuleBoundary -and [ClashKillSwitch]::RuleBoundaryVerified())
        }
    } elseif ($kind -ne 'Enable') { return $false }
    $owner = $result.Started.Session
    if (!$owner -and $kind -eq 'SelectGlobalProtection') { $owner = $workerState.Session }
    return ($owner -is [ClashKillSwitch] -and $owner.OwnsGlobalPacketPolicy())
}
function Complete-ActivationHold([string]$kind, $result) {
    if ($kind -in 'ResidentOn','ResidentOff') {
        $view = Get-ResidentView $result.ModeProtection $false
        $enable = $kind -eq 'ResidentOn'
        if (($enable -and ($view -notin 'Standby','Active' -or ![ClashKillSwitch]::ResidentVerified())) -or
            (!$enable -and ($view -ne 'Off' -or [ClashKillSwitch]::ResidentHasObjects()))) {
            throw (T '无法确认常驻保护状态，请检查服务。' 'Could not confirm always-on protection. Check the service.')
        }
        if ($enable) {
            $state.Standby = $false
            Exit-ActivationHold
        }
        return
    }
    if (!$state.ActivationHold) { return }
    if ($kind -in 'Disable','DisableManagedProtection') {
        if ($state.Standby) { Enter-ActivationHold }
        return
    }
    if ($kind -in 'Enable','SelectGlobalProtection','SelectRuleProtection') {
        if (!(Test-ActivationReplacement $kind $result)) {
            throw (T '无法确认保护接管，未解除临时阻断。' 'No verified replacement. Temporary block retained.')
        }
        Exit-ActivationHold
    }
}
function Queue-UiAction([string]$kind, [string]$caption, [string]$expectedOriginal = '', [switch]$SwitchVergeMode) {
    if ($null -ne $pendingAction.Pipeline) { return }
    $pipeline = $null
    try {
        Start-ActivationGuard $kind
        $settings = Get-UiSelectedSettings
        if ($SwitchVergeMode) { $settings.SwitchVergeMode = $true }
        if ($state.ModeProtection.Resident -and $kind -in 'Enable','SelectGlobalProtection','Refresh' -and !(Test-ResidentSettings $settings)) {
            throw (T '常驻严格保护要求锁定上游 IP、启用包层锁定并关闭局域网直连。' 'Always-on requires upstream pinning, packet locking and LAN bypass off.')
        }
        if (($state.ActivationHold -or $state.Standby) -and $kind -in 'Enable','Refresh' -and (!$settings.PacketLayerLock -or !$settings.PinUpstreamIps)) {
            throw (T '请先启用上游 IP 固定和包层锁定。' 'Enable upstream pinning and packet-layer protection first.')
        }
        $pipeline = [PowerShell]::Create()
        $pipeline.Runspace = Get-TrayWorker
        [void]$pipeline.AddScript($runWorkerAction.ToString(), $true).AddArgument($kind).AddArgument($settings).AddArgument($expectedOriginal)
        $async = $pipeline.BeginInvoke()
    } catch {
        $startFailure = $_.Exception.Message
        if ($pipeline) { $pipeline.Dispose() }
        Update-TrayState
        Close-IdleTrayWorker
        if ($state.ActivationHold) { $startFailure += T ' 请查看阻断状态，重试或从托盘菜单解除阻断。' ' Check the block status. Retry or release it from the tray.' }
        [void][Windows.Forms.MessageBox]::Show($startFailure, $appName, 'OK', 'Error')
        return
    }
    $ringDismissTimer.Stop()
    $pendingAction.Pipeline = $pipeline
    $pendingAction.Async = $async
    $pendingAction.Kind = $kind
    $pendingAction.Settings = $settings
    $modeRead.Generation++
    Update-TrayState
    $progressLabel.ForeColor = $textPrimary
    $progressLabel.Visible = $true
    $script:ProgressPercent = 8.0
    $progressPctLabel.Text = '8%'
    Set-ProgressRingActive $true
    Show-ActionStage $caption
    $actionTimer.Start()
}

function Start-RulePlan([string]$plan) {
    if ($plan -in 'Ready','Offline') {
        Queue-UiAction 'SelectRuleProtection' (T '正在交接到规则保护…' 'Switching to Rule protection...')
        return
    }
    if ($plan -cnotmatch '^[A-F0-9]{64}$' -or $state.Session -or $state.Standby -or
        $state.CoreRecoveryHold -or $state.ModeTransitionHold) {
        [void][Windows.Forms.MessageBox]::Show($form,(T '无法安全切换核心，请先检查现有保护和核心状态。' 'Cannot switch safely. Check existing protection and core status.'),$appName,'OK','Warning')
        return
    }
    if (!$chkAutoMaintainCore.Checked -or ($script:allowCoreUpdates -is [bool] -and !$script:allowCoreUpdates)) {
        $copy = T '规则保护需要配套核心。允许本次按需下载经签名核验的配套核心，备份原核心并切换吗？程序会短暂阻断联网、重启 Clash Verge，核验后继续规则保护。失败会尝试回退。请在电脑前操作，远程连接可能中断。此操作不会开启自动维护。' 'Allow a one-time signed core download if needed and switch for Rule protection? This backs up the original, blocks traffic, restarts Clash Verge and verifies the core before continuing. A failed switch attempts rollback. Remote access may disconnect. Auto-maintenance stays off.'
        $state.CorePromptOpen = $true
        try { $allowed = [Windows.Forms.MessageBox]::Show($form,$copy,$modeBtn.Text,'YesNo','Warning','Button2') -eq 'Yes' }
        finally { $state.CorePromptOpen = $false }
        if (!$allowed) {
            $state.LastResult = T '已取消，未更换核心或修改保护。' 'Cancelled. Core and protection unchanged.'
            Show-ActionStage $state.LastResult
            return
        }
    }
    Queue-UiAction 'PrepareRuleCore' (T '正在核验版本，按需下载已签名的配套核心…' 'Verifying the version and fetching a signed core if needed...') $plan
}

function Test-CoreMaintenanceDue($snapshot) {
    $policy = $snapshot.Policy
    return ($chkAutoMaintainCore.Checked -and $snapshot.CoreCompatibility -eq 'Changed' -and
        !$state.MaintenanceAttempted -and !$state.CorePromptOpen -and !$state.Exiting -and !$pendingAction.Pipeline -and
        !$state.Session -and !$state.ActivationHold -and !$state.CoreRecoveryHold -and !$state.ModeTransitionHold -and !$state.Standby -and
        !$snapshot.Unavailable -and $policy.Ok -is [bool] -and $policy.Ok -and $policy.Mode -eq 'off' -and
        $policy.Held -is [bool] -and !$policy.Held -and $policy.Resident -is [bool] -and !$policy.Resident -and
        $policy.RuleBoundary -is [bool] -and !$policy.RuleBoundary -and !$policy.ProtectionReady -and !$policy.LegacySpecializedPolicy)
}

$actionTimer.Add_Tick({
    if ($progressRing.Visible -and !$pendingAction.Async.IsCompleted) {
        $progressRing.Step(12)
        if ($script:ProgressPercent -lt 92.0) {
            $script:ProgressPercent += [Math]::Max(0.35, (92.0 - $script:ProgressPercent) * 0.045)
            $progressPctLabel.Text = ("{0}%" -f [int][Math]::Floor($script:ProgressPercent))
        }
    }
    if (!$pendingAction.Async.IsCompleted) { return }
    $actionTimer.Stop()
    $pipeline = $pendingAction.Pipeline
    $kind = $pendingAction.Kind
    $result = $null
    $failure = $null
    try {
        $result = Get-CompletedTrayAction $pipeline $pendingAction.Async
        if ($result.CoreChange) {
            $modeRead.Generation++
            $state.RefreshCore = $true
            if ($result.CoreChange.Hold) {
                $existing = $state.ActivationHold
                if ($existing -and $existing.IsActivationHoldVerified()) {
                    $result.CoreChange.Hold.Dispose()
                } else {
                    $state.ActivationHold = $result.CoreChange.Hold
                    if ($existing -and $state.ActivationHold.IsActivationHoldVerified()) { $existing.Dispose() }
                }
                $state.CoreRecoveryHold = $true
            } elseif ($state.CoreRecoveryHold -and $kind -eq 'RestoreOriginalCore' -and $result.CoreChange.Outcome -in 'Restored','RolledBack') {
                if (!$state.Standby) { Exit-ActivationHold }
                $state.CoreRecoveryHold = $false
            }
            $state.CoreCompatibility = switch ($result.CoreChange.Outcome) {
                'Enabled' { 'Ready' }
                'RecoveryPending' { 'RecoveryPending' }
                default { 'Stock' }
            }
            if ($result.Warning) {
                $detail = "$($result.Message) $($result.CoreChange.Reason) $($result.CoreChange.RecoveryReason)".Trim()
                [void][Windows.Forms.MessageBox]::Show($form,$detail,$appName,'OK','Warning')
            }
        }
        if ($kind -ne 'SelectRuleProtection' -or !$result.CoreChange -or $result.CoreChange.Outcome -eq 'Enabled') {
            Complete-ActivationHold $kind $result
        }
        if ($result.Started) { Resume-ModeTransitionNetwork }
        if ($result.ModeProtection) { $state.ModeProtection = $result.ModeProtection; $state.ModeUnavailable = $false }
        if ($result.ClientMode) { $state.ClientMode = $result.ClientMode }
        if ($result.Audit) { $state.AuditSummary = $result.Audit }
    } catch {
        $failure = $_.Exception.Message
        if ($kind -in 'ResidentOn','ResidentOff' -or ($state.ModeProtection.Resident -and $kind -in 'Disable','DisableManagedProtection')) { $state.ModeUnavailable = $true }
        if ($state.ActivationHold) { $failure += T ' 请查看阻断状态，重试或从托盘菜单解除阻断。' ' Check the block status. Retry or release it from the tray.' }
    } finally {
        Sync-GlobalSession
        if ($null -eq $state.Session) {
            try { Resume-ModeTransitionNetwork } catch { $failure = $_.Exception.Message }
        }
        $pipeline.Dispose()
        $pendingAction.Pipeline = $null
        $pendingAction.Async = $null
        if (!$state.Session) { Prepare-ActivationHold }
        if ($failure) { Close-IdleTrayWorker } else { Close-IdleTrayWorker $result }
        if ($null -eq $state.Session) { Close-IdleDriftWatcher }
        $tunTimer.Enabled = $null -ne $state.Session
        if ($failure) {
            Set-ProgressRingActive $false
            $progressLabel.ForeColor = $errRed
            $state.LastResult = T "操作失败：$failure" "Operation failed: $failure"
            Show-ActionStage $state.LastResult
        } elseif ($kind -in 'CheckRuleCore','PrepareRuleCore') {
            Set-ProgressRingActive $false
        } else {
            $progressPctLabel.Text = '100%'
            $message = switch ($kind) {
                'Enable' {
                    if ($result.Message) { $result.Message }
                    else { T '已开启保护。' 'Protection enabled.' }
                }
                'Disable' { if ($state.ModeProtection.Resident) { T '已关闭全局保护，常驻阻断仍在。' 'Global off. Always-on protection remains.' } else { T '已关闭保护。' 'Protection disabled.' } }
                'Refresh' { T '已应用设置并刷新节点。' 'Settings applied and node refreshed.' }
                'Audit' { T '已更新子层巡检。' 'WFP sublayer audit updated.' }
                default { ($result.Message -replace '\r?\n', '  ') }
            }
            if ($result.Warning) { $progressLabel.ForeColor = $warnAmber } else { $progressLabel.ForeColor = $textMuted }
            $state.LastResult = $message
            Show-ActionStage $state.LastResult
            $ringDismissTimer.Start()
        }
        Update-TrayState
    }
    if ($failure -and $kind -eq 'MaintainManagedCore' -and !$state.CoreRecoveryHold) {
        $state.NextCoreRetry = [datetime]::UtcNow.AddHours(6)
        $trayIcon.ShowBalloonTip(4500, $appName, $state.LastResult, 'Warning')
    } elseif ($failure) {
        [void][Windows.Forms.MessageBox]::Show($failure, $appName, 'OK', 'Error')
    } elseif ($kind -eq 'CheckRuleCore') {
        Start-RulePlan $result.RulePlan
    } elseif ($kind -eq 'PrepareRuleCore') {
        Queue-UiAction 'SelectRuleProtection' (T '正在适配核心并开启规则保护…' 'Adapting core and enabling Rule protection...') $result.RulePlan
    }
})

$residentSwitch.Add_Click({
    if ($pendingAction.Pipeline) { return }
    $view = Get-ResidentView $state.ModeProtection $state.ModeUnavailable
    if ($view -eq 'Unknown') { return }
    $on = $view -eq 'Off'
    if ($on -and $state.ModeProtection.Mode -eq 'rule') {
        [void][Windows.Forms.MessageBox]::Show($form,(T '请先关闭规则保护。常驻严格保护仅支持全局模式。' 'Turn off Rule protection first. Always-on requires Global mode.'),$appName,'OK','Information')
        return
    }
    if ($on -and (!(Test-ResidentSettings (Get-UiSelectedSettings)) -or ($state.Session -and !(Test-ResidentSettings $state.ActiveSettings)))) {
        [void][Windows.Forms.MessageBox]::Show($form,(T '请在「防护选项」锁定上游 IP、启用包层锁定、关闭局域网直连，然后应用更改。' 'In Options, enable upstream pinning and packet locking, turn off LAN bypass and apply changes.'),$appName,'OK','Warning')
        return
    }
    $prompt = if ($on) {
        T '开启后会立即限制整机外网，包括远程连接。关闭全局保护、退出托盘或重启后，仍会断网待命。请先停止敏感传输，并确认可以在本机解除阻断。是否开启？' 'This immediately restricts all external traffic, including remote access. Standby stays in effect after Global is turned off, the tray exits or Windows restarts. Stop sensitive transfers and make sure you can recover locally. Enable now?'
    } else {
        T '关闭常驻严格保护可能立即恢复直连，重启后也不再由常驻规则阻断。其他保护保持原状。确定关闭吗？' 'Direct connections may resume immediately. The always-on block will no longer apply at startup. Other protections remain unchanged. Turn it off?'
    }
    if ([Windows.Forms.MessageBox]::Show($form,$prompt,$residentSwitch.Text,'YesNo','Warning','Button2') -ne 'Yes') { return }
    if ($on) { Queue-UiAction 'ResidentOn' (T '正在安装并核验常驻规则…' 'Installing and verifying always-on filters...') }
    else { Queue-UiAction 'ResidentOff' (T '正在解除常驻阻断…' 'Releasing always-on filters...') }
})

$toggleAction = {
    if ($state.ModeProtection -and $state.ModeProtection.Mode -in 'global','rule') {
        Queue-UiAction 'DisableManagedProtection' (T '正在关闭模式保护…' 'Turning off mode protection...')
        return
    }
    if (!$state.Session -and $state.ClientMode.Mode -eq 'rule' -and $state.CoreCompatibility -eq 'Ready') {
        Request-ProtectionSwitch 'global'
        return
    }
    if ($null -eq $state.Session) { Queue-UiAction 'Enable' (T '正在检查 TUN、解析节点并安装规则…' 'Checking TUN, resolving node & installing WFP filters...') }
    else { Queue-UiAction 'Disable' (T '正在撤销防护规则…' 'Removing WFP protection filters...') }
}
$refreshAction = {
    if ($null -ne $state.Session) { Queue-UiAction 'Refresh' (T '正在解析节点并更新规则…' 'Resolving node & refreshing WFP filters...') }
}
$armItem.Add_Click({
    if ($pendingAction.Pipeline) { return }
    try {
        if ($state.ActivationHold) {
            if ([Windows.Forms.MessageBox]::Show((T '解除阻断可能恢复直连。是否继续？' 'Releasing this block may restore direct connections. Continue?'),$appName,'YesNo','Warning','Button2') -ne 'Yes') { return }
            Exit-ActivationHold
            $state.Standby = $false
        } elseif ($state.Standby) {
            $state.Standby = $false
        } else {
            $warning = T '待命期间将阻断整机外网，包括远程连接。保护关闭时立即阻断，保护运行时将在下次关闭前阻断。退出托盘会解除待命。是否继续？' 'Standby blocks external traffic including remote access, immediately if protection is off or before it is turned off. Exiting the tray ends standby. Continue?'
            if ([Windows.Forms.MessageBox]::Show($warning,$appName,'YesNo','Warning','Button2') -ne 'Yes') { return }
            if (!$state.Session -and !($state.ModeProtection -and $state.ModeProtection.Mode -in 'global','rule')) { Enter-ActivationHold }
            $state.Standby = $true
        }
        Prepare-ActivationHold
    } catch { [void][Windows.Forms.MessageBox]::Show($_.Exception.Message,$appName,'OK','Error') }
    Update-TrayState
})
$toggleBtn.Add_Click($toggleAction)
$toggleItem.Add_Click($toggleAction)
$applyBtn.Add_Click($refreshAction)
$applyItem.Add_Click($refreshAction)
$chkAutoMaintainCore.Add_Click({
    if ($pendingAction.Pipeline) { return }
    $legacy = $chkAutoMaintainCore.Checked -and !$script:allowCoreUpdates
    $enable = !$chkAutoMaintainCore.Checked
    if ($legacy) {
        $prompt = T '自动维护目前仅限同版。是否允许在 Clash Verge 升级后，从项目官网下载已签名的兼容核心并在保护空闲时切换？这会短时断网并重启 Clash Verge。选择“否”关闭自动维护，“取消”保留仅同版模式。' 'Allow signed core downloads after Clash Verge upgrades? Switching when idle restarts Clash Verge and interrupts networking. No disables maintenance. Cancel keeps same-build maintenance.'
        $state.CorePromptOpen = $true
        try { $choice = [Windows.Forms.MessageBox]::Show($form,$prompt,$chkAutoMaintainCore.Text,'YesNoCancel','Warning','Button3') }
        finally { $state.CorePromptOpen = $false }
        if ($choice -eq 'Cancel') { return }
        $enable = $choice -eq 'Yes'
    } elseif ($enable) {
        $copy = T '经常使用规则保护时建议开启。允许自动适配，并在 Clash Verge 更新后，从项目官网下载经过签名核验的匹配核心。仅在保护空闲且原版验证通过时切换。切换会短暂断网并重启 Clash Verge，远程连接可能中断。未知版本不更换。现在授权吗？' 'Recommended for frequent Rule use. Allow automatic setup and downloads of verified, signed companion core updates when protection is off? This briefly blocks traffic and restarts Clash Verge. Remote access may disconnect. Unsupported versions are skipped.'
        $state.CorePromptOpen = $true
        try { $allowed = [Windows.Forms.MessageBox]::Show($form,$copy,$chkAutoMaintainCore.Text,'YesNo','Warning','Button2') -eq 'Yes' }
        finally { $state.CorePromptOpen = $false }
        if (!$allowed) { return }
    }
    try {
        $preferences = Get-KillSwitchSettings
        $preferences.AutoMaintainCore = $enable
        $preferences.AllowCoreUpdates = $enable
        Save-KillSwitchSettings $preferences
        $script:allowCoreUpdates = $enable
        $chkAutoMaintainCore.Text = T '自动维护配套核心' 'Auto-maintain core'
        $chkAutoMaintainCore.Checked = $enable
        $state.MaintenanceAttempted = $false
        $state.RefreshCore = $true
        $modeRead.Generation++
        $state.LastResult = if ($enable) { T '已授权自动维护配套核心。' 'Automatic core maintenance authorized.' }
            else { T '自动维护已关闭，当前核心保持不变。' 'Auto-maintenance off. Current core unchanged.' }
        Show-ActionStage $state.LastResult
    } catch {
        [void][Windows.Forms.MessageBox]::Show($form,(T '自动维护设置保存失败，原设置保持不变。' 'Could not save auto-maintenance. Previous setting kept.'),$appName,'OK','Error')
    }
})
$coreSwitchBtn.Add_Click({
    if ($pendingAction.Pipeline) { return }
    if ($state.ActivationHold -and !$state.CoreRecoveryHold) {
        [void][Windows.Forms.MessageBox]::Show($form,(T '请先结束当前的网络待命操作，再更换配套核心。' 'Finish the current standby operation before changing cores.'),$appName,'OK','Information')
        return
    }
    $restore = $state.CoreRecoveryHold -or $state.CoreCompatibility -in 'Ready','RecoveryPending'
    $copy = if ($restore) {
        T '恢复之前保存的原核心。Clash Verge 和 TUN 会短暂重启。若官方更新已经替换原核心，程序会停止，不会覆盖更新。是否继续？' 'Restore the saved original core. Clash Verge and TUN will restart briefly. An official update will not be overwritten. Continue?'
    } else {
        T "配套核心让 Clash 切换模式时可以与 Kill Switch 同步交接规则。需要使用规则保护，或经常切换 Clash 模式时建议开启。`r`n`r`n内置支持 Clash Verge Rev 2.6.0，其他版本须下载项目签名核准的匹配核心。请先关闭敏感应用及全局、规则和常驻保护，并在电脑前操作。切换会短暂阻断联网，失败会尝试恢复原核心。Clash 更新后会检查兼容性。现在切换？" "The managed core enables synchronized protection during Clash mode changes. Use it for Rule protection or if you switch modes frequently.`r`n`r`nBuilt in for Clash Verge Rev 2.6.0. Other builds require a matching signed download. Close sensitive apps and turn off Global, Rule and always-on protection first. Use locally. This briefly blocks connectivity and restores the previous core if switching fails. Updates are checked automatically. Switch now?"
    }
    $state.CorePromptOpen = $true
    try { $allowed = [Windows.Forms.MessageBox]::Show($form,$copy,$coreSwitchBtn.Text,'YesNo','Warning','Button2') -eq 'Yes' }
    finally { $state.CorePromptOpen = $false }
    if (!$allowed) { return }
    $kind = if ($restore) {'RestoreOriginalCore'} else {'EnableManagedCore'}
    Queue-UiAction $kind (T '正在切换并核验核心…' 'Switching and verifying the core...')
})
$optionsApplyBtn.Add_Click({
    Save-UiPreferences
    if ($null -ne $state.Session) {
        Queue-UiAction 'Refresh' (T '正在解析节点并更新规则…' 'Resolving node & refreshing WFP filters...')
    } else {
        $progressLabel.ForeColor = $okGreen
        $state.LastResult = T '防护选项已保存（将在下次开启保护时生效）。' 'Options saved (will apply when protection is enabled).'
        Show-ActionStage $state.LastResult
        Update-TrayState
    }
})
function Request-ProtectionSwitch([string]$target) {
    if ($pendingAction.Pipeline -or $state.ModeUnavailable -or $state.CoreRecoveryHold) { return }
    if ($state.CoreCompatibility -ne 'Ready' -or !$state.ClientMode.Interlock -or !$state.ClientMode.Tun) {
        $state.RefreshCore = $true
        $notice = T '自动切换需要配套核心和 TUN。已保留当前保护。请检查 TUN 和「防护选项」中的配套核心状态。' 'Automatic switching requires the managed core and TUN. Current protection is unchanged. Check TUN and the core in Protection Options.'
        [void][Windows.Forms.MessageBox]::Show($form,$notice,$appName,'OK','Warning')
        return
    }
    $toGlobal = $target -eq 'global'
    if (!$toGlobal -and $state.ModeProtection.Resident) { return }
    if ($toGlobal -and (!$chkPinUpstream.Checked -or !$chkPacketLayer.Checked)) {
        [void][Windows.Forms.MessageBox]::Show($form,(T '请在防护选项开启上游 IP 锁定和包层拦截。现有保护保持不变。' 'Enable upstream IP pinning and packet lock first. Current protection is unchanged.'),$appName,'OK','Warning')
        return
    }
    $title = if ($toGlobal) { T '切换到全局保护' 'Switch to Global' } else { T '切换到规则保护' 'Switch to Rule' }
    $notice = T '切换时将暂时断网，通过 Clash Verge 托盘更改模式并关闭旧连接。不会重启客户端、服务或核心。节点和新保护核验通过后才恢复联网，失败时保持阻断。继续吗？' 'Switch through the Verge tray without restarting the app, service or core? Traffic is blocked and existing connections are closed. Access resumes only after the node and new protection are verified.'
    if ([Windows.Forms.MessageBox]::Show($form,$notice,$title,'YesNo','Warning','Button2') -ne 'Yes') { return }
    if ($toGlobal) {
        Queue-UiAction 'SelectGlobalProtection' (T '正在阻断联网并切换到全局保护…' 'Blocking traffic and switching to Global...')
    } else {
        Queue-UiAction 'SelectRuleProtection' (T '正在阻断联网并切换到规则保护…' 'Blocking traffic and switching to Rule...') -SwitchVergeMode
    }
}
$modeBtn.Add_Click({
    if ($pendingAction.Pipeline) { return }
    if ($state.ModeProtection.Mode -eq 'rule') { Request-ProtectionSwitch 'global'; return }
    if ($state.Session -or $state.ModeProtection.Mode -eq 'global' -or
        ($state.ClientMode.Mode -eq 'global' -and $state.CoreCompatibility -eq 'Ready')) { Request-ProtectionSwitch 'rule'; return }
    if ($state.CoreCompatibility -eq 'Ready' -and $state.ClientMode.Interlock -and !$state.CoreRecoveryHold) { Start-RulePlan 'Ready' }
    else { Queue-UiAction 'CheckRuleCore' (T '正在检查规则保护所需的核心…' 'Checking the core for Rule protection...') }
})
$retryModeBtn.Add_Click({
    if ($state.ModeProtection.Mode -in 'global','rule') { Request-ProtectionSwitch $state.ModeProtection.Mode }
})
$validateBtn.Add_Click({ Queue-UiAction 'Validate' (T '正在校验规则…' 'Validating WFP filters...') })
$probeBtn.Add_Click({ Queue-UiAction 'Probe' (T '正在检查 HTTPS 连通性…' 'Probing HTTPS connectivity...') })
$probeItem.Add_Click({ & $showWindow; $tabs.SelectedTab = $diagnosticsPage; Queue-UiAction 'Probe' (T '正在检查 HTTPS 连通性…' 'Probing HTTPS connectivity...') })
$auditBtn.Add_Click({ Queue-UiAction 'Audit' (T '正在读取防火墙子层…' 'Auditing WFP sublayers...') })
$openItem.Add_Click($showWindow)
$trayIcon.Add_DoubleClick($showWindow)
$trayIcon.Add_MouseClick({
    param($sender, $eventArgs)
    if ($eventArgs.Button -eq [Windows.Forms.MouseButtons]::Left) { & $showWindow }
})
$form.Add_KeyDown({
    param($sender, $eventArgs)
    if ($eventArgs.KeyCode -eq 'Escape') {
        $eventArgs.SuppressKeyPress = $true
        $form.Hide()
    }
})
$copyBtn.Add_Click({
    try {
        $report = @("$appName v$appVersion", $clientInfoLabel.Text, $statusLabel.Text, $statusHint.Text, $upstreamLabel.Text, $auditLabel.Text, $state.LastResult)
        [Windows.Forms.Clipboard]::SetText(($report -join [Environment]::NewLine))
        $progressLabel.ForeColor = [Drawing.SystemColors]::ControlText
        Show-ActionStage (T '诊断摘要已复制。' 'Diagnostics copied.')
    } catch {
        [void][Windows.Forms.MessageBox]::Show($_.Exception.Message, $appName, 'OK', 'Warning')
    }
})
$checkUpdateAction = {
    $repoReleasesUrl = 'https://github.com/makelifeasier/mihomo-kill-switch-windows/releases'
    $apiUrl = 'https://api.github.com/repos/makelifeasier/mihomo-kill-switch-windows/releases/latest'
    $progressLabel.ForeColor = $textPrimary
    Show-ActionStage (T '正在检查更新…' 'Checking for updates...')
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $rel = Invoke-RestMethod -Uri $apiUrl -TimeoutSec 6 -Headers @{ 'User-Agent' = "Clash-Kill-Switch/$appVersion" } -ErrorAction Stop
        $latestTag = ($rel.tag_name -replace '^v', '').Trim()
        $curVer = [version]($appVersion -replace '-.*$', '')
        $latVer = $null
        if (-not [version]::TryParse($latestTag, [ref]$latVer)) {
            $state.LastResult = T "无法比较版本标签（$latestTag）。" "Cannot compare release tag ($latestTag)."
            $progressLabel.ForeColor = $warnAmber
            Show-ActionStage $state.LastResult
            [void][Windows.Forms.MessageBox]::Show($state.LastResult, $appName, 'OK', 'Warning')
        } elseif ($latVer -gt $curVer -or ($latVer -eq $curVer -and $appVersion.Contains('-'))) {
            $state.LastResult = T "发现新版本 v$latestTag。" "New version v$latestTag available."
            $progressLabel.ForeColor = $accentBlue
            Show-ActionStage $state.LastResult
            if ([Windows.Forms.MessageBox]::Show((T "发现新版本 v$latestTag（当前 v$appVersion）。`n是否打开 GitHub 发布页下载？" "New version v$latestTag is available (current v$appVersion).`nOpen GitHub Releases to download?"), $appName, 'YesNo', 'Information') -eq 'Yes') {
                $targetUrl = if ($rel.html_url) { $rel.html_url } else { $repoReleasesUrl }
                Start-Process $targetUrl
            }
        } else {
            $state.LastResult = T "当前已是最新版本 v$appVersion。" "You are on the latest version v$appVersion."
            $progressLabel.ForeColor = $okGreen
            Show-ActionStage $state.LastResult
            [void][Windows.Forms.MessageBox]::Show((T "当前已是最新版本 v$appVersion。" "You are on the latest version v$appVersion."), $appName, 'OK', 'Information')
        }
    } catch {
        $state.LastResult = T '无法访问发布信息（仓库可能为私有或离线）。' 'Cannot reach release info (repo may be private or offline).'
        $progressLabel.ForeColor = $warnAmber
        Show-ActionStage $state.LastResult
        if ([Windows.Forms.MessageBox]::Show((T "无法获取最新版本信息（$($_.Exception.Message)）。`n是否打开 GitHub 发布页查看？" "Could not fetch release info ($($_.Exception.Message)).`nOpen GitHub Releases page?"), $appName, 'YesNo', 'Warning') -eq 'Yes') {
            Start-Process $repoReleasesUrl
        }
    }
}
$checkUpdateBtn.Add_Click($checkUpdateAction)
$updateItem.Add_Click($checkUpdateAction)

$restartItem.Add_Click({
    if ($state.ActivationHold -or $null -ne $state.Session) {
        [void][Windows.Forms.MessageBox]::Show((T '请先关闭保护后再重启托盘，避免无保护空窗。' 'Please disable protection before restarting the tray.'), $appName, 'OK', 'Warning')
        return
    }
    $appExitWarning = if (Get-Command Get-AppProtectionExitWarning -ErrorAction SilentlyContinue) { Get-AppProtectionExitWarning } else { $null }
    if ($appExitWarning) {
        [void][Windows.Forms.MessageBox]::Show($appExitWarning + (T ' 请先切换为服务托管再重启托盘。' ' Switch to service hosting before restarting the tray.'), $appName, 'OK', 'Warning')
        return
    }
    $sysPsR = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $trayEntry = Join-Path $PSScriptRoot 'TrayEntry.ps1'
    $scriptTarget = if (Test-Path -LiteralPath $trayEntry -PathType Leaf) { $trayEntry } else { Join-Path $PSScriptRoot 'Clash-Kill-Switch.ps1' }
    $launchCmd = if ($scriptTarget -eq $trayEntry) { "Start-Sleep -Milliseconds 800; & '$scriptTarget'" } else { "Start-Sleep -Milliseconds 800; & '$scriptTarget' -Tray" }
    try {
        Start-Process -FilePath $sysPsR -ArgumentList @('-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-Command', $launchCmd) -WindowStyle Hidden
        $state.Exiting = $true
        $form.Close()
    } catch {
        [void][Windows.Forms.MessageBox]::Show((T "重启托盘失败：$($_.Exception.Message)" "Could not restart the tray: $($_.Exception.Message)"), $appName, 'OK', 'Error')
    }
})

$exitItem.Add_Click({
    if (($state.Session -or $state.ActivationHold -or $state.ModeProtection.Resident) -and [Windows.Forms.MessageBox]::Show(
            $(if ($state.ModeProtection.Resident) { T '退出后常驻保护仍会阻断外网。确定退出吗？' 'Always-on protection will keep external traffic blocked. Exit?' } else { T '退出后会撤销当前托盘会话的保护。确定退出吗？' 'Exiting removes protection for this tray session. Exit?' }), $appName, 'YesNo', 'Warning',
            'Button2') -ne 'Yes') { return }
    $appExitWarning = if (Get-Command Get-AppProtectionExitWarning -ErrorAction SilentlyContinue) { Get-AppProtectionExitWarning } else { $null }
    if ($appExitWarning -and [Windows.Forms.MessageBox]::Show(
            $appExitWarning + (T ' 确定退出吗？' ' Exit anyway?'), $appName, 'YesNo', 'Warning', 'Button2') -ne 'Yes') { return }
    $state.Exiting = $true
    $form.Close()
})
$form.Add_FormClosing({
    param($sender, $eventArgs)
    if (!$state.Exiting -and $eventArgs.CloseReason -eq 'UserClosing') {
        $eventArgs.Cancel = $true
        $form.Hide()
    }
})

function Resume-ModeTransitionNetwork {
    if ($null -eq $state.ModeTransitionHold) { return }
    $state.ModeTransitionHold.Dispose()
    $state.ModeTransitionHold = $null
}

$watcherPollTimer = [Windows.Forms.Timer]::new()
$watcherPollTimer.Interval = 200
$completeDriftCheck = {
    if ($null -eq $watcherPending.Pipeline -or !$watcherPending.Async.IsCompleted) { return }
    $watcherPollTimer.Stop()
    $p = $watcherPending.Pipeline
    $async = $watcherPending.Async
    $gen = $watcherPending.Generation
    $watcherPending.Pipeline = $null
    $watcherPending.Async = $null
    $driftNow = $false
    $modeConflict = $false
    $verified = $false
    $reasonNow = ''
    try {
        $items = $p.EndInvoke($async)
        if ($p.Streams.Error.Count) {
            $driftNow = $true
            $reasonNow = T "无法读取本地 Clash 控制器状态：$($p.Streams.Error[0])" "Could not read the local Clash controller: $($p.Streams.Error[0])"
        } elseif ($items -and $items.Count -gt 0) {
            $res = $items[-1]
            if ($res.Drifted -isnot [bool]) { throw 'Invalid controller state.' }
            $driftNow = [bool]$res.Drifted
            $modeConflict = [bool]$res.ModeConflict
            $verified = !$driftNow
            $reasonNow = [string]$res.Reason
        } else { throw 'No controller result.' }
    } catch {
        $driftNow = $true
        $reasonNow = T "无法读取本地 Clash 控制器状态：$($_.Exception.Message)" "Could not read the local Clash controller: $($_.Exception.Message)"
    } finally {
        $p.Dispose()
    }
    if ($null -eq $state.Session -or $null -ne $pendingAction.Pipeline -or $gen -ne $state.SessionGeneration) {
        Close-IdleDriftWatcher
        return
    }
    try {
        if ($modeConflict -and $null -eq $state.ModeTransitionHold) {
            $state.ModeTransitionHold = [ClashKillSwitch]::HoldForModeTransition($false)
        } elseif ($verified) {
            Resume-ModeTransitionNetwork
        }
    } catch {
        $driftNow = $true
        $reasonNow = T "无法更新模式联锁：$($_.Exception.Message)" "Could not update mode interlock: $($_.Exception.Message)"
    }
    if ($null -ne $state.ModeTransitionHold -and $driftNow) {
        $reasonNow = T '全局保护与 Clash Verge 的模式不匹配，网络已断开。请将 Clash Verge 切回 Global。' 'Global Protection and Clash Verge disagree. Network is held. Return Clash Verge to Global.'
    }
    $changed = ($driftNow -ne $state.ControllerDrift) -or ($driftNow -and ($reasonNow -ne $state.ControllerDriftReason))
    if ($changed) {
        $state.ControllerDrift = $driftNow
        $state.ControllerDriftReason = if ($driftNow) { $reasonNow } else { '' }
        Update-TrayState
        if ($driftNow) {
            $trayIcon.ShowBalloonTip(4500, $appName, $state.ControllerDriftReason, 'Warning')
        }
    }
}
$watcherPollTimer.Add_Tick($completeDriftCheck)

# Read-only watcher: 3s TUN health check + throttled 9s (every 3rd tick) Mihomo controller mode/upstream drift check.
$tunTimer = [Windows.Forms.Timer]::new()
$tunTimer.Interval = 3000
$tunTimer.Add_Tick({
    & $completeDriftCheck
    if ($null -ne $pendingAction.Pipeline -or $null -eq $state.Session -or $state.TunIfIndex -eq 0) { return }
    try {
        $cur = [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() |
            Where-Object Name -eq $TunAlias | Select-Object -First 1
        $ipv4 = if ($cur) { $cur.GetIPProperties().GetIPv4Properties() }
        $changedNow = ($null -eq $ipv4 -or $cur.OperationalStatus -ne 'Up' -or
            [uint32]$ipv4.Index -ne $state.TunIfIndex)
    } catch [Net.NetworkInformation.NetworkInformationException] {
        $changedNow = $true
    }
    if ($changedNow -ne $state.TunChanged) {
        $state.TunChanged = $changedNow
        Update-TrayState
        if ($changedNow -and !$form.Visible) {
            $trayIcon.ShowBalloonTip(4500, $appName, (T 'TUN 已断开或重建。恢复后打开面板刷新节点。' 'TUN disconnected or recreated. Open panel to refresh.'), 'Warning')
        }
    }

    $state.ControllerCheckTick++
    if ($state.ActiveSettings -and $state.ControllerCheckTick % 3 -eq 0 -and $null -eq $watcherPending.Pipeline) {
        $active = $state.ActiveSettings
        $requiredTun = if ($MihomoConfig) { $TunAlias } else { '' }
        $p = [PowerShell]::Create()
        try {
            $p.Runspace = Get-DriftWatcherRunspace
            [void]$p.AddScript({
                param($pinUpstream, $fingerprint, $extraIps, $blockIpv6, $requiredTunName)
                Test-MihomoControllerDrift ([bool]$pinUpstream) ([string]$fingerprint) ([string[]]$extraIps) ([bool]$blockIpv6) ([string]$requiredTunName) $script:IsZh
            }.ToString()).AddArgument([bool]$active.PinUpstreamIps).AddArgument([string]$state.UpstreamFingerprint).AddArgument([string[]]$active.ExtraAllowedIps).AddArgument([bool]$active.BlockPhysicalIpv6).AddArgument([string]$requiredTun)
            $watcherPending.Pipeline = $p
            $watcherPending.Async = $p.BeginInvoke()
            $watcherPending.Generation = $state.SessionGeneration
            $watcherPollTimer.Start()
        } catch {
            $p.Dispose()
            $reasonNow = T "无法启动控制器漂移巡检：$($_.Exception.Message)" "Could not start the controller drift check: $($_.Exception.Message)"
            if (!$state.ControllerDrift -or $state.ControllerDriftReason -ne $reasonNow) {
                $state.ControllerDrift = $true
                $state.ControllerDriftReason = $reasonNow
                Update-TrayState
                $trayIcon.ShowBalloonTip(4500, $appName, $state.ControllerDriftReason, 'Warning')
            }
        }
    }
})

$script:AutoEnableAttempted = $false
$form.Add_Shown({
    if (!$AutoEnable -or $script:AutoEnableAttempted) { return }
    $script:AutoEnableAttempted = $true
    if ($null -ne $state.Session -or $null -ne $pendingAction.Pipeline) { return }
    if (($chkPinUpstream.Checked -and $chkPacketLayer.Checked) -or (Test-TunReady)) {
        Queue-UiAction 'Enable' (T '正在自动开启保护…' 'Auto-enabling protection...')
    } else {
        $progressLabel.ForeColor = [Drawing.Color]::DarkOrange
        $state.LastResult = T '未自动开启：TUN 尚未就绪，请先启用 Clash TUN 后手动开启保护。' 'Not auto-enabled: Clash TUN not ready yet.'
        Show-ActionStage $state.LastResult
        $trayIcon.ShowBalloonTip(4500, $appName, $state.LastResult, 'Warning')
    }
})

. (Join-Path $PSScriptRoot 'DesktopIntegration.ps1')
Initialize-DesktopIntegration
$appProtectionScript = Join-Path $PSScriptRoot 'AppProtection.ps1'
if (Test-Path -LiteralPath $appProtectionScript -PathType Leaf) {
    . $appProtectionScript
    Initialize-AppProtection
} else {
    # Legacy portable layout without the application protection components: Global Protection only.
    $tabs.TabPages.Remove($appProtectionPage)
}

$modeRead = @{ Runspace = $null; Pipeline = $null; Async = $null; Generation = 0; RequestGeneration = -1 }
$modeTimer = [Windows.Forms.Timer]::new()
$modeTimer.Interval = 1200
$modeTimer.Add_Tick({
    Complete-TrayWorkerWarmup
    if (!$modeRead.Pipeline) {
        if ($pendingAction.Pipeline) { return }
        if (!$modeRead.Runspace) { $modeRead.Runspace = New-CoreHelperRunspace $false }
        $pipeline = [PowerShell]::Create()
        try {
            $pipeline.Runspace = $modeRead.Runspace
            [void]$pipeline.AddScript('param($managed,$refresh) Get-ModeReadback $managed $refresh').AddArgument($managedModeInstalled).AddArgument($state.RefreshCore)
            $modeRead.RequestGeneration = $modeRead.Generation
            $modeRead.Async = $pipeline.BeginInvoke()
            $modeRead.Pipeline = $pipeline
        } catch { $pipeline.Dispose() }
        return
    }
    if (!$modeRead.Async.IsCompleted) { return }
    try {
        $items = $modeRead.Pipeline.EndInvoke($modeRead.Async)
        if ($pendingAction.Pipeline -or $modeRead.RequestGeneration -ne $modeRead.Generation) { return }
        if ($modeRead.Pipeline.Streams.Error.Count -or !$items.Count -or !$items[-1].Client) { throw 'Mode check unavailable.' }
        $previous = $state.ModeProtection
        $snapshot = $items[-1]
        $state.ClientMode = $snapshot.Client
        if ($snapshot.CoreCompatibility) {
            if ($snapshot.CoreCompatibility -eq 'Changed' -and $state.CoreCompatibility -ne 'Changed') {
                $state.LastResult = T '检测到 Clash 核心已更新或更换，请到「防护选项」检查配套核心。' 'Clash core changed. Check the managed core in Protection Options.'
                $progressLabel.ForeColor = $warnAmber
                Show-ActionStage $state.LastResult
            }
            $state.CoreCompatibility = $snapshot.CoreCompatibility
            $state.RefreshCore = $false
            if ($snapshot.CoreCompatibility -in 'Ready','Stock') { $state.MaintenanceAttempted = $false }
        }
        $state.ModeUnavailable = $snapshot.Unavailable
        if (!$snapshot.Unavailable) { $state.ModeProtection = $snapshot.Policy }
        $current = $state.ModeProtection
        if ($current.Held -and (!$previous -or !$previous.Held)) {
            $message = if ($current.Mode -eq 'global') {
                T '全局保护已断开网络。请检查代理客户端的全局模式和 TUN。' 'Network blocked. Check Global mode and TUN in your client.'
            } else { (Get-RuleDisplay $current $state.ClientMode).Hint }
            $trayIcon.ShowBalloonTip(4500, $appName, $message, 'Warning')
        }
        Update-TrayState
        if ($state.NextCoreRetry -and [datetime]::UtcNow -ge $state.NextCoreRetry) {
            $state.MaintenanceAttempted = $false
            $state.NextCoreRetry = $null
        }
        if (Test-CoreMaintenanceDue $snapshot) {
            $state.NextCoreRetry = $null
            $state.MaintenanceAttempted = $true
            Queue-UiAction 'MaintainManagedCore' (T '正在检查并适配已核准的配套核心…' 'Checking and adapting the approved core...')
        } else {
            Start-TrayWorkerWarmup $snapshot
        }
    } catch {
        if (!$pendingAction.Pipeline -and $modeRead.RequestGeneration -eq $modeRead.Generation) {
            $state.ClientMode = $null
            $state.ModeUnavailable = $managedModeInstalled
            Update-TrayState
        }
    }
    finally {
        $modeRead.Pipeline.Dispose()
        $modeRead.Pipeline = $null
        $modeRead.Async = $null
    }
})

try {
    Update-TrayState
    $trayIcon.Visible = $true
    # Bounds are authored at 96 DPI. Scale once after all controls have been attached.
    $graphics = [Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
    try {
        $form.Scale([Drawing.SizeF]::new($graphics.DpiX / 96.0, $graphics.DpiY / 96.0))
    } finally {
        $graphics.Dispose()
    }
    $fontSelector.DropDownWidth = $previewLabel.Width
    $form.ResumeLayout($true)
    $modeTimer.Start()
    Prepare-ActivationHold
    [Windows.Forms.Application]::Run($form)
} finally {
    if (Get-Command Stop-AppProtectionUi -ErrorAction SilentlyContinue) { Stop-AppProtectionUi }
    $modeTimer.Stop()
    $modeTimer.Dispose()
    Complete-TrayWorkerWarmup -Shutdown
    if ($modeRead.Pipeline) { $modeRead.Pipeline.Dispose() }
    if ($modeRead.Runspace) { $modeRead.Runspace.Dispose() }
    $autoTaskTimer.Stop()
    $autoTaskTimer.Dispose()
    $ringDismissTimer.Stop()
    $ringDismissTimer.Dispose()
    $actionTimer.Stop()
    $actionTimer.Dispose()
    $watcherPollTimer.Stop()
    $watcherPollTimer.Dispose()
    $tunTimer.Stop()
    $tunTimer.Dispose()
    $trayIcon.Visible = $false
    $trayIcon.Dispose()
    if ($appIcon) { $appIcon.Dispose() }
    if ($headerIconBmp) { $headerIconBmp.Dispose() }
    $menu.Dispose()
    $detailsTip.Dispose()
    $form.Dispose()
    if ($previewState.Font) { $previewState.Font.Dispose() }
    $uiFont.Dispose()
    try {
        if ($watcherPending.Pipeline) {
            try { [void]$watcherPending.Pipeline.EndInvoke($watcherPending.Async) }
            catch { }
            finally { $watcherPending.Pipeline.Dispose() }
        }
        if ($pendingAction.Pipeline) {
            try { [void]$pendingAction.Pipeline.EndInvoke($pendingAction.Async) }
            catch { }
            finally { $pendingAction.Pipeline.Dispose() }
        }
        if ($workerLifetime.Runspace -and ($workerState.Session -or $workerState.Lock)) {
            $cleanup = [PowerShell]::Create()
            $cleanup.Runspace = $workerLifetime.Runspace
            try {
                if ($state.ModeProtection -and $state.ModeProtection.Mode -eq 'global' -and $workerState.Session) {
                    # Keep the service-owned packet gate before releasing the tray-owned Global filters.
                    [void]$cleanup.AddScript('Invoke-ModeProtectionBroker hold').Invoke()
                    if ($cleanup.Streams.Error.Count) { throw [string]$cleanup.Streams.Error[0] }
                    $cleanup.Commands.Clear()
                }
                [void]$cleanup.AddScript($runWorkerAction.ToString()).AddArgument('Disable').AddArgument($null).Invoke()
                if ($cleanup.Streams.Error.Count) { throw [string]$cleanup.Streams.Error[0] }
            } finally { $cleanup.Dispose() }
        }
    } finally {
        if ($state.PreparedActivation) { $state.PreparedActivation.Dispose() }
        try { Exit-ActivationHold } catch { }
        try { Resume-ModeTransitionNetwork } catch { }
        if ($watcherLifetime.Runspace) { $watcherLifetime.Runspace.Dispose() }
        if ($workerLifetime.Runspace) { $workerLifetime.Runspace.Dispose() }
    }
}
