# Windows Forms controls and status rendering. Loaded in the tray scope after path validation.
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
# A taskbar-less minimized form otherwise leaves a caption on the desktop.
$form.Add_Resize({
    if ($this.WindowState -eq [Windows.Forms.FormWindowState]::Minimized) { $this.Hide() }
})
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
默认关闭。启用后，系统启动和保护交接期间会阻断外网。关闭模式保护会转入断网待命，直到重新开启并核验通过。请在本机操作，首次开启前暂停敏感传输。

使用配套核心并开启 TUN 后，在本程序或 Clash Verge 切换规则和全局时，常驻保护会随之切换。全局只允许锁定的上游。规则由已核验的核心分流，DIRECT 目标能看到直连地址。两种常驻模式均阻断物理网卡 IPv6 直连。切换到直连模式、TUN 异常或核验失败时不会自动放行。

待命会断开远程连接。可在首页关闭常驻，或从开始菜单运行「解除常驻严格保护」。也可使用管理员安装包的 --emergency-release-resident。其他保护仍需分别关闭。
"@
$residentEnglish = @"
Off by default. Blocks traffic at boot and during handoff. Turning off mode protection enters offline standby. Use locally and pause sensitive transfers before first activation.

With the managed core and TUN, switching between Rule and Global in either app switches protection too. Global pins the upstream. In Rule, the approved core can use DIRECT, exposing your direct address to those sites. Both block physical IPv6. Direct mode, TUN failure or failed verification cannot unlock a handoff.

Standby disconnects remote access. Turn off always-on here or use Release Resident Strict Protection in Start. Setup also accepts --emergency-release-resident as administrator. Other protections remain separate.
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
$optsGroup.SetBounds(12, 5, 548, 352)
$optionsPage.Controls.Add($optsGroup)

$coreOptsCard = [Windows.Forms.Panel]::new()
$coreOptsCard.SetBounds(2, 4, 542, 210)
Set-CardChrome $coreOptsCard
$optsGroup.Controls.Add($coreOptsCard)
$coreSwitchBtn = [Windows.Forms.Button]::new()
$coreSwitchBtn.Text = T '一键启用配套核心' 'Enable Managed Core'
Set-SecondaryButtonStyle $coreSwitchBtn
$coreSwitchBtn.SetBounds(340, 5, 190, 27)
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
$packetHint.AutoEllipsis = $true
$packetHint.UseMnemonic = $false
$packetHint.ForeColor = $textMuted
$packetHint.Font = (New-AppearanceFont $appearance.Font $secondaryFontSize $script:IsZh)
$packetHint.Text = T '传输层和 IP 包层拦截需要锁定上游 IP。' 'Transport & IP packet blocking requires upstream IP pinning.'
$packetHint.SetBounds(34, 83, 496, 20)
$coreOptsCard.Controls.Add($packetHint)

$chkBlockIpv6 = [Windows.Forms.CheckBox]::new()
$chkBlockIpv6.Text = T '全局保护固定拦截 IPv6 直连与局域网 DNS 直连' 'Global always blocks direct IPv6 and LAN DNS'
$chkBlockIpv6.Checked = $true
$chkBlockIpv6.Enabled = $false
$chkBlockIpv6.SetBounds(14, 105, 518, 22)
$coreOptsCard.Controls.Add($chkBlockIpv6)

$chkAllowLan = [Windows.Forms.CheckBox]::new()
$chkAllowLan.Text = T '允许局域网直连（仍拦截 53 端口 DNS）' 'Allow LAN direct traffic (still blocks DNS port 53)'
$chkAllowLan.Checked = [bool]$savedSettings.AllowLan
$chkAllowLan.SetBounds(14, 130, 518, 22)
$coreOptsCard.Controls.Add($chkAllowLan)

$extraLabel = [Windows.Forms.Label]::new()
$extraLabel.Text = T '额外放行 IP / CIDR（可选，用逗号或空格分隔）' 'Extra allowed IPs / CIDRs (optional, comma or space separated)'
$extraLabel.ForeColor = $textMuted
$extraLabel.Font = (New-AppearanceFont $appearance.Font $secondaryFontSize $script:IsZh)
$extraLabel.SetBounds(14, 154, 514, 21)
$coreOptsCard.Controls.Add($extraLabel)

$extraBox = [Windows.Forms.TextBox]::new()
$extraBox.Text = ($savedSettings.ExtraAllowedIps -join ', ')
$extraBox.BorderStyle = 'FixedSingle'
$extraBox.SetBounds(14, 176, 514, 24)
$extraBox.AccessibleName = T '额外放行 IP 或 CIDR' 'Extra allowed IPs or CIDRs'
$coreOptsCard.Controls.Add($extraBox)

$autoStartTaskName = 'ClashKillSwitch-AutoStart'
# Windows may take seconds to answer. Keep both controls read-only until the background read completes.
$startupCard = [Windows.Forms.Panel]::new()
$startupCard.SetBounds(2, 220, 542, 96)
Set-CardChrome $startupCard
$optsGroup.Controls.Add($startupCard)

$chkAutoStart = [Windows.Forms.CheckBox]::new()
$chkAutoStart.Text = T '登录 Windows 时自动启动托盘（高权限计划任务）' 'Auto-start tray at sign-in (elevated task)'
$chkAutoStart.Enabled = $false
$chkAutoStart.SetBounds(14, 6, 518, 24)
$startupCard.Controls.Add($chkAutoStart)

$chkAutoEnableOnStart = [Windows.Forms.CheckBox]::new()
$chkAutoEnableOnStart.Text = T '登录后尝试开启保护（严格模式失败时保留已有阻断）' 'Try protection at sign-in (keep existing strict block on failure)'
$chkAutoEnableOnStart.Enabled = $false
$chkAutoEnableOnStart.SetBounds(34, 34, 498, 24)
$startupCard.Controls.Add($chkAutoEnableOnStart)

$optionsApplyBtn = [Windows.Forms.Button]::new()
$optionsApplyBtn.Text = T '应用更改' 'Apply Changes'
Set-SecondaryButtonStyle $optionsApplyBtn
$optionsApplyBtn.SetBounds(370, 322, 174, 30)
$optsGroup.Controls.Add($optionsApplyBtn)

# These settings persist independently of the active proxy and the tray.
function Open-PrivacyPanel([bool]$IPv6) {
    try {
        $path = Join-Path $PSScriptRoot 'MihomoPrivacy.exe'
        $file = Get-Item -LiteralPath $path -Force -ErrorAction Stop
        if (($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or !(Test-ProtectedExecutablePath $path -RequireTrustedAncestors)) {
            throw 'Unexpected privacy panel path.'
        }
        $parameters = @(if ($script:IsZh) { '--zh' } else { '--en' })
        if ($IPv6) { $parameters += '--ipv6' }
        Start-Process -FilePath $path -WorkingDirectory $PSScriptRoot -ArgumentList $parameters -WindowStyle Normal -ErrorAction Stop
    } catch {
        [void][Windows.Forms.MessageBox]::Show($form,(T '无法打开隐私保护，请检查安装。' 'Cannot open Privacy. Check your installation.'),$appName,'OK','Warning')
    }
}
$browserPrivacyBtn = [Windows.Forms.Button]::new()
$browserPrivacyBtn.Text = T '浏览器隐私保护' 'Browser privacy'
Set-SecondaryButtonStyle $browserPrivacyBtn
$browserPrivacyBtn.SetBounds(2, 322, 174, 30)
$browserPrivacyBtn.Add_Click({ Open-PrivacyPanel $false })
$optsGroup.Controls.Add($browserPrivacyBtn)
$ipv6PrivacyBtn = [Windows.Forms.Button]::new()
$ipv6PrivacyBtn.Text = T 'IPv6 防护策略' 'IPv6 protection'
Set-SecondaryButtonStyle $ipv6PrivacyBtn
$ipv6PrivacyBtn.SetBounds(186, 322, 174, 30)
$ipv6PrivacyBtn.Add_Click({ Open-PrivacyPanel $true })
$optsGroup.Controls.Add($ipv6PrivacyBtn)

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

$diagnoseBtn = [Windows.Forms.Button]::new()
$diagnoseBtn.Text = T '一键诊断' 'Local Diagnosis'
Set-SecondaryButtonStyle $diagnoseBtn
$diagnoseBtn.SetBounds(14, 148, 264, 38)
$diagnosticsPage.Controls.Add($diagnoseBtn)
$recoverBtn = [Windows.Forms.Button]::new()
$recoverBtn.Text = T '安全恢复 TUN…' 'Safe TUN Recovery...'
Set-SecondaryButtonStyle $recoverBtn
$recoverBtn.SetBounds(294, 148, 264, 38)
$diagnosticsPage.Controls.Add($recoverBtn)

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
$validateBtn.SetBounds(14, 200, 170, 38)
$diagnosticsPage.Controls.Add($validateBtn)
$probeBtn = [Windows.Forms.Button]::new()
Set-SecondaryButtonStyle $probeBtn
$probeBtn.SetBounds(201, 200, 170, 38)
$diagnosticsPage.Controls.Add($probeBtn)
$auditBtn = [Windows.Forms.Button]::new()
$auditBtn.Text = T '刷新规则巡检' 'Refresh Audit'
Set-SecondaryButtonStyle $auditBtn
$auditBtn.SetBounds(388, 200, 170, 38)
$diagnosticsPage.Controls.Add($auditBtn)
$copyBtn = [Windows.Forms.Button]::new()
$copyBtn.Text = T '复制诊断信息' 'Copy Diagnostics'
Set-SecondaryButtonStyle $copyBtn
$copyBtn.SetBounds(14, 250, 170, 34)
$diagnosticsPage.Controls.Add($copyBtn)

$checkUpdateBtn = [Windows.Forms.Button]::new()
$checkUpdateBtn.Text = T '检查更新' 'Check Updates'
Set-SecondaryButtonStyle $checkUpdateBtn
$checkUpdateBtn.SetBounds(201, 250, 170, 34)
$diagnosticsPage.Controls.Add($checkUpdateBtn)
$eventsBtn = [Windows.Forms.Button]::new()
$eventsBtn.Text = T '拦截与保护记录' 'Block History'
Set-SecondaryButtonStyle $eventsBtn
$eventsBtn.SetBounds(388, 250, 170, 34)
$diagnosticsPage.Controls.Add($eventsBtn)
$eventsBtn.Add_Click({ Start-LocalRead 'Blocks' })

function Get-BlockReason([string]$code) {
    switch -CaseSensitive ($code) {
        global { T '全局保护 · 出站连接未命中放行规则。检查 TUN、固定节点和允许的网络范围。' 'Global · No outbound permission. Check TUN, the pinned node and network scope.' }
        global_transport4 { T '全局保护 · IPv4 传输未获放行。检查实际网卡、TUN 和上游锁定。' 'Global · IPv4 transport blocked. Check the interface, TUN and upstream pin.' }
        global_transport6 { T '全局保护 · IPv6 传输受限。检查目标是否只有 IPv6 地址。' 'Global · IPv6 transport blocked. Check whether the destination is IPv6-only.' }
        global_packet4 { T '全局保护 · IPv4 数据包未命中放行规则。检查上游地址是否改变，待保护就绪后重连。' 'Global · IPv4 packet blocked. Check for upstream address changes and reconnect once ready.' }
        global_packet6 { T '全局保护 · IPv6 数据包被拦。检查 TUN 路由以及目标是否支持 IPv4。' 'Global · IPv6 packet blocked. Check TUN routing and IPv4 availability.' }
        global_dns { T '全局 DNS 防护 · 拦截了直连 53 端口的解析请求。检查代理 DNS 接管。' 'Global DNS · Direct port 53 traffic blocked. Check proxy DNS handling.' }
        resident { T '常驻严格保护 · 未取得联网许可。检查服务、TUN 和节点，待首页确认接管后重试。' 'Always-on · No online permit. Check service, TUN and node. Retry once protection is ready.' }
        transition { T '切换或待命 · 联网被暂时阻断。在首页确认模式、核心和 TUN 已就绪后重试。' 'Transition or standby · Access held. Check mode, core and TUN on Home before retrying.' }
        rule { T '规则保护 · 连接未通过允许的接口或程序。检查应用是否绑定了物理网卡，确认 TUN 路由。' 'Rule · Interface or program not allowed. Check physical adapter binding and TUN routes.' }
        rule_ipv6 { T '规则保护 · 物理网卡 IPv6 受到限制。检查隧道路由和目标的 IPv4 支持。' 'Rule · Physical IPv6 restricted. Check tunnel routes and destination IPv4 support.' }
        browser { T '浏览器严格保护 · 该程序的 UDP 被拦，可能影响通话和 HTTP/3。检查服务能否改用 TCP 或中继。' 'Strict browser · UDP blocked. Calls or HTTP/3 may be affected. Check TCP or relay support.' }
        app { T '指定应用 · 连接超出应用许可，或临时授权未生效。检查应用代理端口及严格核验结果。' 'App · Connection outside the permitted scope or no active grant. Check the local proxy port and verification.' }
        proxy { T '专用代理 · 入站连接未获放行。检查监听地址及应用的本地代理设置。' 'Dedicated proxy · Inbound access denied. Check the listener and local proxy settings.' }
        proxy_hop { T '专用代理 · 未获准连接这个首跳。检查上游地址、端口与当前授权。' 'Dedicated proxy · First hop not permitted. Check upstream address, port and current grant.' }
        proxy_port { T '代理端口保护 · 访问者无此端口的使用许可。检查程序身份、监听端口和授权。' 'Proxy port · Caller not allowed. Check app identity, listener port and grant.' }
        system_dns { T '系统 DNS · 解析服务出站受限。核对专用解析器是否在本机 53 端口监听。' 'System DNS · Resolver egress restricted. Check the dedicated loopback listener on port 53.' }
        dns_port { T '专用 DNS 端口 · 请求未获许可。检查系统 DNS 客户端及专用解析服务。' 'DNS port · Request not permitted. Check the Windows DNS client and dedicated resolver.' }
        account { T '专用账户隔离 · 该身份无此连接许可。核对登录账户、主程序及受管启动状态。' 'Account isolation · Identity not permitted. Check the account, executable and managed launch.' }
        guest { T '整台客机隔离 · 其他账户和服务同样受限。请在客机本地控制台核对受管应用。' 'Guest isolation · Other accounts and services are also restricted. Check the managed app from the guest console.' }
        default { T '未识别的防护类型，无法确定原因。' 'Unrecognized protection type. Cause unknown.' }
    }
}

function Get-StrictExplanation([string]$reason) {
    switch -CaseSensitive ($reason) {
        { $_ -in 'ExitMismatch','Mismatch' } { T '出口核验结果不符。核对业务站、观测站和预期出口。' 'Exit mismatch. Check the business site, observer and expected address.'; break }
        FirstHopMismatch { T '实际首跳不在允许范围内。核对上游地址和端口。' 'First hop mismatch. Check upstream address and port.' }
        FirstHopUnverified { T '无法确认首跳。检查专用代理的上游连接。' 'First hop unverified. Check the dedicated upstream connection.' }
        { $_ -in 'Timeout','VerificationExpired','StaleProbe' } { T '核验超时或许可已过期。检查核验站连通性，等待重新核验。' 'Check timed out or grant expired. Check observer connectivity and wait for verification.'; break }
        { $_ -in 'BusinessCheckRequired','NotConfigured','MissingExpectation' } { T '核验条件不完整。检查业务回显地址、观测站及预期 IP。' 'Incomplete verification settings. Check both echo endpoints and the expected IP.'; break }
        { $_ -in 'TlsFailure','HttpError','Malformed' } { T '核验站证书、HTTP 响应或回显格式异常。请核对两个 HTTPS 地址。' 'Unexpected certificate, HTTP response or echo format. Check both HTTPS URLs.'; break }
        { $_ -in 'ProxyConfigChanged','ProxyChanged','ProxyUnavailable','ProxyRefused' } { T '专用代理变更或不可用。检查进程、配置和本地监听端口。' 'Dedicated proxy changed or unavailable. Check the process, configuration and listener.'; break }
        { $_ -in 'DnsRouteFailure','DnsUnverified' } { T '系统 DNS 路由或监听未核实。检查专用解析器。' 'DNS route or listener unverified. Check the dedicated resolver.'; break }
        { $_ -in 'IdentityChanged','IdentityUnavailable','IsolationAccountChanged','IsolationImageMismatch','PackageTagFailure' } { T '应用或账户身份未通过核验。核对账户、程序来源、摘要和应用包。' 'Identity check failed. Verify account, program origin, digest and package.'; break }
        { $_ -in 'OwnershipConflict','ReapplyRequired','RulesIncomplete','RulesUnverified','RulesRepaired' } { T '规则或端口归属需复核。请在应用保护中检查冲突和规则状态。' 'Review port ownership, conflicts and filters in App Protection.'; break }
        { $_ -in 'BaseReadbackFailed','RevocationRetry','ProxyStopFailed','PermitReadbackFailed','CloseIsolatedImage' } { T '无法确认隔离完成。先退出敏感应用，再检查保护服务。' 'Isolation unconfirmed. Exit sensitive apps and check the protection service.'; break }
        { $_ -in 'PolicyChange','Disabling','Stopping' } { T '策略变更或服务停止，原许可需要撤销。' 'Policy change or shutdown requires revocation of the previous grant.'; break }
        { $_ -in 'VerificationRequired','RecoveryCheckRequired' } { T '等待连续两轮核验成功。' 'Waiting for two consecutive successful checks.'; break }
        Verified { T '最近一次核验匹配。是否放行以当前授权状态为准。' 'Last check matched. Access depends on the current grant.' }
        default { T '原因尚未确认。请在应用保护中检查核验结果。' 'Cause unconfirmed. Review the verification results in App Protection.' }
    }
}

function Get-ProtectionTimeline($current, $app) {
    $names = @{
        started=(T '服务已启动' 'Service started')
        stopping=(T '服务正在停止' 'Service stopping')
        'resident-on'=(T '常驻严格保护已开启' 'Always-on enabled')
        'resident-off'=(T '常驻严格保护已关闭' 'Always-on disabled')
        'follow-global'=(T '收到 Clash 全局请求，已阻断' 'Clash requested Global, blocking')
        'follow-rule'=(T '收到 Clash 规则请求，已阻断' 'Clash requested Rule, blocking')
        'stage-global'=(T '已阻断，核验全局保护' 'Blocked, verifying Global')
        'stage-rule'=(T '已阻断，核验规则保护' 'Blocked, verifying Rule')
        conflict=(T '模式或 TUN 冲突，已阻断' 'Mode or TUN conflict, blocked')
        recovery=(T '等待重新核验，已阻断' 'Blocked pending verification')
        rule=(T '规则防护已接管' 'Rule filters verified')
        global=(T '全局防护已接管' 'Global filters verified')
        standby=(T '断网待命' 'Offline standby')
        off=(T '已关闭模式保护' 'Mode protection off')
    }
$history = @($current.Events)
    [array]::Reverse($history)
    T '服务最近 24 次状态变化 · 本机时间' 'Last 24 service transitions · Local time'
    $found = $false
    foreach ($entry in $history) {
        if ($entry -cmatch '\A([0-9]{2}:[0-9]{2}:[0-9]{2}) ([a-z-]+)\z' -and $names.ContainsKey($Matches[2])) {
            $Matches[1] + '    ' + $names[$Matches[2]]
            $found = $true
        }
    }
    if (!$found) { T '暂无可用记录' 'No records available' }
    ''
    T '严格应用保护 · 最近 24 次撤权触发原因' 'Strict app protection · Last 24 grant revocation triggers'
    T '这里记录触发原因，隔离是否成功请核对当前状态。' 'Triggers do not confirm successful isolation. Check current status.'
    $found = $false
    foreach ($entry in $app.StrictTransitions) {
        if ($entry -is [string] -and $entry -cmatch '\A(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d) ([a-zA-Z]+)\z') {
            $Matches[1] + '    ' + (Get-StrictExplanation $Matches[2])
            $found = $true
        }
    }
    if (!$found) { T '暂无可用记录' 'No records available' }
}

function Format-DesktopDiagnostic($d, $mode) {
    $status = switch -CaseSensitive ($d.State) {
        'Absent' { T '未检测到专项组件' 'Component not detected' }
        'Untrusted' { T '组件可信性未确认' 'Component trust unverified' }
        'Unavailable' { T '无法读取状态' 'Status unavailable' }
        'Ready' { T '专项核验就绪' 'Desktop checks ready' }
        'Disabled' { T '未启用' 'Disabled' }
        'NotRunning' { T '中继未运行' 'Relay stopped' }
        'Checking' { T '正在核验' 'Checking' }
        'Isolated' { T '已隔离' 'Isolated' }
        'Fault' { T '故障' 'Fault' }
        default { T '状态未知' 'Unknown' }
    }
    $layer = if (!$mode) { T '未知' 'Unknown' }
    elseif ($mode.Held) { T '处于阻断状态' 'Traffic on hold' }
    elseif ($mode.Mode -in 'rule','global') {
        if ($mode.ProtectionReady) { T '已就绪' 'Ready' }
        else { T '尚未确认就绪' 'Readiness unconfirmed' }
    } elseif ($mode.Mode -eq 'off') {
        if ($mode.Resident) { T '整机模式关闭，已配置常驻阻断' 'Mode off, always-on blocking configured' }
        else { T '整机模式关闭' 'Mode off' }
    } else { T '未知' 'Unknown' }

    $reason = switch -CaseSensitive ([string]$d.Reason) {
        'NotConfigured' { T '尚未配置' 'Not configured' }
        'Disabled' { T '专项保护未启用' 'Desktop protection disabled' }
        'RelayStopped' { T '未检测到专项中继监听' 'No desktop relay listener' }
        'AwaitingVerification' { T '等待有效核验' 'Awaiting fresh verification' }
        'Verified' { T '核验站检查通过' 'Probe site check passed' }
        'ClashMissing' { T '未找到 Clash 组件' 'Clash component missing' }
        'ClashNotReady' { T 'Clash 尚未就绪' 'Clash not ready' }
        'ClashIsolated' { T 'Clash 已隔离' 'Clash isolated' }
        'ClashClaudeConflict' { T 'Clash 与专项保护配置冲突' 'Clash and desktop protection conflict' }
        'ClashPortConflict' { T 'Clash 端口冲突' 'Clash port conflict' }
        'ClashUnavailable' { T 'Clash 不可用' 'Clash unavailable' }
        'MigrationPending' { T '专项迁移未完成' 'Migration pending' }
        'RelayOwnerUnknown' { T '无法核实中继归属' 'Relay owner unverified' }
        'WrongUser' { T '当前用户与配置所有者不符' 'Configuration belongs to another user' }
        'RulesMissing' { T '专项规则缺失' 'Desktop rules missing' }
        'RuleReadbackFailed' { T '专项规则回读失败' 'Rule readback failed' }
        'DesktopPolicyChanged' { T '桌面应用策略已变化' 'Desktop policy changed' }
        'RepairRequired' { T '专项组件需要修复' 'Component repair required' }
        'ApplicationUpdated' { T '应用已更新' 'Application updated' }
        'DependencyChanged' { T '依赖已变化' 'Dependency changed' }
        'ConfigurationMissing' { T '配置缺失' 'Configuration missing' }
        'ConfigurationInvalid' { T '配置无效' 'Invalid configuration' }
        'ConfigurationChanged' { T '配置已变化' 'Configuration changed' }
        'FirefoxMissing' { T '未找到 Firefox' 'Firefox missing' }
        'FirefoxNotVerified' { T 'Firefox 未通过核验' 'Firefox unverified' }
        'FirefoxRecordInvalid' { T 'Firefox 记录无效' 'Invalid Firefox record' }
        'FirefoxPolicyChanged' { T 'Firefox 策略已变化' 'Firefox policy changed' }
        'RouteChanged' { T '路由已变化' 'Route changed' }
        'RouteNotReady' { T '路由未就绪' 'Route not ready' }
        'StandalonePortConflict' { T '独立模式端口冲突' 'Standalone port conflict' }
        'StandaloneCoreFailed' { T '独立核心故障' 'Standalone core failure' }
        'StandaloneRouteInvalid' { T '独立模式路由无效' 'Invalid standalone route' }
        'Startup' { T '中继正在启动' 'Relay starting' }
        'Expired' { T '核验已过期' 'Verification expired' }
        'ProbeTimeout' { T '核验超时' 'Probe timed out' }
        'AwaitingReview' { T '等待监控复核' 'Awaiting monitor review' }
        'Recovering' { T '恢复核验中' 'Recovery checks in progress' }
        'OwnerLost' { T '中继失去所属进程' 'Relay lost its owner process' }
        'ExitMismatch' { T '核验站出口与要求不符' 'Probe site exit mismatch' }
        'CageFailure' { T '专项上游连接失败' 'Desktop upstream failed' }
        'InvalidResponse' { T '核验响应无效' 'Invalid probe response' }
        default { T '原因未确认' 'Cause unconfirmed' }
    }
    $advice = switch ($d.State) {
        'NotRunning' { T '如需连接，请在专项工具中启动中继，等核验通过再使用。' 'Start the relay in the companion if needed and wait for verification.' }
        'Disabled' { T '请在独立专项工具中检查线路及启用状态。' 'Review routing and enablement in the companion.' }
        'Ready' { T '保留现有防护。核验结果仅适用于核验站。' 'Keep protections in place. Probe results apply only to the probe site.' }
        'Checking' { T '等待专项核验完成后刷新。' 'Refresh after desktop checks finish.' }
        'Isolated' { T '保持隔离，在专项工具中复查路由和出口。' 'Keep isolation in place. Check routing and exit in the desktop tool.' }
        'Untrusted' { T '请核对专项组件来源，勿运行未验证的副本。' 'Verify the component source before running any copy.' }
        'Absent' { T '如需专项保护，请先核对独立组件的安装情况。' 'Check the separate installation if desktop protection is needed.' }
        default { T '请在可信的专项工具中检查配置和运行状态，确认就绪后再使用。' 'Check settings and status in the trusted desktop tool. Wait for readiness before use.' }
    }
    $link = if ($d.Linked -isnot [bool]) { T '未确认' 'Unknown' }
    elseif ($d.Linked) { T '已开启' 'On' } else { T '已关闭' 'Off' }
    $ver = if ($d.Version -cmatch '\A1\.[0-9]{1,4}\.[0-9]{1,4}\z') { ' v' + $d.Version } else { '' }
    $lines = @(
        (T 'Claude 桌面专项' 'Claude Desktop protection') + ' · ' + $status + $ver
        (T '自动联动' 'Automatic link') + ' · ' + $link
        (T '整机保护' 'System protection') + ' · ' + $layer
        (T '专项说明' 'Desktop details') + ' · ' + $reason
        $advice
        if ($mode.Held) { T '整机仍在阻断，专项就绪也无法解除阻断。请检查整机模式与 TUN。' 'System blocking still applies. Check the system mode and TUN.' }
        T '两层状态独立，无法据此判断单次请求是否被拦截。' 'These independent statuses cannot establish whether a specific request was blocked.'
    )
    return ($lines -join [Environment]::NewLine)
}

function Format-BlockReport($snapshot, $trayState) {
    $nl = [Environment]::NewLine
    $groups = [ordered]@{}
    $details = [Collections.Generic.List[string]]::new()
    foreach ($row in $snapshot.Drops.Events) {
        if ($row.Utc -isnot [datetime] -or $row.Reason -cnotmatch '\A[a-z0-9_]{1,32}\z') { continue }
        $when = $row.Utc.ToLocalTime().ToString('HH:mm:ss')
        $protocol = if ($row.Protocol -cin 'TCP','UDP','ICMP','ICMPv6') { $row.Protocol } else { '—' }
        $port = if ($row.RemotePort -gt 0 -and $row.RemotePort -le 65535) { ' / ' + [int]$row.RemotePort } else { '' }
        $name = if ($row.App -match '\A[\p{L}\p{Nd} ._()+-]{1,76}\.exe\z') { $row.App } else { T '程序未知' 'Unknown app' }
        if (!$groups.Contains($row.Reason)) {
            $groups[$row.Reason] = @{ Total=0; Latest=$when; Names=@(); Why=(Get-BlockReason $row.Reason) }
        }
        $g = $groups[$row.Reason]
        $g.Total++
        if ($g.Names.Count -lt 3 -and $name -notin $g.Names) { $g.Names += $name }
        $details.Add("$when    $name    $protocol$port" + $nl + $g.Why)
    }
    $status = switch ($snapshot.Drops.Status) {
        'denied' { T 'Windows 拒绝读取部分或全部网络事件。请核对托盘权限。' 'Windows denied access to some or all events. Check tray permissions.' }
        'disabled' { T 'Windows 未开启网络事件采集，无法查看系统拦截。' 'Windows network event collection is off. Filter events are unavailable.' }
        'truncated' { T '已到单次读取上限，部分事件可能未显示。' 'Scan limit reached. Some events may be missing.' }
        'partial' { T '部分事件无法核对，可能因规则已撤销或信息不完整。' 'Partial results. Some filters have expired or records are incomplete.' }
        'empty' { T '可读取的事件中未找到本产品的拦截。' 'No matching product blocks in the available events.' }
        'ok' { T '已按 Windows 过滤器核对拦截记录。' 'Events matched to Windows filters.' }
        default { T '暂时无法读取 Windows 网络事件。' 'Windows network events unavailable.' }
    }
    if ($snapshot.Drops.Error) { $status += ' (0x{0:X8})' -f [uint32]$snapshot.Drops.Error }
    $title = (T 'Windows 筛选平台 · 近 15 分钟' 'Windows Filtering Platform · Last 15 minutes') + '    ' + $details.Count + (T ' 条记录' ' events')
    $coverage = T '仅列出仍能核对归属的过滤器。记录数不等于访问次数，未记录也不能证明请求已放行。' 'Only filters that can still be identified are shown. Event counts are not request counts. Missing records do not prove access.'
    $overview = @($title, $status)
    $share = @($snapshot.At.ToString('yyyy-MM-dd HH:mm:ss zzz'), $title, $status)
    foreach ($g in $groups.Values) {
        $brief = $g.Latest + '    × ' + $g.Total
        $overview += @('', $brief + '    ' + ($g.Names -join ', '), $g.Why)
        $share += @('', $brief, $g.Why)
    }
    $udp = if ($null -eq $snapshot.UdpCount) {
        T 'UDP 防回落 · 无法读取统计。请确认正在使用新版配套核心和受信本机管道。' 'UDP fallback · Statistics unavailable. Check the bundled core version and trusted local pipe.'
    } elseif (!$snapshot.UdpCount) {
        T 'UDP 防回落 · 本次核心启动后尚无拒绝记录。' 'UDP fallback · No refusals since core startup.'
    } else {
        (T 'UDP 防回落 · 本次核心启动后拒绝 {0} 次，最近一次 {1}。' 'UDP fallback · {0} refusals since core startup, latest {1}.') -f $snapshot.UdpCount,$snapshot.Last.ToString('yyyy-MM-dd HH:mm:ss')
        T '规则命中的出站不支持 UDP，核心已停止继续匹配。检查该节点或代理组是否支持 UDP，或让应用使用 TCP。' 'The matched outbound lacks UDP support. Routing stopped. Check node or group UDP support or use TCP in the app.'
    }
    $overview += @('') + @($udp) + @('', $coverage)
    $share += @('') + @($udp) + @('', $coverage)
    if (!$details.Count) { $overview += @('', (T '可在“当前限制”中查看浏览器、应用和 DNS 设置。' 'See Settings for browser, app and DNS restrictions.')) }
    $events = @($title,$status,(T '本机时间    程序    协议 / 远端端口（若有）' 'Local time    Program    Protocol / remote port when known'),'',($details -join ($nl+$nl)), $coverage)
    $notes = @(T '以下是当前状态或保存的设置，不能单独证明某次访问被拦。' 'These are current states or saved settings. They cannot identify a specific blocked request.')
    $current = $trayState.ModeProtection
    $hint = if ($trayState.ActivationHold -or $trayState.Standby -or $trayState.ModeTransitionHold -or $current.Held) {
        Get-BlockReason 'transition'
    } elseif ($trayState.ModeUnavailable -or !$current.Ok) {
        T '整机状态未读到。请检查 MihomoAppGuard 服务。' 'Machine status unavailable. Check MihomoAppGuard.'
    } elseif ($current.Resident -and !$current.ResidentActive) {
        Get-BlockReason 'resident'
    } elseif ($current.Mode -eq 'rule') {
        T '规则模式 · 普通应用应经 TUN 或本地代理。明确的 DIRECT 规则仍可直连。' 'Rule · Apps should use TUN or the local proxy. Explicit DIRECT rules can still connect directly.'
    } elseif ($current.Mode -eq 'global' -or $trayState.Session) {
        T '全局保护 · 检查上游锁定、实际网卡、IPv6 和局域网 DNS 限制。' 'Global · Review upstream pinning, network interface, IPv6 and LAN DNS limits.'
    } else { T '请在首页核对整机保护状态。' 'Check machine protection on Home.' }
    $notes += @('', $hint, '', (T '应用与系统 DNS' 'Applications and system DNS'))
    $s = $snapshot.App
    $scope = if ($snapshot.Session) { 'Session' } else { 'Persistent' }
    if (!$s -or $s.Hosting -cne $scope -or $s.PolicyEnabled -isnot [bool]) {
        $notes += T '应用状态未读到。请到应用保护页刷新。' 'App state unavailable. Refresh App Protection.'
    } elseif (!$s.PolicyEnabled) {
        $notes += T '当前管理方式下未启用应用保护。' 'App protection is off in this scope.'
    } else {
        if ($s.Inconsistent -or !$s.RulesActive) { $notes += T '应用规则未核实。请暂停敏感访问。' 'App rules unverified. Pause sensitive activity.' }
        else { $notes += T '受保护程序只能按授权范围联网。检查本地代理端口、应用身份和首跳。' 'App access is restricted. Check proxy port, identity and first hop.' }
        if ($s.StrictExit) {
            $notes += switch ($s.StrictState) {
                'IsolationFailed' { T '严格隔离未确认。请先退出敏感应用。' 'Strict isolation unconfirmed. Exit sensitive apps.' }
                'Ready' { T '严格核验最近就绪。' 'Last strict check ready.' }
                default {
                    if ($s.StrictIsolated) { T '应用当前处于隔离中。' 'The app is isolated.' }
                    Get-StrictExplanation $s.StrictReason
                }
            }
        }
        if ($s.IsolationDedicatedMachine) { $notes += T '专用客机 · 其他账户和系统服务也受限制，可能影响 DNS 和远程管理。' 'Dedicated guest · Other accounts and services are restricted, including DNS and remote management.' }
        elseif ($s.IsolationImageVerified -is [bool]) { $notes += T '专用账户 · 仅核准的主程序可获得代理许可，其他程序及助手受限。' 'Dedicated account · Only the approved image can receive proxy access. Helpers remain restricted.' }
        $notes += switch ($s.DnsState) {
            'RESTRICTED' { T '系统 DNS 仅通过本机专用解析器。' 'System DNS is restricted to the dedicated local resolver.' }
            'CLOSED' { T '系统 DNS 暂时关闭，可能影响其他应用。请检查严格授权、DNS 路由和本机 53 端口。' 'System DNS closed. Other apps may be affected. Check the strict grant, DNS route and local port 53.' }
            'UNVERIFIED' { T '系统 DNS 防护未核实。请检查应用规则与解析器。' 'System DNS protection unverified. Check app filters and resolver.' }
        }
    }
    $notes += @('', (T '浏览器与 IPv6 · 保存的选项' 'Browser and IPv6 · Saved options'))
    if ($null -eq $snapshot.Browsers) { $notes += T '无法读取浏览器保护设置。' 'Browser settings unavailable.' }
    elseif (!$snapshot.Browsers.Count) { $notes += T '无浏览器管理记录。' 'No browser policy records.' }
    foreach ($index in 0..3) {
        if (!$snapshot.Browsers -or !$snapshot.Browsers.ContainsKey($index)) { continue }
        $label = @('Chrome','Edge','Brave','Firefox')[$index]
        $n = $snapshot.Browsers[$index]
        if ($n -isnot [int] -or $n -lt 1 -or $n -gt 1512 -or $n%100 -ge 20 -or $n%10 -gt 2) {
            $notes += $label + ' · ' + (T '策略待核实' 'Check pending policy')
            continue
        }
        $level = $n % 10
        $flags = [Math]::Floor($n / 100)
        $options = @()
        if ($level -eq 1) { $options += T '限制 WebRTC' 'WebRTC restricted' }
        if ($level -eq 2) {
            $options += if ($index -eq 3) { T '禁用 WebRTC 点对点连接' 'Peer connections off' }
                else { T '严格限制 UDP（影响通话与 HTTP/3）' 'Strict UDP block (calls and HTTP/3 affected)' }
        }
        if ($flags -band 1) { $options += T '禁用 QUIC' 'QUIC off' }
        if ($flags -band 2) { $options += T '禁用浏览器 DoH' 'Browser DoH off' }
        if ($flags -band 4) { $options += T '禁用 DNS 预读取' 'DNS prefetch off' }
        if (($flags -band 8) -or !$options.Count) { $options += T '请核对策略' 'Review policy' }
        $notes += $label + ' · ' + ($options -join ' / ')
    }
    if ($snapshot.Browsers.Count) {
        $notes += T '完全重启浏览器后核对策略页。浏览器内部取消的请求可能根本没有到达 Windows 网络层。' 'Restart the browser fully and check its policy page. Requests suppressed inside a browser may never reach Windows.'
    }
    if ($snapshot.IPv6 -eq 1) { $notes += T '在规则和全局模式下限制 IPv6 直连。' 'Direct IPv6 restricted in Rule and Global.' }
    if ($snapshot.IPv6 -eq 2) { $notes += T '已选择 Windows 级 IPv6 限制。检查重启状态和 IPv4 可用性。' 'Windows IPv6 restriction selected. Check reboot state and IPv4 availability.' }
    $history = @(Get-ProtectionTimeline $current $s)
    $share += @('') + $notes + @('') + $history
    $desktop = if ($snapshot.Desktop) {
        $mode = if (!$trayState.ModeUnavailable) { $trayState.ModeProtection }
        Format-DesktopDiagnostic $snapshot.Desktop $mode
    }
    return @{ Desktop=$desktop; Overview=($overview -join $nl); Details=($events -join $nl); Settings=($notes -join $nl)
        Timeline=($history -join $nl); Redacted=($share -join $nl); At=$snapshot.At }
}

function New-BlockReportWindow($report) {
    $win = [Windows.Forms.Form]::new()
    $win.Text = T '拦截与保护记录' 'Blocks and Protection History'
    $win.ShowInTaskbar = $false
    $win.MinimizeBox = $false
    $win.StartPosition = 'CenterParent'
    $win.BackColor = $winBg
    $win.ForeColor = $textPrimary
    $win.Font = $form.Font
    $scale = [Math]::Max(1.0, $form.Font.Height / 17.0)
    $area = [Windows.Forms.Screen]::FromControl($form).WorkingArea
    $win.MinimumSize = [Drawing.Size]::new([Math]::Min(510,$area.Width),[Math]::Min(340,$area.Height))
    $win.ClientSize = [Drawing.Size]::new([Math]::Min(720*$scale,$area.Width-40), [Math]::Min(525*$scale,$area.Height-75))
    $pad = [int](14*$scale)
    $win.Padding = [Windows.Forms.Padding]::new($pad)
    $header = [Windows.Forms.Label]::new()
    $header.Dock = 'Top'
    $header.Height = $win.Font.Height*2
    $header.AutoEllipsis = $true
    $header.Text = (T '本机快照    ' 'Local snapshot    ') + $report.At.ToString('yyyy-MM-dd HH:mm:ss zzz')
    $book = [Windows.Forms.TabControl]::new()
    $book.Dock = 'Fill'
    $names = @((T '拦截原因' 'Causes'), (T '事件明细' 'Events'), (T '当前限制' 'Settings'), (T '状态变化' 'History'))
    $fields = 'Overview','Details','Settings','Timeline'
    if ($report.Desktop) { $names += 'Claude'; $fields += 'Desktop' }
    for ($i=0; $i -lt $fields.Count; $i++) {
        $page = [Windows.Forms.TabPage]::new($names[$i])
        $page.BackColor = $cardBg
        $page.Padding = [Windows.Forms.Padding]::new($pad)
        $box = [Windows.Forms.TextBox]::new()
        $box.Multiline = $true
        $box.ReadOnly = $true
        $box.Dock = 'Fill'
        $box.ScrollBars = 'Vertical'
        $box.WordWrap = $true
        $box.BorderStyle = 'None'
        $box.BackColor = $cardBg
        $box.ForeColor = $textPrimary
        $box.AccessibleName = $names[$i]
        $box.Text = $report[$fields[$i]]
        $box.SelectionStart = 0
        $page.Controls.Add($box)
        $book.TabPages.Add($page)
    }
    $bar = [Windows.Forms.FlowLayoutPanel]::new()
    $bar.Dock = 'Bottom'
    $bar.AutoSize = $true
    $bar.FlowDirection = 'RightToLeft'
    $bar.Padding = [Windows.Forms.Padding]::new(0,$pad,0,0)
    $close = [Windows.Forms.Button]::new()
    $close.Text = T '关闭' 'Close'
    $close.DialogResult = 'Cancel'
    $refresh = [Windows.Forms.Button]::new()
    $refresh.Text = T '刷新' 'Refresh'
    $refresh.DialogResult = 'Retry'
    $share = [Windows.Forms.Button]::new()
    $share.Text = T '复制脱敏报告' 'Copy redacted report'
    foreach ($button in $close,$refresh,$share) {
        Set-SecondaryButtonStyle $button
        $button.AutoSize = $true
        $button.Padding = [Windows.Forms.Padding]::new(9,3,9,3)
        $bar.Controls.Add($button)
    }
    # The copy action never includes the program names or port details shown locally.
    $share.Tag = @($report.Redacted,(T '已复制脱敏报告' 'Report copied'),(T '复制失败，请重试' 'Copy failed. Retry.'))
    $share.Add_Click({
        try {
            [Windows.Forms.Clipboard]::SetText($this.Tag[0])
            $this.Text = $this.Tag[1]
        } catch { $this.Text = $this.Tag[2] }
    })
    $win.CancelButton = $close
    $win.Controls.Add($book)
    $win.Controls.Add($header)
    $win.Controls.Add($bar)
    return $win
}

function Show-BlockReport($snapshot) {
    $report = Format-BlockReport $snapshot $state
    $win = New-BlockReportWindow $report
    try {
        if ($win.ShowDialog($form) -eq [Windows.Forms.DialogResult]::Retry) { $localRead.RefreshBlocks = $true }
    } finally { $win.Dispose() }
}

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
        'Unknown' { T '正在等待 2.0.1 服务确认。需要安装版。' 'Waiting for the installed 2.0.1 service.' }
        'Incomplete' { T '规则不完整，请停止敏感传输并检查服务。' 'Incomplete rules. Stop sensitive transfers and check the service.' }
        'Off' { T '默认关闭。启用会阻断整机外网及远程连接，重启后仍有效。' 'Off by default. Blocks external and remote traffic, including after restart.' }
        default { T '已启用。随规则和全局切换，关闭模式保护会断网待命。' 'Follows Rule and Global. Turning off mode protection blocks traffic.' }
    }
    if ($detailsTip.GetToolTip($residentSwitch) -ne $residentHint) { $detailsTip.SetToolTip($residentSwitch, $residentHint) }
    $residentSwitch.Text = switch ($residentView) {
        'Off' { T '常驻严格保护 · 关' 'Always-on · Off' }
        'Unknown' { T '常驻严格保护 · 待确认' 'Always-on · Unknown' }
        'Incomplete' { T '常驻严格保护 · 异常' 'Always-on · Error' }
        default { T '常驻严格保护 · 开' 'Always-on · On' }
    }
    $residentSwitch.ForeColor = if ($residentView -eq 'Incomplete') { $errRed } elseif ($resident) { $accentBlue } else { $textPrimary }
    $modeBtn.Text = if ($ruleMode) { T '切换到全局保护' 'Switch to Global' } elseif ($hasProtection -or $globalPending) { T '切换到规则保护' 'Switch to Rule' } else { T '选择规则保护' 'Select Rule Protection' }
    $modeBtn.Visible = $managedModeInstalled
    $modeBtn.Enabled = !$busy -and $residentView -ne 'Incomplete' -and !$state.CoreRecoveryHold -and !$state.ModeUnavailable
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
    $diagnoseBtn.Enabled = !$busy -and !$localRead.Pipeline -and !$localRead.Prompt
    $recoverBtn.Enabled = $diagnoseBtn.Enabled -and $managedModeInstalled -and !$MihomoConfig
    $copyBtn.Enabled = $diagnoseBtn.Enabled
    $eventsBtn.Enabled = $diagnoseBtn.Enabled
    $validateBtn.Enabled = !$busy
    $probeBtn.Enabled = !$busy
    $probeItem.Enabled = !$busy
    $auditBtn.Enabled = !$busy
    $checkUpdateBtn.Enabled = !$busy -and !$updatePending.Setup -and !$updatePending.Prompt -and
        (!$updatePending.Pipeline -or ($updatePending.Transfer -and !$updatePending.Transfer.Cancel))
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
        if ($pendingAction.Kind -eq 'RecoverTun') {
            $statusLabel.Text = T '正在恢复 TUN' 'Restoring TUN'
            $statusHint.Text = T '网络已临时阻断，必要时将重启 Clash Verge。核验原节点和防护后恢复连接。' 'Traffic is held. Verge may restart. Proxy and protection must be verified before resuming.'
        } elseif ($toGlobal -or $toRule) {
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
        $statusHint.Text = if ($verified -and $state.SignInWait) {
            T '登录保护正在等待客户端和 TUN。可从托盘菜单取消并解除临时阻断。' 'Waiting for the client and TUN. Cancel and release the block from the tray menu.'
        } elseif ($verified -and $state.CoreRecoveryHold) {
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
    if ($residentView -in 'Standby','Incomplete' -and !($rulePending -and $state.ModeProtection.Held)) {
        $statusLabel.Text = if ($residentView -eq 'Incomplete') { T '常驻阻断未确认' 'Always-on block unverified' } else { T '常驻严格保护 · 断网待命' 'Always-on · offline standby' }
        $statusHint.Text = if ($residentView -eq 'Incomplete') { $residentHint }
            elseif ($globalPending) { T '常驻和全局保护都在限制联网。要恢复直连，需分别关闭全局保护和常驻严格保护。' 'Global and always-on both restrict traffic. Turn off both to restore direct access.' }
            elseif ($hasProtection) { T '常驻规则已阻断外网。请检查 TUN 和节点，刷新全局保护。' 'Traffic is blocked. Check TUN and the upstream, then refresh Global.' }
            else { T '请打开 TUN，选择规则或全局保护。要恢复普通联网，请关闭常驻严格保护。' 'Enable TUN and choose Rule or Global. Turn off always-on to remove this block.' }
        $statusLabel.ForeColor = if ($residentView -eq 'Incomplete') { $errRed } else { $warnAmber }
        $statusAccentBar.BackColor = $statusLabel.ForeColor
        $upstreamLabel.Text = T '待命时远程连接也会中断。恢复方法见「常驻保护说明」。' 'Standby blocks remote access too. See Always-on protection details.'
        $toggleBtn.Text = if ($hasProtection -or $globalPending -or $ruleMode) { $offLabel } else { T '开启全局保护' 'Enable Global' }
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
                if ($resident) { T '常驻规则分流 · DIRECT 目标可以看到直连地址，物理网卡 IPv6 已阻断。' 'Always-on Rule · DIRECT sites see your direct address. Physical IPv6 blocked.' }
                else { T 'Clash Verge 的分流规则决定哪些连接走代理，哪些直连。' 'Clash Verge rules decide which connections go through the proxy.' }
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
        if ($state.TunChanged -or $state.ClientMode.TunUnverified) {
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
