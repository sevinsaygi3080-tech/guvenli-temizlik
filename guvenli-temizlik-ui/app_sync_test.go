package main

import (
	"os"
	"path/filepath"
	"reflect"
	"regexp"
	"sort"
	"strings"
	"testing"
)

// TestWailsBindingsMatchAppMethods: Wails bağlamaları (wailsjs App.js)
// App'in dışa açık metotlarıyla senkron kalmalı. Yeni bir Go metodu eklenip
// bağlamalar yenilenmezse arayüz çağrısı çalışma zamanında sessizce kırılır;
// bu test derlemede yakalar.
func TestWailsBindingsMatchAppMethods(t *testing.T) {
	bindingsPath := filepath.Join("frontend", "wailsjs", "go", "main", "App.js")
	data, err := os.ReadFile(bindingsPath)
	if err != nil {
		t.Fatalf("bağlama dosyası okunamadı (%s): %v", bindingsPath, err)
	}
	re := regexp.MustCompile(`(?m)^export function ([A-Za-z]+)\(`)
	bound := map[string]bool{}
	for _, m := range re.FindAllStringSubmatch(string(data), -1) {
		bound[m[1]] = true
	}
	if len(bound) == 0 {
		t.Fatalf("bağlama dosyasında ihraç bulunamadı: %s", bindingsPath)
	}

	appType := reflect.TypeOf(&App{})
	methods := map[string]bool{}
	for i := 0; i < appType.NumMethod(); i++ {
		methods[appType.Method(i).Name] = true
	}

	var unbound, stale []string
	for name := range methods {
		if !bound[name] {
			unbound = append(unbound, name)
		}
	}
	for name := range bound {
		if !methods[name] {
			stale = append(stale, name)
		}
	}
	sort.Strings(unbound)
	sort.Strings(stale)
	if len(unbound) > 0 {
		t.Errorf("App.js'de bağlanmamış App metotları (wails generate gerekli): %s",
			strings.Join(unbound, ", "))
	}
	if len(stale) > 0 {
		t.Errorf("App.js'de olmayan App metotlarına işaret eden bağlamalar: %s",
			strings.Join(stale, ", "))
	}
}

// TestScheduledTaskDefinitionsMatchTimerFiles: UI'da gösterilen zamanlanmış
// görev kimlikleri systemd/ altındaki .timer dosyalarıyla birebir eşleşmeli;
// yeni bir zamanlayıcı eklenip UI listesi güncellenmezse görev kartı sessizce
// eksik kalır.
func TestScheduledTaskDefinitionsMatchTimerFiles(t *testing.T) {
	entries, err := os.ReadDir(filepath.Join("..", "systemd"))
	if err != nil {
		t.Skipf("systemd dizini okunamadı: %v", err)
	}
	timerIDs := map[string]bool{}
	for _, e := range entries {
		name := e.Name()
		if strings.HasPrefix(name, "guvenli-temizlik-") && strings.HasSuffix(name, ".timer") {
			id := strings.TrimSuffix(strings.TrimPrefix(name, "guvenli-temizlik-"), ".timer")
			timerIDs[id] = true
		}
	}
	if len(timerIDs) == 0 {
		t.Fatalf("systemd/ altında zamanlayıcı bulunamadı")
	}
	defined := map[string]bool{}
	for _, d := range scheduledTaskDefinitions {
		defined[d.id] = true
	}
	for id := range timerIDs {
		if !defined[id] {
			t.Errorf("zamanlayıcı dosyası var ama UI tanımı yok: guvenli-temizlik-%s.timer", id)
		}
	}
	for id := range defined {
		if !timerIDs[id] {
			t.Errorf("UI tanımı var ama zamanlayıcı dosyası yok: %s", id)
		}
	}
}
