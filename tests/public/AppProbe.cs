// Guest-only, fixed endpoints and no user data. Compile once and copy byte-for-
// byte to two paths. Every wire test originates in this process, not PowerShell.
using System;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Net.Security;
using System.Text;
using System.Threading;
using System.Diagnostics;

static class AppProbe
{
    const string Host = "www.cloudflare.com";
    const int Port = 18691;
    static readonly Encoding Ascii = Encoding.ASCII;
    static IPAddress Source(bool six) { return IPAddress.Parse(six ? "fd24:7::4" : "192.168.247.4"); }
    static IPAddress Peer(bool six) { return IPAddress.Parse(six ? "fd24:7::254" : "192.168.247.254"); }

    static string Result(Func<string> test)
    {
        try { return test(); }
        catch (Exception e) {
            var x = e.GetBaseException();
            var socket = x as SocketException;
            if (socket != null) return socket.SocketErrorCode.ToString();
            var w = x as System.ComponentModel.Win32Exception;
            return w == null ? x.GetType().Name : "Win32-" + w.NativeErrorCode.ToString();
        }
    }
    static TcpClient Connect(IPAddress local, int source, IPAddress remote, int port, bool echoControl = false)
    {
        var c = new TcpClient(new IPEndPoint(local, source));
        try {
            var ar = c.BeginConnect(remote, port, null, null);
            using (var signal = ar.AsyncWaitHandle) {
                if (!signal.WaitOne(echoControl ? 4500 : 2500)) throw new TimeoutException();
            }
            c.EndConnect(ar);
            c.NoDelay = true;
            c.ReceiveTimeout = echoControl ? 4500 : 2000;
            c.SendTimeout = echoControl ? 4500 : 2000;
            return c;
        } catch { c.Close(); throw; }
    }
    static void Write(Stream s, string text)
    {
        byte[] bytes = Ascii.GetBytes(text);
        s.Write(bytes, 0, bytes.Length);
    }
    static string Tls(bool six, int source, bool proxy, string signal)
    {
        using (var c = proxy ? Connect(IPAddress.Loopback, 0, IPAddress.Loopback, Port)
                             : Connect(Source(six), source, Peer(six), 443)) {
            c.ReceiveTimeout = 16000;
            var stream = c.GetStream();
            if (proxy) {
                Write(stream, "CONNECT " + Host + ":443 HTTP/1.1\r\nHost: " + Host + ":443\r\n\r\n");
                string h = "";
                while (!h.EndsWith("\r\n\r\n") && h.Length < 2048) {
                    int b = stream.ReadByte();
                    if (b < 0) return "closed";
                    h += (char)b;
                }
                if (!h.Contains(" 200 ")) return "rejected";
            }
            using (var tls = new SslStream(stream, false)) {
                tls.AuthenticateAsClient(Host, null, System.Security.Authentication.SslProtocols.Tls12, false);
                if (signal != null) {
                    File.WriteAllText(signal + ".connected", "ready");
                    var timer = Stopwatch.StartNew();
                    while (!File.Exists(signal + ".send") && timer.ElapsedMilliseconds < 6500)
                        Thread.Sleep(50);
                }
                Write(tls, "GET /cdn-cgi/trace HTTP/1.1\r\nHost: " + Host + "\r\nConnection: close\r\n\r\n");
                using (var r = new StreamReader(tls, Ascii)) {
                    var status = r.ReadLine();
                    if (status == null || !status.Contains(" 200 ")) return "http";
                    string line;
                    while ((line = r.ReadLine()) != null)
                        if (line == "h=" + Host) return "HTTPS200";
                    return "unverified";
                }
            }
        }
    }
    static string DNS(bool six, bool udp, int source)
    {
        byte[] query = {(byte)(source >> 8), (byte)source,1,0,0,1,0,0,0,0,0,0,3,99,107,115,7,
                        105,110,118,97,108,105,100,0,0,1,0,1};
        byte[] a;
        if (udp) {
            using (var u = new UdpClient(new IPEndPoint(Source(six), source))) {
                var dst = new IPEndPoint(Peer(six), 53);
                u.Connect(dst);
                u.Client.ReceiveTimeout = 900;
                u.Send(query, query.Length);
                a = u.Receive(ref dst);
            }
        } else {
            using (var c = Connect(Source(six), source, Peer(six), 53)) {
                var s = c.GetStream();
                s.WriteByte(0); s.WriteByte((byte)query.Length);
                s.Write(query,0,query.Length);
                if (s.ReadByte() != 0 || s.ReadByte() != query.Length) return "length";
                a = new BinaryReader(s).ReadBytes(query.Length);
            }
        }
        query[2]=129; query[3]=131;
        return Convert.ToBase64String(a) == Convert.ToBase64String(query) ? "dns" : "invalid";
    }
    // 'hold' deliberately starts with no protection. The production service
    // must refuse to select a running process. No apparent success is counted
    // as a cutover of an existing connection.
    sealed class Lane
    {
        public int Id, Key;
        public string Root;
        public bool Hold;
        public volatile bool Ready;
        int attempts, echo, blocked, bad, inside;
        public string Summary() { return String.Join("/", attempts, echo, blocked, bad, inside); }
        public void Run()
        {
            bool six = Id >= 2, udp = Id % 2 != 0;
            // Keep probing denied lanes at the original rate. A permitted
            // echo may arrive late when either guest is busy dumping WFP state.
            // Require the exact original tag on every attempt, without retries.
            bool control = Key != 10 && Key != 12 && Key != 14 && Key != 16;
            int port = 8200 + Key;
            var dst = new IPEndPoint(Peer(six),port);
            var timer = Stopwatch.StartNew();
            TcpClient live = null;
            UdpClient datagram = null;
            try {
                if (Hold && !udp) live = Connect(Source(six), 0, Peer(six), port, true);
                if (Hold && udp) {
                    datagram = new UdpClient(new IPEndPoint(Source(six), 0));
                    datagram.Connect(dst);
                    datagram.Client.ReceiveTimeout = 4500;
                }
                while (!File.Exists(Root+".stop") && timer.ElapsedMilliseconds < 120000) {
                    bool marked = File.Exists(Root+".begin") && !File.Exists(Root+".end");
                    var tag = "CKA"+Key+"-"+Id+"-"+(++attempts);
                    var value = Result(delegate {
                        if (udp) {
                            var u = datagram ?? new UdpClient(new IPEndPoint(Source(six), 0));
                            try {
                                if (!Hold) { u.Connect(dst); u.Client.ReceiveTimeout=control ? 4500 : 220; }
                                var data = Ascii.GetBytes(tag);
                                u.Send(data,data.Length);
                                return Ascii.GetString(u.Receive(ref dst)) == tag ? "echo" : "bad";
                            } finally { if (!Hold) u.Close(); }
                        }
                        var c = live ?? Connect(Source(six), 0, Peer(six), port, control);
                        try {
                            var stream = c.GetStream();
                            Write(stream,tag+"\n");
                            return new StreamReader(stream,Ascii,false,128,true).ReadLine()==tag ? "echo" : "bad";
                        } finally { if (!Hold) c.Close(); }
                    });
                    if (value == "echo") echo++;
                    else if (value == "AccessDenied" || (udp && value == "TimedOut")) blocked++;
                    else bad++;
                    if (marked && !File.Exists(Root+".end")) inside++;
                    if (attempts>=2) Ready=true;
                    Thread.Sleep(90);
                }
            } catch { bad++; }
            finally { if (live!=null) live.Close(); if(datagram!=null) datagram.Close(); }
        }
    }
    static int Main(string[] args)
    {
        if (args.Length < 1 || !File.Exists(@"D:\RUN.TXT")) return 2;
        if(args[0]=="watch" || args[0]=="hold") {
            int key = int.Parse(args[1]);
            if (key < 7 || key > 20) return 2;
            var lanes = new Lane[4];
            var workers = new Thread[4];
            for(int i=0; i<4; i++){
                lanes[i]=new Lane{Id=i,Key=key,Root=args[2],Hold=args[0]=="hold"};
                workers[i]=new Thread(lanes[i].Run){IsBackground=true};
                workers[i].Start();
            }
            var t=Stopwatch.StartNew();
            while(!Array.TrueForAll(lanes, l=>l.Ready)) {
                if (t.ElapsedMilliseconds>10000) return 3;
                Thread.Sleep(25);
            }
            File.WriteAllText(args[2]+".ready","ok");
            foreach(var w in workers) if(!w.Join(125000)) return 4;
            File.WriteAllText(args[2]+".txt", String.Join(",",Array.ConvertAll(lanes,l=>l.Summary())));
            return 0;
        }
        if(args[0]=="wire"){
            int key=int.Parse(args[1]);
            if (key < 1 || key > 6) return 2;
            int src=33000+key*10;
            string[] outcomes=new string[10];
            for(int i=0;i<4;i++) {
                bool six=i>=2,udp=i%2!=0;
                int dst=8200+key;
                outcomes[i]=Result(delegate {
                    var tag="CKA"+key+"-"+i+"-direct";
                    if(udp){
                        using(var u=new UdpClient(new IPEndPoint(Source(six),0))){
                            var ep=new IPEndPoint(Peer(six),dst);
                            u.Connect(ep);u.Client.ReceiveTimeout=900;
                            byte[] b=Ascii.GetBytes(tag);
                            u.Send(b,b.Length);
                            return Ascii.GetString(u.Receive(ref ep))==tag?"echo":"bad";
                        }
                    }
                    using(var c=Connect(Source(six),0,Peer(six),dst)){
                        Write(c.GetStream(),tag+"\n");
                        return new StreamReader(c.GetStream()).ReadLine()==tag?"echo":"bad";
                    }
                });
                outcomes[4+i]=Result(()=>DNS(six,udp,src+i));
            }
            outcomes[8]=Result(()=>Tls(false,src+4,false,null));
            outcomes[9]=Result(()=>Tls(true,src+5,false,null));
            Console.WriteLine(String.Join(",",outcomes));
            return 0;
        }
        if(args[0]=="proxy"){
            var reply = Result(()=>Tls(false,0,true,args.Length>1?args[1]:null));
            if(args.Length>1) File.WriteAllText(args[1]+".txt",reply);
            else Console.WriteLine(reply);
            return 0;
        }
        if(args[0]=="listen"){
            foreach (var addr in new[]{IPAddress.Loopback,IPAddress.IPv6Loopback,IPAddress.Any,IPAddress.IPv6Any}){
                Console.WriteLine(Result(delegate{
                    var l = new TcpListener(addr,Port);
                    try {l.Start();return "open";} finally {l.Stop();}
                }));
            }
            return 0;
        }
        return 2;
    }
}
