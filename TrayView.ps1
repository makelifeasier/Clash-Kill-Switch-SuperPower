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
$eventsBtn.Text = T '保护记录' 'Protection History'
Set-SecondaryButtonStyle $eventsBtn
$eventsBtn.SetBounds(388, 250, 170, 34)
$diagnosticsPage.Controls.Add($eventsBtn)
$eventsBtn.Add_Click({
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
    $current = $state.ModeProtection
    $hint = if ($state.ModeUnavailable -or !$current.Ok) {
        T '暂时无法读取服务，请检查 MihomoAppGuard。' 'Check the MihomoAppGuard service.'
    } elseif ($current.Held -or $state.ActivationHold) {
        T '保持阻断。请检查配套核心、TUN 与固定节点，然后在首页重试。' 'Traffic blocked. Check the core, TUN and fixed node, then retry.'
    } elseif ($current.Resident -and !$current.ResidentActive) {
        T '常驻待命。请开启 TUN，再选择规则或全局保护。' 'Offline standby. Enable TUN and select Rule or Global.'
    } elseif ($current.Mode -eq 'rule') {
        T '规则分流由 Clash 决定。DIRECT 网站可以看到直连地址。' 'Clash decides routing. DIRECT sites can see the direct address.'
    } else { $statusLabel.Text }
    $lines = @($hint, '', (T '仅保留本次服务最近 24 次变化，不记录网站、IP 或节点。' 'Last 24 changes in memory. No sites, addresses or nodes.'), '')
    $history = @($current.Events)
    [array]::Reverse($history)
    foreach ($entry in $history) {
        if ($entry -cmatch '^([0-9]{2}:[0-9]{2}:[0-9]{2}) ([a-z-]+)$' -and $names.ContainsKey($Matches[2])) {
            $lines += $Matches[1] + '    ' + $names[$Matches[2]]
        }
    }
    if ($lines.Count -eq 4) { $lines += T '暂无记录' 'No records yet' }
    [void][Windows.Forms.MessageBox]::Show($form,($lines -join [Environment]::NewLine),$eventsBtn.Text,'OK','Information')
})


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
        'Unknown' { T '正在等待 1.10.0 服务确认。需要安装版。' 'Waiting for the installed 1.10.0 service.' }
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
