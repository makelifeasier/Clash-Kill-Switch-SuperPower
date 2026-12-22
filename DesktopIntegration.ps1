# Optional shortcut to the independently managed desktop protection application.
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
    $d.Option.Text = T '显示 Claude 专项入口（需单独安装）' 'Show Claude protection (separate app)'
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
