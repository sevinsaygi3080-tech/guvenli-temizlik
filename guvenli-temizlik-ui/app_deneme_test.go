package main

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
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
	if rec.When != "2026-01-02 10:00:00" || rec.ExpectedBytes != "6000" ||
		rec.ActualBytes != "3000" || rec.Verdict != "tutmadı" {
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
	if rec.ExpectedBytes != "-1" || rec.ActualBytes != "-1" {
		t.Fatalf("boş bayt -1 (ölçülemedi) olmalı: %+v", rec)
	}
	if rec.Verdict != "belirlenemiyor" {
		t.Fatalf("hücre ölçülemediyse hüküm belirlenemiyor olmalı: %+v", rec)
	}
}

func TestLastTrialLargeNumbers(t *testing.T) {
	path := denemeTestEnv(t)
	writeTrialFile(t, path, "2026-01-01 10:00:00\t9007199254740993\t9007199254740993\ttuttu\n")
	rec, err := readLastTrial(path)
	if err != nil || rec == nil {
		t.Fatalf("büyük sayı okunamadı: %+v err=%v", rec, err)
	}
	if rec.ExpectedBytes != "9007199254740993" || rec.ActualBytes != "9007199254740993" {
		t.Fatalf("tam sayı korunmadı: %+v", rec)
	}
	// JSON sözleşmesi: baytlar dizge taşınır (JS güvenli-tamsayı sınırı).
	data, err := json.Marshal(rec)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(data), `"expectedBytes":"9007199254740993"`) {
		t.Fatalf("baytlar JSON'da dizge olmalı: %s", data)
	}
}

func TestLastTrialMalformedNumbers(t *testing.T) {
	path := denemeTestEnv(t)
	body := "2026-01-01 09:00:00\t6000\t6000\ttuttu\n" +
		"2026-01-02 09:00:00\t6e+06\t6000\ttutmadı\n" +
		"2026-01-03 09:00:00\t-5\t0\ttutmadı\n"
	writeTrialFile(t, path, body)
	rec, err := readLastTrial(path)
	if err != nil || rec == nil {
		t.Fatalf("geçerli kayıt bulunamadı: %+v err=%v", rec, err)
	}
	if rec.When != "2026-01-01 09:00:00" || rec.Verdict != "tuttu" {
		t.Fatalf("bozuk satırlar geçmiş kaydı ezmemeli: %+v", rec)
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

func TestTrialHistoryMissingFile(t *testing.T) {
	path := denemeTestEnv(t)
	recs, err := readTrialHistory(path, trialHistoryLimit)
	if err != nil || len(recs) != 0 {
		t.Fatalf("kayıt yoksa boş dilim bekleniyordu: %+v err=%v", recs, err)
	}
}

func TestTrialHistoryNewestFirstAndLimit(t *testing.T) {
	path := denemeTestEnv(t)
	body := ""
	for i := 1; i <= 12; i++ {
		body += fmt.Sprintf("2026-01-%02d 10:00:00\t6000\t6000\ttuttu\n", i)
	}
	writeTrialFile(t, path, body)
	recs, err := readTrialHistory(path, trialHistoryLimit)
	if err != nil {
		t.Fatal(err)
	}
	if len(recs) != trialHistoryLimit {
		t.Fatalf("pencere %d kayıt olmalıydı: %d", trialHistoryLimit, len(recs))
	}
	if recs[0].When != "2026-01-12 10:00:00" || recs[len(recs)-1].When != "2026-01-03 10:00:00" {
		t.Fatalf("yenisi üstte + pencere yanlış: ilk=%s son=%s", recs[0].When, recs[len(recs)-1].When)
	}
}

func TestTrialHistorySkipsMalformedKeepsVerdicts(t *testing.T) {
	path := denemeTestEnv(t)
	body := "2026-01-01 10:00:00\t6000\t6000\ttuttu\n" +
		"bozuk\n" +
		"2026-01-02 10:00:00\t6000\t3000\ttutmadı\n" +
		"2026-01-03 10:00:00\t\t\tbelirlenemiyor\n"
	writeTrialFile(t, path, body)
	recs, err := readTrialHistory(path, trialHistoryLimit)
	if err != nil {
		t.Fatal(err)
	}
	if len(recs) != 3 {
		t.Fatalf("bozuk satır atlanmalıydı: %+v", recs)
	}
	if recs[0].Verdict != "belirlenemiyor" || recs[0].ExpectedBytes != "-1" {
		t.Fatalf("ölçülemeyen hücre en güncelde durmalı: %+v", recs[0])
	}
	if recs[2].Verdict != "tuttu" {
		t.Fatalf("tutmadı/tuttu kayıtları aynen durmalı: %+v", recs[2])
	}
}

func TestTrialHistoryUnreadable(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("root okunamayan dosya ayırt edemez")
	}
	path := denemeTestEnv(t)
	writeTrialFile(t, path, "2026-01-01 10:00:00\t1\t1\ttuttu\n")
	if err := os.Chmod(path, 0o200); err != nil {
		t.Fatal(err)
	}
	defer os.Chmod(path, 0o644)
	if _, err := readTrialHistory(path, trialHistoryLimit); err == nil {
		t.Fatal("okunamayan deneme dosyası hata döndürmeli")
	}
}
