package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestDurumAyarlariDefaultsConfEnv(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("XDG_CONFIG_HOME", dir)
	t.Setenv("DURUM_MAX_BYTES", "")
	t.Setenv("DURUM_MAX_AGE_DAYS", "")
	os.Unsetenv("DURUM_MAX_BYTES")
	os.Unsetenv("DURUM_MAX_AGE_DAYS")

	a := &App{}
	got := a.durumAyarlari()
	if got.MaxBytes != durumMaxBytesDefault || got.MaxAgeDays != durumMaxAgeDaysDefault || got.EnvOverride {
		t.Fatalf("varsayılanlar yanlış: %+v", got)
	}
	conf := filepath.Join(dir, "guvenli-temizlik.conf")
	if err := os.WriteFile(conf, []byte("DURUM_MAX_BYTES=12345\nDURUM_MAX_AGE_DAYS=45\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	got = a.durumAyarlari()
	if got.MaxBytes != 12345 || got.MaxAgeDays != 45 {
		t.Fatalf("conf değerleri yanlış: %+v", got)
	}
	t.Setenv("DURUM_MAX_BYTES", "999")
	t.Setenv("DURUM_MAX_AGE_DAYS", "4000") // üst sınır dışı: conf değeri kalır
	got = a.durumAyarlari()
	if !got.EnvOverride || got.MaxBytes != 999 || got.MaxAgeDays != 45 {
		t.Fatalf("ortam önceliği/sınır yanlış: %+v", got)
	}
}

func TestStateUsageExcludesTrash(t *testing.T) {
	base := t.TempDir()
	t.Setenv("XDG_STATE_HOME", base)
	scriptDir := filepath.Join(base, "guvenli-temizlik")
	uiDir := filepath.Join(base, "guvenli-temizlik-ui")
	for _, p := range []string{
		filepath.Join(scriptDir, "cop-kutusu", "oturum", "buyuk.bin"),
		filepath.Join(scriptDir, "temizlik.log"),
		filepath.Join(uiDir, kesifCacheFile),
	} {
		if err := os.MkdirAll(filepath.Dir(p), 0o700); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.WriteFile(filepath.Join(scriptDir, "cop-kutusu", "oturum", "buyuk.bin"), []byte(strings.Repeat("x", 1000)), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(scriptDir, "temizlik.log"), []byte(strings.Repeat("x", 10)), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(uiDir, kesifCacheFile), []byte(strings.Repeat("x", 20)), 0o600); err != nil {
		t.Fatal(err)
	}
	if got := stateUsageBytes(); got != 30 {
		t.Fatalf("durum kullanımı yanlış (çöp hariç 30 olmalı): %d", got)
	}
}

func TestPruneKesifHistoryByAgeKeepsNewest(t *testing.T) {
	now := int64(1800000000)
	history := []kesifCacheEntry{
		{AtUnix: now - 40*86400, Spots: []BloatSpot{{Path: "/eski1", Status: "ok"}}},
		{AtUnix: now - 35*86400, Spots: []BloatSpot{{Path: "/eski2", Status: "ok"}}},
		{AtUnix: now - 10*86400, Spots: []BloatSpot{{Path: "/yeni", Status: "ok"}}},
	}
	got := pruneKesifHistoryForBudget(history, DurumAyarlari{MaxBytes: 0, MaxAgeDays: 30}, now)
	if len(got) != 1 || got[0].Spots[0].Path != "/yeni" {
		t.Fatalf("yaş budaması yanlış: %+v", got)
	}
	allOld := []kesifCacheEntry{
		{AtUnix: now - 100*86400, Spots: []BloatSpot{{Path: "/c1", Status: "ok"}}},
		{AtUnix: now - 90*86400, Spots: []BloatSpot{{Path: "/c2", Status: "ok"}}},
	}
	got = pruneKesifHistoryForBudget(allOld, DurumAyarlari{MaxBytes: 0, MaxAgeDays: 30}, now)
	if len(got) != 1 || got[0].Spots[0].Path != "/c2" {
		t.Fatalf("en yeni kayıt yaş budamasında da korunmalı: %+v", got)
	}
}

func TestPruneKesifHistoryByBytesKeepsNewest(t *testing.T) {
	t.Setenv("XDG_STATE_HOME", t.TempDir())
	now := int64(1800000000)
	longPath := "/" + strings.Repeat("a", 400)
	var history []kesifCacheEntry
	for i := 0; i < 5; i++ {
		history = append(history, kesifCacheEntry{
			AtUnix: now - int64(5-i)*86400,
			Spots:  []BloatSpot{{Path: longPath, Bytes: int64(i), Status: "ok"}},
		})
	}
	got := pruneKesifHistoryForBudget(history, DurumAyarlari{MaxBytes: 1500, MaxAgeDays: 0}, now)
	if len(got) == 0 || len(got) >= len(history) {
		t.Fatalf("bayt budaması yanlış: %d kayıt kaldı", len(got))
	}
	if got[len(got)-1].AtUnix != now-86400 {
		t.Fatalf("en yeni kayıt korunmalı: %+v", got[len(got)-1])
	}
	data, err := json.Marshal(kesifCacheV2{Version: 2, Scans: got})
	if err != nil {
		t.Fatal(err)
	}
	if len(got) > 1 && int64(len(data)) > 1500 {
		t.Fatalf("budanmış geçmiş hâlâ bütçeyi aşıyor: %d bayt", len(data))
	}
}
