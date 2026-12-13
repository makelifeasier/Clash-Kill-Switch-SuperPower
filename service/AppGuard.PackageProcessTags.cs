using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Text;
using System.ServiceProcess;
using System.Runtime.InteropServices;

namespace MihomoAppGuard
{
public static class PackageProcessTags
{
    [DllImport("kernel32.dll", SetLastError=true)] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
    [DllImport("advapi32.dll", SetLastError=true)] static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
    [DllImport("advapi32.dll", SetLastError=true)] static extern bool GetTokenInformation(IntPtr token, int kind, IntPtr buffer, int size, out int needed);

    [StructLayout(LayoutKind.Sequential)]
    struct Header { public ushort Version, Reserved; public uint Count; public IntPtr Attributes; }
    [StructLayout(LayoutKind.Sequential)]
    struct UnicodeString { public ushort Length, MaximumLength; public IntPtr Buffer; }
    [StructLayout(LayoutKind.Sequential)]
    struct Attribute { public UnicodeString Name; public ushort Type, Reserved; public uint Flags, Count; public IntPtr Values; }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    static extern int GetPackageFamilyName(IntPtr process, ref uint length, StringBuilder name);

    // null = inaccessible/exited process, empty string = confirmed unpackaged process.
    public static string FamilyOf(int pid)
    {
        IntPtr process = OpenProcess(0x1000 /* PROCESS_QUERY_LIMITED_INFORMATION */, false, pid);
        if (process == IntPtr.Zero) return null;
        try { return ReadFamily(process); }
        finally { CloseHandle(process); }
    }

    static string ReadFamily(IntPtr process)
    {
        uint length = 0;
        int result = GetPackageFamilyName(process, ref length, null);
        if (result == 15700 /* APPMODEL_ERROR_NO_PACKAGE */) return String.Empty;
        if (result != 122 /* ERROR_INSUFFICIENT_BUFFER */ || length < 2 || length > 256) return null;
        var name = new StringBuilder((int)length);
        return GetPackageFamilyName(process, ref length, name) == 0 ? name.ToString() : null;
    }

    internal static void RequireTaggedProcesses(string family, string tag, bool restartHelper = true)
    {
        string expected = "POLICYAPPID://" + tag;
        if (tag != RulePlanner.ChatGptPackageTag || family != ProtectionOwnership.SupportedLaunchFamily)
            throw new PolicyException("Legacy desktop packages require separate management.");
        const string serviceName = "CodexSandboxService.OpenAI.Codex";
        using (var service = new ServiceController(serviceName))
        {
            int servicePid = AppGuardClient.GetRunningServicePid(serviceName);
            bool restart = false;
            foreach (Process process in Process.GetProcesses())
            {
                using (process)
                {
                    string[] names = ReadNames(process.Id, family);
                    if (names == null || HasTag(names, expected)) continue;
                    if (restartHelper && process.Id == servicePid) { restart = true; continue; }
                    throw new PolicyException("A running process for " + family + " has no protection tag (PID " +
                        process.Id.ToString(System.Globalization.CultureInfo.InvariantCulture) +
                        "). Close the app and its background processes, then apply protection again.");
                }
            }
            if (!restart) return;
            if (AppGuardClient.GetRunningServicePid(serviceName) != servicePid || ReadNames(servicePid, family) == null)
                throw new PolicyException("The packaged helper changed while checking its identity. Apply protection again.");
            foreach (ServiceController dependent in service.DependentServices)
            {
                using (dependent)
                    if (dependent.Status != ServiceControllerStatus.Stopped)
                        throw new PolicyException("A running service depends on " + serviceName + "; stop its workload before enabling protection.");
            }
            service.Stop();
            service.WaitForStatus(ServiceControllerStatus.Stopped, TimeSpan.FromSeconds(15));
            service.Start();
            service.WaitForStatus(ServiceControllerStatus.Running, TimeSpan.FromSeconds(15));
            string[] tags = ReadNames(AppGuardClient.GetRunningServicePid(serviceName), family);
            if (tags == null || !HasTag(tags, expected))
                throw new PolicyException("The restarted packaged helper did not receive its protection tag.");
        }
    }

    private static bool HasTag(string[] names, string expected)
    {
        return Array.Exists(names, name => String.Equals(name, expected, StringComparison.OrdinalIgnoreCase));
    }

    private static string[] ReadNames(int pid, string family)
    {
        IntPtr process = OpenProcess(0x1000, false, pid);
        if (process == IntPtr.Zero) return null; // Some Windows system processes cannot be opened.
        IntPtr token = IntPtr.Zero, buffer = IntPtr.Zero;
        try {
            if (!String.Equals(ReadFamily(process), family, StringComparison.OrdinalIgnoreCase)) return null;
            if (!OpenProcessToken(process, 8, out token)) throw new Win32Exception();
            int size;
            GetTokenInformation(token, 39, IntPtr.Zero, 0, out size); // TokenSecurityAttributes
            if (size <= 0) throw new Win32Exception();
            buffer = Marshal.AllocHGlobal(size);
            if (!GetTokenInformation(token, 39, buffer, size, out size)) throw new Win32Exception();
            Header header = (Header) Marshal.PtrToStructure(buffer, typeof(Header));
            int width = Marshal.SizeOf(typeof(Attribute));
            if (header.Version != 1 || header.Count > size / width) throw new InvalidOperationException("Unexpected token attribute format");
            List<string> names = new List<string>();
            for (int i = 0; i < header.Count; i++) {
                Attribute entry = (Attribute) Marshal.PtrToStructure(IntPtr.Add(header.Attributes, i * width), typeof(Attribute));
                string name = Marshal.PtrToStringUni(entry.Name.Buffer, entry.Name.Length / 2);
                if (name.StartsWith("POLICYAPPID://", StringComparison.OrdinalIgnoreCase)) names.Add(name);
            }
            return names.ToArray();
        } finally {
            if (buffer != IntPtr.Zero) Marshal.FreeHGlobal(buffer);
            if (token != IntPtr.Zero) CloseHandle(token);
            CloseHandle(process);
        }
    }
}
}
