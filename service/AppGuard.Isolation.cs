// Opt-in v2. A separate local account is the network boundary. The job controls
// process lifetime only. It neither grants network access nor authenticates a user.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;

namespace MihomoAppGuard
{
    public sealed class IsolationPolicy
    {
        public string AccountSid;
        public string ImageSha256;
        // Dedicated guest: never infer a broker's original client from its socket.
        public bool DedicatedMachine;
        internal static string VerifierPath { get { return typeof(IsolationPolicy).Assembly.Location; } }
        internal const string SystemSid = "S-1-5-18";
        internal const int FenceSlot = ProductKeys.MaxSlots - 1;

        // Re-reading status is safe only for a verified, still-live grant.
        // This is never an authorization decision. The caller requires Ready.
        internal static bool CanWaitForLaunch(Dictionary<string, object> s, string fingerprint, long elapsedMs)
        {
            if (s == null || elapsedMs < 0 || elapsedMs >= 3000) return false;
            object value;
            foreach (var key in new[] { "IsolationLaunchRecheck", "IsolationImageVerified",
                "IdentityVerified", "RulesActive", "ProxyListenerVerified" })
                if (!s.TryGetValue(key, out value) || !Object.Equals(value, true)) return false;
            if (!s.TryGetValue("Inconsistent", out value) || !Object.Equals(value, false) ||
                !s.TryGetValue("StrictState", out value) ||
                (!Object.Equals(value, "Checking") && !Object.Equals(value, "Pending"))) return false;
            return s.TryGetValue("PolicyFingerprint", out value) && !String.IsNullOrWhiteSpace(value as string) &&
                (fingerprint == null || Object.Equals(fingerprint, value));
        }

        internal static bool IsFence(Guid key)
        {
            for (int i = 0; i < 8; i++)
                if (key == ProductKeys.FilterKey(Hosting.Persistent, PlanIdentityKind.Selected, FenceSlot, i))
                    return true;
            return false;
        }

        internal static bool ValidSid(string value)
        {
            if (value == null || value.Length > 68 || !value.StartsWith("S-1-5-21-", StringComparison.Ordinal)) return false;
            string[] parts = value.Split('-');
            uint rid;
            if (parts.Length != 8 || !uint.TryParse(parts[7], NumberStyles.None, CultureInfo.InvariantCulture, out rid) || rid < 1000)
                return false;
            for (int i = 4; i < 7; i++)
            {
                uint sub;
                if (!uint.TryParse(parts[i], NumberStyles.None, CultureInfo.InvariantCulture, out sub)) return false;
            }
            try { return new SecurityIdentifier(value).Value == value; }
            catch (ArgumentException) { return false; }
        }

        internal void Validate(AppPolicy policy)
        {
            if (!policy.ServiceHosting || !policy.Verification.StrictExit ||
                policy.Verification.BusinessHost == null || policy.Verification.CrossCheckUrl == null ||
                policy.Applications.Count != 1 || policy.Applications[0].PackageFamily != null ||
                policy.Applications[0].Role != IdentityRole.Application ||
                String.IsNullOrEmpty(policy.Applications[0].Path))
                throw new PolicyException("Account isolation requires service hosting, two-site strict verification and one Win32 application.");
            if (DedicatedMachine && policy.ProtectSystemDns)
                throw new PolicyException("Dedicated machine isolation cannot use shared system DNS.");
            if (!ValidSid(AccountSid)) throw new PolicyException("Expected an explicit dedicated local account SID.");
            if (ImageSha256 == null || ImageSha256.Length != 64 || !Array.TrueForAll(ImageSha256.ToCharArray(), Uri.IsHexDigit))
                throw new PolicyException("Expected a SHA-256 identity for the isolated image.");
        }

        // ALE_USER_ID accepts a self-relative security descriptor (MATCH_FILTER = 1).
        internal static byte[] Descriptor(string sid)
        {
            if (!ValidSid(sid)) throw new PolicyException("Invalid account SID.");
            return TrusteeDescriptor(sid);
        }

        internal static byte[] VerifierDescriptor()
        {
            return TrusteeDescriptor(SystemSid);
        }

        private static byte[] TrusteeDescriptor(string sid)
        {
            var sd = new RawSecurityDescriptor("D:(A;;0x1;;;" + sid + ")");
            byte[] bytes = new byte[sd.BinaryLength];
            sd.GetBinaryForm(bytes, 0);
            return bytes;
        }

        [DllImport("advapi32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        private static extern bool LookupAccountSidW(string system, byte[] sid, StringBuilder name,
            ref uint length, StringBuilder domain, ref uint domainLength, out int kind);

        [DllImport("netapi32.dll", CharSet=CharSet.Unicode)]
        private static extern uint NetUserGetLocalGroups(string server, string name, int level, int flags,
            out IntPtr groups, uint size, out uint read, out uint total);
        [DllImport("netapi32.dll")]
        private static extern uint NetApiBufferFree(IntPtr buffer);

        internal static void RequireLocalAccount(string sid)
        {
            if (!ValidSid(sid)) throw new PolicyException("Invalid isolation account.");
            var user = new SecurityIdentifier(sid);
            var id = new byte[user.BinaryLength];
            user.GetBinaryForm(id, 0);
            var account = new StringBuilder(256);
            var domain = new StringBuilder(256);
            uint n = 256, m = 256;
            int kind;
            if (!LookupAccountSidW(null, id, account, ref n, domain, ref m, out kind) || kind != 1 ||
                !String.Equals(domain.ToString(), Environment.MachineName, StringComparison.OrdinalIgnoreCase) ||
                !user.Equals(new NTAccount(Environment.MachineName, account.ToString()).Translate(typeof(SecurityIdentifier))))
                throw new PolicyException("A dedicated local user account is required for isolation.");
            // Do not make an admin account an isolation subject, even if the policy
            // was applied through the CLI and bypassed the interactive account picker.
            var admin = (NTAccount)new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid, null)
                .Translate(typeof(NTAccount));
            string group = admin.Value.Substring(admin.Value.LastIndexOf('\\') + 1);
            IntPtr groups = IntPtr.Zero;
            try
            {
                uint read, total;
                if (NetUserGetLocalGroups(null, account.ToString(), 0, 1, out groups, uint.MaxValue, out read, out total) != 0 ||
                    groups == IntPtr.Zero || read == 0 || read != total)
                    throw new PolicyException("Local group membership could not be verified.");
                for (int i = 0; i < read; i++)
                {
                    string g = Marshal.PtrToStringUni(Marshal.ReadIntPtr(groups, checked(i * IntPtr.Size)));
                    if (String.IsNullOrEmpty(g) || String.Equals(g, group, StringComparison.OrdinalIgnoreCase))
                        throw new PolicyException("The isolated account must be a standard user.");
                }
            }
            finally { if (groups != IntPtr.Zero) NetApiBufferFree(groups); }
        }

        internal FileStream LockImage(string path)
        {
            IsolatedLaunch.ValidateInput(path, ImageSha256);
            if (FileTrust.UntrustedWriter(path) != null) throw new PolicyException("Untrusted isolated application path.");
            var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
            try
            {
                IsolatedLaunch.VerifyImage(stream, path, ImageSha256);
                return stream;
            }
            catch { stream.Dispose(); throw; }
        }
    }
}
