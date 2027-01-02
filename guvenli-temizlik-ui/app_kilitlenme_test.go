package main

import (
	"reflect"
	"testing"
)

func TestLockVerdictForStep(t *testing.T) {
	cases := []struct {
		name       string
		disabled   bool
		ageDays    int64
		reason     int
		changed    bool
		want       string
		wantAbsent []string
	}{
		{"üç koşul birlikte", true, 60, 2, true, "kilitlenme", nil},
		{"gerekçe koruma amaçlı (1): içerik tutarsızlığı yok", true, 60, 1, true, "belirlenemiyor", []string{"reason"}},
		{"gerekçe koruma amaçlı (3): içerik tutarsızlığı yok", true, 60, 3, true, "belirlenemiyor", []string{"reason"}},
		{"gerekçe kayıtta yok: içerik bilinmiyor", true, 60, 0, true, "belirlenemiyor", []string{"reason"}},
		{"geçici gerekçe ama süreklilik yaşı dolmadı", true, 10, 2, true, "belirlenemiyor", []string{"reason", "newInfo"}},
		{"yeni bilgi yok", true, 60, 2, false, "belirlenemiyor", []string{"newInfo"}},
		{"yeni bilgi var ama süreklilik yaşı dolmadı", true, 29, 2, true, "belirlenemiyor", []string{"reason", "newInfo"}},
		{"karar kaydı yok: üç koşul da eksik", true, -1, 0, false, "belirlenemiyor", []string{"reason", "function", "newInfo"}},
		{"kapalı değil: hüküm yüzeyi yok", false, 60, 2, true, "", nil},
	}
	for _, c := range cases {
		got, absent := lockVerdictForStep(c.disabled, c.ageDays, c.reason, c.changed)
		if got != c.want || !reflect.DeepEqual(absent, c.wantAbsent) {
			t.Errorf("%s: got (%q, %v), want (%q, %v)", c.name, got, absent, c.want, c.wantAbsent)
		}
	}
}
