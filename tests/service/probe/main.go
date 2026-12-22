// A native console fixture, as the managed core is a Go executable.
package main

import (
	"io"
	"os"
	"path/filepath"
	"time"
)

func main() {
	if len(os.Args) != 5 || os.Args[1] != "-d" || os.Args[3] != "-f" || os.Args[4] != "-" {
		os.Exit(9)
	}
	if os.Getenv("RC1_PRIVATE") != "" || os.Getenv("MIHOMO_KILLSWITCH_INTERLOCK_BROKER") != "" {
		os.Exit(11)
	}
	data, err := io.ReadAll(os.Stdin)
	if err != nil || string(data) != "fixture" {
		os.Exit(13)
	}
	policy := os.Getenv("MIHOMO_KILLSWITCH_INTERLOCK_POLICY")
	text, err := os.ReadFile(policy)
	if err != nil || string(text) != "marker" {
		os.Exit(14)
	}
	for i, item := range []string{"marker.json", "protected.exe", "app-policy.json", "fixture.txt"} {
		path := filepath.Join(filepath.Dir(policy), item)
		file, err := os.OpenFile(path, os.O_WRONLY, 0)
		if err == nil {
			file.Close()
			os.Exit(31 + i)
		}
		if !os.IsPermission(err) {
			os.Exit(41 + i)
		}
	}
	cache := os.Args[2]
	path := filepath.Join(cache, "cache.db")
	if os.WriteFile(path, []byte("ok"), 0600) != nil {
		os.Exit(20)
	}
	if buf, err := os.ReadFile(path); err != nil || string(buf) != "ok" {
		os.Exit(21)
	}
	if os.Remove(path) != nil {
		os.Exit(22)
	}
	if os.WriteFile(filepath.Join(cache, "ready"), []byte("ready"), 0600) != nil {
		os.Exit(23)
	}
	time.Sleep(25 * time.Second)
}
