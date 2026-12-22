package main

import (
	"archive/tar"
	"bytes"
	"compress/gzip"
	"io"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func write(t *testing.T, path, value string, stamp int64) {
	t.Helper()
	if err := os.WriteFile(path, []byte(value), 0600); err != nil {
		t.Fatal(err)
	}
	when := time.Unix(stamp, 0)
	if err := os.Chtimes(path, when, when); err != nil {
		t.Fatal(err)
	}
}

func TestRebuild(t *testing.T) {
	first, second := t.TempDir(), t.TempDir()
	makeArchive := func(reverse bool, stamp int64, value string) []byte {
		b, s := t.TempDir(), t.TempDir()
		if reverse {
			b, s = second, first
			write(t, filepath.Join(s, "make.sh"), "run", stamp)
		}
		write(t, filepath.Join(s, "a.go"), value, stamp)
		if !reverse {
			write(t, filepath.Join(s, "make.sh"), "run", stamp)
		}
		write(t, filepath.Join(s, "verge-mihomo.exe"), "not source", stamp)
		write(t, filepath.Join(b, "LICENSE"), "text", stamp)
		var buf bytes.Buffer
		if err := pack(&buf, b, s); err != nil {
			t.Fatal(err)
		}
		return buf.Bytes()
	}
	a := makeArchive(false, 1100000000, "one")
	b := makeArchive(true, 1700000000, "one")
	if !bytes.Equal(a, b) || bytes.Equal(a, makeArchive(true, 1700000000, "two")) {
		t.Fatal("metadata changed the output or a content change was missed")
	}
	gz, err := gzip.NewReader(bytes.NewReader(a))
	if err != nil {
		t.Fatal(err)
	}
	defer gz.Close()
	tr := tar.NewReader(gz)
	for _, want := range []struct {
		name string
		mode int64
	}{{"LICENSE", 0644}, {"source/a.go", 0644}, {"source/make.sh", 0755}} {
		got, err := tr.Next()
		if err != nil || got.Name != want.name || got.Mode != want.mode || !got.ModTime.Equal(time.Unix(0, 0)) {
			t.Fatalf("unexpected member %v, %v", got, err)
		}
	}
	if _, err := tr.Next(); err != io.EOF {
		t.Fatal("unexpected member or invalid ending", err)
	}
}

func TestNoClobberOrPartial(t *testing.T) {
	bundle, source := t.TempDir(), t.TempDir()
	out := filepath.Join(t.TempDir(), "test.tar.gz")
	args := os.Args
	defer func() { os.Args = args }()
	os.Args = []string{"test", bundle, source, out}
	write(t, filepath.Join(bundle, "source"), "overlap", 1700000000)
	if run() == nil {
		t.Fatal("accepted overlapping paths")
	}
	if _, err := os.Stat(out); !os.IsNotExist(err) {
		t.Fatal("left partial archive")
	}
	write(t, out, "original", 1700000000)
	if run() == nil {
		t.Fatal("accepted existing output")
	}
	if data, err := os.ReadFile(out); err != nil || string(data) != "original" {
		t.Fatal("overwrote output")
	}
}
