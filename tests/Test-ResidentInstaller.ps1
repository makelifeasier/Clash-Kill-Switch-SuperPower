#Requires -Version 5.1
# Compile only against a fake filter store. Do not run Setup, access service control or touch WFP.
$ErrorActionPreference = 'Stop'
$installer = Join-Path (Split-Path $PSScriptRoot) 'installer\Installer.cs'
$source = [IO.File]::ReadAllText($installer) + [Environment]::NewLine +
    [IO.File]::ReadAllText((Join-Path (Split-Path $installer) 'Maintenance.cs'))
$stub = @'
namespace ClashPrivacy {
    internal class Machine {}
    internal class PrivacyStore {
        public PrivacyStore(Machine m, bool zh) {}
        public static IDisposable Lock() {return null;}
        public bool HasChanges() {return false;}
        public void RestoreAll() {throw new Exception("Unexpected recovery");}
    }
}
internal static class ClashKillSwitch
{
    public sealed class Layer { public string Name { get; set; } }
    public static Layer[] AuditHighWeightSublayers(ushort weight) { throw new Exception("Unexpected live audit"); }
    public static bool Present, Verified, KeepOnRelease, ReadFailed, ExtraFilters, Leased;
    public static readonly HashSet<string> AppKeys = new HashSet<string>();
    public static HashSet<string> ReadApplicationFilters(Guid layer, Guid provider, bool stopped)
    {
        if (layer != new Guid("0eab61bb-6874-4726-a348-8c3f7db5b8a7") ||
            provider != new Guid("e9a95a75-8a7f-4e77-8292-ab2e24cf0346")) throw new Exception("Wrong WFP owner.");
        if (ReadFailed || (stopped && Leased)) throw new InvalidOperationException("Application state unconfirmed.");
        return new HashSet<string>(AppKeys);
    }
    public static bool ResidentStandbyMatches(bool expected)
    {
        if (ReadFailed) throw new InvalidOperationException("Cannot read filters");
        return expected == Present && !ExtraFilters && (!expected || Verified);
    }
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
            Program.RequireTrayCheck(0, "CLASHKILL_TRAY_OK\r\n", "");
            MustReject(() => Program.RequireTrayCheck(0, "", ""), "Silent failure accepted");
            MustReject(() => Program.RequireTrayCheck(0, "CLASHKILL_TRAY_OK\nnoise", ""), "Unexpected output accepted");
            MustReject(() => Program.RequireTrayCheck(1, "CLASHKILL_TRAY_OK", ""), "Nonzero exit accepted");
            MustReject(() => Program.RequireTrayCheck(0, "CLASHKILL_TRAY_OK", "error"), "Error stream ignored");
            Need(!Program.ReadResidentForUpgrade(), "Changed default");
            Program.CheckProtectionOffBeforeInstall(() => false);
            MustReject(() => Program.CheckProtectionOffBeforeInstall(() => true), "Active protection allowed");
            MustReject(() => Program.CheckProtectionOffBeforeInstall(() => { throw new InvalidOperationException(); }),
                "Unknown activity allowed");
            ClashKillSwitch.ExtraFilters = true;
            MustReject(() => Program.ReadResidentForUpgrade(), "Orphan exception allowed");
            ClashKillSwitch.ExtraFilters = false;
            Program.CheckResidentBeforeUninstall();
            ClashKillSwitch.Present = true;
            MustReject(() => Program.ReadResidentForUpgrade(), "Incomplete protection ignored on upgrade");
            MustReject(Program.CheckResidentBeforeUninstall, "Partial protection ignored on uninstall");
            ClashKillSwitch.Verified = true;
            Need(Program.ReadResidentForUpgrade(), "Standby upgrade refused");
            Program.RequireResidentState(true);
            MustReject(() => Program.RequireResidentState(false), "New resident state ignored during update");
            ClashKillSwitch.Present = false;
            MustReject(() => Program.RequireResidentState(true), "Lost standby ignored during rollback");
            ClashKillSwitch.Present = true;
            ClashKillSwitch.ExtraFilters = true;
            MustReject(() => Program.ReadResidentForUpgrade(), "Standby allowed with active mirror");
            ClashKillSwitch.ExtraFilters = false;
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
    'System.dll', 'System.Xml.dll', 'System.Core.dll', 'System.ServiceProcess.dll', 'System.Web.Extensions.dll',
    'System.Drawing.dll', 'System.Windows.Forms.dll', 'System.IO.Compression.dll', 'System.IO.Compression.FileSystem.dll'
)
$checks = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'MaintenanceTests.cs'))
Add-Type -TypeDefinition ($source + [Environment]::NewLine + $stub + [Environment]::NewLine + $checks) -ReferencedAssemblies $refs
[MihomoKillSwitchSetup.ResidentInstallerChecks]::Run()
"PASS $([MihomoKillSwitchSetup.MaintenanceChecks]::Run()) maintenance checks"
'PASS resident setup, upgrade, uninstall and explicit recovery checks'
