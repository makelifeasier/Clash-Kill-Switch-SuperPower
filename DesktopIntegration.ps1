# Optional integration. The companion exclusively owns its WFP rules, routes, browser and launch.
$script:companion = @{
    Exe = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'ClaudeDesktopProtection\ClaudeDesktopProtection.exe'
    Legacy = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'NativeClaudeGuard\Launcher\ClaudeDesktopProtect.exe'
    Repo = 'makelifeasier/claude-desktop-protection'
    Poll = $null; Web = $null; Snapshot = $null; LastCheck = [datetime]::MinValue
}
function Get-DesktopInstallation {
    $d = $script:companion
    try {
        if (!(Test-Path -LiteralPath $d.Exe -PathType Leaf -ErrorAction Stop)) {
            if (Test-Path -LiteralPath $d.Legacy -PathType Leaf) { return 'Legacy' }
            return 'Absent'
        }
        $dir = Split-Path -Parent $d.Exe
        foreach ($file in 'ClaudeDesktopProtection.exe','Status.ps1','Common.ps1','Filter.dll','Open.ps1') {
            if (!(Test-ProtectedExecutablePath (Join-Path $dir $file) -RequireTrustedAncestors)) { return 'Untrusted' }
        }
        return 'Installed'
    } catch { return 'Untrusted' }
}
function ConvertTo-DesktopStatus($raw, [datetime]$now = [datetime]::UtcNow) {
    # Parsed JSON only. Do not treat strings like "false" as booleans.
    if (!$raw -or $raw.SchemaVersion -isnot [int] -or $raw.SchemaVersion -ne 1 -or
        $raw.Product -isnot [string] -or $raw.Product -cne 'ClaudeDesktopProtection' -or
        $raw.State -isnot [string] -or $raw.State -cnotin @('NotRunning','Disabled','Checking','Ready','Isolated','Fault','Unknown') -or
        $raw.Ready -isnot [bool] -or $raw.Enabled -isnot [bool] -or $raw.Linked -isnot [bool] -or
        $raw.ClashCompatible -isnot [bool] -or $raw.Ready -ne ($raw.State -ceq 'Ready')) { return 'Unknown' }
    try {
        $culture = [Globalization.CultureInfo]::InvariantCulture
        $style = [Globalization.DateTimeStyles]::RoundtripKind
        if ($raw.CheckedUtc -isnot [string] -or $raw.CheckedUtc -cnotmatch 'Z$') { return 'Unknown' }
        $checked = [datetime]::Parse($raw.CheckedUtc,$culture,$style)
        if ($checked -gt $now.AddSeconds(2) -or $checked -lt $now.AddSeconds(-30)) { return 'Unknown' }
        if ($raw.Ready) {
            if (!$raw.Enabled -or ($raw.Linked -and !$raw.ClashCompatible)) { return 'Fault' }
            if ($raw.ValidUntilUtc -isnot [string] -or $raw.ValidUntilUtc -cnotmatch 'Z$') { return 'Unknown' }
            if ([datetime]::Parse($raw.ValidUntilUtc,$culture,$style) -le $now) { return 'Unknown' }
        }
        return $raw.State
    } catch { return 'Unknown' }
}
function Set-DesktopDisplay([string]$mode) {
    $d = $script:companion
    $d.Launch.Enabled = $mode -ceq 'Ready'
    $d.Open.Enabled = $mode -notin @('Absent','Legacy','Untrusted')
    $d.Download.Visible = !$d.Open.Enabled
    $d.Open.Visible = $d.Open.Enabled
    $d.Caption.ForeColor = $warnAmber
    $d.Note.Text = T '专项程序负责 Claude、ClaudeCage 和专用 Firefox。两套保护可独立运行。' 'The companion handles Claude, ClaudeCage and its own Firefox. Both products work independently.'
    $d.Caption.Text = switch ($mode) {
        'Absent' {
            $d.Note.Text = T 'Claude 专项保护需单独下载安装。点击下方按钮检查 GitHub 发布页。未安装不影响 Clash 网络保护。' 'Install the optional companion separately for Claude. Check GitHub for a release. Clash protection works without it.'
            T '未安装' 'Not installed'
        }
        'Legacy' {
            $d.Note.Text = T '请继续使用原桌面入口。升级前请核对迁移说明，已有保护不会被自动修改。' 'Use the original desktop shortcut. Review the migration guide before upgrading. No existing rules will be changed.'
            T '已安装旧版，暂不支持联动' 'Legacy installation detected'
        }
        'Untrusted' { T '安装不完整或路径不可信，请修复' 'Cannot verify installation. Repair required.' }
        'NotRunning' { T '专项程序未运行' 'Companion is not running' }
        'Disabled' { T '专项保护未开启' 'Companion protection is off' }
        'Checking' { T '正在检查专项保护…' 'Checking protection...' }
        'Ready' {
            $d.Caption.ForeColor = $okGreen
            if ($d.Snapshot.Linked) { T '专项保护已就绪 · 已联动' 'Ready · linked' } else { T '专项保护已就绪 · 独立运行' 'Ready · independent' }
        }
        'Isolated' { $d.Caption.ForeColor=$errRed; T '已隔离，请检查代理和出口' 'Isolated. Check the proxy and exit.' }
        'Fault' { $d.Caption.ForeColor=$errRed; T '检测到异常，请打开专项面板' 'Problem detected. Open the companion.' }
        default { T '无法确认状态，已暂停安全启动' 'Status unknown. Safe launch paused.' }
    }
}
function Stop-DesktopPoll {
    $p=$script:companion.Poll
    if ($p) {
        try { if (!$p.Process.HasExited) { $p.Process.Kill() } } catch {}
        $p.Process.Dispose()
        $script:companion.Poll=$null
    }
}
function Request-DesktopStatus {
    $d=$script:companion
    if ($d.Poll) { return }
    $d.LastCheck=[datetime]::UtcNow
    $install=Get-DesktopInstallation
    if ($install -ne 'Installed') { $d.Snapshot=$null; Set-DesktopDisplay $install; return }
    if (!$d.Snapshot) { Set-DesktopDisplay 'Checking' }
    try {
        $si=[Diagnostics.ProcessStartInfo]::new($d.Exe,'--integration-status')
        $si.WorkingDirectory=Split-Path -Parent $d.Exe
        $si.UseShellExecute=$false
        $si.CreateNoWindow=$true
        $si.RedirectStandardOutput=$true
        $si.RedirectStandardError=$true
        $proc=[Diagnostics.Process]::Start($si)
        $d.Poll=@{Process=$proc; Out=$proc.StandardOutput.ReadToEndAsync(); Err=$proc.StandardError.ReadToEndAsync(); Clock=[Diagnostics.Stopwatch]::StartNew()}
    } catch { $d.Snapshot=$null; Set-DesktopDisplay 'Unknown' }
}
function Open-DesktopTarget([ValidateSet('Open','Launch','Release')][string]$action) {
    $d=$script:companion
    if ($action -eq 'Release') {
        $path="https://github.com/$($d.Repo)/releases/latest"
        $arg=''; $cwd=''
    } else {
        if ((Get-DesktopInstallation) -ne 'Installed') { Request-DesktopStatus; return }
        $path=$d.Exe
        $cwd=Split-Path -Parent $path
        $arg=''
        if ($action -eq 'Launch') {
            if ((ConvertTo-DesktopStatus $d.Snapshot) -cne 'Ready') {
                $d.Snapshot=$null; Set-DesktopDisplay 'Unknown'; Request-DesktopStatus; return
            }
            $arg='--safe-launch'
        }
    }
    try {
        $shell=New-Object -ComObject Shell.Application
        $desktop=$shell.Windows().FindWindowSW([ref]0, [ref]$null, 8, [ref]0, 1)
        $desktop.Document.Application.ShellExecute($path, $arg, $cwd, 'open', 1)
    } catch { $d.Note.Text=T '无法通过普通桌面打开，请检查资源管理器。' 'Could not open via the user desktop. Check Explorer.' }
}
function Request-DesktopRelease {
    $d=$script:companion
    if ($d.Web) { return }
    $d.Download.Enabled=$false
    $d.Note.Text=T '正在检查 GitHub 发布页…' 'Checking GitHub Releases...'
    $pipe=[PowerShell]::Create()
    try {
        [void]$pipe.AddScript({
            param($repo)
            try {
                $uri="https://api.github.com/repos/$repo/releases/latest"
                $info=Invoke-RestMethod -Uri $uri -TimeoutSec 8 -MaximumRedirection 0 -Headers @{'User-Agent'='ClashKill-DesktopIntegration'} -ErrorAction Stop
                if ($info.html_url -clike "https://github.com/$repo/releases/tag/*" -and !$info.draft -and !$info.prerelease -and
                    @($info.assets | Where-Object { $_.name -like '*Setup.exe' }).Count) { 'Published' } else { 'Pending' }
            } catch { if ($_.Exception.Response.StatusCode -eq 404) { 'Pending' } else { 'Unknown' } }
        }.ToString()).AddArgument($d.Repo)
        $d.Web=@{Pipe=$pipe; Async=$pipe.BeginInvoke()}
    } catch { $pipe.Dispose();$d.Download.Enabled=$true;$d.Note.Text=T '无法访问发布页。' 'Release check failed.' }
}
function Update-DesktopIntegration {
    $d=$script:companion
    if ($d.Web -and $d.Web.Async.IsCompleted) {
        try {
            $answer=@($d.Web.Pipe.EndInvoke($d.Web.Async))
            if ($answer.Count -eq 1 -and $answer[0] -ceq 'Published') {
                $d.Note.Text=T '请从 GitHub 独立下载安装。' 'Download and install separately from GitHub.'
                if ($d.Panel.Visible) { Open-DesktopTarget Release }
            } elseif ($answer -contains 'Pending') {
                $d.Note.Text=T '专项保护暂未正式发布。已安装旧版可继续使用原桌面入口。' 'No stable release yet. Existing users can keep using their desktop shortcut.'
            } else { $d.Note.Text=T '无法确认发布状态，请稍后重试。' 'Release unavailable. Try again later.' }
        } catch { $d.Note.Text=T '无法确认发布状态。' 'Release status unknown.' }
        finally { $d.Web.Pipe.Dispose();$d.Web=$null;$d.Download.Enabled=$true }
    }
    $p=$d.Poll
    if ($p) {
        try {
            if ($p.Clock.Elapsed.TotalSeconds -gt 12) { throw 'Timeout' }
            if (!$p.Process.HasExited -or !$p.Out.IsCompleted -or !$p.Err.IsCompleted) {
                if ((ConvertTo-DesktopStatus $d.Snapshot) -cne 'Ready') { $d.Launch.Enabled=$false }
                return
            }
            if ($p.Process.ExitCode -ne 0 -or $p.Out.Result.Length -gt 16384) { throw 'Invalid status' }
            $d.Snapshot=$p.Out.Result | ConvertFrom-Json -ErrorAction Stop
        } catch { $d.Snapshot=$null }
        Stop-DesktopPoll
        Set-DesktopDisplay (ConvertTo-DesktopStatus $d.Snapshot)
        $d.LastCheck=[datetime]::UtcNow
    } elseif ($d.Panel.Visible) {
        if ($d.Launch.Enabled -and (ConvertTo-DesktopStatus $d.Snapshot) -cne 'Ready') { Set-DesktopDisplay 'Unknown' }
        if ($d.Open.Enabled -and ([datetime]::UtcNow - $d.LastCheck).TotalSeconds -ge 10) { Request-DesktopStatus }
    } elseif (!$d.Web) { $d.Timer.Stop() }
}
function Initialize-DesktopIntegration {
    $d=$script:companion
    $d.Entry=[Windows.Forms.Button]::new()
    $d.Entry.Text=T 'Claude 保护' 'Claude Protection'
    Set-SecondaryButtonStyle $d.Entry
    $d.Entry.SetBounds(388,305,170,38)
    $homePage.Controls.Add($d.Entry)
    $d.Panel=[Windows.Forms.Panel]::new()
    $d.Panel.SetBounds(14,14,544,332)
    Set-CardChrome $d.Panel
    $d.Panel.Visible=$false
    $homePage.Controls.Add($d.Panel)
    foreach ($key in 'Title','Caption','Note') {
        $d[$key]=[Windows.Forms.Label]::new()
        $d[$key].ForeColor=$textPrimary
        $d[$key].AutoEllipsis=$true
        $d.Panel.Controls.Add($d[$key])
    }
    $d.Title.SetBounds(20,22,498,36)
    $d.Title.Font=New-AppearanceFont $appearance.Font 14 $script:IsZh 'Bold'
    $d.Title.Text='Claude Desktop Protection'
    $d.Caption.SetBounds(20,72,498,40)
    $d.Note.SetBounds(20,118,498,90)
    $d.Note.ForeColor=$textMuted
    foreach ($key in 'Open','Launch','Download','Back','Refresh') {
        $d[$key]=[Windows.Forms.Button]::new()
        Set-SecondaryButtonStyle $d[$key]
        $d.Panel.Controls.Add($d[$key])
    }
    $d.Open.SetBounds(20,211,240,38)
    $d.Open.Text=T '打开专项保护面板' 'Open companion'
    $d.Download.Bounds=$d.Open.Bounds
    $d.Download.Text=T '前往 GitHub 下载' 'Download on GitHub'
    $d.Launch.SetBounds(277,211,240,38)
    $d.Launch.Text=T '安全启动 Claude' 'Start Claude safely'
    $d.Back.SetBounds(20,269,240,38)
    $d.Back.Text=T '返回网络保护' 'Back to network protection'
    $d.Refresh.SetBounds(277,269,240,38)
    $d.Refresh.Text=T '刷新状态' 'Refresh status'
    $d.Entry.Add_Click({
        $script:companion.Panel.BringToFront()
        $script:companion.Panel.Visible=$true
        $script:companion.Snapshot=$null
        Set-DesktopDisplay Checking
        Request-DesktopStatus
        $script:companion.Timer.Start()
    })
    $d.Back.Add_Click({
        $script:companion.Panel.Hide()
        if (!$script:companion.Web) { $script:companion.Timer.Stop(); Stop-DesktopPoll }
        $script:companion.Entry.Focus() | Out-Null
    })
    $d.Open.Add_Click({ Open-DesktopTarget Open })
    $d.Launch.Add_Click({ Open-DesktopTarget Launch })
    $d.Download.Add_Click({ Request-DesktopRelease })
    $d.Refresh.Add_Click({ Request-DesktopStatus })
    $d.Timer=[Windows.Forms.Timer]::new()
    $d.Timer.Interval=300
    $d.Timer.Add_Tick({ Update-DesktopIntegration })
}
function Stop-DesktopIntegration {
    $d=$script:companion
    if ($d.Timer) { $d.Timer.Stop(); $d.Timer.Dispose() }
    Stop-DesktopPoll
    if ($d.Web) { $d.Web.Pipe.Stop();$d.Web.Pipe.Dispose();$d.Web=$null }
}
