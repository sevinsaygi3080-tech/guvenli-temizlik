package main

import (
	"context"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// planLine builds one candidate line in the script's plan format:
// <step>\t<keeper>\t<path>\t<8 snapshot fields>, where the third snapshot
// field (overall field 6) is the size in bytes, as readPlan expects.
func planLine(step, keeper, path string, size int64) string {
	return fmt.Sprintf("%s\t%s\t%s\t100\t200\t%d\t300\t400\t1000\t2000\t1",
		step, keeper, path, size)
}

func writeVictim(t *testing.T, dir, name string, size int) string {
	t.Helper()
	path := filepath.Join(dir, name)
	if err := os.WriteFile(path, []byte(strings.Repeat("x", size)), 0o644); err != nil {
		t.Fatal(err)
	}
	return path
}

func writePlan(t *testing.T, dir string, lines ...string) string {
	t.Helper()
	path := filepath.Join(dir, "plan.tsv")
	content := "# guvenli-temizlik plan v1\n" +
		"home\t" + dir + "\n" +
		"created\t2026-01-01 00:00:00\n" +
		strings.Join(lines, "\n") + "\n"
	if err := os.WriteFile(path, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	return path
}

func TestReadPlanCountsExistingAndMissing(t *testing.T) {
	dir := t.TempDir()
	big := writeVictim(t, dir, "buyuk.bin", 100)
	dupKeep := writeVictim(t, dir, "tutulacak.bin", 50)
	dupPath := writeVictim(t, dir, "kopya.bin", 50)
	gone := filepath.Join(dir, "silinmis.bin")

	path := writePlan(t, dir,
		planLine("big", "-", big, 100),
		planLine("dup", dupKeep, dupPath, 50),
		planLine("big", "-", gone, 999),
		"bozuk-satir",
		// Geçerli biçimde ama boyut alanı sayı değil: atlanmalı.
		"big\t-\t"+big+"\t100\t200\tboyut\tsayi\t400\t1000\t2000\t1",
	)

	info, err := readPlan(path)
	if err != nil {
		t.Fatalf("readPlan hata verdi: %v", err)
	}
	if info.FileCount != 2 || info.TotalBytes != 150 || info.Missing != 1 {
		t.Errorf("özet yanlış: count=%d bytes=%d missing=%d",
			info.FileCount, info.TotalBytes, info.Missing)
	}
	if len(info.Steps) != 2 {
		t.Fatalf("adım sayısı yanlış: %+v", info.Steps)
	}
	byID := map[string]PlanPart{}
	for _, s := range info.Steps {
		byID[s.ID] = s
	}
	if byID["big"].Count != 1 || byID["big"].Bytes != 100 ||
		len(byID["big"].Paths) != 1 || byID["big"].Paths[0] != big {
		t.Errorf("big kısmı yanlış: %+v", byID["big"])
	}
	if byID["dup"].Count != 1 || byID["dup"].Bytes != 50 {
		t.Errorf("dup kısmı yanlış: %+v", byID["dup"])
	}
}

func TestReadPlanMissingFile(t *testing.T) {
	if _, err := readPlan(filepath.Join(t.TempDir(), "yok.tsv")); err == nil {
		t.Fatal("olmayan plan dosyası hata vermeliydi")
	}
}

// Regression: excluding paths rewrites the plan; the header lines (comment,
// home, created) are not candidate lines, and --apply refuses a plan whose
// 'home' line was dropped, so they must survive the rewrite.
func TestExcludePlanPathsPreservesPlanHeader(t *testing.T) {
	dir := t.TempDir()
	keep := writeVictim(t, dir, "kalacak.bin", 10)
	exclude := writeVictim(t, dir, "cikarilacak.bin", 10)
	planPath := writePlan(t, dir,
		planLine("big", "-", keep, 10),
		planLine("big", "-", exclude, 10),
	)

	app := &App{planPath: planPath}
	info, err := app.ExcludePlanPaths([]string{exclude})
	if err != nil {
		t.Fatalf("ExcludePlanPaths hata verdi: %v", err)
	}
	if info.FileCount != 1 {
		t.Errorf("çıkarma sonrası 1 dosya kalmalıydı: %+v", info)
	}

	raw, err := os.ReadFile(planPath)
	if err != nil {
		t.Fatal(err)
	}
	content := string(raw)
	for _, want := range []string{
		"# guvenli-temizlik plan v1",
		"home\t" + dir,
		"created\t2026-01-01 00:00:00",
		keep,
	} {
		if !strings.Contains(content, want) {
			t.Errorf("yeniden yazılan planda bulunamadı: %q\n--- plan ---\n%s", want, content)
		}
	}
	if strings.Contains(content, exclude) {
		t.Errorf("çıkarılan yol planda kalmamalı\n--- plan ---\n%s", content)
	}
}

func TestExcludePlanPathsDropsExcludedRmdir(t *testing.T) {
	dir := t.TempDir()
	keepDir := filepath.Join(dir, "kalacak-dizin")
	excludeDir := filepath.Join(dir, "cikarilacak-dizin")
	planPath := writePlan(t, dir,
		"# rmdir\t"+keepDir,
		"# rmdir\t"+excludeDir,
	)

	app := &App{planPath: planPath}
	info, err := app.ExcludePlanPaths([]string{excludeDir})
	if err != nil {
		t.Fatalf("ExcludePlanPaths hata verdi: %v", err)
	}
	if info.DirCount != 1 || len(info.Directories) != 1 || info.Directories[0] != keepDir {
		t.Errorf("çıkarma sonrası yalnızca bir dizin kalmalıydı: %+v", info)
	}
	raw, err := os.ReadFile(planPath)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(raw), excludeDir) {
		t.Errorf("çıkarılan dizin planda kalmamalı: %s", raw)
	}
	if !strings.Contains(string(raw), keepDir) {
		t.Errorf("kalan dizin planda olmalıydı: %s", raw)
	}
}

func TestExcludePlanPathsEmptyKeepsFile(t *testing.T) {
	dir := t.TempDir()
	keep := writeVictim(t, dir, "kalacak.bin", 10)
	planPath := writePlan(t, dir, planLine("big", "-", keep, 10))
	before, _ := os.ReadFile(planPath)

	app := &App{planPath: planPath}
	info, err := app.ExcludePlanPaths(nil)
	if err != nil {
		t.Fatalf("ExcludePlanPaths hata verdi: %v", err)
	}
	if info.FileCount != 1 {
		t.Errorf("dosya sayısı yanlış: %+v", info)
	}
	after, _ := os.ReadFile(planPath)
	if string(before) != string(after) {
		t.Error("boş çıkarma listesi plan dosyasını değiştirmemeliydi")
	}
}

func TestExcludePlanPathsNoPlan(t *testing.T) {
	if _, err := (&App{}).ExcludePlanPaths([]string{"/bir/sey"}); err == nil ||
		!strings.Contains(err.Error(), "Uygulanacak plan yok") {
		t.Errorf("plan yokken hata bekleniyordu, gelen: %v", err)
	}
}

func TestCleanSteps(t *testing.T) {
	if got := cleanSteps(nil); len(got) != 0 {
		t.Errorf("nil boş kalmalıydı: %v", got)
	}
	got := cleanSteps([]string{" apt ", "", " big", "  ", "dup"})
	if len(got) != 3 || got[0] != "apt" || got[1] != "big" || got[2] != "dup" {
		t.Errorf("kırpma/boş atma yanlış: %v", got)
	}
}

// writeArgsStub creates a script that echoes its arguments, one per line.
func writeArgsStub(t *testing.T) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), "args.sh")
	body := "#!/bin/bash\nprintf '%s\\n' \"$@\"\n"
	if err := os.WriteFile(path, []byte(body), 0o755); err != nil {
		t.Fatal(err)
	}
	return path
}

func TestDryRunCleanupFilteredArgs(t *testing.T) {
	app := &App{scriptPath: writeArgsStub(t)}
	out, err := app.DryRunCleanupFiltered([]string{"apt", " dup "}, []string{"video", ""})
	if err != nil {
		t.Fatalf("DryRunCleanupFiltered hata verdi: %v", err)
	}
	out = strings.Join(strings.Fields(out), " ")
	for _, want := range []string{"--dry-run", "--sadece apt,dup", "--kategori video"} {
		if !strings.Contains(out, want) {
			t.Errorf("argümanlarda bulunamadı: %q\n--- çıktı ---\n%s", want, out)
		}
	}

	out, err = app.DryRunCleanupFiltered(nil, nil)
	if err != nil {
		t.Fatalf("DryRunCleanupFiltered hata verdi: %v", err)
	}
	if strings.Contains(out, "--sadece") || strings.Contains(out, "--kategori") {
		t.Errorf("boş seçimde --sadece/--kategori olmamalıydı:\n%s", out)
	}
}

func TestCleanStepValidationAndArgs(t *testing.T) {
	if _, err := (&App{}).CleanStep("apt"); !errors.Is(err, errScriptMissing) {
		t.Errorf("betik yokken errScriptMissing bekleniyordu, gelen: %v", err)
	}

	app := &App{scriptPath: writeArgsStub(t)}
	for _, step := range []string{"dup", "big"} {
		if _, err := app.CleanStep(step); err == nil ||
			!strings.Contains(err.Error(), "plan/uygula") {
			t.Errorf("%s plan adımıyken reddedilmeliydi, gelen: %v", step, err)
		}
	}
	if _, err := app.CleanStep("   "); err == nil ||
		!strings.Contains(err.Error(), "Geçersiz adım") {
		t.Errorf("boş adım reddedilmeliydi, gelen: %v", err)
	}

	out, err := app.CleanStep("journal")
	if err != nil {
		t.Fatalf("CleanStep hata verdi: %v", err)
	}
	out = strings.Join(strings.Fields(out), " ")
	if !strings.Contains(out, "--sadece journal") || !strings.Contains(out, "--evet") {
		t.Errorf("sistem adımı --sadece <adım> --evet ile koşmalıydı:\n%s", out)
	}
}

// writePlanStub creates a script that writes a minimal valid plan for the
// given existing file to the --plan path (file size taken from the plan line).
func writePlanStub(t *testing.T, victim string, size int64) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), "plan.sh")
	body := "#!/bin/bash\n" +
		"out=''\n" +
		"while [ $# -gt 0 ]; do case \"$1\" in --plan) out=\"$2\"; shift 2;; *) shift;; esac; done\n" +
		"{\n" +
		"printf '# guvenli-temizlik plan v1\\n'\n" +
		"printf 'home\\t%s\\n' \"$HOME\"\n" +
		"printf 'created\\t2026-01-01 00:00:00\\n'\n" +
		fmt.Sprintf("printf 'big\\t-\\t%s\\t100\\t200\\t%d\\t300\\t400\\t1000\\t2000\\t1\\n'\n", victim, size) +
		"} > \"$out\"\n" +
		"printf 'plan hazir'\n"
	if err := os.WriteFile(path, []byte(body), 0o755); err != nil {
		t.Fatal(err)
	}
	return path
}

func TestCreatePlanFilteredFlow(t *testing.T) {
	state := t.TempDir()
	t.Setenv("XDG_STATE_HOME", state)

	dir := t.TempDir()
	victim := writeVictim(t, dir, "aday.bin", 1234)
	app := &App{scriptPath: writePlanStub(t, victim, 1234)}

	if _, err := app.CreatePlanFiltered([]string{"apt"}, nil); err == nil ||
		!strings.Contains(err.Error(), "Plan yalnızca dosya adımlarını kapsar") {
		t.Fatalf("yalnızca sistem adımı reddedilmeliydi, gelen: %v", err)
	}
	if _, err := (&App{}).CreatePlanFiltered([]string{"big"}, nil); !errors.Is(err, errScriptMissing) {
		t.Fatalf("betik yokken errScriptMissing bekleniyordu, gelen: %v", err)
	}

	info, err := app.CreatePlanFiltered([]string{"apt", "big"}, nil)
	if err != nil {
		t.Fatalf("CreatePlanFiltered hata verdi: %v", err)
	}
	if info.FileCount != 1 || info.TotalBytes != 1234 {
		t.Errorf("plan özeti yanlış: %+v", info)
	}
	if app.planPath == "" {
		t.Fatal("plan yolu kaydedilmeliydi")
	}
	if _, err := os.Stat(app.planPath); err != nil {
		t.Fatalf("plan dosyası bulunamadı: %v", err)
	}

	pending, err := app.PendingPlan()
	if err != nil || pending.FileCount != 1 {
		t.Errorf("bekleyen plan yanlış: %+v err=%v", pending, err)
	}

	planDirPath := filepath.Dir(app.planPath)
	planFile := app.planPath
	app.DiscardPlan()
	if app.planPath != "" {
		t.Error("DiscardPlan sonrası planPath boş olmalıydı")
	}
	if _, err := os.Stat(planFile); !os.IsNotExist(err) {
		t.Errorf("DiscardPlan plan dosyasını kaldırmalıydı, stat err=%v", err)
	}
	if _, err := os.Stat(planDirPath); err != nil {
		t.Errorf("DiscardPlan durum dizinini bırakmalıydı (sonraki plan yazılabilmeli), stat err=%v", err)
	}
}

func TestPendingPlanNoneAndVanished(t *testing.T) {
	info, err := (&App{}).PendingPlan()
	if err != nil || info.FileCount != 0 {
		t.Errorf("plansız başlangıç boş dönmeliydi: %+v err=%v", info, err)
	}

	app := &App{planPath: filepath.Join(t.TempDir(), "alt", "plan.tsv")}
	if _, err := app.PendingPlan(); err == nil {
		t.Fatal("silinmiş plan dosyası hata vermeliydi")
	}
	if app.planPath != "" {
		t.Error("kaybolan plan sonrası planPath temizlenmeliydi")
	}
}

func TestApplyPlanWithoutPlan(t *testing.T) {
	if _, err := (&App{}).ApplyPlan(); err == nil ||
		!strings.Contains(err.Error(), "Önce plan oluşturun") {
		t.Errorf("plansız ApplyPlan reddedilmeliydi, gelen: %v", err)
	}
}

func TestCreatePlanFromPaths(t *testing.T) {
	state := t.TempDir()
	t.Setenv("XDG_STATE_HOME", state)
	home := t.TempDir()
	t.Setenv("HOME", home)
	victim := writeVictim(t, home, "buyuyen.bin", 2048)
	outside := writeVictim(t, t.TempDir(), "disarida.bin", 10)

	script, err := filepath.Abs(filepath.Join("..", "guvenli-temizlik.sh"))
	if err != nil {
		t.Fatal(err)
	}
	app := &App{scriptPath: script}

	if _, err := (&App{}).CreatePlanFromPaths([]string{victim}); !errors.Is(err, errScriptMissing) {
		t.Fatalf("betik yokken errScriptMissing bekleniyordu, gelen: %v", err)
	}

	info, err := app.CreatePlanFromPaths([]string{outside, victim, victim, home})
	if err != nil {
		t.Fatalf("CreatePlanFromPaths hata verdi: %v", err)
	}
	if info.FileCount != 1 || info.TotalBytes != 2048 {
		t.Errorf("plan özeti yanlış: %+v", info)
	}
	if len(info.Steps) != 1 || info.Steps[0].ID != "big" ||
		len(info.Steps[0].Paths) != 1 || info.Steps[0].Paths[0] != victim {
		t.Errorf("plan adımı yanlış: %+v", info.Steps)
	}
	data, err := os.ReadFile(app.planPath)
	if err != nil {
		t.Fatal(err)
	}
	lines := strings.Split(strings.TrimSpace(string(data)), "\n")
	if len(lines) != 4 || lines[0] != "# guvenli-temizlik plan v1" ||
		lines[1] != "home\t"+filepath.Clean(home) {
		t.Fatalf("plan başlığı yanlış:\n%s", data)
	}
	row := strings.Split(lines[3], "\t")
	if len(row) != 11 || row[0] != "big" || row[1] != "-" || row[2] != victim {
		t.Errorf("plan satırı yanlış: %q", lines[3])
	}
	if _, err := app.CreatePlanFromPaths([]string{outside}); err == nil {
		t.Error("yalnızca geçersiz yollar hata vermeliydi")
	}
}

func TestCreatePlanFromDirectory(t *testing.T) {
	state := t.TempDir()
	t.Setenv("XDG_STATE_HOME", state)
	home := t.TempDir()
	t.Setenv("HOME", home)

	dir := filepath.Join(home, "eski_klasor")
	sub := filepath.Join(dir, "alt")
	if err := os.MkdirAll(sub, 0o755); err != nil {
		t.Fatal(err)
	}
	topFile := writeVictim(t, dir, "bir.bin", 128)
	subFile := writeVictim(t, sub, "iki.bin", 64)
	outsideDir := t.TempDir()
	outsideFile := writeVictim(t, outsideDir, "disarida.bin", 16)
	if err := os.Symlink(outsideFile, filepath.Join(dir, "dosya_bagi")); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(outsideDir, filepath.Join(dir, "dizin_bagi")); err != nil {
		t.Fatal(err)
	}

	script, err := filepath.Abs(filepath.Join("..", "guvenli-temizlik.sh"))
	if err != nil {
		t.Fatal(err)
	}
	app := &App{scriptPath: script}

	info, err := app.CreatePlanFromPaths([]string{"eski_klasor"})
	if err != nil {
		t.Fatalf("dizin planlanamadı: %v", err)
	}
	if info.FileCount != 2 || info.TotalBytes != 192 || info.DirCount != 2 {
		t.Errorf("dizin plan özeti yanlış: %+v", info)
	}
	data, err := os.ReadFile(app.planPath)
	if err != nil {
		t.Fatal(err)
	}
	text := string(data)
	for _, want := range []string{
		"big\t-\t" + topFile + "\t",
		"big\t-\t" + subFile + "\t",
		"# rmdir\t" + sub,
		"# rmdir\t" + dir,
	} {
		if !strings.Contains(text, want) {
			t.Errorf("planda beklenen satır yok: %q\n%s", want, text)
		}
	}
	if strings.Index(text, "# rmdir\t"+sub) > strings.Index(text, "# rmdir\t"+dir) {
		t.Errorf("alt dizin üst dizinden önce gelmeli:\n%s", text)
	}
	for _, unwanted := range []string{"dosya_bagi", "dizin_bagi", outsideDir} {
		if strings.Contains(text, unwanted) {
			t.Errorf("sembolik bağlantı ya da dış yol plana girmemeli: %s", unwanted)
		}
	}
	if len(info.Directories) != 2 || info.Directories[0] != sub || info.Directories[1] != dir {
		t.Errorf("plan dizin listesi yanlış: %v", info.Directories)
	}

	empty := filepath.Join(home, "bos_klasor")
	if err := os.Mkdir(empty, 0o755); err != nil {
		t.Fatal(err)
	}
	info, err = app.CreatePlanFromPaths([]string{empty})
	if err != nil {
		t.Fatalf("boş dizin planlanamadı: %v", err)
	}
	if info.FileCount != 0 || info.DirCount != 1 || len(info.Directories) != 1 ||
		info.Directories[0] != empty {
		t.Errorf("boş dizin planı yanlış: %+v", info)
	}
}

func TestStepsAndCategoriesSanity(t *testing.T) {
	app := &App{}
	cats := app.GetCategories()
	if len(cats) != 5 {
		t.Fatalf("5 kategori bekleniyordu, gelen: %d", len(cats))
	}
	seen := map[string]bool{}
	for _, c := range cats {
		if c.ID == "" || c.Label == "" || seen[c.ID] {
			t.Errorf("kategori bozuk/tekrarlı: %+v", c)
		}
		seen[c.ID] = true
	}

	steps := app.GetAvailableSteps()
	if len(steps) != 15 {
		t.Fatalf("15 adım bekleniyordu, gelen: %d", len(steps))
	}
	seen = map[string]bool{}
	for _, s := range steps {
		if s.ID == "" || s.Label == "" || seen[s.ID] {
			t.Errorf("adım bozuk/tekrarlı: %+v", s)
		}
		seen[s.ID] = true
		switch s.Semantics {
		case SemanticsRedownloadable, SemanticsRealDelete, SemanticsCommandRemove, SemanticsUserFile:
		default:
			t.Errorf("adımın semantiği tanımsız: %+v", s)
		}
		if s.Semantics == SemanticsNeverTouch {
			t.Errorf("asla-dokunulmaz bir adım seçilebilir olamaz: %+v", s)
		}
		if (s.ID == "dup" || s.ID == "big") && s.Semantics != SemanticsUserFile {
			t.Errorf("dup/big kullanıcı dosyası semantiğinde olmalı: %+v", s)
		}
	}
	for _, id := range planSteps {
		if !seen[id] || !isPlanStep(id) {
			t.Errorf("plan adımı listede olmalıydı: %s", id)
		}
	}
	if isPlanStep("apt") || isPlanStep("") {
		t.Error("yalnızca dup/big plan adımıdır")
	}
}

// discardPlan yalnızca plan dosyalarını siler; durum dizini kalır. Aksi
// hâlde MkdirAll sonrası discardPlan dizini kaldırır ve betik planı yazamaz.
func TestDiscardPlanKeepsStateDir(t *testing.T) {
	base := t.TempDir()
	t.Setenv("XDG_STATE_HOME", base)
	stateDir := filepath.Join(base, "guvenli-temizlik-ui")
	if err := os.MkdirAll(stateDir, 0o700); err != nil {
		t.Fatal(err)
	}
	planPath := filepath.Join(stateDir, planFileName)
	tempPath := filepath.Join(stateDir, planTempName)
	for _, p := range []string{planPath, tempPath} {
		if err := os.WriteFile(p, []byte("x"), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	a := &App{planPath: planPath}
	a.discardPlan()
	if a.planPath != "" {
		t.Fatal("planPath temizlenmeli")
	}
	if _, err := os.Stat(stateDir); err != nil {
		t.Fatalf("durum dizini kalmalı: %v", err)
	}
	for _, p := range []string{planPath, tempPath} {
		if _, err := os.Stat(p); !os.IsNotExist(err) {
			t.Fatalf("plan dosyası silinmeli: %s", p)
		}
	}
}

func TestReadPlanDiffHeader(t *testing.T) {
	home := t.TempDir()
	victim := writeVictim(t, home, "planli.bin", 4096)
	planPath := filepath.Join(t.TempDir(), "plan.tsv")
	content := "# guvenli-temizlik plan v1\n" +
		"home\t" + home + "\n" +
		"created\t2026-01-03 09:00:00\n" +
		"# durum: yazildi\n" +
		"# ozet\tkosu=0\tsatir=1\tsilinen=0\teski=0\tatlan=0\thata=0\tzaman=2026-01-03 09:00:00\n" +
		"# fark_oncesi\t2026-01-01 10:00:00\n" +
		"# fark\teklenen=2\teklenen_bayt=3000\tcikan=1\tcikan_bayt=500\tdegisen=1\n" +
		"big\t-\t" + victim + "\t1\t2\t4096\t4\t5\t6\t7\t8\n"
	if err := os.WriteFile(planPath, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	info, err := readPlan(planPath)
	if err != nil {
		t.Fatal(err)
	}
	if info.DiffAdded != 2 || info.DiffAddedBytes != 3000 || info.DiffRemoved != 1 || info.DiffRemovedBytes != 500 || info.DiffChanged != 1 {
		t.Errorf("plan farkı yanlış ayrıştırıldı: %+v", info)
	}
	if info.DiffPrevCreated != "2026-01-01 10:00:00" {
		t.Errorf("önceki plan zamanı yanlış: %q", info.DiffPrevCreated)
	}
}

func TestReadPlanLifecycleSummary(t *testing.T) {
	home := t.TempDir()
	victim := writeVictim(t, home, "planli.bin", 4096)
	planPath := filepath.Join(t.TempDir(), "plan.tsv")
	content := "# guvenli-temizlik plan v1\n" +
		"home\t" + home + "\n" +
		"created\t2026-01-01 10:00:00\n" +
		"# durum: yarim\n" +
		"# ozet\tkosu=2\tsatir=5\tsilinen=3\teski=1\tatlan=1\thata=1\tzaman=2026-01-02 11:00:00\n" +
		"big\t-\t" + victim + "\t1\t2\t4096\t4\t5\t6\t7\t8\n"
	if err := os.WriteFile(planPath, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}
	info, err := readPlan(planPath)
	if err != nil {
		t.Fatal(err)
	}
	if info.Status != "yarim" || info.Runs != 2 || info.Deleted != 3 || info.Stale != 1 || info.Skipped != 1 || info.Failed != 1 {
		t.Errorf("yaşam döngüsü özeti yanlış ayrıştırıldı: %+v", info)
	}
	if info.LastRun != "2026-01-02 11:00:00" {
		t.Errorf("son koşu zamanı yanlış: %+v", info)
	}
	// PendingPlan çıktısı özeti kullanıcıya göstermelidir.
	app := &App{planPath: planPath}
	pending, err := app.PendingPlan()
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(pending.Output, "durumu: yarim") || !strings.Contains(pending.Output, "3 silinen") {
		t.Errorf("pending çıktısı özeti içermiyor: %q", pending.Output)
	}
}

func TestNewAppStartupRestoresPlan(t *testing.T) {
	state := t.TempDir()
	t.Setenv("XDG_STATE_HOME", state)
	dir := filepath.Join(state, "guvenli-temizlik-ui")
	if err := os.MkdirAll(dir, 0o700); err != nil {
		t.Fatal(err)
	}
	writePlan(t, dir, planLine("big", "-", filepath.Join(dir, "aday.bin"), 10))
	temp := filepath.Join(dir, planTempName)
	if err := os.WriteFile(temp, []byte("yarım"), 0o600); err != nil {
		t.Fatal(err)
	}

	app := NewApp()
	if app == nil {
		t.Fatal("NewApp nil döndürdü")
	}
	ctx := context.Background()
	app.startup(ctx)
	if app.ctx != ctx {
		t.Error("startup ctx saklamalıydı")
	}
	if app.planPath != filepath.Join(dir, planFileName) {
		t.Errorf("bekleyen plan geri yüklenmeliydi, gelen planPath=%q", app.planPath)
	}
	if _, err := os.Stat(temp); !os.IsNotExist(err) {
		t.Errorf("yarım plan geçicisi startup'ta silinmeliydi, stat err=%v", err)
	}
	if app.scriptPath == "" || filepath.Base(app.scriptPath) != "guvenli-temizlik.sh" {
		t.Errorf("betik yolu çözülemedi: %q", app.scriptPath)
	}
}

func TestResolveScriptPathFindsRepoScript(t *testing.T) {
	p := resolveScriptPath()
	if p == "" {
		t.Fatal("repo düzeninde betik bulunmalıydı")
	}
	if !filepath.IsAbs(p) {
		t.Errorf("mutlak yol bekleniyordu: %q", p)
	}
	if _, err := os.Stat(p); err != nil {
		t.Errorf("çözülen betik yok: %v", err)
	}
}

func TestRestorePlanWithoutPlanAndShutdownTempCleanup(t *testing.T) {
	state := t.TempDir()
	t.Setenv("XDG_STATE_HOME", state)
	dir := filepath.Join(state, "guvenli-temizlik-ui")
	if err := os.MkdirAll(dir, 0o700); err != nil {
		t.Fatal(err)
	}
	app := &App{}
	app.restorePlan()
	if app.planPath != "" {
		t.Errorf("plan yokken planPath boş kalmalıydı: %q", app.planPath)
	}

	plan := writePlan(t, dir, planLine("big", "-", filepath.Join(dir, "aday.bin"), 10))
	temp := filepath.Join(dir, planTempName)
	if err := os.WriteFile(temp, []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	app.shutdown(context.Background())
	if _, err := os.Stat(temp); !os.IsNotExist(err) {
		t.Errorf("shutdown yalnızca geçici planı silmeliydi, stat err=%v", err)
	}
	if _, err := os.Stat(plan); err != nil {
		t.Errorf("shutdown bekleyen planı silmemeliydi: %v", err)
	}
}

func TestDryRunCleanupWrapperArgs(t *testing.T) {
	app := &App{scriptPath: writeArgsStub(t)}
	out, err := app.DryRunCleanup([]string{"apt"})
	if err != nil {
		t.Fatalf("DryRunCleanup hata verdi: %v", err)
	}
	flat := strings.Join(strings.Fields(out), " ")
	if !strings.Contains(flat, "--dry-run --sadece apt") {
		t.Errorf("sarmalayıcı --sadece geçmeliydi:\n%s", out)
	}
	if strings.Contains(flat, "--kategori") {
		t.Errorf("sarmalayıcı kategori geçmemeliydi:\n%s", out)
	}
}

func TestCreatePlanWrapperFlow(t *testing.T) {
	state := t.TempDir()
	t.Setenv("XDG_STATE_HOME", state)
	dir := t.TempDir()
	victim := writeVictim(t, dir, "aday.bin", 1234)
	app := &App{scriptPath: writePlanStub(t, victim, 1234)}

	info, err := app.CreatePlan([]string{"big"})
	if err != nil {
		t.Fatalf("CreatePlan hata verdi: %v", err)
	}
	if info.FileCount != 1 || info.TotalBytes != 1234 {
		t.Errorf("plan özeti yanlış: %+v", info)
	}
	if app.planPath == "" {
		t.Fatal("plan yolu kaydedilmeliydi")
	}
}

func TestApplyPlanSuccessDiscardsPlan(t *testing.T) {
	dir := t.TempDir()
	victim := writeVictim(t, dir, "aday.bin", 10)
	plan := writePlan(t, dir, planLine("big", "-", victim, 10))
	app := &App{scriptPath: writeArgsStub(t), planPath: plan}

	out, err := app.ApplyPlan()
	if err != nil {
		t.Fatalf("ApplyPlan hata verdi: %v", err)
	}
	if !strings.Contains(out, "--apply") {
		t.Errorf("betik --apply ile çağrılmalıydı:\n%s", out)
	}
	if app.planPath != "" {
		t.Error("başarılı uygulamada plan bırakılmamalıydı")
	}
	if _, err := os.Stat(plan); !os.IsNotExist(err) {
		t.Errorf("plan dosyası silinmeliydi, stat err=%v", err)
	}
}

func TestApplyPlanMissingFileDiscards(t *testing.T) {
	app := &App{scriptPath: writeArgsStub(t),
		planPath: filepath.Join(t.TempDir(), "yok.tsv")}
	_, err := app.ApplyPlan()
	if err == nil || !strings.Contains(err.Error(), "bulunamadı") {
		t.Fatalf("kayıp plan anlaşılır hatayla dönmeliydi, gelen: %v", err)
	}
	if app.planPath != "" {
		t.Error("kayıp plan bırakılmamalıydı")
	}
}

func TestReadIslemGunluguSummary(t *testing.T) {
	path := filepath.Join(t.TempDir(), "islem.tsv")
	body := "# durum\tsuruyor\n" +
		"# kaynak\tplan\n" +
		"# baslangic\t2026-01-01 10:00:00\n" +
		"secildi\tbig\t/ev/a\t\n" +
		"basladi\tbig\t/ev/a\t\n" +
		"bitti\tbig\t/ev/a\tok\n" +
		"secildi\tbig\t/ev/b\t\n" +
		"hata\tbig\t/ev/b\tizin yok\n" +
		"secildi\tdup\t/ev/c\t\n" +
		"basladi\tdup\t/ev/d\t\n"
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	status, text := readIslemGunlugu(path)
	if status != "suruyor" {
		t.Errorf("durum yanlış: %q", status)
	}
	for _, want := range []string{
		"Kaynak: plan",
		"Günlük durumu: suruyor",
		"Sayım: bitti=1 atlandi=0 hata=1 bekliyor=2 kesintide=1 toplam=4",
		"UYARI: 1 adım 'başladı' durumunda kaldı",
		"[HATA] big  /ev/b  izin yok",
		"Tamamlanan: 1 yol.",
	} {
		if !strings.Contains(text, want) {
			t.Errorf("günlük metninde bulunamadı: %q\n--- metin ---\n%s", want, text)
		}
	}
	if s2, t2 := readIslemGunlugu(filepath.Join(t.TempDir(), "yok.tsv")); s2 != "" || t2 != "" {
		t.Errorf("kayıp günlük boş dönmeliydi: %q %q", s2, t2)
	}
}

func TestReadStepRuns(t *testing.T) {
	path := filepath.Join(t.TempDir(), "islem-gunlugu-adimlar.tsv")
	body := "# islem-gunlugu\t2\n" +
		"basladi\tapt\t2026-12-20 10:00:00\t\n" +
		"bitti\tapt\t2026-12-20 10:00:05\tkazanç 12 MB\n" +
		"basladi\tdocker\t2026-12-21 09:00:00\t\n" +
		"hata\tdocker\t2026-12-21 09:00:10\tçıkış kodu 1; kazanç ölçülemedi\n" +
		"atlandi\tnpm\t2026-12-22 08:00:00\t0 B\n" +
		"basladi\tpip\t2026-12-23 07:00:00\t\n" +
		"garip-satir\tbogus\tx\ty\n" +
		"kopuk\n" +
		"bitti\tnpm\t2026-12-23 08:00:00\tkazanç 3 MB\n" +
		"hata\tjournal\t2026-12-24 09:00:00\tG4:1:-\n" +
		"bitti\tcache\t2026-12-24 09:05:00\tG6:2500\n"
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	runs := readStepRuns(path)
	if got := runs["apt"]; got.Status != "bitti" || !strings.Contains(got.Detail, "12 MB") {
		t.Errorf("apt yanlış: %+v", got)
	}
	if got := runs["docker"]; got.Status != "hata" || got.Detail == "" {
		t.Errorf("docker yanlış: %+v", got)
	}
	if got := runs["journal"]; got.Status != "hata" || got.Detail != "G4:1:-" {
		t.Errorf("journal kodlu ayrıntı aynen geçmeli: %+v", got)
	}
	if got := runs["cache"]; got.Status != "bitti" || got.Detail != "G6:2500" {
		t.Errorf("cache kodlu ayrıntı aynen geçmeli: %+v", got)
	}
	if got := runs["pip"]; got.Status != "basladi" {
		t.Errorf("pip basladi kalmalı (kesinti): %+v", got)
	}
	if got := runs["npm"]; got.Status != "bitti" {
		t.Errorf("npm bitti olmalı (atlandiyi ezdi): %+v", got)
	}
	if _, ok := runs["bogus"]; ok {
		t.Error("bilinmeyen durum kayda geçmemeli")
	}
	if got := readStepRuns(filepath.Join(t.TempDir(), "yok.tsv")); len(got) != 0 {
		t.Errorf("kayıp günlük boş dönmeliydi: %v", got)
	}
}

func TestIslemAyrintiMetni(t *testing.T) {
	cases := []struct{ in, durum, want string }{
		{"I1", "atlandi", "kök dışında"},
		{"I7", "atlandi", "plandan sonra değişmiş"},
		{"I12", "hata", "silinemedi"},
		{"I14", "basladi", "silme"},
		{"I9:6000", "bitti", "silindi (6000 bayt)"},
		{"I10:42", "bitti", "çöp kutusuna taşındı (42 bayt)"},
		{"I15:-", "secildi", "seçildi (ölçülemedi)"},
		{"I15:6000", "secildi", "seçildi (6000 bayt)"},
		// Eski serbest metin aynen geçer (geriye dönüklük).
		{"plandan_sonra_degismis", "atlandi", "plandan_sonra_degismis"},
		{"silindi 1,2 MB", "bitti", "silindi 1,2 MB"},
		{"izin yok", "hata", "izin yok"},
		// Katı alan sayısı: bozuk kod ham gösterilir.
		{"I9", "bitti", "I9"},
		{"I1:5", "atlandi", "I1:5"},
		{"I99", "atlandi", "I99"},
		{"I9:abc", "bitti", "I9:abc"},
		{"I9:1:2", "bitti", "I9:1:2"},
		// İşaretli yük ham kalır (CLI ile aynı kural).
		{"I9:-1", "bitti", "I9:-1"},
		{"I9:+1", "bitti", "I9:+1"},
		// Durum-kod eşleşmezliği ham kalır: hata satırında "silindi" yok.
		{"I9:1024", "hata", "I9:1024"},
		{"I12", "bitti", "I12"},
		{"", "bitti", ""},
	}
	for _, c := range cases {
		if got := islemAyrintiMetni(c.in, c.durum); got != c.want {
			t.Errorf("islemAyrintiMetni(%q,%q) = %q, beklenen %q", c.in, c.durum, got, c.want)
		}
	}
}

func TestReadIslemGunluguCodedDetails(t *testing.T) {
	path := filepath.Join(t.TempDir(), "islem.tsv")
	body := "# durum\tsuruyor\n" +
		"# kaynak\tplan\n" +
		"secildi\tbig\t/ev/a\tI15:6000\n" +
		"hata\tbig\t/ev/b\tI12\n" +
		"atlandi\tdup\t/ev/c\tplandan_sonra_degismis\n" +
		"basladi\tdup\t/ev/d\tI14\n"
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	_, text := readIslemGunlugu(path)
	for _, want := range []string{
		"[KALDI] big  /ev/a  seçildi (6000 bayt)",
		"[HATA] big  /ev/b  silinemedi",
		"[KALDI] dup  /ev/d  silme",
	} {
		if !strings.Contains(text, want) {
			t.Errorf("kodlu ayrıntı metinde bulunamadı: %q\n--- metin ---\n%s", want, text)
		}
	}
	if strings.Contains(text, "I12") || strings.Contains(text, "I15:") {
		t.Errorf("ham kod metne sızmamalıydı:\n%s", text)
	}
}

// FuzzReadPlan (8): plan ayrıştırıcısı rastgele girdide paniklememeli
// ve yapısal değişmezler korunmalı (adım kümesi, Paths/Sizes eşitliği,
// toplamların adım toplamlarıyla tutarlılığı). Tohumlar normal
// `go test` koşusunda birim test olarak koşulur; geniş tarama:
// go test -run FuzzReadPlan -fuzz FuzzReadPlan -fuzztime 60s
func FuzzReadPlan(f *testing.F) {
	f.Add("big\t-\t/tmp/x\t1\t2\t100\t3\t4\t5\t6\t7\n")
	f.Add("# durum: hazir\n# ozet\tkosu=1\tsilinen=2\n")
	f.Add("# fark\teklenen=1\tcikan_bayt=-9\nbig\t-\t/tmp/yok\t1\t2\t3\n")
	f.Add("")
	f.Add("garbage\t\x01\t\xff\n")
	f.Add("# rmdir\t/tmp/d\n# fark_oncesi\t/tmp/eski\n")
	f.Fuzz(func(t *testing.T, data string) {
		path := filepath.Join(t.TempDir(), "plan.tsv")
		if err := os.WriteFile(path, []byte(data), 0o600); err != nil {
			t.Fatal(err)
		}
		info, _ := readPlan(path)
		totalCount := 0
		var totalBytes int64
		for _, st := range info.Steps {
			if !isPlanStep(st.ID) {
				t.Errorf("plan dışı adım kabul edildi: %q", st.ID)
			}
			if len(st.Paths) != len(st.Sizes) {
				t.Errorf("Paths/Sizes uzunlukları ayrışıyor: %d/%d", len(st.Paths), len(st.Sizes))
			}
			if len(st.Paths) > planPathLimit {
				t.Errorf("yol sınırı aşıldı: %d", len(st.Paths))
			}
			if st.Count < len(st.Paths) {
				t.Errorf("Count Paths'ten küçük: %d < %d", st.Count, len(st.Paths))
			}
			totalCount += st.Count
			totalBytes += st.Bytes
		}
		if info.FileCount != totalCount {
			t.Errorf("FileCount tutarsız: %d != %d", info.FileCount, totalCount)
		}
		if info.TotalBytes != totalBytes {
			t.Errorf("TotalBytes tutarsız: %d != %d", info.TotalBytes, totalBytes)
		}
	})
}
