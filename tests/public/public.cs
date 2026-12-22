using System;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.IO;
using System.Net.Security;
using System.Threading;
using System.Diagnostics;
using System.Security.Authentication;
using System.Security.Cryptography.X509Certificates;
public sealed class PublicTrial : IDisposable {
 public static IPAddress Ip(bool v){return IPAddress.Parse(v?"fd24:7::254":"192.168.247.254");}
 static IPAddress Here(bool v){return IPAddress.Parse(v?"fd24:7::4":"192.168.247.4");}
 public static string Real(string path){
  bool v=path=="v6",core=path=="core";
  string reason="";
  try{using(var tcp=new TcpClient(v?AddressFamily.InterNetworkV6:AddressFamily.InterNetwork)){
   if(!core)tcp.Client.Bind(new IPEndPoint(Here(v),0));
   tcp.ReceiveTimeout=12000;tcp.SendTimeout=10000;
   var done=tcp.BeginConnect(core?IPAddress.Loopback:Ip(v),core?7897:443,null,null);
   if(!done.AsyncWaitHandle.WaitOne(2200))return "connect-timeout";tcp.EndConnect(done);
   var s=tcp.GetStream();
   if(core){
    var b=Encoding.ASCII.GetBytes("CONNECT www.cloudflare.com:443 HTTP/1.1\r\nHost: www.cloudflare.com:443\r\n\r\n");
    s.Write(b,0,b.Length);
    string h="";while(!h.EndsWith("\r\n\r\n")&&h.Length<1024){int ch=s.ReadByte();if(ch<0)return "eof";h+=(char)ch;}
    if(!h.Contains(" 200 "))return "proxy-rejected";
   }
   using(var l=new SslStream(s,false,delegate(object o,X509Certificate cert,X509Chain chain,SslPolicyErrors err){
     reason=err.ToString();if(chain!=null)foreach(var a in chain.ChainStatus)reason+="."+a.Status;
     return err==SslPolicyErrors.None;
   })){
    l.AuthenticateAsClient("www.cloudflare.com");
    var b=Encoding.ASCII.GetBytes("GET /cdn-cgi/trace HTTP/1.1\r\nHost: www.cloudflare.com\r\nConnection: close\r\n\r\n");
    l.Write(b,0,b.Length);
    using(var r=new StreamReader(l)){var status=r.ReadLine(); if(status==null||!status.Contains(" 200 "))return "http";string a;while((a=r.ReadLine())!=null)if(a=="h=www.cloudflare.com")return "HTTPS200";return "invalid-trace";}
   }
  }}catch(Exception e){Exception x=e.GetBaseException();return reason+"-"+(x is SocketException?((SocketException)x).SocketErrorCode.ToString():x.GetType().Name);}
 }
 public static string Probe(bool v,bool udp,string tag){
  try{
   if(udp)using(var u=new UdpClient(new IPEndPoint(Here(v),0))){
    var peer=new IPEndPoint(Ip(v),3478);u.Client.ReceiveTimeout=650;byte[] data=Encoding.ASCII.GetBytes("CK"+tag);
    u.Connect(peer);u.Send(data,data.Length);return Encoding.ASCII.GetString(u.Receive(ref peer))=="CK"+tag?"hit":"unknown";
   }
   using(var c=new TcpClient(new IPEndPoint(Here(v),0))){
    c.ReceiveTimeout=900;c.SendTimeout=900;
    var a=c.BeginConnect(Ip(v),8010,null,null);if(!a.AsyncWaitHandle.WaitOne(1100))return "connect-timeout";c.EndConnect(a);
    var s=c.GetStream();var message=Encoding.ASCII.GetBytes("CK"+tag+"\n");s.Write(message,0,message.Length);
    return new StreamReader(s).ReadLine()=="CK"+tag?"hit":"unknown";
   }
  }catch(Exception e){var a=e.GetBaseException() as SocketException;return a==null?e.GetType().Name:a.SocketErrorCode.ToString();}
 }
 public class StreamCheck : IDisposable {
  public volatile bool closed=false;
  public volatile string phase="base";
  // One timestamp per sequence until the first permanently armed sample.
  readonly System.Collections.Generic.List<long> prefix=new System.Collections.Generic.List<long>();
  public string PrefixTicks { get { return string.Join(",",prefix); } }
  int hits; int sends; Thread thread;
  public int ArmedAttempts {get; private set;}
  public int Hits{get{return hits;}} public int Sends{get{return sends;}}
  TcpClient c; UdpClient u; public volatile string error="";
  public StreamCheck(bool v, bool udp){
   string id=(v?"6":"4")+(udp?"U":"T");
   thread=new Thread(delegate(){
    try{
     IPEndPoint endpoint=new IPEndPoint(Ip(v),udp?3478:8010);
     if(udp){u=new UdpClient(new IPEndPoint(Here(v),0));u.Connect(endpoint);u.Client.ReceiveTimeout=180;}
     else{c=new TcpClient(new IPEndPoint(Here(v),0));c.NoDelay=true;c.ReceiveTimeout=700;c.SendTimeout=700;c.Connect(endpoint);}
     StreamReader reader=udp?null:new StreamReader(c.GetStream());
     while(!closed){
      var current=phase;var s="CK"+id+current+"-"+(++sends);byte[] b=Encoding.ASCII.GetBytes(udp?s:s+"\n");
      try{
       if(current!="armed")prefix.Add(Stopwatch.GetTimestamp());else ArmedAttempts++;
       string ack;
       if(udp){u.Send(b,b.Length);ack=Encoding.ASCII.GetString(u.Receive(ref endpoint));}
       else{c.GetStream().Write(b,0,b.Length);ack=reader.ReadLine();if(ack==null)break;}
       if(ack==s&&current=="armed")Interlocked.Increment(ref hits);
      }catch(SocketException e){error=e.SocketErrorCode.ToString();if(!udp)break;}
      Thread.Sleep(current=="armed"?80:35);
     }
    }catch(Exception e){error=e.GetBaseException().GetType().Name;}
   });thread.IsBackground=true;thread.Start();
  }
  public void Dispose(){closed=true;if(c!=null)c.Close();if(u!=null)u.Close();if(!thread.Join(1800))throw new TimeoutException("flow");}
 }

 // Stage-specific ports isolate fresh attempts from already established
 // flows. Capture is on the other VM, independent of these counters.
 public sealed class Pulse : IDisposable {
  readonly Thread[] workers = new Thread[4];
  readonly int destination;
  // One writer per lane. Read only after the workers have stopped.
  readonly StringBuilder[] attempts;
  public string Attempts(int lane){return attempts[lane].ToString();}
  public readonly int[] Counts = new int[4];
  // Each worker owns one lane. Read maximum gaps only after Dispose joins all workers.
  public readonly long[] MaxGapMs = new long[4];
  readonly Stopwatch elapsed = Stopwatch.StartNew();
  public readonly int[] Offline = new int[4];
  public readonly int[] Failures = new int[4];
  // Preserve the first error on each lane. Do not log endpoints or exception messages.
  public readonly string[] FirstFailure = new string[4];
  void Failed(int lane, bool bound, Exception error){
   if(Failures[lane]++ != 0) return;
   var socket=error as SocketException;
   FirstFailure[lane]=(bound?"send/":"open/")+(socket==null?error.GetType().Name:socket.SocketErrorCode.ToString());
  }
  volatile bool stop;
  public Pulse(int phase){
   if(phase < 1 || phase > 70)throw new ArgumentOutOfRangeException("phase");
   destination=8100+phase;
   if(phase==40 || phase==5) attempts=new[]{new StringBuilder(),new StringBuilder(),new StringBuilder(),new StringBuilder()};
   for(int i=0;i<4;i++){
    int lane=i;
    workers[i]=new Thread(delegate(){Loop(lane);}){IsBackground=true};
    if(phase==20) workers[i].Priority=ThreadPriority.AboveNormal;
    workers[i].Start();
   }
  }
  // A frame contains family, protocol and source port, not the message sequence.
  // For timed lanes never send from a port already used by this lane. Keep
  // duplicate bindings until a different port is allocated, then release them.
  static Socket OpenBound(IPEndPoint src, bool udp, System.Collections.Generic.HashSet<int> used){
   System.Collections.Generic.List<Socket> duplicates=null;
   try{
    for(int retry=0;retry<32;retry++){
     var s=new Socket(src.AddressFamily,udp?SocketType.Dgram:SocketType.Stream,udp?ProtocolType.Udp:ProtocolType.Tcp);
     try{
      s.Bind(src);
      if(used==null || used.Add(((IPEndPoint)s.LocalEndPoint).Port))return s;
      if(duplicates==null)duplicates=new System.Collections.Generic.List<Socket>();
      duplicates.Add(s);
     }catch{s.Dispose();throw;}
    }
    throw new InvalidOperationException("No unique source port for activation sample.");
   }finally{
    if(duplicates!=null)foreach(var duplicate in duplicates)duplicate.Dispose();
   }
  }
  void Loop(int lane){
   var used=attempts==null?null:new System.Collections.Generic.HashSet<int>();
   bool v=lane>=2, udp=(lane%2)!=0;
   var src=new IPEndPoint(Here(v),0);
   var dst=new IPEndPoint(Ip(v),destination);
   long last=0;
   while(!stop){
    bool bound=false;
    try{
     using(var s=OpenBound(src,udp,used)){
      bound=true;
      long now=elapsed.ElapsedMilliseconds;
      MaxGapMs[lane]=Math.Max(MaxGapMs[lane],now-last);
      last=now;
      Counts[lane]++;
      if(attempts!=null){
       int port=((IPEndPoint)s.LocalEndPoint).Port;
       long tick=Stopwatch.GetTimestamp();
       attempts[lane].Append(port).Append('@').Append(tick).Append(',');
      }
      if(udp){s.SendTo(new byte[]{67,75},dst);}
      else{
       var a=s.BeginConnect(dst,null,null);
       using(var w=a.AsyncWaitHandle){if(w.WaitOne(85))s.EndConnect(a);}
      }
     }
    }catch(SocketException e){
     if(!bound && (e.SocketErrorCode==SocketError.AddressNotAvailable||e.SocketErrorCode==SocketError.NetworkDown)) Offline[lane]++;
     else if(!bound||(e.SocketErrorCode!=SocketError.AccessDenied && e.SocketErrorCode!=SocketError.ConnectionRefused &&
       e.SocketErrorCode!=SocketError.TimedOut && e.SocketErrorCode!=SocketError.NetworkUnreachable &&
       e.SocketErrorCode!=SocketError.HostUnreachable))Failed(lane,bound,e);
    }catch(Exception e){Failed(lane,bound,e);}
    Thread.Sleep(60);
   }
   MaxGapMs[lane]=Math.Max(MaxGapMs[lane],elapsed.ElapsedMilliseconds-last);
  }
  public void Dispose(){stop=true;foreach(var w in workers)if(!w.Join(1200))throw new TimeoutException("pulse");}
 }

 TcpListener http; UdpClient stun; volatile bool stop;
 public volatile int requests; public volatile string outcome="";public volatile int pages;
 public readonly string url;
 public PublicTrial(string page){
  http=new TcpListener(IPAddress.Loopback,0);http.Start();
  stun=new UdpClient(new IPEndPoint(IPAddress.Loopback,0));
  page=page.Replace("PORT_NUMBER",((IPEndPoint)stun.Client.LocalEndPoint).Port.ToString());
  string key="/"+Guid.NewGuid().ToString("N");
  url="http://127.0.0.1:"+((IPEndPoint)http.LocalEndpoint).Port+key;
  new Thread(delegate(){
   while(!stop)try{
    var peer=new IPEndPoint(IPAddress.Any,0);byte[] b=stun.Receive(ref peer);
    if(b.Length>=20&&b[0]==0&&b[1]==1&&b[4]==33&&b[5]==18&&b[6]==164&&b[7]==66)requests++;
   }catch{break;}
  }){IsBackground=true}.Start();
  new Thread(delegate(){
   while(!stop)try{
    var c=http.AcceptTcpClient();
    ThreadPool.QueueUserWorkItem(delegate(object unused){
     try{using(c){
      c.ReceiveTimeout=4200;c.SendTimeout=4200;
      var s=c.GetStream();var r=new StreamReader(s);var line=r.ReadLine();
      if(line==null||!line.StartsWith("GET "))return;
      var req=line.Split(' ')[1];string h;while(!string.IsNullOrEmpty(h=r.ReadLine())){}
      string body="ok";
      if(req==key){body=page;pages++;}
      else if(req.StartsWith(key+"/")){var value=req.Substring(key.Length+1);if(System.Text.RegularExpressions.Regex.IsMatch(value,"^[0-9A-Za-z_-]{1,60}$"))outcome=value;}
      var data=Encoding.UTF8.GetBytes(body);
      var head=Encoding.ASCII.GetBytes("HTTP/1.1 200 OK\r\nCache-Control: no-store\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\nContent-Length: "+data.Length+"\r\n\r\n");
      s.Write(head,0,head.Length);s.Write(data,0,data.Length);
     }}catch{}
    });
   }catch{break;}
  }){IsBackground=true}.Start();
 }
 public void Dispose(){stop=true;http.Stop();stun.Close();}
}
