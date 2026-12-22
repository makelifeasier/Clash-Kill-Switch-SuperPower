// Test endpoints only. No CA is added to Windows or to the user's browser.
package main

import (
	"crypto/ed25519"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"encoding/binary"
	"io"
	"math/big"
	"os"
	"time"
)

// Build injects the same random hex run ID into the Windows test and witness.
var runID string
var peers = []string{"192.168.247.254", "fd24:7::254"}
var clientIPs = []string{"192.168.247.4", "fd24:7::4"}

const name = "witness.invalid"
const alpn = "cks-lab/1"

func must(e error) {
	if e != nil {
		panic(e)
	}
}
func generatePin() {
	pub, priv, err := ed25519.GenerateKey(rand.Reader)
	must(err)
	now := time.Now()
	template := &x509.Certificate{SerialNumber: big.NewInt(now.UnixNano()), NotBefore: now.Add(-48 * time.Hour), NotAfter: now.Add(48 * time.Hour), DNSNames: []string{name}, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth}, KeyUsage: x509.KeyUsageDigitalSignature}
	der, err := x509.CreateCertificate(rand.Reader, template, template, pub, priv)
	must(err)
	must(os.WriteFile("test.der", der, 0600))
	must(os.WriteFile("test.key", priv, 0600))
}
func clientTLS() *tls.Config {
	data, e := os.ReadFile("test.der")
	must(e)
	crt, e := x509.ParseCertificate(data)
	must(e)
	roots := x509.NewCertPool()
	roots.AddCert(crt)
	return &tls.Config{RootCAs: roots, ServerName: name, MinVersion: tls.VersionTLS13}
}

// One A query for cks.invalid, with a phase-specific transaction ID.
func query(id int) []byte {
	b := []byte{0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 3, 'c', 'k', 's', 7, 'i', 'n', 'v', 'a', 'l', 'i', 'd', 0, 0, 1, 0, 1}
	binary.BigEndian.PutUint16(b, uint16(id))
	return b
}
func response(b []byte) []byte {
	r := append([]byte(nil), b...)
	r[2] = 0x81
	r[3] = 0x83
	return r
}
func readDNS(s io.Reader) ([]byte, error) {
	var size uint16
	if err := binary.Read(s, binary.BigEndian, &size); err != nil {
		return nil, err
	}
	if size != uint16(len(query(0))) {
		return nil, io.ErrUnexpectedEOF
	}
	buf := make([]byte, size)
	_, err := io.ReadFull(s, buf)
	return buf, err
}
func writeDNS(s io.Writer, b []byte) error {
	if err := binary.Write(s, binary.BigEndian, uint16(len(b))); err != nil {
		return err
	}
	_, err := s.Write(b)
	return err
}
