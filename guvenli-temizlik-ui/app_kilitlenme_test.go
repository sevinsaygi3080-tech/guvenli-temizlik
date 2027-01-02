package main

import (
	"reflect"
	"testing"
)

func TestLockVerdictForStep(t *testing.T) {
	cases := []struct {
		name       string
		disabled   bool
		hasRecord  bool
		ageDays    int64
		reason     int
		newInfo    bool
		want       string
		wantAbsent []string
	}{
		{"üç koşul birlikte", true, true, 60, 2, true, "kilitlenme", nil},
		{"gerekçe koruma amaçlı (1): içerik tutarsızlığı yok", true, true, 60, 1, true, "belirlenemiyor", []string{"reason"}},
		{"gerekçe koruma amaçlı (3): içerik tutarsızlığı yok", true, true, 60, 3, true, "belirlenemiyor", []string{"reason"}},
		{"gerekçe kayıtta yok: içerik bilinmiyor", true, true, 60, 0, true, "belirlenemiyor", []string{"reason"}},
		{"geçici gerekçe ama süreklilik yaşı dolmadı", true, true, 10, 2, true, "belirlenemiyor", []string{"reason", "newInfo"}},
		{"yeni bilgi kanıtlanmadı", true, true, 60, 2, false, "belirlenemiyor", []string{"newInfo"}},
		{"gelecek zaman damgası: kayıt var, yaş negatif", true, true, -5, 2, true, "belirlenemiyor", []string{"reason", "newInfo"}},
		{"karar kaydı yok: üç koşul da eksik", true, false, -1, 0, false, "belirlenemiyor", []string{"reason", "function", "newInfo"}},
		{"kapalı değil: hüküm yüzeyi yok", false, true, 60, 2, true, "", nil},
	}
	for _, c := range cases {
		got, absent := lockVerdictForStep(c.disabled, c.hasRecord, c.ageDays, c.reason, c.newInfo)
		if got != c.want || !reflect.DeepEqual(absent, c.wantAbsent) {
			t.Errorf("%s: got (%q, %v), want (%q, %v)", c.name, got, absent, c.want, c.wantAbsent)
		}
	}
}

func TestNewInfoProvenForStep(t *testing.T) {
	const decision = int64(1000)
	entry := func(at int64, spots ...BloatSpot) kesifCacheEntry {
		return kesifCacheEntry{AtUnix: at, Spots: spots}
	}
	cases := []struct {
		name    string
		history []kesifCacheEntry
		want    bool
	}{
		{"öncesi ölçülmüş 0, sonrası >0", []kesifCacheEntry{
			entry(900, BloatSpot{Step: "apt", Status: "ok", Bytes: 0}),
			entry(1100, BloatSpot{Step: "apt", Status: "ok", Bytes: 50}),
		}, true},
		{"öncesi ölçülmemiş (eski): tetikleyici kurulur, hüküm kurulamaz", []kesifCacheEntry{
			entry(900, BloatSpot{Step: "apt", Status: "eski", Bytes: 0}),
			entry(1100, BloatSpot{Step: "apt", Status: "ok", Bytes: 50}),
		}, false},
		{"öncesi kısmi 0: yokluk kanıtlanmadı", []kesifCacheEntry{
			entry(900, BloatSpot{Step: "apt", Status: "partial", Bytes: 0}),
			entry(1100, BloatSpot{Step: "apt", Status: "ok", Bytes: 50}),
		}, false},
		{"öncesi tarama yok (budanmış)", []kesifCacheEntry{
			entry(1100, BloatSpot{Step: "apt", Status: "ok", Bytes: 50}),
		}, false},
		{"sonrası 0: yeni bilgi yok", []kesifCacheEntry{
			entry(900, BloatSpot{Step: "apt", Status: "ok", Bytes: 0}),
			entry(1100, BloatSpot{Step: "apt", Status: "ok", Bytes: 0}),
		}, false},
		{"kararda potansiyel zaten biliniyordu", []kesifCacheEntry{
			entry(900, BloatSpot{Step: "apt", Status: "ok", Bytes: 30}),
			entry(1100, BloatSpot{Step: "apt", Status: "ok", Bytes: 50}),
		}, false},
		{"öncesi en yeni tarama ölçülmüş 0 (eski >0'a bakılmaz)", []kesifCacheEntry{
			entry(800, BloatSpot{Step: "apt", Status: "ok", Bytes: 30}),
			entry(900, BloatSpot{Step: "apt", Status: "ok", Bytes: 0}),
			entry(1100, BloatSpot{Step: "apt", Status: "partial", Bytes: 50}),
		}, true},
	}
	for _, c := range cases {
		if got := newInfoProvenForStep(c.history, "apt", decision); got != c.want {
			t.Errorf("%s: got %v, want %v", c.name, got, c.want)
		}
	}
}
