// Runs as a normal user. Does not use WFP, real credentials, or a machine service.
using System;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Security.Principal;
using System.Text;
using System.Threading;
using System.ComponentModel;

namespace MihomoAppGuard.Tests
{
    internal static class RestrictedProxyProbe
    {
        static void Require(bool ok, string name) { if(!ok) throw new Exception(name); }
        static int FreePort()
        {
            var l=new TcpListener(IPAddress.Loopback,0);
            l.Start();
            try { return ((IPEndPoint)l.LocalEndpoint).Port; } finally { l.Stop(); }
        }
        static void Launch(string image,string root,string kind)
        {
            var policy=Path.Combine(root,"marker.json");
            string cfg=Path.Combine(root,"fixture.txt");
            string cache=null;
            int port=FreePort();
            File.WriteAllText(policy,kind=="core" ? "{\"mode\":\"off\"}" : "marker");
            File.WriteAllText(cfg,kind=="core" ? "mixed-port: "+port+"\nallow-lan: false\nmode: rule\nrules:\n  - MATCH,REJECT\n" : "fixture");
            Process proc=null;
            try
            {
                using(var job=new KillOnCloseJob(true))
                using(var input=File.OpenRead(cfg))
                {
                    if (kind=="refuse") job.Dispose();
                    try { proc=RestrictedProxy.Start(image,input,root,policy,job,out cache); }
                    catch(ObjectDisposedException)
                    {
                        if (kind!="refuse") throw;
                        Require(!File.Exists(Path.Combine(cache,"ready")),"child ran without job");
                        Console.WriteLine("PASS unavailable job prevents launch");
                        return;
                    }
                    Require(kind!="refuse","unexpected launch");

                    bool ready=false;
                    for (int i=0; i<160 && !proc.HasExited; i++)
                    {
                        if (kind=="core")
                        {
                            try
                            {
                                using(var tcp=new TcpClient())
                                {
                                    tcp.Connect(IPAddress.Loopback,port);
                                    tcp.ReceiveTimeout=2000;
                                    var stream=tcp.GetStream();
                                    stream.Write(new byte[]{5,1,0},0,3);
                                    ready=stream.ReadByte()==5 && stream.ReadByte()==0;
                                }
                            }
                            catch(SocketException) {}
                        }
                        else ready=File.Exists(Path.Combine(cache,"ready"));
                        if (ready) break;
                        Thread.Sleep(35);
                    }
                    if (!ready) throw new Exception("probe not ready "+kind+" exit "+(proc.HasExited ? proc.ExitCode.ToString() : "pending"));
                    if (kind=="host") { Console.WriteLine(proc.Id); Console.Out.Flush(); Thread.Sleep(30000); return; }
                    if (kind=="crash") proc.Kill();
                }
                Require(proc.WaitForExit(5000),"job did not stop proxy");
                Console.WriteLine("PASS "+kind+" restricted process and verified exit");
            }
            finally
            {
                if(proc!=null)proc.Dispose();
                RestrictedProxy.RemoveCache(root,cache);
                Require(cache==null || !Directory.Exists(cache),"cache cleanup");
            }
        }
        internal static int Main(string[] args)
        {
            try
            {
                string image=typeof(RestrictedProxyProbe).Assembly.Location;
                if (args[0]=="--host") { Launch(args[2],args[1],"host"); return 1; }
                string fixture=args[1];
                string root=Path.Combine(args[0],"proxy-"+Guid.NewGuid().ToString("N"));
                Directory.CreateDirectory(root);
                foreach(string name in new[]{"protected.exe","app-policy.json"})File.WriteAllText(Path.Combine(root,name),"fixed");
                Environment.SetEnvironmentVariable("RC1_PRIVATE","must-not-be-inherited");
                Launch(fixture,root,"refuse");
                if(args.Length>2)Launch(args[2],root,"core");
                Launch(fixture,root,"normal");
                Launch(fixture,root,"crash");
                using(var parent=Process.Start(new ProcessStartInfo { FileName=image,Arguments="--host \""+root+"\" \""+fixture+"\"",
                    UseShellExecute=false,CreateNoWindow=true,RedirectStandardOutput=true }))
                {
                    int pid=int.Parse(parent.StandardOutput.ReadLine());
                    using(var child=Process.GetProcessById(pid))
                    {
                        Require(!child.HasExited,"child exited early");
                        parent.Kill();
                        Require(parent.WaitForExit(5000) && child.WaitForExit(5000),"proxy survived host");
                    }
                    RestrictedProxy.RecoverCaches(root);
                    Require(Directory.GetFileSystemEntries(root,"cache-*").Length==0,"orphaned grants");
                    Console.WriteLine("PASS host crash terminates child and cleanup succeeds");
                }
                return 0;
            }
            catch(Win32Exception e) { Console.Error.WriteLine(e.Message+" (Win32 "+e.NativeErrorCode+")");return 1; }
            catch(Exception e) { Console.Error.WriteLine(e.ToString());return 1; }
        }
    }
}
