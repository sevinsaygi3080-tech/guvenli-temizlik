package main

import (
	"os"
	"path/filepath"
	"testing"
)

// ATLA (kalıcı atlama) çözümleme ve yazma: betikle aynı öncelik
// (ortam > config) ve aynı yazım deseni (bkz. add_persistent_skips).

func atlaConfPath(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	t.Setenv("XDG_CONFIG_HOME", dir)
	t.Setenv("XDG_STATE_HOME", t.TempDir())
	path, err := kesifConfigPath()
	if err != nil {
		t.Fatal(err)
	}
	return path
}

func writeAtlaConf(t *testing.T, path, content string) {
	t.Helper()
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
}

func TestSkippedStepIDsConfigAndEnv(t *testing.T) {
	path := atlaConfPath(t)
	writeAtlaConf(t, path, "# yorum\nATLA=docker, big apt\nMIN_FILE_BYTES=1024\n")
	ids, envOverride := skippedStepIDs()
	if envOverride || !ids["docker"] || !ids["big"] || !ids["apt"] || len(ids) != 3 {
		t.Fatalf("config ATLA yanlış ayrıştırıldı: %v env=%v", ids, envOverride)
	}
	t.Setenv("ATLA", "npm")
	ids, envOverride = skippedStepIDs()
	if !envOverride || len(ids) != 1 || !ids["npm"] {
		t.Fatalf("ortam ATLA config'i ezmeli: %v env=%v", ids, envOverride)
	}
}

func TestSetStepSkippedAddRemove(t *testing.T) {
	path := atlaConfPath(t)
	writeAtlaConf(t, path, "MIN_FILE_BYTES=1024\nATLA=docker bilinmeyen_adim docker\n")
	app := &App{}

	if err := app.SetStepSkipped("big", true); err != nil {
		t.Fatal(err)
	}
	got, _ := readConfigValue(path, "ATLA")
	// Mevcutlar tekilleştirilerek korunur (bilinmeyen de dahil), yenisi sona.
	if want := "docker bilinmeyen_adim big"; got != want {
		t.Fatalf("ATLA = %q, beklenen %q", got, want)
	}
	// Tekrar eklemek tekrarlamaz.
	if err := app.SetStepSkipped("big", true); err != nil {
		t.Fatal(err)
	}
	if got, _ := readConfigValue(path, "ATLA"); got != "docker bilinmeyen_adim big" {
		t.Fatalf("tekrar ekleme ATLA'yı değiştirmemeli: %q", got)
	}
	// Bilinmeyen adım kimliği reddedilir.
	if err := app.SetStepSkipped("yok-boyle", true); err == nil {
		t.Fatal("bilinmeyen adım kabul edilmemeli")
	}
	// Çıkarma ve son durumda boş liste "ATLA=" satırı olarak kalır.
	for _, id := range []string{"docker", "bilinmeyen_adim", "big"} {
		skipped := id != "bilinmeyen_adim"
		if err := app.SetStepSkipped(id, !skipped); skipped && err != nil {
			t.Fatal(err)
		} else if !skipped && err == nil {
			t.Fatal("bilinmeyen kimlik çıkarmada da reddedilmeli")
		}
	}
	// Bilinmeyen token korunur; yalnızca bilinen kimlikler çıkar.
	if got, _ := readConfigValue(path, "ATLA"); got != "bilinmeyen_adim" {
		t.Fatalf("bilinmeyen token korunmalı: %q", got)
	}
	// Diğer satırlar korunur.
	if v, ok := readConfigValue(path, "MIN_FILE_BYTES"); !ok || v != "1024" {
		t.Fatalf("diğer ayarlar korunmalı: %q ok=%v", v, ok)
	}
	// Ortam değişkeni ayarlıyken yazma reddedilir.
	t.Setenv("ATLA", "apt")
	if err := app.SetStepSkipped("apt", true); err == nil {
		t.Fatal("ortam ATLA varken yazma reddedilmeli")
	}
}

func TestSetStepSkippedEmptyListWritesBlank(t *testing.T) {
	path := atlaConfPath(t)
	writeAtlaConf(t, path, "ATLA=docker\n")
	app := &App{}
	if err := app.SetStepSkipped("docker", false); err != nil {
		t.Fatal(err)
	}
	if got, ok := readConfigValue(path, "ATLA"); !ok || got != "" {
		t.Fatalf("boş liste boş değer yazmalı: %q ok=%v", got, ok)
	}
}

func TestGetAvailableStepsDisabledFlag(t *testing.T) {
	path := atlaConfPath(t)
	writeAtlaConf(t, path, "ATLA=apt docker\n")
	steps := (&App{}).GetAvailableSteps()
	if len(steps) != len(stepCatalog) {
		t.Fatalf("adım sayısı: %d, beklenen %d", len(steps), len(stepCatalog))
	}
	for _, s := range steps {
		want := s.ID == "apt" || s.ID == "docker"
		if s.Disabled != want {
			t.Fatalf("%s Disabled=%v, beklenen %v", s.ID, s.Disabled, want)
		}
	}
}

func TestWriteConfigSettingCreatesDir(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "alt", "dizin")
	path := filepath.Join(dir, "guvenli-temizlik.conf")
	if err := writeConfigSetting(path, "ATLA", "apt"); err != nil {
		t.Fatal(err)
	}
	if v, ok := readConfigValue(path, "ATLA"); !ok || v != "apt" {
		t.Fatalf("yazılan değer okunmalı: %q ok=%v", v, ok)
	}
}
