# Paketleme biçimleri

| Biçim | Durum | Nerede tanımlı |
|---|---|---|
| `.deb` | Release'te yayımlanır; CI kur/kaldır turu var | `scripts/build-deb.sh` |
| AppImage (x86_64/aarch64) | Release'te yayımlanır; CI içerik/ISA/betik dumanı var | `scripts/build-appimage.sh` |
| Fedora RPM (`.rpm`) | Release'te yayımlanır; Fedora konteynerinde kur/kaldır turu var | `packaging/fedora/guvenli-temizlik.spec`, `scripts/build-rpm.sh`, `scripts/ci-rpm-roundtrip.sh` |
| AUR (Arch) | Etiket itişinde hazırlanır; yayımlama `AUR_SSH_PRIVATE_KEY` tanımlıysa otomatik | `packaging/aur/PKGBUILD` |
| Launchpad PPA (Ubuntu) | Etiket itişinde hazırlanır; imza+yükleme GPG/SSH anahtarları ve `GT_PPA_ID` tanımlıysa denenir | `packaging/ppa/debian/`, `scripts/build-ppa-source.sh` |

Ortak kurulum düzeni (üçünde de aynı): betik ve Python yardımcıları
`/usr/lib/guvenli-temizlik/`, komutlar `/usr/bin/guvenli-temizlik` ve
`/usr/bin/guvenli-temizlik-ui` sembolik bağlantıları, systemd **kullanıcı**
birimleri `/usr/lib/systemd/user/`, masaüstü başlatıcısı ve simge,
man sayfası; sudoers örnekleri ve kaldırma/duman betikleri
`/usr/share/doc/guvenli-temizlik/` altında belge olarak gelir ve
`/etc/sudoers.d` altına kendiliğinden kurulmaz.

> Lisans notu: Proje **AGPL-3.0-or-later** ile lisanslanmıştır (`LICENSE`
dosyası kökte). Paket tanımları (spec, PKGBUILD, PPA `copyright`) bu
lisansı beyan eder; Nunito yazı tipi ayrıca OFL-1.1 altındadır.

## AppImage

```bash
scripts/build-appimage.sh guvenli-temizlik-ui/build/bin/guvenli-temizlik-ui \
  x86_64 v1.0.83 ./Guvenli_Temizlik-1.0.83-x86_64.AppImage
```

Önce arayüz ikilisi derlenmelidir (`wails build -tags webkit2_41`; CI ile
aynı CLI sürümü: `go install github.com/wailsapp/wails/v2/cmd/wails@v2.17.3`).
Betik AppDir'e arayüz ikilisini, `guvenli-temizlik.sh` ve Python
yardımcılarını `usr/lib/guvenli-temizlik` altına koyar; simge, masaüstü
dosyası ve `AppRun` bağlantısını ekler. appimagetool 1.9.1 ve
type2-runtime 20251108 sabit sürümleri SHA-256 doğrulamasıyla indirilir ve
`~/.cache/guvenli-temizlik` altında önbelleğe alınır. Araç sürümü
yükseltirken sürüm sabitlerini, SHA-256 değerlerini ve ISA denetimini
güncelleyin.

`--betik-yolu` bayrağı, ikilinin/AppImage'ın temizlik betiğini hangi
yoldan çözdüğünü yazdırır; release duman testi bununla AppImage içi betik
çözümünü doğrular. Yayımlanmış bir sürümü baştan sona indirip denetlemek
için: `scripts/verify-release.sh vX.Y.Z` (imza, SHA-256 özetleri, ISA
notu, AppImage betik yolu). Sabit araç sürümleri haftalık
`.github/workflows/appimage-tools.yml` işiyle `scripts/check-appimage-tools.sh`
üzerinden denetlenir; yeni sürüm çıkarsa iş kırmızıya döner ve sürüm
sabitleri/SHA-256 güncellenir.

## Fedora RPM

```bash
# Fedora'da (ya da Fedora konteynerinde):
sudo dnf install -y rpm-build golang nodejs npm gcc glibc-devel \
  pkgconf-pkg-config webkit2gtk4.1-devel gtk3-devel libsoup3-devel \
  systemd-rpm-macros desktop-file-utils
scripts/build-rpm.sh 1.0.83 ./guvenli-temizlik-1.0.83-1.fc42.x86_64.rpm
sudo dnf install -y ./guvenli-temizlik-1.0.83-1.fc42.x86_64.rpm
```

Hızlı deneme için önceden derlenmiş arayüz verilebilir:
`GT_RPM_UI_BIN=/yol/guvenli-temizlik-ui scripts/build-rpm.sh ...`
spec'in kaynak derleme adımını atlar. Release işi arayüzü `ui` işinden alıp
Fedora konteynerinde **önceden derlenmiş** ikiliyle paketler ve kur/kaldır
turundan geçirir; kaynak derleme yolu yerel kullanım için korunur.

Fedora/Arch düzeninde haftalık temizlik biriminden `apt` adımı çıkarılır
(`apt`/`aptlists` bu dağıtımlarda yoktur; journal/tmpfiles/pip/pycache/cache/browsercache aynen sürer).

## AUR (Arch Linux)

`packaging/aur/PKGBUILD` Arch paketini kaynaktan (git etiketi
`v$pkgver`) derler; ön yüz için `npm ci` + `npm run build`, arayüz için
`go build -tags "production webkit2_41"` kullanır.

Yayınlamak için (sürdürücüde AUR hesabı ve SSH anahtarı gerekir):

```bash
scripts/aur-yayin.sh hazirla --cikti ~/aur/guvenli-temizlik
# Hazırlanan PKGBUILD/.SRCINFO'yu AUR deposuna kopyalayın:
git clone ssh://aur@aur.archlinux.org/guvenli-temizlik.git ~/aur-repo
cp ~/aur/guvenli-temizlik/PKGBUILD ~/aur/guvenli-temizlik/.SRCINFO ~/aur-repo/
git -C ~/aur-repo commit -m "guvenli-temizlik 1.0.83-1" && git -C ~/aur-repo push
```

Ya da doğrudan: `scripts/aur-yayin.sh yayinla --repo ~/aur-repo` kopyalar
ve commitler; ağa yalnızca `--push` ile çıkar. `hazirla` sürüm senkronunu
doğrular ve `.SRCINFO`yu üretir (`makepkg` yoksa eşdeğer üreteç).

Etiket (`v*`) itildiğinde release iş akışındaki `aur` işi paketi hazırlar
ve koşu artefaktı olarak sunar. Depo secret'ı `AUR_SSH_PRIVATE_KEY`
tanımlıysa aynı iş AUR deposunu klonlayıp `yayinla --push` ile yayımlar;
commit kimliği `GT_AUR_COMMIT_NAME`/`GT_AUR_COMMIT_EMAIL` değişkenlerinden
alınır (yoksa örnek sürdürücü adı kullanılır). Anahtar yoksa iş hazırlıkla
sınırlı kalır ve GitHub Release'i engellemez.

`pkgver` her sürümde etiketle güncellenir, ardından `.SRCINFO` yinelenir.

## Launchpad PPA (Ubuntu)

Hazırlayıcı imzalanmamış kaynak paketini üretir; imza ve yükleme
sürdürücünün Launchpad hesabı + OpenPGP anahtarıyla yapılır:

```bash
# Önce Release ikililerini indirin (ya da yerel derleme kullanın):
GT_PPA_MAINTAINER="Ad Soyad <eposta@ornek>" \
GT_PPA_UI_BIN_AMD64=/yol/guvenli-temizlik-ui-amd64 \
GT_PPA_UI_BIN_ARM64=/yol/guvenli-temizlik-ui-arm64 \
  scripts/ppa-yayin.sh hazirla --seri noble --cikti ./ppa-cikti
# (GT_PPA_UI_BIN_* yoksa depodaki yerel derleme ana mimari için kullanılır;
#  alt katmanda build-ppa-source.sh çağrılır.)

scripts/ppa-yayin.sh imzala --changes ./ppa-cikti/guvenli-temizlik_1.0.83~ppa1_source.changes --ppa <launchpad-kimligi>
```

İmzala adımı sürüm senkronunu doğrular, `debsign` + `dput` koşar.

Etiket itişinde `ppa` işi Release ikilileriyle kaynak paketini hazırlar
ve koşu artefaktı olarak sunar (`GT_PPA_MAINTAINER` değişkeni yoksa örnek
sürdürücüyle, yalnızca hazırlık doğrulaması için). İmza+yükleme yalnızca
`GT_PPA_GPG_PRIVATE_KEY` ve `GT_PPA_SSH_PRIVATE_KEY` secret'ları ile
`GT_PPA_ID` değişkeni tanımlıysa denenir; biri eksikse iş hazırlıkla
sınırlı kalır ve GitHub Release'i engellemez.

Arayüz ikilisi Launchpad builder'ları ağa erişemediğinden kaynakta
önceden derlenmiş gelir (bkz. `packaging/ppa/debian/rules` üstbilgisi).
Kullanıcılar sonrasında:

```bash
sudo add-apt-repository ppa:<launchpad-kimligi>/guvenli-temizlik
sudo apt update && sudo apt install guvenli-temizlik
```

## Doğrulama

```bash
bash scripts/packaging-test.sh   # tanım denetimleri + varsa RPM/PPA derlemesi
```

CI ayrıca Fedora konteynerinde RPM kur/kaldır turu koşar
(`scripts/ci-rpm-roundtrip.sh`).

## SBOM (SPDX)

`scripts/sbom.py` SPDX 2.3 JSON belgesi üretir: birinci taraf dosyalar
(SHA-256 özetleriyle) + Go/npm bağımlılık envanteri (purl referanslarıyla).
Lisanslar bilinen istisnalar dışında `NOASSERTION`dır (OFL yazı tipi
`OFL-1.1`); belge envanterdir, lisans yorumu yapmaz.

```bash
python3 scripts/sbom.py -o SBOM.spdx.json
```

Release iş akışı aynı belgeyi `guvenli-temizlik-<etiket>.sbom.spdx.json`
olarak üretir, `SHA256SUMS` içine alır ve varlık olarak yayımlar
(imzalı özetlerin parçasıdır).

Tarih `GT_SBOM_CREATED` ile sabitlenebilir; yoksa git HEAD zamanı kullanılır.
