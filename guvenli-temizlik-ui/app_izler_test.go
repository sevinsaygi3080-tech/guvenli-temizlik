package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// Betik tarafındaki iz_haric_dizinler türetmesiyle aynı semantik:
// dosya olayları dizine eşlenir, anahtar başına son olay kazanır.

func izlerTestEnv(t *testing.T) (home, tracePath string) {
	t.Helper()
	home = t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("XDG_STATE_HOME", t.TempDir())
	p, err := folderTracePath()
	if err != nil {
		t.Fatal(err)
	}
	return home, p
}

func writeIzFile(t *testing.T, path, body string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
}

func TestDeriveFolderExclusionsLatestWins(t *testing.T) {
	home, tracePath := izlerTestEnv(t)
	// Olay adları: geri-alindi, silindi, haric, haric-kaldir (betikle aynı).
	evHaric := "haric"
	evHaricKaldir := "haric-kaldir"
	body := "2026-01-01 10:00:00\tgeri-alindi\t" + home + "/korunan/a.bin\tgeri-alma\n" +
		"2026-01-02 10:00:00\tsilindi\t" + home + "/korunan/c.bin\tkalici-silme\n" +
		"2026-01-03 10:00:00\tgeri-alindi\t" + home + "/korunan/d.bin\tgeri-alma\n" +
		"2026-01-04 10:00:00\t" + evHaric + "\t" + home + "/elle\tkullanici\n" +
		"2026-01-05 10:00:00\t" + evHaricKaldir + "\t" + home + "/elle\tkullanici\n" +
		"goreli\tgeri-alindi\tgoreli/yol\tgeri-alma\n"
	writeIzFile(t, tracePath, body)

	got := deriveFolderExclusions(readFolderTrace(tracePath))
	if len(got) != 1 {
		t.Fatalf("yalnızca korunan bekleniyordu: %+v", got)
	}
	if want := filepath.Join(home, "korunan"); got[0].Path != want {
		t.Fatalf("yol = %s, beklenen %s", got[0].Path, want)
	}
	if got[0].Source != "geri-alma" || got[0].When != "2026-01-03 10:00:00" {
		t.Fatalf("kazanan olay geri-alma (2026-01-03) olmalı: %+v", got[0])
	}
}

func TestMarkFolderExcludedRoundTrip(t *testing.T) {
	home, _ := izlerTestEnv(t)
	app := &App{}
	dir := filepath.Join(home, "Projeler", "arsiv")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := app.MarkFolderExcluded(dir, true); err != nil {
		t.Fatal(err)
	}
	got, err := app.FolderExclusions()
	if err != nil || len(got) != 1 || got[0].Path != dir || got[0].Source != "kullanici" {
		t.Fatalf("işaret sonrası liste yanlış: %+v err=%v", got, err)
	}
	if err := app.MarkFolderExcluded(dir, false); err != nil {
		t.Fatal(err)
	}
	got, _ = app.FolderExclusions()
	if len(got) != 0 {
		t.Fatalf("işaret kaldırılınca liste boş olmalı: %+v", got)
	}
}

func TestMarkFolderExcludedValidation(t *testing.T) {
	home, _ := izlerTestEnv(t)
	app := &App{}
	for _, bad := range []string{
		"goreli/yol",
		home, // ev dizininin kendisi işaretlenemez
		filepath.Join(home, "..", "disari"),
		"/etc",
	} {
		if err := app.MarkFolderExcluded(bad, true); err == nil {
			t.Fatalf("geçersiz yol kabul edilmemeli: %s", bad)
		}
	}
}

func TestAppendFolderTraceTrims(t *testing.T) {
	_, tracePath := izlerTestEnv(t)
	long := strings.Repeat("x", 300)
	var sb strings.Builder
	for i := 0; i < 300; i++ {
		sb.WriteString("2026-01-01 10:00:00\t" + "haric" + "\t/home/")
		sb.WriteString(long)
		sb.WriteString("\tkullanici\n")
	}
	body := sb.String()
	writeIzFile(t, tracePath, body)
	if err := appendFolderTrace(tracePath, "haric", "/home/son", "kullanici"); err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(tracePath)
	if err != nil {
		t.Fatal(err)
	}
	lines := strings.Split(strings.TrimRight(string(data), "\n"), "\n")
	if len(lines) > 201 {
		t.Fatalf("budama sonrası en fazla 201 satır kalmalı: %d", len(lines))
	}
	if !strings.HasSuffix(string(data), "/home/son\tkullanici\n") {
		t.Fatalf("yeni olay sonda olmalı, kuyruk: %.60s", string(data)[len(data)-60:])
	}
}
