using Microsoft.Win32;
using System;
using System.Diagnostics;
using System.Collections.Generic;
using System.IO;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using System.Threading;

namespace ClashPrivacy
{
    internal enum Level { Off, Standard, Strict }
    [Flags] internal enum Options { None = 0, NoQuic = 1, NoDoh = 2, NoPrefetch = 4, ManualReview = 8 }

    internal struct Plan
    {
        internal readonly Level Web;
        internal readonly Options Extra;
        internal bool Active { get { return Web != Level.Off || (Extra & ~Options.ManualReview) != 0; } }
        internal bool Has(Options option) { return (Extra & option) != 0; }
        internal Plan(Level web, Options extra)
        {
            if (web < Level.Off || web > Level.Strict || ((int)extra & ~15) != 0) throw new ArgumentOutOfRangeException();
            Web = web;
            Extra = web == Level.Off && extra == Options.ManualReview ? Options.None : extra;
        }

        // Preserve legacy P0 values 1, 2, 11 and 12. The tens digit selects
        // the Program Files root. Higher digits hold independent option flags.
        internal int Encode(int slot) { return Active ? 100 * (int)Extra + 10 * slot + (int)Web : 0; }
        internal static Plan Decode(int record) { return new Plan((Level)(record % 10), (Options)(record / 100)); }
    }

    internal enum IPv6Choice { Default, AllModes, Windows }
    internal enum Evidence { Off, Missing, Conflict, Changed, Configured, UdpVerified }

    internal sealed class Browser
    {
        internal readonly int Index;
        internal readonly string Name, Image, Vendor, Policy, Inspect;
        internal bool Firefox { get { return Index == 3; } }
        internal string Id { get { return "Browser" + Index; } }
        private Browser(int index, string name, string image, string vendor, string policy, string inspect)
        {
            Index = index;
            Name = name;
            Image = image;
            Vendor = @"SOFTWARE\Policies\" + vendor;
            Policy = policy;
            Inspect = inspect;
        }

        // The indexes also identify persistent WFP keys. Never reuse an index.
        internal static readonly Browser[] All = {
            new Browser(0, "Chrome", @"Google\Chrome\Application\chrome.exe", @"Google\Chrome", "WebRtcIPHandling", "chrome://policy"),
            new Browser(1, "Edge", @"Microsoft\Edge\Application\msedge.exe", @"Microsoft\Edge", "WebRtcLocalhostIpHandling", "edge://policy"),
            new Browser(2, "Brave", @"BraveSoftware\Brave-Browser\Application\brave.exe", @"BraveSoftware\Brave", "WebRtcIPHandling", "brave://policy"),
            new Browser(3, "Firefox", @"Mozilla Firefox\firefox.exe", @"Mozilla\Firefox", "Preferences", "about:policies")
        };
    }

    // WFP transactions are separate from Windows policy storage. Write a recovery
    // record first, and only retire it after both stores have been read back.
    internal class Machine
    {
        internal readonly RegistryKey SystemHive, UserHive;
        internal readonly string[] Roots;
        internal Machine() : this(Registry.LocalMachine, Registry.CurrentUser, new string[] {
            Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
            Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86) }) {}
        internal Machine(RegistryKey system, RegistryKey user, string[] roots)
        {
            SystemHive = system; UserHive = user; Roots = roots;
        }
        private static bool Trusted(IdentityReference principal)
        {
            string sid = principal.Value;
            return sid == "S-1-5-18" || sid == "S-1-5-32-544" ||
                sid == "S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464";
        }

        // Only the Firefox policy file is written through the filesystem. Do not
        // allow an unprivileged owner to replace the target or its parent.
        internal virtual void CheckFirefoxAccess(string path, bool directory)
        {
            FileSystemSecurity acl = directory ? (FileSystemSecurity)Directory.GetAccessControl(path)
                                                : File.GetAccessControl(path);
            const FileSystemRights writes = FileSystemRights.Write | FileSystemRights.Delete |
                FileSystemRights.DeleteSubdirectoriesAndFiles | FileSystemRights.ChangePermissions | FileSystemRights.TakeOwnership;
            if (!Trusted(acl.GetOwner(typeof(SecurityIdentifier)))) throw new IOException("Untrusted Firefox policy owner.");
            foreach (FileSystemAccessRule ace in acl.GetAccessRules(true, true, typeof(SecurityIdentifier)))
                if (ace.AccessControlType == AccessControlType.Allow && (ace.PropagationFlags & PropagationFlags.InheritOnly) == 0 &&
                    (ace.FileSystemRights & writes) != 0 && !Trusted(ace.IdentityReference))
                    throw new IOException("Firefox policy directory or file is writable by other users.");
        }
        internal virtual string VersionOf(string image)
        {
            FileVersionInfo v = FileVersionInfo.GetVersionInfo(image);
            if (v.FileMajorPart <= 0) return null;
            return new Version(v.FileMajorPart, v.FileMinorPart, v.FileBuildPart, v.FilePrivatePart).ToString();
        }
        internal virtual void V6(bool restricted, Action commit) { ClashKillSwitch.ChangeRuleV6(restricted, commit); }
        internal virtual bool RuleActive() { return ClashKillSwitch.RuleBoundaryHasObjects(); }
        internal virtual bool RuleVerified() { return ClashKillSwitch.RuleBoundaryVerified(); }
        internal virtual void Udp(Browser b, string image, bool block) { ClashKillSwitch.BrowserUdp(b.Index, image, block); }
        internal virtual bool Verify(Browser b, string image, bool block) { return ClashKillSwitch.BrowserUdpVerified(b.Index, image, block); }
    }

    internal sealed class PrivacyStore
    {
        private const string State = ClashKillSwitch.PrivacyPath;
        internal const string Tcp = @"SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters";
        internal const string Disabled = "DisabledComponents";
        internal const string Restricted = "disable_non_proxied_udp";
        private const string Before = "OriginalDisabledComponents";
        private const string Reboot = State + @"\RebootRequired";
        private const string Absent = "-";
        private readonly Machine machine;
        private readonly bool zh;
        private string T(string cn, string en) { return zh ? cn : en; }
        internal PrivacyStore(Machine m, bool chinese) { machine = m; zh = chinese; }

        private static object Read(RegistryKey root, string path, string name)
        {
            using (var key = root.OpenSubKey(path))
                return key == null ? null : key.GetValue(name, null, RegistryValueOptions.DoNotExpandEnvironmentNames);
        }

        private object Stored(string name) { return Read(machine.SystemHive, State, name); }
        private void Write(string path, string name, object value)
        {
            using (var key = machine.SystemHive.CreateSubKey(path))
            {
                if (value == null) key.DeleteValue(name, false);
                else key.SetValue(name, value, value is int ? RegistryValueKind.DWord : RegistryValueKind.String);
                key.Flush();
            }
            if (!Object.Equals(Read(machine.SystemHive, path, name), value))
                throw new IOException(T("未能核对写入结果。", "Could not verify the saved value."));
        }

        internal static IDisposable Lock()
        {
            var gate = new Mutex(false, @"Global\ClashKillSwitch.Privacy.Change");
            try
            {
                if (!gate.WaitOne(0)) throw new InvalidOperationException("Privacy settings are busy.");
            }
            catch (AbandonedMutexException) { }
            catch { gate.Dispose(); throw; }
            return new Lease(gate);
        }
        private sealed class Lease : IDisposable
        {
            private readonly Mutex gate;
            internal Lease(Mutex value) { gate = value; }
            public void Dispose() { gate.ReleaseMutex(); gate.Dispose(); }
        }

        internal IPv6Choice IPv6
        {
            get
            {
                object value = Stored("IPv6");
                if (value == null) return IPv6Choice.Default;
                if (!(value is int) || (int)value < 0 || (int)value > 2) throw new InvalidDataException("IPv6");
                return (IPv6Choice)(int)value;
            }
        }

        internal bool RestartPending
        {
            get { using (var key = machine.SystemHive.OpenSubKey(Reboot)) return key != null; }
        }

        private object CurrentWindows()
        {
            object value = Read(machine.SystemHive, Tcp, Disabled);
            if (value != null && !(value is int)) throw new InvalidDataException(Disabled);
            return value;
        }

        internal bool WindowsManaged { get { return Stored(Before) != null; } }
        internal bool WindowsChanged { get { return WindowsManaged && !Object.Equals(CurrentWindows(), 255); } }
        internal bool AlreadyDisabled { get { return Object.Equals(CurrentWindows(), 255); } }

        private void SetWindows(object from, object to)
        {
            if (Object.Equals(from, to)) return;
            if (!Object.Equals(CurrentWindows(), from)) throw new IOException(T("Windows IPv6 设置已被其他程序修改。", "Windows IPv6 was changed externally."));
            // A volatile key disappears only when the machine reboots.
            using (machine.SystemHive.CreateSubKey(Reboot, RegistryKeyPermissionCheck.ReadWriteSubTree, RegistryOptions.Volatile)) {}
            Write(Tcp, Disabled, to);
        }

        internal void SetIPv6(IPv6Choice next)
        {
            if (!Enum.IsDefined(typeof(IPv6Choice), next)) throw new ArgumentOutOfRangeException();
            IPv6Choice old = IPv6;
            object saved = Stored(Before), current = CurrentWindows();
            if (saved != null && !(saved is int) && !Object.Equals(saved, Absent)) throw new InvalidDataException(Before);
            if (next == IPv6Choice.Windows && saved != null && !Object.Equals(current, 255))
                throw new IOException(T("IPv6 已被外部修改，先恢复默认档以保留外部设置。", "External IPv6 change. Restore Default first to keep that change."));
            object target = current;
            if (next == IPv6Choice.Windows) target = 255;
            else if (saved != null && Object.Equals(current, 255)) target = Object.Equals(saved, Absent) ? null : saved;

            if (next == IPv6Choice.Windows && saved == null && !Object.Equals(current, 255))
                Write(State, Before, current ?? Absent);
            try
            {
                machine.V6(next != IPv6Choice.Default, delegate {
                    SetWindows(current, target);
                    Write(State, "IPv6", next == IPv6Choice.Default ? null : (object)(int)next);
                });
                if (IPv6 != next || (machine.RuleActive() && !machine.RuleVerified()))
                    throw new IOException(T("无法确认规则保护的 IPv6 限制。", "Rule IPv6 readback failed."));
            }
            catch
            {
                // Never overwrite a third party's newer change during recovery.
                machine.V6(old != IPv6Choice.Default, delegate {
                    if (Object.Equals(CurrentWindows(), target)) SetWindows(target, current);
                    Write(State, "IPv6", old == IPv6Choice.Default ? null : (object)(int)old);
                });
                Write(State, Before, saved);
                throw;
            }
            if (next != IPv6Choice.Windows && saved != null) Write(State, Before, null);
        }

        internal string IPv6Info()
        {
            var mode = IPv6;
            if (WindowsChanged || (mode == IPv6Choice.Windows && !AlreadyDisabled) || (mode != IPv6Choice.Windows && WindowsManaged))
                return T("Windows 设置已变更或上次操作未完成，请核对并恢复。", "Changed or unfinished Windows setting. Review and restore.");
            if (machine.RuleActive() && !machine.RuleVerified()) return T("规则保护未通过核验。", "Rule filters not verified.");
            if (RestartPending) return T("待重启 Windows。当前仍按已启用的防护策略限制出站。", "Restart Windows to apply the system change.");
            if (AlreadyDisabled) return T("Windows 已设置禁用 IPv6，仍保留系统内部回环。", "Windows IPv6 disabled by setting. Internal loopback remains.");
            if (mode == IPv6Choice.Default) return T("全局限制物理 IPv6。规则保护允许核心按规则分流。", "Global blocks physical IPv6. Rule allows core routing.");
            return machine.RuleActive() ? T("规则保护的 IPv6 拦截已核验。", "Rule IPv6 filters verified.") :
                T("已保存，启用全局或规则保护时限制 IPv6 直连。", "Saved. Applies when Global or Rule protection runs.");
        }

        // A record pins the installation slot and requested level, never a user-supplied path.
        private int Record(Browser b, bool pending = false)
        {
            object raw = Stored(b.Id + (pending ? "Pending" : ""));
            if (raw == null) return 0;
            int n = raw is int ? (int)raw : -1;
            if (n <= 0 || n > 1512 || n % 100 / 10 > 1 || n % 10 > 2 || !Plan.Decode(n).Active)
                throw new InvalidDataException(b.Id);
            return n;
        }
        internal Plan Settings(Browser b) { return Plan.Decode(Record(b)); }
        internal Level Choice(Browser b) { return Settings(b).Web; }
        private static bool SafeEntry(string path, bool folder)
        {
            try
            {
                var flags = File.GetAttributes(path);
                if ((flags & FileAttributes.ReparsePoint) != 0 || ((flags & FileAttributes.Directory) != 0) != folder)
                    throw new IOException("Unexpected browser installation path.");
                return true;
            }
            catch (FileNotFoundException) { return false; }
            catch (DirectoryNotFoundException) { return false; }
        }

        internal string Image(Browser b, int slot)
        {
            string root = machine.Roots[slot];
            if (String.IsNullOrEmpty(root)) return null;
            string file = Path.Combine(root, b.Image);
            for (var dir = new DirectoryInfo(Path.GetDirectoryName(file)); dir != null; dir = dir.Parent)
                if (!SafeEntry(dir.FullName, true)) return null;
            return SafeEntry(file, false) ? file : null;
        }
        private int Locate(Browser b)
        {
            int record = Record(b);
            if (record == 0) record = Record(b, true);
            if (record != 0) return record % 100 / 10;
            return Image(b, 0) != null ? 0 : 1;
        }
        internal string Installed(Browser b) { return Image(b, Locate(b)); }

        private static Dictionary<string, object> Fields(Browser b, Plan p)
        {
            var fields = new Dictionary<string, object>();
            if (p.Web != Level.Off) fields.Add(b.Policy, Restricted);
            if (p.Has(Options.NoQuic)) fields.Add("QuicAllowed", 0);
            if (p.Has(Options.NoDoh)) fields.Add("DnsOverHttpsMode", "off");
            if (p.Has(Options.NoPrefetch)) fields.Add("NetworkPredictionOptions", 2);
            return fields;
        }

        private static bool ConflictAt(RegistryKey root, Browser b, Plan next, Plan owned)
        {
            using (var k = root.OpenSubKey(b.Vendor))
            {
                if (k == null) return false;
                if (b.Firefox) return k.ValueCount != 0 || k.SubKeyCount != 0;
                var prior = Fields(b, owned);
                foreach (string name in Fields(b, next).Keys)
                {
                    if (!prior.ContainsKey(name) && k.GetValue(name) != null) return true;
                    using (var sub = k.OpenSubKey(name)) if (sub != null) return true;
                }
                if (next.Web != Level.Off)
                    foreach (var name in new[] { "WebRtcIPHandlingUrl", "WebRtcLocalIpsAllowedUrls" })
                    {
                        if (k.GetValue(name) != null) return true;
                        using (var rules = k.OpenSubKey(name)) if (rules != null) return true;
                    }
                if (next.Has(Options.NoDoh) && k.GetValue("DnsOverHttpsTemplates") != null) return true;
                return false;
            }
        }
        private bool Conflict(Browser b, Plan next, Plan owned)
        {
            return ConflictAt(machine.UserHive, b, next, new Plan()) || ConflictAt(machine.SystemHive, b, next, owned);
        }

        internal static string FirefoxPolicy(Level level) { return FirefoxPolicy(new Plan(level, Options.None)); }
        internal static string FirefoxPolicy(Plan p)
        {
            // Only fixed policy names and Boolean constants are serialized.
            var prefs = new List<string>();
            Action<string, bool> add = (name, value) => prefs.Add("\"" + name + "\":{\"Value\":" +
                (value ? "true" : "false") + ",\"Status\":\"locked\"}");
            if (p.Web == Level.Strict) add("media.peerconnection.enabled", false);
            if (p.Web == Level.Standard)
            {
                add("media.peerconnection.ice.default_address_only", true);
                add("media.peerconnection.ice.no_host", true);
                add("media.peerconnection.ice.proxy_only", true);
            }
            if (p.Has(Options.NoQuic)) add("network.http.http3.enable", false);
            if (p.Has(Options.NoPrefetch)) add("network.dns.disablePrefetch", true);
            var policies = new List<string>();
            if (prefs.Count > 0) policies.Add("\"Preferences\":{" + String.Join(",", prefs) + "}");
            if (p.Has(Options.NoDoh)) policies.Add("\"DNSOverHTTPS\":{\"Enabled\":false,\"Locked\":true}");
            return "{\"policies\":{" + String.Join(",", policies) + "}}\r\n";
        }

        private string FirefoxFile(int slot)
        {
            string root = machine.Roots[slot];
            string path = Path.Combine(root, @"Mozilla Firefox\distribution");
            for (var dir = new DirectoryInfo(path); dir != null; dir = dir.Parent)
                SafeEntry(dir.FullName, true);
            string owner = Path.GetDirectoryName(path);
            if (SafeEntry(owner, true)) machine.CheckFirefoxAccess(owner, true);
            if (SafeEntry(path, true)) machine.CheckFirefoxAccess(path, true);
            string file = Path.Combine(path, "policies.json");
            if (SafeEntry(file, false)) machine.CheckFirefoxAccess(file, false);
            return file;
        }

        private static bool SameFile(string path, string expected)
        {
            if (!SafeEntry(path, false) || new FileInfo(path).Length != Encoding.UTF8.GetByteCount(expected)) return false;
            return File.ReadAllText(path, Encoding.UTF8) == expected;
        }

        private bool Matches(Browser b, int slot, Plan plan)
        {
            if (b.Firefox) return SameFile(FirefoxFile(slot), FirefoxPolicy(plan));
            foreach (var field in Fields(b, plan))
                if (!Object.Equals(Read(machine.SystemHive, b.Vendor, field.Key), field.Value)) return false;
            return true;
        }

        internal Evidence Inspect(Browser b)
        {
            Plan p = Settings(b);
            if (Record(b, true) != 0) return Evidence.Changed;
            int slot = Locate(b);
            string exe = Image(b, slot);
            if (exe == null) return Evidence.Missing;
            if (!b.Firefox && !machine.Verify(b, exe, p.Web == Level.Strict)) return Evidence.Changed;
            if (!p.Active)
                return Conflict(b, new Plan(Level.Standard, Options.None), p) ||
                    (b.Firefox && SafeEntry(FirefoxFile(slot), false)) ? Evidence.Conflict : Evidence.Off;
            if (!Matches(b, slot, p) || Conflict(b, p, p)) return Evidence.Changed;
            return !b.Firefox && p.Web == Level.Strict ? Evidence.UdpVerified : Evidence.Configured;
        }

        // A full Firefox installer can remove the entire distribution directory.
        // A missing file may be recreated only by an explicit Apply. A pending
        // write, another owner's file or a registry policy still blocks repair.
        internal bool CanRecreateFirefoxPolicy(Browser b)
        {
            if (!b.Firefox || Record(b, true) != 0) return false;
            Plan saved = Settings(b);
            int slot = Locate(b);
            return saved.Active && Image(b, slot) != null && !Conflict(b, saved, saved)
                && !SafeEntry(FirefoxFile(slot), false);
        }

        internal bool NeedsReview(Browser b)
        {
            if (!Settings(b).Active) return false;
            string exe = Installed(b);
            string version = exe == null ? null : machine.VersionOf(exe);
            return version == null || !Object.Equals(version, Stored(b.Id + "Version"));
        }

        // Bits 0..3 indicate an updated executable, 4..7 a missing install,
        // changed policy/filter or unreadable state. Never fix drift automatically.
        internal int Audit()
        {
            int flags = 0;
            foreach (Browser b in Browser.All)
            {
                try
                {
                    Plan p = Settings(b);
                    if (Record(b, true) != 0) { flags |= 16 << b.Index; continue; }
                    if (!p.Active || p.Has(Options.ManualReview)) continue;
                    Evidence state = Inspect(b);
                    if (state != Evidence.Configured && state != Evidence.UdpVerified) flags |= 16 << b.Index;
                    else if (NeedsReview(b)) flags |= 1 << b.Index;
                }
                catch (Exception) { flags |= 16 << b.Index; }
            }
            return flags;
        }

        private void PutFirefox(int slot, Plan from, Plan to)
        {
            string path = FirefoxFile(slot);
            string folder = Path.GetDirectoryName(path);
            if (!to.Active)
            {
                if (SameFile(path, FirefoxPolicy(from))) File.Delete(path);
                return;
            }
            Directory.CreateDirectory(folder);
            machine.CheckFirefoxAccess(folder, true);
            string tmp = Path.Combine(folder, "cks-" + Guid.NewGuid().ToString("N") + ".tmp");
            try
            {
                using (var f = new FileStream(tmp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                {
                    byte[] bytes = Encoding.UTF8.GetBytes(FirefoxPolicy(to));
                    f.Write(bytes, 0, bytes.Length);
                    f.Flush(true);
                }
                if (!from.Active) File.Move(tmp, path);
                else
                {
                    if (!SameFile(path, FirefoxPolicy(from))) throw new IOException("Firefox policy changed.");
                    File.Replace(tmp, path, null);
                }
            }
            finally { if (File.Exists(tmp)) File.Delete(tmp); }
        }

        private void ClearOwned(Browser b, int slot, Plan old, Plan pending)
        {
            if (!b.Firefox)
            {
                // Remove only values that still match our recorded writes.
                foreach (Plan plan in new[] { old, pending })
                    foreach (var item in Fields(b, plan))
                        if (Object.Equals(Read(machine.SystemHive, b.Vendor, item.Key), item.Value))
                            Write(b.Vendor, item.Key, null);
                if (!machine.Verify(b, null, false)) machine.Udp(b, null, false);
                if (!machine.Verify(b, null, false)) throw new IOException("UDP filter removal failed.");
            }
            else
                foreach (Plan plan in new[] { old, pending })
                    if (plan.Active && Matches(b, slot, plan)) PutFirefox(slot, plan, new Plan());
            Write(State, b.Id + "Version", null);
            Write(State, b.Id + "Pending", null);
            Write(State, b.Id, null);
        }

        internal void SetBrowser(Browser b, Level level) { SetBrowser(b, level, Options.None); }
        internal void SetBrowser(Browser b, Level level, Options extra)
        {
            Plan next = new Plan(level, extra), old = Settings(b);
            if (!next.Active)
            {
                Plan pending = Plan.Decode(Record(b, true));
                if (old.Active || pending.Active || (!b.Firefox && !machine.Verify(b, null, false)))
                    ClearOwned(b, Locate(b), old, pending);
                return;
            }
            int slot = Locate(b);
            Evidence state = Inspect(b);
            bool recreate = state == Evidence.Changed && CanRecreateFirefoxPolicy(b);
            if ((state == Evidence.Changed && !recreate) || state == Evidence.Missing ||
                (state == Evidence.Conflict && (b.Firefox || next.Web != Level.Off)) || Conflict(b, next, old))
                throw new IOException(T("未找到标准安装，或所选项已有策略。未覆盖外部设置。", "Installation missing or selected policy already managed. No override."));
            string exe = Image(b, slot);
            if (exe == null) throw new FileNotFoundException(b.Name);
            string version = machine.VersionOf(exe);
            object original = Stored(b.Id + "Version");
            var undo = new Stack<Action>();
            // If interrupted, retain both records for explicit, compare-before-restore recovery.
            Write(State, b.Id + "Pending", next.Encode(slot));
            try
            {
                if (b.Firefox)
                {
                    Plan before = recreate ? new Plan() : old;
                    if (recreate || FirefoxPolicy(old) != FirefoxPolicy(next))
                    {
                        // File.Move is create-only in the repair path. Roll back
                        // to absence if any subsequent verification fails.
                        PutFirefox(slot, before, next);
                        undo.Push(delegate { if (Matches(b, slot, next)) PutFirefox(slot, next, before); });
                    }
                }
                else
                {
                    var before = Fields(b, old);
                    var after = Fields(b, next);
                    foreach (var field in after)
                    {
                        string key = field.Key;
                        object value = field.Value;
                        if (before.ContainsKey(key)) continue;
                        if (Read(machine.SystemHive, b.Vendor, key) != null) throw new IOException("Policy changed.");
                        undo.Push(delegate {
                            if (Object.Equals(Read(machine.SystemHive, b.Vendor, key), value)) Write(b.Vendor, key, null);
                        });
                        Write(b.Vendor, key, value);
                    }
                    if ((old.Web == Level.Strict) != (next.Web == Level.Strict))
                    {
                        machine.Udp(b, exe, next.Web == Level.Strict);
                        undo.Push(delegate { machine.Udp(b, exe, old.Web == Level.Strict); });
                    }
                    foreach (var field in before)
                    {
                        string key = field.Key;
                        object value = field.Value;
                        if (after.ContainsKey(key)) continue;
                        if (!Object.Equals(Read(machine.SystemHive, b.Vendor, key), value)) throw new IOException("Policy changed.");
                        undo.Push(delegate { if (Read(machine.SystemHive, b.Vendor, key) == null) Write(b.Vendor, key, value); });
                        Write(b.Vendor, key, null);
                    }
                }
                if (!Matches(b, slot, next) || Conflict(b, next, next) ||
                    (!b.Firefox && !machine.Verify(b, exe, level == Level.Strict)) ||
                    !Object.Equals(version, machine.VersionOf(exe)))
                    throw new IOException(T("浏览器在应用期间发生变化，未通过核验。", "Browser changed during verification."));
                Write(State, b.Id + "Version", version);
                Write(State, b.Id, next.Encode(slot));
                Write(State, b.Id + "Pending", null);
            }
            catch
            {
                while (undo.Count != 0) undo.Pop()();
                Write(State, b.Id + "Version", original);
                Write(State, b.Id, old.Active ? (object)old.Encode(slot) : null);
                Write(State, b.Id + "Pending", null);
                throw;
            }
        }

        internal bool HasBrowserChanges()
        {
            foreach (var b in Browser.All)
                if (Settings(b).Active || Record(b, true) != 0 || (!b.Firefox && !machine.Verify(b, null, false))) return true;
            return false;
        }

        internal bool HasChanges()
        {
            return WindowsManaged || IPv6 != IPv6Choice.Default || HasBrowserChanges();
        }

        internal void RestoreAll()
        {
            foreach (var b in Browser.All) SetBrowser(b, Level.Off);
            if (WindowsManaged || IPv6 != IPv6Choice.Default) SetIPv6(IPv6Choice.Default);
            if (HasChanges()) throw new IOException(T("恢复未完成。", "Recovery incomplete."));
        }
    }
}
