package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestKesifHistoryRoundtrip(t *testing.T) {
	base := t.TempDir()
	t.Setenv("XDG_STATE_HOME", base)
	entry := kesifCacheEntry{AtUnix: 1700000000, Spots: []BloatSpot{{Path: "/var/log", Bytes: 4096, Status: "partial", Note: "sudo"}}}
	saveKesifHistory([]kesifCacheEntry{entry})
	got := loadKesifHistory()
	if len(got) != 1 || got[0].AtUnix != entry.AtUnix || len(got[0].Spots) != 1 ||
		got[0].Spots[0].Path != "/var/log" || got[0].Spots[0].Status != "partial" ||
		got[0].Spots[0].Note != "sudo" {
		t.Fatalf("geçmiş içeriği yanlış: %+v", got)
	}
	info, err := os.Stat(filepath.Join(base, "guvenli-temizlik-ui", kesifCacheFile))
	if err != nil {
		t.Fatal(err)
	}
	if perm := info.Mode().Perm(); perm != 0o600 {
		t.Errorf("geçmiş 0600 olmalı, gelen: %o", perm)
	}
}

func TestKesifHistoryIgnoresUnversionedJSON(t *testing.T) {
	base := t.TempDir()
	t.Setenv("XDG_STATE_HOME", base)
	dir := filepath.Join(base, "guvenli-temizlik-ui")
	if err := os.MkdirAll(dir, 0o700); err != nil {
		t.Fatal(err)
	}
	v1 := `{"at":1700000000,"spots":[{"path":"/var/log","label":"l","hint":"","step":"","bytes":10,"status":"ok","note":""}]}`
	if err := os.WriteFile(filepath.Join(dir, kesifCacheFile), []byte(v1), 0o600); err != nil {
		t.Fatal(err)
	}
	// Sürümsüz (v1 biçimi) dosya okunmaz: hiçbir yayınlanmış sürüm onu
	// yazmadı; yanlışlıkla v2 sanılıp geçmişe karışması da istenmez.
	if got := loadKesifHistory(); len(got) != 0 {
		t.Fatalf("sürümsüz geçmiş yok sayılmalıydı, gelen: %+v", got)
	}
}

func TestKesifHistoryMissing(t *testing.T) {
	t.Setenv("XDG_STATE_HOME", t.TempDir())
	if got := loadKesifHistory(); len(got) != 0 {
		t.Fatalf("yokken geçmiş boş olmalı, gelen: %+v", got)
	}
}

func TestLastKesifEmpty(t *testing.T) {
	t.Setenv("XDG_STATE_HOME", t.TempDir())
	got, err := (&App{}).LastKesif()
	if err != nil {
		t.Fatal(err)
	}
	if len(got.Spots) != 0 || got.At != 0 || got.TotalBytes != 0 {
		t.Fatalf("geçmiş yokken boş tarama bilgisi dönmeli, gelen: %+v", got)
	}
}

func TestLastKesifRestoresLastScan(t *testing.T) {
	base := t.TempDir()
	t.Setenv("XDG_STATE_HOME", base)
	now := time.Now().Unix()
	saveKesifHistory([]kesifCacheEntry{
		{AtUnix: now - 100, Spots: []BloatSpot{{Path: "/var/log", Bytes: 100, Status: "ok"}, {Path: "/tmp", Bytes: 50, Status: "denied"}}},
		{AtUnix: now - 10, Spots: []BloatSpot{{Path: "/var/log", Bytes: 160, Status: "ok"}, {Path: "/tmp", Bytes: 0, Status: "denied"}}, ExtraPartial: true},
	})
	got, err := (&App{}).LastKesif()
	if err != nil {
		t.Fatal(err)
	}
	if !got.ExtraScanPartial {
		t.Fatalf("ek tarama kısmi bilgisi geri yüklenmeli: %+v", got)
	}
	if got.At != now-10 || got.PrevAt != now-100 {
		t.Fatalf("zaman damgaları yanlış: %+v", got)
	}
	if got.TotalBytes != 160 {
		t.Fatalf("toplam yalnızca ölçülen konumları saymalı, gelen: %d", got.TotalBytes)
	}
	if len(got.Spots) != 2 || len(got.PrevSpots) != 2 {
		t.Fatalf("konumlar ve önceki konumlar gelmeli: %+v", got)
	}
	if len(got.Spots[0].Trend) != 2 || got.Spots[0].Trend[0] != 100 || got.Spots[0].Trend[1] != 160 {
		t.Fatalf("eğilim geçmişten gelmeli, gelen: %v", got.Spots[0].Trend)
	}
	// Salt okunur: geri yükleme geçmişi değiştirmemeli.
	path := filepath.Join(base, "guvenli-temizlik-ui", kesifCacheFile)
	before, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := (&App{}).LastKesif(); err != nil {
		t.Fatal(err)
	}
	after, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if string(before) != string(after) {
		t.Fatal("LastKesif geçmiş dosyasını değiştirmemeli")
	}
}

func TestKesifTrend(t *testing.T) {
	history := []kesifCacheEntry{
		{AtUnix: 1, Spots: []BloatSpot{{Path: "/var/log", Bytes: 100, Status: "ok"}, {Path: "/tmp", Bytes: 5, Status: "ok"}}},
		{AtUnix: 2, Spots: []BloatSpot{{Path: "/var/log", Bytes: 0, Status: "denied"}, {Path: "/tmp", Bytes: 6, Status: "ok"}}},
		{AtUnix: 3, Spots: []BloatSpot{{Path: "/tmp", Bytes: 7, Status: "ok"}}},
	}
	pts := kesifTrendPoints(history, BloatSpot{Path: "/var/log", Bytes: 150, Status: "ok"}, 3)
	if len(pts) != 2 || pts[0].bytes != 100 || pts[1].bytes != 150 {
		t.Fatalf("ölçülemeyen taramalar atlanmalı, gelen: %+v", pts)
	}
	if got := trendValues(pts); len(got) != 2 || got[0] != 100 || got[1] != 150 {
		t.Fatalf("sparkline değerleri noktalardan türetilmeli, gelen: %v", got)
	}
	if got := kesifTrendPoints(history, BloatSpot{Path: "/yeni", Bytes: 1, Status: "ok"}, 3); got != nil {
		t.Fatalf("geçmişsiz konum eğilim üretmemeli, gelen: %+v", got)
	}
	if got := kesifTrendPoints(history, BloatSpot{Path: "/var/log", Bytes: 0, Status: "denied"}, 3); got != nil {
		t.Fatalf("ölçülemeyen güncel konum eğilim üretmemeli, gelen: %+v", got)
	}
}

func TestCancelScanBloatAbortsRun(t *testing.T) {
	stub := filepath.Join(t.TempDir(), "stub.sh")
	if err := os.WriteFile(stub, []byte("#!/bin/sh\nexec sleep 30\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	app := &App{scriptPath: stub}
	app.CancelScanBloat() // koşan tarama yokken paniklememeli
	done := make(chan error, 1)
	go func() {
		_, err := app.ScanBloat()
		done <- err
	}()
	deadline := time.Now().Add(2 * time.Second)
	for {
		app.scanCancel.mu.Lock()
		registered := app.scanCancel.fn != nil
		app.scanCancel.mu.Unlock()
		if registered {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("tarama iptali kaydedilmedi")
		}
		time.Sleep(10 * time.Millisecond)
	}
	app.CancelScanBloat()
	select {
	case err := <-done:
		if err == nil || !strings.Contains(err.Error(), "iptal edildi") {
			t.Fatalf("iptal hatası bekleniyordu, gelen: %v", err)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("tarama iptal sonrası dönmedi")
	}
}

func TestCancelScanInventoryAbortsRun(t *testing.T) {
	stub := filepath.Join(t.TempDir(), "stub.sh")
	if err := os.WriteFile(stub, []byte("#!/bin/sh\nexec sleep 30\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	app := &App{scriptPath: stub}
	app.CancelScanInventory() // koşan işlem yokken paniklememeli
	done := make(chan error, 1)
	go func() {
		_, err := app.ScanInventory()
		done <- err
	}()
	deadline := time.Now().Add(2 * time.Second)
	for {
		app.invCancel.mu.Lock()
		registered := app.invCancel.fn != nil
		app.invCancel.mu.Unlock()
		if registered {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("envanter iptali kaydedilmedi")
		}
		time.Sleep(10 * time.Millisecond)
	}
	app.CancelScanInventory()
	select {
	case err := <-done:
		if err == nil || !strings.Contains(err.Error(), "iptal edildi") {
			t.Fatalf("iptal hatası bekleniyordu, gelen: %v", err)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("envanter iptal sonrası dönmedi")
	}
}

func TestOpenFolderValidation(t *testing.T) {
	a := &App{}
	if err := a.OpenFolder("goreceli/yol"); err == nil {
		t.Fatal("göreli yol reddedilmeli")
	}
	if err := a.OpenFolder("/var/lib/olmayan-kesif-yol-xyz"); err == nil {
		t.Fatal("olmayan yol reddedilmeli")
	}
}

// Farklı ölçüm tamlığındaki (ok vs partial) değerler eğilimde yan yana
// gelmemeli: kısmi toplam tam toplamın yanında sahte artış/azalış gösterirdi.
func TestKesifTrendSkipsStatusMismatch(t *testing.T) {
	history := []kesifCacheEntry{
		{AtUnix: 1, Spots: []BloatSpot{{Path: "/var/log", Bytes: 80, Status: "partial"}}},
		{AtUnix: 2, Spots: []BloatSpot{{Path: "/var/log", Bytes: 90, Status: "partial"}}},
	}
	if got := kesifTrendPoints(history, BloatSpot{Path: "/var/log", Bytes: 100, Status: "ok"}, 3); got != nil {
		t.Fatalf("durumu tutarsız taramalar eğilime girmemeli, gelen: %+v", got)
	}
	if got := kesifTrendPoints(history, BloatSpot{Path: "/var/log", Bytes: 95, Status: "partial"}, 3); len(got) != 3 || got[0].bytes != 80 || got[2].bytes != 95 {
		t.Fatalf("aynı durumdaki değerler eğilime girmeli, gelen: %+v", got)
	}
}

// Temizlik sonrası tazeleme taraması geçmişi doldurmaz: art arda birkaç
// nokta temizlenirse gerçek eski taramalar 12 taramalık pencereden
// itilmesin. ScanBloat ise kaydetmeye devam eder.
func TestScanBloatNoHistorySkipsHistorySave(t *testing.T) {
	base := t.TempDir()
	t.Setenv("XDG_STATE_HOME", base)
	stub := filepath.Join(base, "stub.sh")
	script := `#!/bin/sh
prev=""
for arg in "$@"; do
    if [ "$prev" = "--json" ]; then
        printf '{"total_bytes": 10, "spots": [{"path": "/var/log", "label": "l", "hint": "", "step": "", "bytes": 10, "status": "ok", "note": ""}]}' > "$arg"
    fi
    prev=$arg
done
exit 0
`
	if err := os.WriteFile(stub, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	app := &App{scriptPath: stub}
	historyFile := filepath.Join(base, "guvenli-temizlik-ui", kesifCacheFile)

	if _, err := app.ScanBloatNoHistory(); err != nil {
		t.Fatalf("tazeleme taraması hata verdi: %v", err)
	}
	if _, err := os.Stat(historyFile); !os.IsNotExist(err) {
		t.Fatalf("tazeleme taraması geçmiş dosyası yazmamalı (hata: %v)", err)
	}

	if _, err := app.ScanBloat(); err != nil {
		t.Fatalf("tarama hata verdi: %v", err)
	}
	if _, err := os.Stat(historyFile); err != nil {
		t.Fatalf("kullanıcı taraması geçmişi kaydetmeli (hata: %v)", err)
	}
}

func TestReadKesifTSVMissing(t *testing.T) {
	t.Setenv("XDG_STATE_HOME", t.TempDir())
	if got := readKesifTSV(); got.AtUnix != 0 || len(got.Spots) != 0 {
		t.Fatalf("yokken TSV boş olmalı, gelen: %+v", got)
	}
}

func TestLoadKesifHistoryMergesTimerTSV(t *testing.T) {
	base := t.TempDir()
	t.Setenv("XDG_STATE_HOME", base)
	// Timer wrote a snapshot; UI has no JSON history yet.
	tsvDir := filepath.Join(base, "guvenli-temizlik")
	if err := os.MkdirAll(tsvDir, 0o700); err != nil {
		t.Fatal(err)
	}
	tsv := "# guvenli-temizlik kesif-tsv v1\n#at\t1700000100\n/var/log\t4096\tok\n/home/u/.cache\t0\teski\n"
	if err := os.WriteFile(filepath.Join(tsvDir, "kesif-son.tsv"), []byte(tsv), 0o600); err != nil {
		t.Fatal(err)
	}
	got := loadKesifHistory()
	if len(got) != 1 || got[0].AtUnix != 1700000100 {
		t.Fatalf("timer TSV geçmişe katılmalı: %+v", got)
	}
	if len(got[0].Spots) != 2 || got[0].Spots[0].Path != "/var/log" || got[0].Spots[0].Status != "ok" {
		t.Fatalf("TSV noktaları yanlış: %+v", got[0].Spots)
	}
	if got[0].Spots[1].Path != "/home/u/.cache" || got[0].Spots[1].Status != "eski" {
		t.Fatalf("eski satır korunmalı: %+v", got[0].Spots[1])
	}
}

func TestLoadKesifHistoryPrefersNewerTimerTSV(t *testing.T) {
	base := t.TempDir()
	t.Setenv("XDG_STATE_HOME", base)
	// UI JSON has an older scan.
	saveKesifHistory([]kesifCacheEntry{{AtUnix: 100, Spots: []BloatSpot{{Path: "/var/log", Bytes: 10, Status: "ok"}}}})
	// Timer TSV is newer (ran after the UI scan).
	tsvDir := filepath.Join(base, "guvenli-temizlik")
	if err := os.MkdirAll(tsvDir, 0o700); err != nil {
		t.Fatal(err)
	}
	tsv := "# guvenli-temizlik kesif-tsv v1\n#at\t200\n/var/log\t20\tok\n"
	if err := os.WriteFile(filepath.Join(tsvDir, "kesif-son.tsv"), []byte(tsv), 0o600); err != nil {
		t.Fatal(err)
	}
	got := loadKesifHistory()
	if len(got) != 2 || got[0].AtUnix != 100 || got[1].AtUnix != 200 {
		t.Fatalf("yeni timer TSV sona eklenmeli: %+v", got)
	}
	if got[1].Spots[0].Bytes != 20 {
		t.Fatalf("timer değeri yanlış: %+v", got[1].Spots)
	}
}

func TestLoadKesifHistorySkipsOlderTimerTSV(t *testing.T) {
	base := t.TempDir()
	t.Setenv("XDG_STATE_HOME", base)
	saveKesifHistory([]kesifCacheEntry{{AtUnix: 200, Spots: []BloatSpot{{Path: "/var/log", Bytes: 20, Status: "ok"}}}})
	tsvDir := filepath.Join(base, "guvenli-temizlik")
	if err := os.MkdirAll(tsvDir, 0o700); err != nil {
		t.Fatal(err)
	}
	tsv := "# guvenli-temizlik kesif-tsv v1\n#at\t100\n/var/log\t10\tok\n"
	if err := os.WriteFile(filepath.Join(tsvDir, "kesif-son.tsv"), []byte(tsv), 0o600); err != nil {
		t.Fatal(err)
	}
	got := loadKesifHistory()
	if len(got) != 1 || got[0].AtUnix != 200 {
		t.Fatalf("eski timer TSV geçmişi bozmasın: %+v", got)
	}
}

func TestWriteKesifTSVCarriesForwardUnmeasured(t *testing.T) {
	base := t.TempDir()
	t.Setenv("XDG_STATE_HOME", base)
	tsvDir := filepath.Join(base, "guvenli-temizlik")
	if err := os.MkdirAll(tsvDir, 0o700); err != nil {
		t.Fatal(err)
	}
	// Previous timer snapshot knew /var/log and /var/lib/docker.
	prev := "# guvenli-temizlik kesif-tsv v1\n#at\t100\n/var/log\t1000\tok\n/var/lib/docker\t5000\tok\n"
	if err := os.WriteFile(filepath.Join(tsvDir, "kesif-son.tsv"), []byte(prev), 0o600); err != nil {
		t.Fatal(err)
	}
	// UI scan measured /var/log but not /var/lib/docker.
	writeKesifTSV(kesifCacheEntry{AtUnix: 200, Spots: []BloatSpot{{Path: "/var/log", Bytes: 1200, Status: "ok"}}})
	data, err := os.ReadFile(filepath.Join(tsvDir, "kesif-son.tsv"))
	if err != nil {
		t.Fatal(err)
	}
	out := string(data)
	if !strings.Contains(out, "#at\t200\n") {
		t.Fatalf("yeni at yazılmalı: %q", out)
	}
	if !strings.Contains(out, "/var/log\t1200\tok\n") {
		t.Fatalf("ölçülen satır yazılmalı: %q", out)
	}
	if !strings.Contains(out, "/var/lib/docker\t5000\teski\n") {
		t.Fatalf("ölçülemeyen satır eski olarak taşınmalı: %q", out)
	}
}

func TestScanBloatWritesTimerTSV(t *testing.T) {
	base := t.TempDir()
	t.Setenv("XDG_STATE_HOME", base)
	stub := filepath.Join(base, "stub.sh")
	script := `#!/bin/sh
prev=""
for arg in "$@"; do
    if [ "$prev" = "--json" ]; then
        printf '{"total_bytes": 10, "spots": [{"path": "/var/log", "label": "l", "hint": "", "step": "", "bytes": 10, "status": "ok", "note": ""}]}' > "$arg"
    fi
    prev=$arg
done
exit 0
`
	if err := os.WriteFile(stub, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	app := &App{scriptPath: stub}
	if _, err := app.ScanBloat(); err != nil {
		t.Fatalf("tarama hata verdi: %v", err)
	}
	tsvPath := filepath.Join(base, "guvenli-temizlik", "kesif-son.tsv")
	data, err := os.ReadFile(tsvPath)
	if err != nil {
		t.Fatalf("UI taraması timer TSV'sini de yazmalı: %v", err)
	}
	out := string(data)
	if !strings.Contains(out, "# guvenli-temizlik kesif-tsv v1\n") || !strings.Contains(out, "/var/log\t10\tok\n") {
		t.Fatalf("TSV içeriği yanlış: %q", out)
	}
}

func TestScanBloatNoHistoryDoesNotWriteTimerTSV(t *testing.T) {
	base := t.TempDir()
	t.Setenv("XDG_STATE_HOME", base)
	stub := filepath.Join(base, "stub.sh")
	script := `#!/bin/sh
prev=""
for arg in "$@"; do
    if [ "$prev" = "--json" ]; then
        printf '{"total_bytes": 10, "spots": [{"path": "/var/log", "label": "l", "hint": "", "step": "", "bytes": 10, "status": "ok", "note": ""}]}' > "$arg"
    fi
    prev=$arg
done
exit 0
`
	if err := os.WriteFile(stub, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	app := &App{scriptPath: stub}
	if _, err := app.ScanBloatNoHistory(); err != nil {
		t.Fatalf("tazeleme taraması hata verdi: %v", err)
	}
	tsvPath := filepath.Join(base, "guvenli-temizlik", "kesif-son.tsv")
	if _, err := os.Stat(tsvPath); !os.IsNotExist(err) {
		t.Fatalf("tazeleme taraması timer TSV'sini yazmamalı (hata: %v)", err)
	}
}

func TestWriteKesifTSVSkipsNonMeasuredAndExtra(t *testing.T) {
	base := t.TempDir()
	t.Setenv("XDG_STATE_HOME", base)
	tsvDir := filepath.Join(base, "guvenli-temizlik")
	if err := os.MkdirAll(tsvDir, 0o700); err != nil {
		t.Fatal(err)
	}
	// Previous snapshot knew a spot that will now be denied.
	prev := "# guvenli-temizlik kesif-tsv v1\n#at\t100\n/var/log\t1000\tok\n/var/lib/docker\t5000\tok\n"
	if err := os.WriteFile(filepath.Join(tsvDir, "kesif-son.tsv"), []byte(prev), 0o600); err != nil {
		t.Fatal(err)
	}
	writeKesifTSV(kesifCacheEntry{AtUnix: 200, Spots: []BloatSpot{
		{Path: "/var/log", Label: "Sistem günlüğü", Bytes: 1200, Status: "ok"},
		{Path: "/var/lib/docker", Label: "Docker", Bytes: 0, Status: "denied"},                        // ölçülemedi -> eski taşınmalı
		{Path: "/run/user/1000/big", Label: "Listede olmayan büyük dizin", Bytes: 9999, Status: "ok"}, // extra -> TSV'ye girmez
	}})
	data, err := os.ReadFile(filepath.Join(tsvDir, "kesif-son.tsv"))
	if err != nil {
		t.Fatal(err)
	}
	out := string(data)
	if !strings.Contains(out, "/var/log\t1200\tok\n") {
		t.Fatalf("ölçülen sabit nokta yazılmalı: %q", out)
	}
	if !strings.Contains(out, "/var/lib/docker\t5000\teski\n") {
		t.Fatalf("denied nokta eski olarak taşınmalı: %q", out)
	}
	if strings.Contains(out, "/run/user/1000/big") {
		t.Fatalf("extra dizin TSV'ye yazılmamalı: %q", out)
	}
	if strings.Contains(out, "\tdenied\n") {
		t.Fatalf("denied satır TSV'ye yazılmamalı: %q", out)
	}
}
