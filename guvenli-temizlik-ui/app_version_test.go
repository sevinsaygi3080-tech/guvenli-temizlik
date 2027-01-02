package main

import (
	"os"
	"path/filepath"
	"testing"
)

func TestParseScriptVersion(t *testing.T) {
	cases := map[string]string{
		"SCRIPT_VERSION=\"1.0.80\"\n":            "1.0.80",
		"# üstbilgi\nSCRIPT_VERSION=\"0.2.5\"\n": "0.2.5",
		"  SCRIPT_VERSION=\"9.9.9\"  \n":         "9.9.9",
		"SCRIPT_VERSION=\"1.0.80\"\r\n":          "1.0.80",
		"yok\n":                                  "",
		"":                                       "",
		"SCRIPT_VERSION=\"kırık\n":               "",
	}
	for content, want := range cases {
		if got := parseScriptVersion(content); got != want {
			t.Errorf("parseScriptVersion(%q) = %q, beklenen %q", content, got, want)
		}
	}
	// İlk eşleşme kazanır.
	if got := parseScriptVersion("SCRIPT_VERSION=\"1.0.0\"\nSCRIPT_VERSION=\"2.0.0\"\n"); got != "1.0.0" {
		t.Errorf("ilk sürüm bekleniyordu, gelen: %q", got)
	}
}

func TestGetScriptVersion(t *testing.T) {
	if got := (&App{}).GetScriptVersion(); got != "" {
		t.Errorf("betiksiz uygulama boş dönmeliydi, gelen: %q", got)
	}
	p := filepath.Join(t.TempDir(), "guvenli-temizlik.sh")
	if err := os.WriteFile(p, []byte("#!/bin/bash\nSCRIPT_VERSION=\"1.2.3\"\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if got := (&App{scriptPath: p}).GetScriptVersion(); got != "1.2.3" {
		t.Errorf("sürüm yanlış okundu: %q", got)
	}
	if got := (&App{scriptPath: filepath.Join(t.TempDir(), "yok.sh")}).GetScriptVersion(); got != "" {
		t.Errorf("kayıp betik boş dönmeliydi, gelen: %q", got)
	}
}
