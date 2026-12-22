using System;
using System.Runtime.InteropServices;

// Compiled only into the privacy panel and uninstaller. The service builds the
// Rule IPv6 filters from the same implementation in KillSwitch.cs.
public sealed partial class ClashKillSwitch
{
    private static void PrivacyTransaction(Action<IntPtr> edit)
    {
        IntPtr handle;
        Check(FwpmEngineOpen0(null, 10, IntPtr.Zero, IntPtr.Zero, out handle), "Open privacy filters");
        try
        {
            Check(FwpmTransactionBegin0(handle, 0), "Begin privacy transaction");
            bool done = false;
            try
            {
                edit(handle);
                Check(FwpmTransactionCommit0(handle), "Commit privacy filters");
                done = true;
            }
            finally { if (!done) FwpmTransactionAbort0(handle); }
        }
        finally { FwpmEngineClose0(handle); }
    }

    // Serialize the preference change against the service's SetRuleBoundary transaction.
    internal static void ChangeRuleV6(bool restrict, System.Action save)
    {
        PrivacyTransaction(delegate(IntPtr handle) {
            if (RuleBoundaryHasObjects(handle))
            {
                long luid = RuleV6Luid(handle);
                DeleteRuleV6(handle);
                if (restrict)
                {
                    IntPtr ptr = Marshal.AllocHGlobal(sizeof(long));
                    try { Marshal.WriteInt64(ptr, luid); AddRuleV6(handle, ptr); }
                    finally { Marshal.FreeHGlobal(ptr); }
                }
                if (!CheckRuleV6(handle, restrict)) throw new InvalidOperationException("IPv6 filter readback failed.");
            }
            save();
        });
    }

    // Stable, separate sublayers. Never create permits alongside application protection.
    private static Guid BrowserKey(int index, int slot)
    {
        if (index < 0 || index >= 3 || slot < 0 || slot > 2) throw new ArgumentOutOfRangeException();
        var bytes = new Guid("09787715-c60a-4e94-bb0f-13b1e9043500").ToByteArray();
        bytes[15] = (byte)(index * 3 + slot);
        return new Guid(bytes);
    }

    internal static void BrowserUdp(int index, string image, bool block)
    {
        Guid layer = BrowserKey(index, 0);
        IntPtr app = IntPtr.Zero;
        if (block) Check(FwpmGetAppIdFromFileName0(image, out app), "Resolve protected browser");
        try
        {
            PrivacyTransaction(delegate(IntPtr handle) {
                bool exists = SublayerExists(handle, layer);
                if (block && !exists)
                {
                    var sub = new Sublayer { Key = layer, Flags = 1, Weight = SwitchSublayerWeight,
                        Display = new Display { Name = "Clash Kill Switch browser UDP " + index } };
                    Check(FwpmSubLayerAdd0(handle, ref sub, IntPtr.Zero), "Create browser sublayer");
                }
                for (int i = 1; i <= 2; i++)
                {
                    Guid id = BrowserKey(index, i);
                    if (exists && FilterExists(handle, id))
                        Check(FwpmFilterDeleteByKey0(handle, ref id), "Remove browser UDP filter");
                    if (block)
                        AddFilter(handle, i == 1 ? ConnectV4 : ConnectV6, layer, Block, 1,
                            "Clash Kill Switch browser UDP", id, 1,
                            Match(AppId, MatchEqual, TypeByteBlob, app),
                            Match(Protocol, MatchEqual, TypeUint8, new IntPtr(17)));
                }
                if (!block && exists) Check(FwpmSubLayerDeleteByKey0(handle, ref layer), "Remove browser sublayer");
            });
        }
        finally { if (app != IntPtr.Zero) FwpmFreeMemory0(ref app); }
    }

    private static bool SameAppId(IntPtr a, IntPtr b)
    {
        if (a == IntPtr.Zero || b == IntPtr.Zero) return false;
        var left = (Blob)Marshal.PtrToStructure(a, typeof(Blob));
        var right = (Blob)Marshal.PtrToStructure(b, typeof(Blob));
        if (left.Size != right.Size || left.Size == 0 || left.Size > 65536 ||
            left.Data == IntPtr.Zero || right.Data == IntPtr.Zero) return false;
        for (int i = 0; i < left.Size; i++)
            if (Marshal.ReadByte(left.Data, i) != Marshal.ReadByte(right.Data, i)) return false;
        return true;
    }

    internal static bool BrowserUdpVerified(int index, string image, bool block)
    {
        Guid layer = BrowserKey(index, 0);
        IntPtr handle;
        Check(FwpmEngineOpen0(null, 10, IntPtr.Zero, IntPtr.Zero, out handle), "Read privacy filters");
        IntPtr app = IntPtr.Zero;
        try
        {
            if (SublayerExists(handle, layer) != block) return false;
            if (!block) return true;
            Check(FwpmGetAppIdFromFileName0(image, out app), "Verify protected browser");
            for (int i = 1; i <= 2; i++)
            {
                Guid id = BrowserKey(index, i);
                IntPtr item;
                uint code = FwpmFilterGetByKey0(handle, ref id, out item);
                if (code == 0x80320003) return false;
                Check(code, "Read browser UDP filter");
                try
                {
                    var f = (Filter)Marshal.PtrToStructure(item, typeof(Filter));
                    if (f.Layer != (i == 1 ? ConnectV4 : ConnectV6) || f.Sublayer != layer ||
                        f.Action.Type != Block || (f.Flags & (1u | BootTimeFilterFlag | FilterDisabledFlag)) != 1 ||
                        f.ConditionCount != 2 || f.Conditions == IntPtr.Zero) return false;
                    bool identity = false, udp = false;
                    for (int j = 0; j < 2; j++)
                    {
                        var c = (Condition)Marshal.PtrToStructure(IntPtr.Add(f.Conditions, j * Marshal.SizeOf(typeof(Condition))), typeof(Condition));
                        if (c.Match != MatchEqual) return false;
                        if (c.Key == AppId && c.Value.Type == TypeByteBlob) identity = SameAppId(app, c.Value.Data);
                        if (c.Key == Protocol && c.Value.Type == TypeUint8) udp = (byte)c.Value.Data.ToInt64() == 17;
                    }
                    if (!identity || !udp) return false;
                }
                finally { FwpmFreeMemory0(ref item); }
            }
            return true;
        }
        finally
        {
            if (app != IntPtr.Zero) FwpmFreeMemory0(ref app);
            FwpmEngineClose0(handle);
        }
    }
}
