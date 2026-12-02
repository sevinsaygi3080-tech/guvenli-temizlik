# Güvenli Temizlik — Masaüstü Arayüzü (Wails + Go)

Mevcut `guvenli-temizlik.sh` betiğini modern bir masaüstü uygulamasına dönüştüren Wails projesi.

## Özellikler (şu an)

- **Adım seçimi**: apt, journal, tmpfiles, npm, docker, pip, pycache, dup, big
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
wails dev
```

## Derleme

```bash
cd guvenli-temizlik-ui
wails build
```

Çıktı: `build/bin/guvenli-temizlik-ui`

## Proje yapısı

```
guvenli-temizlik-ui/
├── app.go          # Go backend (GetAvailableSteps, DryRunCleanup)
├── main.go         # Wails giriş noktası
├── frontend/       # Vanilla JS + Vite arayüz
└── wails.json
```

## Sonraki adımlar

1. Plan / Apply akışı (güvenli silme onayı)
2. Çöp kutusu ve geri alma arayüzü
3. Ayarlar ekranı
4. Linux paketleme (AppImage / deb)
