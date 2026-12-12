package main

import (
	"os"
	"path/filepath"
	"testing"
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

func TestOpenFolderValidation(t *testing.T) {
	a := &App{}
	if err := a.OpenFolder("goreceli/yol"); err == nil {
		t.Fatal("göreli yol reddedilmeli")
	}
	if err := a.OpenFolder("/var/lib/olmayan-kesif-yol-xyz"); err == nil {
		t.Fatal("olmayan yol reddedilmeli")
	}
}
