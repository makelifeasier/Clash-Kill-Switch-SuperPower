using System;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace ClashPrivacy
{
    // A short-lived diagnostic only. No commands, browser privileges, address
    // collection, public STUN service or persisted results. A negative UDP
    // observation is inconclusive: some browsers skip loopback ICE entirely.
    internal sealed class PrivacyProbe : IDisposable
    {
        private readonly TcpListener listener = new TcpListener(IPAddress.Loopback, 0);
        private readonly UdpClient udp = new UdpClient(new IPEndPoint(IPAddress.Loopback, 0));
        private readonly string path = "/" + Guid.NewGuid().ToString("N");
        private readonly string page;
        private readonly string authority;
        private readonly DateTime deadline = DateTime.UtcNow.AddMinutes(2);
        private int stopped, stun;
        private volatile string report;
        internal readonly Browser Selected;
        internal string Url { get { return "http://" + authority + path; } }
        internal bool Expired { get { return Volatile.Read(ref stopped) != 0; } }
        internal string Result
        {
            get
            {
                string item = report;
                if (item == "literal" || item == "wrong" || item == "failed") return item;
                return Volatile.Read(ref stun) != 0 ? "udp" : item;
            }
        }
        internal int Port { get; private set; }

        internal PrivacyProbe(Browser browser, bool zh)
        {
            Selected = browser;
            try
            {
                Port = ((IPEndPoint)udp.Client.LocalEndPoint).Port;
                using (var input = Assembly.GetExecutingAssembly().GetManifestResourceStream("WebRTC.html"))
                using (var reader = new StreamReader(input))
                    page = reader.ReadToEnd().Replace("@PORT@", Port.ToString()).Replace("@BROWSER@", browser.Name)
                        .Replace("@LANG@", zh ? "zh" : "en");
                listener.ExclusiveAddressUse = true;
                listener.Start(4);
                authority = "127.0.0.1:" + ((IPEndPoint)listener.LocalEndpoint).Port;
                Task.Run((Action)Serve);
            }
            catch { Dispose(); throw; }
        }

        private void Serve()
        {
            try
            {
                while (!Expired && DateTime.UtcNow < deadline)
                {
                    if (udp.Available > 0)
                    {
                        IPEndPoint peer = null;
                        var msg = udp.Receive(ref peer);
                        if (IPAddress.IsLoopback(peer.Address) && msg.Length >= 20 && msg[0] == 0 && msg[1] == 1 &&
                            msg[4] == 0x21 && msg[5] == 0x12 && msg[6] == 0xa4 && msg[7] == 0x42)
                            Interlocked.Exchange(ref stun, 1);
                    }
                    if (!listener.Pending()) { Thread.Sleep(30); continue; }
                    using (var client = listener.AcceptTcpClient())
                    {
                        try { Reply(client); }
                        catch (IOException) { }
                        catch (SocketException) { }
                    }
                }
            }
            catch (ObjectDisposedException) { }
            catch (SocketException) { }
            finally { Dispose(); }
        }

        private void Reply(TcpClient client)
        {
            client.ReceiveTimeout = 1200;
            client.SendTimeout = 1200;
            var stream = client.GetStream();
            byte[] buffer = new byte[8192];
            int count = 0;
            string headers;
            DateTime until = DateTime.UtcNow.AddSeconds(2);
            do
            {
                if (count == buffer.Length || DateTime.UtcNow > until) return;
                int read = stream.Read(buffer, count, buffer.Length - count);
                if (read == 0) return;
                count += read;
                headers = Encoding.ASCII.GetString(buffer, 0, count);
            } while (!headers.Contains("\r\n\r\n"));
            if (headers.IndexOf("\r\nHost: " + authority + "\r\n", StringComparison.OrdinalIgnoreCase) < 0) return;
            string line = headers.Substring(0, headers.IndexOf("\r\n", StringComparison.Ordinal));
            string body = "";
            if (line == "GET " + path + " HTTP/1.1") body = page;
            else
            {
                foreach (string item in new[] { "disabled", "literal", "masked", "empty", "wrong", "failed", "available" })
                    if (line == "GET " + path + "/" + item + " HTTP/1.1")
                    {
                        report = item;
                        body = Result;
                        break;
                    }
            }
            byte[] content = Encoding.UTF8.GetBytes(body);
            byte[] status = Encoding.ASCII.GetBytes("HTTP/1.1 " + (body.Length == 0 ? "404 Not Found" : "200 OK") +
                "\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Frame-Options: DENY\r\n" +
                "Content-Security-Policy: default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'\r\n" +
                "Content-Type: text/html; charset=utf-8\r\nConnection: close\r\nContent-Length: " + content.Length + "\r\n\r\n");
            stream.Write(status, 0, status.Length);
            stream.Write(content, 0, content.Length);
        }

        public void Dispose()
        {
            if (Interlocked.Exchange(ref stopped, 1) != 0) return;
            listener.Stop();
            udp.Close();
        }
    }
}
