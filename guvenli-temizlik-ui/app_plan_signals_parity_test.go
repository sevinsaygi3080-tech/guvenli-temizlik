package main

import (
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
)

// Bu dosya, arayüzün candidateSignals/candidateRecommendation ile betiğin
// candidate_signals/candidate_recommendation işlevleri arasındaki pariteyi
// ölçer. Betik, sinyal kurallarının başvurduğu baş (birincil) uçtur; arayüz
// aynı kuralları uygular. Parite testi, iki uçtan da aynı fixture'ları
// çalıştırıp çıktıları birebir karşılaştırır; böylece sınıf/yaş/kopya/öneri
// kaymaları sessizce ürün hatası olarak kalmaz.
//
// Çalıştırma: cd guvenli-temizlik-ui && go test . (CI "Go tests (UI)" adımı).

type signalFixture struct {
	path    string
	copies  string
	label   string
	sameDir string // "1" ise aynı klasör sinyali
}

// extractShellFunction, betikteki üst seviye işlev gövdesini ayıklar.
// İşlev adı "ad() {" biçiminde başlar ve sütun 0'daki "}" satırıyla biter.
func extractShellFunction(t *testing.T, src, name string) string {
	t.Helper()
	data, err := os.ReadFile(src)
	if err != nil {
		t.Fatalf("betik okunamadı: %v", err)
	}
	lines := strings.Split(string(data), "\n")
	start := name + "() {"
	var out []string
	inFunc := false
	for _, ln := range lines {
		if !inFunc {
			if strings.HasPrefix(ln, start) {
				inFunc = true
				out = append(out, ln)
			}
			continue
		}
		out = append(out, ln)
		if ln == "}" {
			return strings.Join(out, "\n")
		}
	}
	t.Fatalf("%s işlevi betikte bulunamadı", name)
	return ""
}

func shellQuote(s string) string {
	return "'" + strings.ReplaceAll(s, "'", `'\''`) + "'"
}

// runShellSignals, verilen fixture'lar için betiktekileri çağırır ve
// her satırda "sinyal\töneri" döndürür. Çıktı, Go tarafıyla karşılaştırılır.
func runShellSignals(t *testing.T, src, home string, fixtures []signalFixture) ([]string, []string) {
	t.Helper()
	funcs := extractShellFunction(t, src, "candidate_signals") + "\n" +
		extractShellFunction(t, src, "candidate_recommendation") + "\n"

	dir := t.TempDir()
	scriptPath := filepath.Join(dir, "parity.sh")
	fixturesPath := filepath.Join(dir, "fixtures.tsv")

	var fb strings.Builder
	for _, f := range fixtures {
		fmt.Fprintf(&fb, "%s\t%s\t%s\t%s\n", f.path, f.copies, f.label, f.sameDir)
	}
	if err := os.WriteFile(fixturesPath, []byte(fb.String()), 0o600); err != nil {
		t.Fatal(err)
	}

	var sb strings.Builder
	sb.WriteString("#!/usr/bin/env bash\n")
	sb.WriteString("set -uo pipefail\n")
	sb.WriteString("export HOME=" + shellQuote(home) + "\n")
	sb.WriteString(funcs)
	sb.WriteString("while IFS=$'\\t' read -r path copies label sameDir; do\n")
	sb.WriteString("  [ -n \"$path\" ] || continue\n")
	sb.WriteString("  sig=$(candidate_signals \"$path\" \"$copies\" \"$label\" \"$sameDir\")\n")
	sb.WriteString("  rec=$(candidate_recommendation \"$sig\")\n")
	sb.WriteString("  printf '%s\\t%s\\n' \"$sig\" \"$rec\"\n")
	sb.WriteString("done < \"$1\"\n")
	if err := os.WriteFile(scriptPath, []byte(sb.String()), 0o700); err != nil {
		t.Fatal(err)
	}

	cmd := exec.Command("bash", scriptPath, fixturesPath)
	cmd.Env = append(os.Environ(), "HOME="+home)
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("shell parite betiği başarısız: %v\n%s", err, out)
	}
	lines := strings.Split(strings.TrimRight(string(out), "\n"), "\n")
	sigs := make([]string, 0, len(fixtures))
	recs := make([]string, 0, len(fixtures))
	for _, ln := range lines {
		if ln == "" {
			continue
		}
		sig, rec, ok := strings.Cut(ln, "\t")
		if !ok {
			t.Fatalf("shell çıktı satırı ayrıştırılamadı: %q", ln)
		}
		sigs = append(sigs, sig)
		recs = append(recs, rec)
	}
	if len(sigs) != len(fixtures) {
		t.Fatalf("shell çıktı satırı %d, beklenen %d", len(sigs), len(fixtures))
	}
	return sigs, recs
}

// runShellRecommendations, sinyal cümleleri için betikteki
// candidate_recommendation çıktısını döndürür.
func runShellRecommendations(t *testing.T, src, home string, signals []string) []string {
	t.Helper()
	fn := extractShellFunction(t, src, "candidate_recommendation")

	dir := t.TempDir()
	scriptPath := filepath.Join(dir, "rec.sh")
	inPath := filepath.Join(dir, "signals.txt")
	if err := os.WriteFile(inPath, []byte(strings.Join(signals, "\n")+"\n"), 0o600); err != nil {
		t.Fatal(err)
	}

	var sb strings.Builder
	sb.WriteString("#!/usr/bin/env bash\n")
	sb.WriteString("set -uo pipefail\n")
	sb.WriteString("export HOME=" + shellQuote(home) + "\n")
	sb.WriteString(fn + "\n")
	sb.WriteString("while IFS= read -r sig; do\n")
	sb.WriteString("  printf '%s\\t%s\\n' \"$sig\" \"$(candidate_recommendation \"$sig\")\"\n")
	sb.WriteString("done < \"$1\"\n")
	if err := os.WriteFile(scriptPath, []byte(sb.String()), 0o700); err != nil {
		t.Fatal(err)
	}

	cmd := exec.Command("bash", scriptPath, inPath)
	cmd.Env = append(os.Environ(), "HOME="+home)
	out, err := cmd.CombinedOutput()
	if err != nil {
		t.Fatalf("shell öneri betiği başarısız: %v\n%s", err, out)
	}
	var recs []string
	for _, ln := range strings.Split(strings.TrimRight(string(out), "\n"), "\n") {
		if ln == "" {
			continue
		}
		_, rec, ok := strings.Cut(ln, "\t")
		if !ok {
			t.Fatalf("shell öneri satırı ayrıştırılamadı: %q", ln)
		}
		recs = append(recs, rec)
	}
	if len(recs) != len(signals) {
		t.Fatalf("shell öneri satırı %d, beklenen %d", len(recs), len(signals))
	}
	return recs
}

func TestShellGoSignalParity(t *testing.T) {
	if _, err := exec.LookPath("bash"); err != nil {
		t.Skip("bash bulunamadı")
	}
	src := filepath.Join("..", "guvenli-temizlik.sh")
	if _, err := os.Stat(src); err != nil {
		t.Skipf("betik bulunamadı: %v", err)
	}

	home := t.TempDir()
	t.Setenv("HOME", home)

	writeFile := func(rel string, ageDays int) string {
		t.Helper()
		p := filepath.Join(home, rel)
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte("x"), 0o644); err != nil {
			t.Fatal(err)
		}
		if ageDays > 0 {
			when := time.Now().Add(-time.Duration(ageDays) * 24 * time.Hour)
			if err := os.Chtimes(p, when, when); err != nil {
				t.Fatal(err)
			}
		}
		return p
	}

	cachePip := writeFile(filepath.Join(".cache", "pip", "x.bin"), 10)
	npmCache := writeFile(filepath.Join(".npm", "_cacache", "x"), 10)
	goMod := writeFile(filepath.Join("go", "pkg", "mod", "x"), 10)
	download := writeFile(filepath.Join("Downloads", "kurulum.iso"), 0)
	upload := writeFile(filepath.Join("Uploads", "y.iso"), 0)
	turkishDownload := writeFile(filepath.Join("İndirilenler", "z.iso"), 0)
	m2 := writeFile(filepath.Join(".m2", "repository", "x"), 5)
	gradle := writeFile(filepath.Join(".gradle", "caches", "x"), 5)
	cargo := writeFile(filepath.Join(".cargo", "registry", "x"), 5)
	pnpm := writeFile(filepath.Join(".local", "share", "pnpm", "store", "x"), 5)
	rustup := writeFile(filepath.Join(".rustup", "toolchains", "x"), 5)
	deepCache := writeFile(filepath.Join("a", ".cache", "b", "x"), 5)
	deepGo := writeFile(filepath.Join("a", "go", "pkg", "mod", "x"), 5)
	plain := writeFile("ev.bin", 0)
	hardlink := filepath.Join(home, "ev2.bin")
	if err := os.Link(plain, hardlink); err != nil {
		t.Fatal(err)
	}

	protected := writeFile(filepath.Join("korumali", "gizli.bin"), 0)
	if err := os.Chmod(filepath.Join(home, "korumali"), 0o555); err != nil {
		t.Fatal(err)
	}
	defer os.Chmod(filepath.Join(home, "korumali"), 0o755)
	protectedLink := filepath.Join(home, "korumali-link", "gizli.bin")
	if err := os.Symlink(filepath.Join(home, "korumali"), filepath.Join(home, "korumali-link")); err != nil {
		t.Fatal(err)
	}

	projeDir := filepath.Join(home, "proje")
	if err := os.MkdirAll(projeDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(projeDir, "package.json"), []byte("{}"), 0o644); err != nil {
		t.Fatal(err)
	}
	project := writeFile(filepath.Join("proje", "video.mp4"), 0)

	outsideDir := t.TempDir()
	outside := filepath.Join(outsideDir, "dis.bin")
	if err := os.WriteFile(outside, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	outsideCache := filepath.Join(outsideDir, ".cache", "pip", "x.bin")
	if err := os.MkdirAll(filepath.Dir(outsideCache), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(outsideCache, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}

	fixtures := []signalFixture{
		{cachePip, "0", "kopya", "0"},
		{npmCache, "0", "kopya", "0"},
		{goMod, "0", "kopya", "0"},
		{download, "0", "kopya", "0"},
		{upload, "0", "kopya", "0"},
		{turkishDownload, "0", "kopya", "0"},
		{m2, "0", "kopya", "0"},
		{gradle, "0", "kopya", "0"},
		{cargo, "0", "kopya", "0"},
		{pnpm, "0", "kopya", "0"},
		{rustup, "0", "kopya", "0"},
		{deepCache, "0", "kopya", "0"},
		{deepGo, "0", "kopya", "0"},
		{plain, "1", "kopya", "0"},
		{hardlink, "0", "kopya", "0"},
		{project, "3", "kopya", "0"},
		{plain, "2", "kopya", "1"},
		{home, "0", "kopya", "0"},
		{protected, "0", "kopya", "0"},
		{protectedLink, "0", "kopya", "0"},
		{"/var/log/journal/system@000.log", "0", "kopya", "0"},
		{"/var", "0", "kopya", "0"},
		{outside, "0", "kopya", "0"},
		{outsideCache, "0", "kopya", "0"},
		{"/var/log/.npm/_cacache/x", "0", "kopya", "0"},
	}

	goSigs := make([]string, len(fixtures))
	goRecs := make([]string, len(fixtures))
	for i, f := range fixtures {
		copies, err := strconv.Atoi(f.copies)
		if err != nil {
			t.Fatal(err)
		}
		goSigs[i] = candidateSignals(f.path, copies, f.label, f.sameDir == "1")
		goRecs[i] = candidateRecommendation(goSigs[i])
	}
	shellSigs, shellRecs := runShellSignals(t, src, home, fixtures)

	for i, f := range fixtures {
		if goSigs[i] != shellSigs[i] {
			fmt.Printf("::error::sinyal parite farkı fixture=%s shell=%q go=%q\n", f.path, shellSigs[i], goSigs[i])
			t.Errorf("sinyal parite farkı fixture=%s: shell=%q go=%q", f.path, shellSigs[i], goSigs[i])
		}
		if goRecs[i] != shellRecs[i] {
			fmt.Printf("::error::öneri parite farkı fixture=%s shell=%q go=%q\n", f.path, shellRecs[i], goRecs[i])
			t.Errorf("öneri parite farkı fixture=%s: shell=%q go=%q", f.path, shellRecs[i], goRecs[i])
		}
	}
	t.Logf("%d fixture için shell/Go sinyal ve öneri çıktıları karşılaştırıldı", len(fixtures))
}

func TestShellGoRecommendationParity(t *testing.T) {
	if _, err := exec.LookPath("bash"); err != nil {
		t.Skip("bash bulunamadı")
	}
	src := filepath.Join("..", "guvenli-temizlik.sh")
	if _, err := os.Stat(src); err != nil {
		t.Skipf("betik bulunamadı: %v", err)
	}

	home := t.TempDir()
	t.Setenv("HOME", home)
	signals := []string{
		"", "sistem", "sistem · yaş 3g", "sistem · paket izi",
		"sistemle-ilgisiz", "sistemle-ilgisiz · paket izi",
		"ev", "ev · yaş 10g", "ev · aynı klasör · 2 kopya",
		"indirme · kullanıcı yükleme", "indirme", "önbellek",
		"önbellek · paket izi", "proje", "proje · yaş 1g",
		"dış", "dış · yaş 1g",
		"ev · yetki yok", "ev · başka sahip · yetki yok",
		"önbellek · yetki yok", "ev · aynı klasör · yetki yok · 2 kopya",
		"sistem · yetki yok", "indirme · kullanıcı yükleme · yetki yok",
	}
	shellRecs := runShellRecommendations(t, src, home, signals)
	for i, sig := range signals {
		goRec := candidateRecommendation(sig)
		if goRec != shellRecs[i] {
			fmt.Printf("::error::öneri parite farkı sinyal=%q shell=%q go=%q\n", sig, shellRecs[i], goRec)
			t.Errorf("öneri parite farkı sinyal=%q: shell=%q go=%q", sig, shellRecs[i], goRec)
		}
	}
}
