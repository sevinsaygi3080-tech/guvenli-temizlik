#!/usr/bin/env bash
# Kalıcı release imza anahtarı kurulumu (sürdürücü tarafı).
#
# Gizli anahtar repoda tutulmaz: ~/.config/guvenli-temizlik/release-signing.key
# (0600) altında yaşar. Açık anahtar repo kökündeki release-signing.pub'a
# yazılır; betikteki RELEASE_PUBKEY_PEM gömülü kopyasıyla aynı olmalıdır
# (sapma guvenli-temizlik-test.sh ile kilitlidir).
#
# Secret'ı GitHub'a işlemek için (bir kez):
#   gh secret set GT_RELEASE_SIGNING_KEY < ~/.config/guvenli-temizlik/release-signing.key
# Secret yoksa Release iş akışı uçucu anahtara düşer ve imza kalıcı
# anahtarla doğrulanamaz (adımda UYARI basılır).
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
key_dir="${XDG_CONFIG_HOME:-$HOME/.config}/guvenli-temizlik"
key="$key_dir/release-signing.key"
pub="$root/release-signing.pub"

mkdir -p -- "$key_dir"
chmod 700 -- "$key_dir" 2>/dev/null || true

if [[ -f $key ]]; then
    echo "Mevcut anahtar kullanılıyor: $key"
else
    openssl genpkey -algorithm ed25519 -out "$key"
    chmod 600 -- "$key"
    echo "Yeni anahtar üretildi: $key"
fi

openssl pkey -in "$key" -pubout -out "$pub"
fp=$(openssl pkey -pubin -in "$pub" -outform DER | sha256sum | awk '{print $1}')
echo "Açık anahtar: $pub"
echo "Parmak izi (SPKI DER sha256): $fp"
echo
echo "Sonraki adımlar:"
echo "  1) guvenli-temizlik.sh içindeki RELEASE_PUBKEY_PEM ve parmak izi"
echo "     yorumunu bu anahtarla güncelleyin (dosyayla aynı olmalı)."
echo "  2) Secret'ı işleyin:"
echo "     gh secret set GT_RELEASE_SIGNING_KEY < \"$key\""
echo "  3) Yeni sürüm kesin: git tag vX.Y.Z && git push origin vX.Y.Z"
echo "     Ardından: guvenli-temizlik --imza-dogrula SHA256SUMS ile doğrulayın."
