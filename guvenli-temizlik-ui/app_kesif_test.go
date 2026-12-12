package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestKesifCacheRoundtrip(t *testing.T) {
	base := t.TempDir()
	t.Setenv("XDG_STATE_HOME", base)
	spots := []BloatSpot{{Path: "/var/log", Bytes: 4096, Status: "partial", Note: "sudo"}}
	saveKesifCache(spots)
	got, ok := loadKesifCache()
	if !ok {
		t.Fatal("önbellek okunamadı")
	}
	if got.AtUnix <= 0 || len(got.Spots) != 1 || got.Spots[0].Path != "/var/log" ||
		got.Spots[0].Status != "partial" || got.Spots[0].Note != "sudo" {
		t.Fatalf("önbellek içeriği yanlış: %+v", got)
	}
	info, err := os.Stat(filepath.Join(base, "guvenli-temizlik-ui", kesifCacheFile))
	if err != nil {
		t.Fatal(err)
	}
	if perm := info.Mode().Perm(); perm != 0o600 {
		t.Errorf("önbellek 0600 olmalı, gelen: %o", perm)
	}
}

func TestKesifCacheMissing(t *testing.T) {
	t.Setenv("XDG_STATE_HOME", t.TempDir())
	if _, ok := loadKesifCache(); ok {
		t.Fatal("yokken önbellek bulunmamalı")
	}
}

func TestCancelScanBloatAbortsRun(t *testing.T) {
	stub := filepath.Join(t.TempDir(), "stub.sh")
	if err := os.WriteFile(stub, []byte("#!/bin/sh\nexec sleep 30\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	app := &App{scriptPath: stub}
	app.CancelScanBloat() // koşan tarama yokken paniklememeli
	done := make(chan error, 1)
	go func() {
		_, err := app.ScanBloat()
		done <- err
	}()
	deadline := time.Now().Add(2 * time.Second)
	for {
		app.scanMu.Lock()
		registered := app.scanCancel != nil
		app.scanMu.Unlock()
		if registered {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("tarama iptali kaydedilmedi")
		}
		time.Sleep(10 * time.Millisecond)
	}
	app.CancelScanBloat()
	select {
	case err := <-done:
		if err == nil || !strings.Contains(err.Error(), "iptal edildi") {
			t.Fatalf("iptal hatası bekleniyordu, gelen: %v", err)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("tarama iptal sonrası dönmedi")
	}
}

func TestCancelScanInventoryAbortsRun(t *testing.T) {
	stub := filepath.Join(t.TempDir(), "stub.sh")
	if err := os.WriteFile(stub, []byte("#!/bin/sh\nexec sleep 30\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	app := &App{scriptPath: stub}
	app.CancelScanInventory() // koşan işlem yokken paniklememeli
	done := make(chan error, 1)
	go func() {
		_, err := app.ScanInventory()
		done <- err
	}()
	deadline := time.Now().Add(2 * time.Second)
	for {
		app.scanMu.Lock()
		registered := app.invCancel != nil
		app.scanMu.Unlock()
		if registered {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("envanter iptali kaydedilmedi")
		}
		time.Sleep(10 * time.Millisecond)
	}
	app.CancelScanInventory()
	select {
	case err := <-done:
		if err == nil || !strings.Contains(err.Error(), "iptal edildi") {
			t.Fatalf("iptal hatası bekleniyordu, gelen: %v", err)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("envanter iptal sonrası dönmedi")
	}
}

func TestOpenFolderValidation(t *testing.T) {
	a := &App{}
	if err := a.OpenFolder("goreceli/yol"); err == nil {
		t.Fatal("göreli yol reddedilmeli")
	}
	if err := a.OpenFolder("/var/lib/olmayan-kesif-yol-xyz"); err == nil {
		t.Fatal("olmayan yol reddedilmeli")
	}
}
