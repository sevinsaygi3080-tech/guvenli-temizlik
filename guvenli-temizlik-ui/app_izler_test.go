package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// Betik tarafındaki iz_haric_dizinler türetmesiyle aynı semantik:
// iki izlek (elle / geri-alma), dosya olayları dizine eşlenir,
// haric-kaldir ikisini de sıfırlar, ev kökü anahtar olamaz.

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

func deriveFromFile(t *testing.T, path string) []FolderExclusion {
	t.Helper()
	events, err := readFolderTrace(path)
	if err != nil {
		t.Fatal(err)
	}
	return deriveFolderExclusions(events)
}

func TestDeriveFolderExclusionsTwoTracks(t *testing.T) {
	home, tracePath := izlerTestEnv(t)
	body := "2026-01-01 10:00:00\tgeri-alindi\t" + home + "/korunan/a.bin\tgeri-alma\n" +
		"2026-01-02 10:00:00\tsilindi\t" + home + "/korunan/c.bin\tkalici-silme\n" +
		"2026-01-03 10:00:00\tgeri-alindi\t" + home + "/korunan/d.bin\tgeri-alma\n" +
		"2026-01-04 10:00:00\tharic\t" + home + "/elle\tkullanici\n" +
		"2026-01-05 10:00:00\tharic-kaldir\t" + home + "/elle\tkullanici\n" +
		"2026-01-06 10:00:00\tsilindi\t" + home + "/acik/x.bin\tkalici-silme\n" +
		// Elle işaret, dizindeki kalıcı silmeyle düşmemeli.
		"2026-01-07 10:00:00\tharic\t" + home + "/manuel\tkullanici\n" +
		"2026-01-08 10:00:00\tsilindi\t" + home + "/manuel/x.bin\tkalici-silme\n" +
		// haric-kaldir geri-alma korumasını da sıfırlar.
		"2026-01-09 10:00:00\tgeri-alindi\t" + home + "/gone/a.bin\tgeri-alma\n" +
		"2026-01-10 10:00:00\tharic-kaldir\t" + home + "/gone\tkullanici\n" +
		// Ev kökündeki dosya tüm evi gizlememeli.
		"2026-01-11 10:00:00\tgeri-alindi\t" + home + "/dogan.bin\tgeri-alma\n" +
		"goreli\tgeri-alindi\tgoreli/yol\tgeri-alma\n"
	writeIzFile(t, tracePath, body)

	got := deriveFromFile(t, tracePath)
	if len(got) != 2 {
		t.Fatalf("korunan+manuel bekleniyordu: %+v", got)
	}
	if want := filepath.Join(home, "korunan"); got[0].Path != want {
		t.Fatalf("got[0].yol = %s, beklenen %s", got[0].Path, want)
	}
	if got[0].Source != "geri-alma" || got[0].When != "2026-01-03 10:00:00" {
		t.Fatalf("korunan için kazanan olay geri-alma (2026-01-03) olmalı: %+v", got[0])
	}
	if want := filepath.Join(home, "manuel"); got[1].Path != want {
		t.Fatalf("got[1].yol = %s, beklenen %s", got[1].Path, want)
	}
	if got[1].Source != "kullanici" {
		t.Fatalf("manuel için kaynak kullanici olmalı: %+v", got[1])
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
		home + "/a\tb",
		home + "/a\nb",
	} {
		if err := app.MarkFolderExcluded(bad, true); err == nil {
			t.Fatalf("geçersiz yol kabul edilmemeli: %q", bad)
		}
	}
}

func TestMarkFolderExcludedSpacePathKept(t *testing.T) {
	home, _ := izlerTestEnv(t)
	app := &App{}
	dir := filepath.Join(home, " bosluklu", "dizin ")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := app.MarkFolderExcluded(dir, true); err != nil {
		t.Fatal(err)
	}
	got, err := app.FolderExclusions()
	if err != nil || len(got) != 1 || got[0].Path != dir {
		t.Fatalf("boşluklu yol aynen korunmalı: %+v err=%v (beklenen %q)", got, err, dir)
	}
}

func TestFolderExclusionsUnreadable(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("root okunamayan dosya ayırt edemez")
	}
	_, tracePath := izlerTestEnv(t)
	writeIzFile(t, tracePath, "2026-01-01 10:00:00\tharic\t/home/x\tkullanici\n")
	if err := os.Chmod(tracePath, 0o200); err != nil {
		t.Fatal(err)
	}
	defer os.Chmod(tracePath, 0o644)
	if _, err := (&App{}).FolderExclusions(); err == nil {
		t.Fatal("okunamayan iz dosyası hata döndürmeli")
	}
}

func TestAppendFolderTraceCompactionKeepsOldMark(t *testing.T) {
	home, tracePath := izlerTestEnv(t)
	long := strings.Repeat("x", 280)
	var sb strings.Builder
	sb.WriteString("2026-01-01 10:00:00\tharic\t" + home + "/eski\tkullanici\n")
	for i := 0; i < 300; i++ {
		sb.WriteString("2026-01-01 10:00:00\tsilindi\t" + home + "/tasma/" + long + "\tkalici-silme\n")
	}
	body := sb.String()
	writeIzFile(t, tracePath, body)
	if err := appendFolderTrace(tracePath, "haric", filepath.Join(home, "son"), "kullanici"); err != nil {
		t.Fatal(err)
	}
	got := deriveFromFile(t, tracePath)
	paths := map[string]bool{}
	for _, g := range got {
		paths[g.Path] = true
	}
	if !paths[filepath.Join(home, "eski")] {
		t.Fatalf("budama eski işareti korumalıydı: %+v", got)
	}
	if !paths[filepath.Join(home, "son")] {
		t.Fatalf("son işaret listede olmalıydı: %+v", got)
	}
	if paths[filepath.Join(home, "tasma")] {
		t.Fatalf("silindi dizini listede olmamalıydı: %+v", got)
	}
	data, err := os.ReadFile(tracePath)
	if err != nil {
		t.Fatal(err)
	}
	if n := len(strings.Split(strings.TrimRight(string(data), "\n"), "\n")); n >= 300 {
		t.Fatalf("budama sonrası satır sayısı azalmalıydı: %d", n)
	}
}
