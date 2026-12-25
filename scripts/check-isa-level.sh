#!/usr/bin/env bash
# x86-64 ELF'in "x86 ISA needed" notu izin verilen seviyeyi aşarsa başarısız olur.
# Kullanım: check-isa-level.sh <binary> [baseline|v2|v3|v4]  (varsayılan: baseline)
# aarch64 gibi x86-64 dışı ikililerde denetim yapılmaz.
set -Eeuo pipefail

bin=${1:?dosya yolu gerekli}
limit=${2:-baseline}
[[ -f $bin ]] || { echo "FAIL: dosya yok: $bin" >&2; exit 1; }

case $limit in baseline|v2|v3|v4) ;; *) echo "FAIL: geçersiz sınır: $limit" >&2; exit 1 ;; esac
rank() { case $1 in baseline) echo 0 ;; v2) echo 1 ;; v3) echo 2 ;; v4) echo 3 ;; esac; }

readelf=$(command -v readelf) || { echo "FAIL: readelf yok (binutils kurun)" >&2; exit 1; }
hdr=$("$readelf" -h "$bin" 2>/dev/null) || hdr=""
if ! printf '%s\n' "$hdr" | grep -q 'Machine:.*X86-64'; then
    echo "ok (x86-64 değil): $bin"; exit 0
fi

# Örnek: Properties: x86 ISA needed: x86-64-baseline, x86-64-v2, x86-64-v3
notes=$("$readelf" --notes --wide "$bin" 2>/dev/null) || notes=""
needed=$(printf '%s\n' "$notes" | sed -n 's/.*x86 ISA needed: *//p' | head -n 1 || true)
if [[ -z $needed ]]; then
    # Not var ama ayrıştırılamadıysa sessizce geçme: readelf biçimi
    # değişirse kapı devre dışı kalır. Biçim dışı her durum FAIL'dir;
    # notun hiç olmaması (eski/özel ikililer) ayrıca kabul edilir.
    if printf '%s\n' "$notes" | grep -q 'x86 ISA needed'; then
        echo "FAIL: ISA notu ayrıştırılamadı (readelf biçimi değişmiş olabilir): $bin" >&2
        exit 1
    fi
    echo "ok (ISA notu yok): $bin"; exit 0
fi

highest=baseline
# set -e altında (( )) false && atama döngü sonucunu 1 yapıp betiği erken
# öldürebiliyor; karşılaştırmayı if ile sar.
for level in ${needed//,/ }; do
    level=${level#x86-64-}
    case $level in baseline|v2|v3|v4) ;; *) continue ;; esac
    if (( $(rank "$level") > $(rank "$highest") )); then
        highest=$level
    fi
done

if (( $(rank "$highest") > $(rank "$limit") )); then
    echo "FAIL: $bin ISA gereksinimi '$highest' > izin verilen '$limit'" >&2
    echo "  $needed" >&2
    echo "  Eski CPU'larda 'CPU ISA level is lower than required' hatası alınır." >&2
    exit 1
fi
echo "ok (ISA=$highest <= $limit): $bin"
