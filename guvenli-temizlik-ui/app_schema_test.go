package main

import (
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"testing"
)

// TestConfigSchemaGoKeys: config-schema.tsv tek kaynak — go yüzeyli
// anahtarlar app_ayar.go'nun okuduğu/yazdığı anahtarlarla aynı küme olmalı;
// Go varsayılanları şemadaki varsayılanlarla birebir örtüşmelidir. Ayrıca
// yeni sütunlar (ORTAM, UI_GORUNUR, ACIKLAMA) şema iç tutarlılığı için
// doğrulanır. Sapma, betik <-> arayüz yapılandırma sürüklenmesini yakalar.
func TestConfigSchemaGoKeys(t *testing.T) {
	schemaPath := filepath.Join("..", "config-schema.tsv")
	data, err := os.ReadFile(schemaPath)
	if err != nil {
		t.Fatalf("şema okunamadı: %v", err)
	}
	schemaGo := map[string]string{} // anahtar -> varsayılan
	for _, line := range strings.Split(string(data), "\n") {
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		f := strings.Split(line, "\t")
		if len(f) < 9 {
			t.Fatalf("şema satırı bozuk (9 sütun bekleniyor: anahtar varsayılan alt üst birim yüzeyler ortam ui_gorunur açıklama): %q", line)
		}
		key, def, minv, maxv, surfaces, envName, uiVisible, desc := f[0], f[1], f[2], f[3], f[5], f[6], f[7], f[8]
		if strings.TrimSpace(desc) == "" {
			t.Errorf("şema açıklaması boş: %s", key)
		}
		if uiVisible != "evet" && uiVisible != "hayir" {
			t.Errorf("UI_GORUNUR evet/hayir olmalı: %s=%s", key, uiVisible)
		}
		hasEnv := false
		hasGo := false
		for _, surface := range strings.Split(surfaces, ",") {
			switch surface {
			case "env":
				hasEnv = true
			case "go":
				hasGo = true
				schemaGo[key] = def
			}
		}
		if hasEnv && envName != key {
			t.Errorf("env yüzeyli anahtarın ORTAM sütunu anahtarla aynı olmalı: %s (ortam=%s)", key, envName)
		}
		if !hasEnv && envName != "-" {
			t.Errorf("env yüzeyi olmayan anahtarın ORTAM sütunu '-' olmalı: %s (ortam=%s)", key, envName)
		}
		if hasGo && uiVisible != "evet" {
			t.Errorf("go yüzeyli anahtar UI_GORUNUR=evet olmalı: %s", key)
		}
		if !hasGo && uiVisible != "evet" {
			// UI_GORUNUR=evet sadece go yüzeyi için (grafik ayar ekranı)
		}
		if !hasGo && uiVisible == "evet" {
			t.Errorf("go yüzeyi olmayan anahtar UI_GORUNUR=evet olamaz: %s", key)
		}
		if minv != "-" {
			if _, err := strconv.ParseInt(minv, 10, 64); err != nil {
				t.Errorf("ALT sayı değil: %s=%s", key, minv)
			}
		}
		if maxv != "-" {
			if _, err := strconv.ParseInt(maxv, 10, 64); err != nil {
				t.Errorf("ÜST sayı değil: %s=%s", key, maxv)
			}
		}
		_ = def
	}
	if len(schemaGo) == 0 {
		t.Fatal("şemada go yüzeyli anahtar yok")
	}

	src, err := os.ReadFile("app_ayar.go")
	if err != nil {
		t.Fatalf("app_ayar.go okunamadı: %v", err)
	}
	// readConfigValue(path, "ANAHTAR") okumaları ve setLine("ANAHTAR", ...)
	// yazmaları aynı anahtar kümesinde olmalı.
	re := regexp.MustCompile(`(?:readConfigValue|setLine)\([^)]*?"([A-Z][A-Z0-9_]*)"`)
	goKeys := map[string]bool{}
	for _, m := range re.FindAllStringSubmatch(string(src), -1) {
		goKeys[m[1]] = true
	}
	for key, def := range schemaGo {
		if !goKeys[key] {
			t.Errorf("şemada go işaretli ama Go okumuyor: %s", key)
		}
		switch key {
		case "KESIF_ALERT_BYTES":
			if got, _ := strconv.ParseInt(def, 10, 64); got != kesifAlertBytesDefault {
				t.Errorf("KESIF_ALERT_BYTES varsayılanı şema (%s) != Go (%d)", def, kesifAlertBytesDefault)
			}
		case "KESIF_ALERT_PCT":
			if got, _ := strconv.Atoi(def); got != kesifAlertPctDefault {
				t.Errorf("KESIF_ALERT_PCT varsayılanı şema (%s) != Go (%d)", def, kesifAlertPctDefault)
			}
		case "DURUM_MAX_BYTES":
			if got, _ := strconv.ParseInt(def, 10, 64); got != durumMaxBytesDefault {
				t.Errorf("DURUM_MAX_BYTES varsayılanı şema (%s) != Go (%d)", def, durumMaxBytesDefault)
			}
		case "DURUM_MAX_AGE_DAYS":
			if got, _ := strconv.Atoi(def); got != durumMaxAgeDaysDefault {
				t.Errorf("DURUM_MAX_AGE_DAYS varsayılanı şema (%s) != Go (%d)", def, durumMaxAgeDaysDefault)
			}
		}
	}
	for key := range goKeys {
		if _, ok := schemaGo[key]; !ok {
			t.Errorf("Go okuyor ama şemada go işareti yok: %s", key)
		}
	}
}
