// Dedicated application proxy only. No changes to the shared TUN process.
// A missing user session or a failed token, job or file check is an offline state.
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace MihomoAppGuard
{
    internal static class RestrictedProxy
    {
        private const uint DisablePrivileges = 1, WriteRestricted = 8, DenyOnly = 16;
        private const int TokenUser = 1, TokenGroups = 2, TokenPrivileges = 3,
            TokenRestrictedSids = 11, TokenSession = 12, TokenIntegrity = 25;
        private const int JobList = 0x2000D, HandleList = 0x20002;
        private const uint Suspended = 4, UnicodeEnvironment = 0x400,
            ExtendedStartup = 0x80000, Detached = 0x00000008;
        [StructLayout(LayoutKind.Sequential)]
        private struct SidAttr { public IntPtr Sid; public uint Attributes; }
        [StructLayout(LayoutKind.Sequential)]
        private struct Startup
        {
            public int Size;
            public IntPtr Reserved, Desktop, Title;
            public uint X,Y,Width,Height,Cols,Rows,Fill,Flags;
            public ushort Show, ReservedSize;
            public IntPtr Extra, Input, Output, Error, Attributes;
        }
        [StructLayout(LayoutKind.Sequential)]
        private struct Created { public IntPtr Process, Thread; public int Id, ThreadId; }
        [StructLayout(LayoutKind.Sequential)]
        private struct Security { public int Length; public IntPtr Descriptor; public int Inherit; }

        [DllImport("kernel32.dll")] private static extern IntPtr GetCurrentProcess();
        [DllImport("kernel32.dll")] private static extern uint WTSGetActiveConsoleSessionId();
        [DllImport("wtsapi32.dll", SetLastError=true)] private static extern bool WTSQueryUserToken(uint session, out IntPtr token);
        [DllImport("advapi32.dll", SetLastError=true)] private static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
        [DllImport("advapi32.dll", SetLastError=true)] private static extern bool CreateRestrictedToken(
            IntPtr existing, uint flags, int disabledCount, [In] SidAttr[] disabled, int deletedCount, IntPtr deleted,
            int restrictedCount, [In] SidAttr[] restricted, out IntPtr token);
        [DllImport("advapi32.dll", SetLastError=true)] private static extern bool GetTokenInformation(IntPtr token, int kind, IntPtr data, int size, out int length);
        [DllImport("advapi32.dll", SetLastError=true)] private static extern bool SetTokenInformation(IntPtr token, int kind, IntPtr data, int size);
        [DllImport("advapi32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        private static extern bool LookupPrivilegeValue(string system, string name, out long luid);
        [DllImport("kernel32.dll", SetLastError=true)] private static extern bool InitializeProcThreadAttributeList(IntPtr list, int count, int flags, ref IntPtr size);
        [DllImport("kernel32.dll", SetLastError=true)] private static extern bool UpdateProcThreadAttribute(IntPtr list, int flags, IntPtr key,
            IntPtr value, IntPtr length, IntPtr previous, IntPtr returned);
        [DllImport("kernel32.dll")] private static extern void DeleteProcThreadAttributeList(IntPtr list);
        [DllImport("kernel32.dll", SetLastError=true)] private static extern bool DuplicateHandle(IntPtr src, IntPtr h, IntPtr dest, out IntPtr copy, uint access, bool inherit, uint options);
        [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)] private static extern SafeFileHandle CreateFile(
            string name, uint access, int share, IntPtr attributes, int mode, int flags, IntPtr template);
        [DllImport("advapi32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
        private static extern bool CreateProcessAsUserW(IntPtr token, string application, StringBuilder command,
            ref Security processSecurity, ref Security threadSecurity, bool inherit, uint flags, IntPtr environment,
            string directory, ref Startup startup, out Created process);
        [DllImport("kernel32.dll", SetLastError=true)] private static extern bool IsProcessInJob(IntPtr process, IntPtr job, out bool member);
        [DllImport("kernel32.dll", SetLastError=true)] private static extern uint ResumeThread(IntPtr thread);
        [DllImport("kernel32.dll", SetLastError=true)] private static extern bool TerminateProcess(IntPtr process, uint exitCode);
        [DllImport("kernel32.dll", SetLastError=true)] private static extern uint WaitForSingleObject(IntPtr handle, uint millis);
        [DllImport("kernel32.dll")] private static extern bool CloseHandle(IntPtr handle);

        private static void Check(bool ok, string operation)
        {
            if (!ok) throw new Win32Exception(Marshal.GetLastWin32Error(), "Restricted proxy: " + operation + " failed.");
        }

        // Per-launch unmanaged buffers, never retained by the service after CreateProcess.
        private sealed class Buffers : IDisposable
        {
            private readonly List<IntPtr> allocated = new List<IntPtr>();
            internal IntPtr Alloc(int length)
            {
                IntPtr p = Marshal.AllocHGlobal(length);
                allocated.Add(p);
                return p;
            }
            internal IntPtr Copy(byte[] value)
            {
                IntPtr ptr = Alloc(value.Length);
                Marshal.Copy(value,0,ptr,value.Length);
                return ptr;
            }
            internal SidAttr Sid(string sid)
            {
                var id = new SecurityIdentifier(sid);
                var bytes = new byte[id.BinaryLength];
                id.GetBinaryForm(bytes,0);
                return new SidAttr { Sid = Copy(bytes) };
            }
            internal IntPtr Info(IntPtr token, int kind)
            {
                int length;
                GetTokenInformation(token,kind,IntPtr.Zero,0,out length);
                if (length < 4 || length > 1048576) throw new InvalidOperationException("Missing token information.");
                IntPtr ptr = Alloc(length);
                Check(GetTokenInformation(token,kind,ptr,length,out length),"read token");
                return ptr;
            }
            internal string Identity(IntPtr token) { return new SecurityIdentifier(Marshal.ReadIntPtr(Info(token,TokenUser))).Value; }
            internal int Integrity(IntPtr token)
            {
                var id = new SecurityIdentifier(Marshal.ReadIntPtr(Info(token,TokenIntegrity)));
                if (!id.Value.StartsWith("S-1-16-",StringComparison.Ordinal)) throw new InvalidOperationException("Missing integrity level.");
                return int.Parse(id.Value.Substring(7), System.Globalization.CultureInfo.InvariantCulture);
            }
            internal IEnumerable<SidAttr> Groups(IntPtr token, int kind)
            {
                IntPtr ptr = Info(token,kind);
                int count = Marshal.ReadInt32(ptr);
                for (int i=0; i<count; i++)
                    yield return (SidAttr)Marshal.PtrToStructure(IntPtr.Add(ptr, IntPtr.Size+i*Marshal.SizeOf(typeof(SidAttr))),typeof(SidAttr));
            }
            public void Dispose() { foreach(IntPtr p in allocated) Marshal.FreeHGlobal(p); }
        }

        private static IntPtr UserToken(bool system)
        {
            IntPtr token;
            if (system)
            {
                uint id = WTSGetActiveConsoleSessionId();
                if (id == 0 || id == UInt32.MaxValue) throw new InvalidOperationException("No active console user. Protected applications remain isolated.");
                Check(WTSQueryUserToken(id,out token),"acquire console user");
            }
            else Check(OpenProcessToken(GetCurrentProcess(),0x000B,out token),"open user token");
            return token;
        }

        private static void Validate(Buffers b, IntPtr token, string expected, string marker)
        {
            if (b.Identity(token) != expected || b.Integrity(token)>8192) throw new InvalidOperationException("Unexpected proxy identity.");
            foreach(var group in b.Groups(token,TokenGroups))
            {
                string sid = new SecurityIdentifier(group.Sid).Value;
                if ((sid=="S-1-5-32-544" || sid=="S-1-5-18") && (group.Attributes & DenyOnly)==0)
                    throw new InvalidOperationException("Privileged proxy group.");
            }
            bool found=false;
            foreach(var group in b.Groups(token,TokenRestrictedSids))
                if (new SecurityIdentifier(group.Sid).Value==marker) found=true;
            if (!found) throw new InvalidOperationException("Proxy write restriction missing.");
            long traverse;
            Check(LookupPrivilegeValue(null,"SeChangeNotifyPrivilege",out traverse),"resolve traversal privilege");
            IntPtr privs=b.Info(token,TokenPrivileges);
            for (int i=0; i<Marshal.ReadInt32(privs); i++)
                if (Marshal.ReadInt64(privs,4+i*12)!=traverse) throw new InvalidOperationException("Unexpected proxy privilege.");
        }

        private static IntPtr Restrict(Buffers b, IntPtr source, string marker, bool system)
        {
            IntPtr token;
            var disable=new[] { b.Sid("S-1-5-32-544"), b.Sid("S-1-5-32-551"), b.Sid("S-1-5-32-547") };
            Check(CreateRestrictedToken(source, DisablePrivileges | WriteRestricted, disable.Length,disable,0,IntPtr.Zero,
                1,new[] { b.Sid(marker) },out token),"restrict user token");
            try
            {
                if (system)
                {
                    // The only inherited handles are a read-only config and NUL. Windows
                    // requires the child to be in the service's session for inheritance.
                    IntPtr session=b.Alloc(4);
                    using(var current=Process.GetCurrentProcess()) Marshal.WriteInt32(session,current.SessionId);
                    Check(SetTokenInformation(token,TokenSession,session,4),"set service session");
                }
                if (b.Integrity(token)>8192)
                {
                    SidAttr medium=b.Sid("S-1-16-8192");
                    medium.Attributes=0x20;
                    int size=Marshal.SizeOf(typeof(SidAttr));
                    IntPtr label=b.Alloc(size);
                    Marshal.StructureToPtr(medium,label,false);
                    Check(SetTokenInformation(token,TokenIntegrity,label,size),"set medium integrity");
                }
                return token;
            }
            catch { CloseHandle(token); throw; }
        }

        private static string NewMarker()
        {
            byte[] bytes=Guid.NewGuid().ToByteArray();
            return String.Format(System.Globalization.CultureInfo.InvariantCulture,
                "S-1-5-21-{0}-{1}-{2}-{3}",BitConverter.ToUInt32(bytes,0),BitConverter.ToUInt32(bytes,4),
                BitConverter.ToUInt32(bytes,8),BitConverter.ToUInt32(bytes,12));
        }
        private static SecurityIdentifier LogonSid(Buffers b, IntPtr token)
        {
            foreach(var g in b.Groups(token,TokenGroups))
                if ((g.Attributes & 0xC0000000u)==0xC0000000u) return new SecurityIdentifier(g.Sid);
            throw new InvalidOperationException("Missing logon identity.");
        }
        private static void GrantCache(DirectorySecurity acl, SecurityIdentifier id, FileSystemRights rights)
        {
            acl.AddAccessRule(new FileSystemAccessRule(id,rights,InheritanceFlags.ContainerInherit|InheritanceFlags.ObjectInherit,
                PropagationFlags.None,AccessControlType.Allow));
        }
        private static string NewCache(string work, SecurityIdentifier logon, string marker)
        {
            string path=Path.Combine(work,"cache-"+Guid.NewGuid().ToString("N"));
            var acl=new DirectorySecurity();
            acl.SetAccessRuleProtection(true,false);
            GrantCache(acl,new SecurityIdentifier(WellKnownSidType.LocalSystemSid,null),FileSystemRights.FullControl);
            GrantCache(acl,new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid,null),FileSystemRights.FullControl);
            // A normal token check and the independent restricting SID check must BOTH allow writes.
            // Neither identity gets DELETE/WRITE_DAC on the directory itself.
            foreach(var id in new[] {logon,new SecurityIdentifier(marker)})
            {
                // Create regular files, never child directories or executable images.
                acl.AddAccessRule(new FileSystemAccessRule(id,FileSystemRights.ReadAndExecute|FileSystemRights.CreateFiles,AccessControlType.Allow));
                acl.AddAccessRule(new FileSystemAccessRule(id,FileSystemRights.Read|FileSystemRights.Write,
                    InheritanceFlags.ObjectInherit,PropagationFlags.InheritOnly,AccessControlType.Allow));
                acl.AddAccessRule(new FileSystemAccessRule(id,FileSystemRights.Delete,InheritanceFlags.ObjectInherit,
                    PropagationFlags.InheritOnly,AccessControlType.Allow));
            }
            if (Directory.Exists(path) || File.Exists(path)) throw new IOException("Proxy cache collision.");
            // The sidecar lives in the admin-owned parent, never in the writable cache.
            using (File.Open(path+".owned",FileMode.CreateNew,FileAccess.Write,FileShare.None)) {}
            Directory.CreateDirectory(path,acl);
            if ((File.GetAttributes(path) & FileAttributes.ReparsePoint)!=0) throw new IOException("Proxy cache redirected.");
            return path;
        }

        internal static void RecoverCaches(string work)
        {
            if ((File.GetAttributes(work)&FileAttributes.ReparsePoint)!=0) throw new IOException("Invalid cache parent.");
            foreach (string receipt in Directory.GetFiles(work,"cache-*.owned"))
            {
                if (!System.Text.RegularExpressions.Regex.IsMatch(Path.GetFileName(receipt),@"\Acache-[0-9a-f]{32}\.owned\z")) continue;
                if ((File.GetAttributes(receipt)&FileAttributes.ReparsePoint)!=0 || new FileInfo(receipt).Length!=0)
                    throw new IOException("Invalid cache receipt.");
                RemoveCache(work,receipt.Substring(0,receipt.Length-6));
            }
        }

        internal static void RemoveCache(string work, string path)
        {
            if (path==null) return;
            if (!String.Equals(Path.GetDirectoryName(path),work,StringComparison.OrdinalIgnoreCase) ||
                !System.Text.RegularExpressions.Regex.IsMatch(Path.GetFileName(path),@"\Acache-[0-9a-f]{32}\z"))
                throw new IOException("Invalid cache path.");
            if (!File.Exists(path+".owned")) throw new IOException("Unowned proxy cache.");
            if (!Directory.Exists(path)) { File.Delete(path+".owned"); return; }
            if ((File.GetAttributes(path)&FileAttributes.ReparsePoint)!=0) throw new IOException("Proxy cache redirected.");
            // A child may have created files. Never recurse into its directories, links or mount points.
            // Revoke the logon grant before processing any entries after a crash.
            using(var identity=WindowsIdentity.GetCurrent())
            {
                var acl=new DirectorySecurity();
                acl.SetAccessRuleProtection(true,false);
                GrantCache(acl,new SecurityIdentifier(WellKnownSidType.LocalSystemSid,null),FileSystemRights.FullControl);
                GrantCache(acl,new SecurityIdentifier(WellKnownSidType.BuiltinAdministratorsSid,null),FileSystemRights.FullControl);
                if (!identity.IsSystem && !new WindowsPrincipal(identity).IsInRole(WindowsBuiltInRole.Administrator))
                    GrantCache(acl,identity.User,FileSystemRights.FullControl);
                Directory.SetAccessControl(path,acl);
            }
            foreach (var item in Directory.GetFileSystemEntries(path))
            {
                if ((File.GetAttributes(item)&(FileAttributes.ReparsePoint|FileAttributes.Directory))!=0)
                    throw new IOException("Unexpected object in private proxy cache.");
                File.Delete(item);
            }
            Directory.Delete(path,false);
            File.Delete(path+".owned");
        }

        private static void Attribute(Buffers b, IntPtr list, int key, params IntPtr[] values)
        {
            int length=values.Length*IntPtr.Size;
            IntPtr ptr=b.Alloc(length);
            Marshal.Copy(values,0,ptr,values.Length);
            Check(UpdateProcThreadAttribute(list,0,new IntPtr(key),ptr,new IntPtr(length),IntPtr.Zero,IntPtr.Zero),"set launch attribute");
        }
        private static IntPtr Inherit(SafeFileHandle file)
        {
            IntPtr h;
            Check(DuplicateHandle(GetCurrentProcess(),file.DangerousGetHandle(),GetCurrentProcess(),out h,0,true,2),"prepare standard handle");
            GC.KeepAlive(file);
            return h;
        }

        private static Security ObjectSecurity(Buffers b, WindowsIdentity host)
        {
            // The user token must not give other desktop processes access to the inherited configuration.
            var security=new Security { Length=Marshal.SizeOf(typeof(Security)) };
            if(host.IsSystem || new WindowsPrincipal(host).IsInRole(WindowsBuiltInRole.Administrator))
            {
                var acl=new RawSecurityDescriptor((host.IsSystem ? "O:SY" : "O:BA")+"D:P(A;;GA;;;SY)(A;;GA;;;BA)");
                var bytes=new byte[acl.BinaryLength];
                acl.GetBinaryForm(bytes,0);
                security.Descriptor=b.Copy(bytes);
            }
            return security;
        }

        private static IntPtr EnvironmentBlock(Buffers b, string cache, string policy)
        {
            string system=Environment.GetFolderPath(Environment.SpecialFolder.Windows);
            var entries=new SortedDictionary<string,string>(StringComparer.OrdinalIgnoreCase);
            entries["SystemRoot"]=entries["windir"]=system;
            entries["PATH"]=Environment.SystemDirectory;
            entries["TEMP"]=entries["TMP"]=entries["USERPROFILE"]=cache;
            entries["MIHOMO_KILLSWITCH_INTERLOCK_POLICY"]=policy;
            var data=new StringBuilder();
            foreach(var kv in entries) data.Append(kv.Key).Append('=').Append(kv.Value).Append('\0');
            return b.Copy(Encoding.Unicode.GetBytes(data.Append('\0').ToString()));
        }

        internal static Process Start(string image, FileStream config, string work, string policy, KillOnCloseJob job,
            out string cache)
        {
            cache=null;
            if (!Path.IsPathRooted(image) || image.IndexOf('"')>=0 || work.IndexOf('"')>=0 ||
                config.CanWrite || !config.CanRead || config.Length==0 || config.Position!=0)
                throw new InvalidOperationException("Invalid proxy launch inputs.");
            using(var host=WindowsIdentity.GetCurrent())
            using(var b=new Buffers())
            using(var nul=CreateFile("NUL",0x40000000,3,IntPtr.Zero,3,0,IntPtr.Zero))
            {
                Check(!nul.IsInvalid,"open output sink");
                IntPtr original=IntPtr.Zero, token=IntPtr.Zero, childToken=IntPtr.Zero, list=IntPtr.Zero;
                IntPtr input=IntPtr.Zero, output=IntPtr.Zero;
                var child=new Created();
                bool initialized=false, success=false;
                Process managed=null;
                try
                {
                    original=UserToken(host.IsSystem);
                    string user=b.Identity(original);
                    if (!user.StartsWith("S-1-5-21-",StringComparison.Ordinal) && !user.StartsWith("S-1-12-1-",StringComparison.Ordinal))
                        throw new InvalidOperationException("A non-service user identity is required.");
                    string marker=NewMarker();
                    token=Restrict(b,original,marker,host.IsSystem);
                    Validate(b,token,user,marker);
                    var logon=LogonSid(b,token);
                    var read=File.GetAccessControl(policy);
                    // Only the non-secret, mode-off marker. Never grant access to the actual YAML or proxy EXE.
                    read.SetAccessRuleProtection(true,true);
                    read.AddAccessRule(new FileSystemAccessRule(logon,FileSystemRights.Read,AccessControlType.Allow));
                    File.SetAccessControl(policy,read);
                    cache=NewCache(work,logon,marker);
                    input=Inherit(config.SafeFileHandle);
                    output=Inherit(nul);
                    IntPtr size=IntPtr.Zero;
                    InitializeProcThreadAttributeList(IntPtr.Zero,2,0,ref size);
                    if (size.ToInt64()<=0 || size.ToInt64()>65536) throw new InvalidOperationException("Invalid process attributes.");
                    list=b.Alloc(size.ToInt32());
                    Check(InitializeProcThreadAttributeList(list,2,0,ref size),"initialize process attributes");
                    initialized=true;
                    Attribute(b,list,JobList,job.Handle);
                    Attribute(b,list,HandleList,input,output);
                    var startup=new Startup { Size=Marshal.SizeOf(typeof(Startup)), Flags=0x100, Input=input,
                        Output=output, Error=output, Attributes=list };
                    // DETACHED_PROCESS avoids creating an interactive console for the restricted token.
                    var processSecurity=ObjectSecurity(b,host);
                    var threadSecurity=processSecurity;
                    var command=new StringBuilder("\""+image+"\" -d \""+cache+"\" -f -");
                    var environment=EnvironmentBlock(b,cache,policy);
                    Check(CreateProcessAsUserW(token,image,command,ref processSecurity,ref threadSecurity,true,
                        Suspended|ExtendedStartup|UnicodeEnvironment|Detached,environment,Environment.SystemDirectory,ref startup,out child),
                        "create suspended proxy in job");
                    bool member;
                    Check(IsProcessInJob(child.Process,job.Handle,out member),"verify job");
                    if (!member) throw new InvalidOperationException("Proxy supervision missing.");
                    Check(OpenProcessToken(child.Process,8,out childToken),"read child identity");
                    Validate(b,childToken,user,marker);
                    managed=Process.GetProcessById(child.Id);
                    if (managed.Handle==IntPtr.Zero || managed.HasExited)
                        throw new InvalidOperationException("Suspended proxy exited.");
                    if (ResumeThread(child.Thread)!=1) throw new InvalidOperationException("Proxy did not resume normally.");
                    success=true;
                    return managed;
                }
                finally
                {
                    if (!success && child.Process!=IntPtr.Zero)
                    {
                        TerminateProcess(child.Process,1);
                        job.Dispose();
                        WaitForSingleObject(child.Process,5000);
                    }
                    if (!success && managed!=null) managed.Dispose();
                    if (initialized) DeleteProcThreadAttributeList(list);
                    foreach(var h in new[] { childToken,child.Thread,child.Process,input,output,token,original })
                        if (h!=IntPtr.Zero) CloseHandle(h);
                }
            }
        }
    }
}
