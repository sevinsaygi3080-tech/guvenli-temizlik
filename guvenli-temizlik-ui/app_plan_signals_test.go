package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func writeSignalFile(t *testing.T, path string, ageDays int) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	if ageDays > 0 {
		when := time.Now().Add(-time.Duration(ageDays) * 24 * time.Hour)
		if err := os.Chtimes(path, when, when); err != nil {
			t.Fatal(err)
		}
	}
}

func TestCandidateSignalsClasses(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)

	cache := filepath.Join(home, ".cache", "pip", "x.bin")
	writeSignalFile(t, cache, 10)
	got := candidateSignals(cache, 0, "kopya")
	for _, want := range []string{"önbellek", "yaş 10g", "paket izi", "yeniden indirilebilir olabilir"} {
		if !strings.Contains(got, want) {
			t.Errorf("önbellek sinyali %q içermiyor: %s", want, got)
		}
	}

	download := filepath.Join(home, "Downloads", "kurulum.iso")
	writeSignalFile(t, download, 0)
	if got := candidateSignals(download, 0, "kopya"); !strings.Contains(got, "indirme") {
		t.Errorf("indirme sınıfı yanlış: %s", got)
	}

	project := filepath.Join(home, "proje", "video.mp4")
	writeSignalFile(t, filepath.Join(home, "proje", "package.json"), 0)
	writeSignalFile(t, project, 0)
	if got := candidateSignals(project, 3, "kopya"); !strings.Contains(got, "proje") || !strings.Contains(got, "3 kopya") {
		t.Errorf("proje/kopya sinyali yanlış: %s", got)
	}

	plain := filepath.Join(home, "ev.bin")
	writeSignalFile(t, plain, 0)
	if got := candidateSignals(plain, 1, "kopya"); !strings.HasPrefix(got, "ev") || strings.Contains(got, "kopya") {
		t.Errorf("ev sınıfı yanlış: %s", got)
	}

	outside := filepath.Join(t.TempDir(), "dis.bin")
	writeSignalFile(t, outside, 0)
	if got := candidateSignals(outside, 0, "kopya"); !strings.HasPrefix(got, "dış") {
		t.Errorf("dış sınıfı yanlış: %s", got)
	}
}

func TestReadPlanSignalsAlignedWithPaths(t *testing.T) {
	base := t.TempDir()
	t.Setenv("HOME", base)
	keep := filepath.Join(base, "a.bin")
	copy1 := filepath.Join(base, "b.bin")
	big := filepath.Join(base, "Downloads", "buyuk.iso")
	for _, p := range []string{keep, copy1, big} {
		writeSignalFile(t, p, 0)
	}
	planPath := filepath.Join(base, "plan.tsv")
	content := "# guvenli-temizlik plan v1\n" +
		planLine("dup", keep, copy1, 10) + "\n" +
		planLine("big", "-", big, 20) + "\n"
	if err := os.WriteFile(planPath, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	info, err := readPlan(planPath)
	if err != nil {
		t.Fatal(err)
	}
	if len(info.Steps) != 2 {
		t.Fatalf("adım sayısı yanlış: %+v", info.Steps)
	}
	for _, step := range info.Steps {
		if len(step.Signals) != len(step.Paths) {
			t.Fatalf("%s sinyalleri yollarla hizalı değil: paths=%d signals=%d", step.ID, len(step.Paths), len(step.Signals))
		}
	}
	// dup grubu: tutulan + 1 kopya = 2
	if got := info.Steps[0].Signals[0]; !strings.Contains(got, "2 kopya") {
		t.Errorf("dup sinyalinde grup büyüklüğü yok: %s", got)
	}
	// big adımında indirme sınıfı
	found := false
	for _, step := range info.Steps {
		if step.ID == "big" && strings.Contains(step.Signals[0], "indirme") {
			found = true
		}
	}
	if !found {
		t.Errorf("big sinyalinde indirme sınıfı yok: %+v", info.Steps)
	}
}
