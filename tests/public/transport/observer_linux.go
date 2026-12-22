//go:build linux

package main

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"crypto/tls"
	"encoding/binary"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"strconv"
	"sync/atomic"
	"time"

	quic "github.com/metacubex/quic-go"
	qtls "github.com/metacubex/tls"
	"golang.org/x/sys/unix"
)

// Packet metadata only, bound to the witness's isolated Ethernet. No raw
// host traffic, payloads, IPs or browsing information are persisted.
// Guest-only switch. Observe all IP sent to the witness, including before
// Windows starts a probe. The two boundaries arrive via the isolated serial
// channel, never over an exception in the policy under test.
var bootStage atomic.Uint32
var bootOther, bootIP, bootNDP, appPackets atomic.Uint64

func checkpoint(msg string) {
	target := uint32(0)
	switch msg {
	case "B" + runID:
		target = 1
	case "E" + runID:
		target = 2
	default:
		return
	}
	if bootStage.CompareAndSwap(target-1, target) {
		log.Printf("BOUNDARY %s %d %d %d %d", runID, target, bootOther.Load(), bootIP.Load(), bootNDP.Load())
	}
}
func bootTraffic(p []byte, protocol uint16) {
	if bootStage.Load() != 1 {
		return
	}
	if protocol == 0x0608 {
		bootOther.Add(1)
		return
	} // ARP on x86
	if protocol == 0xdd86 && len(p) >= 41 && p[6] == 58 && p[40] >= 133 && p[40] <= 136 {
		bootNDP.Add(1)
		return
	}
	// No IP data is expected during resident standby, including attempts
	// without an application payload and packets with IPv6 extension headers.
	if protocol == 0x0008 || protocol == 0xdd86 {
		nth := bootIP.Add(1)
		if nth <= 15 {
			v, typ, dport := 0, 0, 0
			if len(p) >= 20 {
				v = int(p[0] >> 4)
				offset := int(p[0]&15) * 4
				typ = int(p[9])
				if v == 6 {
					offset = 40
					typ = int(p[6])
				}
				if len(p) >= offset+4 && (typ == 6 || typ == 17) {
					dport = int(binary.BigEndian.Uint16(p[offset+2:]))
				}
			}
			log.Printf("BOOT-IP %s %d %d %d %d", runID, nth, v, typ, dport)
		}
	} else {
		log.Printf("BOOT-UNKNOWN %s %d", runID, protocol)
	}
}

func observe() {
	if len(runID) != 16 {
		panic("missing run id")
	}
	interfaces, err := net.Interfaces()
	must(err)
	index := 0
	for _, d := range interfaces {
		if d.Flags&net.FlagLoopback == 0 && d.Flags&net.FlagUp != 0 {
			if index != 0 || d.HardwareAddr.String() != "00:50:56:00:24:72" {
				panic("unexpected test network")
			}
			index = d.Index
		}
	}
	if index == 0 {
		panic("no test network")
	}
	// Network byte order for the x86_64 witness.
	proto := unix.ETH_P_ALL << 8
	fd, err := unix.Socket(unix.AF_PACKET, unix.SOCK_DGRAM|unix.SOCK_CLOEXEC, proto)
	must(err)
	must(unix.Bind(fd, &unix.SockaddrLinklayer{Ifindex: index, Protocol: uint16(proto)}))
	var seq, received atomic.Uint64
	go func() {
		var drops, seen uint64
		for tick := 0; ; tick++ {
			stats, err := unix.GetsockoptTpacketStats(fd, unix.SOL_PACKET, unix.PACKET_STATISTICS)
			must(err)
			drops += uint64(stats.Drops)
			seen += uint64(stats.Packets)
			log.Printf("CAP %s %d %d %d %d %d", runID, tick, seen, received.Load(), seq.Load(), drops)
			log.Printf("APPEND %s %d", runID, appPackets.Load())
			log.Printf("BOOTCAP %s %d %d %d %d %d", runID, tick, bootStage.Load(), bootOther.Load(), bootIP.Load(), bootNDP.Load())
			time.Sleep(2 * time.Second)
		}
	}()
	go func() {
		b := make([]byte, 65536)
		for {
			n, from, e := unix.Recvfrom(fd, b, 0)
			if e == unix.EINTR {
				continue
			}
			must(e)
			received.Add(1)
			if n < 20 || from.(*unix.SockaddrLinklayer).Pkttype == unix.PACKET_OUTGOING {
				continue
			}
			bootTraffic(b[:n], from.(*unix.SockaddrLinklayer).Protocol)
			var off int
			var typ byte
			v := int(b[0] >> 4)
			if v == 4 && net.IP(b[12:16]).Equal(net.ParseIP(clientIPs[0])) && (net.IP(b[16:20]).Equal(net.ParseIP(peers[0])) || net.IP(b[16:20]).Equal(net.ParseIP("192.168.247.253"))) {
				off = int(b[0]&15) * 4
				typ = b[9]
			} else if v == 6 && n >= 40 && net.IP(b[8:24]).Equal(net.ParseIP(clientIPs[1])) && net.IP(b[24:40]).Equal(net.ParseIP(peers[1])) {
				off = 40
				typ = b[6]
			} else {
				continue
			}
			if n < off+8 || (typ != 6 && typ != 17) {
				continue
			}
			src := int(binary.BigEndian.Uint16(b[off:]))
			dst := int(binary.BigEndian.Uint16(b[off+2:]))
			if typ == 6 && (n < off+20 || b[off+13]&2 == 0) {
				continue
			} // new TCP SYN
			if (dst >= 8201 && dst <= 8220) || (src >= 33000 && src <= 33399) || (v == 4 && typ == 6 && dst == 3128 && b[19] == 253) {
				log.Printf("APP %s %d %d %d %d %d", runID, appPackets.Add(1), v, typ, src, dst)
				continue
			}
			if dst >= 8119 && dst <= 8121 {
				log.Printf("STARTUP %s %d %d %d %d %d", runID, seq.Add(1), v, typ, src, dst)
				continue
			}
			if (src >= 32010 && src < 32710 && (dst == 443 || dst == 8443 || dst == 53)) || (dst > 8100 && dst < 8171) || (typ == 17 && dst >= 3479 && dst < 3550) {
				log.Printf("FRAME %s %d %d %d %d %d", runID, seq.Add(1), v, typ, src, dst)
			}
		}
	}()
}

// The responder accepts only fixed, lab-generated DNS queries.
func validDNS(b []byte) bool {
	return len(b) == len(query(0)) && bytes.Equal(query(int(binary.BigEndian.Uint16(b))), b)
}
func fixtures() {
	observe()
	der, e := os.ReadFile("/opt/test.der")
	must(e)
	raw, e := os.ReadFile("/opt/test.key")
	must(e)
	priv := ed25519.PrivateKey(raw)
	for _, ip := range peers {
		addr := func(port int) string { return net.JoinHostPort(ip, strconv.Itoa(port)) }
		socket, e := net.ListenPacket("udp", addr(53))
		must(e)
		go func() {
			buf := make([]byte, 512)
			for {
				n, a, err := socket.ReadFrom(buf)
				must(err)
				if validDNS(buf[:n]) {
					_, _ = socket.WriteTo(response(buf[:n]), a)
				}
			}
		}()
		for port := 8201; port <= 8220; port++ {
			go accept(ip, strconv.Itoa(port), simple)
			go packets(ip, strconv.Itoa(port))
		}
		go accept(ip, "53", func(c net.Conn) {
			defer c.Close()
			c.SetDeadline(time.Now().Add(3 * time.Second))
			b, e := readDNS(c)
			if e == nil && validDNS(b) {
				writeDNS(c, response(b))
			}
		})
		cert := tls.Certificate{Certificate: [][]byte{der}, PrivateKey: priv}
		tlsL, e := tls.Listen("tcp", addr(8443), &tls.Config{Certificates: []tls.Certificate{cert}, MinVersion: tls.VersionTLS13})
		must(e)
		h := &http.Server{ReadTimeout: 3 * time.Second, WriteTimeout: 3 * time.Second, Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			b, e := io.ReadAll(io.LimitReader(r.Body, 513))
			if e != nil || r.Method != "POST" || r.URL.Path != "/dns-query" || r.Header.Get("Content-Type") != "application/dns-message" || !validDNS(b) {
				http.Error(w, "invalid", 400)
				return
			}
			w.Header().Set("Content-Type", "application/dns-message")
			w.Write(response(b))
		})}
		go func() { must(h.Serve(tlsL)) }()
		q, e := quic.ListenAddr(addr(443), &qtls.Config{Certificates: []qtls.Certificate{{Certificate: [][]byte{der}, PrivateKey: priv}}, NextProtos: []string{alpn}}, nil)
		must(e)
		go func() {
			for {
				c, err := q.Accept(context.Background())
				must(err)
				go func(c *quic.Conn) {
					ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
					defer cancel()
					s, err := c.AcceptStream(ctx)
					if err != nil {
						return
					}
					s.SetDeadline(time.Now().Add(3 * time.Second))
					defer s.Close()
					b := make([]byte, len(runID))
					if _, err = io.ReadFull(s, b); err == nil && string(b) == runID {
						io.WriteString(s, runID)
					}
				}(c)
			}
		}()
	}
	for p := 3479; p < 3550; p++ {
		go packets("192.168.247.254", fmt.Sprint(p))
	}
}
