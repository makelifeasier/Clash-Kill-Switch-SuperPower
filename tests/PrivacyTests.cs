using System;
using System.Drawing;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Win32;
using ClashPrivacy;

// No administrator rights, browser, real policies, external DNS or filter engine required.
internal sealed class PrivacyTests : Machine
{
    private readonly bool[] udp = new bool[3];
    private bool restricted, failNext;
    internal override void Udp(Browser b, string image, bool block)
    {
        if (failNext) { failNext = false; throw new IOException("injected UDP failure"); }
        udp[b.Index] = block;
    }
    internal override bool Verify(Browser b, string image, bool block) { return udp[b.Index] == block; }
    internal override void V6(bool block, Action save)
    {
        save();
        if (failNext) { failNext = false; throw new IOException("injected WFP failure"); }
        restricted = block;
    }
    private bool unsafeFolder;
    private string version = "159.0.1.0";
    internal override string VersionOf(string image) { return version; }
    internal override void CheckFirefoxAccess(string path, bool directory)
    {
        if (unsafeFolder) throw new IOException("untrusted path");
    }
    internal override bool RuleActive() { return true; }
    internal override bool RuleVerified() { return true; }
    private PrivacyTests(RegistryKey sys, RegistryKey usr, string temp) : base(sys, usr,
        new[] { Path.Combine(temp, "pf"), Path.Combine(temp, "x86") }) {}

    private static int count;
    private static void Check(bool ok, string name)
    {
        if (!ok) throw new Exception(name);
        count++;
    }
    private static void Reject(Action call, string name)
    {
        try { call(); } catch (IOException) { count++; return; }
        throw new Exception("Unexpected success: " + name);
    }
    private static void CheckProbe()
    {
        using (var probe = new PrivacyProbe(Browser.All[0], true))
        using (var http = new WebClient { Proxy = null })
        {
            var uri = new Uri(probe.Url);
            Check(uri.IsLoopback, "probe not local");
            string html = http.DownloadString(probe.Url);
            Check(html.Contains("stun:127.0.0.1:" + probe.Port) && !html.Contains("https:") &&
                  !html.Contains("@PORT@") && html.Contains("RTCPeerConnection"), "probe page scope");
            try { http.DownloadString(new Uri(uri, "/wrong")); throw new Exception("accepted wrong token"); }
            catch (WebException e) { Check(((HttpWebResponse)e.Response).StatusCode == HttpStatusCode.NotFound, "wrong URL"); }
            Check(http.DownloadString(probe.Url + "/empty") == "empty" && probe.Result == "empty", "unconfirmed");
            Check(http.DownloadString(probe.Url + "/literal") == "literal" && probe.Result == "literal", "literal");
            Check(http.DownloadString(probe.Url + "/masked") == "masked" && probe.Result == "masked", "masked");
            Check(html.Contains("if (!c.candidate) return;"), "empty ICE end marker must not replace a candidate");
            using (var sender = new UdpClient())
            {
                var data = new byte[20];
                data[1] = 1; data[4] = 0x21; data[5] = 0x12; data[6] = 0xa4; data[7] = 0x42;
                sender.Send(data, data.Length, new IPEndPoint(IPAddress.Loopback, probe.Port));
                Check(SpinWait.SpinUntil(() => probe.Result == "udp", 3000), "local STUN not observed");
                Check(http.DownloadString(probe.Url + "/literal") == "literal" && probe.Result == "literal", "address warning over UDP");
            }
        }
    }


    private void CheckAdvanced(PrivacyStore store)
    {
        const Options all = Options.NoQuic | Options.NoDoh | Options.NoPrefetch;
        foreach (var b in Browser.All)
        {
            for (int flags = 1; flags <= 7; flags++)
            {
                var bits = (Options)flags;
                store.SetBrowser(b, Level.Off, bits);
                var saved = store.Settings(b);
                Check(saved.Web == Level.Off && saved.Extra == bits && store.HasChanges() &&
                    store.Inspect(b) == Evidence.Configured, "independent limits " + b.Name);
                if (!b.Firefox)
                {
                    using (var key = SystemHive.OpenSubKey(b.Vendor))
                    {
                        Check(key.GetValue(b.Policy) == null && !udp[b.Index], "no WebRTC side effect");
                        Check(Object.Equals(key.GetValue("QuicAllowed"), (flags & 1) == 0 ? null : (object)0) &&
                            Object.Equals(key.GetValue("DnsOverHttpsMode"), (flags & 2) == 0 ? null : "off") &&
                            Object.Equals(key.GetValue("NetworkPredictionOptions"), (flags & 4) == 0 ? null : (object)2),
                            "independent policies");
                    }
                }
                else
                {
                    string json = File.ReadAllText(Path.Combine(Path.GetDirectoryName(store.Installed(b)), @"distribution\policies.json"));
                    Check(!json.Contains("media.peerconnection") &&
                        json.Contains("\"network.http.http3.enable\":{\"Value\":false") == ((flags & 1) != 0) &&
                        json.Contains("\"DNSOverHTTPS\":{\"Enabled\":false,\"Locked\":true}") == ((flags & 2) != 0) &&
                        json.Contains("\"network.dns.disablePrefetch\":{\"Value\":true") == ((flags & 4) != 0), "Firefox settings");
                    new System.Web.Script.Serialization.JavaScriptSerializer().DeserializeObject(json);
                }
            }
            store.SetBrowser(b, Level.Strict, all);
            Check(store.Audit() == 0 && !store.NeedsReview(b), "current browser");
            version += "1";
            Check(store.Audit() == (1 << b.Index) && store.NeedsReview(b), "update detected");
            store.SetBrowser(b, Level.Strict, all | Options.ManualReview);
            version += "2";
            Check(store.Audit() == 0 && store.NeedsReview(b), "optional auto review");
            store.SetBrowser(b, Level.Standard, all);
            Check(store.Audit() == 0 && !store.NeedsReview(b), "review acknowledged");
            string file = store.Installed(b);
            File.Move(file, file + ".old");
            Check(store.Audit() == (16 << b.Index), "missing browser");
            File.Move(file + ".old", file);
            store.RestoreAll();
            Check(!store.HasChanges() && store.Inspect(b) == Evidence.Off, "advanced restore");
        }
        var edge = Browser.All[1];
        using (var key = SystemHive.CreateSubKey(edge.Vendor))
        {
            key.SetValue("QuicAllowed", 1);
            Reject(() => store.SetBrowser(edge, Level.Strict, all), "preexisting managed QUIC");
            Check((int)key.GetValue("QuicAllowed") == 1 && !store.HasChanges(), "no takeover");
            key.DeleteValue("QuicAllowed");
            store.SetBrowser(edge, Level.Off, Options.NoPrefetch);
            failNext = true;
            Reject(() => store.SetBrowser(edge, Level.Strict, Options.NoDoh), "failure mid-switch");
            Check(store.Settings(edge).Extra == Options.NoPrefetch && (int)key.GetValue("NetworkPredictionOptions") == 2 &&
                  key.GetValue("DnsOverHttpsMode") == null && key.GetValue(edge.Policy) == null, "multi-field rollback");
            store.SetBrowser(edge, Level.Standard, all);
            key.SetValue("DnsOverHttpsMode", "secure");
            Check(store.Audit() == (16 << edge.Index), "external policy edit reported");
            store.RestoreAll();
            Check((string)key.GetValue("DnsOverHttpsMode") == "secure" && key.GetValue("NetworkPredictionOptions") == null &&
                key.GetValue("QuicAllowed") == null, "external changes preserved individually");
            key.DeleteValue("DnsOverHttpsMode");
            using (var state = SystemHive.CreateSubKey(ClashKillSwitch.PrivacyPath))
            {
                state.SetValue(edge.Id + "Pending", new Plan(Level.Off, Options.NoDoh).Encode(1));
                key.SetValue("DnsOverHttpsMode", "off");
                Check(store.HasChanges() && store.Audit() == (16 << edge.Index), "interrupted activation visible");
                store.RestoreAll();
                Check(key.GetValue("DnsOverHttpsMode") == null && !store.HasChanges(), "interrupted state restored");
            }
        }
    }

    private void CheckSettings(string output)
    {
        var store = new PrivacyStore(this, false);
        Check(!store.HasChanges() && store.IPv6 == IPv6Choice.Default, "non-invasive default");
        foreach (Browser b in Browser.All)
        {
            Check(store.Inspect(b) == Evidence.Missing, "missing install");
            int i = b.Index % 2;
            string file = Path.Combine(Roots[i], b.Image);
            Directory.CreateDirectory(Path.GetDirectoryName(file));
            File.WriteAllText(file, "fixture");
            Check(store.Installed(b) == file && store.Inspect(b) == Evidence.Off, "machine install");
            store.SetBrowser(b, Level.Standard);
            Check(store.Inspect(b) == Evidence.Configured, "standard policy");
            store.SetBrowser(b, Level.Strict);
            Check(store.Inspect(b) == (b.Firefox ? Evidence.Configured : Evidence.UdpVerified), "strict");
            if (b.Firefox)
            {
                Check(PrivacyStore.FirefoxPolicy(Level.Strict).Contains("media.peerconnection.enabled") &&
                      PrivacyStore.FirefoxPolicy(Level.Standard).Contains("ice.no_host"), "Firefox levels");
            }
            else
            {
                udp[b.Index] = false;
                Check(store.Inspect(b) == Evidence.Changed, "missing UDP filter");
                udp[b.Index] = true;
            }
            store.SetBrowser(b, Level.Standard);
            Check(store.Inspect(b) == Evidence.Configured, "downgrade");
            store.SetBrowser(b, Level.Off);
            Check(store.Inspect(b) == Evidence.Off, "restore");
        }
        var chrome = Browser.All[0];
        using (var k = SystemHive.CreateSubKey(chrome.Vendor))
        {
            k.SetValue(chrome.Policy, "default");
            Reject(() => store.SetBrowser(chrome, Level.Strict), "external policy");
            Check((string)k.GetValue(chrome.Policy) == "default", "existing value preserved");
            store.SetBrowser(chrome, Level.Off, Options.NoQuic);
            Check(store.Audit() == 0 && (int)k.GetValue("QuicAllowed") == 0, "independent policy alongside external WebRTC");
            Reject(() => store.SetBrowser(chrome, Level.Standard, Options.NoQuic), "still reject WebRTC takeover");
            store.SetBrowser(chrome, Level.Off);
            Check(k.GetValue("QuicAllowed") == null && (string)k.GetValue(chrome.Policy) == "default", "unrelated WebRTC preserved");
            k.DeleteValue(chrome.Policy);
            failNext = true;
            Reject(() => store.SetBrowser(chrome, Level.Strict), "failed activation");
            Check(store.Inspect(chrome) == Evidence.Off && !store.HasChanges(), "rollback browser");
            store.SetBrowser(chrome, Level.Strict);
            using (k.CreateSubKey("WebRtcLocalIpsAllowedUrls")) {}
            Check(store.Inspect(chrome) == Evidence.Changed, "new machine URL exception");
            Reject(() => store.SetBrowser(chrome, Level.Standard), "conflict after installation");
            k.DeleteSubKey("WebRtcLocalIpsAllowedUrls");
            k.SetValue(chrome.Policy, "new-owner");
            store.SetBrowser(chrome, Level.Off);
            Check((string)k.GetValue(chrome.Policy) == "new-owner" && !udp[0], "preserve external edit");
            k.DeleteValue(chrome.Policy);
        }
        using (var k = UserHive.CreateSubKey(chrome.Vendor))
        {
            k.SetValue("WebRtcIPHandlingUrl", "[]");
            Reject(() => store.SetBrowser(chrome, Level.Standard), "URL overrides");
            k.DeleteValue("WebRtcIPHandlingUrl");
        }
        var ff = Browser.All[3];
        var ffPolicy = Path.Combine(Path.GetDirectoryName(store.Installed(ff)), @"distribution\policies.json");
        unsafeFolder = true;
        Reject(() => store.SetBrowser(ff, Level.Standard), "untrusted Firefox directory");
        unsafeFolder = false;
        File.WriteAllText(ffPolicy, "{}");
        Reject(() => store.SetBrowser(ff, Level.Strict), "existing Firefox policy");
        Check(File.ReadAllText(ffPolicy) == "{}", "existing policy preserved");
        File.Delete(ffPolicy);
        store.SetBrowser(ff, Level.Strict);
        File.Delete(ffPolicy);
        Directory.Delete(Path.GetDirectoryName(ffPolicy));
        version += "3";
        Check(store.Inspect(ff) == Evidence.Changed && store.Audit() == 128 &&
            store.CanRecreateFirefoxPolicy(ff) && !File.Exists(ffPolicy), "installer removed Firefox policy, audit is read-only");
        using (var key = UserHive.CreateSubKey(ff.Vendor)) {
            key.SetValue("Preferences", "external");
            Check(!store.CanRecreateFirefoxPolicy(ff), "no repair with Firefox registry conflict");
            Reject(() => store.SetBrowser(ff, Level.Strict), "preserve Firefox user policy");
            key.DeleteValue("Preferences");
        }
        unsafeFolder = true;
        Reject(() => store.SetBrowser(ff, Level.Strict), "unsafe directory while restoring Firefox");
        unsafeFolder = false;
        store.SetBrowser(ff, Level.Strict);
        Check(store.Audit() == 0 && store.Inspect(ff) == Evidence.Configured &&
            File.ReadAllText(ffPolicy) == PrivacyStore.FirefoxPolicy(Level.Strict), "reapply recovers Firefox policy");
        File.Delete(ffPolicy);
        store.SetBrowser(ff, Level.Standard, Options.NoDoh | Options.NoQuic | Options.NoPrefetch);
        Check(store.Inspect(ff) == Evidence.Configured && File.ReadAllText(ffPolicy).Contains("DNSOverHTTPS"),
            "missing Firefox file accepts newly selected limits");
        using (var key = SystemHive.CreateSubKey(ff.Vendor)) {
            key.SetValue("Preferences", "managed");
            Check(store.Inspect(ff) == Evidence.Changed, "Firefox managed policy detected");
            key.DeleteValue("Preferences");
        }
        File.WriteAllText(ffPolicy, "external");
        Check(!store.CanRecreateFirefoxPolicy(ff), "external file is not missing");
        Reject(() => store.SetBrowser(ff, Level.Strict), "do not repair over external Firefox edits");
        store.SetBrowser(ff, Level.Off);
        Check(File.ReadAllText(ffPolicy) == "external", "Firefox external change preserved");
        Check(!ffPolicy.Contains("ClaudeDesktopProtection"), "independent Firefox");
        File.Delete(ffPolicy);

        CheckAdvanced(store);
        using (var k = SystemHive.CreateSubKey(PrivacyStore.Tcp))
        {
            string dc = PrivacyStore.Disabled;
            store.SetIPv6(IPv6Choice.AllModes);
            Check(restricted && k.GetValue(dc) == null && !store.RestartPending, "WFP only");
            failNext = true;
            Reject(() => store.SetIPv6(IPv6Choice.Windows), "injected failure");
            Check(restricted && k.GetValue(dc) == null && store.IPv6 == IPv6Choice.AllModes, "rollback system");
            store.SetIPv6(IPv6Choice.Windows);
            Check(store.WindowsManaged && (int)k.GetValue(dc) == 255 && store.RestartPending, "reboot pending");
            store.SetIPv6(IPv6Choice.Default);
            Check(!restricted && k.GetValue(dc) == null && !store.HasChanges(), "absent restored");
            k.SetValue(dc, 32);
            store.SetIPv6(IPv6Choice.Windows);
            store.SetIPv6(IPv6Choice.AllModes);
            Check((int)k.GetValue(dc) == 32 && restricted, "restore existing original");
            store.SetIPv6(IPv6Choice.Windows);
            k.SetValue(dc, 17);
            Check(store.WindowsChanged, "detect external Windows changes");
            store.RestoreAll();
            Check((int)k.GetValue(dc) == 17 && !store.HasChanges(), "keep external setting");
            k.SetValue(dc, 255);
            store.SetIPv6(IPv6Choice.Windows);
            store.RestoreAll();
            Check((int)k.GetValue(dc) == 255 && !store.WindowsManaged, "original 255");
            k.DeleteValue(dc);
        }
        foreach (var b in Browser.All) store.SetBrowser(b, Level.Strict);
        File.Delete(store.Installed(chrome));
        store.SetIPv6(IPv6Choice.Windows);
        store.RestoreAll();
        Check(!store.HasChanges() && !restricted && !File.Exists(ffPolicy), "full cleanup after browser removal");
        if (output != null)
        {
            File.WriteAllText(Path.Combine(Roots[0], chrome.Image), "fixture");
            SystemHive.DeleteSubKey(ClashKillSwitch.PrivacyPath + @"\RebootRequired", false);
            store.SetBrowser(chrome, Level.Standard, Options.NoQuic | Options.NoPrefetch);
            foreach (var zh in new[] { true, false })
                foreach (var ipv6 in new[] { true, false })
                    using (var form = new PrivacyForm(this, zh, ipv6))
                    {
                        form.Location = new Point(-30000,-30000);
                        form.StartPosition = FormStartPosition.Manual;
                        form.Opacity = 0;
                        form.ShowInTaskbar = false;
                        form.Show();
                        using (var bmp = new Bitmap(form.Width,form.Height))
                        {
                            form.DrawToBitmap(bmp, new Rectangle(0,0,bmp.Width,bmp.Height));
                            bmp.Save(Path.Combine(output, (zh ? "zh-" : "en-")+(ipv6 ? "ipv6" : "web")+".png"));
                        }
                        form.Close();
                    }
        }
    }
    [STAThread]
    public static int Main(string[] args)
    {
        string id = "CKS-test-" + Guid.NewGuid().ToString("N");
        string path = Path.Combine(Path.GetTempPath(), id);
        Directory.CreateDirectory(path);
        try
        {
            using (var root = Registry.CurrentUser.CreateSubKey(@"Software\" + id))
            using (var sys = root.CreateSubKey("machine"))
            using (var user = root.CreateSubKey("user"))
                new PrivacyTests(sys,user,path).CheckSettings(args.Length == 0 ? null : args[0]);
            CheckProbe();
            Console.WriteLine("PASS " + count + " privacy checks");
            return 0;
        }
        catch (Exception e) { Console.Error.WriteLine(e); return 1; }
        finally
        {
            Registry.CurrentUser.DeleteSubKeyTree(@"Software\" + id, false);
            Directory.Delete(path, true);
        }
    }
}
