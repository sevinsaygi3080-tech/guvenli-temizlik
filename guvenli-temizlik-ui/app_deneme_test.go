package main

import (
	"os"
	"path/filepath"
	"testing"
)

// Betik tarafındaki deneme_kaydi_yaz biçimiyle aynı sözleşme:
// zaman<TAB>beklenen<TAB>gerceklesen<TAB>hukum; boş bayt = ölçülemedi (-1).

func denemeTestEnv(t *testing.T) string {
	t.Helper()
	t.Setenv("HOME", t.TempDir())
	t.Setenv("XDG_STATE_HOME", t.TempDir())
	p, err := trialPath()
	if err != nil {
		t.Fatal(err)
	}
	return p
}

func writeTrialFile(t *testing.T, path, body string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
}

func TestLastTrialMissingFile(t *testing.T) {
	path := denemeTestEnv(t)
	rec, err := readLastTrial(path)
	if err != nil || rec != nil {
		t.Fatalf("kayıt yoksa nil,nil bekleniyordu: %+v err=%v", rec, err)
	}
}

func TestLastTrialLatestWins(t *testing.T) {
	path := denemeTestEnv(t)
	body := "2026-01-01 10:00:00\t6000\t6000\ttuttu\n" +
		"2026-01-02 10:00:00\t6000\t3000\ttutmadı\n" +
		"bozuk satır\n"
	writeTrialFile(t, path, body)
	rec, err := readLastTrial(path)
	if err != nil || rec == nil {
		t.Fatalf("kayıt okunamadı: %+v err=%v", rec, err)
	}
	if rec.When != "2026-01-02 10:00:00" || rec.ExpectedBytes != 6000 ||
		rec.ActualBytes != 3000 || rec.Verdict != "tutmadı" {
		t.Fatalf("son geçerli kayıt yanlış: %+v", rec)
	}
}

func TestLastTrialUnmeasuredCells(t *testing.T) {
	path := denemeTestEnv(t)
	writeTrialFile(t, path, "2026-01-01 10:00:00\t\t\ttuttu\n")
	rec, err := readLastTrial(path)
	if err != nil || rec == nil {
		t.Fatalf("kayıt okunamadı: %+v err=%v", rec, err)
	}
	if rec.ExpectedBytes != -1 || rec.ActualBytes != -1 {
		t.Fatalf("boş bayt -1 (ölçülemedi) olmalı: %+v", rec)
	}
}

func TestLastTrialUnknownVerdictReduced(t *testing.T) {
	path := denemeTestEnv(t)
	writeTrialFile(t, path, "2026-01-01 10:00:00\t100\t50\tbelki\n")
	rec, err := readLastTrial(path)
	if err != nil || rec == nil {
		t.Fatalf("kayıt okunamadı: %+v err=%v", rec, err)
	}
	if rec.Verdict != "belirlenemiyor" {
		t.Fatalf("tanınmayan hüküm belirlenemiyor olmalı: %+v", rec)
	}
}

func TestLastTrialUnreadable(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("root okunamayan dosya ayırt edemez")
	}
	path := denemeTestEnv(t)
	writeTrialFile(t, path, "2026-01-01 10:00:00\t1\t1\ttuttu\n")
	if err := os.Chmod(path, 0o200); err != nil {
		t.Fatal(err)
	}
	defer os.Chmod(path, 0o644)
	if _, err := readLastTrial(path); err == nil {
		t.Fatal("okunamayan deneme dosyası hata döndürmeli")
	}
}
