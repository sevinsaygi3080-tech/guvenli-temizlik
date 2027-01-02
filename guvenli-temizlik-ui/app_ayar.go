package main

import (
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
)

// KesifAyarlari, zamanlanan keşif büyüme uyarı eşiklerini taşır. Etkili
// değer önceliği betikle aynıdır: ortam değişkeni > yapılandırma dosyası
// (guvenli-temizlik.conf) > varsayılan.
type KesifAyarlari struct {
	AlertBytes  int64  `json:"alertBytes"`
	AlertPct    int    `json:"alertPct"`
	EnvOverride bool   `json:"envOverride"`
	ConfigPath  string `json:"configPath"`
}

const (
	kesifAlertBytesDefault = 2147483648 // 2 GiB
	kesifAlertPctDefault   = 50
)

// kesifConfigPath, betiğin CONFIG_FILE yoluyla aynı dosyayı verir:
// ${XDG_CONFIG_HOME:-$HOME/.config}/guvenli-temizlik.conf
func kesifConfigPath() (string, error) {
	dir, err := xdgDir("XDG_CONFIG_HOME", ".config")
	if err != nil {
		return "", err
	}
	return filepath.Join(dir, "guvenli-temizlik.conf"), nil
}

// readConfigValue, conf dosyasındaki ilk anahtar=değer satırını döndürür;
// betik okuyucusu da ortam değişkeni yokken ilk eşleşmeyi uygular ve
// sonrakileri yok sayar. Esneklik betikle aynı: boşluklar ve # sonrası
// yorum kırpılır.
func readConfigValue(path, key string) (string, bool) {
	data, err := os.ReadFile(path)
	if err != nil {
		return "", false
	}
	for _, line := range strings.Split(string(data), "\n") {
		if before, _, ok := strings.Cut(line, "#"); ok {
			line = before
		}
		k, v, ok := strings.Cut(line, "=")
		if ok && strings.TrimSpace(k) == key {
			return strings.TrimSpace(v), true
		}
	}
	return "", false
}

func parseNonNegativeInt(text string, dst *int64) {
	if n, err := strconv.ParseInt(strings.TrimSpace(text), 10, 64); err == nil && n >= 0 {
		*dst = n
	}
}

// KesifAyarlari etkin keşif uyarı eşiklerini döndürür.
func (a *App) KesifAyarlari() KesifAyarlari {
	path, err := kesifConfigPath()
	out := KesifAyarlari{
		AlertBytes: kesifAlertBytesDefault,
		AlertPct:   kesifAlertPctDefault,
		ConfigPath: path,
	}
	if err == nil {
		if v, ok := readConfigValue(path, "KESIF_ALERT_BYTES"); ok {
			parseNonNegativeInt(v, &out.AlertBytes)
		}
		if v, ok := readConfigValue(path, "KESIF_ALERT_PCT"); ok {
			var pct int64
			parseNonNegativeInt(v, &pct)
			out.AlertPct = int(pct)
		}
	} else {
		// Yol belirlenemezse (HOME yok) CWD'deki dosyayı okumayız; ortam
		// değişkenleri yine de uygulanır.
		out.ConfigPath = ""
	}
	// Ortam değişkeni yapılandırmayı ezer (betikle aynı öncelik); arayüz
	// bunu EnvOverride ile işaretler ki kaydedilen değerin etkisiz olduğu
	// kullanıcıya gösterilebilsin.
	if v, set := os.LookupEnv("KESIF_ALERT_BYTES"); set {
		out.EnvOverride = true
		parseNonNegativeInt(v, &out.AlertBytes)
	}
	if v, set := os.LookupEnv("KESIF_ALERT_PCT"); set {
		out.EnvOverride = true
		var pct int64
		parseNonNegativeInt(v, &pct)
		out.AlertPct = int(pct)
	}
	return out
}

// KesifAyarlariKaydet eşikleri yapılandırma dosyasına yazar. Yazım,
// betiğin write_config_setting davranışını aynalar: anahtar satırı
// yerinde değiştirilir (diğer satırlar ve yorumlar korunur), yoksa sona
// eklenir; dosya aynı dizinde geçici adla atomik yerine konur.
func (a *App) KesifAyarlariKaydet(alertBytes int64, alertPct int) error {
	if alertBytes < 0 {
		return fmt.Errorf("büyüme eşiği negatif olamaz")
	}
	if alertPct < 0 || alertPct > 100 {
		return fmt.Errorf("yüzde eşiği 0-100 aralığında olmalı")
	}
	path, err := kesifConfigPath()
	if err != nil {
		return fmt.Errorf("yapılandırma yolu belirlenemedi: %w", err)
	}
	configWriteMu.Lock()
	defer configWriteMu.Unlock()
	return writeConfigSettings(path,
		[2]string{"KESIF_ALERT_BYTES", strconv.FormatInt(alertBytes, 10)},
		[2]string{"KESIF_ALERT_PCT", strconv.Itoa(alertPct)})
}

// configWriteMu, yapılandırma dosyasındaki okuma-değiştirme-yazma
// turlarını serileştirir: eşzamanlı iki yazıcı (ör. iki adım kartından
// eşzamanlı etkinleştirme) birbirinin değişikliğini ezemez. Kilit tek
// uygulama örneği varsayımıyla süreç içi yeterlidir.
var configWriteMu sync.Mutex

// writeConfigSettings, anahtar-değer çiftlerini tek okuma-yazma turunda
// yazar: her anahtarın ilk satırı yerinde değiştirilir (sonrakiler
// düşürülür), yoksa sona eklenir; dosya aynı dizinde geçici adla atomik
// yerine konur. Betiğin write_config_setting davranışını aynalar; çiftli
// yazım tek dosyada atomik bittiği için yarım kayıt oluşmaz.
func writeConfigSettings(path string, pairs ...[2]string) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	var lines []string
	if data, err := os.ReadFile(path); err == nil {
		if trimmed := strings.TrimRight(string(data), "\n"); trimmed != "" {
			lines = strings.Split(trimmed, "\n")
		}
	}
	values := make(map[string]string, len(pairs))
	for _, p := range pairs {
		values[p[0]] = p[1]
	}
	written := map[string]bool{}
	var kept []string
	for _, line := range lines {
		k, _, ok := strings.Cut(line, "=")
		if ok {
			key := strings.TrimSpace(k)
			if v, wanted := values[key]; wanted {
				if !written[key] {
					kept = append(kept, key+"="+v)
					written[key] = true
				}
				continue
			}
		}
		kept = append(kept, line)
	}
	for _, p := range pairs {
		if !written[p[0]] {
			kept = append(kept, p[0]+"="+values[p[0]])
		}
	}
	content := strings.Join(kept, "\n") + "\n"
	tmp, err := os.CreateTemp(dir, ".guvenli-temizlik.*")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	defer os.Remove(tmpName)
	if _, err := tmp.WriteString(content); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	return os.Rename(tmpName, path)
}

// atlaTokens, ATLA değerini boşluk/tab/virgülle ayrıştırır;
// betiğin parse_step_list token düzeninin aynısı.
func atlaTokens(raw string) []string {
	return strings.FieldsFunc(raw, func(r rune) bool {
		return r == ' ' || r == '\t' || r == ','
	})
}

// skippedStepIDs, betiğin kalıcı atlama listesini (ATLA) döndürür.
// Öncelik betikle aynı: ATLA ortam değişkeni config dosyasını ezer.
func skippedStepIDs() (map[string]bool, bool) {
	raw := ""
	envSet := false
	if v, set := os.LookupEnv("ATLA"); set {
		raw, envSet = v, true
	} else if path, err := kesifConfigPath(); err == nil {
		raw, _ = readConfigValue(path, "ATLA")
	}
	out := map[string]bool{}
	for _, tok := range atlaTokens(raw) {
		out[tok] = true
	}
	return out, envSet
}

// SetStepSkipped, adımı kalıcı atlama listesine (ATLA) ekler veya çıkarır.
// Liste betikle paylaşılır: atlanan adım CLI'de de koşmaz. ATLA ortam
// değişkeni ayarlıyken yazma reddedilir (yazılan değer etkisiz olurdu).
// Boş liste "ATLA=" satırı olarak kalır; betik de öyle yazar.
// reason (M7): kapatırken belirtilen gerekçe kodu (0 = belirtilmedi,
// 1..3 = kod listesi); yalnız skipped=true iken kabul edilir ve
// kararlar.tsv'ye yazılır. Açarken reason sıfır olmalıdır.
func (a *App) SetStepSkipped(stepID string, skipped bool, reason int) error {
	if !knownStepID(stepID) {
		return fmt.Errorf("bilinmeyen adım: %s", stepID)
	}
	if reason < 0 || reason > 3 {
		return fmt.Errorf("geçersiz gerekçe kodu: %d", reason)
	}
	if !skipped && reason != 0 {
		return fmt.Errorf("gerekçe yalnız adım kapatılırken verilebilir")
	}
	if _, set := os.LookupEnv("ATLA"); set {
		return fmt.Errorf("ATLA ortam değişkeni ayarlı; önce onu kaldırın")
	}
	path, err := kesifConfigPath()
	if err != nil {
		return fmt.Errorf("yapılandırma yolu belirlenemedi: %w", err)
	}
	configWriteMu.Lock()
	defer configWriteMu.Unlock()
	var ids []string
	seen := map[string]bool{}
	if v, ok := readConfigValue(path, "ATLA"); ok {
		for _, tok := range atlaTokens(v) {
			if !seen[tok] {
				seen[tok] = true
				ids = append(ids, tok)
			}
		}
	}
	out := make([]string, 0, len(ids)+1)
	for _, id := range ids {
		if id != stepID {
			out = append(out, id)
		}
	}
	if skipped {
		out = append(out, stepID)
	}
	if err := writeConfigSettings(path, [2]string{"ATLA", strings.Join(out, " ")}); err != nil {
		return err
	}
	// Açma/kapama kararı kararlar.tsv'ye de düşer: M1 yaşı ve karşı
	// örnek tetikleyicisi (15) son "hayır" zamanına dayanır; GUI'den
	// yapılan kapatma da kayda geçmezse tetikleyici eski kanıtla
	// yanlış kurulur. Kayda yazılamazsa yapılandırma geri alınır:
	// gerekçesiz kapatma başarı sayılmaz, hata arayüze gösterilir.
	if err := recordDecision(stepID, skipped, reason); err != nil {
		_, _ = writeConfigSettings(path, [2]string{"ATLA", strings.Join(ids, " ")})
		return fmt.Errorf("karar kaydı yazılamadı, değişiklik geri alındı: %w", err)
	}
	return nil
}

// DurumAyarlari, aracın kendi kalıcı kayıtlarının büyüme bütçesidir.
// Betikle aynı öncelik: ortam değişkeni > yapılandırma dosyası > varsayılan.
type DurumAyarlari struct {
	MaxBytes    int64  `json:"maxBytes"`
	MaxAgeDays  int    `json:"maxAgeDays"`
	EnvOverride bool   `json:"envOverride"`
	ConfigPath  string `json:"configPath"`
}

const (
	durumMaxBytesDefault   = 52428800 // 50 MiB
	durumMaxAgeDaysDefault = 90
)

// DurumAyarlari etkin durum bütçesini döndürür.
func (a *App) durumAyarlari() DurumAyarlari {
	path, err := kesifConfigPath()
	out := DurumAyarlari{
		MaxBytes:   durumMaxBytesDefault,
		MaxAgeDays: durumMaxAgeDaysDefault,
		ConfigPath: path,
	}
	if err == nil {
		if v, ok := readConfigValue(path, "DURUM_MAX_BYTES"); ok {
			parseNonNegativeInt(v, &out.MaxBytes)
		}
		if v, ok := readConfigValue(path, "DURUM_MAX_AGE_DAYS"); ok {
			var days int64
			parseNonNegativeInt(v, &days)
			if days <= 3650 {
				out.MaxAgeDays = int(days)
			}
		}
	} else {
		out.ConfigPath = ""
	}
	if v, set := os.LookupEnv("DURUM_MAX_BYTES"); set {
		out.EnvOverride = true
		parseNonNegativeInt(v, &out.MaxBytes)
	}
	if v, set := os.LookupEnv("DURUM_MAX_AGE_DAYS"); set {
		out.EnvOverride = true
		var days int64
		parseNonNegativeInt(v, &days)
		if days <= 3650 {
			out.MaxAgeDays = int(days)
		}
	}
	return out
}
