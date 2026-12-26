#Requires -Version 5.1
# Build actual tray controls off screen. No service calls, browser launches or preference writes.
param([string]$Face='system', [int]$Points=10, [switch]$English, [double]$ScaleFactor=0)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
function Get-KillSwitchSettings { @{PinUpstreamIps=$true;PacketLayerLock=$true;BlockPhysicalIpv6=$true;ExtraAllowedIps=@();AutoMaintainCore=$true;AllowCoreUpdates=$true} }
function Get-SublayerAuditSummary([switch]$Chinese) { @{Summary='Fixture'} }
function Get-ScheduledTask { @{Actions=@(@{Arguments='-Tray'})} }
function Get-CimInstance { Get-ScheduledTask }
function Get-ItemPropertyValue { throw 'Use fixture appearance' }
$script:checks=0
function Assert-Layout($ok,[string]$label) {
    if (!$ok) { throw "Layout check failed - $label" }
    $script:checks++
}
function Test-GroupLayout($group) {
    $items=@($group.Controls | Where-Object Visible)
    for($i=0;$i -lt $items.Count;$i++) {
        $item=$items[$i]
        Assert-Layout ($group.ClientRectangle.Contains($item.Bounds)) "clipping $($item.Text) $($item.Bounds) in $($group.ClientRectangle)"
        for($j=0;$j -lt $i;$j++){
            Assert-Layout (!$item.Bounds.IntersectsWith($items[$j].Bounds)) "overlap $($item.Text) / $($items[$j].Text)"
        }
    }
}
function Send-TestWheel($control,[int]$delta,[int]$keys=0) {
    $point=$control.PointToScreen([Drawing.Point]::new(4,4))
    $location=($point.X -band 65535) -bor ($point.Y -shl 16)
    $msg=[Windows.Forms.Message]::Create($control.Handle,0x20A,[IntPtr](($delta -shl 16) -bor $keys),[IntPtr]$location)
    return $appPanel.PreFilterMessage([ref]$msg)
}

$source=[IO.File]::ReadAllText((Join-Path $root 'Tray.ps1'))
$view=[IO.File]::ReadAllText((Join-Path $root 'TrayView.ps1'))
$source=$source.Substring(0,$source.IndexOf(". (Join-Path `$PSScriptRoot 'TrayView.ps1')"))+
    $view.Substring(0,$view.IndexOf('$appearanceCard = [Windows.Forms.Panel]'))
$source=$source.Replace('$systemIsZh =', '$appearance.Language = if($English){"en-US"}else{"zh-CN"}; $appearance.Font=$Face; $appearance.Size=$Points; $systemIsZh =').Replace('$PSScriptRoot','$root')
. ([scriptblock]::Create($source))
$buttons=$view.Substring($view.IndexOf('$diagnoseBtn = [Windows.Forms.Button]'),$view.IndexOf('$eventsBtn.Add_Click')-$view.IndexOf('$diagnoseBtn = [Windows.Forms.Button]'))
. ([scriptblock]::Create($buttons))
. (Join-Path $root 'DesktopIntegration.ps1')
function Get-DesktopPreference { $false }
function Save-DesktopPreference([bool]$enabled) {}
Initialize-DesktopIntegration
. (Join-Path $root 'AppProtection.ps1')
function Request-AppStatus {}
$offText=Format-AppStatus @{Ok=$true;Status=@{PolicyEnabled=$false}} ''
$appStatusText.Text=$offText
Update-AppHostingHint
$gfx=[Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
try { $dpi=$gfx.DpiX / 96.0 } finally { $gfx.Dispose() }
if(!$ScaleFactor){$ScaleFactor=$dpi}
if($ScaleFactor -ne $dpi){$form.Font=New-AppearanceFont $Face ($Points*$ScaleFactor/$dpi) $script:IsZh}
$form.Scale([Drawing.SizeF]::new($ScaleFactor,$ScaleFactor))
$form.ResumeLayout($true)
$container=[Windows.Forms.Panel]::new()
$container.Font=$form.Font
$container.BackColor=$form.BackColor
$container.Size=$form.ClientSize
foreach($child in @($form.Controls)){ $container.Controls.Add($child) }
try{
    $container.CreateControl()
    $tabs.SelectedTab=$optionsPage
    $container.PerformLayout()
    $option=$script:companion.Option
    Assert-Layout ($option.Visible -and $option.Parent -eq $startupCard -and $option.Top -gt $chkAutoEnableOnStart.Bottom) 'standalone launcher option has a separate row'
    Assert-Layout ($browserPrivacyBtn.Width -eq $ipv6PrivacyBtn.Width -and $optionsApplyBtn.Width -eq $ipv6PrivacyBtn.Width) 'balanced buttons'
    foreach($group in $optsGroup,$startupCard,$coreOptsCard){ Test-GroupLayout $group }
    Assert-Layout ($optsGroup.Bottom -le $optionsPage.ClientSize.Height) 'all options visible'

    $tabs.SelectedTab=$diagnosticsPage
    $diagnosticsPage.PerformLayout()
    Test-GroupLayout $diagnosticsPage
    Assert-Layout ($diagnoseBtn.Visible -and $recoverBtn.Visible -and $validateBtn.Visible) 'local diagnosis separate from repair and WFP validation'
    $tabs.SelectedTab=$appProtectionPage
    $appPanel.PerformLayout()
    $pinned=$appActions.Bounds
    Assert-Layout ($appActions.Top -eq $appPanel.Bottom -and $appActions.Bottom -eq $appProtectionPage.ClientSize.Height) 'pinned footer'
    Assert-Layout ($appPanel.VerticalScroll.Visible -and !$appPanel.HorizontalScroll.Visible) 'only vertical scrolling'
    foreach($group in $appStatusCard,$appEditCard,$appActions){ Test-GroupLayout $group }
    $offHeight=$appStatusCard.Height
    $top=$appPanel.AutoScrollPosition.Y
    $lines=[Windows.Forms.SystemInformation]::MouseWheelScrollLines
    Assert-Layout ($top -eq 0) 'initial scroll offset'
    Assert-Layout (!(Send-TestWheel $appStatusText -120 8)) 'Ctrl wheel untouched'
    Assert-Layout (!(Send-TestWheel $appApplyBtn -120)) 'footer untouched'
    Assert-Layout (Send-TestWheel $appStatusText -120) 'short status routes to page'
    $one=-$appPanel.AutoScrollPosition.Y
    Assert-Layout (($one -gt 0) -eq ($lines -ne 0)) 'follow Windows wheel settings'
    $appPanel.AutoScrollPosition=[Drawing.Point]::Empty
    foreach($i in 1..8){ [void](Send-TestWheel $appPanel -15) }
    Assert-Layout (-$appPanel.AutoScrollPosition.Y -eq $one) 'eight fine deltas equal one notch'
    [void](Send-TestWheel $appPanel 120)
    Assert-Layout ($appPanel.AutoScrollPosition.Y -eq 0) 'direction and top clamp'
    $appPanel.AutoScrollPosition=[Drawing.Point]::new(0,$appEditCard.Top)
    $position=$appEditCard.Top
    $appStatusText.Text=('test status' + [Environment]::NewLine)*12
    Assert-Layout ($appStatusCard.Height -gt $offHeight -and $appEditCard.Top -eq $position) 'status expands without moving the edit card'
    $appStatusText.Text=$offText
    Assert-Layout ($appStatusCard.Height -eq $offHeight -and $appEditCard.Top -eq $position) 'status collapses without drift'
    $point=$appList.PointToScreen([Drawing.Point]::new(5,5))
    Assert-Layout (![ClashAppScrollPanel]::CanScrollInside($appList,-120,$point)) 'empty list'
    foreach($n in 1..40){[void]$appList.Items.Add("item $n")}
    $appList.TopIndex=0
    Assert-Layout ([ClashAppScrollPanel]::CanScrollInside($appList,-120,$point)) 'list can scroll down'
    Assert-Layout (![ClashAppScrollPanel]::CanScrollInside($appList,120,$point)) 'top returns to page'
    $appList.TopIndex=39
    Assert-Layout ([ClashAppScrollPanel]::CanScrollInside($appList,120,$point)) 'list can scroll up'
    Assert-Layout (![ClashAppScrollPanel]::CanScrollInside($appList,-120,$point)) 'bottom returns to page'
    Assert-Layout (Send-TestWheel $appList -120) 'unfocused list does not trap scrolling'
    $appPanel.AutoScrollPosition=[Drawing.Point]::new(0,5000)
    Assert-Layout ($appEditCard.Bottom -le $appPanel.ClientSize.Height -and $appActions.Bounds -eq $pinned) 'bottom visible and buttons stationary'
    $point=$appExitBox.PointToScreen([Drawing.Point]::new(5,5))
    Assert-Layout (![ClashAppScrollPanel]::CanScrollInside($appExitBox,120,$point)) 'short multiline input'
    $appExitBox.Text=('row'+[Environment]::NewLine)*30
    Assert-Layout ([ClashAppScrollPanel]::CanScrollInside($appExitBox,-120,$point)) 'long input can scroll'
    # ScrollToCaret requires focus. Send EM_LINESCROLL only to this detached test control.
    Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices;
        public static class TrayTestScroll {
            [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr hwnd, int msg, IntPtr w, IntPtr l);
        }'
    [void][TrayTestScroll]::SendMessage($appExitBox.Handle,0xB6,[IntPtr]::Zero,[IntPtr]60)
    Assert-Layout (![ClashAppScrollPanel]::CanScrollInside($appExitBox,-120,$point)) 'end of input returns to page'
    $appExitBox.Clear()
    Assert-Layout (Send-TestWheel $appExitBox 120) 'short multiline input routes to page'
    $tabs.SelectedTab=$optionsPage
    Assert-Layout (!(Send-TestWheel $coreOptsTitle -120)) 'inactive tab does not consume gestures'
    "PASS $script:checks tray layout and wheel checks at $ScaleFactor, $($form.Font.Name), $Points pt"
}finally{
    Stop-AppProtectionUi
    $detailsTip.Dispose()
    $container.Dispose()
    $form.Dispose()
}