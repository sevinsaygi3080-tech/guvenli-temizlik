package main

import (
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"testing"
)

// TestConfigSchemaGoKeys: config-schema.tsv'de "go" yüzeyli anahtarlarla
// app_ayar.go'nun okuduğu/yazdığı anahtarlar aynı küme olmalı; Go
// varsayılanları şemadaki varsayılanlarla birebir örtüşmelidir. Sapma,
// betik <-> arayüz yapılandırma sürüklenmesini yakalar.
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
		if len(f) < 6 {
			t.Fatalf("şema satırı bozuk (6 sütun bekleniyor): %q", line)
		}
		for _, surface := range strings.Split(f[5], ",") {
			if surface == "go" {
				schemaGo[f[0]] = f[1]
			}
		}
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
