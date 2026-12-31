# Güvenli Temizlik — Masaüstü Arayüzü (Wails + Go)

Mevcut `guvenli-temizlik.sh` betiğini modern bir masaüstü uygulamasına dönüştüren Wails projesi.

## Özellikler (şu an)

- **Adım seçimi**: apt, journal, tmpfiles, npm, docker, pip, pycache, cache, crash, coredump, oldlogs, aptlists, browsercache, dup, big
- **Plan Oluştur**: Seçilen dosya adımlarını (`dup`, `big`) `--plan` + `--sadece` ile hazırlar; dosya sayısı ve toplam boyut gösterilir. **Hiçbir dosya silinmez.**
- **Uygula**: Planı onay penceresinden sonra `--apply` ile uygular. Onay penceresi silinecek gerçek yolları adım adım listeler; uzun listeler “+N dosya daha…” satırıyla kısaltılır. Her yol silinmeden hemen önce yeniden doğrulanır; plandan sonra değişen dosyalar atlanır.
- Sistem adımları (apt, journal, npm, ...) plan biçimine dahil değildir; uçbirimdeki betikle çalıştırılır.
- **Dry-Run** butonu: Seçilen adımları `--dry-run` + `--sadece` ile çalıştırır. **Hiçbir dosya silinmez.**
- Betik yolu otomatik bulunur (UI projesinin bir üst dizinindeki `guvenli-temizlik.sh`).

## Gereksinimler

- Go 1.22+
- Wails CLI (`go install github.com/wailsapp/wails/v2/cmd/wails@v2.17.3`)
- Node.js + npm (frontend için)
- System libs: `libgtk-3-dev`, `libwebkit2gtk-4.1-dev`, `pkg-config` (Debian/Ubuntu; trixie ships webkit2gtk 4.1 only)

## Geliştirme

```bash
cd guvenli-temizlik-ui
wails dev -tags webkit2_41
```

(webkit2gtk 4.1-only dağıtımlarda `-tags webkit2_41` gerekir; aşağıdaki Derleme notuna bakın.)

## Derleme

```bash
cd guvenli-temizlik-ui
wails build -tags webkit2_41
```

Çıktı: `build/bin/guvenli-temizlik-ui`

Not: `-tags webkit2_41`, dağıtım yalnızca webkit2gtk 4.1'i sunuyorsa (örn. Debian trixie) gereklidir; yalnız 4.0 bulunan sistemlerde etiketsiz `wails build` çalışır.

## Proje yapısı

```
guvenli-temizlik-ui/
├── app.go          # Go backend (GetAvailableSteps, DryRunCleanup, CreatePlan, ApplyPlan)
├── main.go         # Wails giriş noktası
├── frontend/       # Vanilla JS + Vite arayüz
└── wails.json
```

## Dil (Türkçe / English)

Arayüz varsayılan olarak Türkçe açılır; üst bardaki dil seçiciyle
**English**'e geçilebilir (seçim `localStorage`'da saklanır;
`?lang=en` de aynı açılışı sağlar). Çeviri katmanı
`frontend/src/i18n.mjs` içindedir: arayüzün kendi metinleri sözlükten
gelir; Go/betikten gelen sabit sözlük (adım/kategori etiketleri, tarama
noktası etiketleri, plan sinyalleri ve önerileri) kaynakta Türkçe kalır
ve gösterimde çevrilir — plan biçimi ve shell↔Go paritesi değişmez.
Yeni kullanıcı metni eklerken anahtarı iki sözlüğe de ekleyin;
`src/i18n.test.mjs` sözlük paritesini ve backend etiket kapsamını sınar.
Çıktı günlüğü (çekirdek betik çıktısı) iki dilde de Türkçe kalır.

## Sonraki adımlar

1. Çöp kutusu ve geri alma arayüzü
2. Ayarlar ekranı
3. Linux paketleme (AppImage / deb)
