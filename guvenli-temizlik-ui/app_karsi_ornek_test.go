package main

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"testing"
	"time"
)

// Karşı örnek tetikleyicisi (15): karar öncesi/sonrası tarama kayıtları
// karşılaştırılır. Ölçülen = spotMeasured (ok/partial).

func spot(step, status string, bytes int64) BloatSpot {
	return BloatSpot{Step: step, Status: status, Bytes: bytes}
}

func scan(at int64, spots ...BloatSpot) kesifCacheEntry {
	return kesifCacheEntry{AtUnix: at, Spots: spots}
}

func TestScanStepPotential(t *testing.T) {
	p := scanStepPotential([]BloatSpot{
		spot("apt", "ok", 1000),
		spot("apt", "partial", 500),
		spot("apt", "eski", 999999), // taşınmış değer ölçü sayılmaz
		spot("docker", "ok", 777),   // başka adım
	}, "apt")
	if !p.measured || p.bytes != 1500 || !p.partial {
		t.Fatalf("toplam yanlış: %+v", p)
	}
	none := scanStepPotential([]BloatSpot{spot("apt", "eski", 5)}, "apt")
	if none.measured || none.bytes != -1 {
		t.Fatalf("ölçüm yoksa -1 beklenirdi: %+v", none)
	}
}

func TestConditionChanged(t *testing.T) {
	const karar = int64(1000)
	cases := []struct {
		name    string
		history []kesifCacheEntry
		want    bool
	}{
		{"sonrası >0, öncesi yok (değişim kurulamaz)", []kesifCacheEntry{
			scan(2000, spot("apt", "ok", 5000)),
		}, false},
		{"sonrası >0, öncesi 0 ölçülmüş", []kesifCacheEntry{
			scan(500, spot("apt", "ok", 0)),
			scan(2000, spot("apt", "ok", 5000)),
		}, true},
		{"sonrası >0, öncesi ölçülmemiş (eski)", []kesifCacheEntry{
			scan(500, spot("apt", "eski", 9000)),
			scan(2000, spot("apt", "ok", 5000)),
		}, true},
		{"potansiyel kararda zaten biliniyordu", []kesifCacheEntry{
			scan(500, spot("apt", "ok", 3000)),
			scan(2000, spot("apt", "ok", 5000)),
		}, false},
		{"sonrası 0", []kesifCacheEntry{
			scan(500, spot("apt", "ok", 0)),
			scan(2000, spot("apt", "ok", 0)),
		}, false},
		{"yalnız öncesi tarama", []kesifCacheEntry{
			scan(500, spot("apt", "ok", 0)),
		}, false},
		{"sonrası ölçülmemiş", []kesifCacheEntry{
			scan(2000, spot("apt", "eski", 5000)),
		}, false},
		{"başka adımın noktası sayılmaz", []kesifCacheEntry{
			scan(2000, spot("docker", "ok", 5000)),
		}, false},
		{"geçmiş sırasız olsa da en yeniler karşılaştırılır", []kesifCacheEntry{
			scan(2000, spot("apt", "ok", 5000)),
			scan(500, spot("apt", "ok", 3000)),
			scan(1500, spot("apt", "ok", 6000)),
		}, false},
	}
	for _, tc := range cases {
		got, _ := conditionChangedForStep(tc.history, "apt", karar)
		if got != tc.want {
			t.Fatalf("%s: ConditionChanged=%v, beklenen %v", tc.name, got, tc.want)
		}
	}
}

func TestFillSpotSteps(t *testing.T) {
	history := []kesifCacheEntry{
		{AtUnix: 100, Spots: []BloatSpot{{Path: "/var/cache/apt", Step: "apt", Status: "ok", Bytes: 10}}},
		{AtUnix: 200, Spots: []BloatSpot{
			{Path: "/var/cache/apt", Status: "ok", Bytes: 20},     // zamanlayıcı: adım boş
			{Path: "/bilinmeyen", Status: "ok", Bytes: 30},        // geçmişte yok
			{Path: "/var/cache/apt", Step: "apt", Status: "ok", Bytes: 40},
		}},
	}
	fillSpotSteps(history)
	if got := history[1].Spots[0].Step; got != "apt" {
		t.Fatalf("zamanlayıcı noktası doldurulmalıydı: %q", got)
	}
	if got := history[1].Spots[1].Step; got != "" {
		t.Fatalf("bilinmeyen yol boş kalmalıydı: %q", got)
	}
	if got := history[1].Spots[2].Step; got != "apt" {
		t.Fatalf("dolu adım korunmalıydı: %q", got)
	}
}

func TestReadDecisionReasons(t *testing.T) {
	path := filepath.Join(t.TempDir(), "kararlar.tsv")
	body := "2026-01-01 10:00:00\tapt\thayır\t2\n" +
		"2026-01-02 10:00:00\tdocker\thayır\n" + // gerekçe alanı yok (betik kaydı)
		"2026-01-03 10:00:00\tnpm\thayır\t9\n" + // aralık dışı kod yok sayılır
		"2026-01-04 10:00:00\tpip\thayır\tx\n" + // bozuk kod yok sayılır
		"2026-01-01 10:00:00\tcache\thayır\t1\n" +
		"2026-02-01 10:00:00\tcache\tevet\t1\n" // son karar evet: gerekçe de düşer
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	_, reasons := readDecisions(path)
	if reasons["apt"] != 2 {
		t.Fatalf("apt gerekçesi 2 olmalıydı: %v", reasons)
	}
	if _, ok := reasons["docker"]; ok {
		t.Fatalf("gerekçesiz kayıt haritada olmamalı: %v", reasons)
	}
	if _, ok := reasons["npm"]; ok {
		t.Fatalf("aralık dışı kod haritada olmamalı: %v", reasons)
	}
	if _, ok := reasons["pip"]; ok {
		t.Fatalf("bozuk kod haritada olmamalı: %v", reasons)
	}
	if _, ok := reasons["cache"]; ok {
		t.Fatalf("son kararı evet olan adımın gerekçesi olmamalı: %v", reasons)
	}
}

func TestSetStepSkippedRecordsDecision(t *testing.T) {
	path := atlaConfPath(t)
	writeAtlaConf(t, path, "")
	app := &App{}
	if err := app.SetStepSkipped("apt", true, 2); err != nil {
		t.Fatal(err)
	}
	stateDir, err := scriptStateDir()
	if err != nil {
		t.Fatal(err)
	}
	kararlarPath := filepath.Join(stateDir, "kararlar.tsv")
	times, reasons := readDecisions(kararlarPath)
	when, ok := times["apt"]
	if !ok {
		t.Fatal("kapatma kararı kararlar.tsv'ye yazılmalıydı")
	}
	// Son kayıt taze olmalı (M1 yaşı buradan hesaplanır).
	if age := int64(time.Since(when).Hours() / 24); age != 0 {
		t.Fatalf("karar zamanı taze olmalıydı: %v", when)
	}
	if reasons["apt"] != 2 {
		t.Fatalf("gerekçe kodu kayda geçmeliydi: %v", reasons)
	}
	// Gerekçe doğrulaması: aralık dışı kod ve açarken gerekçe reddedilir.
	if err := app.SetStepSkipped("apt", true, 9); err == nil {
		t.Fatal("aralık dışı gerekçe reddedilmeliydi")
	}
	if err := app.SetStepSkipped("apt", false, 1); err == nil {
		t.Fatal("açarken gerekçe reddedilmeliydi")
	}
	if err := app.SetStepSkipped("apt", false, 0); err != nil {
		t.Fatal(err)
	}
	times, reasons = readDecisions(kararlarPath)
	if _, ok := times["apt"]; ok {
		t.Fatal("yeniden açma sonrası son karar evet olmalı (haritada yok)")
	}
	if _, ok := reasons["apt"]; ok {
		t.Fatal("yeniden açma sonrası gerekçe de düşmeliydi")
	}
}

func TestSetStepSkippedRollbackOnDecisionFailure(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("root yazılamaz dizini ayırt edemez")
	}
	path := atlaConfPath(t)
	writeAtlaConf(t, path, "")
	stateDir, err := scriptStateDir()
	if err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(stateDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.Chmod(stateDir, 0o500); err != nil {
		t.Fatal(err)
	}
	defer os.Chmod(stateDir, 0o755)
	if err := (&App{}).SetStepSkipped("apt", true, 1); err == nil {
		t.Fatal("karar yazılamayınca hata dönmeliydi")
	}
	// Geri alma: ATLA apt içermemeli (gerekçesiz kapatma başarı sayılmaz).
	skipped, _ := skippedStepIDs()
	if skipped["apt"] {
		t.Fatal("karar yazılamayınca ATLA değişikliği geri alınmalıydı")
	}
}

func TestConditionChangedPartialAfter(t *testing.T) {
	changed, after := conditionChangedForStep([]kesifCacheEntry{
		scan(500, spot("apt", "eski", 9000)),
		scan(2000, spot("apt", "partial", 5000)),
	}, "apt", 1000)
	if !changed || after.bytes != 5000 || !after.partial {
		t.Fatalf("kısmi sonrası da tetikleyici olmalı: changed=%v after=%+v", changed, after)
	}
}

func TestGetAvailableStepsConditionChanged(t *testing.T) {
	path := atlaConfPath(t)
	writeAtlaConf(t, path, "ATLA=apt docker\n")
	stateDir, err := scriptStateDir()
	if err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(stateDir, 0o755); err != nil {
		t.Fatal(err)
	}
	dec := time.Date(2026, 1, 15, 10, 0, 0, 0, time.Local)
	body := fmt.Sprintf("%s\tapt\thayır\n", dec.Format("2006-01-02 15:04:05"))
	if err := os.WriteFile(filepath.Join(stateDir, "kararlar.tsv"), []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	planDirPath, err := planDir()
	if err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(planDirPath, 0o755); err != nil {
		t.Fatal(err)
	}
	history := kesifCacheV2{Version: 2, Scans: []kesifCacheEntry{
		{AtUnix: dec.Unix() - 86400, Spots: []BloatSpot{spot("apt", "ok", 0)}},
		{AtUnix: dec.Unix() + 86400, Spots: []BloatSpot{spot("apt", "partial", 5000)}},
	}}
	data, err := json.Marshal(history)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(planDirPath, kesifCacheFile), data, 0o644); err != nil {
		t.Fatal(err)
	}
	for _, s := range (&App{}).GetAvailableSteps() {
		switch s.ID {
		case "apt":
			if !s.ConditionChanged || s.PotentialBytes != 5000 || !s.PotentialPartial {
				t.Fatalf("apt tetikleyici yanlış: %+v", s)
			}
		case "docker":
			if s.ConditionChanged || s.PotentialBytes != -1 {
				t.Fatalf("docker'da karar kaydı yok; tetikleyici kurulamamalı: %+v", s)
			}
		}
	}
}
