#!/usr/bin/env bash
# Durum/log/history bütçesi: yaş/üst sınır budama + atomik kayıt + görünürlük.
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/gt-budget.XXXXXX")
cleanup() { rm -rf -- "$tmp"; }
trap cleanup EXIT

export HOME="$tmp/home"
export XDG_CONFIG_HOME="$HOME/.config"
export XDG_STATE_HOME="$HOME/.local/state"
export TMPDIR="$tmp/tmp"
mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_STATE_HOME/guvenli-temizlik" "$XDG_STATE_HOME/guvenli-temizlik-ui" "$TMPDIR"

fail() { echo "BÜTÇE TESTİ BAŞARISIZ: $*" >&2; exit 1; }
expect() { local n=$1 f=$2; LC_ALL=C grep -Fq "$n" "$f" || { echo "BEKLENEN BULUNAMADI: $n" >&2; echo "--- $f ---" >&2; cat "$f" >&2; exit 1; }; }
expect_not_exists() { [[ ! -e $1 ]] || fail "silinmesi bekleniyordu: $1"; }
expect_exists() { [[ -e $1 ]] || fail "korunması bekleniyordu: $1"; }

# --- Yaş budaması: eski docker imaj kaydı + eski işlem günlükleri silinmeli ---
old_docker="$XDG_STATE_HOME/guvenli-temizlik/docker-imajlar-100.txt"
printf 'old\n' >"$old_docker"
touch -d '200 days ago' "$old_docker"

old_ui_journal="$XDG_STATE_HOME/guvenli-temizlik-ui/plan.tsv.islem.tsv"
printf '# islem-gunlugu 1\n# durum suruyor\n# baslangic 2000-01-01 00:00:00\n' >"$old_ui_journal"
touch -d '200 days ago' "$old_ui_journal"

old_main_journal="$XDG_STATE_HOME/guvenli-temizlik/islem-gunlugu-big.tsv"
printf '# islem-gunlugu 1\n# durum tamamlandi\n' >"$old_main_journal"
touch -d '200 days ago' "$old_main_journal"

recent_journal="$XDG_STATE_HOME/guvenli-temizlik/islem-gunlugu-dup.tsv"
printf '# islem-gunlugu 1\n# durum tamamlandi\n' >"$recent_journal"

# Güncel envanter ve bekleyen plan korunmalı.
printf 'guncel\n' >"$XDG_STATE_HOME/guvenli-temizlik/envanter.tsv"
printf '# durum: beklemede\nbig\t0\t0\t/tmp/x\n' >"$XDG_STATE_HOME/guvenli-temizlik-ui/plan.tsv"

# Çöp kutusu kökü (temizleme modu setup_log -> prune_state_budget tetikler).
mkdir -p "$XDG_STATE_HOME/guvenli-temizlik/cop-kutusu"

# Karar günlüğü: LOG_MAX_BYTES üstünde olunca budanmalı (global bütçe aşımı olmasa da).
export LOG_MAX_BYTES=5000
export DURUM_MAX_BYTES=52428800
export DURUM_MAX_AGE_DAYS=90
big_decisions="$XDG_STATE_HOME/guvenli-temizlik/kararlar.tsv"
: >"$big_decisions"
for i in $(seq 1 400); do
    printf '2026-01-01 00:00:00\tbig\t%s\tkalsin\t-\t0\t/home/elma/buyuk-dosya-%s\n' "$i" "$i" >>"$big_decisions"
done
old_size=$(wc -c <"$big_decisions")
(( old_size > 5000 )) || fail "fixture karar günlüğü yeterince büyük değil: $old_size"

out="$tmp/clean.out"
bash "$root/guvenli-temizlik.sh" --envanter >"$out" 2>&1 || true

expect_not_exists "$old_docker"
expect_not_exists "$old_ui_journal"
expect_not_exists "$old_main_journal"
expect_exists "$recent_journal"
expect_exists "$XDG_STATE_HOME/guvenli-temizlik/envanter.tsv"
expect_exists "$XDG_STATE_HOME/guvenli-temizlik-ui/plan.tsv"

# Kararlar dosyası LOG_MAX_BYTES nedeniyle küçültülmüş olmalı.
new_size=$(wc -c <"$big_decisions")
new_lines=$(wc -l <"$big_decisions")
(( new_size < old_size )) || fail "kararlar.tsv budanmadı: $old_size -> $new_size"
(( new_lines <= 200 )) || fail "kararlar.tsv satır sayısı beklenenden çok: $new_lines"

# --- CLI görünürlük: --dogrula durum bütçesi göstergesini basar ---
doctor_out="$tmp/doctor.out"
bash "$root/guvenli-temizlik.sh" --dogrula >"$doctor_out" 2>&1 || true
expect "Durum bütçesi:" "$doctor_out"

# --- Docker imaj kaydı: atomik yazım + son 10 kayıt sınırı ---
# Fonksiyonu izole çağırmak için gerekli minimum ortamı kur.
docker_env="$tmp/docker-env.sh"
cat >"$docker_env" <<'ENV'
set -Eeuo pipefail
docker() { echo "REPOSITORY TAG IMAGE ID CREATED SIZE"; echo "mock latest deadbeef 1 hour ago 1MB"; }
human_bytes() { printf '%s B' "${1:-0}"; }
ENV
# Fonksiyonları betikten çek (docker_imaj_envanter_kaydet + bağımlılık yok).
# shellcheck disable=SC1090
. "$docker_env"
eval "$(sed -n '/^docker_imaj_envanter_kaydet()/,/^}/p' "$root/guvenli-temizlik.sh")"
export XDG_STATE_HOME="$HOME/.local/state"
mkdir -p "$XDG_STATE_HOME/guvenli-temizlik"
for n in $(seq 1 12); do
    f="$XDG_STATE_HOME/guvenli-temizlik/docker-imajlar-$n.txt"
    printf 'eski-%s\n' "$n" >"$f"
    touch -d "@$n" "$f"
done
docker_imaj_envanter_kaydet >/dev/null 2>&1 || true
shopt -s nullglob
records=("$XDG_STATE_HOME"/guvenli-temizlik/docker-imajlar-*.txt)
count=${#records[@]}
(( count <= 10 )) || fail "docker imaj kaydı 10 sınırını aşıyor: $count"
# Atomik yazım: geçici .docker-imajlar-tmp-* kalmamalı.
tmps=("$XDG_STATE_HOME"/guvenli-temizlik/.docker-imajlar-tmp-*)
tmpcount=${#tmps[@]}
(( tmpcount == 0 )) || fail "docker imaj atomik geçici dosyası kaldı: $tmpcount"

echo "Bütçe budama testi: OK"
