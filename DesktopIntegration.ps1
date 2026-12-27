# Optional shortcut and on-demand status to the independently managed desktop protection application.
$script:companion = @{
    Exe = Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'ClaudeDesktopProtection\ClaudeDesktopProtection.exe'
    Downloads = 'https://github.com/makelifeasier/claude-desktop-protection/releases/latest'
}

function Get-DesktopPreference {
    try {
        $value = Get-ItemPropertyValue -LiteralPath $appearanceKey -Name ShowDesktopProtection -ErrorAction Stop
        return ($value -is [int] -and $value -eq 1)
    } catch { return $false }
}

function Save-DesktopPreference([bool]$enabled) {
    if (!(Test-Path -LiteralPath $appearanceKey)) { [void](New-Item -Path $appearanceKey -ErrorAction Stop) }
    [void](New-ItemProperty -LiteralPath $appearanceKey -Name ShowDesktopProtection -PropertyType DWord -Value ([int]$enabled) -Force -ErrorAction Stop)
}

function Get-DesktopInstallation {
    $exe = $script:companion.Exe
    try {
        if (!(Test-Path -LiteralPath $exe -PathType Leaf -ErrorAction Stop)) { return 'Absent' }
        $dir = Split-Path -Parent $exe
        foreach ($name in 'ClaudeDesktopProtection.exe','Status.ps1','Common.ps1','Filter.dll','Open.ps1') {
            if (!(Test-ProtectedExecutablePath (Join-Path $dir $name) -RequireTrustedAncestors)) { return 'Untrusted' }
        }
        return 'Installed'
    } catch { return 'Untrusted' }
}

function Invoke-DesktopShell([string]$path, [string]$directory = '') {
    # Run via Explorer so the companion opens as the ordinary desktop user.
    $shell = New-Object -ComObject Shell.Application
    $desktop = $shell.Windows().FindWindowSW([ref]0, [ref]$null, 8, [ref]0, 1)
    $desktop.Document.Application.ShellExecute($path, '', $directory, 'open', 1)
}

function Confirm-DesktopDownload([string]$installation) {
    $message = if ($installation -eq 'Untrusted') {
        T '无法核实专项程序的安装。是否打开独立项目的 GitHub 下载页？' 'The companion installation could not be verified. Open its GitHub download page?'
    } else {
        T 'Claude Desktop Protection 需要单独安装。是否打开其 GitHub 下载页？' 'Claude Desktop Protection is a separate download. Open its GitHub release page?'
    }
    return [Windows.Forms.MessageBox]::Show($form,$message,'Claude Desktop Protection','YesNo','Information','Button2') -eq 'Yes'
}

function Open-DesktopCompanion {
    $d = $script:companion
    if (!$d.Preference) { return }
    try {
        $installation = Get-DesktopInstallation
        if ($installation -eq 'Installed') {
            Invoke-DesktopShell $d.Exe (Split-Path -Parent $d.Exe)
        } elseif (Confirm-DesktopDownload $installation) {
            Invoke-DesktopShell $d.Downloads
        }
    } catch {
        [void][Windows.Forms.MessageBox]::Show($form,(T '无法从普通桌面打开，请检查资源管理器。' 'Could not open from the desktop. Check Explorer.'),$appName,'OK','Warning')
    }
}

function Initialize-DesktopIntegration {
    $d = $script:companion
    $d.Preference = Get-DesktopPreference
    $d.Entry = [Windows.Forms.Button]::new()
    $d.Entry.Text = T 'Claude 专项保护' 'Claude Protection'
    Set-SecondaryButtonStyle $d.Entry
    $d.Entry.SetBounds(388,305,170,38)
    $networkPage.Controls.Add($d.Entry)
    $d.Entry.Add_Click({ Open-DesktopCompanion })

    $d.Option = [Windows.Forms.CheckBox]::new()
    $d.Option.Text = T '显示 Claude 入口及按需诊断（需单独安装）' 'Show Claude shortcut and diagnostics (separate app)'
    $d.Option.SetBounds(14, 62, 514, 26)
    $d.Option.Checked = $d.Preference
    $startupCard.Controls.Add($d.Option)
    $d.Entry.Visible = $d.Preference
    Set-ProtectionRow $d.Preference
    $d.Option.Add_CheckedChanged({
        $d = $script:companion
        if ($d.Option.Checked -eq $d.Preference) { return }
        try { Save-DesktopPreference $d.Option.Checked }
        catch {
            $d.Option.Checked = $d.Preference
            [void][Windows.Forms.MessageBox]::Show($form,(T '无法保存入口设置，请检查当前用户权限。' 'Could not save the launcher preference.'),$appName,'OK','Warning')
            return
        }
        $d.Preference = $d.Option.Checked
        $d.Entry.Visible = $d.Preference
        Set-ProtectionRow $d.Preference
    })
}

# Consumes the independent product's v1 status schema. Never return its raw data
# to the tray, clipboard or diagnostics logs.
function ConvertFrom-DesktopStatus($s) {
    $unknown = @{ State='Unknown' }
    if ($s -isnot [pscustomobject] -or $s.SchemaVersion -isnot [int] -or $s.SchemaVersion -ne 1 -or
        $s.Product -isnot [string] -or $s.Product -cne 'ClaudeDesktopProtection' -or
        $s.Version -isnot [string] -or $s.Version -cnotmatch '\A1\.[0-9]{1,4}\.[0-9]{1,4}\z' -or
        $s.State -isnot [string] -or $s.Reason -isnot [string] -or
        $s.Ready -isnot [bool] -or $s.Enabled -isnot [bool] -or $s.Linked -isnot [bool]) { return $unknown }
    if ($s.State -ceq 'Ready') {
        if (!$s.Ready -or !$s.Enabled -or $s.Reason -cne 'Verified' -or
            $s.ClashCompatible -isnot [bool] -or !$s.ClashCompatible) { return $unknown }
        try {
            $now = [DateTimeOffset]::UtcNow
            $at = [DateTimeOffset]::ParseExact($s.CheckedUtc,'o',[Globalization.CultureInfo]::InvariantCulture)
            $until = [DateTimeOffset]::ParseExact($s.ValidUntilUtc,'o',[Globalization.CultureInfo]::InvariantCulture)
            if ($at -gt $now -or ($now-$at).TotalSeconds -gt 30 -or $until -le $now) { return $unknown }
        } catch { return $unknown }
    } elseif ($s.Ready -or $s.State -cnotin 'NotRunning','Checking','Isolated','Fault','Disabled' -or
        ($s.State -eq 'Disabled' -and ($s.Enabled -or $s.Reason -cnotin 'Disabled','NotConfigured')) -or
        ($s.State -eq 'NotRunning' -and $s.Reason -cne 'RelayStopped') -or
        ($s.State -notin 'Disabled','Fault' -and !$s.Enabled)) { return $unknown }
    $result = @{ State=$s.State; Version=$s.Version }
    if ($s.State -ne 'Fault' -or $s.Enabled) { $result.Enabled=$s.Enabled; $result.Linked=$s.Linked }
    if ($s.Reason -cmatch '\A[A-Za-z]{1,48}\z') { $result.Reason=$s.Reason }
    return $result
}

function Get-DesktopDiagnostic {
    $failed = @{ State='Unavailable' }
    try {
        $installation = Get-DesktopInstallation
        if ($installation -ceq 'Absent') { return @{ State='Absent' } }
        if ($installation -cne 'Installed') { return @{ State='Untrusted' } }
        $dir = Split-Path -Parent $script:companion.Exe
        $ps = Join-Path ([Environment]::GetFolderPath('System')) 'WindowsPowerShell\v1.0\powershell.exe'
        $si = [Diagnostics.ProcessStartInfo]::new($ps, ('-NoProfile -NonInteractive -File "' + (Join-Path $dir 'Status.ps1') + '"'))
        $si.WorkingDirectory = $dir
        $si.UseShellExecute = $false
        $si.CreateNoWindow = $true
        $si.RedirectStandardOutput = $true
        $si.RedirectStandardError = $true
        $child = [Diagnostics.Process]::Start($si)
        try {
            $out = $child.StandardOutput.ReadToEndAsync()
            $err = $child.StandardError.ReadToEndAsync()
            if (!$child.WaitForExit(12000)) { try { $child.Kill() } catch {}; return $failed }
            if ($child.ExitCode -ne 0 -or !$out.Wait(500) -or !$err.Wait(500) -or $err.Result -or
                !$out.Result -or $out.Result.Length -gt 4096) { return $failed }
            return ConvertFrom-DesktopStatus (ConvertFrom-Json -InputObject $out.Result -ErrorAction Stop)
        } finally { $child.Dispose() }
    } catch { return $failed }
}
