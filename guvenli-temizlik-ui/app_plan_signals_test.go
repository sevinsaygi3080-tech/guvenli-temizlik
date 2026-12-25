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
	got := candidateSignals(cache, 0, "kopya", false)
	for _, want := range []string{"önbellek", "yaş 10g", "paket izi", "yeniden indirilebilir olabilir"} {
		if !strings.Contains(got, want) {
			t.Errorf("önbellek sinyali %q içermiyor: %s", want, got)
		}
	}

	download := filepath.Join(home, "Downloads", "kurulum.iso")
	writeSignalFile(t, download, 0)
	got = candidateSignals(download, 0, "kopya", false)
	if !strings.Contains(got, "indirme") {
		t.Errorf("indirme sınıfı yanlış: %s", got)
	}
	if !strings.Contains(got, "kullanıcı yükleme") {
		t.Errorf("kullanıcı yükleme etiketi yok: %s", got)
	}

	project := filepath.Join(home, "proje", "video.mp4")
	writeSignalFile(t, filepath.Join(home, "proje", "package.json"), 0)
	writeSignalFile(t, project, 0)
	if got := candidateSignals(project, 3, "kopya", false); !strings.Contains(got, "proje") || !strings.Contains(got, "3 kopya") {
		t.Errorf("proje/kopya sinyali yanlış: %s", got)
	}

	plain := filepath.Join(home, "ev.bin")
	writeSignalFile(t, plain, 0)
	got = candidateSignals(plain, 1, "kopya", false)
	if !strings.HasPrefix(got, "ev") || strings.Contains(got, "kopya") {
		t.Errorf("ev sınıfı yanlış: %s", got)
	}
	// Ev içi satırlara ayrı "sistemle ilgisi olmayan" eki yok (sınıf yeterli).
	if strings.Contains(got, "sistemle ilgisi olmayan") {
		t.Errorf("gereksiz sistemle ilgisi olmayan eki: %s", got)
	}

	// Aynı klasör sinyali
	got = candidateSignals(plain, 2, "kopya", true)
	if !strings.Contains(got, "aynı klasör") {
		t.Errorf("aynı klasör yok: %s", got)
	}

	// Ev dışı sistem yolu: sınıf yalnızca yol önekine bakar; CI'da /var/log'a
	// yazılamadığı için dosya oluşturmuyoruz (stat yoksa yaş sinyali de olmaz).
	sysPath := "/var/log/journal/system@000.log"
	if got := candidateSignals(sysPath, 0, "kopya", false); !strings.HasPrefix(got, "sistem") {
		t.Errorf("sistem sınıfı yanlış: %s", got)
	}

	// Ev dışı kullanıcı verisi (sistemle ilgisi olmayan)
	outside := filepath.Join(t.TempDir(), "dis.bin")
	writeSignalFile(t, outside, 0)
	if got := candidateSignals(outside, 0, "kopya", false); !strings.HasPrefix(got, "sistemle-ilgisiz") {
		t.Errorf("sistemle-ilgisiz sınıfı yanlış: %s", got)
	}
}

func TestCandidateRecommendation(t *testing.T) {
	cases := []struct {
		sig  string
		want string
	}{
		{"indirme · kullanıcı yükleme · yeniden indirilebilir olabilir", "silinebilir"},
		{"ev · aynı klasör · 2 kopya", "aynı klasör"},
		{"sistem", "önerilmez"},
		{"sistem · yaş 3g", "önerilmez"},
		{"sistemle-ilgisiz", "yer kaplayan"},
		{"ev · yetki yok", "yetki gerekli"},
		{"önbellek · yetki yok", "yetki gerekli"},
		{"sistem · yetki yok", "önerilmez"},
		{"ev · başka sahip", "incele"},
	}
	for _, c := range cases {
		got := candidateRecommendation(c.sig)
		if !strings.Contains(got, c.want) {
			t.Errorf("candidateRecommendation(%q) = %q, want contain %q", c.sig, got, c.want)
		}
	}
}

func TestReadPlanSignalsAlignedWithPaths(t *testing.T) {
	base := t.TempDir()
	t.Setenv("HOME", base)
	keep := filepath.Join(base, "a.bin")
	copy1 := filepath.Join(base, "b.bin")
	// Aynı klasörde kopyalar (aynı klasör sinyali beklenir)
	copySame := filepath.Join(base, "c.bin")
	big := filepath.Join(base, "Downloads", "buyuk.iso")
	for _, p := range []string{keep, copy1, copySame, big} {
		writeSignalFile(t, p, 0)
	}
	planPath := filepath.Join(base, "plan.tsv")
	content := "# guvenli-temizlik plan v1\n" +
		planLine("dup", keep, copy1, 10) + "\n" +
		planLine("dup", keep, copySame, 10) + "\n" +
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
		if len(step.Recs) != len(step.Paths) {
			t.Fatalf("%s önerileri yollarla hizalı değil: paths=%d recs=%d", step.ID, len(step.Paths), len(step.Recs))
		}
	}
	// dup grubu: tutulan + 2 kopya = 3; aynı klasör sinyali
	dupStep := info.Steps[0]
	if dupStep.ID != "dup" {
		t.Fatalf("ilk adım dup değil: %s", dupStep.ID)
	}
	for i, sig := range dupStep.Signals {
		if !strings.Contains(sig, "3 kopya") {
			t.Errorf("dup[%d] grup büyüklüğü yok: %s", i, sig)
		}
		if !strings.Contains(sig, "aynı klasör") {
			t.Errorf("dup[%d] aynı klasör yok: %s", i, sig)
		}
		if !strings.Contains(dupStep.Recs[i], "aynı klasör") {
			t.Errorf("dup[%d] öneri aynı klasör değil: %s", i, dupStep.Recs[i])
		}
	}
	// big adımında indirme sınıfı + öneri
	found := false
	for _, step := range info.Steps {
		if step.ID == "big" && strings.Contains(step.Signals[0], "indirme") {
			found = true
			if !strings.Contains(step.Recs[0], "silinebilir") {
				t.Errorf("big önerisi silinebilir değil: %s", step.Recs[0])
			}
		}
	}
	if !found {
		t.Errorf("big sinyalinde indirme sınıfı yok: %+v", info.Steps)
	}
}

// Betiğin yazdığı plan satırlarındaki kuyruk (alan 12-13: sinyal/öneri)
// okunurken hesaplanan değerlerin yerine geçer; kuyruksuz satırlar
// eskisi gibi hesaplanır. Böylece plan dosyası tek doğruluk kaynağı olur.
func TestReadPlanPrefersPlanSignals(t *testing.T) {
	base := t.TempDir()
	t.Setenv("HOME", base)
	keep := filepath.Join(base, "a.bin")
	copy1 := filepath.Join(base, "b.bin")
	big := filepath.Join(base, "buyuk.bin")
	for _, p := range []string{keep, copy1, big} {
		writeSignalFile(t, p, 0)
	}
	planSig := "ev · yaş 7g · 2 kopya"
	planRec := "plandan gelen öneri"
	content := "# guvenli-temizlik plan v1\n" +
		planLine("dup", keep, copy1, 10) + "\t" + planSig + "\t" + planRec + "\n" +
		planLine("big", "-", big, 20) + "\n"
	planPath := filepath.Join(base, "plan.tsv")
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
	dup := info.Steps[0]
	if dup.ID != "dup" || len(dup.Signals) != 1 || dup.Signals[0] != planSig {
		t.Fatalf("dup sinyali plandan gelmeli: %+v", dup)
	}
	if len(dup.Recs) != 1 || dup.Recs[0] != planRec {
		t.Fatalf("dup önerisi plandan gelmeli: %+v", dup)
	}
	// Kuyruksuz big satırı hesaplanan sinyale düşer (ev sınıfı).
	bigStep := info.Steps[1]
	if bigStep.ID != "big" || len(bigStep.Signals) != 1 ||
		!strings.Contains(bigStep.Signals[0], "ev") {
		t.Fatalf("big sinyali hesaplanmalı: %+v", bigStep)
	}
}

func TestCandidateSignalsPermission(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	protectedDir := filepath.Join(home, "korumali")
	protected := filepath.Join(protectedDir, "gizli.bin")
	writeSignalFile(t, protected, 0)
	if err := os.Chmod(protectedDir, 0o555); err != nil {
		t.Fatal(err)
	}
	defer os.Chmod(protectedDir, 0o755)
	got := candidateSignals(protected, 0, "kopya", false)
	if os.Geteuid() != 0 && !strings.Contains(got, "yetki yok") {
		t.Errorf("salt-okunur üst dizinde yetki yok olmalı: %s", got)
	}
	if strings.Contains(got, "başka sahip") {
		t.Errorf("kendi dosyasında başka sahip olmamalı: %s", got)
	}
}
