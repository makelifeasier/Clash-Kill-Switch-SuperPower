// Offline only. No WFP, service, network or policy operations.
using System;
using System.Reflection;
using System.Runtime.InteropServices;

public sealed partial class ClashKillSwitch
{
    private static int cases;

    private static void Expect(Guid layer, Guid key, string name, string expected)
    {
        if (ClassifyGuardBlock(layer, key, name) != expected ||
            ClassifyGuardBlock(ClaudeGuardSublayerKey, key, name) != null ||
            ClassifyGuardBlock(Guid.NewGuid(), key, name) != null)
            throw new Exception("Incorrect block classification at case " + cases + " (" + expected + ")");
        cases++;
    }

    // AppGuard.Plan.cs ProductKeys.FilterKey. Keep the fixture independent of the reader.
    private static void App(int hosting, int kind, int slot, int rule, string name, string expected)
    {
        Guid persistent = new Guid("0eab61bb-6874-4726-a348-8c3f7db5b8a7");
        Guid session = new Guid("c51d616a-dcc3-44e0-ae0b-bcf2fe470f54");
        byte[] id = new Guid("a69cea08-fa47-4011-83bf-6e471016080e").ToByteArray();
        id[12] = (byte)hosting; id[13] = (byte)kind; id[14] = (byte)slot; id[15] = (byte)rule;
        Expect(hosting == 1 ? persistent : session, new Guid(id), name, expected);
        Expect(hosting == 2 ? persistent : session, new Guid(id), name, null);
    }

    private static void CheckFilters()
    {
        foreach (Guid layer in new[] { SublayerKeyA, SublayerKeyB })
        {
            string[] names = { "Block other outbound connections", "Transport block other", "Transport6 block other",
                "IP block other", "IP6 block other", "Transport6 block DNS UDP/53", "Block LAN DNS TCP/53", "unknown" };
            string[] codes = { "global", "global_transport4", "global_transport6", "global_packet4",
                "global_packet6", "global_dns", "global_dns", null };
            for (int i = 0; i < names.Length; i++)
                Expect(layer, Guid.NewGuid(), "Clash switch - " + names[i], codes[i]);
        }
        Guid transition = Guid.NewGuid();
        Guid[] keys = new Guid[12];
        for (int i = 0; i < keys.Length; i++) keys[i] = Guid.NewGuid();
        RememberGuardTransition(transition, keys);
        for (int i = 0; i < keys.Length; i++)
        {
            bool block = i % 2 == 1;
            Expect(transition, keys[i], "Clash switch - Mode transition block", block ? "transition" : null);
            Expect(ResidentLayer, ResidentKey(i), null, block ? "resident" : null);
            Expect(PersistentModeHold, PersistentModeFilterKey(i), null, block ? "transition" : null);
            Expect(RuleBoundary, RuleBoundaryFilter(i), null, i % 6 == 5 ? "rule" : null);
        }
        for (int i = 0; i < 4; i++)
            Expect(ResidentLayer, ResidentBootKey(i), null, i % 2 == 1 ? "resident" : null);
        for (int i = 0; i < 6; i++)
            Expect(RuleBoundary, RuleBoundaryFilter(16 + i), null, i % 3 == 2 ? "rule_ipv6" : null);
        for (int i = 0; i < 3; i++)
            for (int j = 0; j < 3; j++)
                for (int r = 1; r <= 2; r++)
                    Expect(BrowserKey(i, 0), BrowserKey(j, r), "Clash Kill Switch browser UDP", i == j ? "browser" : null);
        for (int h = 1; h <= 2; h++)
        {
            foreach (int r in new[] { 1, 2, 4, 6, 8, 9, 11, 13 }) App(h, 1, 31, r, null, "app");
            App(h, 2, 0, 1, "Mihomo app protection - protected proxy block other IPv4", "proxy_hop");
            App(h, 2, 0, 4, "Mihomo app protection - protected proxy block IPv4 accept", "proxy");
            App(h, 2, 1, 1, null, "proxy_port");
            App(h, 2, 2, 1, null, h == 1 ? "system_dns" : null);
            App(h, 2, 2, 5, null, h == 1 ? "dns_port" : null);
        }
        for (int r = 0; r < 8; r++) App(1, 1, 63, r, null, r < 4 ? "account" : "guest");
    }

    private static void Layout(string typeName, int size, string fields, params int[] offsets)
    {
        Type t = typeof(ClashKillSwitch).GetNestedType(typeName, BindingFlags.NonPublic);
        string[] names = fields.Split(' ');
        if (Marshal.SizeOf(t) != size || names.Length != offsets.Length) throw new Exception(typeName + " size");
        for (int i = 0; i < names.Length; i++)
            if (Marshal.OffsetOf(t, names[i]).ToInt32() != offsets[i]) throw new Exception(typeName + "." + names[i]);
    }

    private static void Name(string input, string expected, uint? size = null)
    {
        MethodInfo reader = typeof(ClashKillSwitch).GetMethod("DropAppName", BindingFlags.NonPublic | BindingFlags.Static);
        Blob blob = new Blob { Data = Marshal.StringToHGlobalUni(input), Size = size ?? (uint)(input.Length * 2 + 2) };
        try
        {
            if ((string)reader.Invoke(null, new object[] { blob }) != expected) throw new Exception("Unsafe app name");
        }
        finally { Marshal.FreeHGlobal(blob.Data); }
    }

    public static void Main()
    {
        CheckFilters();
        Layout("DropWindow", 32, "Start End Count Conditions", 0, 8, 16, 24);
        Layout("DropEvent", 104, "Stamp Flags Version Protocol LocalStorage RemoteStorage LocalPort RemotePort Scope App User Type Detail",
            0, 8, 12, 16, 20, 36, 52, 54, 56, 64, 80, 88, 96);
        Name("App (1)+.EXE", "App (1)+.EXE");
        Name(@"\Device\HarddiskVolume2\Users\private/test.exe", "test.exe");
        Name(@"C:\private\app.exe", "app.exe");
        foreach (string invalid in new[] { "bad\nname.exe", "a\0b.exe", "a\u202eb.exe", "x.dll", ".exe", new string('x', 77) + ".exe" })
            Name(invalid, "");
        Name("app.exe", "", 13);
        Name("app.exe", "", 8);
        Name(new string('x', 32768) + "/a.exe", "");
        Console.WriteLine("PASS {0} block filter cases including foreign sublayers, x64 event layouts and name redaction", cases);
    }
}
