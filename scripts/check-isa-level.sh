#!/usr/bin/env bash
# ELF notunda "x86 ISA needed" varsa izin verilen en yüksek seviyeyi aşmamalı.
# Varsayılan sınır: x86-64-baseline (eski CPU'lar da çalışsın).
# Kullanım: check-isa-level.sh <binary> [maks: baseline|v2|v3|v4]
# readelf yoksa veya ISA notu yoksa geçer (glibc not yoksa denetim yapmaz).
set -Eeuo pipefail

bin=${1:?binary path required}
limit=${2:-baseline}

[[ -f $bin ]] || { echo "FAIL: dosya yok: $bin" >&2; exit 1; }

# aarch64 / non-x86: not an x86 ISA gate
if command -v readelf >/dev/null 2>&1; then
    machine=$(readelf -h "$bin" 2>/dev/null | awk '/Machine:/{print; exit}' || true)
    case "$machine" in
        *AArch64*|*ARM*) echo "ok (non-x86): $bin"; exit 0 ;;
    esac
fi

rank() {
    case "$1" in
        x86-64-baseline|baseline) echo 0 ;;
        x86-64-v2|v2) echo 1 ;;
        x86-64-v3|v3) echo 2 ;;
        x86-64-v4|v4) echo 3 ;;
        *) echo 99 ;;
    esac
}

limit_rank=$(rank "$limit")

if ! command -v readelf >/dev/null 2>&1; then
    echo "UYARI: readelf yok, ISA denetimi atlandı: $bin" >&2
    exit 0
fi

notes=$(readelf --notes --wide "$bin" 2>/dev/null || true)
# Example:  Properties: x86 ISA needed: x86-64-baseline, x86-64-v2
isa_line=$(printf '%s\n' "$notes" | grep -F 'x86 ISA needed' | head -n1 || true)

if [[ -z $isa_line ]]; then
    echo "ok (ISA notu yok): $bin"
    exit 0
fi

# "x86 ISA needed:" etiketinden sonraki listeyi al
isa_list=${isa_line#*x86 ISA needed:}
isa_list=${isa_list#*x86 ISA needed:}
if [[ $isa_list == "$isa_line" ]]; then
    # etiket yoksa tüm satırı listele
    isa_list=$isa_line
fi

# Highest level named in the note
highest=baseline
IFS=',' read -ra parts <<<"$isa_list"
for raw in "${parts[@]}"; do
    lvl=$(echo "$raw" | tr -cd 'A-Za-z0-9-')
    [[ -z $lvl ]] && continue
    # yalnızca tanınan seviyeler
    case "$lvl" in
        x86-64-baseline|x86-64-v2|x86-64-v3|x86-64-v4) ;;
        *) continue ;;
    esac
    r=$(rank "$lvl")
    if (( r > $(rank "$highest") )); then
        highest=$lvl
    fi
done

hr=$(rank "$highest")
if (( hr > limit_rank )); then
    echo "FAIL: $bin ISA gereksinimi '$highest' > izin verilen '$limit'" >&2
    echo "  $isa_line" >&2
    echo "  Eski CPU'larda 'CPU ISA level is lower than required' hatası alınır." >&2
    exit 1
fi

echo "ok (ISA=$highest <= $limit): $bin"
