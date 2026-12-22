// Package main writes a stable archive with the same Go toolchain as the core.
// Only source and notices belong here. Never propagate Windows owner or time metadata.
package main

import (
	"archive/tar"
	"compress/gzip"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
)

func addTree(w *tar.Writer, root, base string) error {
	return filepath.WalkDir(root, func(path string, entry fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		info, err := entry.Info()
		if err != nil {
			return err
		}
		if !info.IsDir() && !info.Mode().IsRegular() {
			return fmt.Errorf("not a regular source entry: %q", path)
		}
		if path == root && !info.IsDir() {
			return fmt.Errorf("source root is not a directory: %q", root)
		}
		if info.IsDir() {
			return nil
		}
		rel, err := filepath.Rel(root, path)
		if err != nil {
			return err
		}
		name := filepath.ToSlash(filepath.Join(base, rel))
		if base == "" && (name == "source" || strings.HasPrefix(name, "source/")) {
			return fmt.Errorf("bundle conflicts with source tree: %q", name)
		}
		if name == "source/verge-mihomo.exe" {
			return nil
		}
		mode := int64(0644)
		if strings.HasSuffix(name, ".sh") {
			mode = 0755
		}
		header := &tar.Header{Name: name, Size: info.Size(), Typeflag: tar.TypeReg, Mode: mode, Format: tar.FormatPAX}
		if err = w.WriteHeader(header); err != nil {
			return err
		}
		f, err := os.Open(path)
		if err != nil {
			return err
		}
		defer f.Close()
		n, err := io.Copy(w, f)
		if err != nil {
			return err
		}
		if n != header.Size {
			return fmt.Errorf("file changed during packaging: %q", name)
		}
		return nil
	})
}

func pack(out io.Writer, bundle, source string) error {
	gz := gzip.NewWriter(out)
	tw := tar.NewWriter(gz)
	// WalkDir sorts entries per directory. Fixed section order, file names and modes
	// make the output independent of checkout paths, file metadata and creation order.
	if err := addTree(tw, bundle, ""); err != nil {
		return err
	}
	if err := addTree(tw, source, "source"); err != nil {
		return err
	}
	if err := tw.Close(); err != nil {
		return err
	}
	return gz.Close()
}

func run() error {
	if len(os.Args) != 4 {
		return fmt.Errorf("expected bundle directory, source directory and destination")
	}
	dst := os.Args[3]
	f, err := os.OpenFile(dst, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if err != nil {
		return err
	}
	err = pack(f, os.Args[1], os.Args[2])
	closeErr := f.Close()
	if err != nil || closeErr != nil {
		_ = os.Remove(dst)
		if err != nil {
			return err
		}
	}
	return closeErr
}

func main() {
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
