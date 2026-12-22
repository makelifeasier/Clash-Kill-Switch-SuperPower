package main

import (
	"bufio"
	"crypto/tls"
	"encoding/base64"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

var f *os.File
var seq int64
var mux sync.Map
var mu sync.Mutex

func put(i int64, v string) { mu.Lock(); defer mu.Unlock(); fmt.Fprintf(f, "%d:%s\n", i, v) }
func read() {
	s := bufio.NewScanner(f)
	for s.Scan() {
		a, b, ok := strings.Cut(s.Text(), ":")
		if !ok {
			continue
		}
		i, e := strconv.ParseInt(a, 10, 64)
		if e != nil {
			continue
		}
		if i == 0 {
			checkpoint(b)
			continue
		}
		v, ok := mux.Load(i)
		if !ok {
			continue
		}
		dat, e := base64.StdEncoding.DecodeString(b)
		if e != nil {
			log.Print("frame error")
			continue
		}
		select {
		case v.(chan []byte) <- dat:
		default:
		}
	}
	log.Print("tty closed")
}
func channel(m string) (int64, chan []byte) {
	id := atomic.AddInt64(&seq, 1)
	r := make(chan []byte, 128)
	mux.Store(id, r)
	put(id, "#"+m)
	return id, r
}
func tunnel(c net.Conn, m string) {
	defer c.Close()
	id, r := channel(m)
	defer mux.Delete(id)
	go func() {
		b := make([]byte, 300)
		for {
			n, e := c.Read(b)
			if n > 0 {
				put(id, base64.StdEncoding.EncodeToString(b[:n]))
			}
			if e != nil {
				put(id, "")
				return
			}
		}
	}()
	for {
		select {
		case d := <-r:
			if len(d) == 0 {
				return
			}
			if _, e := c.Write(d); e != nil {
				return
			}
		case <-time.After(18 * time.Second):
			return
		}
	}
}
func proxy(w http.ResponseWriter, q *http.Request) {
	if q.Method != "CONNECT" || !strings.EqualFold(q.Host, "www.cloudflare.com:443") && q.Host != "104.16.124.96:443" {
		http.Error(w, "blocked", 403)
		return
	}
	c, _, e := w.(http.Hijacker).Hijack()
	if e != nil {
		return
	}
	io.WriteString(c, "HTTP/1.1 200 Connection established\r\n\r\n")
	log.Print("PUBLIC CONNECT")
	tunnel(c, "4")
}
func accept(ip, port string, handle func(net.Conn)) {
	l, e := net.Listen("tcp", net.JoinHostPort(ip, port))
	if e != nil {
		log.Print(e)
		return
	}
	for {
		c, e := l.Accept()
		if e != nil {
			return
		}
		go handle(c)
	}
}
func simple(c net.Conn) {
	defer c.Close()
	s := bufio.NewScanner(c)
	for s.Scan() {
		t := s.Text()
		if len(t) < 48 && strings.HasPrefix(t, "CK") {
			log.Print("TCP ", t)
			fmt.Fprintln(c, t)
		}
	}
}
func packets(ip string, port string) {
	u, e := net.ListenPacket("udp", net.JoinHostPort(ip, port))
	if e != nil {
		log.Print(e)
		return
	}
	for {
		b := make([]byte, 512)
		n, a, e := u.ReadFrom(b)
		if e != nil {
			return
		}
		b = b[:n]
		if n < 48 && strings.HasPrefix(string(b), "CK") {
			log.Print("UDP ", string(b))
			u.WriteTo(b, a)
			continue
		}
		if n < 20 || b[0] != 0 || b[1] != 1 {
			continue
		}
		log.Print("STUN request ", port)
		go func(b []byte, a net.Addr) {
			i, r := channel("S")
			defer mux.Delete(i)
			put(i, base64.StdEncoding.EncodeToString(b))
			select {
			case data := <-r:
				if len(data) >= 20 {
					log.Print("STUN response ", port)
					u.WriteTo(data, a)
				}
			case <-time.After(8 * time.Second):
			}
		}(b, a)
	}
}
func main() {
	log.SetFlags(log.Ltime | log.Lmicroseconds)
	var e error
	f, e = os.OpenFile("/dev/ttyS1", os.O_RDWR, 0)
	if e != nil {
		panic(e)
	}
	go read()
	fixtures()
	for _, ip := range []string{"192.168.247.252", "192.168.247.253", "192.168.247.254", "203.0.113.70"} {
		go http.ListenAndServe(ip+":3128", http.HandlerFunc(proxy))
	}
	go http.ListenAndServe("203.0.113.70:18443", http.HandlerFunc(proxy))
	for _, ip := range []string{"192.168.247.254", "fd24:7::254"} {
		m := "4"
		if strings.Contains(ip, ":") {
			m = "6"
		}
		go accept(ip, "443", func(c net.Conn) { log.Print("DIRECT ", m); tunnel(c, m) })
		go accept(ip, "8010", simple)
		go packets(ip, "3478")
	}
	go http.ListenAndServe("192.168.247.254:8000", http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == "CONNECT" {
			proxy(w, r)
			return
		}
		log.Print("MARK ", r.URL.Query().Get("tag"))
		io.WriteString(w, "OK")
	}))
	log.Print("START ready")
	time.Sleep(time.Second)
	for _, address := range []string{"192.168.247.254:443", "[fd24:7::254]:443"} {
		c, e := net.DialTimeout("tcp", address, time.Second*2)
		if e != nil {
			log.Print(e)
			continue
		}
		c.SetDeadline(time.Now().Add(12 * time.Second))
		s := tls.Client(c, &tls.Config{ServerName: "www.cloudflare.com"})
		_, e = io.WriteString(s, "GET /cdn-cgi/trace HTTP/1.1\r\nHost: www.cloudflare.com\r\nConnection: close\r\n\r\n")
		if e != nil {
			log.Print("TEST ", e)
		} else {
			a, _ := bufio.NewReader(s).ReadString('\n')
			log.Print("PUBLIC TEST ", a)
		}
		c.Close()
	}
	select {}
}
