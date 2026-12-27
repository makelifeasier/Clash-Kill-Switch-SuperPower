// The dedicated account already owns the token. No passwords, ShellExecute, elevation or broker.
using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Principal;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace MihomoAppGuard
{
    internal static class IsolatedLaunch
    {
        [StructLayout(LayoutKind.Sequential)]
        private struct StartupEx
        {
            public int Size;
            public IntPtr Reserved, Desktop, Title;
            public uint X, Y, Width, Height, Cols, Rows, Fill, Flags;
            public ushort Show, ReservedSize;
            public IntPtr Extra, Input, Output, Error, Attributes;
        }
        [StructLayout(LayoutKind.Sequential)]
        private struct Created { public IntPtr Process, Thread; public int ProcessId, ThreadId; }

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool InitializeProcThreadAttributeList(IntPtr list, int count, int flags, ref IntPtr size);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool UpdateProcThreadAttribute(IntPtr list, int flags, IntPtr key, IntPtr value,
            IntPtr size, IntPtr previous, IntPtr returned);
        [DllImport("kernel32.dll")]
        private static extern void DeleteProcThreadAttributeList(IntPtr list);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool CreateProcessW(string application, StringBuilder command, IntPtr processSecurity,
            IntPtr threadSecurity, bool inherit, uint flags, IntPtr environment, string directory,
            ref StartupEx startup, out Created created);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern uint GetFinalPathNameByHandleW(SafeFileHandle file, StringBuilder path, uint capacity, uint flags);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern bool QueryFullProcessImageNameW(IntPtr process, int flags, StringBuilder path, ref int length);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool IsProcessInJob(IntPtr process, IntPtr job, out bool inside);
        [DllImport("advapi32.dll", SetLastError = true)]
        private static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
        [DllImport("advapi32.dll", SetLastError = true)]
        private static extern bool GetTokenInformation(IntPtr token, int kind, out int value, int capacity, out int length);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern uint ResumeThread(IntPtr thread);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern uint WaitForSingleObject(IntPtr handle, uint timeout);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool GetExitCodeProcess(IntPtr process, out int code);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool TerminateProcess(IntPtr process, uint code);
        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool TerminateJobObject(IntPtr job, uint code);
        [DllImport("kernel32.dll")]
        private static extern bool CloseHandle(IntPtr handle);

        private static void Check(bool ok)
        {
            if (!ok) throw new Win32Exception();
        }

        private static int TokenValue(IntPtr token, int kind)
        {
            int value, length;
            Check(GetTokenInformation(token, kind, out value, sizeof(int), out length));
            if (length != sizeof(int)) throw new InvalidDataException("Unexpected token information.");
            return value;
        }

        private static void VerifyToken(WindowsIdentity id, string expectedSid)
        {
            // A filtered administrator can report IsInRole == false. Reject both halves of a split token.
            if (id.User == null || id.User.Value != expectedSid || id.IsSystem || id.IsAnonymous || id.IsGuest ||
                TokenValue(id.Token, 18 /* TokenElevationType */) != 1 /* Default */ ||
                TokenValue(id.Token, 20 /* TokenElevation */) != 0 ||
                new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator))
                throw new UnauthorizedAccessException("Expected a standard, non-administrator isolation account.");
        }

        private static void VerifyCaller(string expectedSid)
        {
            using (var impersonated = WindowsIdentity.GetCurrent(true))
                if (impersonated != null) throw new UnauthorizedAccessException("Impersonation is unsupported.");
            using (var current = WindowsIdentity.GetCurrent()) VerifyToken(current, expectedSid);
            IsolationPolicy.RequireLocalAccount(expectedSid);
        }

        internal static void ValidateInput(string path, string digest)
        {
            if (string.IsNullOrEmpty(path) || path.Length < 4 || path.Length >= 260 ||
                path[1] != ':' || path[2] != '\\' || path.IndexOf(':', 2) >= 0 ||
                path.IndexOf('/') >= 0 || path.IndexOf('"') >= 0 ||
                !string.Equals(Path.GetExtension(path), ".exe", StringComparison.OrdinalIgnoreCase) ||
                Path.GetFullPath(path) != path || new DriveInfo(path.Substring(0, 3)).DriveType != DriveType.Fixed)
                throw new ArgumentException("Expected a canonical absolute local .exe path.");
            foreach (string component in path.Substring(3).Split('\\'))
                if (component.Length == 0 || component.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0 ||
                    component.EndsWith(".", StringComparison.Ordinal) || component.EndsWith(" ", StringComparison.Ordinal))
                    throw new ArgumentException("Invalid image path component.");
            if (digest == null || digest.Length != 64 || !Array.TrueForAll(digest.ToCharArray(), Uri.IsHexDigit))
                throw new ArgumentException("Expected a SHA-256 digest.");
        }

        private static string FinalPath(FileStream file, uint flags)
        {
            var path = new StringBuilder(1024);
            uint length = GetFinalPathNameByHandleW(file.SafeFileHandle, path, (uint)path.Capacity, flags);
            Check(length != 0);
            if (length >= path.Capacity) throw new IOException("Image path too long.");
            return path.ToString();
        }

        internal static void VerifyImage(FileStream file, string path, string digest)
        {
            ValidateInput(path, digest);
            // FileTrust rejects reparse points at every level, even if the resolved name looks canonical.
            // Also compare the normalized path of the opened handle, not merely its caller-supplied name.
            if (FileTrust.UntrustedWriter(path) != null ||
                !string.Equals(FinalPath(file, 0), @"\\?\" + path, StringComparison.OrdinalIgnoreCase))
                throw new UnauthorizedAccessException("Untrusted or redirected image.");
            file.Position = 0;
            using (var sha = SHA256.Create())
                if (!string.Equals(BitConverter.ToString(sha.ComputeHash(file)).Replace("-", ""), digest,
                    StringComparison.OrdinalIgnoreCase))
                    throw new UnauthorizedAccessException("Isolation image SHA-256 mismatch.");
        }

        // Assign at creation, so even a launcher crash before the first post-create check closes the job.
        // No fallback to a create-then-assign sequence on unsupported systems.
        private static Created CreateSuspended(string path, IntPtr job)
        {
            IntPtr size = IntPtr.Zero;
            InitializeProcThreadAttributeList(IntPtr.Zero, 1, 0, ref size);
            Check(size.ToInt64() > 0 && Marshal.GetLastWin32Error() == 122 /* ERROR_INSUFFICIENT_BUFFER */);
            var startup = new StartupEx { Size = Marshal.SizeOf(typeof(StartupEx)) };
            IntPtr list = Marshal.AllocHGlobal(size);
            IntPtr value = IntPtr.Zero;
            try
            {
                Check(InitializeProcThreadAttributeList(list, 1, 0, ref size));
                startup.Attributes = list;
                value = Marshal.AllocHGlobal(IntPtr.Size);
                Marshal.WriteIntPtr(value, job);
                Check(UpdateProcThreadAttribute(list, 0, new IntPtr(0x2000D) /* PROC_THREAD_ATTRIBUTE_JOB_LIST */,
                    value, new IntPtr(IntPtr.Size), IntPtr.Zero, IntPtr.Zero));
                Created child;
                const uint suspended = 4, extendedStartup = 0x80000;
                Check(CreateProcessW(path, new StringBuilder("\"" + path + "\""), IntPtr.Zero, IntPtr.Zero,
                    false, suspended | extendedStartup, IntPtr.Zero, Path.GetDirectoryName(path), ref startup, out child));
                return child;
            }
            finally
            {
                if (startup.Attributes != IntPtr.Zero) DeleteProcThreadAttributeList(list);
                Marshal.FreeHGlobal(value);
                Marshal.FreeHGlobal(list);
            }
        }

        private static void VerifyChild(Created child, IntPtr job, string expectedSid, FileStream file)
        {
            bool inside;
            Check(IsProcessInJob(child.Process, job, out inside));
            if (!inside) throw new UnauthorizedAccessException("Child outside isolation job.");
            IntPtr token;
            Check(OpenProcessToken(child.Process, 10 /* TOKEN_QUERY | TOKEN_DUPLICATE */, out token));
            try
            {
                using (var identity = new WindowsIdentity(token)) VerifyToken(identity, expectedSid);
            }
            finally { CloseHandle(token); }

            // Compare native device paths to avoid DOS drive aliases during process creation.
            var image = new StringBuilder(1024);
            int length = image.Capacity;
            Check(QueryFullProcessImageNameW(child.Process, 1 /* PROCESS_NAME_NATIVE */, image, ref length));
            if (!string.Equals(image.ToString(), FinalPath(file, 2 /* VOLUME_NAME_NT */), StringComparison.OrdinalIgnoreCase))
                throw new UnauthorizedAccessException("Unexpected child image.");
        }

        internal static int Run(string expectedSid, string executable, string sha256, Func<bool> authorize)
        {
            if (authorize == null) throw new ArgumentNullException("authorize");
            VerifyCaller(expectedSid);
            ValidateInput(executable, sha256);
            string reason = FileTrust.UntrustedWriter(executable);
            if (reason != null) throw new UnauthorizedAccessException(reason);
            using (var file = new FileStream(executable, FileMode.Open, FileAccess.Read, FileShare.Read))
            using (var job = new KillOnCloseJob())
            {
                VerifyImage(file, executable, sha256);
                if (!authorize()) throw new UnauthorizedAccessException("Isolation launch denied.");
                Created child = CreateSuspended(executable, job.Handle);
                bool exited = false;
                try
                {
                    VerifyCaller(expectedSid);
                    VerifyChild(child, job.Handle, expectedSid, file);
                    VerifyImage(file, executable, sha256);
                    if (!authorize()) throw new UnauthorizedAccessException("Isolation authorization revoked.");
                    uint previous = ResumeThread(child.Thread);
                    Check(previous != uint.MaxValue);
                    if (previous != 1) throw new InvalidOperationException("Unexpected suspension count.");
                    Check(WaitForSingleObject(child.Process, uint.MaxValue) == 0);
                    exited = true;
                    int code;
                    Check(GetExitCodeProcess(child.Process, out code));
                    return code;
                }
                finally
                {
                    if (!exited) TerminateProcess(child.Process, 1);
                    TerminateJobObject(job.Handle, 1); // Also stop descendants when the root exits normally.
                    CloseHandle(child.Thread);
                    CloseHandle(child.Process);
                }
            }
        }
    }
}
