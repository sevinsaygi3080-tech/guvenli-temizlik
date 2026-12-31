#!/usr/bin/env bash
# Paketleme tanımları denetimi: spec/PKGBUILD/PPA şablonlarının gerekli
# yerleşim işaretlerini taşıdığı; araçlar varsa RPM ve PPA kaynak
# paketinin gerçekten derlenebildiği doğrulanır.
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

fail() {
    echo "FAIL: $*" >&2
    # CI log indirilemediğinde hatayı annotation API'den görebilmek için:
    echo "::error title=packaging-test::$*"
    exit 1
}
section() { echo "::notice title=packaging-section::$*"; }
has() { grep -Fq -- "$2" "$1" || fail "$1 içinde bulunamadı: $2"; }

# --- Sözdizimi ---------------------------------------------------------------
section "syntax"
bash -n scripts/build-rpm.sh scripts/build-ppa-source.sh scripts/ci-rpm-roundtrip.sh
bash -n scripts/build-appimage.sh scripts/check-isa-level.sh scripts/verify-release.sh scripts/check-appimage-tools.sh scripts/surum-artir.sh
bash -n packaging/aur/PKGBUILD
[[ -x packaging/ppa/debian/rules ]] || fail "packaging/ppa/debian/rules çalıştırılabilir değil"

section "appimage"
# --- AppImage -----------------------------------------------------------------
APPIMAGE=scripts/build-appimage.sh
for needle in \
    'APPIMAGETOOL_VERSION=${APPIMAGETOOL_VERSION:-1.9.1}' \
    'RUNTIME_VERSION=${APPIMAGE_RUNTIME_VERSION:-20251108}' \
    '--runtime-file' 'sha256sum'; do
    has "$APPIMAGE" "$needle"
done
if grep -q 'releases/download/continuous' "$APPIMAGE"; then
    fail "AppImage araçları continuous kanaldan çekilmemeli (sabit sürüm + SHA-256)"
fi
# ISA denetimi (deterministik): ortam gcc'sine değil, bayt-bayt kontrollü
# fixture'lara bakar (scripts/make-isa-fixtures.py). Runner'da
# -march=x86-64 ile derlenen ikili bile v3 notu taşıyabildiği için eski
# derleyici tabanlı test ortamdan ortama SKIP/kabul salınıyordu; elle
# üretilmiş notlar her python3+readelf ikilisinde aynı sonucu verir.
if command -v python3 >/dev/null 2>&1 && command -v readelf >/dev/null 2>&1; then
    isa_tmp=$(mktemp -d)
    trap 'rm -rf "$isa_tmp"' EXIT
    python3 scripts/make-isa-fixtures.py "$isa_tmp" \
        || fail "ISA fixture'ları üretilemedi"
    isa_gate() { # <fixture> <sınır> <accept|reject>
        if bash scripts/check-isa-level.sh "$isa_tmp/$1" "$2" >/dev/null 2>&1; then
            [[ $3 == accept ]] || fail "check-isa-level.sh $1@$2 kabul etti, reddetmeliydi"
        else
            [[ $3 == reject ]] || fail "check-isa-level.sh $1@$2 reddetti, kabul etmeliydi"
        fi
    }
    isa_gate baseline baseline accept
    isa_gate v2 baseline reject
    isa_gate v2 v2 accept
    isa_gate v3 baseline reject
    isa_gate v3 v2 reject
    isa_gate v3 v3 accept
    isa_gate v4 v3 reject
    isa_gate nonote baseline accept
    isa_gate aarch64 baseline accept
    echo "PASS: ISA fixture matrisi (kabul/red)"
    trap - EXIT
    rm -rf "$isa_tmp"
else
    echo "SKIP: ISA denetimi için python3/readelf yok"
fi
echo "PASS: AppImage sabitleri ve ISA denetimi"


# --- Sürüm tutarlılığı (tek sürüm her yerde) ---------------------------------
section "version"
# Betik, AUR pkgver, spec değişiklik kaydı başı ve paketleme örnekleri aynı
# sürümü taşımalı; elle senkron kaybolursa sessiz uyumsuz paketler çıkar.
script_version=$(sed -n 's/^SCRIPT_VERSION="\([^"]*\)".*/\1/p' guvenli-temizlik.sh | head -n 1)
[[ -n $script_version ]] || fail "SCRIPT_VERSION okunamadı"
aur_pkgver=$(sed -n 's/^pkgver=\(.*\)/\1/p' packaging/aur/PKGBUILD | head -n 1)
[[ $aur_pkgver == "$script_version" ]] || fail "AUR pkgver ($aur_pkgver) != SCRIPT_VERSION ($script_version)"
spec_version=$(sed -n 's/^\* .* - \([0-9][0-9.]*\)-1$/\1/p' packaging/fedora/guvenli-temizlik.spec | head -n 1)
[[ $spec_version == "$script_version" ]] || fail "spec changelog başı ($spec_version) != SCRIPT_VERSION ($script_version)"
if grep -E 'scripts/(build-rpm|build-ppa-source)\.sh [0-9]+\.[0-9]+\.[0-9]+' packaging/README.md | grep -qv "$script_version"; then
    fail "packaging/README.md örnek sürümleri güncel değil ($script_version bekleniyordu)"
fi
echo "PASS: sürüm tutarlılığı ($script_version)"

# --- Fedora spec --------------------------------------------------------------
section "spec"
SPEC=packaging/fedora/guvenli-temizlik.spec
for needle in \
    'Name:' 'Version:' 'License:' 'Source0:' \
    '%{_prefix}/lib/%{name}' 'guvenli-temizlik.sh' 'guvenli-temizlik-ui' \
    'systemd/user' 'guvenli-temizlik.desktop' 'appicon.png' \
    'guvenli-temizlik.1' 'sudoers-profiles' 'webkit2gtk4.1' 'npm ci' \
    'wails build -tags webkit2_41'; do
    has "$SPEC" "$needle"
done

# --- AUR PKGBUILD --------------------------------------------------------------
section "pkgbuild"
PKG=packaging/aur/PKGBUILD
for needle in \
    'pkgname=guvenli-temizlik' 'pkgver=' 'arch=(' \
    'webkit2gtk-4.1' 'wails build -tags webkit2_41' \
    'usr/lib/systemd/user' 'usr/share/applications' 'usr/share/man/man1'; do
    has "$PKG" "$needle"
done

# --- PPA şablonu ----------------------------------------------------------------
section "ppa-template"
CTL=packaging/ppa/debian/control
for needle in 'Source: guvenli-temizlik' 'Build-Depends:' 'Architecture: any' \
    '${shlibs:Depends}' '__GT_MAINTAINER__'; do
    has "$CTL" "$needle"
done
has packaging/ppa/debian/rules 'guvenli-temizlik-ui-$$(dpkg-architecture -qDEB_HOST_ARCH)'
has packaging/ppa/debian/source/format '3.0 (native)'

# --- RPM derlemesi (rpmbuild varsa; yoksa SKIP) ---------------------------------
section "rpm"
if command -v rpmbuild >/dev/null 2>&1; then
    tmp="$(mktemp -d "${TMPDIR:-/tmp}/gt-pkg-rpm.XXXXXX")"
    trap 'rm -rf -- "$tmp"' EXIT
    ui_bin=${GT_RPM_UI_BIN:-}
    if [[ -z $ui_bin && -x guvenli-temizlik-ui/build/bin/guvenli-temizlik-ui ]]; then
        ui_bin="$PWD/guvenli-temizlik-ui/build/bin/guvenli-temizlik-ui"
    fi
    if [[ -n $ui_bin ]]; then
        GT_RPM_UI_BIN="$ui_bin" bash scripts/build-rpm.sh 0.0.0 "$tmp/guvenli-temizlik-0.0.0.rpm" >/dev/null \
            || fail "RPM derlemesi başarısız"
        rpm -qlp "$tmp/guvenli-temizlik-0.0.0.rpm" >"$tmp/files.txt"
        for needle in \
            '/usr/lib/guvenli-temizlik/guvenli-temizlik.sh' \
            '/usr/lib/guvenli-temizlik/guvenli-temizlik-ui' \
            '/usr/bin/guvenli-temizlik' '/usr/bin/guvenli-temizlik-ui' \
            '/usr/lib/systemd/user/guvenli-temizlik-kesif.service' \
            '/usr/share/applications/guvenli-temizlik.desktop' \
            '/usr/share/pixmaps/guvenli-temizlik.png' \
            '/usr/share/doc/guvenli-temizlik/kaldir.sh'; do
            has "$tmp/files.txt" "$needle"
        done
        echo "PASS: RPM derleme + içerik denetimi"
    else
        echo "SKIP: RPM derlemesi için UI ikilisi yok (ya da GT_RPM_UI_BIN verin)"
    fi
else
    echo "SKIP: rpmbuild yok (Fedora: dnf install rpm-build)"
fi

# --- PPA kaynak derlemesi (dh varsa; yoksa SKIP) --------------------------------
section "ppa-build"
if command -v dh >/dev/null 2>&1 && command -v dpkg-buildpackage >/dev/null 2>&1; then
    tmp2="$(mktemp -d "${TMPDIR:-/tmp}/gt-pkg-ppa.XXXXXX")"
    out2="$tmp2/out"
    mkdir -p "$out2"
    GT_PPA_MAINTAINER="Paket Denetimi <denetim@example.invalid>" \
        bash scripts/build-ppa-source.sh 0.0.0 noble "$out2" >/dev/null \
        || fail "PPA kaynak paketi derlemesi başarısız"
    compgen -G "$out2/guvenli-temizlik_0.0.0~ppa1_source.changes" >/dev/null \
        || fail "PPA .changes çıktısı yok"
    compgen -G "$out2/guvenli-temizlik_0.0.0~ppa1.dsc" >/dev/null \
        || fail "PPA .dsc çıktısı yok"
    echo "PASS: PPA kaynak paketi derlemesi"
else
    echo "SKIP: debhelper yok (apt install debhelper)"
fi

# --- AUR/PPA otomasyonu (Madde 11) --------------------------------------------
section "aur-ppa-automation"
aur_out="$(mktemp -d "${TMPDIR:-/tmp}/gt-pkg-aur.XXXXXX")"
bash scripts/aur-yayin.sh hazirla --cikti "$aur_out" >/dev/null \
    || fail "AUR hazirla başarısız"
[[ -f $aur_out/PKGBUILD && -f $aur_out/.SRCINFO ]] || fail "AUR çıktısında PKGBUILD/.SRCINFO yok"
grep -Fq "pkgver = $script_version" "$aur_out/.SRCINFO" || fail ".SRCINFO sürümü güncel değil"
grep -Fq "#tag=v$script_version" "$aur_out/.SRCINFO" || fail ".SRCINFO kaynak etiketi güncel değil"
rm -rf "$aur_out"
# Sürüm uyumsuzluğu hazirla'yı durdurmalı (geçici kopyada boz).
aur_out="$(mktemp -d "${TMPDIR:-/tmp}/gt-pkg-aur2.XXXXXX")"
mkdir -p "$aur_out/packaging/aur" "$aur_out/scripts"
sed "s/^pkgver=.*/pkgver=0.0.0/" packaging/aur/PKGBUILD >"$aur_out/packaging/aur/PKGBUILD"
cp guvenli-temizlik.sh "$aur_out/guvenli-temizlik.sh"
cp scripts/aur-yayin.sh "$aur_out/scripts/aur-yayin.sh"
if bash "$aur_out/scripts/aur-yayin.sh" hazirla --cikti "$aur_out/cikti" >/dev/null 2>&1; then
    fail "sürüm uyumsuz AUR hazirla durdurulmadı"
fi
rm -rf "$aur_out"
echo "PASS: AUR otomasyonu (hazirla + sürüm bekçisi)"
if bash scripts/ppa-yayin.sh imzala --changes /olmayan/dosya.changes --ppa denetim 2>/dev/null; then
    fail "PPA imzala yok dosyayla durdurulmadı"
fi
if bash scripts/ppa-yayin.sh imzala --changes packaging/aur/PKGBUILD --ppa denetim 2>/dev/null; then
    fail "PPA imzala sürüm uyumsuz dosyayla durdurulmadı"
fi
echo "PASS: PPA otomasyonu kapıları (hazirla/imzala doğrulamaları)"

# --- Lisans senkronu (Madde 13) ----------------------------------------------
section "license"
[[ -s LICENSE ]] || fail "LICENSE dosyası yok/boş"
grep -Fq "GNU AFFERO GENERAL PUBLIC LICENSE" LICENSE || fail "LICENSE AGPL metni değil"
grep -Fxq "license=('AGPL-3.0-or-later')" packaging/aur/PKGBUILD || fail "PKGBUILD lisansı AGPL değil"
grep -Eq '^License:[[:space:]]+AGPL-3.0-or-later' packaging/fedora/guvenli-temizlik.spec || fail "spec lisansı AGPL değil"
grep -Fq "License: AGPL-3.0-or-later" packaging/ppa/debian/copyright || fail "PPA copyright lisansı AGPL değil"
if grep -rq "LicenseRef-All-Rights-Reserved" packaging/aur/PKGBUILD packaging/fedora/guvenli-temizlik.spec packaging/ppa/debian/copyright; then
    fail "paket tanımlarında artık yer tutucu lisans var"
fi
_sbom_lic=$(mktemp "${TMPDIR:-/tmp}/gt-sbom-lic.XXXXXX")
python3 scripts/sbom.py -o "$_sbom_lic" >/dev/null || fail "SBOM üretilemedi"
grep -Fq '"licenseConcluded": "AGPL-3.0-or-later"' "$_sbom_lic" || fail "SBOM birinci taraf lisansı AGPL değil"
rm -f "$_sbom_lic"
echo "PASS: lisans senkronu (LICENSE + paket tanımları AGPL-3.0-or-later)"

# Release iş akışı SBOM'u üretir, özetlere alır ve varlık yayımlar.
grep -Fq "sbom.spdx.json" .github/workflows/release.yml || fail "release.yml SBOM adımı yok"
grep -Fq "scripts/sbom.py" .github/workflows/release.yml || fail "release.yml sbom.py çalıştırmıyor"
echo "PASS: Release SBOM adımı (üretim + özet + varlık)"

# Release işi SLSA provenance üretmeli: sabit SHA'lı action + OIDC yetkileri
# yalnızca release işinde; doğrulama tarafı GT_VERIFY_PROVENANCE=1 ile koşulur.
grep -Eq 'actions/attest-build-provenance@[0-9a-f]{40} # v[0-9]+\.[0-9]+\.[0-9]+' .github/workflows/release.yml \
    || fail "release.yml sabit SHA'lı attest-build-provenance adımı yok"
grep -Fq "attestations: write" .github/workflows/release.yml \
    || fail "release.yml attestations: write yetkisi yok"
grep -Fq "id-token: write" .github/workflows/release.yml \
    || fail "release.yml id-token: write yetkisi yok"
grep -Fq "GT_VERIFY_PROVENANCE" scripts/verify-release.sh \
    || fail "verify-release.sh provenance doğrulama seçeneği yok"
echo "PASS: Release SLSA provenance adımı (sabit action + OIDC yetkileri)"

# Etiketle AUR/PPA hazırlığı ve secret kapılı yayımlama adımları.
grep -Fq "scripts/aur-yayin.sh hazirla" .github/workflows/release.yml \
    || fail "release.yml AUR hazırlık adımı yok"
grep -Fq "secrets.AUR_SSH_PRIVATE_KEY" .github/workflows/release.yml \
    || fail "release.yml AUR yayımlama secret kapısı yok"
grep -Fq "scripts/ppa-yayin.sh hazirla" .github/workflows/release.yml \
    || fail "release.yml PPA hazırlık adımı yok"
grep -Fq "secrets.GT_PPA_GPG_PRIVATE_KEY" .github/workflows/release.yml \
    || fail "release.yml PPA imza secret kapısı yok"
# secrets context'i if: içinde kullanılamaz; GitHub workflow'u parse
# aşamasında reddeder (0 iş, "workflow file issue"). Kapılar env + kabukta.
if grep -Eq '^[[:space:]]*if:.*secrets\.' .github/workflows/release.yml; then
    fail "release.yml if içinde secrets kullanımı var (parse hatasına yol açar)"
fi
grep -Fq 'guvenli-temizlik-aur-${GITHUB_REF_NAME}.tar.gz' .github/workflows/release.yml \
    || fail "release.yml AUR hazırlık arşivi adımı yok"
grep -Fq 'guvenli-temizlik-ppa-${GITHUB_REF_NAME}-src.tar.gz' .github/workflows/release.yml \
    || fail "release.yml PPA hazırlık arşivi adımı yok"
grep -Fq 'needs: [ui, deb, rpm, appimage, aur, ppa]' .github/workflows/release.yml \
    || fail "release işi AUR/PPA hazırlığını beklemiyor"
grep -Fq "!cancelled() && needs.ui.result == 'success'" .github/workflows/release.yml \
    || fail "release kapısı çekirdek iş sonuçlarına bakmıyor"
echo "PASS: Etiketle AUR/PPA hazırlığı + secret kapılı yayımlama + arşivler"

# --- Sürüm artırma betiği (surum-artir.sh) -----------------------------------
# surum-artir.sh doğrulama için bu betiği yeniden koşar; iç koşuda bölüm
# atlanır (GT_SURUM_ARTIR_TEST_CHILD=1), yoksa özyineleme olur.
section "surum-artir"
if [[ ${GT_SURUM_ARTIR_TEST_CHILD:-0} == 1 ]]; then
    echo "SKIP: sürüm artırma bölümü (iç doğrulama koşusu)"
else
export GT_SURUM_ARTIR_TEST_CHILD=1
_bump_tmp=$(mktemp -d)
( cd "$root" && tar --exclude=.git -cf - . ) | ( cd "$_bump_tmp" && tar -xf - ) \
    || fail "sürüm testi için ağaç kopyalanamadı"
_bump_ver=$(sed -n 's/^SCRIPT_VERSION="\([^"]*\)".*/\1/p' "$root/guvenli-temizlik.sh" | head -n 1)
IFS=. read -r _bv1 _bv2 _bv3 <<<"$_bump_ver"
_bump_next="$_bv1.$_bv2.$((_bv3 + 1))"
# Kuru koşu hiçbir dosyayı değiştirmemeli.
bash "$_bump_tmp/scripts/surum-artir.sh" patch --dry-run >/dev/null \
    || fail "surum-artir.sh --dry-run çalışmadı"
grep -Fq "SCRIPT_VERSION=\"$_bump_ver\"" "$_bump_tmp/guvenli-temizlik.sh" \
    || fail "surum-artir.sh --dry-run dosyayı değiştirdi"
# Aynı/eski sürüm reddedilmeli.
if bash "$_bump_tmp/scripts/surum-artir.sh" "$_bump_ver" >/dev/null 2>&1; then
    fail "surum-artir.sh aynı sürümü kabul etti"
fi
# Gerçek artırma: dört site senkronlanır, changelog başına madde eklenir.
bash "$_bump_tmp/scripts/surum-artir.sh" patch --not "Deneme maddesi" >/dev/null \
    || fail "surum-artir.sh patch çalışmadı"
grep -Fq "SCRIPT_VERSION=\"$_bump_next\"" "$_bump_tmp/guvenli-temizlik.sh" \
    || fail "surum-artir.sh SCRIPT_VERSION güncellemedi"
grep -Fxq "pkgver=$_bump_next" "$_bump_tmp/packaging/aur/PKGBUILD" \
    || fail "surum-artir.sh PKGBUILD pkgver güncellemedi"
grep -Fxq "pkgrel=1" "$_bump_tmp/packaging/aur/PKGBUILD" \
    || fail "surum-artir.sh PKGBUILD pkgrel sıfırlamadı"
_spec_head=$(sed -n 's/^\* .* - \([0-9][0-9.]*\)-1$/\1/p' "$_bump_tmp/packaging/fedora/guvenli-temizlik.spec" | head -n 1)
[[ $_spec_head == "$_bump_next" ]] \
    || fail "surum-artir.sh spec changelog başını güncellemedi ($_spec_head)"
grep -Fq -- "- Deneme maddesi" "$_bump_tmp/packaging/fedora/guvenli-temizlik.spec" \
    || fail "surum-artir.sh spec changelog maddesi yazmadı"
if grep -E 'scripts/(build-rpm|build-ppa-source)\.sh [0-9]+\.[0-9]+\.[0-9]+' "$_bump_tmp/packaging/README.md" | grep -qv "$_bump_next"; then
    fail "surum-artir.sh packaging/README örnek sürümlerini güncellemedi"
fi
rm -rf "$_bump_tmp"
echo "PASS: sürüm artırma betiği senkronu (dry-run, red ve kabul)"
fi

echo "Paketleme denetimi: OK"
