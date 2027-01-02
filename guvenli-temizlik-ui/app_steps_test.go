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

	if err := app.SetStepSkipped("big", true, 0); err != nil {
		t.Fatal(err)
	}
	got, _ := readConfigValue(path, "ATLA")
	// Mevcutlar tekilleştirilerek korunur (bilinmeyen de dahil), yenisi sona.
	if want := "docker bilinmeyen_adim big"; got != want {
		t.Fatalf("ATLA = %q, beklenen %q", got, want)
	}
	// Tekrar eklemek tekrarlamaz.
	if err := app.SetStepSkipped("big", true, 0); err != nil {
		t.Fatal(err)
	}
	if got, _ := readConfigValue(path, "ATLA"); got != "docker bilinmeyen_adim big" {
		t.Fatalf("tekrar ekleme ATLA'yı değiştirmemeli: %q", got)
	}
	// Bilinmeyen adım kimliği reddedilir (ekleme de çıkarma da).
	if err := app.SetStepSkipped("yok-boyle", true, 0); err == nil {
		t.Fatal("bilinmeyen adım kabul edilmemeli")
	}
	if err := app.SetStepSkipped("bilinmeyen_adim", false, 0); err == nil {
		t.Fatal("bilinmeyen kimlik çıkarmada da reddedilmeli")
	}
	// Çıkarma bilinenleri düşürür; bilinmeyen token korunur (kullanıcı verisi).
	if err := app.SetStepSkipped("docker", false, 0); err != nil {
		t.Fatal(err)
	}
	if err := app.SetStepSkipped("big", false, 0); err != nil {
		t.Fatal(err)
	}
	if got, _ := readConfigValue(path, "ATLA"); got != "bilinmeyen_adim" {
		t.Fatalf("bilinmeyen token korunmalı: %q", got)
	}
	// Son bilinen adım çıkınca liste "ATLA=" satırı olarak kalır.
	writeAtlaConf(t, path, "MIN_FILE_BYTES=1024\nATLA=apt\n")
	if err := app.SetStepSkipped("apt", false, 0); err != nil {
		t.Fatal(err)
	}
	if got, ok := readConfigValue(path, "ATLA"); !ok || got != "" {
		t.Fatalf("boş liste boş değer yazmalı: %q ok=%v", got, ok)
	}
	// Diğer satırlar korunur.
	if v, ok := readConfigValue(path, "MIN_FILE_BYTES"); !ok || v != "1024" {
		t.Fatalf("diğer ayarlar korunmalı: %q ok=%v", v, ok)
	}
	// Ortam değişkeni ayarlıyken yazma reddedilir.
	t.Setenv("ATLA", "apt")
	if err := app.SetStepSkipped("apt", true, 0); err == nil {
		t.Fatal("ortam ATLA varken yazma reddedilmeli")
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

func TestWriteConfigSettingsCreatesDir(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "alt", "dizin")
	path := filepath.Join(dir, "guvenli-temizlik.conf")
	if err := writeConfigSettings(path, [2]string{"ATLA", "apt"}); err != nil {
		t.Fatal(err)
	}
	if v, ok := readConfigValue(path, "ATLA"); !ok || v != "apt" {
		t.Fatalf("yazılan değer okunmalı: %q ok=%v", v, ok)
	}
}

func TestReadDecisionTimes(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "kararlar.tsv")
	body := "2026-01-01 10:00:00\tapt\thayır\n" +
		"2026-06-01 10:00:00\tapt\tevet\n" +
		"bozuk satır\n" +
		"2026-03-01 10:00:00\tdocker\thayır\n" +
		"2026-02-01 10:00:00\tnpm\tevet\n" +
		"2026-05-01 10:00:00\tnpm\thayır\n"
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	times := readDecisionTimes(path)
	// apt: son karar evet (red sonrası onay) -> haritada yok; güncel
	// kapatma kayıt dışı olurdu ve yaşı bilinemez.
	// npm: evetin ardından hayır -> reddetme zamanı tutulur.
	if len(times) != 2 {
		t.Fatalf("docker ve npm bekleniyordu: %v", times)
	}
	if _, ok := times["apt"]; ok {
		t.Fatalf("apt son kararı evetken haritada olmamalı: %v", times)
	}
	if got := times["npm"]; got.Month() != 5 {
		t.Fatalf("npm reddetme zamanı Mayıs olmalı: %v", got)
	}
	if got := times["docker"]; got.Month() != 3 {
		t.Fatalf("docker reddetme zamanı Mart olmalı: %v", got)
	}
	if got := readDecisionTimes(filepath.Join(dir, "yok.tsv")); len(got) != 0 {
		t.Fatalf("yok dosya boş harita dönmeli: %v", got)
	}
}

func TestGetAvailableStepsDecisionAge(t *testing.T) {
	path := atlaConfPath(t)
	writeAtlaConf(t, path, "ATLA=apt docker\n")
	stateDir, err := scriptStateDir()
	if err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(stateDir, 0o755); err != nil {
		t.Fatal(err)
	}
	body := "2020-01-01 10:00:00\tapt\thayır\n"
	if err := os.WriteFile(filepath.Join(stateDir, "kararlar.tsv"), []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	for _, s := range (&App{}).GetAvailableSteps() {
		switch s.ID {
		case "apt":
			if s.DecisionAgeDays < 1000 {
				t.Fatalf("apt karar yaşı büyük olmalı: %d", s.DecisionAgeDays)
			}
		case "docker":
			if s.DecisionAgeDays != -1 {
				t.Fatalf("docker kayıtsız (-1) olmalı: %d", s.DecisionAgeDays)
			}
		}
	}
}
