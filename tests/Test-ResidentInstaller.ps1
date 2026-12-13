#Requires -Version 5.1
# Compile only against a fake filter store. Do not run Setup, access service control or touch WFP.
$ErrorActionPreference = 'Stop'
$installer = Join-Path (Split-Path $PSScriptRoot) 'installer\Installer.cs'
$source = [IO.File]::ReadAllText($installer)
$stub = @'
internal static class ClashKillSwitch
{
    public static bool Present, Verified, KeepOnRelease, ReadFailed;
    public static int Releases, Prunes;
    public static bool ResidentHasObjects()
    {
        if (ReadFailed) throw new InvalidOperationException("Cannot read filters");
        return Present;
    }
    public static bool ResidentVerified() { return Verified; }
    public static void SetResident(bool enabled)
    {
        if (enabled) throw new Exception("Installer must never auto-enable");
        ++Releases;
        if (!KeepOnRelease) Present = false;
    }
    public static void PruneResidentSublayer() { ++Prunes; }
}

namespace MihomoKillSwitchSetup
{
    public static class ResidentInstallerChecks
    {
        private static void Need(bool ok, string reason)
        {
            if (!ok) throw new Exception(reason);
        }
        private static void MustReject(Action action, string reason)
        {
            try { action(); }
            catch (InvalidOperationException) { return; }
            throw new Exception(reason);
        }
        public static void Run()
        {
            Need(!Program.ReadResidentForUpgrade(), "Changed default");
            Program.CheckResidentBeforeUninstall();
            ClashKillSwitch.Present = true;
            MustReject(() => Program.ReadResidentForUpgrade(), "Incomplete protection ignored on upgrade");
            MustReject(Program.CheckResidentBeforeUninstall, "Partial protection ignored on uninstall");
            ClashKillSwitch.Verified = true;
            Need(Program.ReadResidentForUpgrade(), "Standby upgrade refused");
            MustReject(Program.CheckResidentBeforeUninstall, "Resident uninstall accepted");
            ClashKillSwitch.ReadFailed = true;
            MustReject(Program.CheckResidentBeforeUninstall, "Unknown state accepted");
            ClashKillSwitch.ReadFailed = false;
            Need(!Program.ReleaseResidentAfterConfirmation(() => false), "Cancel returned success");
            Need(ClashKillSwitch.Releases == 0 && ClashKillSwitch.Prunes == 0, "Unexpected mutation");
            ClashKillSwitch.KeepOnRelease = true;
            MustReject(() => Program.ReleaseResidentAfterConfirmation(() => true), "Unverified release accepted");
            ClashKillSwitch.KeepOnRelease = false;
            Need(Program.ReleaseResidentAfterConfirmation(() => true), "Confirmed release failed");
            Need(ClashKillSwitch.Releases == 2 && ClashKillSwitch.Prunes == 2, "Cleanup skipped");
            Program.CheckResidentBeforeUninstall();
        }
    }
}
'@
$refs = @(
    'System.dll', 'System.Core.dll', 'System.ServiceProcess.dll', 'System.Web.Extensions.dll',
    'System.Drawing.dll', 'System.Windows.Forms.dll', 'System.IO.Compression.dll', 'System.IO.Compression.FileSystem.dll'
)
Add-Type -TypeDefinition ($source + [Environment]::NewLine + $stub) -ReferencedAssemblies $refs
[MihomoKillSwitchSetup.ResidentInstallerChecks]::Run()
'PASS resident setup, upgrade, uninstall and explicit recovery checks'
