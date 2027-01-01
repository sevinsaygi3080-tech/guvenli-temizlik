#!/usr/bin/env bash
# Soğuk açılış ölçümü (#6): iki yüzey ölçülür.
#   1. Kabuk betiği: `guvenli-temizlik.sh --version` süreci (bash başlatma
#      + betik ayrıştırma). Her zaman ölçülür.
#   2. GUI ikilisi: xvfb altında başlatılıp başlıklı pencerenin belirmesi
#      ("Güvenli Temizlik") beklenir; süre = başlatma → pencere eşlendi.
#      İkili yoksa ya da Xvfb/xdotool bulunmazsa SKIP sayılır.
#
# Sonuçlar medyandır; eşikler GT_COLDSTART_SHELL_MAX_MS (varsayılan 2000)
# ve GT_COLDSTART_GUI_MAX_MS (varsayılan 20000) ile aşılırsa hata verir.
# Eşikler, paylaşılan CI koşucusunda yalpalama yapmayacak kadar cömerttir:
# amaç milisaniye yarışı değil, felaket regresyonunu (örn. açılışa uyku
# ya da ağır başlatma yolu eklenmesi) yakalamaktır.
#
# Ortam değişkenleri: GT_COLDSTART_RUNS (varsayılan 5),
# GT_COLDSTART_GUI_TIMEOUT_MS (varsayılan 20000), GT_UI_BIN (ikili yolu;
# verilmezse guvenli-temizlik-ui/build/bin/guvenli-temizlik-ui denenir).
#
# Aşama çıkış kodları: 21 kabuk ölçümü, 22 ikili yok, 23 pencere zaman
# aşımı/erken çıkış, 24 eşik aşımı.
set -Eeuo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
runs="${GT_COLDSTART_RUNS:-5}"
shell_max_ms="${GT_COLDSTART_SHELL_MAX_MS:-2000}"
gui_max_ms="${GT_COLDSTART_GUI_MAX_MS:-20000}"
gui_timeout_ms="${GT_COLDSTART_GUI_TIMEOUT_MS:-20000}"
window_title="${GT_COLDSTART_WINDOW_TITLE:-Güvenli Temizlik}"
ui_bin="${GT_UI_BIN:-}"

if ! [[ $runs =~ ^[0-9]+$ ]] || (( runs < 1 )); then
    echo "::warning::GT_COLDSTART_RUNS geçersiz ($runs); 5 kullanılıyor" >&2
    runs=5
fi

work="$(mktemp -d)"
xvfb_pid=""
cleanup() {
    if [[ -n $xvfb_pid ]]; then
        kill "$xvfb_pid" 2>/dev/null || true
    fi
    rm -rf -- "$work"
}
trap cleanup EXIT

median_of() {
    # stdin: satır başına bir ölçüm (ms). Medyanı yazdırır.
    sort -n | awk '{a[NR]=$1} END {if (NR) print a[int((NR+1)/2)]}'
}

now_ms() {
    local ns
    ns="$(date +%s%N)"
    echo $(( ns / 1000000 ))
}

summary_lines=()

# --- 1. Kabuk betiği açılışı -------------------------------------------------
echo "== coldstart: kabuk betiği ölçülüyor ($runs koşu) ==" >&2
shell_values=""
for ((i = 0; i < runs; i++)); do
    start_ms="$(now_ms)"
    if ! bash "$root/guvenli-temizlik.sh" --version >/dev/null 2>&1; then
        echo "::error::kabuk açılış ölçümü başarısız (--version vermedi)" >&2
        exit 21
    fi
    shell_values+="$(( $(now_ms) - start_ms ))"$'\n'
done
shell_median="$(printf '%s' "$shell_values" | median_of)"
echo "PASS: kabuk açılışı medyan ${shell_median}ms (koşular: ${shell_values//$'\n'/ })"
summary_lines+=("- Kabuk \`--version\`: medyan **${shell_median} ms**")

# --- 2. GUI ikilisi açılışı --------------------------------------------------
gui_median=""
if [[ -z $ui_bin && -x "$root/guvenli-temizlik-ui/build/bin/guvenli-temizlik-ui" ]]; then
    ui_bin="$root/guvenli-temizlik-ui/build/bin/guvenli-temizlik-ui"
fi

if [[ -n $ui_bin && ! -x $ui_bin ]]; then
    echo "::error::GUI ikilisi bulunamadı ya da çalıştırılamıyor: $ui_bin" >&2
    exit 22
fi

if [[ -z $ui_bin ]]; then
    echo "SKIP: GUI ikilisi yok (GT_UI_BIN verin ya da wails build yapın)" >&2
elif ! command -v Xvfb >/dev/null 2>&1; then
    echo "SKIP: Xvfb yok; GUI açılışı ölçülemiyor" >&2
elif ! command -v xdotool >/dev/null 2>&1; then
    echo "SKIP: xdotool yok; GUI açılışı ölçülemiyor" >&2
else
    disp=""
    for n in 99 98 97 96 95; do
        if [[ ! -e "/tmp/.X11-unix/X$n" && ! -e "/tmp/.X${n}-lock" ]]; then
            disp="$n"
            break
        fi
    done
    if [[ -z $disp ]]; then
        echo "SKIP: boş X görüntüsü bulunamadı (99-95 dolu)" >&2
    else
        Xvfb ":$disp" -screen 0 1280x800x24 -nolisten tcp >"$work/xvfb.log" 2>&1 &
        xvfb_pid=$!
        for ((i = 0; i < 50; i++)); do
            [[ -e "/tmp/.X11-unix/X$disp" ]] && break
            kill -0 "$xvfb_pid" 2>/dev/null || break
            sleep 0.1
        done
        if [[ ! -e "/tmp/.X11-unix/X$disp" ]]; then
            echo "::warning::Xvfb başlatılamadı; GUI açılışı ölçülemiyor" >&2
        else
            echo "== coldstart: GUI ikilisi ölçülüyor ($runs koşu, ekran :$disp) ==" >&2
            gui_values=""
            gui_failures=0
            for ((i = 0; i < runs; i++)); do
                log="$work/gui-$i.log"
                setsid env DISPLAY=":$disp" \
                    WEBKIT_DISABLE_COMPOSITING_MODE=1 LIBGL_ALWAYS_SOFTWARE=1 \
                    "$ui_bin" >"$log" 2>&1 &
                pid=$!
                start_ms="$(now_ms)"
                found=""
                while true; do
                    if DISPLAY=":$disp" xdotool search --name "$window_title" >/dev/null 2>&1; then
                        found="$(( $(now_ms) - start_ms ))"
                        break
                    fi
                    if ! kill -0 "$pid" 2>/dev/null; then
                        break
                    fi
                    if (( $(now_ms) - start_ms >= gui_timeout_ms )); then
                        break
                    fi
                    sleep 0.05
                done
                # Başlatılan süreç grubunu (WebKit alt süreçleri dahil) kapat.
                kill -TERM "-$pid" 2>/dev/null || true
                for ((j = 0; j < 20; j++)); do
                    kill -0 "$pid" 2>/dev/null || break
                    sleep 0.1
                done
                kill -KILL "-$pid" 2>/dev/null || true
                wait "$pid" 2>/dev/null || true
                if [[ -n $found ]]; then
                    gui_values+="$found"$'\n'
                else
                    gui_failures=$((gui_failures + 1))
                    first_failed_log="${first_failed_log:-$log}"
                    echo "uyarı: GUI koşusu $i pencere belirmeden bitti/zaman aşımı" >&2
                fi
                sleep 0.3
            done
            if (( gui_failures > 0 )); then
                echo "::error::GUI penceresi $gui_failures/$runs koşuda belirmedi; ilk başarısız koşunun son günlüğü:" >&2
                tail -5 "$first_failed_log" >&2 2>/dev/null || true
                exit 23
            fi
            gui_median="$(printf '%s' "$gui_values" | median_of)"
            echo "PASS: GUI açılışı medyan ${gui_median}ms (koşular: ${gui_values//$'\n'/ }; başarısız: $gui_failures)"
            summary_lines+=("- GUI başlatma → pencere: medyan **${gui_median} ms** (başarısız koşu: $gui_failures)")
        fi
    fi
fi

# --- Eşikler + özet -----------------------------------------------------------
fail=0
if (( shell_median > shell_max_ms )); then
    echo "::error::kabuk açılışı eşiği aştı: medyan ${shell_median}ms > ${shell_max_ms}ms" >&2
    fail=24
fi
if [[ -n $gui_median ]] && (( gui_median > gui_max_ms )); then
    echo "::error::GUI açılışı eşiği aştı: medyan ${gui_median}ms > ${gui_max_ms}ms" >&2
    fail=24
fi

if [[ -n ${GITHUB_STEP_SUMMARY:-} ]]; then
    {
        echo '### Soğuk açılış (cold-start)'
        echo
        printf '%s\n' "${summary_lines[@]}"
    } >>"$GITHUB_STEP_SUMMARY"
fi

exit "$fail"
