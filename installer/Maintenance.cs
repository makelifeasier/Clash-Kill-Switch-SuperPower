namespace MihomoKillSwitchSetup
{
    using System;
    using System.Collections.Generic;
    using System.Diagnostics;
    using System.IO;
    using System.IO.Compression;
    using System.Reflection;
    using System.Runtime.InteropServices;
    using System.Security.Principal;
    using System.Text.RegularExpressions;
    using System.Windows.Forms;
    using System.Xml;
    using Microsoft.Win32;

    internal static partial class Program
    {
        internal static Tuple<string, string> ReadInstallation()
        {
            using (RegistryKey key = Registry.LocalMachine.OpenSubKey(UninstallRegPath))
            {
                if (key == null) return Tuple.Create<string, string>(null, null);
                string dir = key.GetValue("InstallLocation") as string;
                if (String.IsNullOrWhiteSpace(dir)) throw new InvalidOperationException(L10n.UninstallNoReceipt);
                return Tuple.Create(SetupForm.ValidateProtectedTarget(dir), key.GetValue("DisplayVersion") as string);
            }
        }

        internal static bool IsUpgrade(string installedVersion)
        {
            Version old;
            Version current = typeof(Program).Assembly.GetName().Version;
            if (!Version.TryParse(installedVersion, out old) || old.Build < 0 ||
                new Version(old.Major, old.Minor, old.Build, Math.Max(old.Revision, 0)) > current)
                throw new InvalidOperationException(L10n.IsZh ? "无法确认版本或已安装更新版本。请用对应版本的安装包维护。"
                    : "Unknown or newer installed version. Use the matching installer.");
            return new Version(old.Major, old.Minor, old.Build, Math.Max(old.Revision, 0)) < current;
        }

        internal static void RequireAppUpgrade(Tuple<string, string> installed, string directory, string version)
        {
            if (String.IsNullOrWhiteSpace(directory) || String.IsNullOrWhiteSpace(version) ||
                !String.Equals(installed.Item1, directory, StringComparison.OrdinalIgnoreCase) ||
                installed.Item2 != version || !IsUpgrade(version))
                throw new InvalidOperationException(L10n.IsZh ? "安装信息已变化，请重新检查更新。"
                    : "Installation changed. Check for updates again.");
        }

        internal static void CheckInstallTarget(string dir)
        {
            var registration = ReadInstallation();
            if (registration.Item1 == null) return;
            if (!String.Equals(dir, registration.Item1, StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException(L10n.UninstallNoReceipt);
            IsUpgrade(registration.Item2);
        }

        internal static bool IsInstalledCopy(string file, string dir)
        {
            return dir != null && String.Equals(file, Path.Combine(dir, SetupForm.UninstallerFileName), StringComparison.OrdinalIgnoreCase);
        }

        const string WorkerPrefix = "ClashKill.Maintenance-";
        const string WorkerName = "maintenance.exe";
        static string ProgramFiles { get { return Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles); } }

        static bool IsMaintenanceWorker()
        {
            string exe = Assembly.GetExecutingAssembly().Location;
            string directory = Path.GetDirectoryName(exe);
            string leaf = Path.GetFileName(directory);
            Guid id;
            return Path.GetFileName(exe) == WorkerName && leaf.StartsWith(WorkerPrefix, StringComparison.Ordinal) &&
                Guid.TryParseExact(leaf.Substring(WorkerPrefix.Length), "N", out id) &&
                String.Equals(Path.GetDirectoryName(directory), ProgramFiles, StringComparison.OrdinalIgnoreCase) &&
                SetupForm.ValidateProtectedTarget(directory) == directory;
        }

        // Repair cannot overwrite the installed maintenance image while it is running.
        static void StartMaintenanceWorker(string arguments)
        {
            string directory = SetupForm.ValidateProtectedTarget(Path.Combine(ProgramFiles, WorkerPrefix + Guid.NewGuid().ToString("N")));
            if (Directory.Exists(directory)) throw new IOException("Maintenance directory already exists.");
            Directory.CreateDirectory(directory);
            string worker = Path.Combine(directory, WorkerName);
            try
            {
                SetupForm.ApplyProtectedAcl(directory);
                File.Copy(Assembly.GetExecutingAssembly().Location, worker, false);
                SetupForm.ClearUninstallerReadOnly(worker);
                using (var child = Process.Start(new ProcessStartInfo(worker, arguments)
                    { UseShellExecute = false, WorkingDirectory = ProgramFiles }))
                    if (child == null) throw new IOException("Maintenance could not start.");
            }
            catch
            {
                File.Delete(worker);
                Directory.Delete(directory, false);
                throw;
            }
        }

        static void CleanupMaintenanceWorker()
        {
            if (!IsMaintenanceWorker()) return;
            string exe = Assembly.GetExecutingAssembly().Location;
            string directory = Path.GetDirectoryName(exe);
            // Wait for the image to be unloaded. Never recurse or accept a caller-supplied path.
            try
            {
                string script = "$ErrorActionPreference='Stop'; $d='" + directory.Replace("'", "''") +
                    "'; $p=Get-Process -Id " + Process.GetCurrentProcess().Id + " -ErrorAction SilentlyContinue; " +
                    "if ($p) { $null=$p.WaitForExit(30000) }; " +
                    "if (([IO.File]::GetAttributes($d) -band [IO.FileAttributes]::ReparsePoint) -eq 0) {" +
                    " [IO.File]::Delete([IO.Path]::Combine($d,'maintenance.exe')); [IO.Directory]::Delete($d,$false) }";
                using (var child = Process.Start(new ProcessStartInfo(SystemPsExe,
                    "-NoProfile -NonInteractive -EncodedCommand " + Convert.ToBase64String(System.Text.Encoding.Unicode.GetBytes(script)))
                    { UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = ProgramFiles }))
                    if (child != null) return;
            }
            catch { }
            if (!MoveFileEx(exe, null, 4) || !MoveFileEx(directory, null, 4))
                MessageBox.Show("Temporary maintenance files: " + directory, L10n.AppTitle, MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }

        internal static bool RunUninstallEntry()
        {
            var installed = ReadInstallation();
            string dir = installed.Item1;
            if (dir == null || !File.Exists(Path.Combine(dir, "install-manifest.txt")))
                throw new InvalidOperationException(L10n.UninstallNoReceipt);
            IsUpgrade(installed.Item2);
            if (MessageBox.Show(L10n.UninstallAsk, L10n.UninstallTitle, MessageBoxButtons.YesNo,
                MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2) != DialogResult.Yes) return false;
            StartMaintenanceWorker("--uninstall-worker \"" + dir + "\"");
            return true;
        }


        internal static bool OwnedTrayAction(string exe, string args, string dir, bool shortcut)
        {
            if (!String.Equals(exe, SystemPsExe, StringComparison.OrdinalIgnoreCase)) return false;
            foreach (string script in new[] { "TrayEntry.ps1", "Clash-Kill-Switch.ps1" })
            foreach (string policy in new[] { "RemoteSigned", "Bypass" })
            {
                string expected = "-NoProfile -WindowStyle Hidden -ExecutionPolicy " + policy + " -File \"" +
                    Path.Combine(dir, script) + "\"" + (script == "TrayEntry.ps1" ? "" : " -Tray");
                if (String.Equals(expected, args.Trim(), StringComparison.OrdinalIgnoreCase) ||
                    (!shortcut && String.Equals(expected + " -AutoEnable", args.Trim(), StringComparison.OrdinalIgnoreCase))) return true;
            }
            return false;
        }

        internal static bool OwnedShortcut(string exe, string args, string dir)
        {
            if (OwnedTrayAction(exe, args, dir, true)) return true;
            return IsInstalledCopy(exe, dir) && (args == "--maintenance" || args == "--uninstall" || args == ResidentRecoveryArg);
        }

        const string TaskName = "ClashKillSwitch-AutoStart";
        static string ReadLogonXml()
        {
            object service = null, folder = null, task = null;
            try
            {
                service = Activator.CreateInstance(Type.GetTypeFromProgID("Schedule.Service", true));
                service.GetType().InvokeMember("Connect", BindingFlags.InvokeMethod, null, service, new object[0]);
                folder = service.GetType().InvokeMember("GetFolder", BindingFlags.InvokeMethod, null, service, new object[] { "\\" });
                try { task = folder.GetType().InvokeMember("GetTask", BindingFlags.InvokeMethod, null, folder, new object[] { TaskName }); }
                catch (Exception ex)
                {
                    if (ex.GetBaseException().HResult == unchecked((int)0x80070002)) return null;
                    throw;
                }
                string xml = (string)task.GetType().InvokeMember("Xml", BindingFlags.GetProperty, null, task, null);
                if (String.IsNullOrWhiteSpace(xml)) throw new IOException("Task Scheduler returned no definition.");
                return xml;
            }
            finally
            {
                foreach (var obj in new object[] { task, folder, service }) if (obj != null) Marshal.FinalReleaseComObject(obj);
            }
        }

        internal static bool OwnsLogonTask(string xml, string dir, string sid, string account)
        {
            if (xml == null) return false;
            var doc = new XmlDocument { XmlResolver = null };
            using (var reader = XmlReader.Create(new StringReader(xml), new XmlReaderSettings
                { DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null, MaxCharactersInDocument = 1048576 }))
                doc.Load(reader);
            var ns = new XmlNamespaceManager(doc.NameTable);
            ns.AddNamespace("t", "http://schemas.microsoft.com/windows/2004/02/mit/task");
            Func<string, string> value = path => {
                var nodes = doc.SelectNodes("/t:Task/" + path, ns);
                if (nodes.Count > 1) throw new InvalidDataException("Ambiguous scheduled task.");
                return nodes.Count == 1 ? nodes[0].InnerText : "";
            };
            foreach (var section in new[] { "Actions", "Triggers", "Principals" })
                if (doc.SelectNodes("/t:Task/t:" + section + "/*", ns).Count != 1) return false;
            Func<string, bool> owner = user => !String.IsNullOrWhiteSpace(user) &&
                (user == sid || String.Equals(user, account, StringComparison.OrdinalIgnoreCase));
            string trigger = value("t:Triggers/t:LogonTrigger/t:UserId");
            return doc.SelectSingleNode("/t:Task/t:Triggers/t:LogonTrigger", ns) != null &&
                (trigger.Length == 0 || owner(trigger)) && owner(value("t:Principals/t:Principal/t:UserId")) &&
                value("t:Principals/t:Principal/t:RunLevel") == "HighestAvailable" &&
                value("t:Principals/t:Principal/t:LogonType") == "InteractiveToken" &&
                OwnedTrayAction(value("t:Actions/t:Exec/t:Command"), value("t:Actions/t:Exec/t:Arguments"), dir, false);
        }

        static void DeleteLogonTask()
        {
            using (Process p = Process.Start(new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "schtasks.exe"),
                "/Delete /TN \"\\" + TaskName + "\" /F") { UseShellExecute = false, CreateNoWindow = true }))
                if (p == null || !p.WaitForExit(10000) || p.ExitCode != 0)
                    throw new IOException("Could not remove the logon task.");
        }

        internal static void RemoveVerifiedTask(string expected, Func<string> read, Action remove)
        {
            if (expected == null) return;
            if (!String.Equals(read(), expected, StringComparison.Ordinal)) throw new IOException("Logon task changed. Retry uninstall.");
            remove();
            if (read() != null) throw new IOException("Logon task removal could not be verified.");
        }


        static string HashFile(string path)
        {
            if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0)
                throw new IOException("Redirected file: " + path);
            using (var sha = System.Security.Cryptography.SHA256.Create())
            using (var file = File.OpenRead(path))
                return BitConverter.ToString(sha.ComputeHash(file)).Replace("-", "");
        }

        // Both endpoints matter. Empty destinations denote delayed deletes.
        // Inspect only local DOS paths and never log the queue or modify it.
        internal static void CheckPendingFiles(string installDir)
        {
            using (var key = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Control\Session Manager"))
            {
                if (key == null) throw new InvalidOperationException("Cannot read pending file operations.");
                string data = Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData);
                CheckPendingFiles(key.GetValue("PendingFileRenameOperations"), installDir,
                    Path.Combine(data, "MihomoKillSwitch"), Path.Combine(ProgramFiles, @"Clash Verge\verge-mihomo.exe"),
                    Path.Combine(data, @"clash-verge-service\cores\verge-mihomo.exe"));
            }
        }

        internal static void CheckPendingFiles(object value, params string[] roots)
        {
            if (value == null) return;
            var entries = value as string[];
            if (entries == null) throw new InvalidOperationException("Pending file operations could not be verified.");
            foreach (string entry in entries)
            {
                if (String.IsNullOrEmpty(entry)) continue;
                string path = entry.TrimStart('!').Replace('/', '\\');
                if (path.StartsWith(@"\??\", StringComparison.Ordinal) || path.StartsWith(@"\\?\", StringComparison.Ordinal) ||
                    path.StartsWith(@"\\.\", StringComparison.Ordinal))
                    path = path.Substring(4);
                else if (path.StartsWith(@"\DosDevices\", StringComparison.OrdinalIgnoreCase))
                    path = path.Substring(@"\DosDevices\".Length);
                if (!Regex.IsMatch(path, @"^[a-zA-Z]:\\")) continue;
                try { path = Path.GetFullPath(path).TrimEnd('\\'); }
                catch (Exception) { throw new InvalidOperationException("Pending file path could not be verified."); }
                foreach (string root in roots)
                {
                    string target = root.TrimEnd('\\');
                    if (path.Equals(target, StringComparison.OrdinalIgnoreCase) ||
                        path.StartsWith(target + "\\", StringComparison.OrdinalIgnoreCase) ||
                        target.StartsWith(path + "\\", StringComparison.OrdinalIgnoreCase))
                        throw new InvalidOperationException(L10n.IsZh
                            ? "升级已暂停。重启时将更改保护文件或核心。请先保存工作，重启后核对保护再重试。"
                            : "Setup paused. Protection or core files have pending changes. Save your work, restart Windows, then verify protection before retrying.");
                }
            }
        }

        // Only the staged service image is currently approved to restart an
        // enabled proxy on rollback. Version strings cannot establish this.
        internal sealed class ApplicationUpgrade
        {
            private readonly string policyPath, policyHash, installed, previous, candidate;
            private readonly HashSet<string> rules;

            internal ApplicationUpgrade(string policyFile, string installedService, string stagedService)
            {
                policyPath = policyFile;
                installed = installedService;
                previous = OptionalHash(installed);
                candidate = OptionalHash(stagedService);
                bool enabled;
                policyHash = ReadPolicy(out enabled);
                rules = ReadRules(false);
                if (enabled != (rules.Count > 0))
                    throw Changed();
                if (enabled && (previous == null || previous != candidate))
                    throw new InvalidOperationException(L10n.IsZh
                        ? "升级已暂停，原防护保持不变。无法保证回退时旧版应用代理仍以受限权限启动。请保留隔离，不要为升级关闭应用保护。"
                        : "Setup paused with protection unchanged. The previous proxy could restart with higher privileges after rollback. Keep isolation in place. Do not disable App Protection for this update.");
            }

            private static InvalidOperationException Changed()
            {
                return new InvalidOperationException(L10n.IsZh
                    ? "无法确认原应用策略、持久规则或服务文件。请保持隔离并检查应用保护。"
                    : "Application policy, persistent filters or service image unverified. Keep isolation in place and check App Protection.");
            }

            private static HashSet<string> ReadRules(bool stopped)
            {
                return ClashKillSwitch.ReadApplicationFilters(AppProtectionSublayers[0],
                    new Guid("e9a95a75-8a7f-4e77-8292-ab2e24cf0346"), stopped);
            }

            private string ReadPolicy(out bool enabled)
            {
                enabled = false;
                try
                {
                    if ((File.GetAttributes(Path.GetDirectoryName(policyPath)) & FileAttributes.ReparsePoint) != 0 ||
                        (File.GetAttributes(policyPath) & FileAttributes.ReparsePoint) != 0) throw Changed();
                    using (var file = new FileStream(policyPath, FileMode.Open, FileAccess.Read, FileShare.Read))
                    {
                        if (file.Length == 0 || file.Length > 65536) throw Changed();
                        string hash;
                        using (var sha = System.Security.Cryptography.SHA256.Create())
                            hash = BitConverter.ToString(sha.ComputeHash(file));
                        file.Position = 0;
                        using (var reader = new StreamReader(file, new System.Text.UTF8Encoding(false, true)))
                        {
                            var json = new System.Web.Script.Serialization.JavaScriptSerializer { MaxJsonLength = 65536, RecursionLimit = 16 };
                            var data = json.DeserializeObject(reader.ReadToEnd()) as Dictionary<string, object>;
                            object active, persist;
                            if (data == null || !data.TryGetValue("Enabled", out active) || !(active is bool) ||
                                (data.TryGetValue("ServiceHosting", out persist) && !(persist is bool))) throw Changed();
                            enabled = (bool)active && !Object.Equals(persist, false);
                            return hash;
                        }
                    }
                }
                catch (FileNotFoundException) { return null; }
                catch (DirectoryNotFoundException) { return null; }
                catch (Exception) { throw Changed(); } // Never echo policy JSON in setup errors.
            }

            internal void Require(bool serviceStopped, bool useCandidate)
            {
                bool enabled;
                if (ReadPolicy(out enabled) != policyHash || enabled != (rules.Count > 0) ||
                    !rules.SetEquals(ReadRules(serviceStopped)) ||
                    OptionalHash(installed) != (useCandidate ? candidate : previous)) throw Changed();
            }
        }

        // Bind each backup to the bytes read before any installed file is replaced.
        // A changed backup must never redefine what counts as a successful rollback.
        internal static string BackupInstallFile(string original, string saved)
        {
            string expected = HashFile(original);
            File.Copy(original, saved, false);
            if (HashFile(saved) != expected) throw new IOException("Could not verify backup of " + Path.GetFileName(original));
            return expected;
        }

        // A sharing violation can leave the original untouched. Do not overwrite a
        // locked file with an identical copy or report a successful partial restore.
        internal static void RestoreInstallFile(string saved, string target, string expected)
        {
            // Hold the source read-only through validation and copy.
            using (File.OpenRead(saved))
            {
                if (HashFile(saved) != expected) throw new IOException("Backup changed for " + Path.GetFileName(target));
                if (OptionalHash(target) == expected) return;
                File.Copy(saved, target, true);
                if (HashFile(target) != expected) throw new IOException("Could not restore " + Path.GetFileName(target));
            }
        }

        static string OptionalHash(string path)
        {
            try { return HashFile(path); }
            catch (FileNotFoundException) { return null; }
            catch (DirectoryNotFoundException) { return null; }
        }

        static InvalidOperationException CoreUnconfirmed()
        {
            return new InvalidOperationException(L10n.IsZh
                ? "无法核实原核心。已保留程序和恢复文件。请在托盘「防护选项」中恢复原核心后重试。"
                : "Original core unverified. App and recovery files kept. Restore the original core in Protection Options and retry.");
        }

        // An updated, matching vendor/live pair is already stock. Never write an old backup over it.
        internal static bool NeedsCoreRestore(string json, string vendor, string live, string bundled)
        {
            if (json == null)
            {
                if (live != null && live == bundled && live != vendor) throw CoreUnconfirmed();
                return false;
            }
            var record = new System.Web.Script.Serialization.JavaScriptSerializer().DeserializeObject(json)
                as Dictionary<string, object>;
            if (record == null) throw CoreUnconfirmed();
            foreach (string field in new[] { "Schema", "Phase", "Original", "Managed", "Verge", "Mode", "Tun" })
                if (!record.ContainsKey(field)) throw CoreUnconfirmed();
            string phase = record["Phase"] as string, original = record["Original"] as string, managed = record["Managed"] as string;
            if (!Object.Equals(record["Schema"], 1) || !(record["Tun"] is bool) ||
                !Regex.IsMatch(record["Verge"] as string ?? "", @"^\d+\.\d+\.\d+\z") ||
                !Regex.IsMatch(record["Mode"] as string ?? "", @"^(global|rule|direct)\z") ||
                !Regex.IsMatch(original ?? "", @"^[A-F0-9]{64}\z") || !Regex.IsMatch(managed ?? "", @"^[A-F0-9]{64}\z") ||
                original == managed || (phase != "Enabled" && phase != "Pending" && phase != "Restored"))
                throw CoreUnconfirmed();
            if (live == null && vendor == null && phase == "Restored") return false;
            if (live == null || vendor == null || vendor == managed || vendor == bundled) throw CoreUnconfirmed();
            if (live == vendor && phase != "Pending") return false;
            if (phase != "Restored" && original == vendor && (live == managed || live == original)) return true;
            throw CoreUnconfirmed();
        }

        static bool CheckCore(string dir)
        {
            string store = SetupForm.ValidateProtectedTarget(Path.Combine(dir, "CoreSwitch"));
            string record = Path.Combine(store, "switch.json");
            string json = null;
            try
            {
                if ((File.GetAttributes(record) & FileAttributes.ReparsePoint) != 0 || new FileInfo(record).Length > 4096)
                    throw CoreUnconfirmed();
                json = File.ReadAllText(record);
            }
            catch (FileNotFoundException) { }
            catch (DirectoryNotFoundException) { }
            if (json == null && File.Exists(Path.Combine(store, "approved.sha256"))) throw CoreUnconfirmed();
            string manifest = Path.Combine(dir, "managed-core.sha256");
            string bundled = File.Exists(manifest) ? File.ReadAllText(manifest).Trim().ToUpperInvariant() : null;
            string vendor = Path.Combine(ProgramFiles, @"Clash Verge\verge-mihomo.exe");
            string live = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),
                @"clash-verge-service\cores\verge-mihomo.exe");
            return NeedsCoreRestore(json, OptionalHash(vendor), OptionalHash(live), bundled);
        }

        // Only the installed tray runs the existing guarded restore. Keep a unique request
        // alive until reply, cancellation or timeout. Neither reply replaces a fresh WFP/hash check.
        static void ContactTray(string dir, bool restore, bool quiet, bool requireTrayReply = false)
        {
            var registration = ReadInstallation();
            // An in-app update always has a tray that can reject a busy close. Never force it down.
            if (requireTrayReply)
            {
                if (!String.Equals(dir, registration.Item1, StringComparison.OrdinalIgnoreCase) ||
                    !IsUpgrade(registration.Item2)) throw new InvalidOperationException(L10n.UninstallNoReceipt);
            }
            else if (!String.Equals(dir, registration.Item1, StringComparison.OrdinalIgnoreCase) ||
                (IsUpgrade(registration.Item2) && (restore || new Version(registration.Item2) < new Version(1, 8, 0))))
            {
                if (restore) throw CoreUnconfirmed();
                StopLegacyTray(dir);
                return;
            }
            if (restore && quiet) throw CoreUnconfirmed();
            System.Threading.Mutex tray;
            bool running = System.Threading.Mutex.TryOpenExisting(@"Global\ClashManualKillSwitchTray", out tray);
            if (running) tray.Dispose();
            if (!running && requireTrayReply)
                throw new InvalidOperationException(L10n.IsZh ? "托盘已退出，请重新检查更新。"
                    : "The tray closed. Check for updates again.");
            if (!running && !restore) return;
            string id = Guid.NewGuid().ToString("N");
            string token = @"Local\ClashKill.Maintenance." + id;
            string request = Path.Combine(dir, ".maintenance-request");
            using (var done = new System.Threading.EventWaitHandle(false, System.Threading.EventResetMode.ManualReset, token))
            using (var cancel = new System.Threading.EventWaitHandle(false, System.Threading.EventResetMode.ManualReset, token + ".cancel"))
            using (var channel = new FileStream(request, FileMode.CreateNew, FileAccess.ReadWrite,
                FileShare.Read | FileShare.Delete, 64, FileOptions.DeleteOnClose))
            {
                byte[] data = System.Text.Encoding.ASCII.GetBytes((restore ? "restore " : "close ") + id);
                channel.Write(data, 0, data.Length);
                channel.Flush();
                if (!running)
                {
                    VerifyInstalledEntry(dir);
                    using (var launched = SetupForm.LaunchTray(dir)) if (launched == null) throw CoreUnconfirmed();
                }
                if (System.Threading.WaitHandle.WaitAny(new System.Threading.WaitHandle[] { done, cancel },
                    restore ? 150000 : 12000) != 0)
                {
                    if (restore) throw CoreUnconfirmed();
                    throw new InvalidOperationException(L10n.IsZh ? "托盘仍在操作或正在阻断网络。请先完成操作，再重试维护。"
                        : "The tray is busy or blocking traffic. Finish the operation, then retry maintenance.");
                }
                if (restore) return;
                for (int i = 0; i < 100; i++)
                {
                    if (!System.Threading.Mutex.TryOpenExisting(@"Global\ClashManualKillSwitchTray", out tray)) return;
                    tray.Dispose();
                    System.Threading.Thread.Sleep(100);
                }
                throw new IOException("The tray has not exited. Retry maintenance.");
            }
        }

        static void VerifyInstalledEntry(string dir)
        {
            using (Stream zip = typeof(Program).Assembly.GetManifestResourceStream("payload.zip"))
            using (var archive = new ZipArchive(zip, ZipArchiveMode.Read))
            using (var sha = System.Security.Cryptography.SHA256.Create())
            {
                var entry = archive.GetEntry("TrayEntry.ps1");
                if (entry == null) throw CoreUnconfirmed();
                using (var content = entry.Open())
                    if (HashFile(Path.Combine(dir, entry.Name)) != BitConverter.ToString(sha.ComputeHash(content)).Replace("-", ""))
                        throw CoreUnconfirmed();
            }
        }

        static void RemoveCoreCache(string dir)
        {
            string store = SetupForm.ValidateProtectedTarget(Path.Combine(dir, "CoreSwitch"));
            if (!Directory.Exists(store)) return;
            foreach (var sub in Directory.GetDirectories(store))
            {
                var match = Regex.Match(Path.GetFileName(sub), @"^(?:core-)?([0-9A-Fa-f]{64})\z");
                if (!match.Success) continue;
                SetupForm.ValidateProtectedTarget(sub);
                string file = Path.Combine(sub, "verge-mihomo.exe");
                if (File.Exists(file) && HashFile(file) == match.Groups[1].Value.ToUpperInvariant()) File.Delete(file);
                if (Directory.GetFileSystemEntries(sub).Length == 0) Directory.Delete(sub, false);
            }
            foreach (string name in new[] { "approved.sha256", "catalog-v1.json", "switch.json" })
            {
                string file = Path.Combine(store, name);
                if (!File.Exists(file)) continue;
                if ((File.GetAttributes(file) & FileAttributes.ReparsePoint) != 0) throw CoreUnconfirmed();
                File.Delete(file);
            }
            if (Directory.GetFileSystemEntries(store).Length == 0) Directory.Delete(store, false);
        }


        static HashSet<string> PackagedNames()
        {
            var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "install-manifest.txt",
                SetupForm.UninstallerFileName, "ClaudeWebLinkDispatcher.exe", "ClaudeWebLinkDispatcher.sha256",
                "Manage-Dispatcher.ps1", "Install-ClaudeFirefox.ps1", "ClaudeFirefox-policies.json" };
            using (Stream zip = typeof(Program).Assembly.GetManifestResourceStream("payload.zip"))
            using (var archive = new ZipArchive(zip, ZipArchiveMode.Read))
                foreach (var entry in archive.Entries) names.Add(entry.Name);
            return names;
        }

        internal static string[] ReadOwnedUninstallNames(string[] entries, HashSet<string> allowed)
        {
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (string name in entries)
                if (String.IsNullOrWhiteSpace(name) || name != Path.GetFileName(name) || !allowed.Contains(name) || !seen.Add(name))
                    throw new ArgumentException(L10n.UninstallNoReceipt);
            if (!seen.Contains(SetupForm.UninstallerFileName) || !seen.Contains("install-manifest.txt") ||
                !seen.Contains("TrayEntry.ps1")) throw new ArgumentException(L10n.UninstallNoReceipt);
            return entries;
        }

        internal static void CheckRemovableFiles(string dir, string[] names, bool serviceStopped)
        {
            foreach (string name in names)
            {
                string path = Path.Combine(dir, name);
                if (!File.Exists(path)) continue; // a previous attempt may already have removed this file
                FileAttributes attributes = File.GetAttributes(path);
                bool uninstaller = String.Equals(name, SetupForm.UninstallerFileName, StringComparison.OrdinalIgnoreCase);
                if ((attributes & FileAttributes.ReparsePoint) != 0 || (!uninstaller && (attributes & FileAttributes.ReadOnly) != 0))
                    throw new IOException("File is read-only or redirected: " + path);
                if (serviceStopped || !String.Equals(name, AppGuardExeName, StringComparison.OrdinalIgnoreCase))
                    using (File.Open(path, FileMode.Open, FileAccess.Read, FileShare.None)) { }
            }
        }

        internal static void RemovePayload(string dir, string[] names)
        {
            foreach (string name in names)
            {
                if (String.Equals(name, "install-manifest.txt", StringComparison.OrdinalIgnoreCase) ||
                    String.Equals(name, SetupForm.UninstallerFileName, StringComparison.OrdinalIgnoreCase)) continue;
                File.Delete(Path.Combine(dir, name));
            }
        }

        internal static void CommitRemoval(string dir, Action unregister)
        {
            string exe = Path.Combine(dir, SetupForm.UninstallerFileName);
            string manifest = Path.Combine(dir, "install-manifest.txt");
            byte[] receipt = File.ReadAllBytes(manifest);
            byte[] image = File.Exists(exe) ? File.ReadAllBytes(exe) : null;
            try
            {
                SetupForm.ClearUninstallerReadOnly(exe);
                File.Delete(exe);
                File.Delete(manifest);
                unregister();
            }
            catch (Exception failure)
            {
                var errors = new List<Exception> { failure };
                try { if (!File.Exists(manifest)) File.WriteAllBytes(manifest, receipt); }
                catch (Exception ex) { errors.Add(ex); }
                try { if (image != null && !File.Exists(exe)) File.WriteAllBytes(exe, image); }
                catch (Exception ex) { errors.Add(ex); }
                if (errors.Count > 1) throw new AggregateException("Receipt recovery failed. Use the original installer.", errors);
                throw;
            }
        }

        static void RequireIdleForRemoval()
        {
            CheckResidentBeforeUninstall();
            if (ReadWfpSublayerActive() || ReadModeProtectionPolicyActive() ||
                ReadAppProtectionObjectsPresent() || ReadPackageTagPoliciesPresent() || ReadOwnedDnsRoutePresent())
                throw new InvalidOperationException(L10n.IsZh ? "检测到保护规则，已停止卸载。请检查托盘后重试。"
                    : "Active protection detected. Check the tray and retry uninstall.");
        }

        // Only after the supervisor has stopped. The admin-owned sidecar identifies our
        // disposable cache. Do not descend into directories or follow reparse points.
        private static void CleanProxyCaches(string parent)
        {
            foreach (string receipt in Directory.GetFiles(parent,"cache-*.owned"))
            {
                if (!Regex.IsMatch(Path.GetFileName(receipt),@"\Acache-[0-9a-f]{32}\.owned\z")) continue;
                if ((File.GetAttributes(receipt)&FileAttributes.ReparsePoint)!=0 || new FileInfo(receipt).Length!=0)
                    throw new IOException("Unexpected protected cache receipt.");
                string cache=receipt.Substring(0,receipt.Length-6);
                if (Directory.Exists(cache))
                {
                    if ((File.GetAttributes(cache)&FileAttributes.ReparsePoint)!=0)
                        throw new IOException("Redirected protected cache.");
                    foreach (string item in Directory.GetFileSystemEntries(cache))
                    {
                        if ((File.GetAttributes(item)&(FileAttributes.ReparsePoint|FileAttributes.Directory))!=0)
                            throw new IOException("Unexpected object in protected cache.");
                        File.Delete(item);
                    }
                    Directory.Delete(cache,false);
                }
                File.Delete(receipt);
            }
        }

        // v1.9.0 could leave a flat cache without an ownership receipt.
        // Report the name found during enumeration without reading or deleting it.
        internal static bool CleanMachineDirectory(string dir)
        {
            if (!Directory.Exists(dir)) return false;
            bool legacyCache = false;
            if ((File.GetAttributes(dir) & FileAttributes.ReparsePoint) != 0) throw new IOException("Redirected machine state.");
            foreach (string sub in new[] { "pending", "protected-run", "protected" })
            {
                string path = Path.Combine(dir, sub);
                if (!Directory.Exists(path)) continue;
                if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0) throw new IOException("Redirected machine state.");
                if (sub == "protected-run") CleanProxyCaches(path);
                foreach (string file in Directory.GetFiles(path))
                {
                    string name = Path.GetFileName(file);
                    bool owned = sub == "pending" && Regex.IsMatch(name, @"^policy-[0-9a-f]{32}\.json\z");
                    if (sub == "protected-run" && String.Equals(name, "cache.db", StringComparison.OrdinalIgnoreCase))
                        legacyCache = true;
                    if (sub == "protected-run" && name == "dedicated-interlock.json") owned = true;
                    if (owned && (File.GetAttributes(file) & FileAttributes.ReparsePoint) == 0) File.Delete(file);
                }
                if (Directory.GetFileSystemEntries(path).Length == 0) Directory.Delete(path, false);
            }
            foreach (string name in new[] { "app-policy.json", "mode-interlock.json" })
            {
                string file = Path.Combine(dir, name);
                if (File.Exists(file) && (File.GetAttributes(file) & FileAttributes.ReparsePoint) == 0) File.Delete(file);
            }
            if (Directory.GetFileSystemEntries(dir).Length == 0) Directory.Delete(dir, false);
            return legacyCache;
        }

        internal static IDisposable LockCoreForRemoval()
        {
            var mutex = new System.Threading.Mutex(false, @"Global\MihomoKillSwitch.ManagedCore");
            bool owned = false;
            try
            {
                try { owned = mutex.WaitOne(0); }
                catch (System.Threading.AbandonedMutexException) { owned = true; }
                if (!owned) throw CoreUnconfirmed();
                return new CoreLock(mutex);
            }
            catch { mutex.Dispose(); throw; }
        }

        sealed class CoreLock : IDisposable
        {
            readonly System.Threading.Mutex mutex;
            public CoreLock(System.Threading.Mutex value) { mutex = value; }
            public void Dispose() { mutex.ReleaseMutex(); mutex.Dispose(); }
        }

    }
}
