namespace MihomoKillSwitchSetup
{
    using System;
    using System.IO;
    using System.Collections.Generic;
    using System.ServiceProcess;
    using System.Windows.Forms;

    // Fake receipt and task definition. Nothing here starts Setup, stops a process,
    // changes Task Scheduler, calls WFP or modifies the Windows registry.
    public static class MaintenanceChecks
    {
        static int count;
        static void Need(bool result, string reason)
        {
            count++;
            if (!result) throw new Exception(reason);
        }
        static void Reject<T>(Action action, string reason) where T : Exception
        {
            count++;
            try { action(); }
            catch (T) { return; }
            throw new Exception(reason);
        }

        static void TaskCases()
        {
            string dir = @"C:\Program Files\Example";
            string args = "-NoProfile -WindowStyle Hidden -ExecutionPolicy RemoteSigned -File \"" + dir + "\\TrayEntry.ps1\"";
            string xml = "<Task xmlns='http://schemas.microsoft.com/windows/2004/02/mit/task'>" +
                "<Principals><Principal><UserId>S-1-5-21-1</UserId><LogonType>InteractiveToken</LogonType>" +
                "<RunLevel>HighestAvailable</RunLevel></Principal></Principals>" +
                "<Triggers><LogonTrigger><UserId>Test</UserId></LogonTrigger></Triggers>" +
                "<Actions><Exec><Command>" + Program.SystemPsExe + "</Command><Arguments>" +
                args + " -AutoEnable</Arguments></Exec></Actions></Task>";
            Func<string, bool> owns = definition => Program.OwnsLogonTask(definition, dir, "S-1-5-21-1", "Test");
            Need(owns(xml), "Expected exact tray action");
            Need(owns(xml.Replace(" -AutoEnable", "").Replace("RemoteSigned", "Bypass")), "Legacy task lost");
            foreach (string foreign in new[] { null, xml.Replace(dir, dir + "Old"), xml.Replace("TrayEntry", "Other"),
                xml.Replace("S-1-5-21-1", "Other"), xml.Replace(">Test<", ">Other<"), xml.Replace("HighestAvailable", "LeastPrivilege"),
                xml.Replace("LogonTrigger", "BootTrigger"), xml.Replace("InteractiveToken", "Password"),
                xml.Replace("</Actions>", "<Exec/></Actions>"), xml.Replace(" -AutoEnable", " -Other"),
                xml.Replace(Program.SystemPsExe, "other.exe"), xml.Replace("<Command>", "<Command>unknown</Command><Command>") })
            {
                try { Need(!owns(foreign), "Foreign task accepted"); }
                catch (InvalidDataException) { count++; }
            }
            Reject<System.Xml.XmlException>(() => owns("<!DOCTYPE Task><Task/>"), "DTD accepted");
            int writes = 0;
            Program.RemoveVerifiedTask(null, () => { throw new Exception("absent read"); }, () => writes++);
            Reject<IOException>(() => Program.RemoveVerifiedTask(xml, () => "replaced", () => writes++), "Replaced task");
            Reject<UnauthorizedAccessException>(() => Program.RemoveVerifiedTask(xml,
                () => { throw new UnauthorizedAccessException(); }, () => writes++), "Read denied");
            Need(writes == 0, "Unexpected task write");
            Reject<IOException>(() => Program.RemoveVerifiedTask(xml, () => xml, () => writes++), "Delete readback missing");
            Program.RemoveVerifiedTask(xml, () => writes == 1 ? xml : null, () => writes++);
            Need(writes == 2, "Task not removed");
            Need(Program.OwnedShortcut(Program.SystemPsExe, args, dir), "Tray link");
            Need(!Program.OwnedShortcut(Program.SystemPsExe, args.Replace(dir, dir + "2"), dir), "Sibling link");
            Need(!Program.OwnedShortcut("other.exe", args, dir), "Arbitrary exe link");
            Need(Program.OwnedShortcut(dir + "\\Uninstall.exe", "--maintenance", dir), "Maintenance link");
            Need(!Program.OwnedShortcut(dir + "\\Uninstall.exe", "--other", dir), "Foreign maintenance link");
        }

        static void CoreCases()
        {
            string a = new string('A', 64), b = new string('B', 64), c = new string('C', 64);
            string enabled = "{\"Schema\":1,\"Original\":\"" + a + "\",\"Managed\":\"" + b +
                "\",\"Verge\":\"2.6.0\",\"Mode\":\"rule\",\"Tun\":true,\"Phase\":\"Enabled\"}";
            string restored = enabled.Replace("Enabled", "Restored");
            string pending = enabled.Replace("Enabled", "Pending");
            Need(!Program.NeedsCoreRestore(null, null, null, b), "No managed installation");
            Need(Program.NeedsCoreRestore(enabled, a, b, b), "Must restore");
            Need(Program.NeedsCoreRestore(pending, a, a, b), "Pending must complete");
            Need(!Program.NeedsCoreRestore(restored, a, a, b), "Already restored");
            Need(!Program.NeedsCoreRestore(enabled, c, c, b), "Vendor update must be kept");
            Reject<InvalidOperationException>(() => Program.NeedsCoreRestore(enabled, c, b, b), "Changed vendor");
            Reject<InvalidOperationException>(() => Program.NeedsCoreRestore(enabled, a, c, b), "Third-party replacement");
            Reject<InvalidOperationException>(() => Program.NeedsCoreRestore(enabled, null, b, b), "Missing original");
            Reject<InvalidOperationException>(() => Program.NeedsCoreRestore(null, a, b, b), "Lost record");
            Reject<InvalidOperationException>(() => Program.NeedsCoreRestore(restored, a, b, b), "Stale receipt");
            Reject<InvalidOperationException>(() => Program.NeedsCoreRestore("{}", a, b, b), "Malformed receipt");
        }

        static void Files()
        {
            string dir = Path.Combine(Path.GetTempPath(), "ClashKill-test-" + Guid.NewGuid().ToString("N"));
            string[] names = { "Uninstall.exe", "TrayEntry.ps1", "Tray.ps1", "install-manifest.txt" };
            var allow = new HashSet<string>(names, StringComparer.OrdinalIgnoreCase);
            string exe = Path.Combine(dir, names[0]), manifest = Path.Combine(dir, names[3]);
            string locked = Path.Combine(dir, names[2]), extra = Path.Combine(dir, "keep.txt");
            Directory.CreateDirectory(dir);
            try
            {
                foreach (string name in names) File.WriteAllText(Path.Combine(dir, name), name);
                File.WriteAllText(extra, "mine");
                Need(Program.ReadOwnedUninstallNames(names, allow).Length == 4, "Valid receipt");
                foreach (string bad in new[] { "..\\Tray.ps1", "keep.txt", "TrayEntry.ps1", "Tray.ps1:other", "" })
                    Reject<ArgumentException>(() => Program.ReadOwnedUninstallNames(new[] { names[0], names[1], bad, names[3] }, allow), "Unsafe receipt");
                using (var handle = File.Open(locked, FileMode.Open, FileAccess.Read, FileShare.None))
                {
                    Reject<IOException>(() => Program.CheckRemovableFiles(dir, names, false), "Missed locked file");
                    Reject<IOException>(() => Program.RemovePayload(dir, names), "Missed mid-removal lock");
                    Need(File.Exists(exe) && File.Exists(manifest), "Lost retry after lock");
                }
                Program.CheckRemovableFiles(dir, names, true);
                Program.RemovePayload(dir, names);
                File.SetAttributes(exe, FileAttributes.ReadOnly);
                Reject<UnauthorizedAccessException>(() => Program.CommitRemoval(dir, () => { throw new UnauthorizedAccessException(); }), "Registry failure hidden");
                Need(File.ReadAllText(exe) == names[0] && File.ReadAllText(manifest) == names[3], "Retry data lost");
                int removes = 0;
                Program.CommitRemoval(dir, () => removes++);
                Need(removes == 1 && !File.Exists(exe) && !File.Exists(manifest), "Retry did not finish");
                Need(File.ReadAllText(extra) == "mine" && Directory.GetFiles(dir).Length == 1, "Unrelated file lost");
                string pending = Directory.CreateDirectory(Path.Combine(dir, "pending")).FullName;
                string shared = Directory.CreateDirectory(Path.Combine(dir, "protected")).FullName;
                string policy = Path.Combine(pending, "policy-" + Guid.NewGuid().ToString("N") + ".json");
                string personal = Path.Combine(shared, "config.yaml"), unknown = Path.Combine(pending, "other.json");
                File.WriteAllText(personal, "personal");
                File.WriteAllText(policy, "temporary");
                File.WriteAllText(unknown, "unknown");
                string work = Directory.CreateDirectory(Path.Combine(dir,"protected-run")).FullName;
                string orphan = Directory.CreateDirectory(Path.Combine(work,"cache-"+Guid.NewGuid().ToString("N"))).FullName;
                string mine = Directory.CreateDirectory(Path.Combine(work,"cache-"+Guid.NewGuid().ToString("N"))).FullName;
                File.WriteAllText(orphan+".owned","");
                File.WriteAllText(Path.Combine(orphan,"cache.db"),"test");
                File.WriteAllText(Path.Combine(mine,"test"),"personal");
                // v1.9.0 used this shared path without an ownership receipt.
                string legacyCache = Path.Combine(work, "cache.db");
                File.WriteAllText(legacyCache, "unknown owner");
                Need(Program.CleanMachineDirectory(dir), "Retained flat cache was not reported");
                Need(!Directory.Exists(orphan) && !File.Exists(orphan+".owned"),"Orphaned proxy cache");
                Need(File.ReadAllText(Path.Combine(mine,"test"))=="personal","Unowned cache removed");
                Need(File.ReadAllText(legacyCache) == "unknown owner", "Unmarked legacy cache removed");
                File.Delete(legacyCache);
                File.Delete(Path.Combine(mine,"test"));
                Directory.Delete(mine,false);
                Need(!File.Exists(policy), "Pending product file left behind");
                Need(File.ReadAllText(personal) == "personal" && File.ReadAllText(unknown) == "unknown", "Personal data lost");
                File.Delete(unknown);
                File.Delete(personal);
                Need(!Program.CleanMachineDirectory(dir), "Empty work directory reported a legacy cache");
                Need(!Program.CleanMachineDirectory(dir), "Missing work directory reported a legacy cache");
                Need(!Directory.Exists(shared) && !Directory.Exists(pending), "Empty product folders left behind");
                Need(!Directory.Exists(work), "Empty proxy work directory left behind");
            }
            finally
            {
                foreach (string name in names) File.Delete(Path.Combine(dir, name));
                File.Delete(extra);
                Directory.Delete(dir, false);
            }
        }

        static void UpgradeCases()
        {
            string dir = Path.Combine(Path.GetTempPath(), "ClashKill-upgrade-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(dir);
            string policy = Path.Combine(dir, "app-policy.json"), mode = Path.Combine(dir, "mode-interlock.json");
            string image = Path.Combine(dir, "previous.exe"), staged = Path.Combine(dir, "candidate.exe");
            string backup = Path.Combine(dir, "saved.exe");
            int starts = 0, reads = 0;
            Action inactive = () => Program.CheckProtectionOffBeforeInstall(() => { reads++; return Program.ReadModeProtectionPolicyActive(mode); });
            Action start = () => starts++;
            Func<Program.ApplicationUpgrade> capture = () => new Program.ApplicationUpgrade(policy, image, staged);
            try
            {
                // Off, fresh install, then an actual sharing violation and retry.
                File.WriteAllText(staged, "restricted");
                var fresh = capture();
                fresh.Require(true, false);
                File.Copy(staged, image);
                fresh.Require(true, true);
                File.WriteAllText(image, "previous");
                string previousHash = Program.BackupInstallFile(image, backup);
                Reject<IOException>(() => Program.BackupInstallFile(image, backup), "Existing backup overwritten");
                var off = capture();
                using (var busy = File.OpenRead(image))
                    Reject<IOException>(() => File.Copy(staged, image, true), "Expected a real file lock");
                off.Require(true, false);
                File.Copy(staged, image, true);
                off.Require(true, true);
                Reject<InvalidOperationException>(() => Program.ResumeAfterRollback(off, false, true, inactive, start), "Partial rollback started service");
                Need(starts == 0, "Wrong image started");
                Program.RestoreInstallFile(backup, image, previousHash);
                // The stop completes only after Setup has entered rollback.
                bool restart = false;
                Action requested = () => restart = true;
                Reject<System.ServiceProcess.TimeoutException>(() => Program.StopForMaintenance(
                    ServiceControllerStatus.Running, () => { }, requested,
                    () => { throw new System.ServiceProcess.TimeoutException(); }), "Stop timeout swallowed");
                Program.ResumeAfterRollback(off, false, restart, inactive, start);
                Need(starts == 1 && reads == 3, "Off rollback must verify before and after restart");

                // Active protection and an in-progress handoff both pause Setup.
                foreach (string json in new[] { "{\"mode\":\"global\"}", "{\"mode\":\"rule\"}",
                    "{\"mode\":\"off\",\"requested\":\"rule\"}", "{\"mode\":\"off\",\"requested\":null}", "{" })
                {
                    File.WriteAllText(mode, json);
                    Reject<InvalidOperationException>(() => Program.ResumeAfterRollback(off, false, true, inactive, start), "Active or uncertain handoff accepted");
                }
                Need(starts == 1, "Started during a pending handoff");
                File.WriteAllText(mode, "{\"mode\":\"off\",\"claudeHosts\":[]}");
                inactive();
                restart = false;
                Action unexpected = () => { throw new Exception("Unexpected stop or wait"); };
                Program.StopForMaintenance(ServiceControllerStatus.Stopped, unexpected, requested, unexpected);
                Program.StopForMaintenance(ServiceControllerStatus.StopPending, unexpected, requested, () => { });
                Reject<InvalidOperationException>(() => Program.StopForMaintenance(ServiceControllerStatus.Running,
                    () => { throw new InvalidOperationException(); }, requested, unexpected), "Stop rejection swallowed");
                Program.ResumeAfterRollback(off, false, restart, inactive, start);
                Need(starts == 1, "Started a previously stopped service");

                // Losing standby, residual leases and drift during service restart.
                ClashKillSwitch.Present = ClashKillSwitch.Verified = true;
                ClashKillSwitch.ExtraFilters = true;
                Reject<InvalidOperationException>(() => Program.ResumeAfterRollback(off, true, true, inactive, start), "Residual standby lease");
                ClashKillSwitch.ExtraFilters = false;
                ClashKillSwitch.Present = false;
                Reject<InvalidOperationException>(() => Program.ResumeAfterRollback(off, true, true, inactive, start), "Lost standby");
                Need(starts == 1, "Restarted before verifying standby");
                ClashKillSwitch.Present = true;
                Program.ResumeAfterRollback(off, true, true, inactive, start);
                Need(starts == 2, "Verified standby recovery");
                Reject<InvalidOperationException>(() => Program.ResumeAfterRollback(off, true, true, inactive,
                    () => { starts++; ClashKillSwitch.Present = false; }), "Lost standby after service start");
                Need(starts == 3, "Missing after-start fault");

                // A legacy image cannot automatically regain a protected proxy.
                string active = "{\"SchemaVersion\":1,\"Enabled\":true,\"ServiceHosting\":true}";
                File.WriteAllText(policy, active);
                Reject<InvalidOperationException>(() => capture(), "Missing persistent blocks");
                ClashKillSwitch.AppKeys.Add("block4");
                ClashKillSwitch.AppKeys.Add("block6");
                Reject<InvalidOperationException>(() => capture(), "Unaudited previous image");
                File.Copy(staged, image, true);
                ClashKillSwitch.Leased = true;
                var app = capture();
                app.Require(false, false);
                Reject<InvalidOperationException>(() => app.Require(true, false), "Temporary permit survived service stop");
                Reject<InvalidOperationException>(() => Program.ResumeAfterRollback(app, false, true, inactive, start), "Restarted before permit removal");
                ClashKillSwitch.Leased = false;
                app.Require(true, false);
                ClashKillSwitch.AppKeys.Remove("block6");
                ClashKillSwitch.AppKeys.Add("other");
                Reject<InvalidOperationException>(() => app.Require(true, true), "Rule substitution missed");
                ClashKillSwitch.AppKeys.Remove("other");
                ClashKillSwitch.AppKeys.Add("block6");
                File.WriteAllText(policy, active + " ");
                Reject<InvalidOperationException>(() => Program.ResumeAfterRollback(app, false, true, inactive, start), "Policy drift");
                File.Delete(policy);
                Reject<InvalidOperationException>(() => app.Require(true, false), "Missing policy");
                Reject<InvalidOperationException>(() => capture(), "Orphan filters");
                File.WriteAllText(policy, active);
                using (var busy = File.Open(policy, FileMode.Open, FileAccess.ReadWrite, FileShare.None))
                    Reject<InvalidOperationException>(() => app.Require(true, false), "Unreadable policy");
                Need(starts == 3, "App restart on uncertain state");
                Program.ResumeAfterRollback(app, false, true, inactive, start);
                Need(starts == 4, "Verified restricted repair could not restart");
                foreach (string bad in new[] { "", "{}", "{\"Enabled\":\"false\"}", "{\"Enabled\":true,\"ServiceHosting\":null}", new string('x',65537) })
                {
                    File.WriteAllText(policy, bad);
                    Reject<InvalidOperationException>(() => capture(), "Invalid app policy");
                }
            }
            finally
            {
                ClashKillSwitch.AppKeys.Clear();
                ClashKillSwitch.Leased = ClashKillSwitch.Present = ClashKillSwitch.Verified = ClashKillSwitch.ExtraFilters = false;
                foreach (string file in new[] { policy, mode, image, staged, backup }) File.Delete(file);
                Directory.Delete(dir, false);
            }
        }

        public static int Run()
        {
            string source = Path.GetTempFileName(), target = Path.GetTempFileName();
            try
            {
                File.WriteAllText(target, "prior");
                File.Delete(source);
                string originalHash = Program.BackupInstallFile(target, source);
                File.WriteAllText(target, "partial");
                using (var busy = File.OpenRead(target))
                    Reject<IOException>(() => Program.RestoreInstallFile(source, target, originalHash), "Different locked file");
                Program.RestoreInstallFile(source, target, originalHash);
                using (var busy = File.OpenRead(target)) Program.RestoreInstallFile(source, target, originalHash);
                Need(File.ReadAllText(target) == "prior", "Rollback content");
                File.WriteAllText(source, "unexpected change");
                Reject<IOException>(() => Program.RestoreInstallFile(source, target, originalHash), "Changed backup used as rollback reference");
                Need(File.ReadAllText(target) == "prior", "Changed backup replaced original");
                File.WriteAllText(target, "candidate");
                Reject<IOException>(() => Program.RestoreInstallFile(source, target, originalHash), "Changed backup written over candidate");
                Need(File.ReadAllText(target) == "candidate", "Changed backup replaced candidate");
            }
            finally { File.Delete(source); File.Delete(target); }
            string root = @"C:\Program Files\Example";
            string pending = root + @"\MihomoAppGuard.exe";
            foreach (string path in new[] { pending, root, @"\??\" + pending, @"!\??\" + pending.ToLowerInvariant(),
                @"\\?\" + pending, @"\DosDevices\" + pending, @"!\\.\" + pending,
                root + @"\core\..\settings.json", root + @"\CoreSwitch\approved.sha256" })
            {
                Reject<InvalidOperationException>(() => Program.CheckPendingFiles(new[] { path, "" }, root), "Pending delete");
                Reject<InvalidOperationException>(() => Program.CheckPendingFiles(new[] { @"C:\temp\foo", path }, root), "Pending replacement");
            }
            Reject<InvalidOperationException>(() => Program.CheckPendingFiles("malformed", root), "Malformed pending list");
            Program.CheckPendingFiles(new[] { @"C:\temp\unrelated", "", root + @"2\foo", root + ".bak" }, root);
            Program.CheckPendingFiles(null, root);
            UpgradeCases();
            TaskCases();
            CoreCases();
            Files();
            var old = Tuple.Create(@"C:\Program Files\Example", "1.7.0");
            Program.RequireAppUpgrade(old, old.Item1, old.Item2);
            Reject<InvalidOperationException>(() => Program.RequireAppUpgrade(old, old.Item1 + "2", old.Item2), "Different target");
            Reject<InvalidOperationException>(() => Program.RequireAppUpgrade(old, old.Item1, "1.6.9"), "Installation changed");
            Reject<InvalidOperationException>(() => Program.RequireAppUpgrade(Tuple.Create(old.Item1, "2.0.1"), old.Item1, "2.0.1"), "Repair as upgrade");
            Reject<InvalidOperationException>(() => Program.RequireAppUpgrade(Tuple.Create<string,string>(null, null), null, null), "Upgrade without install");
            Need(Program.IsUpgrade("1.7.0"), "Older version");
            Need(Program.IsUpgrade("1.9.0"), "Earlier release");
            Need(Program.IsUpgrade("1.10.0"), "Earlier release");
            Need(Program.IsUpgrade("2.0.0"), "Previous stable version");
            Need(!Program.IsUpgrade("2.0.1"), "Same version");
            Reject<InvalidOperationException>(() => Program.IsUpgrade("2.0.2"), "Downgrade");
            Reject<InvalidOperationException>(() => Program.IsUpgrade(null), "No registered version");
            Need(!Program.IsInstalledCopy(@"C:\temp\Uninstall.exe", @"C:\Program Files\Example"), "Name-only uninstall");
            foreach (string version in new string[] { null, "1.7.0", "2.0.1" })
            using (var form = new SetupForm(Tuple.Create(version == null ? null : @"C:\Program Files\Example", version)))
            {
                var controls = new List<Button>();
                foreach (Control c in form.Controls) if (c is Button) controls.Add((Button)c);
                Need(controls.Count == (version == null ? 2 : 3), "Wrong maintenance buttons");
                foreach (Button first in controls)
                foreach (Button second in controls)
                    if (first != second) Need(!first.Bounds.IntersectsWith(second.Bounds), "Overlapping buttons");
            }
            return count;
        }
    }
}
