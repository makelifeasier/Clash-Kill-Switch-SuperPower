// Protected proxy supervision and route verification.
// The egress observer only ever opens a socket to IPv4 loopback; there is no direct fallback.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Net;
using System.Net.Security;
using System.Net.Sockets;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

namespace MihomoAppGuard
{
    public enum EgressVerdict { Match, Mismatch, MissingExpectation, NotConfigured, ProxyUnavailable, ProxyRefused, Timeout, TlsFailure, HttpError, Malformed, Error }

    public sealed class EgressResult
    {
        public EgressVerdict Verdict;
        public string Detail;
        // Keyed hash of the observed address, stable for one service lifetime. Lets drift be seen without logging the IP.
        public string ObservedTag;
        // Position in the current policy, never persisted or returned in status.
        internal int ExpectedIndex = -1;
        public DateTime AtUtc = DateTime.UtcNow;
    }

    public class EgressObserver
    {
        public const int MaxResponseBytes = 16 * 1024;
        private static readonly byte[] TagKey = NewKey();
        private readonly int proxyPort;
        private readonly Uri observer;
        private readonly int timeoutMs;
        private readonly Func<Stream, string, Stream> secureWrap;
        internal CancellationToken ProbeCancellation { get; set; }

        // Cancellation runs under the policy lock. Close only this probe's
        // loopback socket on a worker, without delaying permit revocation.
        private static void CancelRead(object state)
        {
            ThreadPool.QueueUserWorkItem(delegate(object socket)
            {
                try { ((TcpClient)socket).Close(); }
                catch (ObjectDisposedException) { }
                catch (SocketException) { }
                catch (IOException) { }
            }, state);
        }

        /// <param name="secureWrap">Production passes null (SslStream with default certificate validation).
        /// Offline tests pass an identity wrapper to exercise CONNECT and parsing against loopback fixtures.</param>
        public EgressObserver(int proxyPort, Uri observer, int timeoutMs, Func<Stream, string, Stream> secureWrap)
        {
            this.proxyPort = proxyPort;
            this.observer = observer;
            this.timeoutMs = timeoutMs;
            this.secureWrap = secureWrap;
        }

        private static byte[] NewKey()
        {
            var key = new byte[32];
            using (var rng = RandomNumberGenerator.Create()) rng.GetBytes(key);
            return key;
        }

        public static string Tag(IPAddress ip)
        {
            using (var h = new HMACSHA256(TagKey))
                return BitConverter.ToString(h.ComputeHash(ip.GetAddressBytes()), 0, 4).Replace("-", "").ToLowerInvariant();
        }

        public virtual EgressResult Check(IList<string> expectedExitIps, Func<IPEndPoint, bool> acceptPeer = null,
            Action observeTunnel = null)
        {
            if (observer == null) return new EgressResult { Verdict = EgressVerdict.NotConfigured, Detail = "No egress observer configured." };
            var clock = Stopwatch.StartNew();
            CancellationToken cancellation = ProbeCancellation;
            string body;
            try
            {
                using (var client = new TcpClient(AddressFamily.InterNetwork))
                using (cancellation.Register(CancelRead, client))
                {
                    cancellation.ThrowIfCancellationRequested();
                    client.NoDelay = true;
                    IAsyncResult connect = client.BeginConnect(IPAddress.Loopback, proxyPort, null, null);
                    if (!connect.AsyncWaitHandle.WaitOne(Remaining(clock)))
                        return Fail(EgressVerdict.Timeout, "Timed out connecting to the protected proxy.");
                    try { client.EndConnect(connect); }
                    catch (SocketException) { return Fail(EgressVerdict.ProxyUnavailable, "The protected proxy is not accepting connections."); }

                    if (acceptPeer != null && !acceptPeer((IPEndPoint)client.Client.LocalEndPoint))
                        return Fail(EgressVerdict.ProxyUnavailable, "The connected peer is not the supervised protected proxy.");

                    NetworkStream raw = client.GetStream();
                    raw.ReadTimeout = timeoutMs;
                    raw.WriteTimeout = timeoutMs;
                    string authority = observer.Host + ":" + observer.Port.ToString(CultureInfo.InvariantCulture);
                    cancellation.ThrowIfCancellationRequested();
                    Write(raw, "CONNECT " + authority + " HTTP/1.1\r\nHost: " + authority + "\r\nProxy-Connection: close\r\n\r\n");
                    string connectHead = ReadHead(raw, clock);
                    if (connectHead == null) return Fail(EgressVerdict.Malformed, "The protected proxy returned an incomplete CONNECT response.");
                    if (!IsSuccessfulStatus(connectHead))
                        return Fail(EgressVerdict.ProxyRefused, "The protected proxy refused the tunnel (" + StatusCode(connectHead) + ").");

                    cancellation.ThrowIfCancellationRequested();
                    Stream secure;
                    try
                    {
                        if (secureWrap != null) secure = secureWrap(raw, observer.Host);
                        else
                        {
                            var ssl = new SslStream(raw, false);
                            ssl.ReadTimeout = timeoutMs;
                            ssl.WriteTimeout = timeoutMs;
                            // The csc-built executable can inherit old .NET Framework protocol defaults.
                            ssl.AuthenticateAsClient(observer.Host, null, System.Security.Authentication.SslProtocols.Tls12, false);
                            secure = ssl;
                        }
                    }
                    catch (System.Security.Authentication.AuthenticationException ex)
                    { return Fail(EgressVerdict.TlsFailure, "TLS to the observer failed: " + ex.Message); }

                    using (secure)
                    {
                        // Observe a live upstream even when the proxy was idle before this probe.
                        Remaining(clock);
                        if (observeTunnel != null) observeTunnel();
                        Remaining(clock);
                        cancellation.ThrowIfCancellationRequested();
                        Write(secure, "GET " + observer.PathAndQuery + " HTTP/1.1\r\nHost: " + observer.Host +
                            "\r\nUser-Agent: MihomoAppGuard-verify\r\nAccept: text/plain, application/json\r\nConnection: close\r\n\r\n");
                        byte[] response = ReadResponse(secure, clock);
                        Remaining(clock);
                        string text = new UTF8Encoding(false, true).GetString(response);
                        int split = text.IndexOf("\r\n\r\n", StringComparison.Ordinal);
                        if (split < 0) return Fail(EgressVerdict.Malformed, "Observer response has no header terminator.");
                        string head = text.Substring(0, split);
                        if (!IsSuccessfulStatus(head)) return Fail(EgressVerdict.HttpError, "Observer returned " + StatusCode(head) + ".");
                        body = text.Substring(split + 4);
                    }
                }
            }
            catch (TimeoutException) { return Fail(EgressVerdict.Timeout, "The egress check timed out."); }
            catch (DecoderFallbackException) { return Fail(EgressVerdict.Malformed, "Invalid observer text encoding."); }
            catch (IOException ex)
            {
                var se = ex.InnerException as SocketException;
                if (se != null && se.SocketErrorCode == SocketError.TimedOut) return Fail(EgressVerdict.Timeout, "The egress check timed out.");
                return Fail(EgressVerdict.Error, "Egress check I/O failed: " + ex.Message);
            }
            catch (SocketException ex) { return Fail(EgressVerdict.Error, "Egress check socket error: " + ex.SocketErrorCode); }
            catch (InvalidDataException ex) { return Fail(EgressVerdict.Malformed, ex.Message); }

            IPAddress observed = ParseObservedAddress(body);
            if (observed == null) return Fail(EgressVerdict.Malformed, "Observer body does not contain exactly one IP address.");
            string tag = Tag(observed);
            if (expectedExitIps == null || expectedExitIps.Count == 0)
                return new EgressResult { Verdict = EgressVerdict.MissingExpectation, ObservedTag = tag,
                    Detail = "Egress observed through the protected path, but no expected exit IP is configured." };
            for (int i = 0; i < expectedExitIps.Count; i++)
            {
                IPAddress exp;
                if (IPAddress.TryParse(expectedExitIps[i], out exp) && SocketClassifier.SameAddress(exp, observed))
                    return new EgressResult { Verdict = EgressVerdict.Match, ObservedTag = tag, ExpectedIndex = i,
                        Detail = "Observed exit address matches an expected exit IP. This is an address match only; it does not establish route attribution or address type." };
            }
            return new EgressResult { Verdict = EgressVerdict.Mismatch, ObservedTag = tag,
                Detail = "Observed exit address is not in the expected set (address withheld; tag " + tag + ")." };
        }

        /// <summary>Accepts a bare address, a Cloudflare-trace style "ip=" line, or a small JSON object with "ip".</summary>
        public static IPAddress ParseObservedAddress(string body)
        {
            if (body == null) return null;
            string trimmed = body.Trim();
            if (trimmed.Length == 0 || trimmed.Length > 4096) return null;
            string value = trimmed;
            if (trimmed[0] == '{')
            {
                // Accept a small flat JSON object. A deserializer which keeps
                // only the last duplicate key cannot establish uniqueness.
                const string scalar = @"""(?:[^""\\\x00-\x1f]|\\(?:[""\\/bfnrt]|u[0-9a-fA-F]{4}))*""" +
                    @"|true|false|null|-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[Ee][+-]?[0-9]+)?";
                const string field = @"\G[ \t\r\n]*(\{|,)[ \t\r\n]*""([A-Za-z0-9_.-]+)""[ \t\r\n]*:[ \t\r\n]*(" +
                    scalar + @")[ \t\r\n]*";
                var keys = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                int end = 0;
                value = null;
                foreach (Match item in Regex.Matches(trimmed, field))
                {
                    if (item.Groups[1].Value != (end == 0 ? "{" : ",")) return null;
                    string name = item.Groups[2].Value;
                    if (!keys.Add(name)) return null;
                    bool address = String.Equals(name, "ip", StringComparison.OrdinalIgnoreCase) ||
                        String.Equals(name, "origin", StringComparison.OrdinalIgnoreCase) ||
                        String.Equals(name, "address", StringComparison.OrdinalIgnoreCase);
                    if (address != (end == 0)) return null;
                    if (address)
                    {
                        string quoted = item.Groups[3].Value;
                        if (quoted[0] != '"') return null;
                        value = quoted.Substring(1, quoted.Length - 2);
                    }
                    end = item.Index + item.Length;
                }
                if (end != trimmed.Length - 1 || trimmed[end] != '}') return null;
            }
            else if (trimmed.IndexOf('=') >= 0)
            {
                // Do not extract an ip= substring from an error page, or
                // discard a duplicated/empty field in a trace response.
                value = null;
                var keys = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                foreach (string raw in trimmed.Split('\n'))
                {
                    string line = raw.TrimEnd('\r');
                    int split = line.IndexOf('=');
                    if (split <= 0 || line.IndexOf('\r') >= 0 || line.IndexOf('\0') >= 0) return null;
                    string name = line.Substring(0, split);
                    if (!Regex.IsMatch(name, @"\A[a-zA-Z0-9_.-]+\z") || !keys.Add(name)) return null;
                    if (name == "ip") value = line.Substring(split + 1);
                }
            }
            if (value == null || !Regex.IsMatch(value, @"\A[0-9a-fA-F:.]{2,64}\z")) return null;
            IPAddress ip;
            if (!IPAddress.TryParse(value, out ip)) return null;
            // IPAddress.TryParse also accepts integer, hex and octal IPv4.
            if (ip.AddressFamily == AddressFamily.InterNetwork && value != ip.ToString()) return null;
            if (ip.AddressFamily != AddressFamily.InterNetwork && ip.AddressFamily != AddressFamily.InterNetworkV6) return null;
            return ip;
        }

        private int Remaining(Stopwatch clock)
        {
            long left = timeoutMs - clock.ElapsedMilliseconds;
            if (left <= 0) throw new TimeoutException();
            return (int)left;
        }

        private static void Write(Stream s, string text)
        {
            byte[] b = Encoding.ASCII.GetBytes(text);
            s.Write(b, 0, b.Length);
            s.Flush();
        }

        private string ReadHead(Stream s, Stopwatch clock)
        {
            var buffer = new List<byte>();
            var one = new byte[1];
            while (buffer.Count < 8192)
            {
                int remaining = Remaining(clock);
                if (s.CanTimeout) s.ReadTimeout = remaining;
                int n = s.Read(one, 0, 1);
                if (n <= 0) return null;
                buffer.Add(one[0]);
                int c = buffer.Count;
                if (c >= 4 && buffer[c - 4] == 13 && buffer[c - 3] == 10 && buffer[c - 2] == 13 && buffer[c - 1] == 10)
                    return Encoding.ASCII.GetString(buffer.ToArray());
            }
            throw new InvalidDataException("CONNECT response headers are too large.");
        }

        // A complete, unambiguous Content-Length response needs no EOF. Count
        // bytes before UTF-8 decoding and retain the bound for close-delimited replies.
        internal byte[] ReadResponse(Stream s, Stopwatch clock)
        {
            var data = new byte[MaxResponseBytes + 1];
            int count = 0, scan = 0, target = -1;
            bool header = false;
            while (count != target)
            {
                int remaining = Remaining(clock);
                if (s.CanTimeout) s.ReadTimeout = remaining;
                int n = s.Read(data, count, (target < 0 ? data.Length : target) - count);
                if (n <= 0)
                {
                    if (target >= 0) throw new InvalidDataException("Truncated observer response.");
                    break;
                }
                count += n;
                if (count > MaxResponseBytes) throw new InvalidDataException("Observer response is too large.");
                while (!header && scan + 3 < count)
                {
                    int i = scan++;
                    if (data[i] != 13 || data[i + 1] != 10 || data[i + 2] != 13 || data[i + 3] != 10) continue;
                    header = true;
                    string[] lines = Encoding.ASCII.GetString(data, 0, i).Split(new[] { "\r\n" }, StringSplitOptions.None);
                    // A rejected status cannot yield an exit match. Return just
                    // the header for HttpError even if the error body never ends.
                    if (!IsSuccessfulStatus(lines[0]))
                    {
                        Array.Resize(ref data, i + 4);
                        return data;
                    }
                    for (int j = 1; j < lines.Length; j++)
                    {
                        string line = lines[j];
                        int colon = line.IndexOf(':');
                        if (colon <= 0 || line.IndexOf('\r') >= 0 || line.IndexOf('\n') >= 0 || line.IndexOf('\0') >= 0 ||
                            line.Substring(0, colon).Trim().Length != colon)
                            throw new InvalidDataException("Malformed observer header.");
                        string name = line.Substring(0, colon);
                        if (String.Equals(name, "Transfer-Encoding", StringComparison.OrdinalIgnoreCase))
                            throw new InvalidDataException("Transfer-coded observer responses are not accepted.");
                        if (!String.Equals(name, "Content-Length", StringComparison.OrdinalIgnoreCase)) continue;
                        int length;
                        if (target >= 0 || !Int32.TryParse(line.Substring(colon + 1).Trim(' ', '\t'),
                                NumberStyles.None, CultureInfo.InvariantCulture, out length) || length > MaxResponseBytes - (i + 4))
                            throw new InvalidDataException("Invalid or duplicate observer Content-Length.");
                        target = i + 4 + length;
                        if (count > target) throw new InvalidDataException("Excess observer response data.");
                    }
                }
            }
            Array.Resize(ref data, count);
            return data;
        }

        private static bool IsSuccessfulStatus(string head)
        {
            return Regex.IsMatch(head, @"\AHTTP/1\.[01] 200(?: [^\x00-\x1f\x7f]*)?(?:\r\n|\z)");
        }

        private static string StatusCode(string head)
        {
            // Never include an arbitrary server-supplied reason in diagnostics.
            Match status = Regex.Match(head, @"\AHTTP/1\.[01] ([0-9]{3})(?: |\r\n|\z)");
            return status.Success ? "HTTP " + status.Groups[1].Value : "invalid HTTP status";
        }

        private static EgressResult Fail(EgressVerdict v, string detail) { return new EgressResult { Verdict = v, Detail = detail }; }
    }

    /// <summary>Tracks one check's history and reports drift (match lost) and recovery (match regained).</summary>
    public sealed class CheckTracker
    {
        public string Name;
        public string LastVerdict = "NOT_RUN";
        public string LastDetail = "";
        public DateTime? LastRunUtc;
        public DateTime? LastMatchUtc;
        public int ConsecutiveNonMatches;
        public string LastEvent = "";
        public string LastTag;

        public string Record(string verdict, bool isMatch, string detail, string tag)
        {
            string evt = "";
            bool hadMatch = LastVerdict == "Match";
            if (LastRunUtc.HasValue && hadMatch && !isMatch) evt = "DRIFT";
            else if (LastRunUtc.HasValue && !hadMatch && isMatch && LastVerdict != "NOT_RUN") evt = "RECOVERED";
            else if (isMatch && LastTag != null && tag != null && tag != LastTag) evt = "CHANGED_WITHIN_EXPECTED_SET";
            LastVerdict = verdict;
            LastDetail = detail ?? "";
            LastRunUtc = DateTime.UtcNow;
            if (isMatch) { LastMatchUtc = LastRunUtc; ConsecutiveNonMatches = 0; } else ConsecutiveNonMatches++;
            if (tag != null) LastTag = tag;
            if (evt.Length > 0) LastEvent = evt + " at " + LastRunUtc.Value.ToString("u", CultureInfo.InvariantCulture);
            return evt;
        }
    }

    public sealed class LintResult
    {
        public List<string> Errors = new List<string>();
        public List<string> Warnings = new List<string>();
    }

    /// <summary>
    /// Conservative text checks on the dedicated proxy config. They are advisory except for settings that would
    /// expose the protected path. Egress is enforced by WFP pinning regardless of what the config says.
    /// Config contents are never echoed because they contain credentials.
    /// </summary>
    public static class ProtectedConfigLint
    {
        public static bool HasSystemDnsListener(string yaml)
        {
            Match dns = Regex.Match(yaml, @"(?m)^dns:[ \t]*(?:#[^\r\n]*)?\r?\n((?: +[^\r\n]*\r?(?:\n|$))*)");
            return dns.Success &&
                Regex.IsMatch(dns.Groups[1].Value, @"(?m)^  enable:[ \t]*true[ \t]*(?:#[^\r\n]*)?\r?$") &&
                Regex.IsMatch(dns.Groups[1].Value, @"(?m)^  listen:[ \t]*(?:127\.0\.0\.1:53|'127\.0\.0\.1:53'|""127\.0\.0\.1:53"")[ \t]*(?:#[^\r\n]*)?\r?$");
        }

        public static LintResult Check(string yaml, int port)
        {
            var r = new LintResult();
            if (yaml == null) { r.Errors.Add("Protected proxy config is unreadable."); return r; }
            string p = port.ToString(CultureInfo.InvariantCulture);
            if (Regex.IsMatch(yaml, @"(?m)^allow-lan:\s*true\b")) r.Errors.Add("allow-lan must be false for the protected proxy.");
            Match ctl = Regex.Match(yaml, @"(?m)^external-controller:\s*['""]?([^\s'""#]+)");
            if (ctl.Success && !Regex.IsMatch(ctl.Groups[1].Value, @"^(127\.0\.0\.1|\[::1\]|localhost):\d+$"))
                r.Errors.Add("external-controller must be absent or bound to loopback.");
            if (Regex.IsMatch(yaml, @"(?ms)^tun:\s*\r?\n(?:[ \t]+[^\r\n]*\r?\n)*?[ \t]+enable:\s*true\b"))
                r.Errors.Add("The protected proxy must not enable TUN.");
            if (Regex.IsMatch(yaml, @"(?m)^bind-address:\s*['""]?(\*|0\.0\.0\.0|::)['""]?\s*$"))
                r.Errors.Add("bind-address must be 127.0.0.1.");
            bool hasPort = Regex.IsMatch(yaml, @"(?m)^(mixed-port|port|socks-port):\s*" + p + @"\s*$") ||
                           Regex.IsMatch(yaml, @"(?m)^\s+port:\s*" + p + @"\s*$");
            if (!hasPort) r.Warnings.Add("No listener on the protected port was found in the config text.");
            if (!Regex.IsMatch(yaml, @"(?m)^\s*-?\s*dialer-proxy:")) r.Warnings.Add("No dialer-proxy found; the path is not a chained double hop.");
            if (!Regex.IsMatch(yaml, @"(?m)^interface-name:")) r.Warnings.Add("interface-name is not set; protected proxy egress may enter another TUN. Check per-interface captures.");
            foreach (Match m in Regex.Matches(yaml, @"(?m)^\s*-?\s*server:\s*['""]?([^\s'""#,}]+)"))
            {
                IPAddress ip;
                if (!IPAddress.TryParse(m.Groups[1].Value, out ip))
                {
                    r.Warnings.Add("A proxy server is a host name. Its lookup is outside the protected path; prefer IP literals.");
                    break;
                }
            }
            if (Regex.IsMatch(yaml, @"(?m)^\s*-\s*['""]?MATCH\s*,\s*DIRECT")) r.Warnings.Add("A MATCH,DIRECT rule exists. WFP pinning blocks DIRECT egress, so those requests will fail closed.");
            return r;
        }
    }

    public static class FileTrust
    {
        private static readonly string[] TrustedWriters = {
            "S-1-5-18", "S-1-5-32-544", "S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464"
        };
        private const FileSystemRights WriteMask = FileSystemRights.WriteData | FileSystemRights.AppendData |
            FileSystemRights.WriteAttributes | FileSystemRights.WriteExtendedAttributes | FileSystemRights.Delete |
            FileSystemRights.DeleteSubdirectoriesAndFiles | FileSystemRights.ChangePermissions | FileSystemRights.TakeOwnership;

        /// <summary>Returns null when the file and its ancestors are writable only by SYSTEM, Administrators or TrustedInstaller.</summary>
        public static string UntrustedWriter(string path)
        {
            FileSystemInfo cur = new FileInfo(path);
            if (!cur.Exists) return "missing: " + path;
            int depth = 0;
            while (cur != null)
            {
                if ((cur.Attributes & FileAttributes.ReparsePoint) != 0) return "reparse point: " + cur.FullName;
                FileSystemSecurity sec = cur is FileInfo ? (FileSystemSecurity)((FileInfo)cur).GetAccessControl() : ((DirectoryInfo)cur).GetAccessControl();
                if (depth < 2)
                {
                    // The owner holds implicit WRITE_DAC, so the file and its directory must be owned by a trusted principal.
                    var owner = sec.GetOwner(typeof(SecurityIdentifier)) as SecurityIdentifier;
                    if (owner == null || Array.IndexOf(TrustedWriters, owner.Value) < 0)
                        return "owner " + (owner == null ? "unknown" : owner.Value) + " of " + cur.FullName + " is not trusted";
                }
                depth++;
                foreach (FileSystemAccessRule rule in sec.GetAccessRules(true, true, typeof(SecurityIdentifier)))
                {
                    if (rule.AccessControlType != AccessControlType.Allow) continue;
                    if ((rule.PropagationFlags & PropagationFlags.InheritOnly) != 0) continue;
                    if ((rule.FileSystemRights & WriteMask) == 0) continue;
                    // Ancestors only matter for delete/rename of the child, not for creating siblings.
                    if (!(cur is FileInfo) && cur.FullName != Path.GetDirectoryName(path) &&
                        (rule.FileSystemRights & (FileSystemRights.Delete | FileSystemRights.DeleteSubdirectoriesAndFiles |
                          FileSystemRights.ChangePermissions | FileSystemRights.TakeOwnership)) == 0) continue;
                    string sid = rule.IdentityReference.Value;
                    if (Array.IndexOf(TrustedWriters, sid) < 0) return sid + " can modify " + cur.FullName;
                }
                cur = cur is FileInfo ? (FileSystemInfo)((FileInfo)cur).Directory : ((DirectoryInfo)cur).Parent;
            }
            return null;
        }

        public static string UntrustedExecutor(string path)
        {
            var file = new FileInfo(path);
            foreach (FileSystemAccessRule rule in file.GetAccessControl().GetAccessRules(true, true, typeof(SecurityIdentifier)))
            {
                if (rule.AccessControlType == AccessControlType.Allow &&
                    (rule.PropagationFlags & PropagationFlags.InheritOnly) == 0 &&
                    (rule.FileSystemRights & FileSystemRights.ExecuteFile) != 0 &&
                    Array.IndexOf(TrustedWriters, rule.IdentityReference.Value) < 0)
                    return rule.IdentityReference.Value + " can execute " + path;
            }
            return null;
        }

        public static string Sha256(string path)
        {
            using (var sha = SHA256.Create())
            using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
                return BitConverter.ToString(sha.ComputeHash(fs)).Replace("-", "").ToLowerInvariant();
        }
    }

    public enum ProxyState { Stopped, Starting, Running, Backoff, Unavailable }

    /// <summary>
    /// Kill-on-close job: when the host process exits for any reason (stop, crash, session host killed by the tray),
    /// Windows terminates the protected proxy too, so no unsupervised instance keeps the protected port.
    /// </summary>
    internal sealed class KillOnCloseJob : IDisposable
    {
        [StructLayout(LayoutKind.Sequential)]
        private struct BasicLimits
        {
            public long PerProcessUserTimeLimit; public long PerJobUserTimeLimit; public uint LimitFlags;
            public UIntPtr MinimumWorkingSetSize; public UIntPtr MaximumWorkingSetSize; public uint ActiveProcessLimit;
            public UIntPtr Affinity; public uint PriorityClass; public uint SchedulingClass;
        }
        [StructLayout(LayoutKind.Sequential)]
        private struct IoCounters { public ulong R, W, O, RB, WB, OB; }
        [StructLayout(LayoutKind.Sequential)]
        private struct ExtendedLimits
        {
            public BasicLimits Basic; public IoCounters Io; public UIntPtr ProcessMemoryLimit; public UIntPtr JobMemoryLimit;
            public UIntPtr PeakProcessMemoryUsed; public UIntPtr PeakJobMemoryUsed;
        }
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr CreateJobObject(IntPtr attributes, string name);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool SetInformationJobObject(IntPtr job, int infoClass, ref ExtendedLimits info, int length);
        internal IntPtr Handle { get { if (handle == IntPtr.Zero) throw new ObjectDisposedException("job"); return handle; } }
        [DllImport("kernel32.dll")]
        private static extern bool CloseHandle(IntPtr handle);

        private IntPtr handle;

        // The DNS configuration helper uses its own multi-process job.
        [DllImport("kernel32.dll", SetLastError=true)]
        private static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
        public void Assign(Process process)
        {
            if (!AssignProcessToJobObject(Handle,process.Handle)) throw new System.ComponentModel.Win32Exception();
        }

        public KillOnCloseJob(bool singleProxy = false)
        {
            handle = CreateJobObject(IntPtr.Zero, null);
            if (handle == IntPtr.Zero) throw new System.ComponentModel.Win32Exception();
            var info = new ExtendedLimits();
            info.Basic.LimitFlags = 0x2000u | (singleProxy ? 8u : 0u); // KILL_ON_JOB_CLOSE + ACTIVE_PROCESS
            info.Basic.ActiveProcessLimit = 1;
            if (!SetInformationJobObject(handle, 9 /* JobObjectExtendedLimitInformation */, ref info, Marshal.SizeOf(typeof(ExtendedLimits))))
            {
                var error = new System.ComponentModel.Win32Exception();
                CloseHandle(handle);
                handle = IntPtr.Zero;
                throw error;
            }
        }

        public void Dispose()
        {
            if (handle != IntPtr.Zero) { CloseHandle(handle); handle = IntPtr.Zero; }
        }
    }

    /// <summary>
    /// Runs the dedicated protected Mihomo process. It never starts when the protected port has a foreign
    /// listener or another instance of the protected image is running, and it restarts with backoff on exit.
    /// </summary>
    public class ProxySupervisor : IDisposable
    {
        private readonly object gate = new object();
        private readonly ISocketTable sockets;
        private readonly string workDir;
        private ProtectedProxySettings settings;
        private Process process;
        private KillOnCloseJob job;
        private string cache;
        private string runPolicy;
        private string startedConfigHash;
        private int backoffSeconds = 2;
        private DateTime nextAttemptUtc = DateTime.MinValue;
        private bool stopping;

        public ProxyState State = ProxyState.Stopped;
        public string Detail = "Not started.";
        public DateTime? LastExitUtc;
        public int? LastExitCode;
        public int RestartCount;
        public bool ConfigDrift;
        public List<string> LintWarnings = new List<string>();

        public ProxySupervisor(ISocketTable sockets, string workDir)
        {
            this.sockets = sockets;
            this.workDir = workDir;
        }

        public virtual int Pid
        {
            get
            {
                lock (gate)
                {
                    try { return process != null && !process.HasExited ? process.Id : 0; }
                    catch (InvalidOperationException) { return 0; }
                }
            }
        }

        public virtual void Configure(ProtectedProxySettings next)
        {
            lock (gate)
            {
                // An explicit apply also reloads a config that drifted since start.
                bool changed = settings == null || next == null || settings.Executable != next.Executable ||
                               settings.Config != next.Config || settings.Port != next.Port || ConfigDrift;
                if (changed || stopping) {
                    stopping = true;
                    StopProcess();
                    backoffSeconds = 2;
                    nextAttemptUtc = DateTime.MinValue;
                }
                settings = next;
                stopping = next == null;
                if (next == null)
                {
                    // Also close the kill-on-close job. This terminates descendants
                    // and covers a failed direct Kill during strict isolation.
                    if (job != null) { job.Dispose(); job = null; }
                    State = ProxyState.Stopped;
                    Detail = "Application protection is off.";
                }
            }
        }

        /// <summary>Called periodically by the engine. Starts, restarts, or reports the protected proxy.</summary>
        public void Tick()
        {
            lock (gate)
            {
                if (settings == null || stopping) return;
                if (process != null)
                {
                    bool exited;
                    try { exited = process.HasExited; } catch (InvalidOperationException) { exited = true; }
                    if (!exited)
                    {
                        State = ProxyState.Running;
                        CheckDrift();
                        return;
                    }
                    try { LastExitCode = process.ExitCode; } catch (InvalidOperationException) { LastExitCode = null; }
                    LastExitUtc = DateTime.UtcNow;
                    StopProcess();
                    State = ProxyState.Backoff;
                    Detail = "Protected proxy exited; protected applications fail closed until it restarts.";
                    nextAttemptUtc = DateTime.UtcNow.AddSeconds(backoffSeconds);
                    backoffSeconds = Math.Min(15, backoffSeconds * 2);
                    return;
                }
                if (DateTime.UtcNow < nextAttemptUtc) return;
                try { TryStart(); }
                catch (Exception ex) { Unavailable("Protected proxy check failed: " + ex.GetType().Name + ": " + ex.Message); }
            }
        }

        private void TryStart()
        {
            State = ProxyState.Starting;
            string why = FileTrust.UntrustedWriter(settings.Executable) ?? FileTrust.UntrustedWriter(settings.Config) ??
                FileTrust.UntrustedExecutor(settings.Executable);
            if (why != null) { Unavailable("Protected proxy files are not admin-only: " + why); return; }
            using (var heldImage = new FileStream(settings.Executable, FileMode.Open, FileAccess.Read, FileShare.Read))
            using (var heldConfig = new FileStream(settings.Config, FileMode.Open, FileAccess.Read, FileShare.Read))
            {
                string yaml;
                try { yaml = File.ReadAllText(settings.Config); }
                catch (IOException ex) { Unavailable("Cannot read protected proxy config: " + ex.Message); return; }
                catch (UnauthorizedAccessException ex) { Unavailable("Cannot read protected proxy config: " + ex.Message); return; }
                LintResult lint = ProtectedConfigLint.Check(yaml, settings.Port);
                LintWarnings = lint.Warnings;
                if (lint.Errors.Count > 0) { Unavailable("Protected proxy config rejected: " + string.Join(" ", lint.Errors.ToArray())); return; }

                List<SocketRow> rows = sockets.Snapshot();
                ListenerResult listener = SocketClassifier.CheckListener(rows, settings.Port, settings.Executable, sockets.ImageOf);
                if (listener.Verdict == ListenerVerdict.Foreign) { Unavailable("Protected port is occupied by another program."); return; }
                if (listener.Verdict == ListenerVerdict.Owned) { Unavailable("Another instance of the protected proxy image already listens on the protected port."); return; }
                foreach (Process other in Process.GetProcesses())
                {
                    using (other)
                    {
                        if (other.Id <= 4) continue;
                        string image = sockets.ImageOf(other.Id);
                        if (image != null && string.Equals(image, settings.Executable, StringComparison.OrdinalIgnoreCase))
                        { Unavailable("An instance of the protected proxy image was started outside the service."); return; }
                    }
                }

                // The dedicated proxy is supervised separately from the shared TUN core.
                // Its WFP plan limits egress to configured first hops, including when both cores use the same binary.
                StopProcess();
                runPolicy = Path.Combine(workDir, "dedicated-interlock.json");
                try
                {
                    new FilePolicyStore(runPolicy).Save("{\"mode\":\"off\"}");
                    RestrictedProxy.RecoverCaches(workDir);
                    startedConfigHash = FileTrust.Sha256(settings.Config);
                    job = new KillOnCloseJob(true);
                    process = RestrictedProxy.Start(settings.Executable, heldConfig, workDir, runPolicy, job, out cache);
                    RestartCount++;
                    State = ProxyState.Running;
                    ConfigDrift = false;
                    Detail = "Restricted protected proxy started.";
                }
                catch
                {
                    StopProcess();
                    throw;
                }
            }
        }

        private void CheckDrift()
        {
            try { ConfigDrift = startedConfigHash != null && FileTrust.Sha256(settings.Config) != startedConfigHash; }
            catch (IOException) { ConfigDrift = true; }
            catch (UnauthorizedAccessException) { ConfigDrift = true; }
            Detail = ConfigDrift
                ? "Protected proxy config changed on disk since start. The running process still uses the old config; apply again to reload."
                : "Protected proxy running.";
        }

        private void Unavailable(string why)
        {
            State = ProxyState.Unavailable;
            Detail = why;
            nextAttemptUtc = DateTime.UtcNow.AddSeconds(backoffSeconds);
            backoffSeconds = Math.Min(15, backoffSeconds * 2);
        }

        private void StopProcess()
        {
            // Close the only job handle first. Keep the PID until exit has actually been observed.
            if (job != null) { job.Dispose(); job = null; }
            if (process != null)
            {
                if (!process.WaitForExit(5000))
                    throw new InvalidOperationException("Protected proxy exit unconfirmed.");
                process.Dispose();
                process = null;
            }
            if (cache != null)
            {
                RestrictedProxy.RemoveCache(workDir, cache);
                cache = null;
            }
            if (runPolicy != null)
            {
                File.Delete(runPolicy);
                runPolicy = null;
            }
        }

        public void Dispose()
        {
            lock (gate)
            {
                stopping = true;
                StopProcess();
                if (job != null) { job.Dispose(); job = null; }
                State = ProxyState.Stopped;
            }
        }
    }
}
