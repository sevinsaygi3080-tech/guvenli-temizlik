# Güvenli Temizlik — Masaüstü Arayüzü (Wails + Go)

Mevcut `guvenli-temizlik.sh` betiğini modern bir masaüstü uygulamasına dönüştüren Wails projesi.

## Özellikler (şu an)

- **Adım seçimi**: apt, journal, tmpfiles, npm, docker, pip, pycache, dup, big
- **Plan Oluştur**: Seçilen dosya adımlarını (`dup`, `big`) `--plan` + `--sadece` ile hazırlar; dosya sayısı ve toplam boyut gösterilir. **Hiçbir dosya silinmez.**
- **Uygula**: Planı onay penceresinden sonra `--apply` ile uygular. Onay penceresi silinecek gerçek yolları adım adım listeler; uzun listeler “+N dosya daha…” satırıyla kısaltılır. Her yol silinmeden hemen önce yeniden doğrulanır; plandan sonra değişen dosyalar atlanır.
- Sistem adımları (apt, journal, npm, ...) plan biçimine dahil değildir; uçbirimdeki betikle çalıştırılır.
- **Dry-Run** butonu: Seçilen adımları `--dry-run` + `--sadece` ile çalıştırır. **Hiçbir dosya silinmez.**
- Betik yolu otomatik bulunur (UI projesinin bir üst dizinindeki `guvenli-temizlik.sh`).

## Gereksinimler

- Go 1.22+
- Wails CLI (`go install github.com/wailsapp/wails/v2/cmd/wails@v2.10.0`)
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

## Sonraki adımlar

1. Çöp kutusu ve geri alma arayüzü
2. Ayarlar ekranı
3. Linux paketleme (AppImage / deb)
