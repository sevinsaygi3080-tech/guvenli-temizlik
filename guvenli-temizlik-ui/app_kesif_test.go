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

func TestKesifHistoryLoadsV1(t *testing.T) {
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
	got := loadKesifHistory()
	if len(got) != 1 || got[0].AtUnix != 1700000000 || len(got[0].Spots) != 1 || got[0].Spots[0].Bytes != 10 {
		t.Fatalf("v1 geçmiş yanlış okundu: %+v", got)
	}
}

func TestKesifHistoryMissing(t *testing.T) {
	t.Setenv("XDG_STATE_HOME", t.TempDir())
	if got := loadKesifHistory(); len(got) != 0 {
		t.Fatalf("yokken geçmiş boş olmalı, gelen: %+v", got)
	}
}

func TestKesifTrend(t *testing.T) {
	history := []kesifCacheEntry{
		{AtUnix: 1, Spots: []BloatSpot{{Path: "/var/log", Bytes: 100, Status: "ok"}, {Path: "/tmp", Bytes: 5, Status: "ok"}}},
		{AtUnix: 2, Spots: []BloatSpot{{Path: "/var/log", Bytes: 0, Status: "denied"}, {Path: "/tmp", Bytes: 6, Status: "ok"}}},
		{AtUnix: 3, Spots: []BloatSpot{{Path: "/tmp", Bytes: 7, Status: "ok"}}},
	}
	got := kesifTrend(history, BloatSpot{Path: "/var/log", Bytes: 150, Status: "ok"})
	if len(got) != 2 || got[0] != 100 || got[1] != 150 {
		t.Fatalf("ölçülemeyen taramalar atlanmalı, gelen: %v", got)
	}
	if got := kesifTrend(history, BloatSpot{Path: "/yeni", Bytes: 1, Status: "ok"}); got != nil {
		t.Fatalf("geçmişsiz konum eğilim üretmemeli, gelen: %v", got)
	}
	if got := kesifTrend(history, BloatSpot{Path: "/var/log", Bytes: 0, Status: "denied"}); got != nil {
		t.Fatalf("ölçülemeyen güncel konum eğilim üretmemeli, gelen: %v", got)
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
		app.scanMu.Lock()
		registered := app.scanCancel != nil
		app.scanMu.Unlock()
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
		app.scanMu.Lock()
		registered := app.invCancel != nil
		app.scanMu.Unlock()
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
	if got := kesifTrend(history, BloatSpot{Path: "/var/log", Bytes: 100, Status: "ok"}); got != nil {
		t.Fatalf("durumu tutarsız taramalar eğilime girmemeli, gelen: %v", got)
	}
	if got := kesifTrend(history, BloatSpot{Path: "/var/log", Bytes: 95, Status: "partial"}); len(got) != 3 || got[0] != 80 || got[2] != 95 {
		t.Fatalf("aynı durumdaki değerler eğilime girmeli, gelen: %v", got)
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
