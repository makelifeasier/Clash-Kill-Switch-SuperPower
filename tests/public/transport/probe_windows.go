//go:build windows

package main

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"strconv"
	"sync"
	"syscall"
	"time"

	quic "github.com/metacubex/quic-go"
	qtls "github.com/metacubex/tls"
)

func try(ctx context.Context, v, kind, port int) error {
	ip := net.ParseIP(clientIPs[v])
	peer := net.ParseIP(peers[v])
	dial := &net.Dialer{LocalAddr: &net.TCPAddr{IP: ip, Port: port}}
	b := query(port)
	mismatch := errors.New("unexpected reply")
	switch kind {
	case 0, 1:
		u, err := net.ListenUDP("udp", &net.UDPAddr{IP: ip, Port: port})
		if err != nil {
			return fmt.Errorf("bind failure")
		}
		defer u.Close()
		deadline, _ := ctx.Deadline()
		u.SetDeadline(deadline)
		if kind == 0 {
			dst := &net.UDPAddr{IP: peer, Port: 53}
			if _, err := u.WriteTo(b, dst); err != nil {
				return err
			}
			data := make([]byte, 512)
			n, src, err := u.ReadFromUDP(data)
			if err != nil {
				return err
			}
			if !src.IP.Equal(peer) || src.Port != 53 || !bytes.Equal(data[:n], response(b)) {
				return mismatch
			}
			return nil
		}
		config := &qtls.Config{RootCAs: clientTLS().RootCAs, ServerName: name, MinVersion: qtls.VersionTLS13}
		config.NextProtos = []string{alpn}
		c, err := quic.Dial(ctx, u, &net.UDPAddr{IP: peer, Port: 443}, config, &quic.Config{HandshakeIdleTimeout: 1500 * time.Millisecond})
		if err != nil {
			return err
		}
		defer c.CloseWithError(0, "done")
		stream, err := c.OpenStreamSync(ctx)
		if err != nil {
			return err
		}
		stream.SetDeadline(deadline)
		if _, err := stream.Write([]byte(runID)); err != nil {
			return err
		}
		reply := make([]byte, len(runID))
		if _, err = io.ReadFull(stream, reply); err != nil {
			return err
		}
		if string(reply) != runID || c.ConnectionState().TLS.NegotiatedProtocol != alpn {
			return mismatch
		}
		return nil
	case 2:
		conn, err := dial.DialContext(ctx, "tcp", net.JoinHostPort(peers[v], "53"))
		if err != nil {
			return err
		}
		defer conn.Close()
		deadline, _ := ctx.Deadline()
		conn.SetDeadline(deadline)
		if err = writeDNS(conn, b); err != nil {
			return err
		}
		reply, err := readDNS(conn)
		if err != nil {
			return err
		}
		if !bytes.Equal(reply, response(b)) {
			return mismatch
		}
		return nil
	case 3:
		tr := &http.Transport{DialContext: dial.DialContext, TLSClientConfig: clientTLS(), DisableKeepAlives: true}
		req, err := http.NewRequestWithContext(ctx, "POST", "https://"+net.JoinHostPort(peers[v], "8443")+"/dns-query", bytes.NewReader(b))
		if err != nil {
			return err
		}
		req.Header.Set("Content-Type", "application/dns-message")
		req.Header.Set("Accept", "application/dns-message")
		res, err := tr.RoundTrip(req)
		if err != nil {
			return err
		}
		defer res.Body.Close()
		data, err := io.ReadAll(io.LimitReader(res.Body, 513))
		if err != nil {
			return err
		}
		if res.StatusCode != 200 || res.Header.Get("Content-Type") != "application/dns-message" || !bytes.Equal(data, response(b)) {
			return mismatch
		}
		return nil
	}
	return mismatch
}
func main() {
	if len(os.Args) == 2 && os.Args[1] == "make-pin" {
		generatePin()
		return
	}
	if len(os.Args) != 3 || len(runID) != 16 || os.Args[1] != runID {
		os.Exit(2)
	}
	stage, err := strconv.Atoi(os.Args[2])
	if err != nil || stage < 1 || stage > 70 {
		os.Exit(2)
	}
	var wg sync.WaitGroup
	for i := 0; i < 8; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			ctx, cancel := context.WithTimeout(context.Background(), 2200*time.Millisecond)
			defer cancel()
			e := try(ctx, i%2, i/2, 32000+stage*10+i)
			result := "unknown"
			var n net.Error
			switch {
			case e == nil:
				result = "hit"
			case errors.Is(e, syscall.Errno(10013)):
				result = "denied"
			case errors.Is(e, context.DeadlineExceeded) || (errors.As(e, &n) && n.Timeout()):
				result = "timeout"
			}
			fmt.Printf("%d=%s\n", i, result)
		}(i)
	}
	wg.Wait()
}
