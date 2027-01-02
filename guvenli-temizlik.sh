#!/usr/bin/env bash
set -Eeuo pipefail

# Betik sürümü (etiketlerle senkron tutulur; --version bunu basar).
SCRIPT_VERSION="1.0.92"

# Durum/rapor şema sürümü — TEK KAYNAK. Envanter durumu (# schema başlığı),
# keşif görüntüsü (kesif-tsv vN), plan dosyası (plan vN) ve işlem günlüğü
# (# islem-gunlugu) bu sürümü taşır. Okuyucu, desteklenenden YENİ sürümü
# sessizce yanlış okumak yerine yazmayı durdurur (bkz. envanter ana(),
# apply_plan, kesif_snapshot_isle, doctor).
# Biçim değişikliğinde: burayı ve guvenli-temizlik-envanter.py SCHEMA_VERSION'ı
# birlikte artır; eski sürüm okunmaya devam eder (göç = yeni başlıkla yazım).
STATE_SCHEMA_VERSION=1

# JSON raporlarının (paketler, keşif, dry-run) kendi şema sürümü: rapor alan
# biçimi durum TSV biçiminden bağımsız değişebilir; ikisini tek sürüme bağlamak
# TSV değişmeden raporun sürümünü gereksiz yere kaydırırdı (ya da tersi).
RAPOR_SCHEMA_VERSION=1

# Kalıcı release imza anahtarı (AÇIK anahtar — güvenle gömülür; gizli anahtar
# repoda tutulmaz, yalnızca dağıtım secret'ında: GT_RELEASE_SIGNING_KEY).
# Parmak izi (SPKI DER sha256): b2db14bb46d5fb599b68c69205a0c7221d814736da3399c2df539248b20b36bd
# Aynı anahtar release-signing.pub dosyasında da durur; sapma testlerde kilitlidir.
# Anahtar değiştirilirse: scripts/release-imza-kur.sh çalıştır, gömülü kopyayı
# ve dosyayı birlikte güncelle, eski anahtarı bir sürüm daha birlikte taşı.
RELEASE_PUBKEY_PEM='-----BEGIN PUBLIC KEY-----
MCowBQYDK2VwAyEAwVeJ0dVzz/bAPmGXyz/tQMDaBqfXDqldFUGVkJsWvBE=
-----END PUBLIC KEY-----'
GT_REPO="${GT_GUNCELLE_REPO:-sevinsaygi3080-tech/guvenli-temizlik}"
GUNCELLE_MODE=0
GUNCELLE_KONTROL=0
IMZA_DOGRULA_FILE=""
IMZA_DOGRULA_SIG=""

# Güvenli temizlik betiği (lib.sh)
# Tarayıcı profillerine, kayıtlı şifrelere ve tarayıcı verilerine dokunmaz.

# Dizini salt bash ile bul: dirname kısıtlı PATH'te (örn. sudo yokluğu
# sınaması) olmayabilir; cd "" ise bash sürümüne göre ölür ya da HOME'a gider.
_script_path="${BASH_SOURCE[0]}"
# Sembolik bağlantı üzerinden çağrıldıysak gerçek dizini bul (.deb düzeni:
# /usr/bin/guvenli-temizlik -> ../lib/guvenli-temizlik/guvenli-temizlik.sh).
if command -v readlink >/dev/null 2>&1; then
    _resolved=$(readlink -f -- "$_script_path" 2>/dev/null) && _script_path=$_resolved
fi
case $_script_path in
    */*) _script_dir="${_script_path%/*}" ;;
    *) _script_dir="." ;;
esac
[[ -n $_script_dir ]] || _script_dir="/"
SCRIPT_DIR=$(cd -- "$_script_dir" && pwd -P)
unset _script_path _script_dir
SAFE_DELETE_HELPER="$SCRIPT_DIR/guvenli-temizlik-safe-delete.py"
ENVANTER_HELPER="$SCRIPT_DIR/guvenli-temizlik-envanter.py"

DRY_RUN=0
EVET=0
KESIF_MODE=0
ENVANTER_MODE=0
SETTINGS_MODE=0
VALIDATE_MODE=0
KURULUM_MODE=0
KURULUM_ARGS=()
RESUME_FLAG=0
RESET_RESUME=0
RESTORE_MODE=0
TRASH_MODE=0
TRASH_CLEAN_MODE=0
TRASH_STATUS_MODE=0
TRASH_EMPTY_MODE=0
PAKET_MODE=0
PAKET_KALDIR_MODE=0
UYGULAMA_KALDIR_MODE=0
SIMULASYON=0
UYGULAMA_TUR=""
declare -a PAKET_KALDIR_LIST=() UYGULAMA_KALDIR_LIST=()
# TRASH_DIR ve TRASH_MAX_* burada BİLEREK başlatılmaz: yapılandırma yükleyici
# (aşağıda) "ortamda tanımlıysa yapılandırmayı ez" kuralını ${VAR+x} ile
# denetler; erken başlatma conf değerlerini sessizce yutardı (şema testi kilitler).
TRASH_SESSION_DIR=""
RESTORE_TARGET=""
TRASH_CLEAN_TARGET=""
TRASH_STATUS_TARGET=""
TRASH_EMPTY_TARGET=""
MIN_BYTES=0
JSON_FILE=""
# HARIC yalnızca EXCLUDE ortam değişkeni verildiyse buradan gelir; aksi halde
# conf yükleyiciye bırakılır (yoksa EXCLUDE > conf önceliği korunur).
[[ -z ${HARIC+x} && -n ${EXCLUDE:-} ]] && HARIC=$EXCLUDE
ONLY=""
SKIP=""
CATEGORY_FILTER=""

# --plan/--apply dosyaları. Plan modunda dup adımında ele alınan yollar büyük
# dosya adımında yinelenmez: aksi hâlde --apply tutulacak kopyayı silebilirdi.
PLAN_FILE=""
APPLY_FILE=""
ISLEM_GUNLUGU_MODE=0
ISLEM_GUNLUGU_FILE=""
ADIM_GUNLUGU_MODE=0
ADIM_GUNLUGU_FILE=""
PLAN_COUNT=0
declare -A PLAN_DUP_PATHS=()
# Yapılandırma yükleyicisinin tanıdığı anahtarlar (aşağıdaki case listesiyle
# aynı küme; sapma guvenli-temizlik-test.sh şema kilidiyle yakalanır).
# Tanınmayan anahtarlar CONFIG_UNKNOWN_KEYS'e toplanır ve doctor/ayarlar
# ekranında uyarıyla gösterilir (sessiz düşüş yok).
CONFIG_KNOWN_KEYS=(
    MIN_FILE_BYTES BIG_LIST_LIMIT LOG_MAX_BYTES DURUM_MAX_BYTES DURUM_MAX_AGE_DAYS
    SCAN_DEPTH SCAN_TIMEOUT SCAN_MAX_FILES ENVANTER_MIN_BYTES ENVANTER_LIMIT ENVANTER_HISTORY
    ENVANTER_ALERT_BYTES ENVANTER_BILDIRIM KESIF_ALERT_BYTES KESIF_ALERT_PCT
    KESIF_EXTRA_MIN_BYTES KESIF_EXTRA_LIMIT KESIF_EXTRA_TIMEOUT KESIF_SPOT_TIMEOUT
    ATLA TRASH_DIR TRASH_RETENTION_DAYS TRASH_MAX_BYTES TRASH_MAX_SESSIONS
    KORUNAN DOCKER_KORU_IMAJLAR HARIC EXCLUDE DUP_HASH
)
CONFIG_UNKNOWN_KEYS=""

# "100M", "512k", "10MB" ya da düz bayt ("1048576") değerini bayta çevirir.
# Tam sayı kabul edilir; ondalık için bayt olarak yazılmalı (ör. 1500000000).
parse_size() {
    local v=${1:-} mult=1 unit
    [[ $v =~ ^([0-9]{1,15})([kKmMgGtT]?[bB]?)$ ]] || return 1
    unit=${BASH_REMATCH[2],,}
    unit=${unit%b}
    case $unit in
        "") ;;
        k) mult=1000 ;;
        m) mult=1000000 ;;
        g) mult=1000000000 ;;
        t) mult=1000000000000 ;;
    esac
    echo $((10#${BASH_REMATCH[1]} * mult))
}

# Adım kimlikleri: --sadece/--atla bu adlarla çalışır.
STEP_TABLE=(
    "apt:APT paket önbelleği"
    "journal:14 günden eski systemd günlükleri"
    "tmpfiles:Süresi dolmuş geçici dosyalar"
    "npm:NPM indirme önbelleği"
    "docker:Docker kullanılmayan imajlar ve build cache"
    "pip:pip ve uv paket önbellekleri"
    "pycache:Python __pycache__ dizinleri"
    "cache:Yeniden oluşan kullanıcı önbellekleri"
    "crash:Çökme raporları"
    "coredump:Çekirdek dökümleri"
    "oldlogs:Eski (rotasyonlu) günlük dosyaları"
    "aptlists:APT paket listeleri"
    "browsercache:Tarayıcı önbellekleri"
    "dup:Birebir aynı dosyalar"
    "big:Büyük dosyalar"
)

# Silme semantiği matrisi — TEK KAYNAK (adım -> semantik anahtarı).
# Anahtarlar Go StepInfo.Semantics sabitleri, README/man matrisi ve arayüz
# SEMANTICS_LABELS ile aynıdır; sapma guvenli-temizlik-test.sh ile kilitlidir.
#   yeniden-indirilebilir / gerçek-silme / komut-kaldırma = gerçek silme (kalıcı;
#       çöp kutusu kullanılmaz, içerik yeniden indirilir/üretilir ya da eski log/
#       süresi dolmuş geçici gibi geri getirilemez)
#   kullanıcı-dosya (dup/big) = varsayılan KALICI silme; bilinçli onay ister,
#       geri indirilemez. --cop-kutusu açıksa geçici karantina uygulanır.
#   asla dokunma (bu tabloda adım yok): korunan yollar (sistem dizinleri,
#       yapılandırma/durum dizinleri, dışlanan yollar) envanterde ölçülür ama
#       hiçbir adım silmez; keşif/envanter/paket listeleme salt okunurdur.
SEMANTICS_TABLE=(
    "apt:yeniden-indirilebilir"
    "journal:gerçek-silme"
    "tmpfiles:gerçek-silme"
    "npm:yeniden-indirilebilir"
    "docker:komut-kaldırma"
    "pip:yeniden-indirilebilir"
    "pycache:yeniden-indirilebilir"
    "cache:yeniden-indirilebilir"
    "crash:gerçek-silme"
    "coredump:gerçek-silme"
    "oldlogs:gerçek-silme"
    "aptlists:yeniden-indirilebilir"
    "browsercache:yeniden-indirilebilir"
    "dup:kullanıcı-dosya"
    "big:kullanıcı-dosya"
)

step_semantics() {
    local entry
    for entry in "${SEMANTICS_TABLE[@]}"; do
        [[ ${entry%%:*} == "$1" ]] && { printf '%s' "${entry#*:}"; return 0; }
    done
    return 1
}

# dup/big için bilinçli onay notu: varsayılan kalıcı silme, çöp açıksa karantina.
print_semantics_note_user_file() {
    if (( TRASH_MODE == 1 )); then
        echo "  Semantik: kullanıcı dosyası — seçilenler çöp kutusuna geçici karantinaya alınır; kalıcı silme yalnızca çöp boşaltmayla olur."
    else
        echo "  Semantik: kullanıcı dosyası — varsayılan KALICI silme; geri indirilemez, geri alınamaz. Karantina için --cop-kutusu DİZİN ile çalıştırın."
    fi
}

CATEGORY_TABLE=(
    "belgeler:Belgeler"
    "gorseller:Görseller"
    "arsivler:Arşivler"
    "video:Video"
    "diger:Diğer"
)

step_list() {
    local entry
    echo "Kullanılabilir adım adları (--sadece/--atla):"
    for entry in "${STEP_TABLE[@]}"; do
        printf '  %-9s %s\n' "${entry%%:*}" "${entry#*:}"
    done
}

step_label() {
    local entry
    for entry in "${STEP_TABLE[@]}"; do
        [[ ${entry%%:*} == "$1" ]] && { printf '%s' "${entry#*:}"; return 0; }
    done
    printf '%s' "$1"
}

# "--sadece docker,pip" ya da "--sadece docker pip" → "docker pip".
# Her ad doğrulanır; geçersiz adda kullanılabilir adlar listelenip 1 döner.
parse_step_list() {
    local opt=$1 token out="" raw=${2:-} names
    local -a tokens=()
    IFS=$' \t,' read -ra tokens <<< "$raw"
    if (( ${#tokens[@]} == 0 )); then
        echo "$opt için en az bir adım adı gerekli (ör. $opt apt,docker)." >&2
        step_list >&2
        return 1
    fi
    names=$(printf '%s ' "${STEP_TABLE[@]%%:*}")
    for token in "${tokens[@]}"; do
        [[ " $names " == *" $token "* ]] || {
            echo "Geçersiz adım adı: $token ($opt)" >&2
            step_list >&2
            return 1
        }
        out=${out:+$out }$token
    done
    printf '%s' "$out"
}


category_list() {
    local entry
    echo "Kullanılabilir kategori adları (--kategori):"
    for entry in "${CATEGORY_TABLE[@]}"; do
        printf '  %-10s %s\n' "${entry%%:*}" "${entry#*:}"
    done
}

category_label() {
    local entry
    for entry in "${CATEGORY_TABLE[@]}"; do
        [[ ${entry%%:*} == "$1" ]] && { printf '%s' "${entry#*:}"; return 0; }
    done
    printf '%s' "$1"
}

file_category() {
    local base ext
    base=${1##*/}
    ext=${base##*.}
    if [[ $base != *.* ]]; then
        printf 'diger'
        return 0
    fi
    ext=$(printf '%s' "$ext" | LC_ALL=C tr '[:upper:]' '[:lower:]')
    case $ext in
        pdf|txt|md|rst|doc|docx|odt|rtf|csv|tsv|xls|xlsx|ods|ppt|pptx|odp)
            printf 'belgeler' ;;
        jpg|jpeg|png|gif|bmp|svg|webp|heic|heif|tif|tiff|avif)
            printf 'gorseller' ;;
        zip|tar|gz|tgz|bz2|xz|7z|rar|zst)
            printf 'arsivler' ;;
        mp4|mkv|avi|mov|webm|flv|wmv|m4v|mpeg|mpg)
            printf 'video' ;;
        *)
            printf 'diger' ;;
    esac
}

parse_category_list() {
    local opt=$1 token out="" raw=${2:-} names
    local -a tokens=()
    IFS=$' \t,' read -ra tokens <<< "$raw"
    if (( ${#tokens[@]} == 0 )); then
        echo "$opt için en az bir kategori adı gerekli (ör. $opt belgeler,gorseller)." >&2
        category_list >&2
        return 1
    fi
    names=$(printf '%s ' "${CATEGORY_TABLE[@]%%:*}")
    for token in "${tokens[@]}"; do
        [[ " $names " == *" $token "* ]] || {
            echo "Geçersiz kategori adı: $token ($opt)" >&2
            category_list >&2
            return 1
        }
        out=${out:+$out }$token
    done
    printf '%s' "$out"
}

category_wanted() {
    local cat=$1
    if [[ -z $CATEGORY_FILTER ]]; then
        return 0
    fi
    [[ " $CATEGORY_FILTER " == *" $cat "* ]]
}

# big/dup aday satırına karar bağlamı (nötr sinyal): yol sınıfı, yaş/atime,
# sahip/yetki, kopya sayısı, aynı klasörde çokluk, bilinen paket izi,
# kullanıcı yükleme izi ve "yeniden indirilebilir olabilir" etiketi. Silme
# kuralı değildir; yalnızca görüntülenen bağlamdır. Go tarafı
# (app_plan_signals.go) aynı kuralları uygular.
# 4. argüman: aynı klasörde kopya varsa "1" (aynı klasör sinyali).
candidate_signals() {
    local yol=$1 kopya=${2:-} etiket=${3:-kopya} ayni_klasor=${4:-0}
    local sinyaller="" sinif="" paket=0 simdi
    local _d _st _m _a _h _u _g _mode gun
    simdi=$(date +%s)
    local _rel=$yol
    if [[ $yol == "$HOME"/* ]]; then
        _rel=${yol#"$HOME"/}
    fi
    _rel="/$_rel/"
    if [[ $yol != "$HOME"/* ]]; then
        # Sistem kökü altındaki yollar "sistem"; ev dışı kullanıcı verisi
        # "sistemle-ilgisiz" (sistemle etkileşimi olmayan, etkilemeyen).
        case $yol in
            /bin/* | /sbin/* | /usr/* | /lib/* | /lib64/* | /lib32/* | \
            /etc/* | /var/* | /opt/* | /boot/* | /snap/* | /srv/* | \
            /proc/* | /sys/* | /dev/* | /run/* | /media/* | /mnt/* | \
            /usr | /var | /etc | /opt | /boot | /snap | /srv | /run)
                sinif="sistem" ;;
            *)
                sinif="sistemle-ilgisiz" ;;
        esac
    else
        case $_rel in
            */.cache/* | */.npm/* | */.cargo/* | */.rustup/* | */.gradle/* | */.m2/* | */go/pkg/mod/*)
                sinif="önbellek" ;;
            */İndirilenler/* | */Downloads/* | */downloads/* | */download/* | */Download/* | \
            */Yüklenenler/* | */Uploads/* | */uploads/* | */upload/* | */Upload/*)
                sinif="indirme" ;;
            *)
                sinif="ev"
                _d=${yol%/*}
                while [[ -n $_d ]]; do
                    if [[ -e $_d/.git || -e $_d/package.json || -e $_d/pyproject.toml || \
                          -e $_d/go.mod || -e $_d/Cargo.toml || -e $_d/pom.xml || \
                          -e $_d/build.gradle || -e $_d/composer.json ]]; then
                        sinif="proje"
                        break
                    fi
                    [[ $_d == "$HOME" ]] && break
                    _d=${_d%/*}
                    [[ $_d == "$HOME" || $_d == "$HOME"/* ]] || break
                done
                ;;
        esac
    fi
    # Paket izi yalnızca ev dizinine göreceli aranır (Go tarafındaki
    # candidateSignals ile aynı kural): ev dışı mutlak yollardaki
    # ".cache/pip" gibi kırılımlar yanlışlıkla paket izi üretmesin.
    if [[ $yol == "$HOME"/* ]]; then
        case $_rel in
            */.cache/pip/* | */.npm/_cacache/* | */.cargo/registry/* | \
            */go/pkg/mod/* | */.gradle/caches/* | */.m2/repository/* | \
            */.local/share/pnpm/store/*)
                paket=1 ;;
        esac
    fi
    sinyaller+=$sinif
    # İndirme/yükleme sınıfları kullanıcının yüklediği, sistemle doğrudan
    # ilgisi olmayan içerik olabilir — ayrı etiket.
    if [[ $sinif == "indirme" ]]; then
        sinyaller+=" · kullanıcı yükleme"
    fi
    _st=$(stat -c '%Y %X %h %u %g %a' -- "$yol" 2>/dev/null) || _st=""
    if [[ -n $_st ]]; then
        read -r _m _a _h _u _g _mode <<<"$_st"
        if [[ $_m =~ ^[0-9]+$ ]]; then
            gun=$(( (simdi - _m) / 86400 )); (( gun < 0 )) && gun=0
            sinyaller+=" · yaş ${gun}g"
        fi
        if [[ $_a =~ ^[0-9]+$ ]] && (( _a > 0 )); then
            gun=$(( (simdi - _a) / 86400 )); (( gun < 0 )) && gun=0
            sinyaller+=" · erişim ${gun}g"
        fi
        if [[ $_h =~ ^[0-9]+$ ]] && (( _h > 1 )); then
            sinyaller+=" · hardlink"
        fi
        if [[ $_u =~ ^[0-9]+$ ]]; then
            if (( _u != EUID )); then
                sinyaller+=" · başka sahip"
            fi
            # Silme izni dosyanın kendi yazma bitine değil üst dizine bakılır:
            # dizinde yazma (ve yapışkan bitte sahip kuralı) yoksa yetki yok.
            if (( EUID != 0 )); then
                local _parent=${yol%/*} _pst="" _pu="" _pg="" _pmode="" _egid="" _pmode_num=0 _can_write=0 _pgid="" _group_match=0
                if [[ $yol != */* ]]; then
                    _parent=.
                elif [[ -z $_parent ]]; then
                    _parent=/
                fi
                _pst=$(stat -L -c '%u %g %a' -- "$_parent" 2>/dev/null) || _pst=""
                if [[ -n $_pst ]]; then
                    read -r _pu _pg _pmode <<<"$_pst"
                    if [[ $_pu =~ ^[0-9]+$ && $_pg =~ ^[0-9]+$ && $_pmode =~ ^[0-7]+$ ]]; then
                        _pmode_num=$((8#$_pmode))
                        if (( _pu == EUID )); then
                            if (( (_pmode_num & 8#200) != 0 )); then _can_write=1; fi
                        else
                            _egid=$(id -g 2>/dev/null || true)
                            if [[ $_egid == "$_pg" ]]; then
                                _group_match=1
                            else
                                for _pgid in "${GROUPS[@]}"; do
                                    if [[ $_pgid == "$_pg" ]]; then _group_match=1; break; fi
                                done
                            fi
                            if (( _group_match )); then
                                if (( (_pmode_num & 8#020) != 0 )); then _can_write=1; fi
                            elif (( (_pmode_num & 8#002) != 0 )); then
                                _can_write=1
                            fi
                        fi
                        if (( _can_write == 0 )); then
                            sinyaller+=" · yetki yok"
                        elif (( (_pmode_num & 8#1000) != 0 && _u != EUID && _pu != EUID )); then
                            sinyaller+=" · yetki yok"
                        fi
                    fi
                fi
            fi
        fi
    fi
    if [[ $kopya =~ ^[0-9]+$ ]] && (( kopya > 1 )); then
        sinyaller+=" · $kopya $etiket"
    fi
    if [[ $ayni_klasor == 1 ]]; then
        sinyaller+=" · aynı klasör"
    fi
    if (( paket == 1 )); then
        sinyaller+=" · paket izi"
    fi
    if [[ $sinif == "önbellek" ]] || (( paket == 1 )); then
        sinyaller+=" · yeniden indirilebilir olabilir"
    fi
    printf '%s' "$sinyaller"
}

# Aday sinyallerinden kısa öneri cümlesi (analiz çıktısı için).
# Nötr bağlamdır; silme emri değildir.
candidate_recommendation() {
    local sinyaller=$1
    # Boş sinyal için öneri üretme (Go tarafındaki candidateRecommendation
    # ile aynı güvenlik duvarı).
    if [[ -z $sinyaller ]]; then
        return
    fi
    # Sınıf belirteci başta: "sistem" / "sistem · …"
    if [[ $sinyaller == "sistem" || $sinyaller == sistem\ ·* ]]; then
        printf '%s' "sistem yolu — temizleme önerilmez"
        return
    fi
    if [[ $sinyaller == *"yetki yok"* ]]; then
        printf '%s' "yetki gerekli — silmeden önce incele"
        return
    fi
    if [[ $sinyaller == *"aynı klasör"* ]]; then
        printf '%s' "aynı klasörde çokluk — kopya temizliği önerilir"
        return
    fi
    if [[ $sinyaller == *"yeniden indirilebilir"* || $sinyaller == *"kullanıcı yükleme"* || $sinyaller == *"önbellek"* || $sinyaller == *"indirme"* ]]; then
        printf '%s' "kullanıcı yüklemesi / yeniden indirilebilir — silinebilir"
        return
    fi
    if [[ $sinyaller == sistemle-ilgisiz* || $sinyaller == "dış" || $sinyaller == dış\ ·* ]]; then
        printf '%s' "sistemle etkileşimi olmayan — yer kaplayan silinebilir"
        return
    fi
    if [[ $sinyaller == *"proje"* ]]; then
        printf '%s' "proje dosyası — yedeklemeden silme"
        return
    fi
    printf '%s' "incele — öneri belirsiz"
}

category_filter_note() {
    if [[ -z $CATEGORY_FILTER ]]; then
        return 0
    fi
    printf 'Kategori filtresi: %s' "$CATEGORY_FILTER"
}
step_wanted() {
    # Plan modu yalnızca dosya adımlarını (dup, big) çalıştırır; diğer adımlar
    # plana yazılamaz. Kural tek yerde durur, her adım kapısında yinelenmez.
    if [[ -n $PLAN_FILE && $1 != dup && $1 != big ]]; then
        return 1
    fi
    if [[ -n $ONLY && " $ONLY " != *" $1 "* ]]; then
        return 1
    fi
    if [[ -n $SKIP && " $SKIP " == *" $1 "* ]]; then
        return 1
    fi
    if [[ -n ${CHECKPOINT_FILE:-} ]]; then
        mkdir -p -- "$(dirname -- "$CHECKPOINT_FILE")" 2>/dev/null || true
        printf '%s\n' "$1" >"$CHECKPOINT_FILE" 2>/dev/null || true
    fi
    return 0
}

# Kullanım metnini verilen dosya tanımlayıcısına yazar (varsayılan 2 = stderr).
# Hata yolunda stderr, açıkça istenen yardımda (--help) stdout kullanılır.
usage() {
    local fd=${1:-2}
    {
        echo "Kullanım: $0 [--dry-run | --plan DOSYA | --apply DOSYA] [--kesif] [--envanter] [--ayarlar] [--cop-kutusu [DİZİN]] [--cop-kutusu-durum [DİZİN]] [--cop-kutusu-bosalt [DİZİN]] [--geri-al [DİZİN]] [--min BOYUT] [--sadece ADIMLAR] [--atla ADIMLAR] [--kategori KATEGORİLER] [--json DOSYA] [--version] [--help]"
        echo "  --dry-run         hiçbir şey silinmez, onay sorulmaz; tahmini kazanç raporlanır"
        echo "  --kesif           bilinen konumları ve bunların dışında kalan büyük dizinleri ölçer, sıralar; hiçbir şey silmez"
        echo "  --kesif-zamanla   keşif ölçümünü durum dosyasına yazar ve önceki ölçümden eşik üstü büyümeleri bildirir (zamanlayıcı için)"
        echo "  --kesif notları:  her nokta KESIF_SPOT_TIMEOUT ile sınırlıdır (varsayılan 180 sn); /var/lib gibi kök alanları"
        echo "                    kullanıcı du'suna kapalıysa parolasız sudo varsa aynı ölçüm sudo ile yinelenir (GUVENLI_TEMIZLIK_KESIF_SUDO=0 kapatır);"
        echo "                    bir koşuda ölçülemeyen konumun son bilinen değeri korunur (eski durumu)"
        echo "  --paketler        elle ya da harici kaynaktan yüklenmiş paket/uygulamaları listeler; hiçbir şey silmez"
        echo "  --paket-kaldir -- PAKET...  seçili apt paketlerini kaldırır (yalnızca arayüzden; --simulasyon ile deneme çalışır)"
        echo "  --uygulama-kaldir TÜR -- UYGULAMA...  seçili snap/flatpak uygulamalarını kaldırır (yalnızca arayüzden; --simulasyon ile deneme çalışır)"
        echo "  --envanter        ev dizininde eşik üstü dosyaları kalıcı olarak izler: dizin/kategori toplamları, yaş, önceki görüntüye göre büyüme; yalnızca kendi durum dosyasını yazar"
        echo "  --min BOYUT       yalnızca bu boyut ve üzerindeki adımlar sorulur (ör. 100M, 512k, 1048576)"
        echo "  --sadece ADIMLAR  yalnızca bu adımlar çalışır (virgül ya da boşlukla)"
        echo "  --atla ADIMLAR    bu adımlar sorulmadan geçilir"
        echo "  --kategori, --dup-kategori KATEGORİLER  dup/big için dosya kategorisi filtresi (belgeler,gorseller,arsivler,video,diger)"
        echo "  --json DOSYA      --dry-run/--kesif/--envanter için makinece okunabilir JSON raporu yazar (metin çıktıya dokunmaz)"
        echo "  --plan DOSYA      adayları ve dosya özetlerini DOSYA'ya yazar; hiçbir şey silinmez"
        echo "  --apply DOSYA     yalnızca DOSYA'daki ve hâlâ değişmemiş yolları siler"
        echo "  --ayarlar         ayarlar ekranı: dosya eşiği, karar geçmişi, kalıcı atlanan adımlar"
        echo "  --dogrula, --validate  yapılandırma ve ortam ayarlarını doğrular; temizlik yapmaz"
        echo "  --kurulum         betikleri, arayüzü, birimleri ve masaüstü başlatıcısını kurar (sonraki argümanlar install.sh'e iletilir)"
        echo "  --devam           kesintide kalan adımdan devam eder (işlem günlüğü/devam noktası)"
        echo "  --devam-sifirla   devam noktasını siler"
        echo "  --islem-gunlugu [DOSYA]  plan/apply işlem günlüğünü gösterir (varsayılan: bekleyen planın günlüğü ya da DOSYA.islem.tsv)"
        echo "  --adim-gunlugu [DOSYA]  adım günlüğünü gösterir; G-kodu ayrıntıları insan diline çevrilir (varsayılan: durum dizinindeki adım günlüğü)"
        echo "  --cop-kutusu [D]  silinen ev dizini dosyalarını D dizinine (varsayılan: XDG state) taşıyıp manifest yazar; kalıcı silme yerine"
        echo "  --geri-al [D]     çöp kutusu oturumundaki dosyaları geri alır (varsayılan: en son oturum)"
        echo "  --cop-kutusu-temizle [D] [GÜN]  çöp kutusundaki GÜN'den (varsayılan: yapılandırma) eski oturumları temizler"
        echo "  --cop-kutusu-durum [D]  çöp kutusu özeti: toplam boyut, oturum sayısı, en eski oturum, sonraki otomatik budama"
        echo "  --cop-kutusu-bosalt [D]  çöp kutusundaki TÜM oturumları onayıyla kalıcı siler (makbuz basar)"
        echo "  --imza-dogrula DOSYA [SIG]  SHA256SUMS imzasını gömülü kalıcı açık anahtarla doğrular (SIG yoksa DOSYA.sig)"
        echo "  --guncelle        en yeni sürümü indirir, imzayı+özeti doğrular, yalnızca doğrulama geçerse kurar (yerel kurulumda betik+yardımcılar; sistem paketinde apt/dnf)"
        echo "  --guncelle-kontrol  yalnızca yeni sürüm var mı diye bakar; hiçbir şey indirmez/kurmaz"
        echo "  --version, --surum  sürümü gösterir"
        echo "  --help, --yardim  bu metni gösterir"
        echo "  Etkileşimli mod onayları stdin'den okur; bir uçbirim (TTY) ister."
        echo "  --dry-run, --plan ve --apply etkileşimsizdir; TTY istemez."
    } >&"$fd"
}

# Seçenekleri ayrıştırır. Yardımcı değişkenler fonksiyon içinde kalır; sonuç
# DRY_RUN, MIN_BYTES, ONLY ve SKIP değişkenlerine yazılır.
parse_args() {
    local opt list value
    while (( $# > 0 )); do
        case $1 in
            --dry-run)
                DRY_RUN=1
                ;;
            --evet)
                # Yalnızca arayüzün tek tıkla temizleme akışı içindir: onayı kullanıcı
                # arayüzde verir. Komut satırından sessiz yıkıcı temizliği önlemek
                # için arayüzün ayarladığı açık katılım olmadan reddedilir.
                if [[ ${GUVENLI_TEMIZLIK_UI:-} != 1 ]]; then
                    echo "--evet yalnızca arayüz tarafından kullanılabilir; komut satırından etkileşimli modu kullanın." >&2
                    exit 1
                fi
                EVET=1
                ;;
            --kesif)
                KESIF_MODE=1
                ;;
            --kesif-zamanla)
                KESIF_MODE=1
                KESIF_ZAMANLA=1
                ;;
            --paketler)
                PAKET_MODE=1
                ;;
            --simulasyon)
                SIMULASYON=1
                ;;
            --paket-kaldir)
                PAKET_KALDIR_MODE=1
                shift
                while (( $# > 0 )); do
                    case $1 in
                        --) ;;
                        --simulasyon) SIMULASYON=1 ;;
                        *) PAKET_KALDIR_LIST+=("$1") ;;
                    esac
                    shift
                done
                continue
                ;;
            --uygulama-kaldir)
                UYGULAMA_KALDIR_MODE=1
                shift
                if (( $# < 1 )); then
                    echo "--uygulama-kaldir için tür gerekli (snap|flatpak)." >&2
                    usage
                    exit 1
                fi
                UYGULAMA_TUR=$1
                shift
                while (( $# > 0 )); do
                    case $1 in
                        --) ;;
                        --simulasyon) SIMULASYON=1 ;;
                        *) UYGULAMA_KALDIR_LIST+=("$1") ;;
                    esac
                    shift
                done
                continue
                ;;
            --envanter)
                ENVANTER_MODE=1
                ;;
            --ayarlar)
                SETTINGS_MODE=1
                ;;
            --devam)
                RESUME_FLAG=1
                ;;
            --devam-sifirla)
                RESET_RESUME=1
                ;;
            --dogrula | --validate)
                VALIDATE_MODE=1
                ;;
            --kurulum)
                KURULUM_MODE=1
                shift
                while (( $# > 0 )); do
                    KURULUM_ARGS+=("$1")
                    shift
                done
                continue
                ;;
            --cop-kutusu)
                TRASH_MODE=1
                if (( $# > 1 )) && [[ $2 != --* ]]; then
                    TRASH_DIR=$2
                    shift
                fi
                ;;
            --islem-gunlugu)
                ISLEM_GUNLUGU_MODE=1
                if (( $# > 1 )) && [[ $2 != --* ]]; then
                    ISLEM_GUNLUGU_FILE=$2
                    shift
                fi
                ;;
            --adim-gunlugu)
                ADIM_GUNLUGU_MODE=1
                if (( $# > 1 )) && [[ $2 != --* ]]; then
                    ADIM_GUNLUGU_FILE=$2
                    shift
                fi
                ;;
            --cop-kutusu-durum)
                TRASH_STATUS_MODE=1
                if (( $# > 1 )) && [[ $2 != --* ]]; then
                    TRASH_STATUS_TARGET=$2
                    shift
                fi
                ;;
            --cop-kutusu-bosalt)
                TRASH_EMPTY_MODE=1
                if (( $# > 1 )) && [[ $2 != --* ]]; then
                    TRASH_EMPTY_TARGET=$2
                    shift
                fi
                ;;
            --geri-al)
                RESTORE_MODE=1
                if (( $# > 1 )) && [[ $2 != --* ]]; then
                    RESTORE_TARGET=$2
                    shift
                fi
                ;;
            --cop-kutusu-temizle)
                TRASH_CLEAN_MODE=1
                if (( $# > 1 )) && [[ $2 != --* ]]; then
                    TRASH_CLEAN_TARGET=$2
                    shift
                fi
                if (( $# > 1 )) && [[ $2 =~ ^[0-9]+$ ]]; then
                    TRASH_RETENTION_DAYS=$2
                    shift
                fi
                ;;
            --version | --surum)
                printf 'guvenli-temizlik %s\n' "$SCRIPT_VERSION"
                exit 0
                ;;
            --imza-dogrula)
                if (( $# < 2 )); then
                    echo "--imza-dogrula için SHA256SUMS dosyası gerekli." >&2
                    usage
                    exit 1
                fi
                IMZA_DOGRULA_FILE=$2
                shift
                if (( $# > 1 )) && [[ $2 != --* ]]; then
                    IMZA_DOGRULA_SIG=$2
                    shift
                fi
                ;;
            --guncelle)
                GUNCELLE_MODE=1
                ;;
            --guncelle-kontrol)
                GUNCELLE_MODE=1
                GUNCELLE_KONTROL=1
                ;;
            --help | --yardim)
                usage 1
                exit 0
                ;;
            --min)
                if (( $# < 2 )); then
                    echo "--min için boyut gerekli (ör. 100M)." >&2
                    usage
                    exit 1
                fi
                value=$(parse_size "$2") || {
                    echo "Geçersiz --min değeri: $2" >&2
                    exit 1
                }
                MIN_BYTES=$value
                shift
                ;;
            --json)
                if (( $# < 2 )); then
                    echo "--json için dosya yolu gerekli." >&2
                    usage
                    exit 1
                fi
                JSON_FILE=$2
                shift
                ;;
            --sadece | --atla)
                # Bir sonraki --seçenek görene kadar tüm argümanlar liste sayılır:
                #   --sadece docker pip     --sadece docker,pip     --atla npm
                opt=$1
                list=""
                shift
                while (( $# > 0 )) && [[ $1 != --* ]]; do
                    list=${list:+$list }$1
                    shift
                done
                value=$(parse_step_list "$opt" "$list") || exit 1
                if [[ $opt == "--sadece" ]]; then ONLY=$value; else SKIP=$value; fi
                continue
                ;;
            --kategori | --dup-kategori)
                opt=$1
                list=""
                shift
                while (( $# > 0 )) && [[ $1 != --* ]]; do
                    list=${list:+$list }$1
                    shift
                done
                value=$(parse_category_list "$opt" "$list") || exit 1
                CATEGORY_FILTER=$value
                continue
                ;;
            --plan | --apply)
                if (( $# < 2 )); then
                    echo "$1 için dosya yolu gerekli." >&2
                    usage
                    exit 1
                fi
                if [[ $1 == "--plan" ]]; then
                    PLAN_FILE=$2
                else
                    APPLY_FILE=$2
                fi
                shift
                ;;
            *)
                echo "Bilinmeyen seçenek: $1" >&2
                usage
                exit 1
                ;;
        esac
        shift
    done
}
parse_args "$@"

# Plan yazma ile plan uygulama ayrı işlerdir; --dry-run ise hiçbir dosyaya
# dokunmayan rapor modudur.
if [[ -n $PLAN_FILE && -n $APPLY_FILE ]]; then
    echo "--plan ve --apply birlikte kullanılamaz." >&2
    exit 1
fi
if [[ $DRY_RUN -eq 1 && ( -n $PLAN_FILE || -n $APPLY_FILE ) ]]; then
    echo "--dry-run, --plan ya da --apply ile birlikte kullanılamaz." >&2
    exit 1
fi
if (( SETTINGS_MODE == 1 )) && [[ -n $PLAN_FILE || -n $APPLY_FILE || $DRY_RUN -eq 1 ]]; then
    echo "--ayarlar, --dry-run/--plan/--apply ile birlikte kullanılamaz." >&2
    exit 1
fi
if (( VALIDATE_MODE == 1 )) && [[ -n $PLAN_FILE || -n $APPLY_FILE || $DRY_RUN -eq 1 || $SETTINGS_MODE -eq 1 || $RESTORE_MODE -eq 1 || $TRASH_MODE -eq 1 || $TRASH_CLEAN_MODE -eq 1 || $ENVANTER_MODE -eq 1 ]]; then
    echo "--dogrula diğer modlarla birlikte kullanılamaz." >&2
    exit 1
fi
if (( RESUME_FLAG == 1 || RESET_RESUME == 1 )) && [[ -n $PLAN_FILE || -n $APPLY_FILE || $DRY_RUN -eq 1 || $SETTINGS_MODE -eq 1 || $RESTORE_MODE -eq 1 || $TRASH_MODE -eq 1 || $TRASH_CLEAN_MODE -eq 1 || $VALIDATE_MODE -eq 1 || $ENVANTER_MODE -eq 1 ]]; then
    echo "--devam/--devam-sifirla diğer modlarla birlikte kullanılamaz." >&2
    exit 1
fi
if (( GUNCELLE_MODE == 1 )) && [[ -n $PLAN_FILE || -n $APPLY_FILE || $DRY_RUN -eq 1 || $SETTINGS_MODE -eq 1 || $VALIDATE_MODE -eq 1 || $RESTORE_MODE -eq 1 || $TRASH_MODE -eq 1 || $TRASH_CLEAN_MODE -eq 1 || $TRASH_STATUS_MODE -eq 1 || $TRASH_EMPTY_MODE -eq 1 || $KESIF_MODE -eq 1 || $ENVANTER_MODE -eq 1 || $PAKET_MODE -eq 1 || $PAKET_KALDIR_MODE -eq 1 || $UYGULAMA_KALDIR_MODE -eq 1 || $KURULUM_MODE -eq 1 || -n $IMZA_DOGRULA_FILE ]]; then
    echo "--guncelle diğer modlarla birlikte kullanılamaz." >&2
    exit 1
fi
if [[ -n $IMZA_DOGRULA_FILE ]] && [[ -n $PLAN_FILE || -n $APPLY_FILE || $DRY_RUN -eq 1 || $SETTINGS_MODE -eq 1 || $VALIDATE_MODE -eq 1 || $RESTORE_MODE -eq 1 || $TRASH_MODE -eq 1 || $KESIF_MODE -eq 1 || $ENVANTER_MODE -eq 1 || $KURULUM_MODE -eq 1 ]]; then
    echo "--imza-dogrula diğer modlarla birlikte kullanılamaz." >&2
    exit 1
fi
if (( RESTORE_MODE == 1 )) && [[ -n $PLAN_FILE || -n $APPLY_FILE || $DRY_RUN -eq 1 || $SETTINGS_MODE -eq 1 || $TRASH_MODE -eq 1 || $TRASH_CLEAN_MODE -eq 1 ]]; then
    echo "--geri-al diğer modlarla birlikte kullanılamaz." >&2
    exit 1
fi
if (( TRASH_MODE == 1 )) && [[ $DRY_RUN -eq 1 || -n $PLAN_FILE ]]; then
    echo "--cop-kutusu, --dry-run veya --plan ile birlikte kullanılamaz (silme olmaz)." >&2
    exit 1
fi
if (( TRASH_CLEAN_MODE == 1 )) && [[ $DRY_RUN -eq 1 || -n $PLAN_FILE || -n $APPLY_FILE || $SETTINGS_MODE -eq 1 || $TRASH_MODE -eq 1 || $RESTORE_MODE -eq 1 ]]; then
    echo "--cop-kutusu-temizle diğer modlarla birlikte kullanılamaz." >&2
    exit 1
fi
if (( TRASH_STATUS_MODE == 1 )) && [[ $DRY_RUN -eq 1 || -n $PLAN_FILE || -n $APPLY_FILE || $SETTINGS_MODE -eq 1 || $TRASH_MODE -eq 1 || $TRASH_CLEAN_MODE -eq 1 || $TRASH_EMPTY_MODE -eq 1 || $RESTORE_MODE -eq 1 || $ISLEM_GUNLUGU_MODE -eq 1 || -n $ONLY || -n $SKIP || $MIN_BYTES -ne 0 || -n $CATEGORY_FILTER || $EVET -eq 1 ]]; then
    echo "--cop-kutusu-durum diğer modlarla birlikte kullanılamaz." >&2
    exit 1
fi
if (( ISLEM_GUNLUGU_MODE == 1 )) && [[ $DRY_RUN -eq 1 || -n $PLAN_FILE || -n $APPLY_FILE || $SETTINGS_MODE -eq 1 || $TRASH_MODE -eq 1 || $TRASH_CLEAN_MODE -eq 1 || $TRASH_EMPTY_MODE -eq 1 || $TRASH_STATUS_MODE -eq 1 || $RESTORE_MODE -eq 1 || $KESIF_MODE -eq 1 || $ENVANTER_MODE -eq 1 || $PAKET_MODE -eq 1 || $PAKET_KALDIR_MODE -eq 1 || $UYGULAMA_KALDIR_MODE -eq 1 || $KURULUM_MODE -eq 1 || $VALIDATE_MODE -eq 1 || $RESUME_FLAG -eq 1 || $RESET_RESUME -eq 1 || $EVET -eq 1 || $ADIM_GUNLUGU_MODE -eq 1 ]]; then
    echo "--islem-gunlugu diğer modlarla birlikte kullanılamaz." >&2
    exit 1
fi
if (( ADIM_GUNLUGU_MODE == 1 )) && [[ $DRY_RUN -eq 1 || -n $PLAN_FILE || -n $APPLY_FILE || $SETTINGS_MODE -eq 1 || $TRASH_MODE -eq 1 || $TRASH_CLEAN_MODE -eq 1 || $TRASH_STATUS_MODE -eq 1 || $TRASH_EMPTY_MODE -eq 1 || $RESTORE_MODE -eq 1 || $ISLEM_GUNLUGU_MODE -eq 1 || $KESIF_MODE -eq 1 || $ENVANTER_MODE -eq 1 || $PAKET_MODE -eq 1 || $UYGULAMA_KALDIR_MODE -eq 1 || $KURULUM_MODE -eq 1 || $VALIDATE_MODE -eq 1 || $RESUME_FLAG -eq 1 || $RESET_RESUME -eq 1 || $EVET -eq 1 || -n $ONLY || -n $SKIP || $MIN_BYTES -ne 0 || -n $CATEGORY_FILTER ]]; then
    echo "--adim-gunlugu diğer modlarla birlikte kullanılamaz." >&2
    exit 1
fi
if (( TRASH_EMPTY_MODE == 1 )) && [[ $DRY_RUN -eq 1 || -n $PLAN_FILE || -n $APPLY_FILE || $SETTINGS_MODE -eq 1 || $TRASH_MODE -eq 1 || $TRASH_CLEAN_MODE -eq 1 || $TRASH_STATUS_MODE -eq 1 || $RESTORE_MODE -eq 1 || -n $ONLY || -n $SKIP || $MIN_BYTES -ne 0 || -n $CATEGORY_FILTER ]]; then
    echo "--cop-kutusu-bosalt diğer modlarla birlikte kullanılamaz (--evet kullanılabilir)." >&2
    exit 1
fi
if (( KESIF_MODE == 1 )) && [[ $DRY_RUN -eq 1 || -n $PLAN_FILE || -n $APPLY_FILE || $SETTINGS_MODE -eq 1 || $VALIDATE_MODE -eq 1 || $RESTORE_MODE -eq 1 || $TRASH_MODE -eq 1 || $TRASH_CLEAN_MODE -eq 1 || $RESUME_FLAG -eq 1 || $RESET_RESUME -eq 1 || $ENVANTER_MODE -eq 1 || $PAKET_MODE -eq 1 || $PAKET_KALDIR_MODE -eq 1 || $UYGULAMA_KALDIR_MODE -eq 1 ]]; then
    echo "--kesif diğer modlarla birlikte kullanılamaz." >&2
    exit 1
fi
if (( KURULUM_MODE == 1 )) && [[ $DRY_RUN -eq 1 || -n $PLAN_FILE || -n $APPLY_FILE || $SETTINGS_MODE -eq 1 || $VALIDATE_MODE -eq 1 || $RESTORE_MODE -eq 1 || $TRASH_MODE -eq 1 || $TRASH_CLEAN_MODE -eq 1 || $KESIF_MODE -eq 1 || $ENVANTER_MODE -eq 1 || $PAKET_MODE -eq 1 || $PAKET_KALDIR_MODE -eq 1 || $UYGULAMA_KALDIR_MODE -eq 1 || $RESUME_FLAG -eq 1 || $RESET_RESUME -eq 1 || $EVET -eq 1 ]]; then
    echo "--kurulum diğer modlarla birlikte kullanılamaz." >&2
    exit 1
fi
if (( ENVANTER_MODE == 1 )) && [[ $DRY_RUN -eq 1 || -n $PLAN_FILE || -n $APPLY_FILE || $SETTINGS_MODE -eq 1 || $VALIDATE_MODE -eq 1 || $RESTORE_MODE -eq 1 || $TRASH_MODE -eq 1 || $TRASH_CLEAN_MODE -eq 1 || $RESUME_FLAG -eq 1 || $RESET_RESUME -eq 1 || $KESIF_MODE -eq 1 || $PAKET_MODE -eq 1 || $PAKET_KALDIR_MODE -eq 1 || $UYGULAMA_KALDIR_MODE -eq 1 || $EVET -eq 1 || -n $ONLY || -n $SKIP || $MIN_BYTES -ne 0 || -n $CATEGORY_FILTER ]]; then
    echo "--envanter diğer modlarla birlikte kullanılamaz; --json kullanılabilir." >&2
    exit 1
fi
if (( PAKET_MODE == 1 )) && [[ $DRY_RUN -eq 1 || -n $PLAN_FILE || -n $APPLY_FILE || $SETTINGS_MODE -eq 1 || $VALIDATE_MODE -eq 1 || $RESTORE_MODE -eq 1 || $TRASH_MODE -eq 1 || $TRASH_CLEAN_MODE -eq 1 || $RESUME_FLAG -eq 1 || $RESET_RESUME -eq 1 || $KESIF_MODE -eq 1 || $ENVANTER_MODE -eq 1 || $EVET -eq 1 || $PAKET_KALDIR_MODE -eq 1 || $UYGULAMA_KALDIR_MODE -eq 1 || $SIMULASYON -eq 1 || -n $ONLY || -n $SKIP || $MIN_BYTES -ne 0 || -n $CATEGORY_FILTER ]]; then
    echo "--paketler diğer modlarla birlikte kullanılamaz; --json kullanılabilir." >&2
    exit 1
fi
if (( SIMULASYON == 1 )) && [[ $PAKET_KALDIR_MODE -ne 1 && $UYGULAMA_KALDIR_MODE -ne 1 ]]; then
    echo "--simulasyon yalnızca --paket-kaldir ya da --uygulama-kaldir ile kullanılır." >&2
    exit 1
fi
# Kaldırma yıkıcıdır: yalnızca arayüzün kullanıcı onayıyla, GUVENLI_TEMIZLIK_UI=1
# ile kabul edilir (--evet kapısıyla aynı ilke). Komut satırından doğrudan
# apt-get/snap/flatpak kullanın.
if (( PAKET_KALDIR_MODE == 1 || UYGULAMA_KALDIR_MODE == 1 )); then
    if [[ $EVET -eq 1 || -n $ONLY || -n $SKIP || $MIN_BYTES -ne 0 || -n $CATEGORY_FILTER || -n $JSON_FILE ]]; then
        echo "--paket-kaldir/--uygulama-kaldir --evet/--sadece/--atla/--min/--kategori/--json ile kullanılamaz." >&2
        exit 1
    fi
    if [[ ${GUVENLI_TEMIZLIK_UI:-} != 1 ]]; then
        echo "Paket kaldırma yalnızca arayüzden yapılabilir; komut satırında apt-get/snap/flatpak kullanın." >&2
        exit 1
    fi
    if (( PAKET_KALDIR_MODE == 1 && ${#PAKET_KALDIR_LIST[@]} == 0 )); then
        echo "--paket-kaldir için kaldırılacak paket verilmedi." >&2
        exit 1
    fi
    if (( UYGULAMA_KALDIR_MODE == 1 && ${#UYGULAMA_KALDIR_LIST[@]} == 0 )); then
        echo "--uygulama-kaldir için kaldırılacak uygulama verilmedi." >&2
        exit 1
    fi
fi
if (( EVET == 1 )); then
    if [[ $DRY_RUN -eq 1 || -n $PLAN_FILE || -n $APPLY_FILE || $SETTINGS_MODE -eq 1 || $VALIDATE_MODE -eq 1 || $RESTORE_MODE -eq 1 || $TRASH_MODE -eq 1 || $TRASH_CLEAN_MODE -eq 1 || $TRASH_STATUS_MODE -eq 1 || $KESIF_MODE -eq 1 || $RESUME_FLAG -eq 1 || $RESET_RESUME -eq 1 || $KURULUM_MODE -eq 1 ]]; then
        echo "--evet diğer modlarla birlikte kullanılamaz." >&2
        exit 1
    fi
    if [[ -z $ONLY && $TRASH_EMPTY_MODE -ne 1 ]]; then
        echo "--evet için --sadece ile en az bir adım seçin." >&2
        exit 1
    fi
    if [[ " $ONLY " == *" dup "* || " $ONLY " == *" big "* ]]; then
        echo "--evet dup/big adımlarıyla kullanılamaz (etkileşimli seçime ihtiyaç var)." >&2
        exit 1
    fi
fi

if [[ $EUID -eq 0 ]]; then
    echo "Bu betiği sudo ile değil, normal kullanıcı olarak çalıştır." >&2
    exit 1
fi

# Ev dizini güvenlik kapısı: __pycache__, birebir aynı dosya ve büyük dosya
# adımları tarama/silme yollarını $HOME'dan türetir. Boş, göreli, kök dizin ("/")
# ya da var olmayan bir HOME bu adımları tehlikeli kılar: HOME=/ iken "$HOME"/*
# kontrolü /usr altındaki bir __pycache__ dizinini bile silmeye izin verirdi.
home_gate() {
    if [[ -z ${HOME:-} ]]; then
        echo "HOME tanımlı değil; ev dizinine bağlı adımlar güvenli değil. Betik çalıştırılmadı." >&2
        return 1
    fi
    if [[ $HOME != /* ]]; then
        echo "HOME mutlak bir yol olmalı (şu an: $HOME). Betik çalıştırılmadı." >&2
        return 1
    fi
    # Sondaki "/"(ler) "$HOME"/* önek karşılaştırmalarını bozar; kök
    # denetiminden önce kırpılır ("//" köke indirgenip reddedilir).
    while [[ $HOME == */ && $HOME != "/" ]]; do
        HOME=${HOME%/}
    done
    if [[ $HOME == "/" ]]; then
        echo "HOME kök dizinini (\"/\") gösteriyor; ev dizinine bağlı adımlar güvenli değil. Betik çalıştırılmadı." >&2
        return 1
    fi
    if [[ ! -d $HOME ]]; then
        echo "HOME dizini bulunamadı: $HOME" >&2
        return 1
    fi
}

home_gate || exit 1

# XDG kökleri göreliyse yok sayılır (XDG belirtimi) ve sondaki eğik çizgiler
# kırpılır; aksi hâlde yapılandırma/durum yolları çalışma dizinine göre
# kayar ya da çift eğik çizgi, $HOME'lu önek karşılaştırmalarını bozar.
for _xdg_var in XDG_CONFIG_HOME XDG_STATE_HOME XDG_CACHE_HOME; do
    if [[ -n ${!_xdg_var:-} ]]; then
        if [[ ${!_xdg_var} != /* ]]; then
            unset "$_xdg_var"
        else
            while [[ ${!_xdg_var} == */ && ${!_xdg_var} != "/" ]]; do
                printf -v "$_xdg_var" '%s' "${!_xdg_var%/}"
            done
        fi
    fi
done
unset _xdg_var

# Etkileşimli moddaki onaylar stdin'den okunur. stdin bir uçbirim değilse (ör.
# cron, </dev/null) hiçbir onay okunamaz ve tüm adımlar sessizce "Atlandı."
# olurdu; kullanıcı temizlik yapıldı sanabilir. Bu yüzden erken ve açık hata
# verilir. --dry-run, --plan ve --apply onay sormaz; TTY istemez. --evet de onay
# sormaz ama yalnızca arayüzün ayarladığı GUVENLI_TEMIZLIK_UI=1 ile kabul edilir.
if [[ $DRY_RUN -eq 0 && $EVET -eq 0 && -z $PLAN_FILE && -z $APPLY_FILE && $RESTORE_MODE -eq 0 && $TRASH_STATUS_MODE -eq 0 && $ISLEM_GUNLUGU_MODE -eq 0 && $ADIM_GUNLUGU_MODE -eq 0 && $VALIDATE_MODE -eq 0 && $RESUME_FLAG -eq 0 && $RESET_RESUME -eq 0 && $KESIF_MODE -eq 0 && $ENVANTER_MODE -eq 0 && $PAKET_MODE -eq 0 && $PAKET_KALDIR_MODE -eq 0 && $UYGULAMA_KALDIR_MODE -eq 0 && $KURULUM_MODE -eq 0 && $GUNCELLE_MODE -eq 0 && -z $IMZA_DOGRULA_FILE && ! -t 0 ]]; then
    echo "Etkileşimli mod bir uçbirim (TTY) gerektirir; onaylar stdin'den okunuyor." >&2
    echo "Etkileşimsiz kullanım için --dry-run, --plan, --apply, --kesif ya da --envanter kullan." >&2
    exit 1
fi

# --- İsteğe bağlı yapılandırma dosyası ---------------------------------------
# Öncelik: CLI > ortam değişkeni > yapılandırma dosyası > varsayılan.
# Dosya: ${XDG_CONFIG_HOME:-$HOME/.config}/guvenli-temizlik.conf
# Yalnızca bilinen anahtarlar okunur; ortamda zaten tanımlı değerler korunur.
CONFIG_FILE="${XDG_CONFIG_HOME:-$HOME/.config}/guvenli-temizlik.conf"
# Karar geçmişi: her adım için verilen evet/hayır yanıtı zaman damgasıyla
# saklanır; --ayarlar ekranı bunu okur ve temizleyebilir.
DECISIONS_FILE="${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik/kararlar.tsv"
# Klasör izleri (eğitim verisi): geri alınan ve kalıcı silinen yollar ile
# kullanıcının işaretlediği hariçler. Biçim ve türetme: iz_kaydi_yaz /
# iz_haric_dizinler (aşağıda, record_decision yanında).
IZLER_FILE="${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik/klasor-izleri.tsv"
DENEMELER_FILE="${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik/denemeler.tsv"
# Kesintiye uğramış denemenin bekleyen kaydı: yazıldıktan sonra koşu
# normal biterse silinir; kalırsa sonraki koşu onu "belirlenemiyor"a çevirir.
DENEME_BEKLIYOR_FILE="${DENEMELER_FILE}.bekleniyor"
if [[ -r $CONFIG_FILE ]]; then
    while IFS='=' read -r cfg_key cfg_value || [[ -n ${cfg_key:-} ]]; do
        cfg_key=${cfg_key%%#*}
        cfg_value=${cfg_value%%#*}
        cfg_key=${cfg_key//[[:space:]]/}
        cfg_value=${cfg_value#"${cfg_value%%[![:space:]]*}"}
        cfg_value=${cfg_value%"${cfg_value##*[![:space:]]}"}
        [[ -z $cfg_key ]] && continue
        case $cfg_key in
            MIN_FILE_BYTES|BIG_LIST_LIMIT|LOG_MAX_BYTES|DURUM_MAX_BYTES|DURUM_MAX_AGE_DAYS|SCAN_DEPTH|SCAN_TIMEOUT|SCAN_MAX_FILES|ENVANTER_MIN_BYTES|ENVANTER_LIMIT|ENVANTER_HISTORY|ENVANTER_ALERT_BYTES|ENVANTER_BILDIRIM|KESIF_ALERT_BYTES|KESIF_ALERT_PCT|KESIF_EXTRA_MIN_BYTES|KESIF_EXTRA_LIMIT|KESIF_EXTRA_TIMEOUT|KESIF_SPOT_TIMEOUT)
                if [[ -z ${!cfg_key+x} ]]; then
                    printf -v "$cfg_key" '%s' "$cfg_value"
                fi
                ;;
            ATLA)
                # Kalıcı atlama listesi: "hayır" denilen adımlar buraya yazılır.
                if [[ -z ${ATLA+x} ]]; then
                    ATLA=$cfg_value
                fi
                ;;
            TRASH_DIR)
                if [[ -z ${TRASH_DIR+x} ]]; then
                    TRASH_DIR=$cfg_value
                fi
                ;;
            TRASH_RETENTION_DAYS)
                if [[ -z ${TRASH_RETENTION_DAYS+x} ]]; then
                    TRASH_RETENTION_DAYS=$cfg_value
                fi
                ;;
            TRASH_MAX_BYTES)
                if [[ -z ${TRASH_MAX_BYTES+x} ]]; then
                    TRASH_MAX_BYTES=$cfg_value
                fi
                ;;
            TRASH_MAX_SESSIONS)
                if [[ -z ${TRASH_MAX_SESSIONS+x} ]]; then
                    TRASH_MAX_SESSIONS=$cfg_value
                fi
                ;;
            KORUNAN)
                if [[ -z ${KORUNAN+x} ]]; then
                    KORUNAN=$cfg_value
                fi
                ;;
            DOCKER_KORU_IMAJLAR)
                if [[ -z ${DOCKER_KORU_IMAJLAR+x} ]]; then
                    DOCKER_KORU_IMAJLAR=$cfg_value
                fi
                ;;
            HARIC|EXCLUDE)
                if [[ -z ${HARIC+x} ]]; then
                    HARIC=$cfg_value
                fi
                ;;
            DUP_HASH)
                if [[ -z ${DUP_HASH+x} ]]; then
                    DUP_HASH=$cfg_value
                fi
                ;;
            *)
                # Tanınmayan anahtar sessizce düşürülmez: doctor ve ayarlar
                # ekranı uyarır (yazım hatası en sık "ayarım çalışmıyor" sebebi).
                case " $CONFIG_UNKNOWN_KEYS " in
                    *" $cfg_key "*) ;;
                    *) CONFIG_UNKNOWN_KEYS="${CONFIG_UNKNOWN_KEYS:+$CONFIG_UNKNOWN_KEYS }$cfg_key" ;;
                esac
                ;;
        esac
    done < "$CONFIG_FILE"
fi

# DUP_HASH varsayılanı conf yüklemesinden SONRA uygulanır (yukarıdaki
# başlatmama gerekçesiyle aynı: conf/env değeri ezilmemeli).
DUP_HASH="${DUP_HASH:-sample}"

# Tanınmayan yapılandırma anahtarı için en yakın bilinen anahtarı önerir
# (saf bash Levenshtein; anahtarlar kısa, maliyet ihmal edilebilir).
# Uzaklık 3'ten büyükse öneri basılmaz.
config_key_suggestion() {
    local target=$1 key best="" bestd=999 i j
    local -a prev=() cur=()
    local lt=${#target} lk
    for key in "${CONFIG_KNOWN_KEYS[@]}"; do
        lk=${#key}
        prev=()
        for ((i = 0; i <= lk; i++)); do prev[i]=$i; done
        for ((i = 1; i <= lt; i++)); do
            cur[0]=$i
            for ((j = 1; j <= lk; j++)); do
                local cost=1
                [[ ${target:i-1:1} == "${key:j-1:1}" ]] && cost=0
                local del=$((prev[j] + 1)) ins=$((cur[j-1] + 1)) sub=$((prev[j-1] + cost))
                cur[j]=$del
                (( ins < cur[j] )) && cur[j]=$ins
                (( sub < cur[j] )) && cur[j]=$sub
            done
            prev=("${cur[@]}")
        done
        if (( prev[lk] < bestd )); then bestd=${prev[lk]}; best=$key; fi
    done
    (( bestd <= 3 )) && printf '%s' "$best"
    return 0
}

# Tanınmayan anahtarların tek satırlık özeti: "ANAHTAR" ya da
# "ANAHTAR (benzer olabilir: BILINEN)". Boşsa hiçbir şey basmaz.
config_unknown_note() {
    local key sug out=""
    for key in ${CONFIG_UNKNOWN_KEYS:-}; do
        sug=$(config_key_suggestion "$key")
        if [[ -n $sug ]]; then
            out+="${out:+, }$key (benzer olabilir: $sug)"
        else
            out+="${out:+, }$key"
        fi
    done
    printf '%s' "$out"
}

# Yapılandırmadaki kalıcı atlama listesi CLI'deki --atla ile birleşir; ikisi de
# aynı doğrulamadan geçer, geçersiz ad yazım hatası sessizce yutulmaz.
if [[ -n ${ATLA:-} ]]; then
    SKIP=$(parse_step_list --atla "${SKIP:+$SKIP }${ATLA:-}") || exit 1
fi

# --- Eşzamanlı çalışmayı önleyen kilit ---------------------------------------
# Aynı HOME üzerinde iki temizlik süreci tarama/silme yarışına girerdi.
# flock varsa süreç başına tek örnek çalışır; yoksa sessizce atlanır.
LOCK_FILE="${TMPDIR:-/tmp}/guvenli-temizlik-${UID:-$(id -u)}.lock"
LOCK_FILE_PREV_PID=""
LOCK_FILE_PREV_STATE="yok"   # yok|bos|canli|stale|bozuk|okunamadi
if command -v flock >/dev/null 2>&1; then
    # Önceki sahip bilgisini doctor için sakla (dosyayı açmadan önce; >>
    # açılışı yoksa oluşturur ve "bos" yanıltması üretirdi).
    if [[ -r $LOCK_FILE ]]; then
        LOCK_FILE_PREV_PID=$(tail -n 1 "$LOCK_FILE" 2>/dev/null || true)
        if [[ -z $LOCK_FILE_PREV_PID ]]; then
            LOCK_FILE_PREV_STATE="bos"
        elif [[ $LOCK_FILE_PREV_PID =~ ^[0-9]+$ ]] && kill -0 "$LOCK_FILE_PREV_PID" 2>/dev/null; then
            LOCK_FILE_PREV_STATE="canli"
        elif [[ $LOCK_FILE_PREV_PID =~ ^[0-9]+$ ]]; then
            LOCK_FILE_PREV_STATE="stale"
        else
            LOCK_FILE_PREV_STATE="bozuk"
        fi
    elif [[ -e $LOCK_FILE ]]; then
        LOCK_FILE_PREV_STATE="okunamadi"
    else
        LOCK_FILE_PREV_STATE="yok"
    fi
    # >> (ekleme) ile açılır: > kısaltması yarışan süreci bekleyen kilit
    # dosyasındaki sahibi PID satırını silirdi.
    exec 9>>"$LOCK_FILE"
    if ! flock -n 9; then
        _kilit_sahibi=$(tail -n 1 "$LOCK_FILE" 2>/dev/null || true)
        if [[ $_kilit_sahibi =~ ^[0-9]+$ ]] && kill -0 "$_kilit_sahibi" 2>/dev/null; then
            echo "Başka bir guvenli-temizlik süreci çalışıyor (PID $_kilit_sahibi, kilit: $LOCK_FILE); işlem bitince yeniden dene." >&2
        else
            echo "Başka bir guvenli-temizlik süreci çalışıyor (kilit: $LOCK_FILE); işlem bitince yeniden dene." >&2
        fi
        exit 1
    fi
    # Sahibi kilit dosyasında işaretle: çakışan sonraki çalıştırma kimin
    # tuttuğunu PID ile gösterebilsin (kilit altında yazıldığı için yarış yok).
    : >"$LOCK_FILE" 2>/dev/null || true
    printf '%s\n' "$$" >>"$LOCK_FILE" 2>/dev/null || true
fi

confirm() {
    if (( EVET == 1 )); then
        return 0
    fi
    local answer
    read -r -p "$1 [e/H]: " answer
    [[ "$answer" =~ ^([eEyY])$ ]]
}

section() {
    echo
    echo "======================================"
    echo "$1"
    echo "======================================"
}

# Baytı ondalık tabana (1000) göre insan-okur biçime çevirir. Docker'ın "7.468GB"
# gibi SI değerleriyle ve du'nun verdiği kesin bayt sayılarıyla aynı ölçekte kalır.
human_bytes() {
    awk -v b="${1:-0}" 'BEGIN {
        split("B KB MB GB TB", units, " ")
        i = 1
        while (b >= 1000 && i < 5) { b /= 1000; i++ }
        if (i == 1) printf "%d %s\n", b, units[i]
        else printf "%.1f %s\n", b, units[i]
    }'
}

# du çıktı <TAB> yol biçimindedir; yol satır sonu içerebileceğinden
# (cut -f1 çok satırlı sonuç üretir) boyut ilk sekmeden önce alınır.
du_bytes() {
    local out
    out=$(du -sbx -- "$1" 2>/dev/null) || return 1
    printf '%s' "${out%%$'\t'*}"
}

# Verilen yolların toplam boyutu (bayt). Okunamayan yollar sessizce atlanır.
size_of_paths() {
    local total=0 seen=0 path bytes
    for path in "$@"; do
        if [[ ! -e $path ]]; then
            continue
        fi
        # Okunamayan alt dizinlerde du sıfırdan farklı çıkar; okunabilen kısmı yine de sayarız.
        # -x: başka dosya sistemlerine (ör. /tmp altındaki FUSE bağlamaları) geçme.
        bytes=$(du_bytes "$path") || true
        if [[ $bytes =~ ^[0-9]+$ ]]; then
            total=$((total + bytes))
            seen=1
        fi
    done
    if [[ $seen -eq 0 ]]; then
        return 0
    fi
    echo "$total"
}

# Ekranda görünen genişliğe göre boşluk ekler (Türkçe karakterler 1 karakter sayılır).
pad() {
    local text=$1 width=$2 i
    for ((i = ${#text}; i < width; i++)); do
        text+=" "
    done
    printf '%s' "$text"
}

# print_table <1. başlık> <2. başlık> <satır...>; satırlar "ad|değer" biçimindedir.
print_table() {
    local header1=$1 header2=$2 row
    shift 2
    printf '%s %s\n' "$(pad "$header1" 38)" "$header2"
    printf '%s %s\n' "$(pad "--------------------------------------" 38)" "---------------"
    for row in "$@"; do
        printf '%s %s\n' "$(pad "${row%%|*}" 38)" "${row#*|}"
    done
}

measure_apt() {
    size_of_paths /var/cache/apt/archives
}

# journalctl --disk-usage "Archived and active journals take up 1,2G in the file
# system." gibi bir metin verir. Ondalık ayırıcı yerel ayara göre virgül de
# olabilir. Metindeki ilk boyutu bayta çevirir; ayrıştırılamazsa hata döner.
journal_disk_usage_bytes() {
    local out
    command -v journalctl >/dev/null 2>&1 || return 1
    # Asılı kalan journallar/daemon'lar keşfi sonsuza dek bekletmemeli: keşif
    # noktası zaman aşımı aynı burada da uygulanır (betik diğer du çağrıları
    # gibi bu çağrıyı da terk edebilir olmalı).
    out=$(LC_ALL=C timeout "${KESIF_SPOT_TIMEOUT:-180}" journalctl --disk-usage 2>/dev/null) || return 1
    [[ -n $out ]] || return 1
    printf '%s\n' "$out" | LC_ALL=C awk '
        function to_bytes(s,   num, unit, mult) {
            num = s
            if (num !~ /\./) gsub(/,/, ".", num)
            sub(/[^0-9.].*$/, "", num)
            if (num == "") return -1
            unit = s
            sub(/^[0-9.,]+/, "", unit)
            unit = toupper(unit)
            sub(/I?B$/, "", unit)
            if (unit == "" || unit == "B") mult = 1
            else if (unit == "K") mult = 1000
            else if (unit == "M") mult = 1000000
            else if (unit == "G") mult = 1000000000
            else if (unit == "T") mult = 1000000000000
            else return -1
            return num * mult
        }
        {
            for (i = 1; i <= NF; i++) {
                if ($i ~ /^[0-9]/) {
                    b = to_bytes($i)
                    if (b >= 0) { printf "%.0f\n", b; exit }
                }
            }
        }'
}

# Öncelik: journalctl --disk-usage (systemd günlüklerinin kendi ölçümü). Komut
# yoksa ya da çıktı ayrıştırılamazsa dizin boyutlarına düşülür.
measure_journal() {
    local bytes
    bytes=$(journal_disk_usage_bytes) && [[ $bytes =~ ^[0-9]+$ ]] \
        && { printf '%s\n' "$bytes"; return 0; }
    size_of_paths /var/log/journal /run/log/journal
}

# stdin'den gelen yollar içinde başka bir yolun altında kalanları atar.
drop_nested_paths() {
    LC_ALL=C sort -u | LC_ALL=C awk '
        { all[NR] = $0 }
        END {
            for (i = 1; i <= NR; i++) {
                keep = 1
                for (j = 1; j <= NR; j++) {
                    if (i != j && index(all[i], all[j] "/") == 1) { keep = 0; break }
                }
                if (keep) print all[i]
            }
        }'
}

# stdin'den gelen yolların toplam boyutu (bayt); hiçbiri okunamazsa çıktı boştur.
sum_paths_from_stdin() {
    local path total=0 seen=0 bytes
    while IFS= read -r path; do
        [[ -e $path ]] || continue
        bytes=$(du_bytes "$path") || true
        if [[ $bytes =~ ^[0-9]+$ ]]; then
            total=$((total + bytes))
            seen=1
        fi
    done
    if (( seen == 0 )); then
        return 0
    fi
    echo "$total"
}

# "systemd-tmpfiles --clean --dry-run" gerçekten silinecekleri listeler
# ("Would remove /yol", systemd >= 256). Komut çalışmazsa 1 döner.
# Çalışıp da liste boşsa 0 döner: silinecek dosya yok demektir.
tmpfiles_dry_run_paths() {
    local out
    command -v systemd-tmpfiles >/dev/null 2>&1 || return 1
    if ! out=$(systemd-tmpfiles --clean --dry-run 2>/dev/null); then
        return 1
    fi
    printf '%s\n' "$out" | LC_ALL=C awk '
        /^(Would remove|Removing) / {
            path = $0
            sub(/^(Would remove|Removing) /, "", path)
            sub(/[[:space:]]+$/, "", path)
            if (path ~ /^\".*\"$/) path = substr(path, 2, length(path) - 2)
            if (path ~ /^\//) print path
        }'
}

# Yedek ölçüm: yapılandırmada yaş alanı tanımlı tüm hedeflerin toplam boyutu.
tmpfiles_paths() {
    command -v systemd-tmpfiles >/dev/null 2>&1 || return 0
    systemd-tmpfiles --cat-config 2>/dev/null | LC_ALL=C awk '
        /^[[:space:]]*#/ { next }
        NF < 2 { next }
        # Yaş temizliği yapan tipler (x/X korur, z/Z etiketler; onlar atlanır)
        $1 !~ /^[dDevqQrR]$/ { next }
        $6 == "" || $6 == "-" { next }
        {
            path = $2
            if (path ~ /\*/) next
            gsub(/%t/, "/run", path)
            gsub(/%T/, "/var/tmp", path)
            gsub(/%C/, "/var/cache", path)
            gsub(/%S/, "/var/lib", path)
            gsub(/%L/, "/var/log", path)
            gsub(/%V/, "/var", path)
            gsub(/%E/, "/etc", path)
            if (path !~ /^\// || path ~ /%/) next
            print path
        }
    ' | drop_nested_paths
}

# Öncelik: --clean --dry-run'ın listelediği gerçekten silinecek dosyalar.
# Komut kullanılamıyorsa yaş hedeflerinin du toplamına düşülür.
measure_tmpfiles() {
    local paths total note path
    if paths=$(tmpfiles_dry_run_paths); then
        if [[ -z $paths ]]; then
            printf '0\t%s\n' "systemd-tmpfiles --clean --dry-run: silinecek dosya yok"
            return 0
        fi
        total=$(printf '%s\n' "$paths" | drop_nested_paths | sum_paths_from_stdin)
        printf '%s\t%s\n' "${total:-0}" \
            "systemd-tmpfiles --clean --dry-run listesindeki silinecek dosyalar"
        return 0
    fi

    note="tmpfiles yaş hedeflerinin du toplamı (dry-run çalıştırılamadı)"
    local -a dirs=()
    while IFS= read -r path; do
        if [[ -d $path ]]; then
            dirs+=("$path")
        fi
    done < <(tmpfiles_paths)

    if (( ${#dirs[@]} == 0 )); then
        # Yapılandırma okunamadıysa bilinen geçici dizinlere düş.
        printf '%s\t%s\n' "$(size_of_paths /tmp /var/tmp)" "$note"
        return 0
    fi
    printf '%s\t%s\n' "$(size_of_paths "${dirs[@]}")" "$note"
}

# npm önbellek dizinini npm CLI'sını çalıştırmadan bulur: npm her çağrısında önbelleğe
# kendi günlüğünü yazdığı için "npm config get cache" ölçümü birkaç KB kaydırıyordu.
npm_cache_dir() {
    local dir=${npm_config_cache:-} rc
    if [[ -z $dir ]]; then
        for rc in "$HOME/.npmrc" /etc/npmrc; do
            [[ -f $rc ]] || continue
            dir=$(sed -n 's/^[[:space:]]*cache[[:space:]]*=[[:space:]]*//p' "$rc" 2>/dev/null | tail -n 1 | sed 's/[[:space:]]*$//') || dir=""
            if [[ -n $dir ]]; then
                break
            fi
        done
    fi
    dir=${dir:-$HOME/.npm}
    dir=${dir%\"}; dir=${dir#\"}
    dir=${dir%\'}; dir=${dir#\'}
    dir=${dir/#\\~/$HOME}
    printf '%s\n' "$dir"
}

# "npm cache clean --force" indirme önbelleğini (_cacache) boşaltır; ölçüm de onu hedefler.
measure_npm() {
    local dir
    dir=$(npm_cache_dir)
    if [[ -z $dir || ! -d $dir ]]; then
        return 1
    fi
    if [[ -d $dir/_cacache ]]; then
        size_of_paths "$dir/_cacache"
    else
        size_of_paths "$dir"
    fi
}

# XDG önbellek kökünü doğrular: HOME yoksa ya da kök göreliyse 1 döner.
xdg_cache_base() {
    local base=${XDG_CACHE_HOME:-${HOME:-}/.cache}
    if [[ -z ${HOME:-} || $base != /* ]]; then
        return 1
    fi
    printf '%s' "$base"
}

# Verilen dizin-listesi fonksiyonunun var olan dizinlerini ölçer; hiçbiri
# yoksa 0 yazar (önbellek adımlarının ortak ölçüm gövdesi).
measure_dir_list() {
    local list_func=$1 dirs=() dir
    while IFS= read -r dir; do
        if [[ -d $dir ]]; then
            dirs+=("$dir")
        fi
    done < <("$list_func")

    if (( ${#dirs[@]} == 0 )); then
        echo 0
        return 0
    fi
    size_of_paths "${dirs[@]}"
}

# Python paket önbellekleri (pip, uv). Yalnızca indirme önbellekleri; kurulu paketler
# ve sanal ortamlar (.venv) kapsam dışıdır.
python_cache_dirs() {
    local base
    base=$(xdg_cache_base) || return 1
    printf '%s\n' "$base/pip" "$base/uv"
}

measure_python_cache() {
    measure_dir_list python_cache_dirs
}

do_python_cache() {
    local status=0 dir
    while IFS= read -r dir; do
        if [[ -d $dir ]]; then
            if ! rm -rf -- "$dir"; then
                status=1
            fi
        fi
    done < <(python_cache_dirs)
    return $status
}

# Yeniden oluşan kullanıcı önbellekleri: küçük resimler, yazı tipi önbelleği,
# Mesa gölgelendiricileri ve Go derleme önbelleği. İçerikleri kendiliğinden
# yeniden üretilir; parola, oturum ya da ayar barındırmazlar. Uygulama durum
# dizinleri (~/.config, ~/.local/share) bu adımın kapsamı dışındadır.
regenerable_cache_dirs() {
    local base
    base=$(xdg_cache_base) || return 1
    printf '%s\n' "$base/thumbnails" "$base/fontconfig" "$base/mesa_shader_cache" "$base/go-build"
}

measure_cache() {
    measure_dir_list regenerable_cache_dirs
}

do_cache() {
    local status=0 dir
    while IFS= read -r dir; do
        if [[ -d $dir ]]; then
            if ! rm -rf -- "$dir"; then
                status=1
            fi
        fi
    done < <(regenerable_cache_dirs)
    return $status
}

# Tarayıcı önbellekleri: Firefox cache2/startupCache (profil başına) ve
# Chromium ailesinin (Chromium, Chrome, Brave, Edge, Vivaldi) Cache/Code Cache
# dizinleri. Parolalar, çerezler, geçmiş ve oturumlar profil/ayar dizinlerinde
# tutulur; bu adım yalnızca önbellek dizinlerine dokunur.
# browser_cache_dirs [üretici]: önbellek dizinlerini listeler. Üretici
# verilirse (firefox ya da Chromium ailesinden biri) yalnızca onunkiler;
# verilmezse tümü. Keşif ölçümü üretici başına hassas ölçüm için bunu kullanır.
browser_cache_dirs() {
    local base d vendor
    base=$(xdg_cache_base) || return 1
    if [[ -z ${1:-} || $1 == firefox ]]; then
        for d in "$base"/mozilla/firefox/*/cache2 "$base"/mozilla/firefox/*/startupCache; do
            if [[ -d $d ]]; then
                printf '%s\n' "$d"
            fi
        done
    fi
    local -a vendors=()
    if [[ -n ${1:-} && $1 != firefox ]]; then
        vendors=("$1")
    else
        vendors=(chromium google-chrome BraveSoftware/Brave-Browser microsoft-edge vivaldi)
    fi
    for vendor in "${vendors[@]}"; do
        for d in "$base/$vendor"/*/Cache "$base/$vendor"/*/"Code Cache" \
                 "$base/$vendor/ShaderCache" "$base/$vendor/GrShaderCache"; do
            if [[ -d $d ]]; then
                printf '%s\n' "$d"
            fi
        done
    done
}

measure_browsercache() {
    measure_dir_list browser_cache_dirs
}

do_browsercache() {
    local status=0 dir
    while IFS= read -r dir; do
        if [[ -d $dir ]]; then
            if ! rm -rf -- "$dir"; then
                status=1
            fi
        fi
    done < <(browser_cache_dirs)
    return $status
}

# Python derleme artıkları: __pycache__ dizinleri. .py kaynaklarına dokunulmaz.
pycache_paths() {
    if [[ -z ${HOME:-} || ! -d $HOME ]]; then
        return 0
    fi
    # -print0: üst dizin adında satır sonu varsa satır tabanlı liste, yolu
    # böler; ilk parça HOME altında kaldığından yanlış dizin silinirdi.
    find "$HOME" -xdev -maxdepth 6 -type d -name __pycache__ -prune -print0 2>/dev/null
}

measure_pycache() {
    local path total=0 bytes seen=0
    # find -prune iç içe sonuç üretmez; okunamayan alt dizinde sonuç boş
    # kalır ve "__pycache__ yok" sayılır.
    while IFS= read -r -d '' path; do
        bytes=$(du_bytes "$path") || bytes=""
        if [[ $bytes =~ ^[0-9]+$ ]]; then
            total=$((total + bytes))
            seen=1
        fi
    done < <(pycache_paths)
    if (( seen == 0 )); then
        echo 0
        return 0
    fi
    echo "$total"
}

do_pycache() {
    local status=0 path
    if [[ -z ${HOME:-} ]]; then
        return 1
    fi
    while IFS= read -r -d '' path; do
        # find yalnızca */__pycache__ üretir; son bileşen denetimi, yol
        # yine de bölünmüşse yanlış dizinin silinmesini engeller.
        if [[ -n $path && $path == "$HOME"/* && $path == */__pycache__ ]]; then
            if ! rm -rf -- "$path"; then
                status=1
            fi
        fi
    done < <(pycache_paths)
    return $status
}

# --- Ev dizini taraması ---------------------------------------------------
# Yinelenen ve büyük dosya adımları tek taramayı paylaşır: ~ altında, gizli
# dizinler, .git, node_modules, __pycache__ ve sanal ortamlar hariç, en fazla
# 5 dizin derinliği, en fazla 60 s. Çıktı: "boyut<TAB>değişiklik<TAB>yol".
# Dönüş: 0 başarılı, 2 zaman aşımı, 3 find hatası (kısmi çıktı basılır),
# 4 dosya sınırı (SCAN_MAX_FILES; kısmi çıktı basılır). Sekme/satır sonu
# içeren adlar (NF != 3) elenir.
SCAN_TIMEOUT=${SCAN_TIMEOUT:-60}
SCAN_DEPTH=${SCAN_DEPTH:-5}
# Tarama çıktısı üst sınırı: find çıktısı bellekte toplandığından devasa
# HOME'larda sınırsız çıktı OOM'a gidebilir. Sınır aşılırsa tarama kısmi
# sayılır (rc=4) ve dup/big eksik sonuçlarla çalışmaz.
SCAN_MAX_FILES=${SCAN_MAX_FILES:-200000}
# Eşikler ortam değişkeniyle ayarlanabilir; varsayılanlar değişmedi.
MIN_FILE_BYTES=${MIN_FILE_BYTES:-10485760}
BIG_LIST_LIMIT=${BIG_LIST_LIMIT:-15}
# --envanter takibi silme adaylarından ayrıdır: gizli/korunan yollar da
# ÖLÇÜLÜR (silinmezler) ve eşik düşüktür; yoksa alanın çoğu görünmez kalır.
ENVANTER_MIN_BYTES=${ENVANTER_MIN_BYTES:-1048576}
ENVANTER_LIMIT=${ENVANTER_LIMIT:-20}
# Saklanacak en fazla geçmiş envanter görüntüsü (0 = arşivleme kapalı).
ENVANTER_HISTORY=${ENVANTER_HISTORY:-30}
# Büyüme uyarı eşiği (bayt); 0 = kapalı. Aşılınca rapor DİKKAT satırı basar.
ENVANTER_ALERT_BYTES=${ENVANTER_ALERT_BYTES:-0}
ENVANTER_BILDIRIM=${ENVANTER_BILDIRIM:-1}
LOG_MAX_BYTES=${LOG_MAX_BYTES:-1048576}
# Aracın kendi kalıcı kayıtlarının toplam üst sınırı ve tarihsel kayıt yaşı.
# 0 = ilgili sınır kapalı. Çöp kutusu içeriği ve güncel/bekleyen kayıtlar
# bu budamaya girmez; yalnızca tarihsel kayıtlar ve artık geçici dosyalar.
DURUM_MAX_BYTES=${DURUM_MAX_BYTES:-52428800}
DURUM_MAX_AGE_DAYS=${DURUM_MAX_AGE_DAYS:-90}
# Birebir aynı dosya gruplamasında özet için okunan örnek boyutu (dosyanın başı ve
# sonu). Küçük değer daha az okuma ama daha çok aday demek; silme yine cmp ile
# birebir doğrulandığı için bu değer yalnızca maliyeti etkiler. Sabit tutulur;
# ayarlanabilir bir eşik değildir (normal çalıştırmada tarama eşiği 10 MB olduğundan
# buradaki dal pratikte yalnızca düşük eşikle test edilir).
SAMPLE_BYTES=65536

# --- Ayar doğrulaması -------------------------------------------------------
# Değerler ortam değişkeninden ya da yapılandırma dosyasından gelebilir. Sayısal
# olmayan bir değer sessizce tehlikeli davranışa dönüşürdü: MIN_FILE_BYTES=abc
# awk karşılaştırmasında 0 sayılıp TÜM dosyaları listeler, SCAN_TIMEOUT=abc ise
# timeout'u hata verdirip taramayı "başarısız" gösterirdi. Aralık yalnızca
# anlamlı olduğu ayarlarda verilir; bayt eşiklerinde alt sınır zaten 0'dır.
require_int_setting() {
    local name=$1 value=$2 min=${3:-} max=${4:-} number
    if [[ ! $value =~ ^[0-9]{1,15}$ ]]; then
        printf '%s tam sayı olmalı (şu an: "%s").\n' "$name" "$value" >&2
        return 1
    fi
    [[ -n $min ]] || return 0
    number=$((10#$value))
    if (( number < min )) || { [[ -n $max ]] && (( number > max )); }; then
        if [[ -n $max ]]; then
            printf '%s %s ile %s arasında olmalı (şu an: %s).\n' "$name" "$min" "$max" "$value" >&2
        else
            printf '%s en az %s olmalı (şu an: %s).\n' "$name" "$min" "$value" >&2
        fi
        return 1
    fi
}

TRASH_RETENTION_DAYS=${TRASH_RETENTION_DAYS:-30}
TRASH_MAX_BYTES=${TRASH_MAX_BYTES:-0}
TRASH_MAX_SESSIONS=${TRASH_MAX_SESSIONS:-0}
SETTINGS_OK=1
require_int_setting TRASH_RETENTION_DAYS "$TRASH_RETENTION_DAYS" 1 3650 || SETTINGS_OK=0
require_int_setting TRASH_MAX_BYTES "$TRASH_MAX_BYTES" 0 || SETTINGS_OK=0
require_int_setting TRASH_MAX_SESSIONS "$TRASH_MAX_SESSIONS" 0 100000 || SETTINGS_OK=0
require_int_setting MIN_FILE_BYTES "$MIN_FILE_BYTES" || SETTINGS_OK=0
require_int_setting BIG_LIST_LIMIT "$BIG_LIST_LIMIT" 1 100000 || SETTINGS_OK=0
require_int_setting LOG_MAX_BYTES "$LOG_MAX_BYTES" || SETTINGS_OK=0
require_int_setting DURUM_MAX_BYTES "$DURUM_MAX_BYTES" 0 || SETTINGS_OK=0
require_int_setting DURUM_MAX_AGE_DAYS "$DURUM_MAX_AGE_DAYS" 0 3650 || SETTINGS_OK=0
require_int_setting SCAN_DEPTH "$SCAN_DEPTH" 0 64 || SETTINGS_OK=0
require_int_setting SCAN_TIMEOUT "$SCAN_TIMEOUT" 1 86400 || SETTINGS_OK=0
require_int_setting SCAN_MAX_FILES "$SCAN_MAX_FILES" 1 100000000 || SETTINGS_OK=0
require_int_setting ENVANTER_MIN_BYTES "$ENVANTER_MIN_BYTES" || SETTINGS_OK=0
require_int_setting ENVANTER_LIMIT "$ENVANTER_LIMIT" 1 10000 || SETTINGS_OK=0
require_int_setting ENVANTER_HISTORY "$ENVANTER_HISTORY" 0 365 || SETTINGS_OK=0
require_int_setting ENVANTER_ALERT_BYTES "$ENVANTER_ALERT_BYTES" || SETTINGS_OK=0
require_int_setting ENVANTER_BILDIRIM "$ENVANTER_BILDIRIM" 0 1 || SETTINGS_OK=0
# Keşif ayarları burada tanımlanır ki sayısal doğrulama diğer ayarlarla aynı
# kapıdan geçsin: yapılandırma/ortamdan gelen geçersiz değer (örn.
# KESIF_SPOT_TIMEOUT=abc) timeout'a çöp geçirip taramayı düşürmeden önce
# yakalanır. KESIF_SPOTS listesi bu bloktan sonra, kendi bölümünde kalır.
KESIF_EXTRA_MIN_BYTES=${KESIF_EXTRA_MIN_BYTES:-200000000}
KESIF_EXTRA_LIMIT=${KESIF_EXTRA_LIMIT:-5}
KESIF_EXTRA_TIMEOUT=${KESIF_EXTRA_TIMEOUT:-120}
KESIF_SPOT_TIMEOUT=${KESIF_SPOT_TIMEOUT:-180}
KESIF_ZAMANLA=${KESIF_ZAMANLA:-0}
KESIF_ALERT_BYTES=${KESIF_ALERT_BYTES:-2147483648}
KESIF_ALERT_PCT=${KESIF_ALERT_PCT:-50}
require_int_setting KESIF_EXTRA_MIN_BYTES "$KESIF_EXTRA_MIN_BYTES" || SETTINGS_OK=0
require_int_setting KESIF_EXTRA_LIMIT "$KESIF_EXTRA_LIMIT" 1 100 || SETTINGS_OK=0
require_int_setting KESIF_EXTRA_TIMEOUT "$KESIF_EXTRA_TIMEOUT" 1 86400 || SETTINGS_OK=0
require_int_setting KESIF_SPOT_TIMEOUT "$KESIF_SPOT_TIMEOUT" 1 86400 || SETTINGS_OK=0
require_int_setting KESIF_ZAMANLA "$KESIF_ZAMANLA" 0 1 || SETTINGS_OK=0
require_int_setting KESIF_ALERT_BYTES "$KESIF_ALERT_BYTES" || SETTINGS_OK=0
require_int_setting KESIF_ALERT_PCT "$KESIF_ALERT_PCT" 0 100 || SETTINGS_OK=0
if (( SETTINGS_OK == 0 )); then
    echo "Ayar hatası: yukarıdaki değerleri düzeltip tekrar dene (kaynak: ortam değişkeni ya da $CONFIG_FILE)." >&2
    exit 1
fi

# --- Durum bütçesi -----------------------------------------------------------
# Kalıcı kayıtlar (çöp kutusu içeriği hariç) toplamı: betik durumu + arayüz
# durumu. Güncel envanter/keşif görüntüleri, bekleyen plan ve günlük korunur;
# budama yalnızca tarihsel arşivleri, Docker imaj kayıtlarını, eski günlüğü,
# karar geçmişini ve artık geçici dosyaları hedefler. Yazma çalıştırmalarında
# (temizlik, zamanlanan keşif/envanter) otomatik; --dogrula salt okunur kalır.
STATE_PRUNED_BYTES=0
STATE_PRUNED_FILES=0

state_usage_bytes() {
    local kok="${XDG_STATE_HOME:-$HOME/.local/state}" toplam=0 boyut dosya
    local cop_kok="$kok/guvenli-temizlik/cop-kutusu"
    [[ -n ${HOME:-} ]] || { printf '0'; return 0; }
    if [[ -d $kok/guvenli-temizlik ]]; then
        while IFS= read -r -d '' dosya; do
            case $dosya in
                "$cop_kok" | "$cop_kok"/*) continue ;;
            esac
            boyut=$(stat -c %s -- "$dosya" 2>/dev/null) || boyut=0
            [[ $boyut =~ ^[0-9]+$ ]] && toplam=$((toplam + boyut))
        done < <(find "$kok/guvenli-temizlik" -type f -print0 2>/dev/null)
    fi
    if [[ -d $kok/guvenli-temizlik-ui ]]; then
        while IFS= read -r -d '' dosya; do
            boyut=$(stat -c %s -- "$dosya" 2>/dev/null) || boyut=0
            [[ $boyut =~ ^[0-9]+$ ]] && toplam=$((toplam + boyut))
        done < <(find "$kok/guvenli-temizlik-ui" -type f -print0 2>/dev/null)
    fi
    printf '%s' "$toplam"
}

state_prune_temps() {
    local kok="${XDG_STATE_HOME:-$HOME/.local/state}" simdi=$1 kesim dizin dosya mtime boyut
    local -a dizinler=("$kok/guvenli-temizlik" "$kok/guvenli-temizlik/arsiv" "$kok/guvenli-temizlik-ui")
    kesim=$((simdi - 86400))
    for dizin in "${dizinler[@]}"; do
        [[ -d $dizin ]] || continue
        while IFS= read -r -d '' dosya; do
            mtime=$(stat -c %Y -- "$dosya" 2>/dev/null) || continue
            [[ $mtime =~ ^[0-9]+$ ]] || continue
            (( mtime < kesim )) || continue
            boyut=$(stat -c %s -- "$dosya" 2>/dev/null) || boyut=0
            [[ $boyut =~ ^[0-9]+$ ]] || boyut=0
            if rm -f -- "$dosya" 2>/dev/null; then
                STATE_PRUNED_BYTES=$((STATE_PRUNED_BYTES + boyut))
                STATE_PRUNED_FILES=$((STATE_PRUNED_FILES + 1))
            fi
        done < <(find "$dizin" -maxdepth 1 -type f \( -name '*.tmp' -o -name '*.tmp.*' -o -name '.arsiv-tmp-*' -o -name 'plan-yeni.tsv' \) -print0 2>/dev/null)
    done
}

state_prune_candidates() {
    local dizin=$1 kalip=$2 korunacak_en_yeni=$3 simdi=$4
    [[ -d $dizin ]] || return 0
    local -a dosyalar=()
    local dosya mtime boyut kesim idx kalan
    local kayit
    while IFS= read -r -d '' kayit; do
        dosya=${kayit#*$'\t'}
        [[ -n $dosya ]] && dosyalar+=("$dosya")
    done < <(find "$dizin" -maxdepth 1 -type f -name "$kalip" -printf '%T@\t%p\0' 2>/dev/null | LC_ALL=C sort -z -n)
    kalan=${#dosyalar[@]}
    (( kalan > 0 )) || return 0
    if (( DURUM_MAX_AGE_DAYS > 0 )); then
        kesim=$((simdi - DURUM_MAX_AGE_DAYS * 86400))
        for ((idx = 0; idx < ${#dosyalar[@]}; idx++)); do
            dosya=${dosyalar[idx]}
            [[ -f $dosya ]] || continue
            mtime=$(stat -c %Y -- "$dosya" 2>/dev/null) || continue
            [[ $mtime =~ ^[0-9]+$ ]] || continue
            (( mtime < kesim )) || continue
            boyut=$(stat -c %s -- "$dosya" 2>/dev/null) || boyut=0
            [[ $boyut =~ ^[0-9]+$ ]] || boyut=0
            if rm -f -- "$dosya" 2>/dev/null; then
                STATE_PRUNED_BYTES=$((STATE_PRUNED_BYTES + boyut))
                STATE_PRUNED_FILES=$((STATE_PRUNED_FILES + 1))
                dosyalar[idx]=""
                kalan=$((kalan - 1))
            fi
        done
    fi
    if (( DURUM_MAX_BYTES > 0 )); then
        for ((idx = 0; idx < ${#dosyalar[@]}; idx++)); do
            (( kalan > korunacak_en_yeni )) || break
            dosya=${dosyalar[idx]}
            [[ -n $dosya && -f $dosya ]] || continue
            (( $(state_usage_bytes) > DURUM_MAX_BYTES )) || break
            boyut=$(stat -c %s -- "$dosya" 2>/dev/null) || boyut=0
            [[ $boyut =~ ^[0-9]+$ ]] || boyut=0
            if rm -f -- "$dosya" 2>/dev/null; then
                STATE_PRUNED_BYTES=$((STATE_PRUNED_BYTES + boyut))
                STATE_PRUNED_FILES=$((STATE_PRUNED_FILES + 1))
                kalan=$((kalan - 1))
            fi
        done
    fi
}

# Karar dosyası budaması da aynı kilit altında yapılır: budama anlık
# görüntüsü alınırken arayüzün eklediği karar yitmez. Grup yönlendirmesi
# bu kabukta çalışır; STATE_PRUNED_* sayaçları çağırana aynen döner.
state_prune_decisions() {
    if command -v flock >/dev/null 2>&1 && [[ -f $DECISIONS_FILE ]]; then
        { flock -x 8 || true; _state_prune_decisions "$@"; } 8>>"$DECISIONS_FILE.lock"
    else
        _state_prune_decisions "$@"
    fi
}

_state_prune_decisions() {
    local simdi=$1 kesim kesim_metin gecici eski boyut _karar_limit
    [[ -f $DECISIONS_FILE ]] || return 0
    if (( DURUM_MAX_AGE_DAYS > 0 )); then
        kesim=$((simdi - DURUM_MAX_AGE_DAYS * 86400))
        kesim_metin=$(date -d "@$kesim" '+%Y-%m-%d %H:%M:%S' 2>/dev/null) || kesim_metin=""
        if [[ -n $kesim_metin ]]; then
            gecici=$(mktemp "${DECISIONS_FILE%/*}/.kararlar-tmp-XXXXXX" 2>/dev/null) || gecici=""
            if [[ -n $gecici ]]; then
                eski=$(stat -c %s -- "$DECISIONS_FILE" 2>/dev/null) || eski=0
                if LC_ALL=C awk -F '\t' -v kesim="$kesim_metin" '$1 >= kesim' "$DECISIONS_FILE" >"$gecici" 2>/dev/null; then
                    boyut=$(stat -c %s -- "$gecici" 2>/dev/null) || boyut=0
                    [[ $eski =~ ^[0-9]+$ && $boyut =~ ^[0-9]+$ ]] || boyut=$eski
                    if (( boyut < eski )) && mv -f -- "$gecici" "$DECISIONS_FILE" 2>/dev/null; then
                        STATE_PRUNED_BYTES=$((STATE_PRUNED_BYTES + eski - boyut))
                        STATE_PRUNED_FILES=$((STATE_PRUNED_FILES + 1))
                    else
                        rm -f -- "$gecici" 2>/dev/null || true
                    fi
                else
                    rm -f -- "$gecici" 2>/dev/null || true
                fi
            fi
        fi
    fi
    _karar_limit=0
    if (( DURUM_MAX_BYTES > 0 )) && (( $(state_usage_bytes) > DURUM_MAX_BYTES )); then
        _karar_limit=65536
    fi
    if (( LOG_MAX_BYTES > 0 )); then
        eski=$(stat -c %s -- "$DECISIONS_FILE" 2>/dev/null) || eski=0
        [[ $eski =~ ^[0-9]+$ ]] || eski=0
        if (( eski > LOG_MAX_BYTES )); then
            # LOG_MAX_BYTES üst sınırı: tek dosya büyümesini de genel bütçe gibi buda.
            if (( _karar_limit == 0 || LOG_MAX_BYTES < _karar_limit )); then
                _karar_limit=$LOG_MAX_BYTES
            fi
        fi
    fi
    if (( _karar_limit > 0 )); then
        eski=$(stat -c %s -- "$DECISIONS_FILE" 2>/dev/null) || eski=0
        if [[ $eski =~ ^[0-9]+$ ]] && (( eski > _karar_limit )); then
            gecici=$(mktemp "${DECISIONS_FILE%/*}/.kararlar-tmp-XXXXXX" 2>/dev/null) || gecici=""
            if [[ -n $gecici ]] && tail -n 200 -- "$DECISIONS_FILE" >"$gecici" 2>/dev/null; then
                boyut=$(stat -c %s -- "$gecici" 2>/dev/null) || boyut=0
                if [[ $boyut =~ ^[0-9]+$ ]] && (( boyut < eski )) && mv -f -- "$gecici" "$DECISIONS_FILE" 2>/dev/null; then
                    STATE_PRUNED_BYTES=$((STATE_PRUNED_BYTES + eski - boyut))
                    STATE_PRUNED_FILES=$((STATE_PRUNED_FILES + 1))
                else
                    rm -f -- "$gecici" 2>/dev/null || true
                fi
            else
                [[ -n $gecici ]] && rm -f -- "$gecici" 2>/dev/null || true
            fi
        fi
    fi
}

prune_state_budget() {
    local kok="${XDG_STATE_HOME:-$HOME/.local/state}" simdi
    STATE_PRUNED_BYTES=0
    STATE_PRUNED_FILES=0
    [[ -n ${HOME:-} ]] || return 0
    simdi=$(date +%s)
    state_prune_temps "$simdi"
    # Tarihsel kayıtlar (üst sınır/yaş): envanter arşivi, docker imaj kayıtları,
    # döndürülmüş günlük, işlem günlükleri (plan/big/dup/çöp) ve karar geçmişi.
    # Güncel envanter/keşif görüntüleri, bekleyen plan ve çöp kutusu korunur.
    state_prune_candidates "$kok/guvenli-temizlik/arsiv" 'envanter-*.tsv' 1 "$simdi"
    state_prune_candidates "$kok/guvenli-temizlik" 'docker-imajlar-*.txt' 1 "$simdi"
    state_prune_candidates "$kok/guvenli-temizlik" 'temizlik.log.1' 0 "$simdi"
    state_prune_candidates "$kok/guvenli-temizlik" 'islem-gunlugu*.tsv' 1 "$simdi"
    state_prune_candidates "$kok/guvenli-temizlik-ui" '*.islem.tsv' 1 "$simdi"
    state_prune_decisions "$simdi"
}

report_state_prune() {
    if (( STATE_PRUNED_BYTES > 0 )); then
        printf 'Durum bütçesi budaması: %s açıldı (%s kayıt/dosya).\n' \
            "$(human_bytes "$STATE_PRUNED_BYTES")" "$STATE_PRUNED_FILES"
    fi
}

# Ortam doktoru (--dogrula bölümü): bağımlılıklar, zamanlayıcı/birim senkronu,
# kilit/plan artığı, config yinelenen anahtar ve durum/log dizini-dosyası
# sağlık sinyallerini yerel/çevrimdışı raporlar. Bilgi amaçlı; hiçbiri çıkış
# kodunu değiştirmez (asıl doğrulama ayar denetimidir, hatada zaten çıkılmıştır).
trash_sessions_info() {
    local root=$1 now dir mtime age size
    [[ -d $root ]] || return 0
    now=$(date +%s)
    while IFS= read -r -d '' dir; do
        [[ -d $dir ]] || continue
        mtime=$(stat -c %Y -- "$dir" 2>/dev/null) || continue
        [[ $mtime =~ ^[0-9]+$ ]] || continue
        age=$(( (now - mtime) / 86400 ))
        (( age < 0 )) && age=0
        size=$(du_bytes "$dir") || size=0
        [[ $size =~ ^[0-9]+$ ]] || size=0
        printf '%s\t%s\t%s\t%s\n' "$dir" "$mtime" "$age" "$size"
    done < <(find "$root" -mindepth 1 -maxdepth 1 -type d -print0 2>/dev/null | LC_ALL=C sort -z)
}

validate_doctor() {
    echo "Ortam doktoru (uyarılar çıkış kodunu değiştirmez):"
    local yardimci kaynak durum_dizini birim birim_dosya kurulu_birim durum
    local aday ui_bin kurulu unit_src
    for yardimci in "$SAFE_DELETE_HELPER" "$SCRIPT_DIR/guvenli-temizlik-envanter.py"; do
        # Yardımcılar python3 ile çalıştırılır; okunabilirlik yeterlidir
        # (+x kaynak ağacında olmayabilir).
        if [[ -r $yardimci ]]; then
            echo "  [OK] Yardımcı: $yardimci"
        else
            echo "  [UYARI] Yardımcı yok ya da okunamıyor: $yardimci"
        fi
    done
    # Arayüz hem kaynak ağacında (yanında), hem ~/.local/bin kurulumunda, hem
    # de .deb düzeninde (lib/guvenli-temizlik/../../bin) bulunabilir.
    ui_bin=""
    for aday in "$SCRIPT_DIR/guvenli-temizlik-ui" \
        "$SCRIPT_DIR/../../bin/guvenli-temizlik-ui" \
        "$HOME/.local/bin/guvenli-temizlik-ui"; do
        if [[ -x $aday ]]; then
            ui_bin=$aday
            break
        fi
    done
    if [[ -z $ui_bin ]] && command -v guvenli-temizlik-ui >/dev/null 2>&1; then
        ui_bin=$(command -v guvenli-temizlik-ui)
    fi
    if [[ -n $ui_bin ]]; then
        echo "  [OK] Arayüz ikilisi bulundu: $ui_bin"
    else
        echo "  [UYARI] Arayüz ikilisi bulunamadı (wails build çıktısı ya da .deb kurulumu: /usr/bin/guvenli-temizlik-ui)"
    fi
    kaynak="$SCRIPT_DIR/guvenli-temizlik.sh"
    kurulu=""
    for aday in "$HOME/.local/bin/guvenli-temizlik" \
        "$SCRIPT_DIR/../../bin/guvenli-temizlik"; do
        if [[ -f $aday ]]; then
            kurulu=$aday
            break
        fi
    done
    if [[ -z $kurulu ]] && command -v guvenli-temizlik >/dev/null 2>&1; then
        kurulu=$(command -v guvenli-temizlik)
    fi
    # Göreli adaylardaki ../../ parçalarını rapor için sadeleştir.
    if [[ -n $kurulu ]]; then
        kurulu="$(cd -- "$(dirname -- "$kurulu")" && pwd -P)/${kurulu##*/}"
    fi
    if [[ -f $kaynak && -f $kurulu ]] && ! cmp -s "$kaynak" "$kurulu"; then
        echo "  [UYARI] Kurulu betik kaynaktan eski/farklı: $kurulu (güncelleyin: cp $kaynak $kurulu)"
    elif [[ -f $kurulu ]]; then
        echo "  [OK] Kurulu betik: $kurulu"
    else
        echo "  [UYARI] Kurulu betik yok (~/.local/bin/guvenli-temizlik ya da /usr/bin/guvenli-temizlik); zamanlayıcılar bunu çalıştırır"
    fi
    if [[ -f /etc/sudoers.d/guvenli-temizlik ]]; then
        # 0440 dosyayı normal kullanıcı okuyamaz; kapsamı sessizce "dar" gibi
        # raporlamak yanlış olur. Okunabiliyorsa sınıflandır, değilse denetimi
        # sudo -n -l ile denemeden BILGI ver.
        if [[ ! -r /etc/sudoers.d/guvenli-temizlik ]]; then
            echo "  [OK] Parolasız sudoers kuralı yüklü (kapsam okunamıyor — 0440): /etc/sudoers.d/guvenli-temizlik; kapsam denetimi: sudo -n -l | grep apt-get || sudo visudo -cf /etc/sudoers.d/guvenli-temizlik"
        elif LC_ALL=C grep -v '^#' /etc/sudoers.d/guvenli-temizlik 2>/dev/null | grep -q 'apt-get purge\|snap remove'; then
            echo "  [OK] Parolasız sudoers kuralı yüklü (geniş: paket/snap kaldırma dâhil): /etc/sudoers.d/guvenli-temizlik (dara çekmek için: scripts/sudoers-kur.sh kur apt-cache)"
        else
            echo "  [OK] Parolasız sudoers kuralı yüklü (dar varsayılan: ölçüm + haftalık temizlik): /etc/sudoers.d/guvenli-temizlik"
            echo "  [BILGI] Arayüzden paket/snap kaldırma kapalı (joker kural yok); açmak için: scripts/sudoers-kur.sh kur apt-snap-kaldirma"
        fi
    else
        echo "  [UYARI] Parolasız sudoers kuralı yok (haftalık apt/journal/tmpfiles ve paket kaldırma devre dışı); dar kurulum: scripts/sudoers-kur.sh kur apt-cache (paket kaldırma için: kur apt-snap-kaldirma)"
    fi
    if command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
        echo "  [OK] Parolasız sudo çalışıyor"
    else
        echo "  [UYARI] Parolasız sudo yok (sudo -n true başarısız)"
    fi
    echo "  Zamanlayıcılar:"
    if command -v systemctl >/dev/null 2>&1; then
        for birim in cop-kutusu envanter haftalik-temizlik kesif; do
            if systemctl --user is-active --quiet "guvenli-temizlik-$birim.timer" 2>/dev/null; then
                durum="aktif"
                echo "  [OK] guvenli-temizlik-$birim.timer: $durum"
            elif systemctl --user is-enabled --quiet "guvenli-temizlik-$birim.timer" 2>/dev/null; then
                echo "  [OK] guvenli-temizlik-$birim.timer: etkin (şu an aktif değil)"
            else
                echo "  [BILGI] guvenli-temizlik-$birim.timer: kurulu değil"
            fi
        done
    else
        echo "  [BILGI] systemctl yok; zamanlayıcı denetimi atlandı"
    fi
    # Birim kaynakları kaynak ağacında systemd/ altında, .deb düzeninde ise
    # /usr/lib/systemd/user altındadır (SCRIPT_DIR'den göreli: ../systemd/user).
    unit_src=""
    for aday in "$SCRIPT_DIR/systemd" "$SCRIPT_DIR/../systemd/user" "/usr/lib/systemd/user"; do
        if [[ -d $aday ]]; then
            unit_src=$aday
            break
        fi
    done
    if [[ -n $unit_src ]]; then
        for birim_dosya in "$unit_src"/guvenli-temizlik-*.service "$unit_src"/guvenli-temizlik-*.timer; do
            [[ -f $birim_dosya ]] || continue
            kurulu_birim="$HOME/.config/systemd/user/${birim_dosya##*/}"
            if [[ ! -f $kurulu_birim ]]; then
                echo "  [BILGI] Birim kurulu değil: ${birim_dosya##*/}"
            elif ! cmp -s "$birim_dosya" "$kurulu_birim"; then
                echo "  [UYARI] Birim güncel değil: ${birim_dosya##*/} (kopyalayıp daemon-reload yapın)"
            fi
        done
    fi
    durum_dizini="${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik"
    if [[ -e $durum_dizini && ! -r $durum_dizini ]]; then
        echo "  [UYARI] Durum dizini okunamıyor: $durum_dizini"
    elif [[ -e $durum_dizini && ! -w $durum_dizini ]]; then
        echo "  [UYARI] Durum dizini yazılamıyor: $durum_dizini"
    elif [[ ! -e $durum_dizini ]]; then
        echo "  [BILGI] Durum dizini henüz yok: $durum_dizini (ilk çalıştırmada oluşur)"
    else
        echo "  [OK] Durum dizini: $durum_dizini"
    fi
    local _log_yolu_erken="${LOG_FILE:-${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik/temizlik.log}"
    local _log_dir
    _log_dir=$(dirname -- "$_log_yolu_erken")
    if [[ $_log_dir != "$durum_dizini" ]]; then
        if [[ -e $_log_dir && ! -r $_log_dir ]]; then
            echo "  [UYARI] Log dizini okunamıyor: $_log_dir"
        elif [[ -e $_log_dir && ! -w $_log_dir ]]; then
            echo "  [UYARI] Log dizini yazılamıyor: $_log_dir"
        fi
    fi
    echo "  Bağımlılıklar:"
    local _dep
    for _dep in du find awk sha256sum python3 systemctl; do
        if command -v "$_dep" >/dev/null 2>&1; then
            echo "  [OK] Bağımlılık: $_dep"
        else
            case $_dep in
                python3) echo "  [UYARI] Bağımlılık eksik: $_dep (güvenli silme ve envanter çalışmaz)" ;;
                systemctl) echo "  [BILGI] Bağımlılık yok: $_dep (systemd olmayan ortamda zamanlayıcı denetimi atlanır)" ;;
                sha256sum) echo "  [UYARI] Bağımlılık eksik: $_dep (imza/doğrulama işleri etkilenebilir)" ;;
                *) echo "  [UYARI] Bağımlılık eksik: $_dep" ;;
            esac
        fi
    done
    if command -v notify-send >/dev/null 2>&1; then
        echo "  [OK] Bağımlılık: notify-send"
    else
        echo "  [BILGI] Bağımlılık yok (isteğe bağlı): notify-send (masaüstü bildirimleri atlanır)"
    fi
    # Yapılandırma: yinelenen anahtar
    if [[ -n ${CONFIG_FILE:-} && -r $CONFIG_FILE ]]; then
        local _dup
        _dup=$(LC_ALL=C awk -F= '/^[[:space:]]*#/ || /^[[:space:]]*$/ {next} {k=$1; gsub(/^[[:space:]]+|[[:space:]]+$/, "", k); if(k!="") c[k]++} END {for(k in c) if(c[k]>1) print k " (" c[k] ")"}' "$CONFIG_FILE" 2>/dev/null | LC_ALL=C sort | tr '\n' ' ' | sed 's/[[:space:]]*$//')
        if [[ -n $_dup ]]; then
            echo "  [UYARI] Yapılandırmada yinelenen anahtar: $_dup (son değer kullanılır; fazlalığı silin)"
        else
            echo "  [OK] Yapılandırma anahtarları: yinelenen yok"
        fi
        if [[ -n ${CONFIG_UNKNOWN_KEYS:-} ]]; then
            echo "  [UYARI] Yapılandırmada tanınmayan anahtarlar (okunmaz): $(config_unknown_note) — yazım hatası olabilir; bilinen anahtarlar için config-schema.tsv'ye bakın"
        else
            echo "  [OK] Yapılandırma anahtarları: tanınmayan yok"
        fi
    elif [[ -n ${CONFIG_FILE:-} && -e $CONFIG_FILE && ! -r $CONFIG_FILE ]]; then
        echo "  [UYARI] Yapılandırma dosyası okunamıyor: $CONFIG_FILE"
    fi
    # --- Durum dosyaları sağlık denetimi (salt okunur; boyutu/yaşı/bütünlüğü) ---
    echo "  Durum dosyaları:"
    # Şema sürümü bekçisi: desteklenenden yeni bir durum dosyası sessizce
    # yanlış okunmamalı; yazıcılar da yeni sürümü üzerine yazmamalı.
    local _sema_dosya _sema_deger
    if [[ -f $durum_dizini/envanter.tsv ]]; then
        _sema_deger=$(LC_ALL=C awk -F'\t' '$1 == "# schema" { print $2; exit }' "$durum_dizini/envanter.tsv" 2>/dev/null)
        if [[ $_sema_deger =~ ^[0-9]+$ ]] && (( 10#$_sema_deger > STATE_SCHEMA_VERSION )); then
            echo "  [UYARI] Envanter durumu şeması desteklenmiyor (sürüm $_sema_deger, desteklenen: $STATE_SCHEMA_VERSION): $durum_dizini/envanter.tsv — betiği güncelleyin; dosya korunuyor"
        elif [[ -z $_sema_deger ]]; then
            echo "  [BILGI] Envanter durumu eski biçimde (şema başlığı yok; sürüm 1 sayılır, sonraki yazımda başlık eklenir)"
        fi
    fi
    if [[ -f $durum_dizini/kesif-son.tsv ]]; then
        _sema_deger=$(LC_ALL=C awk 'NR == 1 && /^# guvenli-temizlik kesif-tsv v[0-9]+$/ { sub(/.* v/, ""); print; exit }' "$durum_dizini/kesif-son.tsv" 2>/dev/null)
        if [[ $_sema_deger =~ ^[0-9]+$ ]] && (( 10#$_sema_deger > STATE_SCHEMA_VERSION )); then
            echo "  [UYARI] Keşif görüntüsü şeması desteklenmiyor (sürüm $_sema_deger, desteklenen: $STATE_SCHEMA_VERSION): $durum_dizini/kesif-son.tsv — betiği güncelleyin; görüntü korunuyor"
        fi
    fi
    for _sema_dosya in "$durum_dizini"/*.json "${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik-ui"/*.json; do
        [[ -f $_sema_dosya ]] || continue
        _sema_deger=$(LC_ALL=C grep -o '"schema_version"[[:space:]]*:[[:space:]]*[0-9]\+' "$_sema_dosya" 2>/dev/null | head -n 1 | grep -o '[0-9]\+$' || true)
        if [[ $_sema_deger =~ ^[0-9]+$ ]] && (( 10#$_sema_deger > RAPOR_SCHEMA_VERSION )); then
            echo "  [UYARI] JSON durum şeması desteklenmiyor (sürüm $_sema_deger, desteklenen: $RAPOR_SCHEMA_VERSION): $_sema_dosya — betiği güncelleyin; dosya korunuyor"
        fi
    done
    local doc_dizin=$durum_dizini doc_dizin_ui doc_simdi doc_mtime doc_yas doc_boyut doc_sayi doc_toplam doc_kok doc_birim doc_hedef
    doc_simdi=$(date +%s)
    if [[ -d $doc_dizin && ! -r $doc_dizin ]]; then
        echo "  [UYARI] Durum dizini okunamıyor: $doc_dizin"
    fi
    # Temizlik günlüğü: döndürme eşiği aşılmış mı?
    local _log_yolu="${LOG_FILE:-$doc_dizin/temizlik.log}"
    if [[ -e $_log_yolu && ! -r $_log_yolu ]]; then
        echo "  [UYARI] Log dosyası okunamıyor: $_log_yolu"
    fi
    if [[ -f $_log_yolu ]]; then
        doc_boyut=$(stat -c %s -- "$_log_yolu" 2>/dev/null || echo 0)
        if [[ $doc_boyut =~ ^[0-9]+$ ]] && (( doc_boyut > LOG_MAX_BYTES )); then
            echo "  [UYARI] Günlük döndürme eşiğini aşıyor ($(human_bytes "$doc_boyut") > $(human_bytes "$LOG_MAX_BYTES")); sonraki çalıştırmada döndürülür"
        else
            echo "  [OK] Günlük: $(human_bytes "${doc_boyut:-0}")"
        fi
    else
        echo "  [BILGI] Günlük yok (henüz temizlik yapılmadı)"
    fi
    # Envanter durumu ve arşiv görüntüleri
    if [[ -f $doc_dizin/envanter.tsv ]]; then
        doc_boyut=$(stat -c %s -- "$doc_dizin/envanter.tsv" 2>/dev/null || echo 0)
        doc_mtime=$(stat -c %Y -- "$doc_dizin/envanter.tsv" 2>/dev/null || echo "$doc_simdi")
        doc_yas=$(( (doc_simdi - doc_mtime) / 86400 ))
        if (( doc_yas > 30 )); then
            echo "  [BILGI] Envanter durumu eski (${doc_yas} gün): $(human_bytes "${doc_boyut:-0}"), son ölçüm $(date -d "@$doc_mtime" '+%F' 2>/dev/null || echo '?')"
        else
            echo "  [OK] Envanter durumu: $(human_bytes "${doc_boyut:-0}"), son ölçüm $(date -d "@$doc_mtime" '+%F' 2>/dev/null || echo '?') (${doc_yas} gün önce)"
        fi
    else
        echo "  [BILGI] Envanter durumu yok (henüz envanter koşulmadı)"
    fi
    if [[ -d $doc_dizin/arsiv ]]; then
        doc_sayi=$(find "$doc_dizin/arsiv" -maxdepth 1 -type f -name 'envanter-*.tsv' 2>/dev/null | wc -l)
        doc_sayi=${doc_sayi//[[:space:]]/}
        if [[ $doc_sayi =~ ^[0-9]+$ ]] && (( ENVANTER_HISTORY > 0 && doc_sayi > ENVANTER_HISTORY )); then
            echo "  [UYARI] Envanter arşivi sınırın üstünde ($doc_sayi > $ENVANTER_HISTORY görüntü); budama sonraki envanterde çalışır"
        elif [[ $doc_sayi =~ ^[0-9]+$ ]] && (( doc_sayi > 0 )); then
            echo "  [OK] Envanter arşivi: $doc_sayi görüntü"
        fi
    fi
    # Keşif görüntüsü (Docker imaj envanteri ölçümleri dahil)
    if [[ -f $doc_dizin/kesif-son.tsv ]]; then
        doc_mtime=$(stat -c %Y -- "$doc_dizin/kesif-son.tsv" 2>/dev/null || echo "$doc_simdi")
        doc_yas=$(( (doc_simdi - doc_mtime) / 86400 ))
        if (( doc_yas > 30 )); then
            echo "  [BILGI] Keşif görüntüsü eski (${doc_yas} gün): Docker imaj envanteri de bu görüntüde"
        else
            echo "  [OK] Keşif görüntüsü güncel (${doc_yas} gün önce; Docker envanteri dahil)"
        fi
    else
        echo "  [BILGI] Keşif görüntüsü yok (henüz keşif koşulmadı)"
    fi
    # Plan artıkları (arayüz durumu)
    doc_dizin_ui="${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik-ui"
    if [[ -e $doc_dizin_ui/plan-yeni.tsv ]]; then
        echo "  [UYARI] Yarım plan oluşturma artığı var: $doc_dizin_ui/plan-yeni.tsv (arayüz açılışında temizlenir)"
    fi
    if [[ -f $doc_dizin_ui/plan.tsv ]]; then
        doc_sayi=$(grep -cE '^(big|dup)\t' "$doc_dizin_ui/plan.tsv" 2>/dev/null || echo 0)
        local _plan_home _plan_durum
        _plan_home=$(LC_ALL=C awk -F': ' '/^# home: /{print substr($0,9); exit}' "$doc_dizin_ui/plan.tsv" 2>/dev/null || true)
        _plan_durum=$(LC_ALL=C awk -F': ' '/^# durum: /{print substr($0,10); exit}' "$doc_dizin_ui/plan.tsv" 2>/dev/null || true)
        if [[ -n $_plan_home && $_plan_home != "$HOME" ]]; then
            echo "  [UYARI] Bekleyen plan başka HOME'a ait görünüyor: $_plan_home (şu anki HOME: $HOME) — $doc_dizin_ui/plan.tsv (yetimsiz/yanlış plan olabilir)"
        elif [[ -z $_plan_home ]]; then
            echo "  [BILGI] Bekleyen plan var ($doc_dizin_ui/plan.tsv, $doc_sayi satır, HOME başlığı yok — eski biçim); arayüzde Uygula ile sürer ya da Discard ile silinir"
        else
            echo "  [BILGI] Bekleyen plan var ($doc_dizin_ui/plan.tsv, $doc_sayi satır${_plan_durum:+, durum: $_plan_durum}); arayüzde Uygula ile sürer ya da Discard ile silinir"
        fi
        # Plana bağlı işlem günlüğü kopuk mu?
        local _plan_journal
        _plan_journal="$doc_dizin_ui/plan.tsv.islem.tsv"
        if [[ -f $_plan_journal ]]; then
            if LC_ALL=C grep -q '^# durum[[:space:]]\+suruyor$' "$_plan_journal" 2>/dev/null && ! LC_ALL=C grep -q '^# sonuc[[:space:]]' "$_plan_journal" 2>/dev/null; then
                echo "  [UYARI] Plan işlem günlüğü yarım kalmış (kesinti): $_plan_journal"
            else
                echo "  [BILGI] Plan işlem günlüğü: $_plan_journal"
            fi
            # Hash zinciri doğrulaması (Madde 15): günlük kurcalanmışsa zincir kırılır.
            local _zincir_sonuc
            if _zincir_sonuc=$(islem_gunlugu_zincir_dogrula "$_plan_journal" 2>/dev/null) && [[ $_zincir_sonuc == ok:* ]]; then
                echo "  [OK] Plan işlem günlüğü zinciri doğrulandı (${_zincir_sonuc#ok:} olay, hash zinciri sağlam): $_plan_journal"
            else
                echo "  [UYARI] Plan işlem günlüğü zinciri BOZUK (kurcalanmış ya da eksik yazılmış; ${_zincir_sonuc:-bilinmiyor}): $_plan_journal"
            fi
        fi
    elif [[ ! -e $doc_dizin_ui/plan-yeni.tsv ]]; then
        echo "  [OK] Plan artığı yok"
    fi
    # Yetimsiz plan işlem günlüğü (plan.tsv yokken kalan .islem.tsv)
    if [[ ! -f $doc_dizin_ui/plan.tsv && -f $doc_dizin_ui/plan.tsv.islem.tsv ]]; then
        echo "  [UYARI] Yetimsiz plan işlem günlüğü var (plan.tsv yok): $doc_dizin_ui/plan.tsv.islem.tsv"
    fi
    # Toplam durum bütçesi (çöp kutusu içeriği hariç; salt okunur ölçüm).
    doc_toplam=$(state_usage_bytes)
    if (( DURUM_MAX_BYTES == 0 )); then
        echo "  [OK] Durum bütçesi: $(human_bytes "$doc_toplam") (sınır kapalı; çöp kutusu hariç)"
    elif (( doc_toplam <= DURUM_MAX_BYTES )); then
        echo "  [OK] Durum bütçesi: $(human_bytes "$doc_toplam") / $(human_bytes "$DURUM_MAX_BYTES") (çöp kutusu hariç; tarihsel kayıt yaşı ${DURUM_MAX_AGE_DAYS} gün)"
    else
        echo "  [UYARI] Durum bütçesi aşılıyor: $(human_bytes "$doc_toplam") / $(human_bytes "$DURUM_MAX_BYTES") (çöp kutusu hariç); sonraki yazma çalıştırmasında tarihsel kayıtlar budanır (güncel kayıtlar ve bekleyen plan korunur)"
    fi
    # Durum tüketimi dökümü: top-5 en büyük durum dosyası (çöp hariç,
    # salt okunur). 'neyi budarsam yer açılır' sorusunu yanıtlarken bütçe
    # satırının altındaki tekrarlanmayan; [UYARI] eşik aşan tekiller için de
    # çıkar (üstündeyse Budama ipucu satırı var).
    local _buyuk_boyut _buyuk_dosya _buyuk_esik
    _buyuk_esik=${DURUM_MAX_BYTES:-52428800}
    [[ $_buyuk_esik =~ ^[0-9]+$ ]] || _buyuk_esik=52428800
    (( _buyuk_esik > 0 )) || _buyuk_esik=52428800
    if [[ -d $doc_dizin || -d $doc_dizin_ui ]]; then
        echo "  Durum tüketimi (en büyük 5 dosya; çöp hariç):"
        _top_satir=0
        while IFS=$'\t' read -r _boyut _dosya; do
            [[ -n ${_dosya:-} ]] || continue
            _top_satir=$((_top_satir + 1))
            printf '    %s  %s\n' "$(human_bytes "$_boyut")" "$_dosya"
        done < <({
            find "$doc_dizin" -path "${doc_kok:-$doc_dizin/cop-kutusu}" -prune -o -type f -printf '%s\t%p\n' 2>/dev/null \
                && find "$doc_dizin_ui" -type f -printf '%s\t%p\n' 2>/dev/null
        } | LC_ALL=C sort -nr -k1,1 | head -5)
        (( _top_satir == 0 )) && echo "    (durum dosyası yok)"
    fi
    # Aşırı büyümüş tekil durum dosyaları (bilgi amaçlı; yukarıdaki dökümden
    # bağımsız eşik denetimi).
    while IFS=$'\t' read -r _buyuk_boyut _buyuk_dosya; do
        [[ -n ${_buyuk_dosya:-} && $_buyuk_boyut =~ ^[0-9]+$ ]] || continue
        # Log dosyasının kendi eşiği/açıklaması ayrı raporlanır; burada yineleme.
        [[ -n ${LOG_FILE:-} && $_buyuk_dosya == "$LOG_FILE" ]] && continue
        echo "  [UYARI] Büyük durum dosyası: $(human_bytes "$_buyuk_boyut") $_buyuk_dosya"
    done < <(find "$doc_dizin" -path "${doc_kok:-$doc_dizin/cop-kutusu}" -prune -o -type f -size +"${_buyuk_esik}c" -printf '%s\t%p\n' 2>/dev/null | LC_ALL=C sort -nr | head -5)
    # Çöp kutusu meta verisi: boyut/sayı sınırları ve süresi dolmuş oturumlar
    doc_kok="${TRASH_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik/cop-kutusu}"
    doc_sayi=0; doc_toplam=0; doc_yas=0
    while IFS=$'\t' read -r _satir _mtime _yas _boyut; do
        [[ -n ${_satir:-} ]] || continue
        doc_sayi=$((doc_sayi + 1))
        doc_toplam=$((doc_toplam + ${_boyut:-0}))
        if (( doc_sayi == 1 || _yas > doc_yas )); then doc_yas=${_yas:-0}; fi
    done < <(trash_sessions_info "$doc_kok" 2>/dev/null || true)
    if (( doc_sayi == 0 )); then
        echo "  [OK] Çöp kutusu boş: $doc_kok"
    elif { (( TRASH_MAX_BYTES > 0 && doc_toplam > TRASH_MAX_BYTES )); } || { (( TRASH_MAX_SESSIONS > 0 && doc_sayi > TRASH_MAX_SESSIONS )); }; then
        echo "  [UYARI] Çöp kutusu kapasite sınırında/aştı ($doc_sayi oturum, $(human_bytes "$doc_toplam")); yeni silmede en eskiler budanır; şimdi alan açmak için --cop-kutusu-bosalt"
    elif (( TRASH_RETENTION_DAYS > 0 && doc_yas >= TRASH_RETENTION_DAYS )); then
        echo "  [BILGI] Çöp kutusunda süresi dolmuş oturum var ($doc_sayi oturum, $(human_bytes "$doc_toplam"), en eski ${doc_yas} gün); --cop-kutusu-temizle (yaşa göre) ya da --cop-kutusu-bosalt (tümü, kalıcı) ile alan açılır"
    else
        echo "  [BILGI] Çöp kutusu: $doc_sayi oturum, $(human_bytes "$doc_toplam") tutuluyor; alanı şimdi açmak için --cop-kutusu-bosalt (kalıcı)"
    fi
    # Kilit: bu süreç zaten kilidi tutuyor olabilir (dogrula sırasında).
    # Önceki sahip bilgisi kilit alınmadan önce LOCK_FILE_PREV_* içine saklanır;
    # böylece --dogrula kendi PID'ini "stale yok" sanmaz.
    if [[ -e ${LOCK_FILE:-} && ! -f ${LOCK_FILE:-} ]]; then
        echo "  [UYARI] Kilit yolu normal dosya değil: ${LOCK_FILE:-}"
    elif [[ -f ${LOCK_FILE:-} ]]; then
        local _lk_state="${LOCK_FILE_PREV_STATE:-}"
        local _lk_pid="${LOCK_FILE_PREV_PID:-}"
        if [[ -z $_lk_state ]]; then
            # flock yoksa/önceki durum yakalanmadıysa anlık içeriğe bak.
            if [[ ! -r ${LOCK_FILE:-} ]]; then
                _lk_state="okunamadi"
            else
                _lk_pid=$(tail -n 1 "$LOCK_FILE" 2>/dev/null || true)
                if [[ -z $_lk_pid ]]; then _lk_state="bos"
                elif [[ $_lk_pid =~ ^[0-9]+$ ]] && kill -0 "$_lk_pid" 2>/dev/null; then _lk_state="canli"
                elif [[ $_lk_pid =~ ^[0-9]+$ ]]; then _lk_state="stale"
                else _lk_state="bozuk"; fi
            fi
        fi
        case $_lk_state in
            stale)
                echo "  [UYARI] Stale kilit dosyası: sahibi PID $_lk_pid artık yok ($LOCK_FILE); zararsız ama yanıltıcı olabilir"
                ;;
            bozuk)
                echo "  [UYARI] Kilit dosyası bozuk/beklenmeyen içerik: $LOCK_FILE"
                ;;
            okunamadi)
                echo "  [UYARI] Kilit dosyası okunamıyor: $LOCK_FILE"
                ;;
            bos)
                echo "  [BILGI] Kilit bu süreçte (PID $$); kilit dosyası daha önce boştu ($LOCK_FILE)"
                ;;
            canli)
                if [[ $_lk_pid == "$$" ]]; then
                    echo "  [BILGI] Kilit bu süreçte (PID $_lk_pid); stale kilit yok"
                else
                    echo "  [BILGI] Kilit başka süreçteydi (PID $_lk_pid, $LOCK_FILE); bu çalışma kilidi devraldı"
                fi
                ;;
            yok)
                echo "  [BILGI] Kilit bu süreçte (PID $$); önceki stale kilit yok"
                ;;
            *)
                echo "  [BILGI] Kilit durumu: $_lk_state ($LOCK_FILE)"
                ;;
        esac
    fi
    # Bozuk birim yolları: kurulu birimin ExecStart hedefi yoksa
    for doc_birim in "$HOME/.config/systemd/user"/guvenli-temizlik-*.service; do
        [[ -f $doc_birim ]] || continue
        doc_hedef=$(sed -n 's/^ExecStart=-*//p' "$doc_birim" 2>/dev/null | head -n 1)
        doc_hedef=${doc_hedef%%[[:space:]]*}
        doc_hedef=${doc_hedef//%h/$HOME}
        [[ $doc_hedef == /* && $doc_hedef != *%* ]] || continue
        if [[ ! -e $doc_hedef ]]; then
            echo "  [UYARI] Birim yolu kırık: ${doc_birim##*/} -> $doc_hedef (yok); birimi güncelleyin ya da yeniden kurun"
        fi
    done
    return 0
}

if (( VALIDATE_MODE == 1 )); then
    echo "Yapılandırma doğrulama: OK"
    echo "  Yapılandırma dosyası: $CONFIG_FILE"
    if [[ -r $CONFIG_FILE ]]; then
        echo "  Yapılandırma dosyası: okunabilir"
    else
        echo "  Yapılandırma dosyası: yok/okunamıyor (varsayılanlar kullanılıyor)"
    fi
    echo "  MIN_FILE_BYTES=$MIN_FILE_BYTES"
    echo "  BIG_LIST_LIMIT=$BIG_LIST_LIMIT"
    echo "  LOG_MAX_BYTES=$LOG_MAX_BYTES"
    echo "  DURUM_MAX_BYTES=$DURUM_MAX_BYTES"
    echo "  DURUM_MAX_AGE_DAYS=$DURUM_MAX_AGE_DAYS"
    echo "  SCAN_DEPTH=$SCAN_DEPTH"
    echo "  SCAN_TIMEOUT=$SCAN_TIMEOUT"
    echo "  SCAN_MAX_FILES=$SCAN_MAX_FILES"
    echo "  ENVANTER_MIN_BYTES=$ENVANTER_MIN_BYTES"
    echo "  ENVANTER_LIMIT=$ENVANTER_LIMIT"
    echo "  ENVANTER_HISTORY=$ENVANTER_HISTORY"
    echo "  ENVANTER_ALERT_BYTES=$ENVANTER_ALERT_BYTES"
    echo "  ENVANTER_BILDIRIM=$ENVANTER_BILDIRIM"
    echo "  KESIF_ALERT_BYTES=${KESIF_ALERT_BYTES:-2147483648}"
    echo "  KESIF_ALERT_PCT=${KESIF_ALERT_PCT:-50}"
    echo "  KESIF_EXTRA_MIN_BYTES=${KESIF_EXTRA_MIN_BYTES:-200000000}"
    echo "  KESIF_EXTRA_LIMIT=${KESIF_EXTRA_LIMIT:-5}"
    echo "  KESIF_EXTRA_TIMEOUT=${KESIF_EXTRA_TIMEOUT:-120}"
    echo "  KESIF_SPOT_TIMEOUT=${KESIF_SPOT_TIMEOUT:-180}"
    echo "  TRASH_RETENTION_DAYS=$TRASH_RETENTION_DAYS"
    echo "  TRASH_MAX_BYTES=$TRASH_MAX_BYTES"
    echo "  TRASH_MAX_SESSIONS=$TRASH_MAX_SESSIONS"
    echo "  TRASH_DIR=${TRASH_DIR:-}"
    echo "  KORUNAN=${KORUNAN:-}"
    echo "  ATLA=${ATLA:-}"
    echo "  DOCKER_KORU_IMAJLAR=${DOCKER_KORU_IMAJLAR:-}"
    echo "  HARIC=${HARIC:-}"
    echo "  DUP_HASH=${DUP_HASH:-sample}"
    validate_doctor
    exit 0
fi

home_files() {
    if [[ -z ${HOME:-} || ! -d $HOME ]]; then
        return 0
    fi
    local out rc=0
    local trash_exclude=()
    local protected_exclude=()
    local haric_exclude=()
    # Varsayılan koruma: kimlik/anahtar/şifre ve sistem yapılandırma dizinleri
    # dup/big taramasına girmez. Kullanıcı HARIC/KORUNAN ile ek kural verebilir.
    local _default_protected=(
        "$HOME/.ssh" "$HOME/.gnupg" "$HOME/.pki" "$HOME/.password-store"
        "$HOME/.local/share/keyrings" "$HOME/.local/share/kwalletd"
        "$HOME/.config" "$HOME/.var" "$HOME/.mozilla" "$HOME/.thunderbird"
    )
    local _dp
    for _dp in "${_default_protected[@]}"; do
        protected_exclude+=(-not -path "$_dp" -not -path "$_dp/*")
    done
    if [[ -n ${HARIC:-} ]]; then
        local _h _expanded_h
        for _h in ${HARIC//,/ }; do
            [[ -n $_h ]] || continue
            _expanded_h=${_h/#\~/$HOME}
            if [[ $_expanded_h == */* ]]; then
                haric_exclude+=(-not -path "$_expanded_h")
            else
                haric_exclude+=(-not -name "$_expanded_h")
            fi
        done
    fi
    # İzleme kaynaklı hariçler: geri alınmış ya da işaretlenmiş dizinler
    # silme önerisi taramasına girmez (çıkarım; bkz. iz_haric_dizinler).
    local _izd _izd_esc
    while IFS= read -r _izd; do
        [[ -n $_izd ]] || continue
        # Türetilen dizin veridir, desen değil: glob karakterleri kaçışlanır.
        _izd_esc=${_izd//\\/\\\\}
        _izd_esc=${_izd_esc//\*/\\*}
        _izd_esc=${_izd_esc//\?/\\?}
        _izd_esc=${_izd_esc//\[/\\[}
        haric_exclude+=(-not -path "$_izd_esc" -not -path "$_izd_esc/*")
    done < <(iz_haric_dizinler)
    if [[ -n ${TRASH_DIR:-} && $TRASH_DIR == "$HOME"/* ]]; then
        trash_exclude=(-not -path "$TRASH_DIR/*" -not -path "$TRASH_DIR")
    fi
    if [[ -n ${KORUNAN:-} ]]; then
        local _p _expanded
        for _p in ${KORUNAN//,/ }; do
            [[ -n $_p ]] || continue
            _expanded=${_p/#\~/$HOME}
            protected_exclude+=(-not -path "$_expanded" -not -path "$_expanded/*")
        done
    fi
    # Boyut ön-filtresi find'da: eşik altı dosyalar belleğe hiç girmez
    # (-size +Nc tam bayt karşılaştırmasıdır; awk'taki eşik yine de durur).
    local -a size_exclude=()
    if [[ $MIN_FILE_BYTES =~ ^[0-9]+$ ]] && (( MIN_FILE_BYTES > 0 )); then
        size_exclude=(-size "+$((MIN_FILE_BYTES - 1))c")
    fi
    # Gizli yol ve node_modules/__pycache__/.venv/venv dışlamaları HOME'a
    # göreli yapılır: mutlak yoldaki "*/..." kalıpları, HOME'un kendisinin
    # böyle bir bileşeni varsa (örn. ~/.cache/fakehome, ~/node_modules/ev)
    # tüm sonuçları sessizce elerdi. Çıktı awk'ta süzülür ve
    # SCAN_MAX_FILES ile sınırlanır; sınır aşılırsa awk 42 ile çıkar ve
    # tarama kısmi sayılır (rc=4). Zaman aşımı rc=124 pipefail ile korunur.
    out=$(timeout "$SCAN_TIMEOUT" find "$HOME" -xdev -maxdepth "$SCAN_DEPTH" -type f \
        "${size_exclude[@]}" \
        "${trash_exclude[@]}" \
        "${protected_exclude[@]}" \
        "${haric_exclude[@]}" \
        ! -path $'*\t*' \
        ! -path $'*\n*' \
        -not -name 'id_rsa' -not -name 'id_ed25519' -not -name 'id_ecdsa' -not -name 'id_dsa' \
        -not -name '*.pem' -not -name '*.key' -not -name '*.p12' -not -name '*.pfx' -not -name '*.kdbx' \
        -not -name '.env' -not -name '.env.*' -not -name 'authorized_keys' -not -name 'known_hosts' \
        -printf '%s\t%T@\t%p\n' 2>/dev/null \
        | LC_ALL=C awk -F'\t' -v min="$MIN_FILE_BYTES" -v home="$HOME" -v max="$SCAN_MAX_FILES" '
            NF == 3 && $1 >= min {
                rel = substr($3, length(home) + 2);
                if (rel ~ /(^|\/)\.[^\/]/) next;
                n = split(rel, parts, "/"); bad = 0;
                for (i = 1; i < n; i++) if (parts[i] == "node_modules" || parts[i] == "__pycache__" || parts[i] == ".venv" || parts[i] == "venv") bad = 1;
                if (bad) next;
                if (++shown > max) exit 42;
                print
            }') || rc=$?
    if (( rc == 124 )); then
        return 2
    fi
    printf '%s\n' "$out"
    if (( rc == 42 )); then
        return 4
    fi
    if (( rc != 0 )); then
        return 3
    fi
}

snapshot_home_file() {
    if ! command -v python3 >/dev/null 2>&1; then
        echo "python3 bulunamadı; ev dizini dosyası güvenli biçimde doğrulanamıyor." >&2
        return 1
    fi
    python3 "$SAFE_DELETE_HELPER" snapshot "$HOME" "$1"
}

remove_selected_home_file() {
    local path=$1 home_device=$2 home_inode=$3 size=$4 device=$5 inode=$6
    local mtime=$7 ctime=$8 links=$9 keeper=${10:-}
    if ! command -v python3 >/dev/null 2>&1; then
        echo "python3 bulunamadı; ev dizini dosyası güvenli biçimde silinemedi." >&2
        return 1
    fi
    if (( TRASH_MODE == 1 )); then
        ensure_trash_session || return 1
        if [[ -n $keeper ]]; then
            python3 "$SAFE_DELETE_HELPER" trash "$HOME" "$path" \
                "$home_device" "$home_inode" "$size" "$device" "$inode" "$mtime" "$ctime" "$links" \
                "$TRASH_SESSION_DIR" "$keeper"
        else
            python3 "$SAFE_DELETE_HELPER" trash "$HOME" "$path" \
                "$home_device" "$home_inode" "$size" "$device" "$inode" "$mtime" "$ctime" "$links" \
                "$TRASH_SESSION_DIR"
        fi
    else
        local _iz_rc=0
        if [[ -n $keeper ]]; then
            python3 "$SAFE_DELETE_HELPER" delete "$HOME" "$path" \
                "$home_device" "$home_inode" "$size" "$device" "$inode" "$mtime" "$ctime" "$links" "$keeper" || _iz_rc=$?
        else
            python3 "$SAFE_DELETE_HELPER" delete "$HOME" "$path" \
                "$home_device" "$home_inode" "$size" "$device" "$inode" "$mtime" "$ctime" "$links" || _iz_rc=$?
        fi
        # Kalıcı silme izlenir: geri-alma koruması düştüğü dizinde öneriler
        # yeniden görünür (apply/big/dup fark etmez; çıkarım iki izlektir).
        if (( _iz_rc == 0 )); then
            iz_kaydi_yaz silindi "$path" kalici-silme
        fi
        return "$_iz_rc"
    fi
}

# Silme makbuzu: verilen yolların artık var olmadığını denetler.
# stdout: "<doğrulanan>\t<doğrulanamayan>"; uyarılar stderr'e yazılır.
receipt_verify_paths() {
    local verified=0 unverified=0 p
    for p in "$@"; do
        if [[ ! -e $p && ! -L $p ]]; then
            verified=$((verified + 1))
        else
            unverified=$((unverified + 1))
            printf '  Doğrulama: yol hâlâ var (yeniden oluşturulmuş olabilir): %s\n' "$p" >&2
        fi
    done
    printf '%s\t%s\n' "$verified" "$unverified"
}

# Konsolide silme makbuzu: kosu sonunda tek blok olarak stdout'a basilir ve
# gunluge TEK yazisla eklenir. Adim satirlari RESULTS girdilerinden gelir
# (komut adimlarinda once/sonra + kazanc, dosya adimlarinda silinen yol ve
# dogrulama sayilari zaten oradadir). --apply icin ozet satirlari parametre
# olarak verilir. Arayuz karti "Makbuz ozeti:" satirlarini alir.
print_receipt_block() {
    local _blok="=== Silme makbuzu ==="$'\n' _girdi _ad _detay _satir
    if (( $# > 0 )); then
        for _satir in "$@"; do
            _blok+="Makbuz özeti: $_satir"$'\n'
        done
    else
        for _girdi in "${RESULTS[@]}"; do
            _ad=${_girdi%%|*}
            _detay=${_girdi#*|}
            _blok+="Makbuz özeti: $_ad: $_detay"$'\n'
        done
        _blok+="Makbuz özeti: Toplam kazanç $(gain_text "${TOTAL_GAIN:-}") | başarılı $OK_COUNT | atlanan $SKIPPED_COUNT | hatalı $FAILED_COUNT"$'\n'
    fi
    _blok+="=== Silme makbuzu sonu ==="
    printf '%s\n' "$_blok"
    if [[ -n ${LOG_FILE:-} ]]; then
        printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$_blok" >>"$LOG_FILE" || true
    fi
}

ensure_trash_session() {
    if [[ -z ${TRASH_SESSION_DIR:-} ]]; then
        prune_trash_capacity "$TRASH_DIR" || true
        TRASH_SESSION_DIR="$TRASH_DIR/$(date '+%Y%m%d-%H%M%S')-$$"
        mkdir -p "$TRASH_SESSION_DIR" || {
            echo "Çöp kutusu oturumu oluşturulamadı: $TRASH_SESSION_DIR" >&2
            return 1
        }
    fi
}

# Çöp kutusundaki eski oturumları temizler. Yalnızca TRASH_RETENTION_DAYS
# günden eski oturumlar adaydır; kullanıcı numarayla seçer ya da "t" ile
# hepsini siler. Kök dışında hiçbir şeye dokunulmaz.
trash_cleanup() {
    local root=$1 now dir mtime age size token idx
    local -a names=() ages=() sizes=() paths=() selected=() tokens=() to_delete=()
    local -A seen=()
    now=$(date +%s)
    while IFS= read -r -d '' dir; do
        [[ -d $dir ]] || continue
        mtime=$(stat -c %Y -- "$dir" 2>/dev/null) || continue
        [[ $mtime =~ ^[0-9]+$ ]] || continue
        age=$(( (now - mtime) / 86400 ))
        if (( age < TRASH_RETENTION_DAYS )); then
            continue
        fi
        size=$(du -sb -- "$dir" 2>/dev/null | cut -f1) || size=0
        [[ $size =~ ^[0-9]+$ ]] || size=0
        names+=("$(basename -- "$dir")")
        ages+=("$age")
        sizes+=("$size")
        paths+=("$dir")
    done < <(find "$root" -mindepth 1 -maxdepth 1 -type d -print0 2>/dev/null | LC_ALL=C sort -z)

    if (( ${#paths[@]} == 0 )); then
        printf '  %s günden eski çöp kutusu oturumu yok.\n' "$TRASH_RETENTION_DAYS"
        return 0
    fi

    local total=0 i
    for i in "${!paths[@]}"; do
        total=$((total + sizes[i]))
        printf '  %2d) %-34s %4d gün  %s\n' "$((i + 1))" "${names[i]}" "${ages[i]}" "$(human_bytes "${sizes[i]}")"
    done
    printf '  Toplam: %s (%s oturum)\n' "$(human_bytes "$total")" "${#paths[@]}"

    local answer=""
    printf '  Silmek için numara(lar), örn. 1,3 (hepsi için "t", hiçbiri için Enter): '
    IFS= read -r answer || answer=""
    if [[ -z $answer ]]; then
        echo '  Hiçbir oturum silinmedi.'
        return 0
    fi
    if [[ $answer =~ ^[tT]$ ]]; then
        for i in "${!paths[@]}"; do selected+=("$i"); done
    else
        IFS=$' \t,' read -ra tokens <<<"$answer"
        for token in "${tokens[@]}"; do
            if [[ ! $token =~ ^[0-9]+$ ]]; then
                printf '  Geçersiz numara, atlandı: %s\n' "$token"
                continue
            fi
            idx=$((token - 1))
            if (( idx < 0 || idx >= ${#paths[@]} )); then
                printf '  Aralık dışı numara, atlandı: %s\n' "$token"
                continue
            fi
            selected+=("$idx")
        done
    fi

    seen=()
    to_delete=()
    local -a to_delete_sizes=()
    for idx in "${selected[@]}"; do
        [[ -n ${seen[$idx]:-} ]] && continue
        seen[$idx]=1
        to_delete+=("${paths[idx]}")
        to_delete_sizes+=("${sizes[idx]:-0}")
    done
    if (( ${#to_delete[@]} == 0 )); then
        echo '  Hiçbir oturum silinmedi.'
        return 0
    fi

    local deleted=0 delete_failed=0 deleted_total=0
    local -a attempted=()
    for idx in "${!to_delete[@]}"; do
        dir=${to_delete[idx]}
        if [[ $dir != "$root"/* ]]; then
            printf '  Güvenlik: kök dışında, atlandı: %s\n' "$dir" >&2
            delete_failed=$((delete_failed + 1))
            continue
        fi
        attempted+=("$dir")
        deleted_total=$((deleted_total + ${to_delete_sizes[idx]:-0}))
        _iz_origins=$(iz_cop_ozgun_yollar "$dir")
        if rm -rf -- "$dir"; then
            deleted=$((deleted + 1))
            while IFS= read -r _iz_o; do
                [[ -n $_iz_o ]] && iz_kaydi_yaz silindi "$_iz_o" cop-temizlik
            done <<<"$_iz_origins"
        else
            delete_failed=$((delete_failed + 1))
            printf '  Silinemedi: %s\n' "$dir" >&2
        fi
    done
    local verified=0 unverified=0
    if (( ${#attempted[@]} > 0 )); then
        IFS=$'\t' read -r verified unverified <<<"$(receipt_verify_paths "${attempted[@]}")"
        printf '  Doğrulama: %s/%s yol artık yok\n' "$verified" "${#attempted[@]}"
    fi
    printf '  %s oturum temizlendi (%s başarısız, %s hedef).\n' "$deleted" "$delete_failed" "$(human_bytes "$deleted_total")"
    print_receipt_block "çöp kutusu temizleme: $deleted/${#attempted[@]} oturum silindi ($(human_bytes "$deleted_total")), doğrulanan $verified/${#attempted[@]}, başarısız $delete_failed"
    return 0
}

# Çöp kutusu kökünü çözer ve doğrular. $1: açık dizin (boşsa varsayılan),
# $2: hata metnindeki etiket ("dizini"/"kökü"). rm -rf kullanan tüm yollar
# (temizlik, boşaltma, durum) bu kapıdan geçer: kök, HOME veya XDG durum
# dizini altında özel bir alt dizin olmalı.
trash_root_or_exit() {
    local root=$1 label=${2:-kökü} allowed
    [[ -n $root ]] || root="${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik/cop-kutusu"
    while [[ $root == */ && $root != "/" ]]; do
        root=${root%/}
    done
    if [[ $root != /* ]]; then
        echo "Çöp kutusu $label mutlak yol olmalı (şu an: $root). Betik çalıştırılmadı." >&2
        exit 1
    fi
    allowed="${XDG_STATE_HOME:-$HOME/.local/state}"
    [[ $allowed == /* ]] || allowed="$HOME/.local/state"
    case "$root" in
        "$HOME"/*|"$allowed"/*) ;;
        *)
            echo "Çöp kutusu $label HOME veya XDG durum dizini altında özel bir alt dizin olmalı: $root" >&2
            exit 1
            ;;
    esac
    printf '%s' "$root"
}

# Oturum listesi: yol<TAB>mtime<TAB>yaş(gün)<TAB>boyut(bayt) satırları.
# Kök yoksa hiçbir şey basılmaz.
# --cop-kutusu-durum: salt okunur özet (toplam boyut, oturum sayısı, en eski
# oturum, saklama/kapasite sınırları ve sonraki otomatik budama bilgisi).
trash_status() {
    local root=$1 dir mtime age size count=0 total=0
    local oldest_path="" oldest_mtime=0 oldest_age=0 expiry=0
    printf 'Çöp kutusu: %s\n' "$root"
    while IFS=$'\t' read -r dir mtime age size; do
        [[ -n ${dir:-} ]] || continue
        count=$((count + 1))
        total=$((total + size))
        if [[ -z $oldest_path || $mtime -lt $oldest_mtime ]]; then
            oldest_path=$dir
            oldest_mtime=$mtime
            oldest_age=$age
        fi
    done < <(trash_sessions_info "$root")
    printf 'Toplam boyut: %s (%s bayt)\n' "$(human_bytes "$total")" "$total"
    printf 'Bekleyen oturum sayısı: %s\n' "$count"
    if [[ -n $oldest_path ]]; then
        printf 'En eski kayıt: %s (%s gün önce, %s)\n' "$(basename -- "$oldest_path")" "$oldest_age" "$(date -d "@$oldest_mtime" '+%F' 2>/dev/null || echo '?')"
    else
        printf 'En eski kayıt: yok\n'
    fi
    printf 'Saklama süresi: %s gün\n' "$TRASH_RETENTION_DAYS"
    if (( TRASH_MAX_BYTES > 0 )); then
        printf 'Azami boyut: %s (kullanılan %s / %s)\n' "$(human_bytes "$TRASH_MAX_BYTES")" "$(human_bytes "$total")" "$(human_bytes "$TRASH_MAX_BYTES")"
    else
        printf 'Azami boyut: sınırsız (kullanılan %s)\n' "$(human_bytes "$total")"
    fi
    if (( TRASH_MAX_SESSIONS > 0 )); then
        printf 'Azami oturum: %s (kullanılan %s / %s)\n' "$TRASH_MAX_SESSIONS" "$count" "$TRASH_MAX_SESSIONS"
    else
        printf 'Azami oturum: sınırsız (kullanılan %s)\n' "$count"
    fi
    if (( TRASH_RETENTION_DAYS > 0 )) && [[ -n $oldest_path ]]; then
        expiry=$((oldest_mtime + TRASH_RETENTION_DAYS * 86400))
        printf 'Sonraki otomatik budama: %s oturumu %s tarihinde süre doluyor\n' "$(basename -- "$oldest_path")" "$(date -d "@$expiry" '+%F' 2>/dev/null || echo '?')"
    elif (( TRASH_RETENTION_DAYS == 0 )); then
        printf 'Sonraki otomatik budama: saklama süresi sınırsız; kapasite aşımında en eski oturumlar budanır\n'
    else
        printf 'Sonraki otomatik budama: süresi dolmuş oturum yok\n'
    fi
    if (( count > 0 )); then
        printf 'Boşaltınca açılacak alan: %s (kalıcı silme; geri alınamaz)\n' "$(human_bytes "$total")"
        printf 'Şimdi tamamen boşalt: %s --cop-kutusu-bosalt\n' "$0"
    fi
}

# --cop-kutusu-bosalt: TÜM oturumları kalıcı siler (yaş filtresi yok).
# CLI'da onay sorulur; --evet (yalnızca arayüz) onayı atlar. Silme sonrası
# her oturumun yokluğu receipt_verify_paths ile doğrulanır ve makbuz basılır.
trash_empty_all() {
    local root=$1 dir mtime age size total=0 idx deleted=0 verified=0 unverified=0
    local -a paths=() sizes=()
    while IFS=$'\t' read -r dir mtime age size; do
        [[ -n ${dir:-} ]] || continue
        paths+=("$dir")
        sizes+=("$size")
        total=$((total + size))
    done < <(trash_sessions_info "$root")
    if (( ${#paths[@]} == 0 )); then
        echo '  Çöp kutusu zaten boş: silinecek oturum yok.'
        return 0
    fi
    for idx in "${!paths[@]}"; do
        printf '  %2d) %s  %s\n' "$((idx + 1))" "$(basename -- "${paths[idx]}")" "$(human_bytes "${sizes[idx]}")"
    done
    printf '  Toplam: %s (%s oturum)\n' "$(human_bytes "$total")" "${#paths[@]}"
    if ! confirm "Tüm oturumlar kalıcı silinsin mi?"; then
        echo '  Hiçbir oturum silinmedi.'
        return 0
    fi
    local islem_gunlugu="$root/islem-gunlugu.tsv"
    islem_gunlugu_baslat "$islem_gunlugu" "$root" "cop-kutusu-bosalt"
    for idx in "${!paths[@]}"; do
        islem_gunlugu_secildi "$islem_gunlugu" "cop" "${paths[idx]}" "I15:$(_guvenli_bayt_yuk "${sizes[idx]}")"
    done
    printf '  İşlem günlüğü: %s\n' "$islem_gunlugu"
    log_line "İşlem günlüğü: $islem_gunlugu"
    for idx in "${!paths[@]}"; do
        dir=${paths[idx]}
        if [[ $dir != "$root"/* ]]; then
            printf '  Güvenlik: kök dışında, atlandı: %s\n' "$dir" >&2
            islem_gunlugu_olay "$islem_gunlugu" "atlandi" "cop" "$dir" "I1"
            continue
        fi
        islem_gunlugu_olay "$islem_gunlugu" "basladi" "cop" "$dir" "I14"
        _iz_origins=$(iz_cop_ozgun_yollar "$dir")
        if rm -rf -- "$dir"; then
            deleted=$((deleted + 1))
            while IFS= read -r _iz_o; do
                [[ -n $_iz_o ]] && iz_kaydi_yaz silindi "$_iz_o" cop-bosaltma
            done <<<"$_iz_origins"
            islem_gunlugu_olay "$islem_gunlugu" "bitti" "cop" "$dir" "I9:$(_guvenli_bayt_yuk "${sizes[idx]}")"
        else
            printf '  Silinemedi: %s\n' "$dir" >&2
            islem_gunlugu_olay "$islem_gunlugu" "hata" "cop" "$dir" "I12"
        fi
    done
    IFS=$'\t' read -r verified unverified <<<"$(receipt_verify_paths "${paths[@]}")"
    local _ig_ozet="silinen=$deleted/${#paths[@]} dogrulanan=$verified/${#paths[@]} bayt=$total"
    islem_gunlugu_bitir "$islem_gunlugu" "tamamlandi" "$_ig_ozet"
    printf '  Doğrulama: %s/%s yol artık yok\n' "$verified" "${#paths[@]}"
    printf 'Boşaltma makbuzu: %s oturum, %s bayt kalıcı silindi.\n' "$deleted" "$total"
    printf 'İşlem günlüğü: %s\n' "$islem_gunlugu"
    print_receipt_block "çöp kutusu boşaltma: $deleted/${#paths[@]} oturum kalıcı silindi, $(human_bytes "$total") geri kazanıldı, doğrulanan $verified/${#paths[@]}"
    return 0
}

# Çöp kutusu kapasite yönetimi: azami boyut/oturum sayısı aşıldığında en eski
# oturumlar silinir. 0 = sınırsız. Kök dışında hiçbir şeye dokunulmaz.
prune_trash_capacity() {
    local root=$1
    (( TRASH_MAX_BYTES > 0 || TRASH_MAX_SESSIONS > 0 )) || return 0
    [[ -d $root ]] || return 0
    local -a lines=() selected=()
    local total=0 count=0 idx dir mtime size
    while IFS=$'\t' read -r -d '' mtime dir; do
        [[ -d $dir ]] || continue
        [[ $mtime =~ ^[0-9]+$ ]] || continue
        size=$(du -sb -- "$dir" 2>/dev/null | cut -f1) || size=0
        [[ $size =~ ^[0-9]+$ ]] || size=0
        lines+=("$mtime	$size	$dir")
        total=$((total + size))
        count=$((count + 1))
    done < <(find "$root" -mindepth 1 -maxdepth 1 -type d -printf '%T@\t%p\0' 2>/dev/null | LC_ALL=C sort -z -n)

    local changed=0
    while (( (TRASH_MAX_BYTES > 0 && total > TRASH_MAX_BYTES) || (TRASH_MAX_SESSIONS > 0 && count > TRASH_MAX_SESSIONS) )) && (( ${#lines[@]} > 0 )); do
        IFS=$'\t' read -r mtime size dir <<<"${lines[0]}"
        if [[ $dir != "$root"/* ]]; then
            printf '  Güvenlik: kök dışında, atlandı: %s\n' "$dir" >&2
            lines=("${lines[@]:1}")
            continue
        fi
        _iz_origins=$(iz_cop_ozgun_yollar "$dir")
        if rm -rf -- "$dir"; then
            while IFS= read -r _iz_o; do
                [[ -n $_iz_o ]] && iz_kaydi_yaz silindi "$_iz_o" cop-kapasite
            done <<<"$_iz_origins"
            printf '  Kapasite yönetimi: eski oturum silindi: %s (%s)\n' "$(basename -- "$dir")" "$(human_bytes "$size")"
            changed=1
        else
            printf '  Silinemedi: %s\n' "$dir" >&2
        fi
        total=$((total - size))
        count=$((count - 1))
        lines=("${lines[@]:1}")
    done
    if (( changed == 1 )); then
        printf '  Çöp kutusu kapasitesi düzenlendi (kalan: %s, %s oturum).\n' "$(human_bytes "$total")" "$count"
    fi
    return 0
}

require_safe_delete_runtime() {
    if (( DRY_RUN == 1 )); then
        return 0
    fi
    if ! command -v python3 >/dev/null 2>&1 || ! python3 --version >/dev/null 2>&1; then
        echo "Bu adım için çalışır durumda Python 3 gerekli (dosya özeti ve güvenli silme); Python 3'ü kurup tekrar dene." >&2
        return 1
    fi
    if [[ ! -f $SAFE_DELETE_HELPER || ! -r $SAFE_DELETE_HELPER ]]; then
        echo "Güvenli silme yardımcısı bulunamadı veya okunamıyor: $SAFE_DELETE_HELPER" >&2
        echo "guvenli-temizlik-safe-delete.py dosyasını guvenli-temizlik.sh ile aynı dizine koy." >&2
        return 1
    fi
}

# --- Plan dosyası ----------------------------------------------------------
# --plan adayları ve dosya özetlerini sekmeyle ayrılmış satırlar hâlinde yazar:
#   home<TAB><ev dizini>       (--apply sırasında HOME ile karşılaştırılır)
#   created<TAB><zaman>
#   dup<TAB><tutulacak><TAB><yol><TAB><dosya özeti>
#   big<TAB>-<TAB><yol><TAB><dosya özeti>
# Betiğin yazdığı satırlarda özetten sonra isteğe bağlı iki alan daha olur:
#   <TAB><sinyaller><TAB><öneri>   (candidate_signals/candidate_recommendation)
# Eski planlarda (11 alan) bu kuyruk yoktur; okuyucular yokluğunu da kabul
# eder. Kuyruk silme kararını etkilemez, yalnızca inceleme bağlamıdır.
# Dosya özeti güvenli silme yardımcısının "snapshot" çıktısıdır: HOME aygıt/inode,
# boyut, aygıt/inode, mtime, ctime ve bağlantı sayısı. --apply bu özetle "hâlâ
# değişmemiş mi?" kontrolünü yapar; eskimiş ya da elle düzenlenmiş satırlar
# eşleşmez ve o yol silinmez.
PLAN_PREV_TMP=""
plan_begin() {
    # Önceki planın aday haritası (adım/yol/boyut) geçici dosyada saklanır;
    # üretim bitince plan_diff_write farkı yeni planın üstbilgisine yazar.
    PLAN_PREV_TMP=""
    if [[ -r $PLAN_FILE ]]; then
        local _pt=""
        _pt=$(mktemp "${TMPDIR:-/tmp}/gt-plan-onceki.XXXXXX" 2>/dev/null) || _pt=""
        if [[ -n $_pt ]]; then
            if LC_ALL=C awk -F'\t' '
                $1 == "created" { print "# onceki_created\t" $2 }
                ($1 == "dup" || $1 == "big") && NF >= 11 && $6 ~ /^[0-9]+$/ { print $1 "\t" $3 "\t" $6 }
            ' "$PLAN_FILE" >"$_pt" 2>/dev/null && [[ -s $_pt ]]; then
                PLAN_PREV_TMP=$_pt
            else
                rm -f -- "$_pt"
            fi
        fi
    fi
    mkdir -p -- "$(dirname -- "$PLAN_FILE")" || return 1
    local simdi
    simdi=$(date '+%Y-%m-%d %H:%M:%S')
    (
        umask 077
        {
            printf '# guvenli-temizlik plan v%s\n' "$STATE_SCHEMA_VERSION"
            printf 'home\t%s\n' "$HOME"
            printf 'created\t%s\n' "$simdi"
            printf '# durum: yazildi\n'
            printf '# ozet\tkosu=0\tsatir=0\tsilinen=0\teski=0\tatlan=0\thata=0\tzaman=%s\n' "$simdi"
        } >"$PLAN_FILE"
    )
}

# Yeni plan ile önceki plan arasındaki farkı hesaplar: üstbilgiye
# "# fark" satırı (eklenen/çıkan/değişen sayıları+baytları) ve
# "# fark_oncesi" (önceki planın created zamanı) yazar; özet basar.
# Aday anahtarı adım+yoldur; boyut anlık görüntüdeki 3. alandan gelir.
plan_diff_write() {
    [[ -n ${PLAN_PREV_TMP:-} && -r $PLAN_PREV_TMP ]] || return 0
    local fark_line fark_oncesi="" eklenen=0 eklenen_bayt=0 cikan=0 cikan_bayt=0 degisen=0 tmp=""
    fark_oncesi=$(LC_ALL=C awk -F'\t' '$1 == "# onceki_created" {print $2; exit}' "$PLAN_PREV_TMP")
    local sayilar
    sayilar=$(LC_ALL=C awk -F'\t' '
        BEGIN { eklenen = eklenen_bayt = cikan = cikan_bayt = degisen = 0 }
        FNR == NR { if ($1 == "dup" || $1 == "big") { k = $1 SUBSEP $2; eski[k] = $3 } ; next }
        ($1 == "dup" || $1 == "big") && NF >= 11 && $6 ~ /^[0-9]+$/ {
            k = $1 SUBSEP $3
            if (k in eski) { if ($6 != eski[k]) { degisen++ } delete eski[k] }
            else { eklenen++; eklenen_bayt += $6 }
        }
        END { for (k in eski) { cikan++; cikan_bayt += eski[k] } print eklenen" "eklenen_bayt" "cikan" "cikan_bayt" "degisen }
    ' "$PLAN_PREV_TMP" "$PLAN_FILE") || sayilar=""
    [[ $sayilar == *" "* ]] || { rm -f -- "$PLAN_PREV_TMP"; PLAN_PREV_TMP=""; return 0; }
    read -r eklenen eklenen_bayt cikan cikan_bayt degisen <<<"$sayilar"
    fark_line=$(printf '# fark\teklenen=%s\teklenen_bayt=%s\tcikan=%s\tcikan_bayt=%s\tdegisen=%s' "$eklenen" "$eklenen_bayt" "$cikan" "$cikan_bayt" "$degisen")
    tmp=$(mktemp "$(dirname -- "$PLAN_FILE")/.plan-fark.XXXXXX" 2>/dev/null) || tmp=""
    if [[ -n $tmp ]]; then
        if LC_ALL=C awk -v f="$fark_line" -v fo="# fark_oncesi\t$fark_oncesi" '
            substr($0, 1, 6) == "# fark" { next }
            { print }
            substr($0, 1, 7) == "# ozet\t" { if (fo != "# fark_oncesi\t") print fo; print f }
        ' "$PLAN_FILE" >"$tmp" 2>/dev/null; then
            chmod 600 "$tmp" 2>/dev/null || true
            mv -- "$tmp" "$PLAN_FILE" 2>/dev/null || rm -f -- "$tmp"
        else
            rm -f -- "$tmp"
        fi
    fi
    rm -f -- "$PLAN_PREV_TMP"
    PLAN_PREV_TMP=""
    echo "  Önceki plana göre fark${fark_oncesi:+ ($fark_oncesi)}: +$eklenen yeni ($(human_bytes "${eklenen_bayt:-0}")), -$cikan çıkan ($(human_bytes "${cikan_bayt:-0}")), $degisen boyutu değişen."
    return 0
}

plan_add() {
    local step=$1 keeper=$2 path=$3 snapshot=$4 sig=${5:-} rec=${6:-}
    local -a fields=()
    IFS=$'\t' read -r -a fields <<<"$snapshot"
    if (( ${#fields[@]} != 8 )); then
        echo "Dosya özeti beklenen biçimde değil, plana yazılmadı: $path" >&2
        return 1
    fi
    if [[ -n $sig || -n $rec ]]; then
        # Sinyal/öneri kuyruğu: sekme/satır sonu içeremez (sabit sözlükten
        # üretilir ama yine de satır biçimini bozmamak için temizlenir).
        sig=${sig//$'\t'/ }; sig=${sig//$'\n'/ }
        rec=${rec//$'\t'/ }; rec=${rec//$'\n'/ }
        printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$step" "$keeper" "$path" "$snapshot" "$sig" "$rec" >>"$PLAN_FILE" || return 1
    else
        printf '%s\t%s\t%s\t%s\n' "$step" "$keeper" "$path" "$snapshot" >>"$PLAN_FILE" || return 1
    fi
    PLAN_COUNT=$((PLAN_COUNT + 1))
}

# Tarama sonucu ana kabukta bir kez saklanır, iki adım aynı anlık görüntüyü
# kullanır. Komut ikamesi alt kabukta çalıştığı için dolum ana kabukta yapılır.
SCAN_FILES=""
SCAN_STATUS=-1  # -1: not run, 0: complete, 2: timed out, 3: failed with possible partial output

scan_home_files() {
    if (( SCAN_STATUS < 0 )); then
        local rc=0
        SCAN_FILES=$(home_files) || rc=$?
        SCAN_STATUS=$rc
    fi
    if [[ -n $SCAN_FILES ]]; then
        printf '%s\n' "$SCAN_FILES"
    fi
    return "$SCAN_STATUS"
}

# Tarama durumunu kullanıcıya anlaşılır bir ifadeyle döner.
scan_status_text() {
    case ${SCAN_STATUS:-0} in
        0) echo "tamamlandı" ;;
        2) echo "zaman aşımı; sonuçlar kısmi olabilir" ;;
        4) echo "dosya sınırına ulaşıldı; sonuçlar kısmi olabilir" ;;
        *) echo "tarama başarısız; sonuçlar kısmi olabilir" ;;
    esac
}

# Tarama kapsamını ve sınırlarını tek satırda özetler; kullanıcı yanlış güven
# duymasın diye eksik kalan noktalar açıkça söylenir.
scan_scope_note() {
    echo "  Tarama kapsamı: HOME altında normal dosyalar; aynı dosya sistemi, en fazla $SCAN_DEPTH dizin derinliği, $SCAN_TIMEOUT s ve $SCAN_MAX_FILES dosya sınırı."
    echo "  Boyut eşiği: en az $(human_bytes "$MIN_FILE_BYTES"); daha küçük dosyalar taramaya dahil değil."
    echo "  Dışarıda: gizli yollar, .git, node_modules, __pycache__, .venv/venv ve diğer dosya sistemleri."
    echo "  Tam takip (gizli/korunan yollar ölçülür ama silinmez; dizin toplamları, yaş ve büyüme): --envanter."
    echo "  Sekme veya satır sonu içeren dosya adları sonuç biçimi nedeniyle atlanır."
    echo "  Tarama durumu: ${SCAN_STATUS_TEXT:-$(scan_status_text)}."
    if (( SCAN_STATUS != 0 )); then
        echo "  UYARI: eksik sonuçlarla dosya listelenmez veya silinmez."
    fi
}

# --- Birebir aynı dosyalar ------------------------------------------------
# Aynı boyutlular ilk+son 64 KB özetiyle gruplanır; her kopya silinmeden hemen
# önce cmp ile birebir doğrulanır, böylece tarama GB'larca veri okumaz, tam okuma
# yalnızca silinen dosyalar için yapılır. Her grupta varsayılan olarak EN ESKİ
# kopya tutulur; kullanıcı tutulacak kopyayı ve silinecekleri numarayla seçer,
# seçim yapılmazsa hiçbir şey silinmez. Sert bağlantılar (nlink>1) gruplanır ama
# silinmez.

# Çıktı: her grup bir satır -> "boyut<TAB>tutulacak<TAB>silinecek1<TAB>..."
dup_groups() {
    local files sized rc=0
    files=$(scan_home_files) || rc=$?
    if (( rc != 0 )); then
        return "$rc"
    fi
    if [[ -z $files ]]; then
        return 0
    fi

    # Kategori filtresi (dup/big): yalnızca seçilen kategoriler.
    if [[ -n $CATEGORY_FILTER ]]; then
        local filtered_files="" fsize fmtime fpath
        while IFS=$'\t' read -r fsize fmtime fpath; do
            [[ -z $fpath ]] && continue
            if category_wanted "$(file_category "$fpath")"; then
                filtered_files+="$fsize"$'\t'"$fmtime"$'\t'"$fpath"$'\n'
            fi
        done <<<"$files"
        files=$filtered_files
        if [[ -z $files ]]; then
            return 0
        fi
    fi

    # Yalnızca boyutunu birden fazla dosyayla paylaşanlar incelenir.
    sized=$(printf '%s\n' "$files" | LC_ALL=C awk -F'\t' '
        { n[$1]++; line[$1] = line[$1] "\n" $0 }
        END { for (s in n) if (n[s] > 1) printf "%s", line[s] }')
    if [[ -z $sized ]]; then
        return 0
    fi

    # Ucuz ön eleme: dosyanın başından ve sonundan SAMPLE_BYTES kadarının özeti;
    # farklı dosyalar burada ayrışır, tam karşılaştırma silme anında cmp ile yapılır.
    # Dosya örnekten küçükse "baş" zaten tüm dosyadır: tek okuma yeter, aynı
    # baytları tail ile ikinci kez okumak gereksizdi.
    local size mtime path sample ino samples="" shortlist
    local -A seen_ino=()
    while IFS=$'\t' read -r size mtime path; do
        if [[ -z $path ]]; then
            continue
        fi
        # Hardlink aynı inode'dur: ikinci adını kopya saymak tasarrufu şişirir
        # (bir adı silmek alan açmaz, makbuz yanıltır). Aynı (dev,inode) bir
        # kez incelenir; ilk ad kalır, gerçek kopya ayrıca yer kaplar.
        ino=$(stat -c '%d:%i' -- "$path" 2>/dev/null || true)
        if [[ -n $ino ]]; then
            if [[ -n ${seen_ino["$ino"]:-} ]]; then
                continue
            fi
            seen_ino["$ino"]=1
        fi
        if [[ ${DUP_HASH:-sample} == full ]]; then
            sample=$(sha256sum -- "$path" 2>/dev/null)
        elif (( size <= SAMPLE_BYTES )); then
            sample=$(head -c "$SAMPLE_BYTES" -- "$path" 2>/dev/null | sha256sum)
        else
            sample=$({ head -c "$SAMPLE_BYTES" -- "$path" 2>/dev/null
                       tail -c "$SAMPLE_BYTES" -- "$path" 2>/dev/null; } | sha256sum)
        fi
        if [[ -z $sample ]]; then
            continue
        fi
        samples+="${sample%% *}"$'\t'"$size"$'\t'"$mtime"$'\t'"$path"$'\n'
    done <<<"$sized"

    shortlist=$(printf '%s' "$samples" | LC_ALL=C awk -F'\t' '
        { n[$1]++; line[$1] = line[$1] "\n" $0 }
        END { for (s in n) if (n[s] > 1) printf "%s", line[s] }')
    if [[ -z $shortlist ]]; then
        return 0
    fi

    printf '%s\n' "$shortlist" | LC_ALL=C sort -t$'\t' -k1,1 -k3,3n | LC_ALL=C awk -F'\t' '
        {
            key = $1
            if (!(key in cnt)) order[++total] = key
            cnt[key]++
            path[key, cnt[key]] = $4
            size[key] = $2
        }
        END {
            for (i = 1; i <= total; i++) {
                k = order[i]
                if (cnt[k] < 2) continue
                out = size[k]
                for (j = 1; j <= cnt[k]; j++) out = out "\t" path[k, j]
                print out
            }
        }'
}

# Her grupta tutulacak kopyayı ve silinecekleri sorar; kuru çalıştırmada
# yalnızca listeler.
dup_prune() {
    local groups rc=0
    if ! require_safe_delete_runtime; then
        FAILED_COUNT=$((FAILED_COUNT + 1))
        RESULTS+=("Birebir aynı dosyalar|başarısız (güvenli silme gereksinimi eksik)")
        return 0
    fi
    # Tarama burada (ana kabukta) doldurulur; 9. adım yeniden taramaz.
    scan_home_files >/dev/null || true
    scan_scope_note
    local _cf
    _cf=$(category_filter_note) || true
    if [[ -n $_cf ]]; then
        printf '  %s\n' "$_cf"
    fi
    groups=$(dup_groups) || rc=$?
    if (( rc == 2 )); then
        echo "  Tarama ${SCAN_TIMEOUT} saniyede tamamlanmadı; bu adım atlandı."
        SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
        RESULTS+=("Birebir aynı dosyalar|atlandı (tarama süresi aşıldı)")
        return 0
    fi
    if (( rc == 4 )); then
        echo "  Tarama dosya sınırına ulaştı (SCAN_MAX_FILES=$SCAN_MAX_FILES); eksik sonuçlarla kopyalar işlenmez. Sınırı SCAN_MAX_FILES ile yükseltebilirsiniz."
        SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
        RESULTS+=("Birebir aynı dosyalar|atlandı (tarama dosya sınırına ulaştı)")
        return 0
    fi
    if (( rc != 0 )); then
        echo "  Ev dizini taraması başarısız oldu; eksik sonuçlarla kopyalar işlenmedi."
        SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
        RESULTS+=("Birebir aynı dosyalar|atlandı (tarama hatası)")
        return 0
    fi
    if [[ -z $groups ]]; then
        if [[ -z $SCAN_FILES ]]; then
            echo "  Tarama kapsamı ve boyut eşiği içinde uygun dosya bulunamadı."
        else
            echo "  Birebir aynı dosya bulunamadı."
        fi
        RESULTS+=("Birebir aynı dosyalar|kopya bulunamadı")
        return 0
    fi

    local size keep rest path potential=0 deleted_here=0
    local groups_seen=0 groups_pruned=0 files_deleted=0 delete_failed=0 candidate snapshot sem_displayed=0
    local snap_home_device snap_home_inode snap_size snap_device snap_inode snap_mtime snap_ctime snap_links i
    local -a rest_list=() deletable=() rest_snapshots=() deletable_snapshots=() pruned_paths=()
    local -a all_list=() all_snapshots=() targets=() target_snapshots=() delete_tokens=()
    local keeper_answer="" keeper_path="" delete_answer="" token
    local -A selected_seen=()

    # Grup listesi FD 3'ten okunur; stdin serbest kalır ki onay istemi terminalden okusun.
    while IFS=$'\t' read -r -u 3 size keep rest; do
        rest_list=()
        IFS=$'\t' read -r -a rest_list <<<"${rest:-}"
        if (( ${#rest_list[@]} == 0 )); then
            continue
        fi

        # Sert bağlantılar silinmez: aynı inode'a başka bir ad kalır, alan da kazanılmaz.
        deletable=()
        deletable_snapshots=()
        for candidate in "${rest_list[@]}"; do
            # Ev dizini dışındaki yollar hiç silinmez (report_big_files ile aynı kural).
            if [[ $candidate != "$HOME"/* ]]; then
                printf '    ev dizini dışında, silinmeyecek: %s\n' "$candidate"
                continue
            fi
            if [[ $DRY_RUN -eq 1 ]]; then
                if [[ ! -f $candidate || -L $candidate ]]; then
                    printf '    artık normal bir dosya değil, silinmeyecek: %s\n' "$candidate"
                    continue
                fi
                if [[ $(stat -c %h -- "$candidate" 2>/dev/null) != 1 ]]; then
                    printf '    sert bağlantı, silinmeyecek: %s\n' "$candidate"
                    continue
                fi
                deletable+=("$candidate")
                continue
            fi
            snapshot=$(snapshot_home_file "$candidate") || continue
            IFS=$'\t' read -r snap_home_device snap_home_inode snap_size snap_device snap_inode snap_mtime snap_ctime snap_links <<<"$snapshot"
            if [[ $snap_size != "$size" ]]; then
                printf '    tarama sonrasında boyutu değişmiş, silinmeyecek: %s\n' "$candidate"
                continue
            fi
            if [[ $snap_links != 1 ]]; then
                printf '    sert bağlantı, silinmeyecek: %s\n' "$candidate"
                continue
            fi
            deletable+=("$candidate")
            deletable_snapshots+=("$snapshot")
        done
        rest_list=("${deletable[@]}")
        rest_snapshots=("${deletable_snapshots[@]}")
        if (( ${#rest_list[@]} == 0 )); then
            continue
        fi

        groups_seen=$((groups_seen + 1))
        potential=$((potential + size * ${#rest_list[@]}))

        all_list=("$keep" "${rest_list[@]}")
        all_snapshots=("" "${rest_snapshots[@]}")

        # Aynı klasörde ≥2 kopya → "aynı klasör" sinyali.
        local -A _klasor_say=() _dup_sig=() _dup_rec=()
        local _kl _kl_dir _ayni _sig _rec
        for _kl in "${all_list[@]}"; do
            _kl_dir=${_kl%/*}
            _klasor_say["$_kl_dir"]=$(( ${_klasor_say["$_kl_dir"]:-0} + 1 ))
        done

        echo
        printf '  Aynı içerik: %s, %s kopya [%s]\n' "$(human_bytes "$size")" "$(( ${#rest_list[@]} + 1 ))" "$(category_label "$(file_category "$keep")")"
        for i in "${!all_list[@]}"; do
            _kl_dir=${all_list[i]%/*}
            _ayni=0
            (( ${_klasor_say["$_kl_dir"]:-0} >= 2 )) && _ayni=1
            _sig=$(candidate_signals "${all_list[i]}" "${#all_list[@]}" "kopya" "$_ayni")
            _rec=$(candidate_recommendation "$_sig")
            _dup_sig["${all_list[i]}"]=$_sig
            _dup_rec["${all_list[i]}"]=$_rec
            if (( i == 0 )); then
                printf '  %2d) %s (en eski) (sinyaller: %s)\n' "$((i + 1))" "${all_list[i]}" "$_sig"
            else
                printf '  %2d) %s (sinyaller: %s)\n' "$((i + 1))" "${all_list[i]}" "$_sig"
            fi
            printf '      Öneri: %s\n' "$_rec"
        done

        if [[ $DRY_RUN -eq 1 ]]; then
            continue
        fi

        # Plan modu: onay sorulmaz, hiçbir şey silinmez. Adaylar ve dosya özetleri
        # plana yazılır; aynı yollar büyük dosya adımında yinelenmez.
        if [[ -n $PLAN_FILE ]]; then
            PLAN_DUP_PATHS["$keep"]=1
            for i in "${!rest_list[@]}"; do
                PLAN_DUP_PATHS["${rest_list[i]}"]=1
                if ! plan_add dup "$keep" "${rest_list[i]}" "${rest_snapshots[i]}" "${_dup_sig[${rest_list[i]}]:-}" "${_dup_rec[${rest_list[i]}]:-}"; then
                    echo "Plan dosyasına yazılamadı: $PLAN_FILE" >&2
                    exit 1
                fi
            done
            continue
        fi

        # Etkileşimli mod: tutulacak kopya ve silinecekler numarayla seçilir.
        # Seçim yapılmazsa (Enter/Enter) hiçbir şey silinmez.
        if (( sem_displayed == 0 )); then
            print_semantics_note_user_file
            sem_displayed=1
        fi
        printf '  Tutulacak kopya numarası (Enter = 1): '
        keeper_answer=""
        IFS= read -r keeper_answer || keeper_answer=""
        keeper_answer=${keeper_answer:-1}
        if [[ ! $keeper_answer =~ ^[0-9]+$ ]] \
            || (( keeper_answer < 1 || keeper_answer > ${#all_list[@]} )); then
            printf '  Geçersiz numara, bu grup atlandı: %s\n' "$keeper_answer"
            log_line "aynı içerik grubu ($(human_bytes "$size")): geçersiz tutulacak seçimi, atlandı"
            continue
        fi
        keeper_path=${all_list[keeper_answer - 1]}

        printf '  Silinecek kopya numaraları, örn. 1,3 (hepsi için "t", hiçbiri için Enter): '
        delete_answer=""
        IFS= read -r delete_answer || delete_answer=""
        if [[ $delete_answer =~ ^[tT]$ ]]; then
            for i in "${!all_list[@]}"; do
                if (( i + 1 != keeper_answer )); then
                    delete_answer+=" $((i + 1))"
                fi
            done
        fi
        # Virgül de ayırıcıdır; yalnızca boşluğa göre bölmek "1,3" girdisini tek
        # parça sayar ve seçilen kopyalar sessizce atlanırdı.
        IFS=$' \t,' read -r -a delete_tokens <<<"$delete_answer"

        targets=()
        target_snapshots=()
        selected_seen=()
        for token in "${delete_tokens[@]}"; do
            if [[ ! $token =~ ^[0-9]+$ ]]; then
                printf '  Geçersiz numara, atlandı: %s\n' "$token"
                continue
            fi
            i=$((token - 1))
            if (( i < 0 || i >= ${#all_list[@]} )); then
                printf '  Aralık dışı numara, atlandı: %s\n' "$token"
                continue
            fi
            if (( i + 1 == keeper_answer )); then
                printf '  Tutulacak kopya silinemez, atlandı: %s\n' "$token"
                continue
            fi
            path=${all_list[i]}
            if [[ -n ${selected_seen[$path]:-} ]]; then
                continue
            fi
            selected_seen[$path]=1
            snapshot=${all_snapshots[i]}
            if [[ -z $snapshot ]]; then
                # Tutulacak kopya değiştirildiğinde eski tutulan kopya da silme
                # adayı olur; özeti ve doğrulaması burada alınır.
                snapshot=$(snapshot_home_file "$path") || continue
                IFS=$'\t' read -r snap_home_device snap_home_inode snap_size snap_device snap_inode \
                    snap_mtime snap_ctime snap_links <<<"$snapshot"
                if [[ $snap_size != "$size" ]]; then
                    printf '    tarama sonrasında boyutu değişmiş, silinmeyecek: %s\n' "$path"
                    continue
                fi
                if [[ $snap_links != 1 ]]; then
                    printf '    sert bağlantı, silinmeyecek: %s\n' "$path"
                    continue
                fi
            fi
            targets+=("$path")
            target_snapshots+=("$snapshot")
        done

        if (( ${#targets[@]} == 0 )); then
            echo "  Hiçbir kopya silinmedi."
            log_line "aynı içerik grubu ($(human_bytes "$size")): kopya seçilmedi"
            record_decision "Birebir aynı dosyalar" hayır
            continue
        fi

        deleted_here=0
        local _ig_dup="${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik/islem-gunlugu-dup.tsv"
        if [[ -z ${_ig_dup_ready:-} ]]; then
            if [[ -r "$_ig_dup" ]] && LC_ALL=C grep -q $'^# durum\tsuruyor$' "$_ig_dup" 2>/dev/null && ! LC_ALL=C grep -q $'^# sonuc\t' "$_ig_dup" 2>/dev/null; then
                echo "    Önceki dup işlem günlüğü yarım kalmış (kesinti): $_ig_dup"
            fi
            islem_gunlugu_baslat "$_ig_dup" "birebir-aynilar" "dup"
            _ig_dup_ready=1
        fi
        for i in "${!targets[@]}"; do
            islem_gunlugu_secildi "$_ig_dup" "dup" "${targets[i]}" "I15:$(_guvenli_bayt_yuk "$size")"
        done
        printf '    İşlem günlüğü: %s\n' "$_ig_dup" 
        for i in "${!targets[@]}"; do
            path=${targets[i]}
            IFS=$'\t' read -r snap_home_device snap_home_inode snap_size snap_device snap_inode \
                snap_mtime snap_ctime snap_links <<<"${target_snapshots[i]}"
            islem_gunlugu_olay "$_ig_dup" "basladi" "dup" "$path" "I14"
            if remove_selected_home_file "$path" "$snap_home_device" "$snap_home_inode" \
                "$snap_size" "$snap_device" "$snap_inode" "$snap_mtime" "$snap_ctime" \
                "$snap_links" "$keeper_path"; then
                pruned_paths+=("$path")
                deleted_here=$((deleted_here + 1))
                files_deleted=$((files_deleted + 1))
                TOTAL_GAIN=$((${TOTAL_GAIN:-0} + size))
                if (( TRASH_MODE == 1 )); then
                    islem_gunlugu_olay "$_ig_dup" "bitti" "dup" "$path" "I10:$(_guvenli_bayt_yuk "$size")"
                else
                    islem_gunlugu_olay "$_ig_dup" "bitti" "dup" "$path" "I9:$(_guvenli_bayt_yuk "$size")"
                fi
            else
                delete_failed=$((delete_failed + 1))
                echo "    Dosya silinmedi: $path" >&2
                islem_gunlugu_olay "$_ig_dup" "hata" "dup" "$path" "I12"
            fi
        done

        if (( deleted_here > 0 )); then
            groups_pruned=$((groups_pruned + 1))
            record_decision "Birebir aynı dosyalar" evet
            log_line "aynı içerik grubu ($(human_bytes "$size")): tutulan $keeper_path, silinen $deleted_here kopya"
        else
            echo "  Hiçbir kopya silinmedi (içerik doğrulanamadı)."
            log_line "aynı içerik grubu ($(human_bytes "$size")): içerik doğrulanamadı, silinmedi"
        fi
    done 3<<<"$groups"

    # Makbuz: silinen kopyaların yolları ikinci kez denetlenir.
    local verified=0 unverified=0
    if (( ${#pruned_paths[@]} > 0 )); then
        IFS=$'\t' read -r verified unverified <<<"$(receipt_verify_paths "${pruned_paths[@]}")"
        printf '  Doğrulama: %s/%s yol artık yok\n' "$verified" "$files_deleted"
        log_line "aynı dosyalar makbuzu: silinen $files_deleted kopya, doğrulanan $verified, başarısız hedef $delete_failed"
    fi
    if (( delete_failed > 0 )); then
        FAILED_COUNT=$((FAILED_COUNT + 1))
    fi

    if [[ -n ${_ig_dup:-} && -r ${_ig_dup:-} ]]; then
        islem_gunlugu_bitir "$_ig_dup" "$([[ $delete_failed -gt 0 ]] && echo yarim || echo tamamlandi)" "silinen=${#pruned_paths[@]} basarisiz=$delete_failed"
        log_line "İşlem günlüğü (dup): $_ig_dup"
    fi
    # Silinen kopyalar paylaşılan taramadan düşülür; büyük dosya listesi taze
    # bir taramanın vereceği sonucu verir.
    if (( ${#pruned_paths[@]} > 0 )); then
        SCAN_FILES=$(LC_ALL=C awk -F'\t' 'NR == FNR { gone[$0] = 1; next } !($3 in gone)' \
            <(printf '%s\n' "${pruned_paths[@]}") <(printf '%s\n' "$SCAN_FILES"))
    fi

    if [[ -n $PLAN_FILE ]]; then
        if (( groups_seen == 0 )); then
            echo "  Plana yazılacak kopya bulunamadı."
        fi
        SUMMARY+=("Birebir aynı dosyalar ($groups_seen grup)|$(human_bytes "$potential")")
        TOTAL_BYTES=$((TOTAL_BYTES + potential))
        return 0
    fi

    if [[ $DRY_RUN -eq 1 ]]; then
        SUMMARY+=("Birebir aynı dosyalar ($groups_seen grup)|$(human_bytes "$potential")")
        SUMMARY_BYTES+=("$potential")
        JSON_ENTRIES+=("{\"name\":\"Birebir aynı dosyalar\",\"estimate_bytes\":$potential,\"estimate\":\"$(human_bytes "$potential")\"}")
        TOTAL_BYTES=$((TOTAL_BYTES + potential))
        return 0
    fi

    if (( groups_pruned > 0 )); then
        OK_COUNT=$((OK_COUNT + 1))
        local failed_note=""
        if (( delete_failed > 0 )); then failed_note="; başarısız $delete_failed hedef"; fi
        RESULTS+=("Birebir aynı dosyalar|başarılı ($groups_pruned/$groups_seen grup, $files_deleted kopya; doğrulama $verified/$files_deleted$failed_note)")
        if (( TRASH_MODE == 1 )); then
            printf '  Çöp kutusu oturumu: %s\n' "$TRASH_SESSION_DIR"
        fi
    else
        SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
        RESULTS+=("Birebir aynı dosyalar|atlandı ($groups_seen grup, silinen kopya yok)")
    fi
}

# --- Büyük dosyalar -------------------------------------------------------
# ~ altındaki en büyük dosyalar bilgi amaçlı listelenir; gerçek modda numarayla
# seçilenler silinir, seçim yapılmazsa hiçbir şeye dokunulmaz. Kuru çalıştırmada
# yalnızca listelenir.
# Büyükten küçüğe "boyut<TAB>yol"; en fazla $BIG_LIST_LIMIT satır.
big_file_list() {
    local files rc=0 filtered
    files=$(scan_home_files) || rc=$?
    if (( rc != 0 )); then
        return "$rc"
    fi
    if [[ -z $files ]]; then
        return 0
    fi
    filtered=""
    while IFS=$'\t' read -r size mtime path; do
        [[ -z $path ]] && continue
        if category_wanted "$(file_category "$path")"; then
            filtered+="$size"$'\t'"$mtime"$'\t'"$path"$'\n'
        fi
    done <<<"$files"
    if [[ -z $filtered ]]; then
        return 0
    fi
    printf '%s' "$filtered" | LC_ALL=C sort -t$'\t' -k1,1nr \
        | LC_ALL=C awk -F'\t' -v limit="$BIG_LIST_LIMIT" 'NR <= limit { print $1 "\t" $3 }'
}

report_big_files() {
    local list rc=0
    if ! require_safe_delete_runtime; then
        FAILED_COUNT=$((FAILED_COUNT + 1))
        RESULTS+=("Büyük dosyalar|başarısız (güvenli silme gereksinimi eksik)")
        return 0
    fi
    scan_home_files >/dev/null || true
    scan_scope_note
    local _cf
    _cf=$(category_filter_note) || true
    if [[ -n $_cf ]]; then
        printf '  %s\n' "$_cf"
    fi
    list=$(big_file_list) || rc=$?
    if (( rc == 2 )); then
        echo "  Tarama ${SCAN_TIMEOUT} saniyede tamamlanmadı; liste gösterilmedi."
        SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
        RESULTS+=("Büyük dosyalar|atlandı (tarama süresi aşıldı)")
        return 0
    fi
    if (( rc == 4 )); then
        echo "  Tarama dosya sınırına ulaştı (SCAN_MAX_FILES=$SCAN_MAX_FILES); liste gösterilmedi. Sınırı SCAN_MAX_FILES ile yükseltebilirsiniz."
        SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
        RESULTS+=("Büyük dosyalar|atlandı (tarama dosya sınırına ulaştı)")
        return 0
    fi
    if (( rc != 0 )); then
        echo "  Ev dizini taraması başarısız oldu; eksik sonuçlarla dosyalar listelenmedi."
        SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
        RESULTS+=("Büyük dosyalar|atlandı (tarama hatası)")
        return 0
    fi
    if [[ -z $list ]]; then
        echo "  $(human_bytes "$MIN_FILE_BYTES") ve üzeri dosya bulunamadı."
        RESULTS+=("Büyük dosyalar|listelendi (dosya yok)")
        return 0
    fi

    local -a sizes=() paths=() snapshots=()
    local size path snapshot snap_home_device snap_home_inode snap_size snap_device snap_inode
    local snap_mtime snap_ctime snap_links written=0 written_bytes=0
    while IFS=$'\t' read -r size path; do
        if [[ -z $path ]]; then
            continue
        fi
        snapshot=""
        if [[ $DRY_RUN -eq 0 ]]; then
            snapshot=$(snapshot_home_file "$path") || continue
            IFS=$'\t' read -r snap_home_device snap_home_inode snap_size snap_device snap_inode snap_mtime snap_ctime snap_links <<<"$snapshot"
            if [[ $snap_size != "$size" ]]; then
                printf '  Tarama sonrasında boyutu değişmiş, listelenmedi: %s\n' "$path"
                continue
            fi
        fi
        sizes+=("$size")
        paths+=("$path")
        snapshots+=("$snapshot")
    done <<<"$list"

    if (( ${#paths[@]} == 0 )); then
        echo "  Güvenli biçimde doğrulanabilecek dosya kalmadı."
        SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
        RESULTS+=("Büyük dosyalar|atlandı (doğrulanacak dosya yok)")
        return 0
    fi

    local i total=0
    local -A _boyut_say=()
    for i in "${!paths[@]}"; do
        _boyut_say["${sizes[i]}"]=$(( ${_boyut_say["${sizes[i]}"]:-0} + 1 ))
    done
    # Aynı boyutta birden fazla aday varsa aynı klasör kontrolü (aynı klasör sinyali).
    local -A _boyut_klasor=() _big_sig_by_path=() _big_rec_by_path=()
    for i in "${!paths[@]}"; do
        _boyut_klasor["${paths[i]%/*}|${sizes[i]}"]=$(( ${_boyut_klasor["${paths[i]%/*}|${sizes[i]}"]:-0} + 1 ))
    done
    for i in "${!paths[@]}"; do
        total=$((total + sizes[i]))
        local _ayni_big=0
        if (( ${_boyut_klasor["${paths[i]%/*}|${sizes[i]}"]:-0} >= 2 )); then
            _ayni_big=1
        fi
        local _big_sig _big_rec
        _big_sig=$(candidate_signals "${paths[i]}" "${_boyut_say["${sizes[i]}"]}" "aynı boyutta aday" "$_ayni_big")
        _big_rec=$(candidate_recommendation "$_big_sig")
        _big_sig_by_path["${paths[i]}"]=$_big_sig
        _big_rec_by_path["${paths[i]}"]=$_big_rec
        printf '  %2d) %10s  [%s] %s (sinyaller: %s)\n' "$((i + 1))" "$(human_bytes "${sizes[i]}")" "$(category_label "$(file_category "${paths[i]}")")" "${paths[i]}" \
            "$_big_sig"
        printf '      Öneri: %s\n' "$_big_rec"
    done

    # Plan modu: listedeki adaylar plana yazılır. dup adımında ele alınan yollar
    # (tutulacak kopya ve silinecek eşleri) burada yinelenmez.
    if [[ -n $PLAN_FILE ]]; then
        for i in "${!paths[@]}"; do
            if [[ -n ${PLAN_DUP_PATHS["${paths[i]}"]:-} ]]; then
                printf '  Kopya adımında ele alındığı için plana yazılmadı: %s\n' "${paths[i]}"
                continue
            fi
            if ! plan_add big - "${paths[i]}" "${snapshots[i]}" "${_big_sig_by_path[${paths[i]}]:-}" "${_big_rec_by_path[${paths[i]}]:-}"; then
                echo "Plan dosyasına yazılamadı: $PLAN_FILE" >&2
                exit 1
            fi
            written=$((written + 1))
            written_bytes=$((written_bytes + sizes[i]))
        done
        printf '  Liste toplamı: %s; %s dosya plan dosyasına yazıldı.\n' \
            "$(human_bytes "$total")" "$written"
        SUMMARY+=("Büyük dosyalar (${written} dosya)|$(human_bytes "$written_bytes")")
        TOTAL_BYTES=$((TOTAL_BYTES + written_bytes))
        return 0
    fi

    echo "  Liste toplamı: $(human_bytes "$total"); bu adım yalnızca bilgi verir."

    if [[ $DRY_RUN -eq 1 ]]; then
        echo "  Kuru çalıştırmada silme istenmez; gerçek modda numarayla seçim sorulur."
        RESULTS+=("Büyük dosyalar|listelendi (${#paths[@]} dosya)")
        return 0
    fi

    print_semantics_note_user_file
    local answer="" token idx
    local -a selected=() tokens=()
    local -A picked=()
    printf "  Silmek için numara(lar), örn. 1,3 (hiçbiri için Enter): "
    IFS= read -r answer || answer=""
    # Virgül de ayırıcıdır: yalnızca boşluğa göre bölmek "1,3,5" girdisini tek
    # parça sayar ve seçilen dosyalar sessizce atlanırdı.
    IFS=$' \t,' read -ra tokens <<<"$answer"
    for token in "${tokens[@]}"; do
        if [[ ! $token =~ ^[0-9]+$ ]]; then
            echo "  Geçersiz numara, atlandı: $token"
            continue
        fi
        idx=$((token - 1))
        if (( idx < 0 || idx >= ${#paths[@]} )); then
            echo "  Aralık dışı numara, atlandı: $token"
            continue
        fi
        if [[ -n ${picked[$idx]:-} ]]; then
            continue
        fi
        picked[$idx]=1
        selected+=("$idx")
    done

    if (( ${#selected[@]} == 0 )); then
        echo "  Hiçbir dosya seçilmedi."
        SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
        RESULTS+=("Büyük dosyalar|atlandı (dosya seçilmedi)")
        log_line "büyük dosyalar: dosya seçilmedi"
        record_decision "Büyük dosyalar" hayır
        return 0
    fi

    local deleted=0 deleted_bytes=0 failed=0
    local -a deleted_paths=()
    local _ig="${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik/islem-gunlugu-big.tsv"
    islem_gunlugu_baslat "$_ig" "buyuk-dosyalar" "big"
    for idx in "${selected[@]}"; do
        islem_gunlugu_secildi "$_ig" "big" "${paths[idx]}" "I15:$(_guvenli_bayt_yuk "${sizes[idx]}")"
    done
    printf '  İşlem günlüğü: %s\n' "$_ig"
    for idx in "${selected[@]}"; do
        path=${paths[idx]}
        IFS=$'\t' read -r snap_home_device snap_home_inode snap_size snap_device snap_inode snap_mtime snap_ctime snap_links \
            <<<"${snapshots[idx]}"
        islem_gunlugu_olay "$_ig" "basladi" "big" "$path" "I14"
        if remove_selected_home_file "$path" "$snap_home_device" "$snap_home_inode" \
            "${sizes[idx]}" "$snap_device" "$snap_inode" "$snap_mtime" "$snap_ctime" "$snap_links"; then
            deleted=$((deleted + 1))
            deleted_bytes=$((deleted_bytes + sizes[idx]))
            deleted_paths+=("$path")
            if (( TRASH_MODE == 1 )); then
                printf '  Çöp kutusuna taşındı: %s\n' "$path"
                islem_gunlugu_olay "$_ig" "bitti" "big" "$path" "I10:$(_guvenli_bayt_yuk "${sizes[idx]}")"
            else
                printf '  Silindi: %s\n' "$path"
                islem_gunlugu_olay "$_ig" "bitti" "big" "$path" "I9:$(_guvenli_bayt_yuk "${sizes[idx]}")"
            fi
        else
            failed=$((failed + 1))
            printf '  Dosya silinmedi: %s\n' "$path" >&2
            islem_gunlugu_olay "$_ig" "hata" "big" "$path" "I12"
        fi
    done

    # Makbuz: silinen yolların gerçekten yok olduğu ikinci kez denetlenir.
    local verified=0 unverified=0
    if (( deleted > 0 )); then
        IFS=$'\t' read -r verified unverified <<<"$(receipt_verify_paths "${deleted_paths[@]}")"
        printf '  Doğrulama: %s/%s yol artık yok\n' "$verified" "$deleted"
    fi
    if (( failed > 0 )); then
        FAILED_COUNT=$((FAILED_COUNT + 1))
    fi
    if (( deleted > 0 )); then
        TOTAL_GAIN=$((${TOTAL_GAIN:-0} + deleted_bytes))
        OK_COUNT=$((OK_COUNT + 1))
        record_decision "Büyük dosyalar" evet
        local failed_note=""
        if (( failed > 0 )); then failed_note="; başarısız $failed hedef"; fi
        RESULTS+=("Büyük dosyalar|başarılı ($deleted dosya, $(human_bytes "$deleted_bytes"); doğrulama $verified/$deleted$failed_note)")
        log_line "büyük dosyalar: silinen $deleted dosya, doğrulanan $verified, başarısız $failed, kazanç $(gain_text "$deleted_bytes")"
        if (( TRASH_MODE == 1 )); then
            printf '  Çöp kutusu oturumu: %s\n' "$TRASH_SESSION_DIR"
        fi
    elif (( failed > 0 )); then
        RESULTS+=("Büyük dosyalar|başarısız (silinemedi)")
        log_line "büyük dosyalar: silinemedi (başarısız $failed)"
    else
        SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
        RESULTS+=("Büyük dosyalar|atlandı (silinemedi)")
        log_line "büyük dosyalar: silinemedi"
    fi
    if [[ -n ${_ig:-} ]]; then
        islem_gunlugu_bitir "$_ig" "$([[ $failed -gt 0 ]] && echo yarim || echo tamamlandi)" "silinen=$deleted basarisiz=$failed secilen=${#selected[@]}"
        log_line "İşlem günlüğü (big): $_ig"
    fi
}

# docker system df insan-okur boyutlarını bayta çeviren ortak AWK gövdesi
# (tahmin ayrıştırması ve imaj ham boyutu aynı kuralı paylaşır).
AWK_DOCKER_TO_BYTES='function to_bytes(s,   num, unit, mult) {
    num = s
    # Virgüllü ondalık (1,5GB) tek virgül varsa nokta sayılır; aksi hâlde
    # "1,5GB" 1 bayt olarak okunurdu. Bilinmeyen birim -1 döner ki çağıran
    # ölçümü "ölçülemedi" sayabilsin.
    if (num !~ /\./) gsub(/,/, ".", num)
    sub(/[^0-9.].*$/, "", num)
    if (num == "") return -1
    unit = s
    sub(/^[0-9.,]+/, "", unit)
    unit = toupper(unit)
    sub(/I?B$/, "", unit)
    mult = 1
    if (unit == "") mult = 1
    else if (unit == "K") mult = 1e3
    else if (unit == "M") mult = 1e6
    else if (unit == "G") mult = 1e9
    else if (unit == "T") mult = 1e12
    else if (unit == "P") mult = 1e15
    else return -1
    return num * mult
}'

measure_docker() {
    # Kuru çalışmada silme öncesi imaj listesini göster; ölçüm çıktısı
    # (stdout) sayısal ayrıştırmaya gittiği için önizleme stderr'e yazılır.
    if (( DRY_RUN == 1 )); then
        docker_imaj_onizleme >&2 || true
    fi
    local estimate
    estimate=$(docker system df -v 2>/dev/null | LC_ALL=C awk "$AWK_DOCKER_TO_BYTES"'
        function age_seconds(p,   n) {
            if (p == "") return -1
            if (p ~ /second/) return 1
            if (p ~ /minute/) return 60
            if (p ~ /hour/) return 3600
            n = 1
            if (match(p, /[0-9]+/)) n = substr(p, RSTART, RLENGTH) + 0
            if (p ~ /day/) return n * 86400
            if (p ~ /week/) return n * 7 * 86400
            if (p ~ /month/) return n * 30 * 86400
            if (p ~ /year/) return n * 365 * 86400
            return -1
        }
        BEGIN { in_cache = 0; old_sum = 0; all_sum = 0 }
        /^Build cache usage:/ { total = to_bytes($4); if (total < 0) exit 1; in_cache = 1; next }
        !in_cache { next }
        NF < 8 { next }
        {
            if ($NF != "true" && $NF != "false") next
            if ($(NF - 1) !~ /^[0-9]+$/) next
            sz = to_bytes($3)
            if (sz < 0) next
            all_sum += sz
            if ($2 == "internal" || $2 == "frontend") next
            date = ""
            for (i = 4; i <= NF - 2; i++) date = date (i == 4 ? "" : " ") $i
            parts = split(date, seg, "ago")
            if (parts < 2) next
            last = seg[parts - 1]
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", last)
            age = age_seconds(last)
            if (age < 0 || age < 7 * 86400) next
            old_sum += sz
        }
        END {
            if (!in_cache) exit 1
            if (total <= 0) { print 0; exit 0 }
            printf "%.0f\n", total
        }
    ') || return 1
    if [[ -z ${estimate:-} ]]; then
        return 1
    fi
    # Kullanılmayan imajların geri kazanılabilir boyutu Docker'ın kendi
    # muhasebesinden alınır (ör. "29.27GB (100%)" → ilk alan). Alınamazsa
    # yalnızca önbellek payı raporlanır; ölçüm yine de geçerlidir.
    local image_bytes=0 image_raw=""
    image_raw=$(docker system df --format '{{if eq .Type "Images"}}{{.Reclaimable}}{{end}}' 2>/dev/null || true)
    if [[ -n $image_raw ]]; then
        image_bytes=$(printf '%s' "$image_raw" | awk '{print $1}' | LC_ALL=C awk "$AWK_DOCKER_TO_BYTES"'
            {
                v = to_bytes($0)
                print (v < 0 ? 0 : v)
            }
        ')
        [[ $image_bytes =~ ^[0-9]+$ ]] || image_bytes=0
    fi
    echo $((estimate + image_bytes))
}

# --- Durum ve sayaçlar ----------------------------------------------------
SUMMARY=()
SUMMARY_BYTES=()
JSON_ENTRIES=()
TOTAL_BYTES=0
RESULTS=()
OK_COUNT=0
SKIPPED_COUNT=0
FAILED_COUNT=0

LOG_FILE=""
TOTAL_GAIN=""

# Döndürme: temizlik.log -> temizlik.log.1 (tek yedek, üzerine yazılır) ve yeni
# günlük boş başlar. Başarısız olursa günlük büyümeye devam eder, çalışma durmaz.
rotate_log() {
    local size
    [[ -n $LOG_FILE && -f $LOG_FILE ]] || return 0
    size=$(wc -c <"$LOG_FILE" 2>/dev/null) || return 0
    [[ $size =~ ^[0-9]+$ ]] || return 0
    (( size >= LOG_MAX_BYTES )) || return 0
    mv -f -- "$LOG_FILE" "$LOG_FILE.1" 2>/dev/null || true
    return 0
}

setup_log() {
    local state_dir
    state_dir=${XDG_STATE_HOME:-$HOME/.local/state}
    LOG_FILE="$state_dir/guvenli-temizlik/temizlik.log"
    if ! mkdir -p "$state_dir/guvenli-temizlik" 2>/dev/null; then
        echo "Uyarı: günlük klasörü oluşturulamadı; günlük tutulmayacak."
        LOG_FILE=""
        return 0
    fi
    rotate_log
    if ! : >>"$LOG_FILE" 2>/dev/null; then
        echo "Uyarı: günlük dosyasına yazılamıyor; günlük tutulmayacak."
        LOG_FILE=""
    fi
    prune_state_budget
    if (( STATE_PRUNED_BYTES > 0 )); then
        echo "Durum bütçesi budaması: $(human_bytes "$STATE_PRUNED_BYTES") açıldı ($STATE_PRUNED_FILES kayıt/dosya)."
        log_line "Durum bütçesi budaması: $(human_bytes "$STATE_PRUNED_BYTES") açıldı ($STATE_PRUNED_FILES kayıt/dosya)."
    fi
}

log_line() {
    if [[ -z $LOG_FILE ]]; then
        return 0
    fi
    printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >>"$LOG_FILE" || true
}

# --- Ayarlar ----------------------------------------------------------------
# Adım günlüğü: düzenli temizlik adımlarının son koşumu (GUI adım kartları bu
# dosyadan beslenir). Sonuç görünür koşulardan yazılır: dry-run, ölçülemeyen
# adım ve "ölçüm arttı" hiçbiri "başarılı" sayılmaz. Yazım hatası koşuyu
# etkilemez (islem_gunlugu_yaz zaten best-effort).
adim_gunlugu_dosyasi() {
    local kok="${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik"
    mkdir -p -- "$kok" 2>/dev/null || true
    printf '%s/islem-gunlugu-adimlar.tsv' "$kok"
}

# Adım günlüğü olayı: $1 durum (basladi|bitti|hata|atlandi), $2 adım kimliği,
# $3 ayrıntı. Zaman damgası betiğin yerel saatiyle buradan basılır.
# Adım günlüğü ayrıntı kodları (5.5, kapalı liste): ayrıntı hücresi serbest
# metin yerine kod + sayısal yük taşır: G<kod>[:<sayı|->[:<sayı|->]].
# '-' ölçülemeyen yük demektir. Kodlar mekanizma adı taşımaz (24.5);
# anlamı yalnızca aşağıdaki tablo ve docs/karar-alani-metotlari.md (M6)
# verir. Okuyucu (arayüz) tanımadığı ayrıntıyı olduğu gibi gösterir.
#   G1 atlandı, ölçülen 0          G4 hata, çıkış kodu + kazanç
#   G2 atlandı, eşik altı (bayt)   G5 hata, ölçüm arttı (kazanç)
#   G3 atlandı, kullanıcı hayır    G6 bitti (kazanç)
#   G7 atlandı, pencere kapalı: araç yok    G8 atlandı, pencere kapalı: yol yok
#   G9 atlandı, pencere kapalı: kaynak yok (10.1 pencere teşhisi, M8)
adim_gunlugu_olay() {
    islem_gunlugu_yaz "$(adim_gunlugu_dosyasi)" "$1" "$2" "$(date '+%Y-%m-%d %H:%M:%S')" "$3"
}

# Kararlar adım kimliğiyle saklanır (dup/big dâhil). Kayıt hiçbir zaman temizliği
# durdurmaz: yazılamazsa sessizce atlanır.
# Karar yazımı flock ile serileştirilir (klasör iziyle aynı şema):
# kabuk budaması ile arayüz eklemesi çakışırsa biri diğerinin kaydını
# ezemez. Kilit dosyası açılamazsa kayıt yine de denenir (en iyi çaba).
record_decision() {
    [[ -d ${DECISIONS_FILE%/*} ]] || mkdir -p -- "${DECISIONS_FILE%/*}" 2>/dev/null || return 0
    if command -v flock >/dev/null 2>&1; then
        ( flock -x 9 || true; _record_decision_yaz "$@" ) 9>"$DECISIONS_FILE.lock"
    else
        _record_decision_yaz "$@"
    fi
    return 0
}

_record_decision_yaz() {
    local label=$1 decision=$2 id
    if ! mkdir -p -- "${DECISIONS_FILE%/*}" 2>/dev/null; then
        return 0
    fi
    if [[ -f $DECISIONS_FILE ]] \
        && (( $(wc -c <"$DECISIONS_FILE" 2>/dev/null || echo 0) > 65536 )); then
        if tail -n 200 -- "$DECISIONS_FILE" >"$DECISIONS_FILE.tmp" 2>/dev/null; then
            mv -f -- "$DECISIONS_FILE.tmp" "$DECISIONS_FILE" 2>/dev/null || true
        else
            rm -f -- "$DECISIONS_FILE.tmp" 2>/dev/null || true
        fi
    fi
    id=$(step_id_for_label "$label") || id=$label
    printf '%s\t%s\t%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$id" "$decision" \
        >>"$DECISIONS_FILE" 2>/dev/null || true
    return 0
}

# Klasör iz kaydı yazar: zaman<TAB>olay<TAB>yol<TAB>kaynak. Olaylar
# geri-alindi|silindi|haric|haric-kaldir. Kayıt temizliği ASLA durdurmaz;
# yazılamazsa sessizce atlanır (record_decision ile aynı sözleşme).
# Yazma flock ile serileştirilir: kabuk ve arayüz aynı anda yazarken
# budama/ekleme birbirinin olayını ezemez (Go tarafında aynı kilit).
iz_kaydi_yaz() {
    local olay=$1 yol=$2 kaynak=$3
    # TSV bütünlüğü: kök dışı / sekme / satır sonu / CR içeren yol yazılmaz.
    [[ $yol == /* && $yol != *$'\t'* && $yol != *$'\n'* && $yol != *$'\r'* ]] || return 0
    [[ -d ${IZLER_FILE%/*} ]] || mkdir -p -- "${IZLER_FILE%/*}" 2>/dev/null || return 0
    if command -v flock >/dev/null 2>&1; then
        ( flock -x 9 || true; _iz_yaz "$olay" "$yol" "$kaynak" ) 9>"$IZLER_FILE.lock"
    else
        _iz_yaz "$olay" "$yol" "$kaynak"
    fi
    return 0
}

# Tek iz satırını ekler (kilit altında ya da kilitsiz). Dosya diğer yerel
# kullanıcılara kapalı oluşturulur; 64 KiB üstünde durum koruyarak budanır.
_iz_yaz() {
    local olay=$1 yol=$2 kaynak=$3
    [[ -e $IZLER_FILE ]] || ( umask 077; : >>"$IZLER_FILE" ) 2>/dev/null
    if [[ -f $IZLER_FILE ]] \
        && (( $(wc -c <"$IZLER_FILE" 2>/dev/null || echo 0) > 65536 )); then
        iz_sikistir || true
    fi
    printf '%s\t%s\t%s\t%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$olay" "$yol" "$kaynak" \
        >>"$IZLER_FILE" 2>/dev/null || true
    return 0
}

# İz dosyasını küçültürken etkin hariç durumunu korur: her anahtar için iki
# izlekten de (elle / geri-alma) son olay + son 100 satır tutulur. Böylece
# eski bir haric/geri-alindi satırı, toplu silme gürültüsü arasında kaybolmaz.
iz_sikistir() {
    # mktemp aynı dizinde 0600 ile oluşturur: sıkıştırılmış dosya da
    # özgün iz dosyası gibi diğer yerel kullanıcılara kapalı kalır.
    local tmp
    tmp=$(mktemp "${IZLER_FILE}.tmp.XXXXXX" 2>/dev/null) || return 1
    LC_ALL=C awk -v home="${HOME%/}" -F'\t' '
        function dizin(p,    n, a, i, out) {
            if (p == "/") return "/"
            sub(/\/+$/, "", p)
            if (p == "") return "/"
            n = split(p, a, "/")
            if (n <= 2) return "/"
            out = a[1]
            for (i = 2; i < n; i++) out = out "/" a[i]
            return out == "" ? "/" : out
        }
        {
            satir[++n] = $0
            if (NF < 3 || $3 !~ /^\//) next
            ev = $2; yol = $3
            if (ev == "haric" || ev == "haric-kaldir") {
                k = yol; sub(/\/+$/, "", k); if (k == "") k = "/"
            } else if (ev == "geri-alindi" || ev == "silindi") {
                k = dizin(yol)
            } else next
            if (substr(k, 1, length(home) + 1) != home "/") next
            if (ev == "haric" || ev == "haric-kaldir") enson_m[k] = n
            if (ev == "geri-alindi" || ev == "silindi" || ev == "haric-kaldir") enson_r[k] = n
        }
        END {
            for (k in enson_m) tut[enson_m[k]] = 1
            for (k in enson_r) tut[enson_r[k]] = 1
            bas = n - 99; if (bas < 1) bas = 1
            for (i = 1; i <= n; i++) if (tut[i] || i >= bas) print satir[i]
        }
    ' "$IZLER_FILE" >"$tmp" 2>/dev/null && mv -f -- "$tmp" "$IZLER_FILE" \
        || rm -f -- "$tmp" 2>/dev/null
}

# Çöp oturumu manifestindeki, karantinası hâlâ duran özgün yolları basar.
# Geri yüklenmiş dosyaların karantina kopyası kaldırıldığı için elenir;
# aksi hâlde ilerideki temizlik, geri alınmış dosyaya sahte `silindi`
# yazıp korumasını düşürürdü.
iz_cop_ozgun_yollar() {
    [[ -r $1/manifest.tsv ]] || return 0
    local _o _q _rest
    while IFS=$'\t' read -r _o _q _rest; do
        [[ $_o == /* ]] || continue
        [[ -e $_q || -L $_q ]] || continue
        printf '%s\n' "$_o"
    done <"$1/manifest.tsv" 2>/dev/null
}

# klasor-izleri.tsv'den güncel hariç dizinleri basar (çıkarım). İki bağımsız
# izlek vardır: elle işaret (haric/haric-kaldir) ve geri-alma koruması
# (geri-alindi/silindi); haric-kaldir ikisini de sıfırlar. Dosya olaylarının
# anahtarı üst dizindir, haric olaylarında yolun kendisidir. Ev dizininin
# kendisi ve üstleri asla anahtar olmaz (tek dosya tüm evi gizlemesin);
# anahtar evin kesin alt dizini olmalıdır.
iz_haric_dizinler() {
    if [[ -e $IZLER_FILE && ! -r $IZLER_FILE ]]; then
        printf 'Uyarı: klasör izleri okunamıyor (%s); hariç koruması uygulanamıyor.\n' "$IZLER_FILE" >&2
        return 0
    fi
    [[ -r $IZLER_FILE ]] || return 0
    LC_ALL=C awk -v home="${HOME%/}" -F'\t' '
        function dizin(p,    n, a, i, out) {
            if (p == "/") return "/"
            sub(/\/+$/, "", p)
            if (p == "") return "/"
            n = split(p, a, "/")
            if (n <= 2) return "/"
            out = a[1]
            for (i = 2; i < n; i++) out = out "/" a[i]
            return out == "" ? "/" : out
        }
        NF >= 3 && $3 ~ /^\// {
            ev = $2; yol = $3
            if (ev == "haric" || ev == "haric-kaldir") {
                k = yol; sub(/\/+$/, "", k); if (k == "") k = "/"
            } else if (ev == "geri-alindi" || ev == "silindi") {
                k = dizin(yol)
            } else next
            if (substr(k, 1, length(home) + 1) != home "/") next
            if (ev == "haric") man[k] = 1
            else if (ev == "haric-kaldir") { man[k] = 0; res[k] = 0 }
            else if (ev == "geri-alindi") res[k] = 1
            else res[k] = 0
        }
        END {
            for (k in man) if (man[k]) print k
            for (k in res) if (res[k] && !(k in man && man[k])) print k
        }
    ' "$IZLER_FILE" 2>/dev/null
}

# Deneme kaydı (21.3): bir --apply koşusunun beklenen/gerçekleşen kazancı
# yan yana kalır. Biçim: zaman<TAB>beklenen_bayt<TAB>gerceklesen_bayt<TAB>hukum
# (boş bayt = ölçülemedi). Hüküm düz karşılaştırmadır; katsayılar sonradan
# değiştirilmez. Dönüş durumu yazım başarısıdır: çağıran, yazılamayan
# kaydı "yazılmış" gibi gösteremez (makbuz satırı yalnız başarıda basılır).
deneme_kaydi_yaz() {
    local beklenen=$1 gerceklesen=$2 hukum=$3 tmp=""
    [[ -d ${DENEMELER_FILE%/*} ]] || mkdir -p -- "${DENEMELER_FILE%/*}" 2>/dev/null || return 1
    if [[ -f $DENEMELER_FILE ]] \
        && (( $(wc -c <"$DENEMELER_FILE" 2>/dev/null || echo 0) > 524288 )); then
        tmp=$(mktemp "${DENEMELER_FILE}.tmp.XXXXXX" 2>/dev/null) || tmp=""
        if [[ -n $tmp ]]; then
            if tail -n 2000 -- "$DENEMELER_FILE" >"$tmp" 2>/dev/null; then
                mv -f -- "$tmp" "$DENEMELER_FILE" 2>/dev/null || rm -f -- "$tmp" 2>/dev/null || true
            else
                rm -f -- "$tmp" 2>/dev/null || true
            fi
        fi
    fi
    printf '%s\t%s\t%s\t%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" \
        "$beklenen" "$gerceklesen" "$hukum" >>"$DENEMELER_FILE" 2>/dev/null || return 1
    return 0
}

# Görünen adı adım kimliğine çevirir ("APT paket önbelleği" -> apt).
step_id_for_label() {
    local entry
    for entry in "${STEP_TABLE[@]}"; do
        if [[ ${entry#*:} == "$1" ]]; then
            printf '%s' "${entry%%:*}"
            return 0
        fi
    done
    return 1
}

# Bilinen bir adım kimliği mi?
known_step_id() {
    local entry
    for entry in "${STEP_TABLE[@]}"; do
        [[ ${entry%%:*} == "$1" ]] && return 0
    done
    return 1
}

# Son 30 gündeki kararlar: "zaman<TAB>adım<TAB>kaç kez".
recent_decisions() {
    local decision=$1 cutoff
    [[ -f $DECISIONS_FILE ]] || return 0
    cutoff=$(date -d '30 days ago' '+%Y-%m-%d %H:%M:%S' 2>/dev/null) || cutoff=""
    LC_ALL=C awk -F'\t' -v want="$decision" -v cutoff="$cutoff" '
        (NF == 3 || NF == 4) && $3 == want && (cutoff == "" || $1 >= cutoff) {
            count[$2]++
            when[$2] = $1
        }
        END { for (id in count) printf "%s\t%s\t%d\n", when[id], id, count[id] }
    ' "$DECISIONS_FILE" | LC_ALL=C sort
}

print_decisions() {
    local decision=$1 rows when label count
    rows=$(recent_decisions "$decision") || rows=""
    if [[ -z $rows ]]; then
        echo "    (son 30 günde yok)"
        return 0
    fi
    while IFS=$'\t' read -r when label count; do
        printf '    %s  %s (%s kez)\n' "$when" "$(step_label "$label")" "$count"
    done <<<"$rows"
}

# Son 30 günde "hayır" denilen ve hâlâ bilinen adım kimlikleri.
declined_step_ids() {
    local when id count out=""
    local -A seen=()
    while IFS=$'\t' read -r when id count; do
        known_step_id "$id" || continue
        [[ -n ${seen[$id]:-} ]] && continue
        seen[$id]=1
        out=${out:+$out }$id
    done < <(recent_decisions hayır)
    printf '%s' "$out"
}

# Yapılandırma dosyasına tek anahtar yazar; diğer satırlar ve yorumlar korunur.
write_config_setting() {
    local key=$1 value=$2 dir tmp
    dir=${CONFIG_FILE%/*}
    if [[ ! -d $dir ]] && ! mkdir -p -- "$dir" 2>/dev/null; then
        echo "  Yapılandırma klasörü oluşturulamadı: $dir" >&2
        return 1
    fi
    tmp=$(mktemp -- "$dir/.guvenli-temizlik.XXXXXX") || {
        echo "  Geçici dosya oluşturulamadı: $dir" >&2
        return 1
    }
    if [[ -f $CONFIG_FILE ]]; then
        LC_ALL=C awk -v key="$key" -v value="$value" '
            {
                if ($0 ~ ("^[[:space:]]*" key "[[:space:]]*=")) {
                    # İlk eşleşmede yaz, sonrakileri düşür: okumada ilk eşleşme
                    # kazanır; kopyalar dosyayı şişirip kafa karıştırırdı.
                    if (!written) {
                        print key "=" value
                        written = 1
                    }
                    next
                }
                print
            }
            END { if (!written) print key "=" value }
        ' "$CONFIG_FILE" >"$tmp" || { rm -f -- "$tmp"; return 1; }
    else
        printf '%s=%s\n' "$key" "$value" >"$tmp" || { rm -f -- "$tmp"; return 1; }
    fi
    if ! mv -f -- "$tmp" "$CONFIG_FILE"; then
        rm -f -- "$tmp"
        echo "  Yapılandırma yazılamadı: $CONFIG_FILE" >&2
        return 1
    fi
    return 0
}

# "Hayır" denilen adımları kalıcı ATLA listesine ekler (var olanları korur).
add_persistent_skips() {
    local ids=$1 existing="" merged="" entry
    if [[ -f $CONFIG_FILE ]]; then
        existing=$(LC_ALL=C awk -F'=' '$1 == "ATLA" { sub(/^[^=]*=/, ""); print; exit }' "$CONFIG_FILE")
    fi
    for entry in ${existing//,/ } $ids; do
        [[ -n $entry ]] || continue
        merged=${merged:+$merged }$entry
    done
    merged=$(parse_step_list ATLA "$merged") || return 1
    write_config_setting ATLA "$merged"
}

# Yapılandırmadaki ATLA listesi, tek boşlukla ayrılmış adım kimlikleri olarak.
current_skip_ids() {
    local entry out=""
    local _atla=${ATLA:-}
    for entry in ${_atla//,/ }; do
        [[ -n $entry ]] || continue
        out=${out:+$out }$entry
    done
    printf '%s' "$out"
}

# ATLA listesini numaralı olarak yazar; --ayarlar ekranından seçim yapılabilir.
print_skip_list() {
    local entry i=1
    for entry in $(current_skip_ids); do
        printf '  %2d) %s\n' "$i" "$(step_label "$entry")"
        i=$((i + 1))
    done
}

# Numaralı ATLA listesinden seçilenleri çıkarır; "t" tüm listeyi sıfırlar.
# Liste boşalırsa yapılandırmaya ATLA boş yazılır (anahtar silinmez, yorumlar korunur).
remove_persistent_skips() {
    local answer=$1 ids entry out="" token
    local -a entries=()
    local -A drop=()
    ids=$(current_skip_ids)
    if [[ -z $ids ]]; then
        echo '  Kalıcı atlama listesi zaten boş.'
        return 0
    fi
    read -ra entries <<<"$ids"
    if [[ $answer == [tT] ]]; then
        for entry in "${entries[@]}"; do
            drop[$entry]=1
        done
    else
        for token in ${answer//,/ }; do
            if [[ ! $token =~ ^[0-9]+$ ]] || (( token < 1 || token > ${#entries[@]} )); then
                printf '  Aralık dışı numara, atlandı: %s\n' "$token" >&2
                continue
            fi
            drop[${entries[token - 1]}]=1
        done
    fi
    if (( ${#drop[@]} == 0 )); then
        echo '  Hiçbir adım çıkarılmadı.'
        return 0
    fi
    for entry in "${entries[@]}"; do
        [[ -n ${drop[$entry]:-} ]] && continue
        out=${out:+$out }$entry
    done
    if ! write_config_setting ATLA "$out"; then
        return 1
    fi
    ATLA=$out
    if [[ -z $out ]]; then
        echo '  Kalıcı atlama listesi sıfırlandı.'
    else
        printf '  Kalan kalıcı atlanan adımlar: %s\n' "${out// /, }"
    fi
    return 0
}

# Ayarlar ekranı: --ayarlar ile açılır; temizlik yapmaz, yalnızca ayar/geçmiş
# gösterir ve yapılandırma dosyasını günceller.
settings_menu() {
    local choice="" value bytes ids
    while true; do
        section "AYARLAR"
        if [[ -f $CONFIG_FILE ]]; then
            printf '  Yapılandırma dosyası: %s\n' "$CONFIG_FILE"
        else
            printf '  Yapılandırma dosyası: %s (henüz yok)\n' "$CONFIG_FILE"
        fi
        if [[ -n ${CONFIG_UNKNOWN_KEYS:-} ]]; then
            printf '  UYARI: yapılandırmada tanınmayan anahtarlar (okunmaz): %s\n' "$(config_unknown_note)"
        fi
        printf '  Dosya eşiği (MIN_FILE_BYTES): %s — daha küçük dosyalar önerilmez (0 = sınır yok)\n' \
            "$(human_bytes "$MIN_FILE_BYTES")"
        printf '  Büyük dosya listesi (BIG_LIST_LIMIT): %s\n' "$BIG_LIST_LIMIT"
        printf '  Tarama derinliği (SCAN_DEPTH): %s, süre sınırı (SCAN_TIMEOUT): %s s, dosya sınırı (SCAN_MAX_FILES): %s\n' \
            "$SCAN_DEPTH" "$SCAN_TIMEOUT" "$SCAN_MAX_FILES"
        printf '  Envanter eşiği (ENVANTER_MIN_BYTES): %s, liste (ENVANTER_LIMIT): %s, geçmiş görüntü (ENVANTER_HISTORY): %s\n' \
            "$(human_bytes "$ENVANTER_MIN_BYTES")" "$ENVANTER_LIMIT" "$ENVANTER_HISTORY"
        printf '  Envanter büyüme uyarı eşiği (ENVANTER_ALERT_BYTES): %s (0 = kapalı), masaüstü bildirimi (ENVANTER_BILDIRIM): %s\n' \
            "$(human_bytes "$ENVANTER_ALERT_BYTES")" "$ENVANTER_BILDIRIM"
        printf '  Keşif büyüme uyarı eşikleri (KESIF_ALERT_BYTES): %s, (KESIF_ALERT_PCT): %%%s\n' \
            "$(human_bytes "${KESIF_ALERT_BYTES:-2147483648}")" "${KESIF_ALERT_PCT:-50}"
        printf '  Günlük sınırı (LOG_MAX_BYTES): %s\n' "$(human_bytes "$LOG_MAX_BYTES")"
        printf '  Durum bütçesi (DURUM_MAX_BYTES): %s, tarihsel kayıt yaşı (DURUM_MAX_AGE_DAYS): %s gün — şu anki durum: %s\n' \
            "$(human_bytes "$DURUM_MAX_BYTES")" "$DURUM_MAX_AGE_DAYS" "$(human_bytes "$(state_usage_bytes)")"
        if [[ -n $(current_skip_ids) ]]; then
            echo '  Kalıcı atlanan adımlar (ATLA):'
            print_skip_list
        else
            echo "  Kalıcı atlanan adımlar (ATLA): yok"
        fi
        echo
        echo '  Son 30 günde "hayır" dediğin adımlar:'
        print_decisions hayır
        echo '  Son 30 günde "evet" dediğin adımlar:'
        print_decisions evet
        printf '  Çöp kutusu kapasitesi: boyut %s, oturum %s (0 = sınırsız)\n' "$(human_bytes "$TRASH_MAX_BYTES")" "$TRASH_MAX_SESSIONS"
        echo
        echo "  1) Yalnızca büyük öğeler gösterilsin (dosya eşiğini ayarla)"
        echo "  2) Hayır dediğim adımları bir daha sorma (ATLA'ya ekle)"
        echo "  3) ATLA listesinden adım çıkar / listeyi sıfırla"
        echo "  4) Karar geçmişini temizle"
        echo "  5) Çöp kutusunu temizle (${TRASH_RETENTION_DAYS} günden eski oturumlar)"
        echo "  6) Çöp kutusu kapasitesini yönet (azami boyut/oturum)"
        echo "  7) Korunan yolları yönet (KORUNAN)"
        echo "  8) Keşif büyüme uyarı eşiklerini yönet"
        echo "  9) Çıkış"
        printf '  Seçim [9]: '
        choice=""
        IFS= read -r choice || choice=""
        choice=${choice:-9}
        case $choice in
            1)
                printf '  Yeni eşik (ör. 100M, 1G, 0 = sınır yok): '
                value=""
                IFS= read -r value || value=""
                if [[ -z $value ]]; then
                    continue
                fi
                if ! bytes=$(parse_size "$value"); then
                    echo "  Geçersiz boyut: $value" >&2
                    continue
                fi
                if write_config_setting MIN_FILE_BYTES "$bytes"; then
                    MIN_FILE_BYTES=$bytes
                    printf '  Dosya eşiği %s olarak kaydedildi.\n' "$(human_bytes "$bytes")"
                fi
                ;;
            2)
                ids=$(declined_step_ids)
                if [[ -z $ids ]]; then
                    echo '  Son 30 günde "hayır" dediğin bir adım yok.'
                    continue
                fi
                if add_persistent_skips "$ids"; then
                    ATLA=$(LC_ALL=C awk -F'=' '$1 == "ATLA" { sub(/^[^=]*=/, ""); print; exit }' "$CONFIG_FILE")
                    printf '  Kalıcı olarak atlanacak adımlar: %s\n' "${ATLA:+${ATLA// /, }}"
                fi
                ;;
            3)
                if [[ -z $(current_skip_ids) ]]; then
                    echo '  Kalıcı atlama listesi zaten boş.'
                    continue
                fi
                printf '  Çıkarılacak numaralar, örn. 1,3 (tümünü sıfırlamak için "t", vazgeçmek için Enter): '
                value=""
                IFS= read -r value || value=""
                if [[ -z $value ]]; then
                    continue
                fi
                remove_persistent_skips "$value" || true
                ;;
            4)
                if [[ -f $DECISIONS_FILE ]]; then
                    if : >"$DECISIONS_FILE" 2>/dev/null; then
                        echo '  Karar geçmişi temizlendi.'
                    else
                        echo "  Karar geçmişi temizlenemedi: $DECISIONS_FILE" >&2
                    fi
                else
                    echo '  Karar geçmişi zaten boş.'
                fi
                ;;
            5)
                root="${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik/cop-kutusu"
                if [[ -d $root ]]; then
                    trash_cleanup "$root" || true
                else
                    echo '  Çöp kutusu kökü bulunamadı.'
                fi
                ;;
            6)
                printf '  Azami çöp kutusu boyutu (ör. 100M, 1G, 0 = sınırsız): '
                value=""
                IFS= read -r value || value=""
                if [[ -n $value ]]; then
                    if [[ $value == 0 ]]; then
                        bytes=0
                    else
                        if ! bytes=$(parse_size "$value"); then
                            echo "  Geçersiz boyut: $value" >&2
                            bytes=""
                        fi
                    fi
                    if [[ -n ${bytes+x} && -n $bytes ]]; then
                        if write_config_setting TRASH_MAX_BYTES "$bytes"; then
                            TRASH_MAX_BYTES=$bytes
                            printf '  Azami çöp kutusu boyutu %s olarak kaydedildi.\n' "$(human_bytes "$bytes")"
                        fi
                    fi
                fi
                printf '  Azami çöp kutusu oturum sayısı (0 = sınırsız): '
                value=""
                IFS= read -r value || value=""
                if [[ -n $value ]]; then
                    if [[ ! $value =~ ^[0-9]+$ ]]; then
                        echo "  Geçersiz sayı: $value" >&2
                    else
                        if (( value < 0 || value > 100000 )); then
                            echo "  Aralık dışı: $value" >&2
                        else
                            if write_config_setting TRASH_MAX_SESSIONS "$value"; then
                                TRASH_MAX_SESSIONS=$value
                                printf '  Azami çöp kutusu oturum sayısı %s olarak kaydedildi.\n' "$value"
                            fi
                        fi
                    fi
                fi
                root="${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik/cop-kutusu"
                if [[ -d $root ]]; then
                    prune_trash_capacity "$root" || true
                else
                    echo '  Çöp kutusu kökü bulunamadı.'
                fi
                ;;
            7)
                printf '  Korunan yollar (boşluk/virgülle ayrılmış, boş bırakırsanız temizlenir):\n'
                printf '  Mevcut: %s\n' "${KORUNAN:-yok}"
                printf '  Yeni liste (Enter = değiştirme): '
                value=""
                IFS= read -r value || value=""
                if [[ -z $value ]]; then
                    continue
                fi
                if [[ $value == "-" || $value == "temizle" ]]; then
                    value=""
                fi
                if write_config_setting KORUNAN "$value"; then
                    KORUNAN=$value
                    if [[ -z $value ]]; then
                        echo '  Korunan yollar listesi temizlendi.'
                    else
                        printf '  Korunan yollar kaydedildi: %s\n' "$value"
                    fi
                fi
                ;;
            8)
                printf '  Büyüme eşiği baytı (ör. 2G, 500M; mevcut: %s): ' "$(human_bytes "${KESIF_ALERT_BYTES:-2147483648}")"
                value=""
                IFS= read -r value || value=""
                if [[ -n $value ]]; then
                    if ! bytes=$(parse_size "$value"); then
                        echo "  Geçersiz boyut: $value" >&2
                    elif write_config_setting KESIF_ALERT_BYTES "$bytes"; then
                        KESIF_ALERT_BYTES=$bytes
                        printf '  Büyüme eşiği %s olarak kaydedildi.\n' "$(human_bytes "$bytes")"
                    fi
                fi
                printf '  Yüzde eşiği, 0-100 (mevcut: %s): ' "${KESIF_ALERT_PCT:-50}"
                value=""
                IFS= read -r value || value=""
                if [[ -n $value ]]; then
                    if [[ ! $value =~ ^[0-9]+$ ]] || (( value > 100 )); then
                        echo "  Geçersiz yüzde: $value" >&2
                    elif write_config_setting KESIF_ALERT_PCT "$value"; then
                        KESIF_ALERT_PCT=$value
                        printf '  Yüzde eşiği %%%s olarak kaydedildi.\n' "$value"
                    fi
                fi
                ;;
            9 | q | Q)
                return 0
                ;;
            *)
                printf '  Geçersiz seçim: %s\n' "$choice" >&2
                ;;
        esac
    done
}

# --- Sinyal yönetimi ------------------------------------------------------
# Ctrl-C / SIGTERM'de yarım kalan iş sessizce bitmesin: hangi adımda kesildiği
# stderr'e ve günlüğe yazılır; çıkış kodu 130 (SIGINT) ya da 143 (SIGTERM) olur.
CURRENT_STEP=""

on_signal() {
    local signal=$1 code=$2
    echo >&2
    if [[ -n $CURRENT_STEP ]]; then
        echo "Kesildi ($signal); kesilen adım: $CURRENT_STEP" >&2
        log_line "=== Kesildi ($signal); adım: $CURRENT_STEP ==="
    else
        echo "Kesildi ($signal)." >&2
        log_line "=== Kesildi ($signal) ==="
    fi
    exit "$code"
}

trap 'on_signal SIGINT 130' INT
trap 'on_signal SIGTERM 143' TERM

gain_text() {
    if [[ -z ${1:-} ]]; then
        echo "ölçülemedi"
        return 0
    fi
    printf '%s (%s bayt)' "$(human_bytes "$1")" "$1"
}

# Seçim dışı bırakılan adım: sorulmaz, işlem yapılmaz; özette "seçilmedi" görünür.
skip_step() {
    local label
    label=$(step_label "$1")
    SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
    if [[ $DRY_RUN -eq 1 || -n $PLAN_FILE ]]; then
        SUMMARY+=("$label|seçilmedi")
        SUMMARY_BYTES+=("0")
        JSON_ENTRIES+=("{\"name\":\"$label\",\"estimate_bytes\":0,\"estimate\":\"seçilmedi\"}")
    else
        RESULTS+=("$label|seçilmedi (--sadece/--atla)")
        log_line "$label: seçilmedi (--sadece/--atla)"
    fi
}

# Listeleme işlevinin ürettiği dizinlerden biri var mı? (varsa 0 döner;
# işlev çıktısı yoksa/başarısızsa 1 — yol penceresi kapalı sayılır ve
# kökün geçersizliği ayrıca kaynak olarak sorulur.)
_pencere_dizin_var_mi() {
    local d
    while IFS= read -r d; do
        [[ -d $d ]] && return 0
    done < <("$1" 2>/dev/null)
    return 1
}

# Docker daemon'ına sınırlı yoklama: asılı kalan bir daemon koşuyu
# sonsuza dek bekletmesin diye 5 sn ile sınırlanır (timeout yoksa düz
# çağrı — önceki davranış). Dağıtım önbilgisi de bu kapıdan geçer.
# npm'in yapılandırılmış önbellek dizini var mı? Yalnızca yol
# yoklamasında, varsayılan dizin bulunamadığında sorulur. ÖNEMLİ:
# `npm config get cache` ÇAĞRILMAZ — npm, günlük dizinini başlatırken
# önbellek dizinini sessizce OLUŞTURUR; yoklama, yokluğunu sınadığı
# yolu varmış gibi gösterirdi (ve kuru çalışmada ev dizinine yazardı).
# Onun yerine yan-etkisiz adaylar yoklanır: NPM_CONFIG_CACHE ortamı ve
# çalışma dizininden yukarı .npmrc cache= satırları. Aday bulamamak
# kesin hüküm değildir (npm'in tam çözümlemesi yinelenmez); bulunan
# aday pencereyi açık tutar ve adım eski soru yoluna döner — yanlış
# kapanma, yanlış açılmaya yeğdir (G8 hard-skip'i geri alınamaz işi
# atlar; açık pencere en fazla sorar).
_npm_yapilandirilmis_onbellek_var_mi() {
    [[ -n ${NPM_CONFIG_CACHE:-} && -d $NPM_CONFIG_CACHE ]] && return 0
    local d=${PWD:-.} v=""
    while [[ -n $d ]]; do
        if [[ -f $d/.npmrc ]]; then
            v=$(sed -n 's/^[[:space:]]*cache[[:space:]]*=[[:space:]]*//p' "$d/.npmrc" 2>/dev/null | tail -n 1 | sed 's/[[:space:]]*$//') || v=""
            v=${v//\"/}; v=${v//\'/}
            v=${v/#\~/$HOME}
            [[ -n $v && -d $v ]] && return 0
        fi
        [[ $d == "/" ]] && break
        d=${d%/*}
        [[ -z $d ]] && d="/"
    done
    return 1
}

docker_erisim_var_mi() {
    if command -v timeout >/dev/null 2>&1; then
        timeout 5 docker info >/dev/null 2>&1
    else
        docker info >/dev/null 2>&1
    fi
}

# Pencere koşulu teşhisi (10.1, M8): adımın uygulanabilirliği değerlendirme
# aracının, hedef yolun ve dış koşulun (kaynağın) aynı anda açık olmasına
# bağlıdır. Kapalı pencereyi adlandırır; tümü açıksa boş döner. Çıktı:
# "<kod>\t<insan ayrıntısı>" — kod yalnız kayıt sınıfıdır (G7/G8/G9),
# ayrıntı konsol ve günlüğe insan dilinde gider.
#   arac    gerekli araç PATH'te yok
#   yol     hedef yol (dizin) yok — var olan ama boş dizinin ölçülen 0'ından
#           (G1) ayrıdır; yokluk kanıtı dizin yoklamasıdır
#   kaynak  dış koşul kapalı: docker daemon'ına ulaşılamıyor, sudo yok ya da
#           HOME/XDG önbellek kökü geçersiz
# Öncelik: araç → yol → kaynak. XDG adımlarında kök geçersizse dizin listesi
# zaten üretilemez; yanlış "yol yok" yerine kaynak sorulur.
# Teşhis yalnız o anda yoklanabilen olgulara dayanır; davranıştan mekanizma
# çıkarılmaz. pycache'te yol penceresi ev dizini taraması gerektirdiğinden
# (--pahalı sözü: onaydan önce taranmaz) sorgulanmaz; yalnız HOME kaynağı
# teşhis edilir.
pencere_teshisi() {
    local step=$1
    case $step in
        apt)
            # do_apt `apt clean`/`apt autoclean` çalıştırır; apt-get tek
            # başına pencereyi açmaz (teşhis, temizlik adımının gerçekten
            # çağırdığı ikiliyi yoklar).
            command -v apt >/dev/null 2>&1 || { printf 'arac\tapt bulunamadı\n'; return 0; }
            [[ -d /var/cache/apt/archives ]] || { printf 'yol\t/var/cache/apt/archives yok\n'; return 0; }
            command -v sudo >/dev/null 2>&1 || printf 'kaynak\tsudo bulunamadı\n' ;;
        journal)
            command -v journalctl >/dev/null 2>&1 || { printf 'arac\tjournalctl bulunamadı\n'; return 0; }
            [[ -d /var/log/journal || -d /run/log/journal ]] || { printf 'yol\tgünlük dizini yok (/var/log/journal, /run/log/journal)\n'; return 0; }
            command -v sudo >/dev/null 2>&1 || printf 'kaynak\tsudo bulunamadı\n' ;;
        tmpfiles)
            command -v systemd-tmpfiles >/dev/null 2>&1 || { printf 'arac\tsystemd-tmpfiles bulunamadı\n'; return 0; }
            command -v sudo >/dev/null 2>&1 || printf 'kaynak\tsudo bulunamadı\n' ;;
        npm)
            command -v npm >/dev/null 2>&1 || { printf 'arac\tnpm bulunamadı\n'; return 0; }
            # Yol yoklaması yapılandırılmış önbelleği de yoklar:
            # varsayılan dizin yoksa NPM_CONFIG_CACHE ve .npmrc
            # adayları da sorulur — yapılandırılmış önbellek,
            # varsayılan yok diye atlanmaz (ölçüm yolu aynı
            # npm_cache_dir'dir; temizlik npm'in etkin yapılandırmasına
            # gider, teşhis de onu yoklar; yoklama npm'i çağırmaz).
            if [[ ! -d "$(npm_cache_dir)" ]] \
                && { [[ -z ${NPM_CONFIG_CACHE:-} || ! -d $NPM_CONFIG_CACHE ]] \
                    && ! _npm_yapilandirilmis_onbellek_var_mi; }; then
                printf 'yol\tnpm önbellek dizini yok\n'
            fi ;;
        docker)
            command -v docker >/dev/null 2>&1 || { printf 'arac\tdocker bulunamadı\n'; return 0; }
            docker_erisim_var_mi || printf 'kaynak\tdocker daemon\x27ına ulaşılamıyor\n' ;;
        pip|cache|browsercache)
            # Kökün kendisi geçersizse kaynak sayılır (yanlış "yol yok"
            # yerine): HOME yokluğu ya da açıkça tanımlı XDG_CACHE_HOME'un
            # var olmaması. Geçerli HOME'da varsayılan .cache kökünün
            # olmaması ise hedef dizinlerin yokluğudur (yol) — kök yokken
            # soru zaten dizin listesine iner.
            local kok=""
            kok=$(xdg_cache_base 2>/dev/null) || { printf 'kaynak\tHOME/XDG önbellek kökü geçersiz\n'; return 0; }
            if [[ -n ${XDG_CACHE_HOME:-} ]]; then
                [[ -d $kok ]] || { printf 'kaynak\tHOME/XDG önbellek kökü geçersiz\n'; return 0; }
            else
                [[ -d ${HOME:-} ]] || { printf 'kaynak\tHOME bulunamadı\n'; return 0; }
            fi
            case $step in
                pip) _pencere_dizin_var_mi python_cache_dirs || printf 'yol\tpip/uv önbellek dizini yok\n' ;;
                cache) _pencere_dizin_var_mi regenerable_cache_dirs || printf 'yol\tönbellek dizini yok\n' ;;
                browsercache) _pencere_dizin_var_mi browser_cache_dirs || printf 'yol\ttarayıcı önbellek dizini yok\n' ;;
            esac ;;
        pycache)
            [[ -n ${HOME:-} && -d $HOME ]] || printf 'kaynak\tHOME bulunamadı\n' ;;
        crash)
            [[ -d /var/crash ]] || { printf 'yol\t/var/crash yok\n'; return 0; }
            command -v sudo >/dev/null 2>&1 || printf 'kaynak\tsudo bulunamadı\n' ;;
        coredump)
            [[ -d /var/lib/systemd/coredump ]] || { printf 'yol\t/var/lib/systemd/coredump yok\n'; return 0; }
            command -v sudo >/dev/null 2>&1 || printf 'kaynak\tsudo bulunamadı\n' ;;
        oldlogs)
            command -v find >/dev/null 2>&1 || { printf 'arac\tfind bulunamadı\n'; return 0; }
            command -v du >/dev/null 2>&1 || { printf 'arac\tdu bulunamadı\n'; return 0; }
            [[ -d /var/log ]] || { printf 'yol\t/var/log yok\n'; return 0; }
            command -v sudo >/dev/null 2>&1 || printf 'kaynak\tsudo bulunamadı\n' ;;
        aptlists)
            command -v find >/dev/null 2>&1 || { printf 'arac\tfind bulunamadı\n'; return 0; }
            [[ -d /var/lib/apt/lists ]] || { printf 'yol\t/var/lib/apt/lists yok\n'; return 0; }
            command -v sudo >/dev/null 2>&1 || printf 'kaynak\tsudo bulunamadı\n' ;;
    esac
    return 0
}

# Pencere kodunun insan dili etiketi (konsol/günlük cümleleri; kayıt kodu
# G7/G8/G9'dur ve anlamını yalnız tablo verir — M6/M8 disiplini).
pencere_etiketi() {
    case $1 in
        arac) printf 'araç yok' ;;
        yol) printf 'yol yok' ;;
        kaynak) printf 'kaynak yok' ;;
        *) printf 'pencere kapalı' ;;
    esac
}

# clean_step <ad> <ölçüm fn> <onay metni> <not> <ölçüm dayanağı> <temizlik fn> [--pahalı]
# Ölçüm onaydan ÖNCE yapılır: boyut 0 B ise boş yere sorulmaz. Ölçüm pahalıysa
# (ör. ev dizinini tarayan find) "--pahalı" verilir: ölçüm yalnızca onaydan sonra
# çalışır, reddedilen adımda tarama yapılmaz; adım her zaman sorulur.
clean_step() {
    local name=$1 measure=$2 prompt=$3 note=$4 basis=$5 clean=$6
    # Adım günlüğü STEP_TABLE kimliğiyle yazılır (GUI haritası öyle eşler);
    # eşleşme bulunamazsa etiket yedeği kullanılır.
    local step_id=""
    step_id=$(step_id_for_label "$name" 2>/dev/null || true)
    [[ -n $step_id ]] || step_id=$name
    # Pencere teşhisi (10.1) ölçümden önce sorulur: kapalı pencere boş yere
    # ölçüm/onay üretmez; atlama nedeni kayıtlı kodla (G7/G8/G9) yazılır ve
    # ölçülen 0 (G1) ile karışmaz. Ayrıntı insan dilindedir.
    local pencere="" pencere_kod="" pencere_ayrinti=""
    pencere=$(pencere_teshisi "$step_id" 2>/dev/null || true)
    if [[ -n $pencere ]]; then
        pencere_kod=${pencere%%$'\t'*}
        pencere_ayrinti=${pencere#*$'\t'}
        [[ $pencere_ayrinti == "$pencere" ]] && pencere_ayrinti=""
    fi
    local defer=0
    if [[ ${7:-} == "--pahalı" ]]; then
        defer=1
    fi
    local measure_out="" bytes="" dynamic_note=""
    if [[ -z $pencere ]] && (( defer == 0 || DRY_RUN == 1 )); then
        measure_out=$("$measure") || measure_out=""
        bytes=${measure_out%%$'\t'*}
        if [[ $measure_out == *$'\t'* ]]; then
            dynamic_note=${measure_out#*$'\t'}
        fi
    fi
    if [[ $DRY_RUN -eq 1 ]]; then
        if [[ -n $pencere ]]; then
            # Pencere kapalı: tahmin "0 B" değildir — adımın
            # uygulanabilirliği yoktur. Konsol satırı pencereyi açıkça
            # söyler; özet satırı ölçülemedi kalır (tahmin yok), kayıt
            # günlüğe yazılmaz.
            printf '  Kuru çalıştırma: %s atlanırdı (pencere kapalı: %s%s).\n' \
                "$name" "$(pencere_etiketi "$pencere_kod")" \
                "${pencere_ayrinti:+ — $pencere_ayrinti}"
            SUMMARY+=("$name|ölçülemedi")
            SUMMARY_BYTES+=("")
            JSON_ENTRIES+=("{\"name\":\"$name\",\"estimate_bytes\":null,\"estimate\":\"ölçülemedi\"}")
            return 0
        fi
        echo "  Kuru çalıştırma: $name temizlenirdi (işlem yapılmadı)."
        if [[ -z $bytes ]]; then
            echo "  Tahmini kazanç: ölçülemedi"
            SUMMARY+=("$name|ölçülemedi")
            SUMMARY_BYTES+=("")
            JSON_ENTRIES+=("{\"name\":\"$name\",\"estimate_bytes\":null,\"estimate\":\"ölçülemedi\"}")
        else
            printf '  Tahmini kazanç: %s\n' "$(human_bytes "$bytes")"
            TOTAL_BYTES=$((TOTAL_BYTES + bytes))
            SUMMARY+=("$name|$(human_bytes "$bytes")")
            SUMMARY_BYTES+=("$bytes")
            JSON_ENTRIES+=("{\"name\":\"$name\",\"estimate_bytes\":$bytes,\"estimate\":\"$(human_bytes "$bytes")\"}")
        fi
        local note_text=${dynamic_note:-$note}
        if [[ -n $note_text ]]; then
            echo "  Not: $note_text"
        fi
        return 0
    fi

    echo
    echo "======================================"
    echo "$name"
    echo "======================================"
    local _sem_id="" _sem=""
    _sem_id=$(step_id_for_label "$name" 2>/dev/null || true)
    if [[ -n $_sem_id ]]; then
        _sem=$(step_semantics "$_sem_id" 2>/dev/null || true)
    fi
    if [[ -n $_sem ]]; then
        printf '  Semantik: %s
' "$_sem"
    fi

    # Pencere kapalıysa adım sorulmadan atlanır; hangi pencerenin kapalı
    # olduğu kayıtlı kodla (G7 araç / G8 yol / G9 kaynak) yazılır. Kod
    # mekanizma adı taşımaz; ayrıntı insan dilinde yalnız olguyu söyler
    # (örn. "sudo bulunamadı"), kayıt sınıfını büyütmez.
    if [[ -n $pencere ]]; then
        local pencere_detay_kod=""
        case $pencere_kod in
            arac) pencere_detay_kod=G7 ;;
            yol) pencere_detay_kod=G8 ;;
            kaynak) pencere_detay_kod=G9 ;;
        esac
        printf '  Atlandı: pencere kapalı (%s%s).\n' \
            "$(pencere_etiketi "$pencere_kod")" \
            "${pencere_ayrinti:+ — $pencere_ayrinti}"
        SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
        RESULTS+=("$name|atlandı (pencere kapalı: $(pencere_etiketi "$pencere_kod")${pencere_ayrinti:+ — $pencere_ayrinti})")
        log_line "$name: atlandı (pencere kapalı: $(pencere_etiketi "$pencere_kod")${pencere_ayrinti:+ — $pencere_ayrinti})"
        adim_gunlugu_olay "atlandi" "$step_id" "$pencere_detay_kod"
        return 0
    fi

    # Boyut biliniyorsa karar ondan verilir: temizlenecek bir şey yoksa boş yere
    # sorulmaz. Ölçülemediyse (boş çıktı) sormak doğrudur.
    if [[ $bytes =~ ^[0-9]+$ ]]; then
        if (( bytes == 0 )); then
            echo "  Temizlenecek bir şey yok (0 B); sorulmadı."
            SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
            RESULTS+=("$name|atlandı (temizlenecek bir şey yok)")
            log_line "$name: 0 B, sorulmadı"
            adim_gunlugu_olay "atlandi" "$step_id" "G1"
            if [[ $DRY_RUN -eq 1 ]]; then
                JSON_ENTRIES+=("{\"name\":\"$name\",\"estimate_bytes\":0,\"estimate\":\"0 B\"}")
            fi
            return 0
        fi
        if (( MIN_BYTES > 0 && bytes < MIN_BYTES )); then
            printf '  %s var; --min eşiğinin (%s) altında, sorulmadı.\n' \
                "$(human_bytes "$bytes")" "$(human_bytes "$MIN_BYTES")"
            SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
            RESULTS+=("$name|atlandı (eşik altı: $(human_bytes "$bytes"))")
            log_line "$name: $(human_bytes "$bytes"), --min altı, sorulmadı"
            adim_gunlugu_olay "atlandi" "$step_id" "G2:$bytes"
            if [[ $DRY_RUN -eq 1 ]]; then
                JSON_ENTRIES+=("{\"name\":\"$name\",\"estimate_bytes\":$bytes,\"estimate\":\"$(human_bytes "$bytes")\"}")
            fi
            return 0
        fi
        printf '  Ölçülen: %s\n' "$(human_bytes "$bytes")"
    fi

    # Kesinti mesajı hangi adımda kalındığını söyleyebilsin diye işaretlenir.
    CURRENT_STEP=$name
    if [[ $DRY_RUN -eq 0 ]]; then
        adim_gunlugu_olay "basladi" "$step_id" ""
    fi
    if confirm "$prompt"; then
        local before="" after="" gain="" status=0 status_text="" basis_text=""
        if [[ -n $measure_out ]]; then
            before=$bytes
        else
            measure_out=$("$measure") || measure_out=""
            before=${measure_out%%$'\t'*}
        fi
        if [[ $measure_out == *$'\t'* ]]; then basis_text=${measure_out#*$'\t'}; fi
        "$clean" || status=$?
        measure_out=$("$measure") || measure_out=""
        after=${measure_out%%$'\t'*}
        if [[ $measure_out == *$'\t'* ]]; then basis_text=${measure_out#*$'\t'}; fi
        if [[ -n $before && -n $after ]]; then
            if (( after <= before )); then
                gain=$((before - after))
            else
                gain=0
            fi
            if [[ -n $TOTAL_GAIN ]]; then
                TOTAL_GAIN=$((TOTAL_GAIN + gain))
            else
                TOTAL_GAIN=$gain
            fi
        fi
        if [[ $status -eq 0 ]]; then
            OK_COUNT=$((OK_COUNT + 1))
            status_text="başarılı"
        else
            FAILED_COUNT=$((FAILED_COUNT + 1))
            status_text="başarısız (çıkış kodu $status)"
            echo "HATA: \"$name\" adımı başarısız oldu (çıkış kodu $status). Sonraki adımlara geçiliyor."
        fi
        # Kazancın niteliği: temizlik adımları önce/sonra ölçümüyle belirlenir;
        # Docker adımı silinecek toplamlar üzerinden ölçüm yapar.
        # Makbuz: önce/sonra ham baytlarıyla yazılır ki "kazanç 0" sessizce
        # ölçüm artışını ya da ölçülememeyi gizlemesin.
        local receipt=""
        if [[ $before =~ ^[0-9]+$ && $after =~ ^[0-9]+$ ]]; then
            receipt="önce $(human_bytes "$before"), sonra $(human_bytes "$after"), kazanç $(gain_text "${gain:-}")"
            if (( after > before )); then
                receipt+=" (ölçüm arttı)"
            fi
        fi
        RESULTS+=("$name|$status_text; kazanç: $(gain_text "${gain:-}")${receipt:+; $receipt}")
        log_line "$name: $status_text, kazanç $(gain_text "$gain"), ölçüm: ${basis_text:-$basis}${before:+ , önce ${before}B}${after:+ , sonra ${after}B}"
        if [[ -n $receipt ]]; then
            printf '  Makbuz: %s\n' "$receipt"
        fi
        if [[ $status -ne 0 ]]; then
            adim_gunlugu_olay "hata" "$step_id" "G4:$status:${gain:--}"
        elif [[ $after =~ ^[0-9]+$ && $before =~ ^[0-9]+$ ]] && (( after > before )); then
            adim_gunlugu_olay "hata" "$step_id" "G5:${gain:--}"
        elif [[ -n $before && -n $after ]]; then
            adim_gunlugu_olay "bitti" "$step_id" "G6:${gain:--}"
        else
            adim_gunlugu_olay "bitti" "$step_id" "G6:-"
        fi
        record_decision "$name" evet
    else
        SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
        RESULTS+=("$name|atlandı")
        echo "Atlandı."
        log_line "$name: atıldı"
        if [[ $DRY_RUN -eq 0 ]]; then
            adim_gunlugu_olay "atlandi" "$step_id" "G3"
        fi
        record_decision "$name" hayır
    fi
    CURRENT_STEP=""
}

# Çalışma öncesi bağımlılık kontrolü: eksik temel araçlar tüm adımları etkiler;
# eksik adım-özel araçlar ilgili adımı atlatır. Uyarılar stderr'e gider.
check_dependencies() {
    local missing=() tool
    for tool in find du awk sort sha256sum cmp stat df timeout rm; do
        command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
    done
    if (( ${#missing[@]} > 0 )); then
        echo "UYARI: temel araçlar eksik: ${missing[*]}" >&2
        echo "Bazı adımlar eksik veya hatalı sonuç verebilir." >&2
    fi
}

# sudo gerektiren adımlar için ön kontrol: sudo yoksa adım, anlaşılmaz bir
# "command not found" çıktısı yerine açık bir mesajla başarısız olur.
require_sudo() {
    if ! command -v sudo >/dev/null 2>&1; then
        echo "sudo bulunamadı; bu adım yönetici yetkisi gerektiriyor." >&2
        return 1
    fi
}

do_apt() {
    require_sudo || return 1
    if ! command -v apt >/dev/null 2>&1 && ! command -v apt-get >/dev/null 2>&1; then
        echo "apt/apt-get bulunamadı." >&2
        return 1
    fi
    local status=0
    sudo apt clean || status=1
    sudo apt autoclean || status=1
    return $status
}

do_journal() {
    require_sudo || return 1
    if ! command -v journalctl >/dev/null 2>&1; then
        echo "journalctl bulunamadı." >&2
        return 1
    fi
    sudo journalctl --vacuum-time=14d
}

do_tmpfiles() {
    require_sudo || return 1
    if ! command -v systemd-tmpfiles >/dev/null 2>&1; then
        echo "systemd-tmpfiles bulunamadı." >&2
        return 1
    fi
    sudo systemd-tmpfiles --clean
}

do_npm() {
    npm cache clean --force
}

# Sistem tanılama artıkları: çökme raporları ve çekirdek dökümleri.
# Yalnızca bu dizinlerin içeriği silinir; dizinlerin kendileri korunur.
measure_crash() {
    if [[ -d /var/crash ]]; then
        size_of_paths /var/crash
    else
        echo 0
    fi
}

do_crash() {
    require_sudo || return 1
    [[ -d /var/crash ]] || return 0
    local status=0 f
    local -a items=()
    shopt -s nullglob
    items=(/var/crash/*)
    shopt -u nullglob
    for f in "${items[@]}"; do
        if [[ -e $f || -L $f ]]; then
            sudo rm -rf -- "$f" || status=1
        fi
    done
    return $status
}

measure_coredump() {
    if [[ -d /var/lib/systemd/coredump ]]; then
        size_of_paths /var/lib/systemd/coredump
    else
        echo 0
    fi
}

do_coredump() {
    require_sudo || return 1
    [[ -d /var/lib/systemd/coredump ]] || return 0
    local status=0 f
    local -a items=()
    shopt -s nullglob
    items=(/var/lib/systemd/coredump/*)
    shopt -u nullglob
    for f in "${items[@]}"; do
        if [[ -e $f || -L $f ]]; then
            sudo rm -rf -- "$f" || status=1
        fi
    done
    return $status
}

# Rotasyonlu eski günlükler: sıkışık arşivler (.gz/.xz/.bz2), numaralı kopyalar
# (.1, .2.gz) ve tarihli kopyalar (-YYYYAAAAGGG[.gz]). Güncel günlük dosyalarına
# ve journald kayıtlarına (journal adımı) dokunulmaz.
old_log_files() {
    [[ -d /var/log ]] || return 0
    find /var/log -maxdepth 1 -type f \( \
        -name '*.gz' -o -name '*.xz' -o -name '*.bz2' -o \
        -name '*.[0-9]' -o -name '*.[0-9].gz' -o \
        -name '*-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]' -o \
        -name '*-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9].gz' \
    \) -print0 2>/dev/null
}

measure_oldlogs() {
    local path total=0 bytes found=0
    while IFS= read -r -d '' path; do
        bytes=$(du_bytes "$path") || bytes=""
        if [[ $bytes =~ ^[0-9]+$ ]]; then
            total=$((total + bytes))
            found=1
        fi
    done < <(old_log_files)
    if (( found == 0 )); then
        echo 0
        return 0
    fi
    echo "$total"
}

do_oldlogs() {
    require_sudo || return 1
    local status=0 path
    local -a files=()
    while IFS= read -r -d '' path; do
        files+=("$path")
    done < <(old_log_files)
    if (( ${#files[@]} == 0 )); then
        return 0
    fi
    sudo rm -f -- "${files[@]}" || status=1
    return $status
}

# APT paket listeleri: kurulu paketler etkilenmez, apt update yeniler.
measure_aptlists() {
    if [[ -d /var/lib/apt/lists ]]; then
        size_of_paths /var/lib/apt/lists
    else
        echo 0
    fi
}

do_aptlists() {
    require_sudo || return 1
    [[ -d /var/lib/apt/lists ]] || return 0
    sudo find /var/lib/apt/lists -mindepth 1 -delete
}

# Silme öncesi imaj envanteri: yerelde üretilmiş imajlar geri getirilemez;
# kayıt, hangi imajların silindiğini sonradan görünür kılar.
docker_imaj_envanter_kaydet() {
    local dizin="${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik"
    mkdir -p "$dizin" || return 0
    local dosya tmp
    dosya="$dizin/docker-imajlar-$(date +%s).txt"
    tmp=$(mktemp "$dizin/.docker-imajlar-tmp-XXXXXX" 2>/dev/null) || return 0
    {
        echo "# guvenli-temizlik docker imaj envanteri: $(date '+%F %T')"
        echo "# Korunan imajlar (DOCKER_KORU_IMAJLAR): ${DOCKER_KORU_IMAJLAR:-yok}"
        docker images
        echo
        docker images --digests
    } >"$tmp" 2>/dev/null || { rm -f -- "$tmp"; return 0; }
    chmod 600 "$tmp" 2>/dev/null || true
    mv -f -- "$tmp" "$dosya" 2>/dev/null || { rm -f -- "$tmp"; return 0; }
    echo "İmaj envanteri kaydedildi: $dosya"
    # Son 10 kaydı tut; eskileri sil. (Yaş/bütçe budaması ayrıca prune_state_budget ile uygulanır.)
    ls -t "$dizin"/docker-imajlar-*.txt 2>/dev/null | tail -n +11 |
        while IFS= read -r eski; do rm -f -- "$eski"; done
    return 0
} 


# İmajları durumlarıyla listeler: <kimlik>\t<referans>\t<boyut>\t<durum>,
# durum silinecek|korunan|konteyner. Aynı imajın birden çok etiketi tek satır
# sayılır (ilk etiket gösterilir); silme de imaj başına bir kez yapılır.
# Önizleme ile silme döngüsü bu listeyi paylaşır: gösterilen silinir.
docker_imaj_listesi() {
    local -A korunan=() kullanilan=() gorulen=()
    local ref kimlik cid koru_liste=${DOCKER_KORU_IMAJLAR:-}
    koru_liste=${koru_liste//,/ }
    for ref in $koru_liste; do
        kimlik=$(docker image inspect -f '{{.Id}}' "$ref" 2>/dev/null) || continue
        korunan["$kimlik"]=1
    done
    for cid in $(docker ps -aq 2>/dev/null); do
        kimlik=$(docker inspect -f '{{.Image}}' "$cid" 2>/dev/null) || continue
        kullanilan["$kimlik"]=1
    done
    local imaj repo etiket boyut durum referans
    while read -r imaj repo etiket boyut; do
        [[ -n $imaj && -z ${gorulen["$imaj"]:-} ]] || continue
        gorulen["$imaj"]=1
        durum=silinecek
        if [[ -n ${korunan["$imaj"]:-} ]]; then
            durum=korunan
        elif [[ -n ${kullanilan["$imaj"]:-} ]]; then
            durum=konteyner
        fi
        referans="$repo:$etiket"
        [[ $repo == '<none>' ]] && referans='(etiketsiz)'
        printf '%s\t%s\t%s\t%s\n' "$imaj" "$referans" "$boyut" "$durum"
    done < <(docker images --format '{{.ID}} {{.Repository}} {{.Tag}} {{.Size}}' 2>/dev/null)
}

# Silinecek/korunan imajları listeler; kuru çalışmada ve silme öncesi aynı
# çıktı görünür, korunanlar [korunuyor] imiyle işaretlenir.
docker_imaj_onizleme() {
    local imaj referans boyut durum
    local -a silinecekler=() korunanlar=()
    local n_konteyner=0
    while IFS=$'\t' read -r imaj referans boyut durum; do
        case $durum in
            silinecek) silinecekler+=("$referans ($boyut)") ;;
            korunan) korunanlar+=("$referans ($boyut) [korunuyor]") ;;
            konteyner) n_konteyner=$((n_konteyner + 1)) ;;
        esac
    done < <(docker_imaj_listesi)
    if (( ${#silinecekler[@]} > 0 )); then
        echo "Silinecek kullanılmayan imajlar (${#silinecekler[@]}):"
        printf '  %s\n' "${silinecekler[@]}"
    else
        echo "Silinecek kullanılmayan imaj yok."
    fi
    if (( ${#korunanlar[@]} > 0 )); then
        echo "Koruma listesindeki imajlar (${#korunanlar[@]}):"
        printf '  %s\n' "${korunanlar[@]}"
    fi
    if (( n_konteyner > 0 )); then
        echo "Konteynere bağlı imajlar ($n_konteyner) silinmez."
    fi
    echo "Build cache'in tamamı da temizlenecek (docker builder prune -a -f)."
}

# -f olmadan Docker ikinci kez onay ister; betik zaten kendi onayını aldığı için
# bu, temizliği ikinci bir soruda asılı bırakıyordu.
do_docker() {
    # Kullanılmayan imajlar gerektiğinde yeniden indirilir; konteynere bağlı
    # imajlar ve DOCKER_KORU_IMAJLAR listesindekiler silinmez, volume'lara
    # hiç dokunulmaz. Toplu prune yerine imajlar tek tek silinir ki koruma
    # listesi uygulanabilsin. Önizleme listesi silme döngüsüyle aynıdır.
    local status=0
    docker_imaj_envanter_kaydet || true
    docker_imaj_onizleme
    local imaj referans boyut durum
    while IFS=$'\t' read -r imaj referans boyut durum; do
        [[ $durum == silinecek ]] || continue
        docker rmi -f "$imaj" || status=$?
    done < <(docker_imaj_listesi)
    echo "Build cache temizleniyor (tümü): docker builder prune -a -f"
    docker builder prune -a -f || status=$?
    return "$status"
}

# --- Plan yaşam döngüsü özeti ----------------------------------------------
# Plan üstbilgisine kalıcı özet yazılır: durum (yazildi/yarim/uygulandi/
# eskimis) ve son koşunun sayımları. Her --apply başında durum=yarim
# (kesinti kanıtı) ve sonunda kesin durum yazılır; eski satırlar değiştirilir,
# diğer satırlar bayt bayt korunur. Özet yazılamazsa uyarılır, uygulama sürer.
PLAN_SUM_RUNS=0
PLAN_SUM_SATIR=0
PLAN_SUM_SILINEN=0
PLAN_SUM_ESKI=0
PLAN_SUM_ATLAN=0
PLAN_SUM_HATA=0

plan_summary_read() {
    local line f kv
    PLAN_SUM_RUNS=0; PLAN_SUM_SATIR=0; PLAN_SUM_SILINEN=0
    PLAN_SUM_ESKI=0; PLAN_SUM_ATLAN=0; PLAN_SUM_HATA=0
    # Özet yalnız başlık bölgesindedir (yazıcı ilk satırlara yazar);
    # gövdedeki sahte "# ozet" yaşam döngüsü sayısını şişiremez (fuzz bulgusu).
    line=$(LC_ALL=C awk -F'\t' 'NR <= 10 && $1 == "# ozet" { print; exit }' "$1" 2>/dev/null) || line=""
    [[ -n $line ]] || return 0
    local -a fields=()
    IFS=$'\t' read -r -a fields <<<"$line"
    for f in "${fields[@]:1}"; do
        case $f in
            kosu=*) PLAN_SUM_RUNS=${f#kosu=} ;;
            satir=*) PLAN_SUM_SATIR=${f#satir=} ;;
            silinen=*) PLAN_SUM_SILINEN=${f#silinen=} ;;
            eski=*) PLAN_SUM_ESKI=${f#eski=} ;;
            atlan=*) PLAN_SUM_ATLAN=${f#atlan=} ;;
            hata=*) PLAN_SUM_HATA=${f#hata=} ;;
        esac
    done
    for kv in "$PLAN_SUM_RUNS" "$PLAN_SUM_SATIR" "$PLAN_SUM_SILINEN" "$PLAN_SUM_ESKI" "$PLAN_SUM_ATLAN" "$PLAN_SUM_HATA"; do
        [[ $kv =~ ^[0-9]{1,15}$ ]] || { PLAN_SUM_RUNS=0; PLAN_SUM_SATIR=0; PLAN_SUM_SILINEN=0; PLAN_SUM_ESKI=0; PLAN_SUM_ATLAN=0; PLAN_SUM_HATA=0; return 0; }
    done
}

plan_summary_write() {
    # $1 dosya $2 durum $3 satir $4 silinen $5 eski $6 atlan $7 hata $8 kosu
    local tmp durum_line ozet_line
    tmp=$(mktemp "$(dirname -- "$1")/.plan-ozet.XXXXXX" 2>/dev/null) || return 1
    durum_line="# durum: $2"
    ozet_line=$(printf '# ozet\tkosu=%s\tsatir=%s\tsilinen=%s\teski=%s\tatlan=%s\thata=%s\tzaman=%s' "$8" "$3" "$4" "$5" "$6" "$7" "$(date '+%Y-%m-%d %H:%M:%S')")
    if ! awk -v d="$durum_line" -v o="$ozet_line" '
        substr($0, 1, 9) == "# durum: " { next }
        $0 == "# ozet" || substr($0, 1, 7) == "# ozet\t" { next }
        !done && (substr($0, 1, 8) == "created\t" || substr($0, 1, 5) == "home\t") { print; print d; print o; done = 1; next }
        NR == 1 && !done { print d; print o; done = 1 }
        { print }
        END { if (!done) { print d; print o } }
    ' "$1" >"$tmp"; then
        rm -f -- "$tmp"
        return 1
    fi
    chmod 600 "$tmp" 2>/dev/null || true
    mv -- "$tmp" "$1"
}

# --- İşlem günlüğü (transaction journal) -----------------------------------
# Apply/temizlik öncesi seçilen yolları ve her adımın sonucunu küçük bir
# TSV günlüğüne yazar. Kesinti sonrası "nerede kaldı, ne silindi, ne kaldı"
# sorusuna bu dosya yanıt verir. Append-only: her olay ayrı satırdır; son
# olay yolun durumunu belirler.
islem_gunlugu_yolu() {
    # $1: plan dosyası ya da bağlam adı
    printf '%s.islem.tsv' "$1"
}

# Hash zinciri (Madde 15): her olay satırının ardından
# "# zincir<TAB>sıra<TAB>hash<TAB>önceki" satırı yazılır; hash =
# sha256(önceki_hash + TAB + olay_satırı). Günlük kurcalanırsa (satır
# değiştirme/ekleme/silme) zincir denetimi bunu yakalar. Olay satırlarının
# biçimi değişmez; kurtarma desenleri (# durum/# sonuc) etkilenmez.
ZINCIR_GENESIS="guvenli-temizlik-zincir-v1"

islem_gunlugu_yaz() {
    # $1: günlük dosyası, kalanlar: sekmeyle birleştirilecek alanlar
    local dosya=$1
    shift
    local satir="" alan
    for alan in "$@"; do
        # sekme/yeni satır taşımayı önle (tek satır = tek kayıt)
        alan=${alan//$'\t'/ }
        alan=${alan//$'\n'/ }
        if [[ -z $satir ]]; then satir=$alan; else satir="$satir"$'\t'"$alan"; fi
    done
    # Zincir önceki durumu dosyadan türetilir (gizli süreç durumu yok):
    # her olayın ardından bir "# zincir" satırı gelir; son zincir satırı
    # dosyanın son birkaç satırı içindedir.
    local _onceki=$ZINCIR_GENESIS _sira=0 _son=""
    if [[ -r $dosya ]]; then
        _son=$(tail -n 4 -- "$dosya" 2>/dev/null | LC_ALL=C grep $'^# zincir\t' | tail -n 1) || true
    fi
    if [[ -n $_son ]]; then
        IFS=$'\t' read -r _t _sira _onceki _ <<<"$_son"
        [[ $_sira =~ ^[0-9]+$ ]] || { _sira=0; _onceki=$ZINCIR_GENESIS; }
    fi
    printf '%s\n' "$satir" >>"$dosya" 2>/dev/null || true
    _sira=$((_sira + 1))
    local _hash=""
    if command -v sha256sum >/dev/null 2>&1; then
        _hash=$(printf '%s\t%s' "$_onceki" "$satir" | sha256sum 2>/dev/null | cut -d' ' -f1)
    fi
    if [[ -n $_hash ]]; then
        printf '# zincir\t%s\t%s\t%s\n' "$_sira" "$_hash" "$_onceki" >>"$dosya" 2>/dev/null || true
    fi
}

# Günlük zincirini yeniden hesaplayıp doğrular. Çıktı: "ok:<olay sayısı>"
# ya da "bozuk:<satır no>"; dönüş kodu 0/1.
islem_gunlugu_zincir_dogrula() {
    local dosya=$1 zonceki=$ZINCIR_GENESIS sira=0 satirno=0 bekleyen="" var_mi=0
    [[ -r $dosya ]] || { echo "bozuk:0"; return 1; }
    local line _t seq h pprev beklenen
    while IFS= read -r line || [[ -n $line ]]; do
        satirno=$((satirno + 1))
        if [[ $line == '# zincir'* ]]; then
            IFS=$'\t' read -r _t seq h pprev <<<"$line"
            beklenen=$(printf '%s\t%s' "$zonceki" "$bekleyen" | sha256sum 2>/dev/null | cut -d' ' -f1)
            if [[ $seq != $((sira + 1)) || $h != "$beklenen" || $pprev != "$zonceki" ]]; then
                echo "bozuk:$satirno"
                return 1
            fi
            zonceki=$h
            sira=$((sira + 1))
            bekleyen=""
            var_mi=0
        else
            bekleyen=$line
            var_mi=1
        fi
    done <"$dosya"
    if (( var_mi == 1 )); then
        echo "bozuk:$satirno"
        return 1
    fi
    echo "ok:$sira"
    return 0
}

islem_gunlugu_baslat() {
    # $1: günlük dosyası  $2: plan/kaynak yolu  $3: bağlam (plan|cop-kutusu|...)
    local dosya=$1 kaynak=$2 baglam=$3
    mkdir -p -- "$(dirname -- "$dosya")" 2>/dev/null || true
    : >"$dosya" 2>/dev/null || true
    chmod 600 "$dosya" 2>/dev/null || true
    islem_gunlugu_yaz "$dosya" "# islem-gunlugu" "$STATE_SCHEMA_VERSION"
    islem_gunlugu_yaz "$dosya" "# kaynak" "$kaynak"
    islem_gunlugu_yaz "$dosya" "# baglam" "$baglam"
    islem_gunlugu_yaz "$dosya" "# baslangic" "$(date '+%Y-%m-%d %H:%M:%S')"
    islem_gunlugu_yaz "$dosya" "# durum" "suruyor"
}

# İşlem günlüğü ayrıntı kodları (10.1 sonrası M9, kapalı liste): ayrıntı
# hücresi I<kod>[:<bayt|->] taşır; '-' ölçülemeyen bayt yüküdür. Kodlar
# mekanizma adı taşımaz (24.5); anlamı yalnız aşağıdaki tablo ve
# docs/karar-alani-metotlari.md (M9) verir. Okuyucular (CLI göster /
# arayüz metni) kodu insan dili etikete çevirir; eski serbest metin
# ayrıntı (örn. "plandan_sonra_degismis") aynen gösterilir.
#   I1 atlandı, kök dışında              I9 bitti, silindi (bayt)
#   I2 atlandı, ev dizini dışında        I10 bitti, çöp kutusuna taşındı (bayt)
#   I3 atlandı, tutulan ev dışında       I11 bitti, dizin kaldırıldı
#   I4 atlandı, tutulan yok              I12 hata, silinemedi
#   I5 atlandı, tutulan olarak işaretli  I13 hata, geçersiz plan satırı
#   I6 atlandı, doğrulanamadı            I14 başladı, silme
#   I7 atlandı, plandan sonra değişmiş   I15 seçildi (bayt)
#   I8 atlandı, dizin boş değil
# Bayt yükü sayı değilse '-' yazılır: bozuk yük "ölçülemedi"dir, uydurma
# sayı değildir.
_guvenli_bayt_yuk() {
    if [[ ${1:-} =~ ^[0-9]+$ ]]; then
        printf '%s' "$1"
    else
        printf '%s' '-'
    fi
}

islem_gunlugu_secildi() {
    # $1: günlük dosyası  $2: adım  $3: yol  $4: ayrıntı (isteğe bağlı)
    islem_gunlugu_yaz "$1" "secildi" "$2" "$3" "${4:-}"
}

islem_gunlugu_olay() {
    # $1: günlük dosyası  $2: durum (basladi|bitti|atlandi|hata)
    # $3: adım  $4: yol  $5: ayrıntı
    islem_gunlugu_yaz "$1" "$2" "$3" "$4" "${5:-}"
}

islem_gunlugu_bitir() {
    # $1: günlük dosyası  $2: sonuç durumu  $3: özet metni
    islem_gunlugu_yaz "$1" "# sonuc" "$2" "$(date '+%Y-%m-%d %H:%M:%S')" "${3:-}"
}

# Günlüğü insan-okur özetler. Çıkış: her zaman 0 (bilgi amaçlı).
islem_gunlugu_ozet() {
    local dosya=$1
    [[ -r $dosya ]] || return 0
    LC_ALL=C awk -F'\t' '
        function emit(p, st, step, detail) {
            if (p == "") return
            # ayrıntıda sekme kalmışsa birleştir
            gsub(/\t/, " ", detail)
            print st "\t" step "\t" p "\t" detail
        }
        $1 == "# durum" { gdurum=$2 }
        $1 == "# sonuc" { sdurum=$2; ssum=$4; for(i=5;i<=NF;i++) ssum=ssum " " $i }
        $1 == "# baslangic" { bas=$2 }
        $1 == "# kaynak" { kaynak=$2 }
        $1 == "# baglam" { baglam=$2 }
        $1 == "secildi" { p=$3; if(!(p in seen)){ order[++n]=p; seen[p]=1 } step[p]=$2; if(!(p in st)) { st[p]="bekliyor"; detail[p]=$4 } }
        $1 == "basladi" || $1 == "bitti" || $1 == "atlandi" || $1 == "hata" {
            p=$3; if(!(p in seen)){ order[++n]=p; seen[p]=1 } step[p]=$2; st[p]=$1; detail[p]=$4; for(i=5;i<=NF;i++) detail[p]=detail[p] " " $i
        }
        END {
            bitti=0; atlandi=0; hata=0; bekliyor=0; kesintide=0
            for(i=1;i<=n;i++){ p=order[i]; s=st[p]
                if(s=="bitti") bitti++
                else if(s=="atlandi") atlandi++
                else if(s=="hata") hata++
                else if(s=="basladi") { kesintide++; bekliyor++ }
                else { bekliyor++ }
            }
            print "KAYNAK\t" kaynak
            print "BAGLAM\t" baglam
            print "BASLANGIC\t" bas
            print "DURUM\t" gdurum
            print "SONUC\t" sdurum
            print "OZET\t" ssum
            print "SAYIM\tbitti=" bitti " atlandi=" atlandi " hata=" hata " bekliyor=" bekliyor " kesintide=" kesintide " toplam=" n
            for(i=1;i<=n;i++){ p=order[i]; emit(p, st[p], step[p], detail[p]) }
        }
    ' "$dosya"
}

# İşlem günlüğü ayrıntı kodunu (M9) insan diline çevirir. Katı alan
# sayısı: bayt taşımayan kodda yük ya da bayt kodunda eksik/fazla yük
# ham bırakan ayrıntıyı olduğu gibi döndürür (bozuk kayıt geçerli
# sonuç gibi görünmez). Eski serbest metin de aynen geçer.
islem_ayrinti_metin() {
    local d=$1 durum=${2:-} etiket="" yuk=""
    # Bayt alani en cok 18 basamak (G cozucusuyle ayni sinir).
    if [[ $d =~ ^I([0-9]+)(:([0-9]{1,18}|-))?$ ]]; then
        local kod=${BASH_REMATCH[1]} alanlar=0
        [[ -n ${BASH_REMATCH[3]:-} ]] && alanlar=1
        yuk=${BASH_REMATCH[3]:-}
        case $kod in
            1) etiket="kök dışında" ;;
            2) etiket="ev dizini dışında" ;;
            3) etiket="tutulan ev dizini dışında" ;;
            4) etiket="tutulan yok" ;;
            5) etiket="tutulan olarak işaretli" ;;
            6) etiket="doğrulanamadı" ;;
            7) etiket="plandan sonra değişmiş" ;;
            8) etiket="dizin boş değil" ;;
            9) etiket="silindi" ;;
            10) etiket="çöp kutusuna taşındı" ;;
            11) etiket="dizin kaldırıldı" ;;
            12) etiket="silinemedi" ;;
            13) etiket="geçersiz plan satırı" ;;
            14) etiket="silme" ;;
            15) etiket="seçildi" ;;
            *) etiket="" ;;
        esac
        # Kod ile olay durumu eşleşmezse çevirme: çelişkili kayıt ham
        # kalır (hata satırında "silindi" gösterilmez).
        if [[ -n $etiket ]]; then
            case $kod in
                1|2|3|4|5|6|7|8) [[ $durum == atlandi ]] || etiket="" ;;
                9|10|11) [[ $durum == bitti ]] || etiket="" ;;
                12|13) [[ $durum == hata ]] || etiket="" ;;
                14) [[ $durum == basladi ]] || etiket="" ;;
                15) [[ $durum == secildi || $durum == bekliyor ]] || etiket="" ;;
            esac
        fi
        if [[ -n $etiket ]]; then
            case $kod in
                9|10|15)
                    if (( alanlar == 1 )); then
                        if [[ $yuk == "-" ]]; then
                            printf '%s (ölçülemedi)' "$etiket"
                        else
                            printf '%s %s' "$etiket" "$(human_bytes "$yuk")"
                        fi
                        return 0
                    fi
                    ;;
                *)
                    if (( alanlar == 0 )); then
                        printf '%s' "$etiket"
                        return 0
                    fi
                    ;;
            esac
        fi
    fi
    printf '%s' "$d"
}

# Günlüğü CLI için okunur biçimde basar.
islem_gunlugu_goster() {
    local dosya=$1
    if [[ ! -r $dosya ]]; then
        echo "  İşlem günlüğü yok: $dosya"
        return 0
    fi
    local line durum="" sonuc="" sayim="" bas="" kaynak="" baglam=""
    local -a rows=()
    while IFS= read -r line; do
        case $line in
            KAYNAK$'\t'*) kaynak=${line#KAYNAK$'\t'} ;;
            BAGLAM$'\t'*) baglam=${line#BAGLAM$'\t'} ;;
            BASLANGIC$'\t'*) bas=${line#BASLANGIC$'\t'} ;;
            DURUM$'\t'*) durum=${line#DURUM$'\t'} ;;
            SONUC$'\t'*) sonuc=${line#SONUC$'\t'} ;;
            OZET$'\t'*) : ;;
            SAYIM$'\t'*) sayim=${line#SAYIM$'\t'} ;;
            *) rows+=("$line") ;;
        esac
    done < <(islem_gunlugu_ozet "$dosya")
    echo "  İşlem günlüğü: $dosya"
    [[ -n $kaynak ]] && echo "  Kaynak: $kaynak"
    [[ -n $baglam ]] && echo "  Bağlam: $baglam"
    [[ -n $bas ]] && echo "  Başlangıç: $bas"
    [[ -n $durum ]] && echo "  Günlük durumu: $durum"
    [[ -n $sonuc ]] && echo "  Sonuç: $sonuc"
    [[ -n $sayim ]] && echo "  Sayım: $sayim"
    local bitti=0 atlandi=0 hata=0 bekliyor=0 kesintide=0 st step yol ayr
    for line in "${rows[@]}"; do
        IFS=$'\t' read -r st step yol ayr <<<"$line"
        case $st in
            bitti) bitti=$((bitti+1)) ;;
            atlandi) atlandi=$((atlandi+1)) ;;
            hata) hata=$((hata+1)) ;;
            basladi) kesintide=$((kesintide+1)); bekliyor=$((bekliyor+1)) ;;
            bekliyor|"") bekliyor=$((bekliyor+1)) ;;
        esac
    done
    if (( kesintide > 0 )); then
        echo "  UYARI: Kesinti izi var — $kesintide adım 'başladı' durumunda kaldı (işlem yarıda kesilmiş olabilir)."
    fi
    if (( bekliyor > 0 )); then
        echo "  Bekleyen/kaldığı yer: $bekliyor yol henüz tamamlanmadı."
    fi
    # Ayrıntılı liste: önce kesintide/bekleyen, sonra hata, sonra kısa özet
    local shown=0
    for line in "${rows[@]}"; do
        IFS=$'\t' read -r st step yol ayr <<<"$line"
        case $st in
            basladi|bekliyor)
                printf '  [KALDI] %s  %s  %s\n' "$step" "$yol" "${ayr:+($(islem_ayrinti_metin "$ayr" "$st"))}"
                shown=$((shown+1))
                ;;
        esac
        (( shown >= 20 )) && { echo "  ... (kalanlar günlükte: $dosya)"; break; }
    done
    shown=0
    for line in "${rows[@]}"; do
        IFS=$'\t' read -r st step yol ayr <<<"$line"
        if [[ $st == "hata" ]]; then
            printf '  [HATA]  %s  %s  %s\n' "$step" "$yol" "${ayr:+($(islem_ayrinti_metin "$ayr" "$st"))}"
            shown=$((shown+1))
        fi
        (( shown >= 20 )) && { echo "  ... (hatalar günlükte: $dosya)"; break; }
    done
    if (( bitti > 0 )); then
        echo "  Tamamlanan: $bitti yol."
    fi
}

# Adım günlüğü ayrıntı kodunu (M6, G1-G9) insan diline çevirir — kabuk
# karşılığı (9). Disiplin islem_ayrinti_metin (M9) ile aynı: katı alan
# sayısı, yük yalnız sayı ya da "-", kod ile olay durumu eşleşmesi;
# uymayan ayrıntı ham kalır (bozuk kayıt geçerli sonuç gibi görünmez),
# eski serbest metin de aynen geçer. Etiket sözleri arayüzün Türkçe
# karşılıklarıyla aynıdır (steps.detailG*).
adim_ayrinti_metin() {
    local d=$1 durum=${2:-}
    # Bayt alanlari en cok 18 basamak: daha uzun yuk (bozuk kayit) ham
    # kalir; human_bytes awk carpma tasmasi (inf) onlenir.
    if [[ $d =~ ^G([1-9])(:([0-9]{1,18}|-))?(:([0-9]{1,18}|-))?$ ]]; then
        local kod=${BASH_REMATCH[1]} f1=${BASH_REMATCH[3]:-} f2=${BASH_REMATCH[5]:-} n=0 yuk=""
        [[ -n $f1 ]] && n=$((n + 1))
        [[ -n $f2 ]] && n=$((n + 1))
        if [[ $f1 == "-" ]]; then yuk="ölçülemedi"; else yuk=$(human_bytes "$f1"); fi
        case $kod in
            1) [[ $durum == atlandi && $n -eq 0 ]] && { printf 'ölçülen 0 B'; return 0; } ;;
            2) [[ $durum == atlandi && $n -eq 1 ]] && { printf 'eşik altı: %s' "$yuk"; return 0; } ;;
            3) [[ $durum == atlandi && $n -eq 0 ]] && { printf 'kullanıcı atladı'; return 0; } ;;
            4)
                if [[ $f2 == "-" ]]; then yuk="ölçülemedi"; else yuk=$(human_bytes "$f2"); fi
                [[ $durum == hata && $n -eq 2 ]] && { printf 'çıkış kodu %s; kazanç %s' "$f1" "$yuk"; return 0; } ;;
            5) [[ $durum == hata && $n -eq 1 ]] && { printf 'ölçüm arttı; kazanç %s' "$yuk"; return 0; } ;;
            6)
                [[ $durum == bitti && $n -eq 1 ]] || { printf '%s' "$d"; return 0; }
                if [[ $f1 == "-" ]]; then printf 'kazanç ölçülemedi'; else printf 'kazanç %s' "$yuk"; fi
                return 0 ;;
            7) [[ $durum == atlandi && $n -eq 0 ]] && { printf 'araç yok'; return 0; } ;;
            8) [[ $durum == atlandi && $n -eq 0 ]] && { printf 'yol yok'; return 0; } ;;
            9) [[ $durum == atlandi && $n -eq 0 ]] && { printf 'kaynak yok'; return 0; } ;;
        esac
    fi
    # Kod, durum ya da alan sayısı uymadı; eski serbest metin de
    # buraya düşer — ayrıntı olduğu gibi kalır.
    printf '%s' "$d"
}

# Adım günlüğünü CLI için okunur biçimde basar: adım başına son olay,
# G-kodu ayrıntıları çözülerek (salt okunur).
adim_gunlugu_goster() {
    local dosya=$1
    if [[ ! -r $dosya ]]; then
        echo "  Adım günlüğü yok: $dosya"
        return 0
    fi
    echo "  Adım günlüğü: $dosya"
    local -A son_durum=() son_zaman=() son_ayr=()
    local -a order=()
    local line st step zaman ayr
    while IFS= read -r line; do
        case $line in "#"*) continue ;; esac
        IFS=$'\t' read -r st step zaman ayr <<<"$line"
        [[ -n $step ]] || continue
        if [[ -z ${son_durum[$step]+x} ]]; then
            order+=("$step")
        fi
        son_durum[$step]=$st
        son_zaman[$step]=$zaman
        son_ayr[$step]=$ayr
    done < "$dosya"
    if (( ${#order[@]} == 0 )); then
        echo "  Kayıt yok."
        return 0
    fi
    local s durum_tr metin
    for s in "${order[@]}"; do
        case ${son_durum[$s]} in
            bitti) durum_tr="bitti" ;;
            atlandi) durum_tr="atlandı" ;;
            hata) durum_tr="hata" ;;
            basladi) durum_tr="başladı (yarıda kesildi)" ;;
            *) durum_tr=${son_durum[$s]} ;;
        esac
        metin=$(adim_ayrinti_metin "${son_ayr[$s]}" "${son_durum[$s]}")
        printf '  %-14s %-24s %s%s\n' "$s" "$durum_tr" "${son_zaman[$s]}" "${metin:+  ($metin)}"
    done
}

# --- Plan uygulama ---------------------------------------------------------
# --apply yalnızca plan dosyasındaki yolları işler. Her yol silinmeden hemen önce
# plan özetiyle yeniden karşılaştırılır: plan yazıldıktan sonra değişmiş,
# taşınmış ya da silinmiş yollar atlanır. Son karar güvenli silme yardımcısında
# verilir; kontrol ile silme arasında dosya değişirse de silinmez.
# --- Çökme öncesi durum anlık görüntüsü (son iyi durum) ----------------------
# Plan uygulaması başlamadan önce planın yanındaki onceki-durum/ dizinine
# plan + keşif geçmişi + envanter durumunun kopyası ve manifest.tsv alınır.
# Uygulama yarıda kesilirse arayüz bu görüntüden geri yükleme önerir
# (bkz. Go tarafında RestoreStateSnapshot). Alma/temizleme best-effort:
# hata uygulamayı durdurmaz. Günlükler (kanıt) bilerek görüntüye girmez.
onceki_durum_dizini() {
    printf '%s/onceki-durum' "$(dirname -- "$1")"
}

onceki_durum_al() {
    local plan=$1 dir kok src
    dir=$(onceki_durum_dizini "$plan")
    kok="${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik"
    rm -rf -- "$dir" 2>/dev/null || return 0
    mkdir -p -- "$dir" 2>/dev/null || return 0
    : > "$dir/manifest.tsv" || return 0
    for src in "$plan" "$(dirname -- "$plan")/kesif-son.json" "$kok/envanter.tsv"; do
        [[ -f $src ]] || continue
        cp -- "$src" "$dir/$(basename -- "$src")" 2>/dev/null || continue
        printf '%s\t%s\n' "$(basename -- "$src")" "$src" >> "$dir/manifest.tsv"
    done
    return 0
}

onceki_durum_temizle() {
    rm -rf -- "$(onceki_durum_dizini "$1")" 2>/dev/null || true
}

apply_plan() {
    local file=$1
    if [[ ! -r $file ]]; then
        echo "Plan dosyası okunamıyor: $file" >&2
        return 1
    fi
    local plan_home
    plan_home=$(LC_ALL=C awk -F'\t' '$1 == "home" { print $2; exit }' "$file")
    if [[ -z $plan_home ]]; then
        echo "Plan dosyası geçersiz: 'home' satırı yok ($file)." >&2
        return 1
    fi
    if [[ $plan_home != "$HOME" ]]; then
        echo "Plan başka bir ev dizini için yazılmış: $plan_home (şu anki HOME: $HOME)." >&2
        return 1
    fi
    # Şema bekçisi: daha yeni biçimde yazılmış plan sessizce yanlış uygulanmaz.
    # Başlıksız (çok eski) plan v1 sayılır — yazıcılar artık başlığı hep yazar.
    local plan_schema
    plan_schema=$(LC_ALL=C awk 'NR == 1 && /^# guvenli-temizlik plan v[0-9]+$/ { sub(/.* v/, ""); print; exit }' "$file")
    if [[ $plan_schema =~ ^[0-9]+$ ]] && (( 10#$plan_schema > STATE_SCHEMA_VERSION )); then
        echo "Plan şeması desteklenmiyor: plan sürümü $plan_schema, bu betik en fazla $STATE_SCHEMA_VERSION destekler ($file). Plan uygulanmadı; betiği güncelleyin." >&2
        return 1
    fi
    if ! require_safe_delete_runtime; then
        return 1
    fi

    # Aynı planda tutulacak dosya olarak geçen bir yol big satırında ayrıca
    # silinemez: dup satırı o dosyayı korumak için vardır.
    local -A keepers=()
    local keeper_path
    while IFS= read -r keeper_path; do
        if [[ -n $keeper_path ]]; then
            keepers["$keeper_path"]=1
        fi
    done < <(LC_ALL=C awk -F'\t' '$1 == "dup" { print $2 }' "$file")

    onceki_durum_al "$file"
    setup_log
    # Yaşam döngüsü: koşu başında yarim mührü (kesinti olursa son kanıt bu
    # kalır); sayımlar önceki özetin değerleriyle korunur, koşu artırılır.
    plan_summary_read "$file"
    PLAN_SUM_RUNS=$((PLAN_SUM_RUNS + 1))
    if ! plan_summary_write "$file" "yarim" "$PLAN_SUM_SATIR" "$PLAN_SUM_SILINEN" "$PLAN_SUM_ESKI" "$PLAN_SUM_ATLAN" "$PLAN_SUM_HATA" "$PLAN_SUM_RUNS"; then
        echo "  UYARI: plan yaşam döngüsü özeti yazılamadı: $file" >&2
    fi
    local islem_gunlugu
    islem_gunlugu=$(islem_gunlugu_yolu "$file")
    if [[ -r "$islem_gunlugu" ]] && LC_ALL=C grep -q $'^# durum\tsuruyor$' "$islem_gunlugu" 2>/dev/null && ! LC_ALL=C grep -q $'^# sonuc\t' "$islem_gunlugu" 2>/dev/null; then
        echo "  Önceki işlem günlüğü yarım kalmış görünüyor (kesinti sonrası):"
        islem_gunlugu_goster "$islem_gunlugu"
        local _zincir_eski
        if _zincir_eski=$(islem_gunlugu_zincir_dogrula "$islem_gunlugu" 2>/dev/null) && [[ $_zincir_eski == ok:* ]]; then
            echo "  Önceki günlüğün hash zinciri doğrulandı (${_zincir_eski#ok:} olay)."
        else
            echo "  UYARI: Önceki günlüğün hash zinciri BOZUK (${_zincir_eski:-bilinmiyor}); kayıtlara kanıt olarak güvenme." >&2
        fi
        echo
    fi
    islem_gunlugu_baslat "$islem_gunlugu" "$file" "plan-uygula"
    # Apply öncesi: seçilen/plandaki aday yolları günlüğe yaz (kesintide kanıt).
    local _jl _js _jk _jp _jsnap
    while IFS= read -r _jl; do
        case $_jl in ""|"#"*|"home"$'\t'*|"created"$'\t'*) continue ;; esac
        IFS=$'\t' read -r _js _jk _jp _jsnap <<<"$_jl"
        [[ $_js =~ ^(dup|big)$ && -n $_jp ]] || continue
        IFS=$'\t' read -r _sf1 _sf2 _sf3 _sfrest <<<"$_jsnap"
        islem_gunlugu_secildi "$islem_gunlugu" "$_js" "$_jp" "I15:$(_guvenli_bayt_yuk "${_sf3:-}")"
    done < "$file" 
    log_line "=== Plan uygulanıyor: $file ==="
    log_line "İşlem günlüğü: $islem_gunlugu"
    section "PLAN UYGULANMASI"
    printf '  Plan dosyası: %s\n' "$file"
    printf '  İşlem günlüğü: %s\n' "$islem_gunlugu"
    echo "  Yalnızca plandaki yollar işlenir; her yol silinmeden hemen önce yeniden doğrulanır."

    local line step keeper path snapshot current keeper_arg f _f1 _f2 _f3 _f4 _f5 _f6 _f7 _f8 _sig _rec
    local -a fields=() deleted_paths=() deleted_sizes=()
    local planned=0 deleted=0 skipped=0 stale=0 failed=0 deleted_bytes=0 invalid
    # Deneme başlangıcı (21.3): kesintiye uğramış önceki koşunun bekleyen
    # kaydı önce "belirlenemiyor"a çevrilir (gerçekleşen o koşuda
    # ölçülemeden kapanmıştır); bu koşunun beklentisi (yinelenen yol tek
    # sayılır, toplam tam sayı basılır) bekleyen kayda yazılır. Koşu normal
    # biterse kayıt kesinleşir ve bekleyen silinir.
    local _deneme_beklenen=""
    if [[ -r $DENEME_BEKLIYOR_FILE ]]; then
        local _db_zaman="" _db_beklenen=""
        IFS=$'\t' read -r _db_zaman _db_beklenen <"$DENEME_BEKLIYOR_FILE" || true
        if [[ $_db_beklenen =~ ^[0-9]+$ ]]; then
            if deneme_kaydi_yaz "$_db_beklenen" "" "belirlenemiyor"; then
                rm -f -- "$DENEME_BEKLIYOR_FILE"
            fi
        else
            rm -f -- "$DENEME_BEKLIYOR_FILE"
        fi
    fi
    _deneme_beklenen=$(LC_ALL=C awk -F'\t' '
        ($1 == "big" || $1 == "dup") && $6 ~ /^[0-9]+$/ && !($3 in gorulen) {
            gorulen[$3] = 1; s += $6; n++
        }
        END { if (n > 0) printf "%.0f", s }
    ' "$file" 2>/dev/null)
    if [[ -n $_deneme_beklenen ]]; then
        printf '%s\t%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$_deneme_beklenen" \
            >"$DENEME_BEKLIYOR_FILE" 2>/dev/null || true
    fi
    while IFS= read -r line; do
        case $line in
            "" | "#"*) continue ;;
            "home"$'\t'* | "created"$'\t'*) continue ;;
        esac
        # Satır: <adım> <tutulacak> <yol> <8 alanlı dosya özeti> [<sinyaller>
        # <öneri>]. Özet alanları tek tek okunur; kuyruktaki sinyal/öneri
        # (yeni planlar) silme kararına girmez, yalnızca eski 11 alanlı
        # satırlarla da karşılaştırma aynı 8 alanlı görüntüyle yapılır.
        IFS=$'\t' read -r step keeper path _f1 _f2 _f3 _f4 _f5 _f6 _f7 _f8 _sig _rec <<<"$line"
        snapshot=$(printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s' "$_f1" "$_f2" "$_f3" "$_f4" "$_f5" "$_f6" "$_f7" "$_f8")
        IFS=$'\t' read -r -a fields <<<"$snapshot"
        invalid=0
        if (( ${#fields[@]} != 8 )); then
            invalid=1
        fi
        for f in "${fields[@]}"; do
            [[ $f =~ ^[0-9]+$ ]] || invalid=1
        done
        if [[ ! $step =~ ^(dup|big)$ || -z $path ]] || (( invalid )); then
            printf '  Geçersiz plan satırı, atlandı: %s\n' "$line" >&2
            failed=$((failed + 1))
            islem_gunlugu_olay "$islem_gunlugu" "hata" "${step:-plan}" "${path:-$line}" "I13"
            continue
        fi
        planned=$((planned + 1))
        if [[ $path != "$HOME"/* ]]; then
            printf '  Ev dizini dışında, silinmedi: %s\n' "$path"
            skipped=$((skipped + 1))
            islem_gunlugu_olay "$islem_gunlugu" "atlandi" "$step" "$path" "I2"
            continue
        fi
        keeper_arg=""
        if [[ $keeper != "-" ]]; then
            if [[ $keeper != "$HOME"/* ]]; then
                printf '  Tutulacak dosya ev dizini dışında, silinmedi: %s\n' "$path"
                skipped=$((skipped + 1))
                islem_gunlugu_olay "$islem_gunlugu" "atlandi" "$step" "$path" "I3"
                continue
            fi
            keeper_arg=$keeper
        elif [[ $step == "dup" ]]; then
            printf '  Plan satırında tutulacak dosya yok, silinmedi: %s\n' "$path"
            skipped=$((skipped + 1))
            islem_gunlugu_olay "$islem_gunlugu" "atlandi" "$step" "$path" "I4"
            continue
        fi
        if [[ $step == "big" && -n ${keepers["$path"]:-} ]]; then
            printf '  Aynı planda tutulacak dosya olarak geçiyor, silinmedi: %s\n' "$path"
            skipped=$((skipped + 1))
            islem_gunlugu_olay "$islem_gunlugu" "atlandi" "$step" "$path" "I5"
            continue
        fi
        if ! current=$(snapshot_home_file "$path"); then
            printf '  Artık doğrulanamıyor (silinmiş ya da erişilemiyor), silinmedi: %s\n' "$path"
            stale=$((stale + 1))
            islem_gunlugu_olay "$islem_gunlugu" "atlandi" "$step" "$path" "I6"
            continue
        fi
        if [[ $current != "$snapshot" ]]; then
            printf '  Plandan sonra değişmiş, silinmedi: %s\n' "$path"
            stale=$((stale + 1))
            log_line "plan: plandan sonra değişmiş, silinmedi: $path"
            islem_gunlugu_olay "$islem_gunlugu" "atlandi" "$step" "$path" "I7"
            continue
        fi
        islem_gunlugu_olay "$islem_gunlugu" "basladi" "$step" "$path" "I14"
        if remove_selected_home_file "$path" "${fields[@]}" "$keeper_arg"; then
            if (( TRASH_MODE == 1 )); then
                printf '  Çöp kutusuna taşındı: %s\n' "$path"
                islem_gunlugu_olay "$islem_gunlugu" "bitti" "$step" "$path" "I10:$(_guvenli_bayt_yuk "${fields[2]}")"
            else
                printf '  Silindi: %s\n' "$path"
                islem_gunlugu_olay "$islem_gunlugu" "bitti" "$step" "$path" "I9:$(_guvenli_bayt_yuk "${fields[2]}")"
            fi
            deleted=$((deleted + 1))
            deleted_bytes=$((deleted_bytes + 10#${fields[2]}))
            deleted_paths+=("$path")
            deleted_sizes+=("${fields[2]}")
            log_line "plan: silindi: $path ($(human_bytes "${fields[2]}"))"
        else
            printf '  Silinemedi: %s\n' "$path" >&2
            failed=$((failed + 1))
            log_line "plan: silinemedi: $path"
            islem_gunlugu_olay "$islem_gunlugu" "hata" "$step" "$path" "I12"
        fi
    done < "$file"

    # Seçili dizinler dosyalar silindikten sonra yalnızca rmdir ile kaldırılır:
    # boş değilse ya da sembolik bağlantıysa dokunulmaz. En derin dizin önce
    # denenir; böylece iç içe klasörler de boşalınca kaldırılabilir.
    local rmdir_removed=0 rmdir_kept=0 rdir rdir_real home_real
    home_real=$(realpath -e -- "$HOME" 2>/dev/null || printf '%s' "$HOME")
    while IFS= read -r rdir; do
        [[ -n $rdir ]] || continue
        rdir_real=""
        if [[ -L $rdir ]]; then
            rmdir_kept=$((rmdir_kept + 1))
            continue
        fi
        rdir_real=$(realpath -e -- "$rdir" 2>/dev/null) || rdir_real=""
        if [[ -z $rdir_real || $rdir_real != "$home_real"/* || ! -d $rdir_real ]]; then
            rmdir_kept=$((rmdir_kept + 1))
            continue
        fi
        rdir=$rdir_real
        if rmdir -- "$rdir" 2>/dev/null; then
            rmdir_removed=$((rmdir_removed + 1))
            printf '  Boş dizin kaldırıldı: %s\n' "$rdir"
            log_line "plan: boş dizin kaldırıldı: $rdir"
            islem_gunlugu_olay "$islem_gunlugu" "bitti" "rmdir" "$rdir" "I11"
            # Olayın anahtarı dizinin kendisidir: haric-kaldir yalnızca bu
            # dizinin hariç durumunu temizler, işaretli ebeveyni düşürmez.
            iz_kaydi_yaz haric-kaldir "$rdir" bos-dizin-kaldirma
        else
            rmdir_kept=$((rmdir_kept + 1))
            printf '  Dizin boş değil, kaldırılmadı: %s\n' "$rdir"
            islem_gunlugu_olay "$islem_gunlugu" "atlandi" "rmdir" "$rdir" "I8"
        fi
    done < <(LC_ALL=C awk -F'\t' '$1 == "# rmdir" && $2 != "" { print length($0) "\t" $2 }' "$file" | LC_ALL=C sort -rn | cut -f2-)

    # Silme makbuzu: yardımcı her yolu unlink öncesi doğruladı; burada yolun
    # gerçekten yok olduğu ikinci kez denetlenir. Yol yeniden oluşmuşsa
    # (başka süreç yazmış olabilir) doğrulanamayan sayılır, silme başarısız sayılmaz.
    local verified=0 unverified=0
    if (( ${#deleted_paths[@]} > 0 )); then
        IFS=$'\t' read -r verified unverified <<<"$(receipt_verify_paths "${deleted_paths[@]}")"
    fi
    log_line "=== Plan makbuzu: silinen $deleted, doğrulanan $verified, doğrulanamayan $unverified, atlanan $skipped, başarısız $failed ==="

    echo
    if (( deleted > 0 )); then
        printf '  Silinen: %s dosya (%s)\n' "$deleted" "$(human_bytes "$deleted_bytes")"
        printf '  Doğrulama: %s/%s yol artık yok\n' "$verified" "$deleted"
        if (( unverified > 0 )); then
            printf '  Doğrulanamadı: %s yol (silme anında yoktu; sonra yeniden oluşmuş olabilir)\n' "$unverified"
        fi
        if (( TRASH_MODE == 1 )); then
            printf '  Çöp kutusu oturumu: %s\n' "$TRASH_SESSION_DIR"
        fi
    else
        echo "  Silinen dosya yok."
    fi
    printf '  Plandaki satır: %s, atlanan: %s, başarısız: %s\n' "$planned" "$skipped" "$failed"
    if (( rmdir_removed + rmdir_kept > 0 )); then
        printf '  Dizin: %s kaldırıldı, %s atlandı (boş değil ya da değişmiş)\n' "$rmdir_removed" "$rmdir_kept"
    fi
    echo "  Not: plandan sonra değişmiş ya da doğrulanamayan yollar silinmez."
    log_line "=== Plan özeti: silinen $deleted, atlanan $skipped, başarısız $failed, kaldırılan dizin $rmdir_removed ==="
    # Yaşam döngüsü özeti: kesin durum ve sayımlar plana kalıcı yazılır
    # (bekleyen/yarım plan arayüzde ve --devam ile aynı kanıtı gösterir).
    local plan_durum
    if (( failed > 0 )); then
        plan_durum="yarim"
    elif (( planned > 0 && deleted == 0 && stale + skipped == planned )); then
        plan_durum="eskimis"
    else
        plan_durum="uygulandi"
    fi
    if ! plan_summary_write "$file" "$plan_durum" "$planned" "$deleted" "$stale" "$skipped" "$failed" "$PLAN_SUM_RUNS"; then
        echo "  UYARI: plan yaşam döngüsü özeti yazılamadı: $file" >&2
    fi
    local _j_ozet
    _j_ozet="durum=$plan_durum silinen=$deleted eski=$stale atlanan=$skipped hata=$failed bekleyen=0"
    islem_gunlugu_bitir "$islem_gunlugu" "$plan_durum" "$_j_ozet"
    onceki_durum_temizle "$file"
    # Deneme kaydı (21.3): planın uygulama öncesi yazılı beklentisi (big/dup
    # satır boyutları toplamı) ile gerçekleşen kazanç yan yana kaydedilir;
    # hüküm katsayısız düz karşılaştırmadır. Devam koşusu (koşu > 1) temiz
    # bir deneme değildir — gerçekleşen o koşunun kazancı olurdu — o yüzden
    # kayıt yazılmaz. Ölçülebilir satır yoksa beklenti de kayıt da yoktur.
    local _deneme_satir=""
    if [[ -n $_deneme_beklenen ]]; then
        local _deneme_gerceklesen="" _deneme_hukum="belirlenemiyor"
        if (( TRASH_MODE != 1 )); then
            # Gerçekleşen: yalnız kalıcı silinip doğrulanan baytlar sayılır.
            # Yeniden oluşan yol kazanç değildir; çöp modu da disk boşaltmaz
            # (o durumda gerçekleşen hücre boş kalır, hüküm belirlenemez).
            local _ddi
            _deneme_gerceklesen=0
            if (( ${#deleted_paths[@]} > 0 )); then
                for _ddi in "${!deleted_paths[@]}"; do
                    if [[ ! -e ${deleted_paths[_ddi]} && ! -L ${deleted_paths[_ddi]} ]]; then
                        _deneme_gerceklesen=$((_deneme_gerceklesen + deleted_sizes[_ddi]))
                    fi
                done
            fi
            if (( _deneme_gerceklesen >= _deneme_beklenen )); then
                _deneme_hukum="tuttu"
            else
                _deneme_hukum="tutmadı"
            fi
        fi
        if (( PLAN_SUM_RUNS <= 1 )); then
            if deneme_kaydi_yaz "$_deneme_beklenen" "$_deneme_gerceklesen" "$_deneme_hukum"; then
                rm -f -- "$DENEME_BEKLIYOR_FILE"
                _deneme_satir="deneme: beklenen $(gain_text "$_deneme_beklenen") · gerçekleşen $(gain_text "$_deneme_gerceklesen") · $_deneme_hukum"
                log_line "$_deneme_satir"
            fi
        else
            rm -f -- "$DENEME_BEKLIYOR_FILE"
        fi
    fi
    if [[ -n $_deneme_satir ]]; then
        print_receipt_block "plan: silinen $deleted yol ($(human_bytes "$deleted_bytes")), doğrulanan $verified/$deleted, doğrulanamayan $unverified, eski $stale, atlanan $skipped, başarısız $failed" "$_deneme_satir"
    else
        print_receipt_block "plan: silinen $deleted yol ($(human_bytes "$deleted_bytes")), doğrulanan $verified/$deleted, doğrulanamayan $unverified, eski $stale, atlanan $skipped, başarısız $failed"
    fi
    printf 'Plan yaşam döngüsü: durum=%s koşu=%s satır=%s silinen=%s eski=%s atlanan=%s hatalı=%s\n' "$plan_durum" "$PLAN_SUM_RUNS" "$planned" "$deleted" "$stale" "$skipped" "$failed"
    printf 'İşlem günlüğü: %s\n' "$islem_gunlugu"
    log_line "Plan yaşam döngüsü: durum=$plan_durum koşu=$PLAN_SUM_RUNS satır=$planned silinen=$deleted eski=$stale atlanan=$skipped hatalı=$failed"
    log_line "İşlem günlüğü: $_j_ozet ($islem_gunlugu)"
    if (( failed > 0 )); then
        echo "Plan uygulanırken bazı satırlar işlenemedi (başarısız: $failed); çıkış kodu 1." >&2
        return 1
    fi
    return 0
}

# --- Sistem şişmesi keşfi (salt okunur) ------------------------------------
# Bilinen şişme noktaları ölçülür ve büyükten küçüğe sıralanır. Hiçbir dosya
# silinmez; her satır ne olduğunu ve güvenli sonraki adımı söyler. Boyutlar
# mümkünse kaynağın kendi muhasebesinden gelir (journalctl, docker): Docker
# dizini root'a kapalı olduğu için tek başına du yanıltıcı olurdu. Günlükler
# kalıcı (/var/log/journal) ya da geçici (/run/log/journal) tutulabildiği ve
# journalctl ikisini birden ölçtüğü için o satırda KONUM bir dizin değil,
# ölçümün kaynağı gösterilir; var olmayan bir yol boyutla birlikte gösterilmez.
# /var/log satırı du ile ölçülür ama journald dizinini dışlar: kalıcı günlük
# (/var/log/journal) zaten journalctl satırında sayılıyor, iki kez sayılmasın.
KESIF_SPOTS=(
    "/var/lib/systemd/coredump|Çekirdek dökümleri (crash core)|betik adımı: coredump; üst sınır için coredump.conf MaxUse/KeepFree|du|coredump"
    "/var/lib/docker|Docker imajları, konteynerleri ve build cache|docker image prune -a; betik kullanılmayan imajları siler (DOCKER_KORU_IMAJLAR hariç), build cache'in tamamını temizler|docker|docker"
    "journalctl --disk-usage|systemd günlükleri (kalıcı + geçici)|betik adımı: journal|journal|journal"
    "/var/cache/apt/archives|APT paket önbelleği|betik adımı: apt|du|apt"
    "/var/lib/apt/lists|APT paket listeleri|betik adımı: aptlists|du|aptlists"
    "/var/lib/flatpak|Flatpak uygulamaları ve depoları|flatpak uninstall --unused|du|"
    "/var/tmp|Süresi dolmuş geçici dosyalar|betik adımı: tmpfiles|du|tmpfiles"
    "/tmp|Geçici dosyalar|betik adımı: tmpfiles|du|tmpfiles"
    "/var/log|Eski günlük dosyaları (rotasyonlu, journald hariç)|betik adımı: oldlogs|logs|oldlogs"
    "$HOME/.cache/thumbnails|Küçük resim önbelleği|betik adımı: cache|du|cache"
    "$HOME/.cache/fontconfig|Yazı tipi önbelleği|betik adımı: cache|du|cache"
    "$HOME/.cache/mesa_shader_cache|Gölgelendirici (shader) önbelleği|betik adımı: cache|du|cache"
    "$HOME/.cache/go-build|Go derleme önbelleği|betik adımı: cache|du|cache"
    "$HOME/.cache/pip|pip indirme önbelleği|betik adımı: pip|du|pip"
    "$HOME/.cache/uv|uv indirme önbelleği|betik adımı: pip|du|pip"
    "$HOME/.cache/mozilla/firefox|Firefox önbellekleri|betik adımı: browsercache|browser:firefox|browsercache"
    "$HOME/.cache/chromium|Chromium önbellekleri|betik adımı: browsercache|browser:chromium|browsercache"
    "$HOME/.cache/google-chrome|Chrome önbellekleri|betik adımı: browsercache|browser:google-chrome|browsercache"
    "$HOME/.cache/BraveSoftware/Brave-Browser|Brave önbellekleri|betik adımı: browsercache|browser:BraveSoftware/Brave-Browser|browsercache"
    "$HOME/.cache/microsoft-edge|Edge önbellekleri|betik adımı: browsercache|browser:microsoft-edge|browsercache"
    "$HOME/.cache/vivaldi|Vivaldi önbellekleri|betik adımı: browsercache|browser:vivaldi|browsercache"
    "$HOME/.npm|NPM indirme önbelleği|betik adımı: npm|du|npm"
    "$HOME/.local/share/Trash|Masaüstü çöp kutusu|elle boşalt|du|"
    "/var/crash|Çökme raporları|betik adımı: crash|du|crash"
    "/var/lib/snapd/snaps|Snap paket revizyonları|snap list --all ile eski revizyonları gör|du|"
    "$HOME/.local/share/containers/storage|Podman depolama (kök kullanıcısız)|podman system prune|du|"
    "/var/lib/libvirt/images|Sanal makine diskleri (libvirt)|kullanılmayanları virt-manager ya da virsh üzerinden sil|du|"
)

# Sabit listede olmayan büyük dizinler de rapora eklenir: /var derinlik 2'de
# tek geçişte (~1 sn), ev dizini üst düzey girdileri paralel ölçülerek. Ev 37 GB
# iken sıralı du 15 sn sürüyordu; paralel ölçüm ~2,4 sn. Bir sabit noktanın
# atası olan dizin (ör. ~/.local) tümüyle atlanmaz: sabit noktayla çakışmayan
# alt dizinleri de görülsün diye o kolda bir seviye daha inilir.
# (KESIF_EXTRA_* / KESIF_SPOT_TIMEOUT varsayılanları ve sayısal doğrulamaları
# ayar doğrulama bloğunda, diğer ayarlarla aynı kapıdan geçer.)
KESIF_PARALLEL=4

# Yalnızca gerçek yollarla ölçülen sabit noktalar. Günlük satırı bir dizin
# olmadığı için buraya girmez; çakışma kontrolünde yol sayılmamalı.
KESIF_PATHS=()
for _kesif_spot in "${KESIF_SPOTS[@]}"; do
    IFS='|' read -r _kesif_path _kesif_label _kesif_hint _kesif_source _kesif_step <<<"$_kesif_spot"
    if [[ $_kesif_source == "du" || $_kesif_source == "logs" || $_kesif_source == browser:* ]]; then
        KESIF_PATHS+=("$_kesif_path")
    fi
done
unset _kesif_spot _kesif_path _kesif_label _kesif_hint _kesif_source _kesif_step

# Ev taramasında kaç seviye inileceği: en derin ev sabit noktasına kadar.
# Örnek: ~/.local/share/Trash (3 bileşen) için üst düzey du -d 2 yeterli.
KESIF_HOME_DU_DEPTH=0
for _kesif_path in "${KESIF_PATHS[@]}"; do
    [[ $_kesif_path == "$HOME"/* ]] || continue
    _kesif_rel=${_kesif_path#"$HOME"/}
    IFS=/ read -r -a _kesif_parts <<<"$_kesif_rel"
    _kesif_depth=${#_kesif_parts[@]}
    if (( _kesif_depth - 1 > KESIF_HOME_DU_DEPTH )); then
        KESIF_HOME_DU_DEPTH=$((_kesif_depth - 1))
    fi
done
unset _kesif_path _kesif_rel _kesif_parts _kesif_depth

# kesif_covered <yol>: aday sabit bir noktayla çakışıyor mu? Eşit, onun içinde
# ya da onu içeren (ata) yollar çakışır: aynı alan iki kez sayılmasın ve sabit
# bir satır "listede yok" diye ikinci kez görünmesin.
kesif_covered() {
    local candidate=$1 spot
    for spot in "${KESIF_PATHS[@]}"; do
        # Ev dizini bir sabit noktanın altında ise (ör. ev /tmp altında: test
        # fikstürleri, konteynerler) o nokta ev adaylarını kapatmamalı; ev
        # ağacının kendi sabit noktaları zaten ayrıca çakışma denetimi yapar.
        if [[ $candidate == "$HOME"/* && $HOME == "$spot"/* ]]; then
            continue
        fi
        if [[ $candidate == "$spot" || $candidate == "$spot"/* || $spot == "$candidate"/* ]]; then
            return 0
        fi
    done
    return 1
}

# kesif_extra_dirs [durum_dosyasi]: sabit listede olmayan, eşik üstü dizinleri
# "bayt<TAB>yol" olarak yazar. Salt okunur; yalnızca du çalışır. Çakışma kuralı:
# sabit noktayla eşit/içinde olan ve sabit noktayı içeren (ata) dizinler elenir;
# kalanlardan da yalnızca en sığ olanı kalır, böylece ata ve çocuğu ayrı ayrı
# sayılmaz. Durum dosyası verilmişse taramanın tamamlanıp tamamlanamadığı oraya
# yazılır (tam | kesik): süre aşımı ya da okuma hatası listeyi sessizce
# kısaltırdı; rapor bunu "ek tarama tamamlanamadı" diye bildirmelidir.
kesif_extra_dirs() {
    local durum_dosyasi=${1:-}
    local bytes path candidate keep var_out var_rc=0 ev_out ev_rc=0
    local -a rows=() kept=()
    local skip kesik=0 var_err ev_err

    # /var: tek geçiş, derinlik 2; bu derinlikte birbirinin atası olan iki aday
    # olamaz, çakışma filtresi yeter.
    var_err=$(mktemp 2>/dev/null) || var_err=""
    if [[ -n $var_err ]]; then
        var_out=$(timeout "$KESIF_EXTRA_TIMEOUT" du -b -x -d 2 /var 2>"$var_err") || var_rc=$?
        [[ -s $var_err ]] && kesik=1
        rm -f -- "$var_err"
    else
        var_out=$(timeout "$KESIF_EXTRA_TIMEOUT" du -b -x -d 2 /var 2>/dev/null) || var_rc=$?
    fi
    (( var_rc == 0 )) || kesik=1
    while IFS=$'\t' read -r bytes path; do
        [[ $bytes =~ ^[0-9]+$ ]] || continue
        (( bytes >= KESIF_EXTRA_MIN_BYTES )) || continue
        kesif_covered "$path" && continue
        printf '%s\t%s\n' "$bytes" "$path"
    done <<<"$var_out"

    # Ev: her üst düzey dizin ayrı ölçülür, KESIF_PARALLEL kadar paralel;
    # -print0/-0 boşluklu adları korur. -d KESIF_HOME_DU_DEPTH, sabit noktaların
    # atası olan kolların alt dizinlerini de görünür kılar.
    ev_err=$(mktemp 2>/dev/null) || ev_err=""
    if [[ -n $ev_err ]]; then
        ev_out=$(find "$HOME" -mindepth 1 -maxdepth 1 -type d -print0 2>/dev/null \
            | timeout "$KESIF_EXTRA_TIMEOUT" xargs -0 -r -n1 -P"$KESIF_PARALLEL" du -b -x -d "$KESIF_HOME_DU_DEPTH" 2>"$ev_err") || ev_rc=$?
        [[ -s $ev_err ]] && kesik=1
        rm -f -- "$ev_err"
    else
        ev_out=$(find "$HOME" -mindepth 1 -maxdepth 1 -type d -print0 2>/dev/null \
            | timeout "$KESIF_EXTRA_TIMEOUT" xargs -0 -r -n1 -P"$KESIF_PARALLEL" du -b -x -d "$KESIF_HOME_DU_DEPTH" 2>/dev/null) || ev_rc=$?
    fi
    (( ev_rc == 0 )) || kesik=1
    while IFS=$'\t' read -r bytes path; do
        [[ $bytes =~ ^[0-9]+$ ]] || continue
        (( bytes >= KESIF_EXTRA_MIN_BYTES )) || continue
        kesif_covered "$path" && continue
        rows+=("$bytes"$'\t'"$path")
    done <<<"$ev_out"

    # Durum dosyası çıktıdan ÖNCE yazılır: okuyucu satır akışının sonunda
    # (EOF) dosyayı eksiksiz bulur.
    if [[ -n $durum_dosyasi ]]; then
        if (( kesik )); then printf 'kesik\n' > "$durum_dosyasi"; else printf 'tam\n' > "$durum_dosyasi"; fi
    fi

    # Yol sırasına göre ata, çocuğundan önce gelir; çocuk atlanır.
    while IFS= read -r candidate; do
        [[ -z $candidate ]] && continue
        path=${candidate#*$'\t'}
        skip=0
        for keep in "${kept[@]}"; do
            if [[ $path == "${keep#*$'\t'}"/* ]]; then
                skip=1
                break
            fi
        done
        (( skip )) && continue
        kept+=("$candidate")
    done < <(printf '%s\n' "${rows[@]}" | LC_ALL=C sort -t$'\t' -k2)

    printf '%s\n' "${kept[@]}" | LC_ALL=C sort -t$'\t' -k1,1rn -k2,2
}

# docker system df boyutları "18.51GB" gibi SI birimleriyle verir; toplam bayt.
docker_disk_usage_bytes() {
    command -v docker >/dev/null 2>&1 || return 1
    local out
    # Takılan Docker daemon'ı keşfi sonsuza dek bloklamamalı; tarama
    # noktası zaman aşımı buraya da uygulanır (kullanıcıya hata yerine
    # "ölçülemedi" görünür, betik diğer noktalara devam eder).
    out=$(timeout "${KESIF_SPOT_TIMEOUT:-180}" docker system df --format '{{.Size}}' 2>/dev/null) || return 1
    [[ -n $out ]] || return 1
    printf '%s\n' "$out" | LC_ALL=C awk '
        function to_bytes(s,   num, unit, mult) {
            num = s
            gsub(/,/, ".", num)
            sub(/[^0-9.].*$/, "", num)
            if (num == "") return -1
            unit = s
            sub(/^[0-9.,]+/, "", unit)
            unit = toupper(unit)
            if (unit == "" || unit == "B") mult = 1
            else if (unit == "KB") mult = 1000
            else if (unit == "MB") mult = 1000000
            else if (unit == "GB") mult = 1000000000
            else if (unit == "TB") mult = 1000000000000
            else return -1
            return num * mult
        }
        {
            line = $0
            gsub(/^[ \t]+|[ \t]+$/, "", line)
            if (line == "") next
            b = to_bytes(line)
            if (b < 0) { bad = 1; next }
            total += b
        }
        END {
            if (bad) exit 1
            printf "%.0f\n", total
        }'
}

# kesif_permission_failure <du hata metni>: hata izin/erişim kaynaklı mı?
# du hata mesajı yerelleştirilebilir; bu yüzden yaygın İngilizce ve Türkçe
# kalıplara bakılır. Kalıp tanınmazsa izin iddiası yapılmaz: bilinmeyen bir
# hata "root ile çalıştır" önerisine dönüşmemeli.
kesif_permission_failure() {
    local text=${1-}
    text=${text,,}
    [[ -n $text ]] || return 1
    case $text in
        *"permission denied"* | *"operation not permitted"* | *"izin"* | *"erişim engellendi"* | *"erişim reddedildi"*) return 0 ;;
    esac
    return 1
}

# kesif_measure_spot <yol> <kaynak>: "durum bayt not" yazar; not: "-" | "sudo".
# Durumlar: ok | partial (kısmi: bazı alt girdiler okunamadı) | missing
# (yol ya da komut yok) | denied (izin/erişim) | error (yetki dışı ölçüm
# hatası). denied/error ayrımı öneriyi belirler: denied'de yükseltilmiş yetki
# işe yarayabilir, error'da yaramaz. Kaynağı journal/docker olan satırlarda
# "yol" gerçek bir dosya yolu değil, ölçüm kaynağının adıdır; komut yoksa
# durum missing olur (hata değil: kurulmamış aracı kullanıcı düzeltemez).
# Varlık kontrolü yalnızca du ile ölçülen gerçek yollar için yapılır.
kesif_measure_spot() {
    local path=$1 source=$2 bytes="" errfile="" errtext="" sudo_bytes="" sudo_errfile="" sudo_errtext=""
    local -a du_args=(-sbx)
    case $source in
        journal)
            command -v journalctl >/dev/null 2>&1 || { printf 'missing 0 -'; return 0; }
            bytes=$(journal_disk_usage_bytes 2>/dev/null) || bytes=""
            [[ $bytes =~ ^[0-9]+$ ]] || { printf 'error 0 -'; return 0; }
            printf 'ok %s -' "$bytes"; return 0 ;;
        docker)
            command -v docker >/dev/null 2>&1 || { printf 'missing 0 -'; return 0; }
            bytes=$(docker_disk_usage_bytes 2>/dev/null) || bytes=""
            [[ $bytes =~ ^[0-9]+$ ]] || { printf 'error 0 -'; return 0; }
            printf 'ok %s -' "$bytes"; return 0 ;;
        browser:*)
            # Tarayıcı önbellek noktası: üretici dizinin tamamı değil yalnızca
            # adımın sileceği önbellek alt dizinleri ölçülür; boyut ile
            # temizlenebilir alan aynı şeydir (profil/ayar dosyaları hariç).
            local vendor=${source#browser:} vdir="" total=0 found=0 partial=0 dir="" bytes="" errfile="" errtext=""
            case $vendor in
                firefox) vdir="${XDG_CACHE_HOME:-$HOME/.cache}/mozilla/firefox" ;;
                *) vdir="${XDG_CACHE_HOME:-$HOME/.cache}/$vendor" ;;
            esac
            [[ -d $vdir ]] || { printf 'missing 0 -'; return 0; }
            while IFS= read -r dir; do
                [[ -d $dir ]] || continue
                errfile=$(mktemp 2>/dev/null) || { printf 'error 0 -'; return 0; }
                bytes=$(timeout "$KESIF_SPOT_TIMEOUT" du -sbx -- "$dir" 2>"$errfile" | cut -f1) || true
                errtext=$(cat -- "$errfile" 2>/dev/null || true)
                rm -f -- "$errfile"
                [[ -z $errtext ]] || partial=1
                if [[ $bytes =~ ^[0-9]+$ ]]; then
                    total=$((total + bytes))
                    found=1
                fi
            done < <(browser_cache_dirs "$vendor")
            if (( found == 0 )); then
                printf 'ok 0 -'
            elif (( partial )); then
                printf 'partial %s -' "$total"
            else
                printf 'ok %s -' "$total"
            fi
            return 0 ;;
        # journald dizini journalctl satırında sayıldığı için buradan çıkarılır.
        logs) du_args+=(--exclude=journal) ;;
    esac
    [[ -e $path ]] || { printf 'missing 0 -'; return 0; }
    # du'nun stderr'i izin hatasını ayırt eder (stdout'ta boyut, stderr'de hata).
    # du hatada da kısmi toplam yazabilir: stderr boş değilse sonuç tam değil,
    # "partial" işaretlenir; kısmi boyut "ok" gibi sunulmaz.
    errfile=$(mktemp 2>/dev/null) || { printf 'error 0 -'; return 0; }
    bytes=$(timeout "$KESIF_SPOT_TIMEOUT" du "${du_args[@]}" -- "$path" 2>"$errfile" | cut -f1) || true
    errtext=$(cat -- "$errfile" 2>/dev/null || true)
    rm -f -- "$errfile"
    if [[ -z $errtext && $bytes =~ ^[0-9]+$ ]]; then
        printf 'ok %s -' "$bytes"; return 0
    fi
    if kesif_permission_failure "$errtext" \
        && [[ $path != "$HOME" && $path != "$HOME"/* ]] \
        && [[ ${GUVENLI_TEMIZLIK_KESIF_SUDO:-1} != 0 ]] \
        && command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then
        # Ev dışı (kök) alan kullanıcı du'suna kapalı olabilir; parolasız sudo
        # varsa aynı ölçüm yinelenir ve raporda "sudo" notuyla açıkça
        # işaretlenir (salt okunur tarama sessizce kök yetkisi kazanmaz).
        # Parola sorulmaz. Kapatmak için: GUVENLI_TEMIZLIK_KESIF_SUDO=0.
        # sudo du da asılı kalabilir: kullanıcı du'suyla aynı zaman aşımı.
        sudo_errfile=$(mktemp 2>/dev/null) || sudo_errfile=""
        # sudo 1 ile çıkarsa (pipefail) boru hattı durumu bozulur; çıktı
        # yine de cut'a ulaşır, boşalma regex denetimine bırakılır.
        if [[ -n $sudo_errfile ]]; then
            sudo_bytes=$({ timeout "$KESIF_SPOT_TIMEOUT" sudo -n du "${du_args[@]}" -- "$path" 2>"$sudo_errfile" || true; } | cut -f1)
            sudo_errtext=$(cat -- "$sudo_errfile" 2>/dev/null || true)
            rm -f -- "$sudo_errfile"
        else
            sudo_bytes=$({ timeout "$KESIF_SPOT_TIMEOUT" sudo -n du "${du_args[@]}" -- "$path" 2>/dev/null || true; } | cut -f1)
            sudo_errtext="?"
        fi
        if [[ $sudo_bytes =~ ^[0-9]+$ ]]; then
            # sudo du da kısmi toplam + stderr verebilir: hata varsa sonuç
            # "ok" değil "partial" işaretlenir; aksi hâlde eksik boyut
            # "kök yetkisiyle ölçüldü" notuyla tam ölçüm gibi sunulurdu.
            if [[ -z $sudo_errtext ]]; then
                printf 'ok %s sudo' "$sudo_bytes"
            else
                printf 'partial %s sudo' "$sudo_bytes"
            fi
            return 0
        fi
    fi
    if [[ $bytes =~ ^[0-9]+$ ]]; then
        printf 'partial %s -' "$bytes"
    elif kesif_permission_failure "$errtext"; then
        printf 'denied 0 -'
    else
        printf 'error 0 -'
    fi
}

# JSON dizelerinde tırnak ve ters bölü kaçışı; yollar buradan geçer.
json_escape() {
    local s=${1-}
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    s=${s//$'\t'/\\t}
    printf '%s' "$s"
}

# --- Elle/harici yüklenmiş paket ve uygulamalar --------------------------
# --paketler yalnızca okur: dpkg durumu ve apt politika tablosundan paketin
# kaynağı tahmin edilir. Kaldırma ayrı modlarla ve yalnızca arayüzden yapılır;
# kayıt biçimi: "ad|sürüm|mimari|bayt|elle|kaynak" (elle: 1/0).

# paket_kaynaklari_hesapla: kurulu tüm paketlerin kaynağını paralel
# apt-cache parçalarıyla hesaplar, PAKET_KAYNAK[<ad>] = yerel | resmi | harici:<konak>
# biçiminde doldurur. Sınıflandırma awk içinde yapılır; paket başına süreç
# çalıştırmak binlerce pakette dakikalar sürerdi. Çıktı LC_ALL=C ile İngilizce
# alınır (yerel ayarı "Aday:" gibi etiketleri çevirir, ayrıştırmayı bozar).
# Kural: adayın deposu yoksa ya da kurulu sürüm hiçbir depoda yoksa "yerel";
# yoksa adayın deposunun konağına göre resmi/harici.
paket_kaynaklari_hesapla() {
    declare -gA PAKET_KAYNAK=()
    local -a tum=()
    local ad0 ad sinif
    while IFS= read -r ad0; do
        [[ -n $ad0 ]] && tum+=("$ad0")
    done < <(dpkg-query -W -f='${Package}\n' 2>/dev/null)
    (( ${#tum[@]} > 0 )) || return 0
    # apt-cache policy binlerce pakette ~10 sn sürer; 4 parçalı paralel koşu
    # duvar saatini böler, çıktı dosyaları tek awk ile işlenir.
    local gtmpd gparca gsayi gofset gidx gpid
    local -a gdosyalar=() gpidler=()
    gsayi=${#tum[@]}
    gparca=$(( (gsayi + 3) / 4 ))
    gtmpd=$(mktemp -d) || return 0
    gofset=0; gidx=0
    while (( gofset < gsayi )); do
        ( LC_ALL=C apt-cache policy "${tum[@]:gofset:gparca}" > "$gtmpd/pol.$gidx" 2>/dev/null ) &
        gpidler+=("$!")
        gdosyalar+=("$gtmpd/pol.$gidx")
        gofset=$((gofset + gparca)); gidx=$((gidx + 1))
    done
    for gpid in "${gpidler[@]}"; do
        wait "$gpid" || true
    done
    while IFS=$'\t' read -r ad sinif; do
        [[ -n $ad ]] && PAKET_KAYNAK[$ad]=$sinif
    done < <(awk '
        function flush() {
            if (pkg == "") return
            if (cand == "" || cand == "(none)") print pkg "\t" "yerel"
            else if (cand_repo == "") print pkg "\t" "yerel"
            else if (installed != "" && installed != cand && !installed_repo) print pkg "\t" "yerel"
            else {
                host = cand_repo
                sub(/^[a-zA-Z][a-zA-Z0-9+.-]*:\/\//, "", host)
                sub(/[/ ].*$/, "", host)
                if (host ~ /(ubuntu|debian|kali|raspbian)/) print pkg "\t" "resmi"
                else print pkg "\t" "harici:" host
            }
        }
        /^[^ \t]/ {
            flush()
            pkg = $0
            sub(/:$/, "", pkg)
            cand = ""; installed = ""; cand_repo = ""; curver = ""
            installed_repo = 0; cur_installed = 0
            next
        }
        /^  Candidate:/ { cand = $2; next }
        $1 == "***" { curver = $2; installed = $2; cur_installed = 1; next }
        NF == 2 && $1 !~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ { curver = $1; cur_installed = 0; next }
        $1 ~ /^[0-9]+$/ {
            if ($2 == "/var/lib/dpkg/status") next
            if (curver == cand && cand_repo == "") cand_repo = $2
            if (cur_installed) installed_repo = 1
            next
        }
        END { flush() }
    ' "${gdosyalar[@]}")
    rm -rf "$gtmpd"
}

# flatpak boyutunu (örn. "45.2 MB") bayta çevirir; anlaşılmayan biçimde 0.
flatpak_boyut_bayt() {
    local metin=${1//[[:space:]]/} sayi birim
    [[ $metin =~ ^[0-9] ]] || { echo 0; return; }
    sayi=$(printf '%s' "$metin" | sed -E 's/^([0-9]+([.][0-9]+)?).*/\1/')
    birim=${metin#"$sayi"}
    case $birim in
        KB) awk -v n="$sayi" 'BEGIN { printf "%d", n * 1024 }' ;;
        MB) awk -v n="$sayi" 'BEGIN { printf "%d", n * 1048576 }' ;;
        GB) awk -v n="$sayi" 'BEGIN { printf "%d", n * 1073741824 }' ;;
        *) printf '%s' "${sayi%%.*}" ;;
    esac
}

# Kayıt listesini boyutuna (4. alan) göre azalan sıralar, ilk N kaydını yazar.
paket_liste_sirala() {
    local sinir=$1
    shift
    (( $# > 0 )) || return 0
    # head erken kapanırsa sort SIGPIPE alır; awk girdinin tamamını okur.
    printf '%s\n' "$@" | LC_ALL=C sort -t'|' -k4,4rn | awk -v sinir="$sinir" 'NR <= sinir'
}

paketleri_topla() {
    YEREL_LISTE=()
    UCUNCU_LISTE=()
    RC_LISTE=()
    SNAP_LISTE=()
    FLATPAK_LISTE=()
    APPIMAGE_LISTE=()
    local -A elle=()
    local ad surum mimari boyutkb kaynak bayt el
    # apt-mark (~2 sn) policy hesabıyla çakışık arka planda çalışır.
    local mark_gecici mark_pid
    mark_gecici=$(mktemp) || mark_gecici=""
    mark_pid=""
    if [[ -n $mark_gecici ]]; then
        ( apt-mark showmanual > "$mark_gecici" 2>/dev/null ) &
        mark_pid=$!
    fi
    paket_kaynaklari_hesapla
    if [[ -n $mark_pid ]]; then
        wait "$mark_pid" || true
        while IFS= read -r ad; do
            [[ -n $ad ]] && elle[$ad]=1
        done < "$mark_gecici"
        rm -f "$mark_gecici"
    else
        while IFS= read -r ad; do
            [[ -n $ad ]] && elle[$ad]=1
        done < <(apt-mark showmanual 2>/dev/null)
    fi
    while IFS=$'\t' read -r ad surum mimari boyutkb durum; do
        [[ -n $ad && $durum == installed ]] || continue
        kaynak=${PAKET_KAYNAK[$ad]:-bilinmiyor}
        [[ $kaynak == resmi || $kaynak == bilinmiyor ]] && continue
        el=0
        [[ -n ${elle[$ad]:-} ]] && el=1
        bayt=$(( ${boyutkb:-0} * 1024 ))
        if [[ $kaynak == yerel ]]; then
            YEREL_LISTE+=("${ad}|${surum}|${mimari}|${bayt}|${el}|yerel")
        else
            UCUNCU_LISTE+=("${ad}|${surum}|${mimari}|${bayt}|${el}|${kaynak}")
        fi
    done < <(dpkg-query -W -f='${Package}\t${Version}\t${Architecture}\t${Installed-Size}\t${db:Status-Status}\n' 2>/dev/null)
    local rc_ad rc_surum rc_n rc_m rc_b
    local -a rc_adlar=() rc_surumler=()
    while read -r rc_ad rc_surum; do
        [[ -n $rc_ad ]] || continue
        rc_adlar+=("$rc_ad"); rc_surumler+=("$rc_surum")
    done < <(dpkg -l 2>/dev/null | awk '$1 == "rc" && NF >= 3 {print $2, $3}')
    if (( ${#rc_adlar[@]} > 0 )); then
        # Mimari/boyut tek dpkg-query koşusuyla alınır (paket başına çağrı pahalı).
        local -A rc_bilgi=()
        while IFS=$'\t' read -r rc_n rc_m rc_b; do
            [[ -n $rc_n ]] && rc_bilgi[$rc_n]="${rc_m}"$'\t'"${rc_b}"
        done < <(dpkg-query -W -f='${Package}\t${Architecture}\t${Installed-Size}\n' "${rc_adlar[@]}" 2>/dev/null)
        local idx
        for idx in "${!rc_adlar[@]}"; do
            rc_n=${rc_adlar[$idx]}
            rc_m=${rc_bilgi[$rc_n]:-}
            rc_b=${rc_m##*$'\t'}
            rc_m=${rc_m%%$'\t'*}
            RC_LISTE+=("${rc_n}|${rc_surumler[$idx]}|${rc_m:-?}|$(( ${rc_b:-0} * 1024 ))|0|rc")
        done
    fi
    if command -v snap >/dev/null 2>&1; then
        local snap_ad snap_surum _snap_rest
        while read -r snap_ad snap_surum _snap_rest; do
            [[ -n $snap_ad && $snap_ad != Name ]] || continue
            SNAP_LISTE+=("${snap_ad}|${snap_surum}|-|0|0|snap")
        done < <(snap list 2>/dev/null)
    fi
    if command -v flatpak >/dev/null 2>&1; then
        local fp_id fp_ad fp_surum fp_boyut fp_bayt
        while IFS=$'\t' read -r fp_id fp_ad fp_surum fp_boyut; do
            [[ -n $fp_id ]] || continue
            fp_bayt=$(flatpak_boyut_bayt "$fp_boyut")
            FLATPAK_LISTE+=("${fp_id}|${fp_surum}|-|${fp_bayt}|0|Flatpak: ${fp_ad}")
        done < <(flatpak list --app --columns=application,name,version,size 2>/dev/null)
    fi
    local yol boyut2
    while IFS= read -r -d '' yol; do
        boyut2=$(stat -c %s -- "$yol" 2>/dev/null || echo 0)
        APPIMAGE_LISTE+=("${yol}|-|-|${boyut2}|0|AppImage")
    done < <(find "$HOME" -maxdepth 4 -type f \( -iname '*.AppImage' -o -iname '*.appimage' \) -print0 2>/dev/null)
    # AppImage sürüm grupları: aynı taban adına sahip dosyalarda en yeni
    # sürüm belirlenir (latest=1), diğerleri eski sürüm sayılır. Sürümlerin
    # tamamı çözülebiliyorsa sıralama sürüm numarasına (sort -V), değilse
    # dosya zamanına (mtime) göre yapılır; eşit sürümde yeni mtime kazanır.
    # Kayıtlara 7. alan olarak taban adı, 8. alan olarak latest bayrağı
    # eklenir; sürüm alanı da gerçek sürümle doldurulur.
    if (( ${#APPIMAGE_LISTE[@]} > 0 )); then
        local -A _ai_anahtar=() _ai_taban=() _ai_surum=() _ai_zaman=() _ai_sayi=() _ai_en=()
        local _ai_kayit _ai_yol _ai_t _ai_s _ai_i _ai_g _ai_j _ai_best _ai_versiyonlu _ai_kazanan _ai_bayrak _ai_k
        local _ai_a1 _ai_a3 _ai_a4 _ai_a5 _a6
        _ai_i=0
        for _ai_kayit in "${APPIMAGE_LISTE[@]}"; do
            _ai_yol=${_ai_kayit%%|*}
            IFS=$'\t' read -r _ai_t _ai_s <<<"$(appimage_meta "$_ai_yol")"
            _ai_taban[$_ai_i]=$_ai_t
            _ai_k=$(printf '%s' "$_ai_t" | LC_ALL=C tr 'A-Z' 'a-z')
            _ai_anahtar[$_ai_i]=$_ai_k
            _ai_surum[$_ai_i]=$_ai_s
            _ai_zaman[$_ai_i]=$(stat -c %Y -- "$_ai_yol" 2>/dev/null || echo 0)
            _ai_sayi[$_ai_k]=$(( ${_ai_sayi[$_ai_k]:-0} + 1 ))
            _ai_i=$(( _ai_i + 1 ))
        done
        for _ai_g in "${!_ai_sayi[@]}"; do
            (( ${_ai_sayi[$_ai_g]} > 1 )) || continue
            _ai_best=-1
            _ai_versiyonlu=1
            for _ai_j in "${!_ai_anahtar[@]}"; do
                if [[ ${_ai_anahtar[$_ai_j]} == "$_ai_g" && ${_ai_surum[$_ai_j]} == "-" ]]; then
                    _ai_versiyonlu=0
                fi
            done
            if (( _ai_versiyonlu )); then
                _ai_kazanan=""
                for _ai_j in "${!_ai_anahtar[@]}"; do
                    [[ ${_ai_anahtar[$_ai_j]} == "$_ai_g" ]] || continue
                    _ai_kazanan="${_ai_surum[$_ai_j]}"$'\n'"${_ai_kazanan}"
                done
                _ai_kazanan=$(printf '%s' "$_ai_kazanan" | sort -V | tail -1)
            fi
            for _ai_j in "${!_ai_anahtar[@]}"; do
                [[ ${_ai_anahtar[$_ai_j]} == "$_ai_g" ]] || continue
                if (( _ai_versiyonlu )) && [[ ${_ai_surum[$_ai_j]} != "$_ai_kazanan" ]]; then
                    continue
                fi
                if (( _ai_best < 0 )); then
                    _ai_best=$_ai_j
                elif (( ${_ai_zaman[$_ai_j]} > ${_ai_zaman[$_ai_best]} )); then
                    _ai_best=$_ai_j
                fi
            done
            (( _ai_best >= 0 )) && _ai_en[$_ai_g]=$_ai_best
        done
        _ai_i=0
        for _ai_kayit in "${APPIMAGE_LISTE[@]}"; do
            _ai_bayrak=1
            if (( ${_ai_sayi[${_ai_anahtar[$_ai_i]}]} > 1 )) && [[ ${_ai_en[${_ai_anahtar[$_ai_i]}]:-} != "$_ai_i" ]]; then
                _ai_bayrak=0
            fi
            IFS='|' read -r _ai_a1 _ _ai_a3 _ai_a4 _ai_a5 _a6 <<<"$_ai_kayit"
            APPIMAGE_LISTE[$_ai_i]="${_ai_a1}|${_ai_surum[$_ai_i]}|${_ai_a3}|${_ai_a4}|${_ai_a5}|${_a6}|${_ai_taban[$_ai_i]}|${_ai_bayrak}"
            _ai_i=$(( _ai_i + 1 ))
        done
    fi
}

# appimage_meta <yol>: "<taban>\t<surum>" yazar. Taban, .AppImage uzantısı
# ve varsa mimari/platform ekleri (örn. -x86_64, -linux) atılmış dosya
# adıdır; sürüm, sondaki -<sayı...> / _<sayı...> parçasıdır (yoksa "-").
# Sürüm sonda değil de -v<sayı>-<platform> biçiminde ortadaysa da tanınır
# (örn. KelimeOgren-v101-platform-independent-x86_64): aksi hâlde aynı
# uygulamanın eski sürümü ayrı bir uygulama sanılıp "eski" işaretlenmez.
appimage_meta() {
    local ad=${1##*/} taban surum="-"
    # Uzantı karşılaştırması LC_ALL=C ile yapılır: tr_TR locale'inde
    # I→ı eşlemesi "AppImage"daki I'yı bozar, desen tutmaz.
    if [[ $(printf '%s' "${ad##*.}" | LC_ALL=C tr 'A-Z' 'a-z') == "appimage" ]]; then
        ad=${ad%.*}
    fi
    # Mimari/platform ekleri zincir yapabilir (örn. -x86_64-linux): bilinen
    # ekler tükenene kadar ardı ardına atılır.
    while :; do
        case $ad in
            *-x86_64) ad=${ad%-x86_64} ;;
            *-amd64) ad=${ad%-amd64} ;;
            *-aarch64) ad=${ad%-aarch64} ;;
            *-arm64) ad=${ad%-arm64} ;;
            *-i386) ad=${ad%-i386} ;;
            *-i686) ad=${ad%-i686} ;;
            *-x64) ad=${ad%-x64} ;;
            *-linux) ad=${ad%-linux} ;;
            *) break ;;
        esac
    done
    taban=$ad
    if [[ $ad =~ ^(.*)[-_][vV]?([0-9]+(\.[0-9]+)*)$ ]]; then
        taban=${BASH_REMATCH[1]}
        surum=${BASH_REMATCH[2]}
    elif [[ $ad =~ ^(.*)-[vV]([0-9]+(\.[0-9]+)*)- ]]; then
        taban=${BASH_REMATCH[1]}
        surum=${BASH_REMATCH[2]}
    fi
    printf '%s\t%s\n' "$taban" "$surum"
}

paket_grup_yaz() {
    local baslik=$1
    shift
    echo
    printf '%s: %s kayıt\n' "$baslik" "$#"
    local kayit ad surum mimari bayt el kaynak taban bayrak
    for kayit in "$@"; do
        IFS='|' read -r ad surum mimari bayt el kaynak taban bayrak <<<"$kayit"
        [[ $bayrak == 0 ]] && kaynak="eski sürüm (grup: $taban)"
        printf '  %-28s %-24s %10s  %s\n' "$ad" "$surum" "$(human_bytes "$bayt")" "$kaynak"
    done
}

paket_json_grup() {
    local ilk=1 kayit ad surum mimari bayt el kaynak taban bayrak manuel latest
    for kayit in "$@"; do
        IFS='|' read -r ad surum mimari bayt el kaynak taban bayrak <<<"$kayit"
        manuel=false
        [[ $el == 1 ]] && manuel=true
        latest=false
        [[ $bayrak == 1 ]] && latest=true
        (( ilk )) || printf ','
        ilk=0
        printf '\n    {"name": "%s", "version": "%s", "arch": "%s", "sizeBytes": %s, "manual": %s, "origin": "%s", "app": "%s", "latest": %s}' \
            "$(json_escape "$ad")" "$(json_escape "$surum")" "$(json_escape "$mimari")" "$bayt" "$manuel" "$(json_escape "$kaynak")" \
            "$(json_escape "$taban")" "$latest"
    done
}

# JSON raporu yazılamazsa ortak hata çıktısı; çağıran ardından 1 döner.
json_yazma_hata() {
    echo "JSON raporu yazılamadı: $JSON_FILE" >&2
    rm -f -- "$1"
}

paket_raporu() {
    if ! command -v dpkg-query >/dev/null 2>&1 || ! command -v apt-cache >/dev/null 2>&1; then
        echo "dpkg-query/apt-cache bulunamadı; paketler listelenemiyor." >&2
        return 1
    fi
    paketleri_topla
    mapfile -t YEREL_LISTE < <(paket_liste_sirala 100 "${YEREL_LISTE[@]}")
    mapfile -t UCUNCU_LISTE < <(paket_liste_sirala 100 "${UCUNCU_LISTE[@]}")
    mapfile -t RC_LISTE < <(paket_liste_sirala 200 "${RC_LISTE[@]}")
    mapfile -t SNAP_LISTE < <(paket_liste_sirala 100 "${SNAP_LISTE[@]}")
    mapfile -t FLATPAK_LISTE < <(paket_liste_sirala 100 "${FLATPAK_LISTE[@]}")
    mapfile -t APPIMAGE_LISTE < <(paket_liste_sirala 50 "${APPIMAGE_LISTE[@]}")
    echo "Harici uygulamalar (yalnızca listeleme; hiçbir şey silinmedi):"
    echo "Kaynak, apt politika tablosundan tahmin edilir; kaldırma arayüzden seçimle yapılır."
    paket_grup_yaz "Yerel .deb (depoda karşılığı yok)" "${YEREL_LISTE[@]}"
    paket_grup_yaz "Üçüncü taraf depoları" "${UCUNCU_LISTE[@]}"
    paket_grup_yaz "Artık yapılandırmalar (rc)" "${RC_LISTE[@]}"
    paket_grup_yaz "Snap uygulamaları" "${SNAP_LISTE[@]}"
    paket_grup_yaz "Flatpak uygulamaları" "${FLATPAK_LISTE[@]}"
    paket_grup_yaz "AppImage dosyaları" "${APPIMAGE_LISTE[@]}"
    if [[ -n $JSON_FILE ]]; then
        # Atomik yazım (--kesif raporuyla aynı ilke): yarım JSON yerine
        # önceki bütün rapor kalır.
        local json_tmp="${JSON_FILE}.tmp.$$"
        if ! {
            printf '{\n  "schema_version": %s,\n' "$RAPOR_SCHEMA_VERSION"
            printf '  "local": ['
            paket_json_grup "${YEREL_LISTE[@]}"
            printf '\n  ],\n  "thirdParty": ['
            paket_json_grup "${UCUNCU_LISTE[@]}"
            printf '\n  ],\n  "residual": ['
            paket_json_grup "${RC_LISTE[@]}"
            printf '\n  ],\n  "snap": ['
            paket_json_grup "${SNAP_LISTE[@]}"
            printf '\n  ],\n  "flatpak": ['
            paket_json_grup "${FLATPAK_LISTE[@]}"
            printf '\n  ],\n  "appImage": ['
            paket_json_grup "${APPIMAGE_LISTE[@]}"
            printf '\n  ]\n}\n'
        } > "$json_tmp"; then
            json_yazma_hata "$json_tmp"
            return 1
        fi
        if ! mv -f -- "$json_tmp" "$JSON_FILE"; then
            json_yazma_hata "$json_tmp"
            return 1
        fi
        echo "JSON raporu yazıldı: $JSON_FILE"
    fi
    return 0
}

paket_kaldir_calistir() {
    local -a gecerli=()
    local ad rc
    # Karakter aralıkları açıkça yazılır: tr_TR collation'ında [a-z], 'i' harfini içermez.
    for ad in "${PAKET_KALDIR_LIST[@]}"; do
        if [[ $ad =~ ^[abcdefghijklmnopqrstuvwxyz0123456789][abcdefghijklmnopqrstuvwxyz0123456789+.-]*$ ]]; then
            gecerli+=("$ad")
        else
            echo "Geçersiz paket adı atlandı: $ad" >&2
        fi
    done
    if (( ${#gecerli[@]} == 0 )); then
        echo "Kaldırılacak geçerli paket yok." >&2
        return 1
    fi
    if (( SIMULASYON )); then
        echo "Simülasyon: apt-get -s purge ${gecerli[*]}"
        DEBIAN_FRONTEND=noninteractive apt-get -s purge -y -- "${gecerli[@]}"
        return $?
    fi
    echo "Kaldırılıyor: apt-get purge ${gecerli[*]}"
    DEBIAN_FRONTEND=noninteractive sudo apt-get purge -y -- "${gecerli[@]}"
    rc=$?
    if (( rc != 0 )); then
        echo "apt-get purge başarısız (rc=$rc). Arayüzden kaldırma parolasız sudo kuralı ister; dar varsayılan kapsamda purge yok. Açmak için (bilinçli opt-in, tek komut): scripts/sudoers-kur.sh kur apt-snap-kaldirma — ya da uçbirimden elle çalıştırın." >&2
        return $rc
    fi
    # Makbuz: her paket dpkg durumundan yeniden denetlenir.
    local verified=0 kalan=0 ad2 durum
    for ad2 in "${gecerli[@]}"; do
        durum=$(dpkg-query -W -f='${Status}' -- "$ad2" 2>/dev/null) || durum=""
        if [[ $durum == *"install ok installed"* ]]; then
            kalan=$((kalan + 1))
            printf '  Doğrulama: paket hâlâ kurulu: %s\n' "$ad2" >&2
        else
            verified=$((verified + 1))
        fi
    done
    printf '  Doğrulama: %s/%s paket kaldırıldı\n' "$verified" "${#gecerli[@]}"
    if (( kalan > 0 )); then
        return 1
    fi
    return 0
}

uygulama_kaldir_calistir() {
    local -a gecerli=()
    local ad rc
    case $UYGULAMA_TUR in
        snap | flatpak) ;;
        *)
            echo "Bilinmeyen uygulama türü: $UYGULAMA_TUR (snap|flatpak)" >&2
            return 1
            ;;
    esac
    for ad in "${UYGULAMA_KALDIR_LIST[@]}"; do
        if [[ $UYGULAMA_TUR == snap && $ad =~ ^[abcdefghijklmnopqrstuvwxyz0123456789][abcdefghijklmnopqrstuvwxyz0123456789-]*$ ]]; then
            gecerli+=("$ad")
        elif [[ $UYGULAMA_TUR == flatpak && $ad =~ ^[abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789][abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-]*$ ]]; then
            gecerli+=("$ad")
        else
            echo "Geçersiz uygulama adı atlandı: $ad" >&2
        fi
    done
    if (( ${#gecerli[@]} == 0 )); then
        echo "Kaldırılacak geçerli uygulama yok." >&2
        return 1
    fi
    if (( SIMULASYON )); then
        echo "Simülasyon bu tür için yok; kaldırılacaklar: ${gecerli[*]}"
        return 0
    fi
    if [[ $UYGULAMA_TUR == snap ]]; then
        echo "Kaldırılıyor: snap remove ${gecerli[*]}"
        sudo snap remove "${gecerli[@]}"
        rc=$?
    else
        echo "Kaldırılıyor: flatpak uninstall ${gecerli[*]}"
        flatpak uninstall -y "${gecerli[@]}"
        rc=$?
    fi
    if (( rc != 0 )); then
        echo "Kaldırma başarısız (rc=$rc): $UYGULAMA_TUR" >&2
        return $rc
    fi
    # Makbuz: uygulama yeniden listelenerek denetlenir (araç yoksa atlanır).
    local verified=0 kalan=0 ad2 kurulu="" denetlendi=0
    if [[ $UYGULAMA_TUR == snap ]] && command -v snap >/dev/null 2>&1; then
        denetlendi=1
        for ad2 in "${gecerli[@]}"; do
            if snap list "$ad2" >/dev/null 2>&1; then
                kalan=$((kalan + 1))
                printf '  Doğrulama: uygulama hâlâ kurulu: %s\n' "$ad2" >&2
            else
                verified=$((verified + 1))
            fi
        done
    elif [[ $UYGULAMA_TUR == flatpak ]] && command -v flatpak >/dev/null 2>&1; then
        denetlendi=1
        kurulu=$(flatpak list --app --columns=application 2>/dev/null) || kurulu=""
        for ad2 in "${gecerli[@]}"; do
            if grep -Fxq -- "$ad2" <<<"$kurulu"; then
                kalan=$((kalan + 1))
                printf '  Doğrulama: uygulama hâlâ kurulu: %s\n' "$ad2" >&2
            else
                verified=$((verified + 1))
            fi
        done
    fi
    if (( denetlendi == 1 )); then
        printf '  Doğrulama: %s/%s uygulama kaldırıldı\n' "$verified" "${#gecerli[@]}"
        if (( kalan > 0 )); then
            return 1
        fi
    fi
    return 0
}

# Zamanlanmış keşif anlık görüntüsü: sabit noktaların ölçülen baytları
# durum dizinindeki TSV dosyaya yazılır; bir sonraki çalışmada önceki
# görüntüyle karşılaştırılıp eşik aşan büyümeler raporlanır ve (varsa)
# masaüstü bildirimi gönderilir. Ekstra dizinler (liste dışı büyük
# dizinler) kararsız küme olduğundan görüntüye girmez.
kesif_snapshot_dosyasi() {
    printf '%s\n' "${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik/kesif-son.tsv"
}

# kesif_snapshot_isle <satır...>: satırlar "yol<TAB>bayt<TAB>durum" biçimindedir
# (yalnızca ölçülen konumlar). Önceki görüntüyle karşılaştırır, uyarıları
# basar ve bildirir; sonra yeni görüntüyü atomik yazar. Hiç ölçülen konum
# yoksa önceki görüntü korunur ve 1 döner (zamanlanan hizmetin OnFailure
# bildirimi devreye girer).
kesif_snapshot_isle() {
    [[ $KESIF_ALERT_BYTES =~ ^[0-9]+$ ]] || KESIF_ALERT_BYTES=2147483648
    [[ $KESIF_ALERT_PCT =~ ^[0-9]+$ ]] || KESIF_ALERT_PCT=50
    local dosya durum_dizini gecici satir yol bayt durum onceki delta yuzde u govde="" say
    local -A onceki_map=()
    local -a uyarilar=()
    dosya=$(kesif_snapshot_dosyasi)
    durum_dizini=${dosya%/*}
    # Şema bekçisi: daha yeni görüntü sessizce yanlış okunup üzerine yazılmaz.
    if [[ -f $dosya ]]; then
        local kesif_schema
        kesif_schema=$(LC_ALL=C awk 'NR == 1 && /^# guvenli-temizlik kesif-tsv v[0-9]+$/ { sub(/.* v/, ""); print; exit }' "$dosya")
        if [[ $kesif_schema =~ ^[0-9]+$ ]] && (( 10#$kesif_schema > STATE_SCHEMA_VERSION )); then
            echo "Keşif görüntüsü şeması desteklenmiyor: sürüm $kesif_schema, desteklenen en fazla $STATE_SCHEMA_VERSION ($dosya). Görüntü korunuyor; betiği güncelleyin." >&2
            return 1
        fi
    fi
    if [[ -f $dosya ]]; then
        while IFS=$'\t' read -r yol bayt durum; do
            [[ $yol == \#* || -z $yol ]] && continue
            [[ $bayt =~ ^[0-9]+$ ]] || continue
            onceki_map["$yol"]=$bayt
        done < "$dosya"
    fi
    for satir in "$@"; do
        IFS=$'\t' read -r yol bayt durum <<<"$satir"
        onceki=${onceki_map["$yol"]:-}
        [[ -n $onceki ]] || continue
        delta=$(( bayt - onceki ))
        (( delta > 0 && delta >= KESIF_ALERT_BYTES )) || continue
        if (( onceki > 0 )); then
            yuzde=$(( delta * 100 / onceki ))
            (( yuzde >= KESIF_ALERT_PCT )) || continue
        else
            yuzde=0
        fi
        uyarilar+=("$(printf '%s +%s (önceki %s, +%s%%)' "$yol" "$(human_bytes "$delta")" "$(human_bytes "$onceki")" "$yuzde")")
    done
    if (( $# == 0 )); then
        echo "Zamanlanmış keşif: ölçülen konum yok; önceki görüntü korundu." >&2
        return 1
    fi
    # Bu koşuda ölçülemeyen konumların son bilinen değerleri korunur (eski):
    # aksi hâlde tek kötü koşu kıyas tabanını siler, sonraki iyi koşu sıfırdan
    # kıyas yapar ve aradaki büyük sıçrama uyarısız geçerdi. Korunan satır
    # "eski" durumuyla yazılır; yeniden ölçülünce normal satıra döner.
    local -A olculen=()
    local -a tasiyan=()
    local tasi_sayi=0
    for satir in "$@"; do
        IFS=$'\t' read -r yol bayt durum <<<"$satir"
        olculen["$yol"]=1
    done
    for yol in "${!onceki_map[@]}"; do
        [[ -n ${olculen["$yol"]:-} ]] && continue
        tasiyan+=("$(printf '%s\t%s\teski' "$yol" "${onceki_map[$yol]}")")
        tasi_sayi=$((tasi_sayi + 1))
    done
    mkdir -p -- "$durum_dizini" || return 1
    gecici="${dosya}.tmp.$$"
    if ! {
        printf '# guvenli-temizlik kesif-tsv v%s\n' "$STATE_SCHEMA_VERSION"
        printf '#at\t%s\n' "$(date +%s)"
        printf '%s\n' "$@"
        if (( ${#tasiyan[@]} > 0 )); then printf '%s\n' "${tasiyan[@]}"; fi
    } > "$gecici"; then
        echo "Keşif görüntüsü yazılamadı: $dosya" >&2
        rm -f -- "$gecici"
        return 1
    fi
    if ! mv -f -- "$gecici" "$dosya"; then
        echo "Keşif görüntüsü yazılamadı: $dosya" >&2
        rm -f -- "$gecici"
        return 1
    fi
    echo "Zamanlanmış keşif görüntüsü yazıldı: $dosya"
    if (( tasi_sayi > 0 )); then
        echo "Zamanlanmış keşif: $tasi_sayi konum bu koşuda ölçülemedi; son bilinen değeri korundu (eski)."
    fi
    prune_state_budget
    report_state_prune
    if (( ${#uyarilar[@]} > 0 )); then
        for u in "${uyarilar[@]}"; do
            echo "BÜYÜME UYARISI: $u"
        done
        if command -v notify-send >/dev/null 2>&1; then
            say=0
            for u in "${uyarilar[@]}"; do
                (( say < 3 )) || break
                govde+="$u"$'\n'
                say=$((say + 1))
            done
            if (( ${#uyarilar[@]} > 3 )); then
                govde+="$(( ${#uyarilar[@]} - 3 )) konum daha büyüdü."
            fi
            notify-send -a guvenli-temizlik -u normal "Güvenli Temizlik: alan büyümesi" "${govde%$'\n'}" >/dev/null 2>&1 || true
        fi
    fi
    return 0
}

kesif_report() {
    section "SİSTEM ŞİŞMESİ KEŞFİ (salt okunur)"
    echo "  Bilinen şişme noktaları ve bunların dışında kalan büyük dizinler ölçülür; büyükten küçüğe sıralanır."
    echo "  Hiçbir dosya silinmez; her satır ne olduğunu ve güvenli sonraki adımı söyler."
    echo

    local entry path label hint source step status bytes note sep=$'\x1f' extra_partial=false
    local -a measured=() kesif_rows=()
    local denied=0 failed=0 missing_count=0 total=0 partial_count=0 sudo_count=0
    # Sabit noktalar paralel ölçülür (çoğu du koşusudur; KESIF_PARALLEL'lı
    # gruplar hâlinde). Ölçüm sonucu dosya başına yazılır, sıra korunur.
    local spot_tmpdir="" spot_idx=0 _bg=0
    spot_tmpdir=$(mktemp -d) || spot_tmpdir=""
    if [[ -n $spot_tmpdir ]]; then
        for entry in "${KESIF_SPOTS[@]}"; do
            (
                IFS='|' read -r _sp _sl _sh _ss _st <<<"$entry"
                kesif_measure_spot "$_sp" "$_ss" > "$spot_tmpdir/$spot_idx"
                # Gerçek nokta ilerlemesi: ölçüm biter bitmez, tamamlanan sayısıyla
                # yazılır. Sayı noclobber dosyasıyla atomik alınır; birden çok iş
                # aynı anda bitse de sıra numaraları 1..N tekil kalır.
                if [[ ${GUVENLI_TEMIZLIK_UI:-0} == 1 ]]; then
                    _kesif_done=""
                    for ((_i = 1; _i <= ${#KESIF_SPOTS[@]}; _i++)); do
                        if ( set -o noclobber; : > "$spot_tmpdir/done.$_i" ) 2>/dev/null; then
                            _kesif_done=$_i
                            break
                        fi
                    done
                    # Yer bulunamazsa (olağanüstü durum) yanlış sayı yazma.
                    [[ -n $_kesif_done ]] && printf 'KESIF_PROGRESS %s/%s %s\n' "$_kesif_done" "${#KESIF_SPOTS[@]}" "$_sp" >&2
                fi
            ) &
            spot_idx=$((spot_idx + 1)); _bg=$((_bg + 1))
            if (( _bg >= KESIF_PARALLEL )); then
                wait || true
                _bg=0
            fi
        done
        wait || true
    fi
    spot_idx=0
    for entry in "${KESIF_SPOTS[@]}"; do
        IFS='|' read -r path label hint source step <<<"$entry"
        if [[ -n $spot_tmpdir ]]; then
            IFS=' ' read -r status bytes note < "$spot_tmpdir/$spot_idx"
        else
            IFS=' ' read -r status bytes note < <(kesif_measure_spot "$path" "$source")
        fi
        spot_idx=$((spot_idx + 1))
        note=${note:-}
        [[ -n $status ]] || status=error
        [[ $bytes =~ ^[0-9]+$ ]] || bytes=0
        if [[ $status == "missing" ]]; then
            missing_count=$((missing_count + 1))
            continue
        fi
        if [[ $status == "denied" ]]; then
            denied=$((denied + 1))
        elif [[ $status == "error" ]]; then
            failed=$((failed + 1))
        else
            total=$((total + bytes))
            [[ $status == "partial" ]] && partial_count=$((partial_count + 1))
            [[ $note == "sudo" ]] && sudo_count=$((sudo_count + 1))
        fi
        measured+=("$(printf '%020d%s%s%s%s%s%s%s%s%s%s%s%s' "$bytes" "$sep" "$path" "$sep" "$label" "$sep" "$hint" "$sep" "$step" "$sep" "$status" "$sep" "$note")")
        if [[ $status == "ok" || $status == "partial" ]]; then
            kesif_rows+=("$(printf '%s\t%s\t%s' "$path" "$bytes" "$status")")
        fi
    done
    [[ -n $spot_tmpdir ]] && rm -rf "$spot_tmpdir"

    # Sabit noktalar bitti; ek tarama ayrı ve uzun bir aşamadır (zaman aşımı
    # KESIF_EXTRA_TIMEOUT). Arayüz sayaçta bu aşamayı açıkça göstersin.
    if [[ ${GUVENLI_TEMIZLIK_UI:-0} == 1 ]]; then
        printf 'KESIF_PROGRESS ek tarama: /var ve ev dizinleri\n' >&2
    fi

    # Sabit listede olmayan büyük dizinler: en büyük KESIF_EXTRA_LIMIT tanesi.
    # Taramanın tamamlanıp tamamlanamadığı ayrı bildirilir: süre aşımı ya da
    # okuma hatası listeyi sessizce kısaltırdı.
    local extra_bytes extra_path extra_durum_dosyasi="" extra_durum=""
    extra_durum_dosyasi=$(mktemp 2>/dev/null) || extra_durum_dosyasi=""
    while IFS=$'\t' read -r extra_bytes extra_path; do
        [[ -z ${extra_path:-} ]] && continue
        total=$((total + extra_bytes))
        measured+=("$(printf '%020d%s%s%s%s%s%s%s%s%s%s%s%s' "$extra_bytes" "$sep" "$extra_path" "$sep" "Listede olmayan büyük dizin" "$sep" "listede yok; elle temizlenir — silmeden önce içeriğe bak" "$sep" "" "$sep" "ok" "$sep" "-")")
    done < <(kesif_extra_dirs "$extra_durum_dosyasi" | LC_ALL=C sort -t$'\t' -k1,1rn -k2,2 | awk -v sinir="$KESIF_EXTRA_LIMIT" 'NR <= sinir')
    if [[ -n $extra_durum_dosyasi ]]; then
        extra_durum=$(cat -- "$extra_durum_dosyasi" 2>/dev/null || true)
        rm -f -- "$extra_durum_dosyasi"
    fi
    [[ $extra_durum == kesik ]] && extra_partial=true || extra_partial=false

    printf '%-10s %-40s %s\n' "BOYUT" "KONUM" "NE YAPMALI"
    printf '%-10s %-40s %s\n' "----------" "----------------------------------------" "---------------------------------------"
    local -a json_spots=()
    local human count=0
    while IFS=$'\x1f' read -r bytes path label hint step status note; do
        [[ -z ${path:-} ]] && continue
        bytes=$((10#$bytes))
        count=$((count + 1))
        [[ $note == "-" ]] && note=""
        if [[ $status == "ok" || $status == "partial" ]]; then
            human=$(human_bytes "$bytes")
        else
            human="ölçülemedi"
        fi
        printf '%-10s %-40s %s\n' "$human" "$path" "$hint"
        if [[ $status == "denied" ]]; then
            printf '%-10s %-40s %s\n' "" "" "yetki yok: bu konum okunamıyor; yükseltilmiş yetkiyle ölçülebilir"
        elif [[ $status == "error" ]]; then
            printf '%-10s %-40s %s\n' "" "" "ölçüm başarısız: boyut alınamadı (izin hatası değil); komutu elle çalıştırıp kontrol edin"
        elif [[ $status == "partial" ]]; then
            printf '%-10s %-40s %s\n' "" "" "kısmi ölçüm: bazı alt dizinler okunamadı; boyut eksik olabilir"
        fi
        if [[ $note == "sudo" ]]; then
            printf '%-10s %-40s %s\n' "" "" "kök yetkisiyle ölçüldü (parolasız sudo)"
        fi
        json_spots+=("$(printf '    {"path": "%s", "label": "%s", "hint": "%s", "step": "%s", "bytes": %s, "status": "%s", "note": "%s"}' \
            "$(json_escape "$path")" "$(json_escape "$label")" "$(json_escape "$hint")" \
            "$(json_escape "$step")" "$bytes" "$status" "$(json_escape "$note")")")
    done < <(printf '%s\n' "${measured[@]}" | LC_ALL=C sort -t$'\x1f' -k1,1rn -k2,2)

    echo
    printf '  Ek tarama: /var (derinlik 2) ve ev dizini (sabit noktalarla çakışmayan en sığ dizinler); eşik %s, en fazla %s satır.\n' \
        "$(human_bytes "$KESIF_EXTRA_MIN_BYTES")" "$KESIF_EXTRA_LIMIT"
    if [[ $extra_partial == true ]]; then
        printf '  DİKKAT: ek tarama tamamlanamadı (süre aşımı ya da okuma hatası); listede olmayan büyük dizinler eksik olabilir.\n'
    fi
    printf '  Ölçülen toplam: %s (%s konum)\n' "$(human_bytes "$total")" "$count"
    if (( partial_count > 0 )); then
        printf '  Kısmen ölçülen: %s konum (bazı alt girdiler okunamadı; boyut eksik olabilir)\n' "$partial_count"
    fi
    if (( sudo_count > 0 )); then
        printf '  Kök yetkisiyle (sudo) ölçülen: %s konum\n' "$sudo_count"
    fi
    if (( denied > 0 )); then
        printf '  Yetki nedeniyle ölçülemeyen: %s konum (kök alanlar için parolasız sudo: sudo -n true)\n' "$denied"
    fi
    if (( failed > 0 )); then
        printf '  Ölçüm hatası nedeniyle ölçülemeyen: %s konum\n' "$failed"
    fi
    if (( missing_count > 0 )); then
        printf '  Bu sistemde bulunmayan: %s konum (listelenmedi)\n' "$missing_count"
    fi
    echo "  Bu mod hiçbir dosya silmez; temizlik için ilgili betik adımını kullanın."

    if [[ -n $JSON_FILE ]]; then
        # Atomik yazım: yarım kalan rapor yerine önceki bütün rapor kalır;
        # arayüz dosyayı hemen okur, kısmi JSON çözümleme hatasına dönmemeli.
        local json_tmp="${JSON_FILE}.tmp.$$"
        if ! {
            printf '{\n  "schema_version": %s,\n  "total_bytes": %s,\n  "extra_scan_partial": %s,\n  "spots": [\n' "$RAPOR_SCHEMA_VERSION" "$total" "$extra_partial"
            local first=1 spot
            for spot in "${json_spots[@]}"; do
                if (( first )); then first=0; else printf ',\n'; fi
                printf '%s' "$spot"
            done
            printf '\n  ]\n}\n'
        } > "$json_tmp"; then
            json_yazma_hata "$json_tmp"
            return 1
        fi
        if ! mv -f -- "$json_tmp" "$JSON_FILE"; then
            json_yazma_hata "$json_tmp"
            return 1
        fi
        echo "  JSON raporu yazıldı: $JSON_FILE"
    fi
    if (( KESIF_ZAMANLA == 1 )); then
        kesif_snapshot_isle "${kesif_rows[@]}" || return 1
    fi
    return 0
}

# --- Release imza doğrulama ve güncelleme ------------------------------------
# İmza: SHA256SUMS, gömülü kalıcı açık anahtarla (RELEASE_PUBKEY_PEM)
# doğrulanır. Uçucu anahtarla imzalanmış eski sürümler bu anahtarla
# doğrulanamaz — bilerek: güven zinciri tek kimlikte tutulur.
# GT_RELEASE_PUBKEY ortam değişkeni başka bir açık anahtar dosyası gösterir
# (testlerde ve anahtar değişimi geçişinde kullanılır).
release_pubkey_write() {
    # $1: yazılacak yol
    if [[ -n ${GT_RELEASE_PUBKEY:-} ]]; then
        [[ -r $GT_RELEASE_PUBKEY ]] || return 1
        cp -- "$GT_RELEASE_PUBKEY" "$1"
    else
        printf '%s\n' "$RELEASE_PUBKEY_PEM" >"$1"
    fi
}

release_pubkey_fingerprint() {
    # $1: pubkey dosyası → SPKI DER sha256 (varsa)
    openssl pkey -pubin -in "$1" -outform DER 2>/dev/null | sha256sum 2>/dev/null | awk '{print $1}'
}

# SHA256SUMS + imzasını doğrular. 0 = imza geçerli.
verify_sha256sums_signature() {
    local sums=$1 sig=$2 pub tmpdir rc
    [[ -r $sums ]] || { echo "SHA256SUMS okunamıyor: $sums" >&2; return 1; }
    [[ -r $sig ]] || { echo "İmza dosyası okunamıyor: $sig" >&2; return 1; }
    command -v openssl >/dev/null 2>&1 || { echo "openssl bulunamadı; imza doğrulanamıyor." >&2; return 1; }
    tmpdir=$(mktemp -d) || return 1
    pub="$tmpdir/release.pub"
    release_pubkey_write "$pub" || { echo "Açık anahtar yazılamadı." >&2; rm -rf -- "$tmpdir"; return 1; }
    if openssl pkeyutl -verify -pubin -inkey "$pub" -rawin -in "$sums" -sigfile "$sig" >/dev/null 2>&1; then
        rc=0
        echo "İmza geçerli (anahtar parmak izi: $(release_pubkey_fingerprint "$pub"))."
    else
        rc=1
        echo "İmza GEÇERSİZ: $sums (sig: $sig)" >&2
    fi
    rm -rf -- "$tmpdir"
    return $rc
}

imza_dogrula_calistir() {
    local sums=$IMZA_DOGRULA_FILE sig=${IMZA_DOGRULA_SIG:-}
    [[ -n $sig ]] || sig="${sums}.sig"
    verify_sha256sums_signature "$sums" "$sig" || return 1
    # İmza geçerliyse listelenen dosyalar da denetlenir (aynı dizindeyseler).
    local dir eksik=0 dosya
    dir=$(dirname -- "$sums")
    while IFS= read -r dosya; do
        [[ -n $dosya ]] || continue
        if [[ ! -f $dir/$dosya ]]; then
            eksik=$((eksik + 1))
        fi
    done < <(awk 'NF >= 2 {print $2}' "$sums" | sed 's/^\*//')
    if (( eksik == 0 )); then
        if (cd -- "$dir" && sha256sum -c -- "$sums" >/dev/null 2>&1); then
            echo "Özetler de doğrulandı: listedeki tüm dosyalar SHA256SUMS ile eşleşiyor."
        else
            echo "Özet denetimi BAŞARISIZ: listedeki bir dosya değişmiş görünüyor." >&2
            return 1
        fi
    else
        echo "BILGI: özetlerin $eksik dosyası bu dizinde yok; yalnızca imza doğrulandı. Dosyaları aynı dizine indirip tekrar koşun."
    fi
    return 0
}

# İndirilecek dosya: GT_GUNCELLE_ASSET_DIR varsa oradan kopyalanır (testler),
# yoksa curl (yoksa wget) ile indirilir.
guncelle_fetch() {
    local url=$1 dest=$2 name=$3
    if [[ -n ${GT_GUNCELLE_ASSET_DIR:-} ]]; then
        cp -- "$GT_GUNCELLE_ASSET_DIR/$name" "$dest"
        return
    fi
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --retry 2 -o "$dest" "$url"
    elif command -v wget >/dev/null 2>&1; then
        wget -q -O "$dest" "$url"
    else
        echo "curl ya da wget bulunamadı; güncelleme indirilemiyor." >&2
        return 1
    fi
}

guncelle_calistir() {
    command -v python3 >/dev/null 2>&1 || { echo "python3 bulunamadı; güncelleme denetlenemiyor." >&2; return 1; }
    command -v openssl >/dev/null 2>&1 || { echo "openssl bulunamadı; imza doğrulanamıyor (güncelleme yapılmaz)." >&2; return 1; }
    command -v sha256sum >/dev/null 2>&1 || { echo "sha256sum bulunamadı; özet doğrulanamıyor." >&2; return 1; }
    local tmpdir release_json tag ver
    tmpdir=$(mktemp -d) || return 1
    release_json="$tmpdir/release.json"
    if [[ -n ${GT_GUNCELLE_RELEASE_JSON:-} ]]; then
        cp -- "$GT_GUNCELLE_RELEASE_JSON" "$release_json" || { rm -rf -- "$tmpdir"; return 1; }
    else
        local api="https://api.github.com/repos/${GT_REPO}/releases/latest"
        if command -v curl >/dev/null 2>&1; then
            curl -fsSL --retry 2 -H 'Accept: application/vnd.github+json' -o "$release_json" "$api" \
                || { echo "Sürüm bilgisi alınamadı: $api" >&2; rm -rf -- "$tmpdir"; return 1; }
        elif command -v wget >/dev/null 2>&1; then
            wget -q -O "$release_json" "$api" || { echo "Sürüm bilgisi alınamadı: $api" >&2; rm -rf -- "$tmpdir"; return 1; }
        else
            echo "curl ya da wget bulunamadı; güncelleme denetlenemiyor." >&2; rm -rf -- "$tmpdir"; return 1
        fi
    fi
    tag=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("tag_name",""))' "$release_json" 2>/dev/null)
    [[ $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Geçersiz sürüm etiketi: ${tag:-yok}" >&2; rm -rf -- "$tmpdir"; return 1; }
    ver=${tag#v}
    local en_yeni
    en_yeni=$(printf '%s\n%s\n' "$SCRIPT_VERSION" "$ver" | LC_ALL=C sort -V | tail -n 1)
    if [[ $en_yeni != "$ver" || $ver == "$SCRIPT_VERSION" ]]; then
        echo "Güncel sürüm kullanılıyor ($SCRIPT_VERSION); en yeni sürüm: $tag."
        rm -rf -- "$tmpdir"
        return 0
    fi
    echo "Yeni sürüm var: $SCRIPT_VERSION -> $tag"
    if (( GUNCELLE_KONTROL == 1 )); then
        echo "--guncelle-kontrol: indirme/kurma yapılmadı. Kurmak için: $0 --guncelle"
        rm -rf -- "$tmpdir"
        return 0
    fi
    # Varlık adı kurulum düzenine göre seçilir.
    local asset_name="" sistem_paketi=0
    case $SCRIPT_DIR in
        */lib/guvenli-temizlik) sistem_paketi=1 ;;
    esac
    if (( sistem_paketi )); then
        if command -v dpkg >/dev/null 2>&1 && command -v apt-get >/dev/null 2>&1; then
            local deb_arch
            deb_arch=$(dpkg --print-architecture 2>/dev/null || uname -m)
            [[ $deb_arch == arm64 ]] || deb_arch=amd64
            asset_name="guvenli-temizlik_${ver}_${deb_arch}.deb"
        elif command -v rpm >/dev/null 2>&1; then
            asset_name="guvenli-temizlik-${tag}-1.fc42.$(uname -m).rpm"
        else
            echo "Sistem paketi düzeni algılandı ama apt/dnf bulunamadı; indirme yapılmadı." >&2
            rm -rf -- "$tmpdir"; return 1
        fi
    else
        asset_name="guvenli-temizlik-${tag}-src.tar.gz"
    fi
    local fname furl
    for fname in SHA256SUMS SHA256SUMS.sig SHA256SUMS.pub "$asset_name"; do
        furl=$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(next((a.get("browser_download_url","") for a in d.get("assets",[]) if a.get("name")==sys.argv[2]), ""))' "$release_json" "$fname")
        if [[ -z ${GT_GUNCELLE_ASSET_DIR:-} && -z $furl ]]; then
            echo "Varlık sürümde yok: $fname" >&2; rm -rf -- "$tmpdir"; return 1
        fi
        guncelle_fetch "$furl" "$tmpdir/$fname" "$fname" || { echo "İndirilemedi: $fname" >&2; rm -rf -- "$tmpdir"; return 1; }
    done
    if [[ -f $tmpdir/SHA256SUMS.pub ]]; then
        local gomulu indirilen
        gomulu=$(mktemp); release_pubkey_write "$gomulu" || gomulu=""
        indirilen=$(release_pubkey_fingerprint "$tmpdir/SHA256SUMS.pub")
        if [[ -n $gomulu && $(release_pubkey_fingerprint "$gomulu") != "$indirilen" ]]; then
            echo "İndirilen açık anahtar gömülü anahtarla uyuşmuyor; güncelleme durduruldu." >&2
            rm -f -- "$gomulu"; rm -rf -- "$tmpdir"; return 1
        fi
        [[ -n $gomulu ]] && rm -f -- "$gomulu"
    fi
    verify_sha256sums_signature "$tmpdir/SHA256SUMS" "$tmpdir/SHA256SUMS.sig" \
        || { echo "İmza doğrulanamadı; hiçbir şey değiştirilmedi." >&2; rm -rf -- "$tmpdir"; return 1; }
    # Yalnızca kurulacak varlığın özeti denetlenir.
    if ! awk -v a="$asset_name" '$2 == a || $2 == "*" a {print}' "$tmpdir/SHA256SUMS" | grep -q .; then
        echo "Özet satırı yok: $asset_name" >&2; rm -rf -- "$tmpdir"; return 1
    fi
    awk -v a="$asset_name" '$2 == a || $2 == "*" a {print}' "$tmpdir/SHA256SUMS" > "$tmpdir/beklenen.txt"
    if ! (cd -- "$tmpdir" && sha256sum -c -- beklenen.txt >/dev/null 2>&1); then
        echo "Özet uyuşmuyor: $asset_name değiştirilmiş görünüyor; güncelleme durduruldu." >&2
        rm -rf -- "$tmpdir"; return 1
    fi
    echo "İmza ve özet doğrulandı."
    if (( sistem_paketi )); then
        local rc=0
        if [[ $asset_name == *.deb ]]; then
            if (( EUID != 0 )) && command -v sudo >/dev/null 2>&1; then
                sudo apt-get install -y -- "$tmpdir/$asset_name" || rc=1
            elif (( EUID == 0 )); then
                apt-get install -y -- "$tmpdir/$asset_name" || rc=1
            else
                echo "Sistem paketi güncellemesi yönetici yetkisi gerektiriyor (sudo yok)." >&2; rc=1
            fi
        else
            if (( EUID != 0 )) && command -v sudo >/dev/null 2>&1; then
                sudo dnf install -y -- "$tmpdir/$asset_name" || rc=1
            elif (( EUID == 0 )); then
                dnf install -y -- "$tmpdir/$asset_name" || rc=1
            else
                echo "Sistem paketi güncellemesi yönetici yetkisi gerektiriyor (sudo yok)." >&2; rc=1
            fi
        fi
        rm -rf -- "$tmpdir"
        if (( rc == 0 )); then echo "Güncelleme tamamlandı: $tag (paket yöneticisiyle kuruldu)."; fi
        return $rc
    fi
    # Yerel kurulum: kaynak arşivinden betik + yardımcılar, önce yedek, sonra atomik değişim.
    local acma="$tmpdir/ac"
    mkdir -p -- "$acma" || { rm -rf -- "$tmpdir"; return 1; }
    tar -xzf "$tmpdir/$asset_name" -C "$acma" >/dev/null 2>&1 \
        || { echo "Kaynak arşivi açılamadı: $asset_name" >&2; rm -rf -- "$tmpdir"; return 1; }
    local kaynak="$acma/guvenli-temizlik-${tag}"
    local f
    for f in guvenli-temizlik.sh guvenli-temizlik-safe-delete.py guvenli-temizlik-envanter.py; do
        [[ -f $kaynak/$f ]] || { echo "Arşivde eksik: $f" >&2; rm -rf -- "$tmpdir"; return 1; }
    done
    local yedek
    yedek="${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik/guncelle-yedek-$(date '+%Y%m%d-%H%M%S')"
    mkdir -p -- "$yedek" || { rm -rf -- "$tmpdir"; return 1; }
    for f in guvenli-temizlik.sh guvenli-temizlik-safe-delete.py guvenli-temizlik-envanter.py; do
        [[ -f $SCRIPT_DIR/$f ]] && cp -a -- "$SCRIPT_DIR/$f" "$yedek/$f"
    done
    for f in guvenli-temizlik.sh guvenli-temizlik-safe-delete.py guvenli-temizlik-envanter.py; do
        local gecici_new="$SCRIPT_DIR/.gt-guncelle-$$.tmp"
        cp -- "$kaynak/$f" "$gecici_new" && mv -f -- "$gecici_new" "$SCRIPT_DIR/$f" \
            || { echo "Kurulum başarısız: $f (yedek: $yedek)" >&2; rm -rf -- "$tmpdir"; return 1; }
    done
    chmod +x -- "$SCRIPT_DIR/guvenli-temizlik.sh" 2>/dev/null || true
    rm -rf -- "$tmpdir"
    echo "Güncelleme tamamlandı: $SCRIPT_VERSION -> $tag"
    echo "Eski dosyalar yedeklendi: $yedek"
    echo "Not: arayüz ikilisi (guvenli-temizlik-ui) bu komutla güncellenmez; Release'teki ikiliyi indirin ya da --kurulum yolunu kullanın."
    return 0
}

# --- Çalıştırma ------------------------------------------------------------
check_dependencies
if [[ -n $IMZA_DOGRULA_FILE ]]; then
    imza_dogrula_calistir
    exit $?
fi
if (( GUNCELLE_MODE == 1 )); then
    guncelle_calistir
    exit $?
fi


# Çöp kutusu dizini varsayılanı (yalnızca mod etkinse anlamlı).
if (( TRASH_MODE == 1 )) && [[ -z ${TRASH_DIR:-} ]]; then
    TRASH_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik/cop-kutusu"
fi
if (( TRASH_MODE == 1 )); then
    TRASH_DIR=$(trash_root_or_exit "${TRASH_DIR:-}" "dizini")
fi

# --geri-al yalnızca çöp kutusundaki dosyaları geri alır; temizlik çalışmaz.
if (( RESTORE_MODE == 1 )); then
    if [[ -z ${RESTORE_TARGET:-} ]]; then
        RESTORE_TARGET="${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik/cop-kutusu"
        RESTORE_TARGET=$(ls -1d "$RESTORE_TARGET"/*/ 2>/dev/null | LC_ALL=C sort | tail -n 1)
        RESTORE_TARGET=${RESTORE_TARGET%/}
    fi
    if [[ -z ${RESTORE_TARGET:-} || ! -d ${RESTORE_TARGET:-} ]]; then
        echo "Geri alınacak çöp kutusu oturumu bulunamadı: ${RESTORE_TARGET:-}" >&2
        exit 1
    fi
    if ! command -v python3 >/dev/null 2>&1 || ! python3 --version >/dev/null 2>&1; then
        echo "Geri alma için Python 3 gerekli." >&2
        exit 1
    fi
    if [[ ! -f $SAFE_DELETE_HELPER || ! -r $SAFE_DELETE_HELPER ]]; then
        echo "Güvenli silme yardımcısı bulunamadı: $SAFE_DELETE_HELPER" >&2
        exit 1
    fi
    # Çıktı akarken basılır ve her geri yükleme anında izlenir: yardımcı
    # kısmen başarısız olsa da (rc != 0) başarılı kayıtlar korunur, kesinti
    # o ana kadarki kayıtları silmez. -u: yorumlayıcı çıktısı bloklanmadan
    # satır satır aksın ki iz anlık yazılsın.
    if python3 -u "$SAFE_DELETE_HELPER" restore "$HOME" "$RESTORE_TARGET" | while IFS= read -r _iz_line; do
        printf '%s\n' "$_iz_line"
        case $_iz_line in
            "Geri alındı: "*)
                iz_kaydi_yaz geri-alindi "${_iz_line#Geri alındı: }" geri-alma
                ;;
        esac
    done; then
        exit 0
    else
        exit "${PIPESTATUS[0]:-1}"
    fi
fi

# --cop-kutusu-temizle yalnızca çöp kutusundaki eski oturumları temizler;
# temizlik adımları çalışmaz.
if (( TRASH_CLEAN_MODE == 1 )); then
    TRASH_CLEAN_TARGET=$(trash_root_or_exit "${TRASH_CLEAN_TARGET:-}" "kökü")
    if [[ -z ${TRASH_CLEAN_TARGET:-} || ! -d ${TRASH_CLEAN_TARGET:-} ]]; then
        echo "Temizlenecek çöp kutusu kökü bulunamadı: ${TRASH_CLEAN_TARGET:-}" >&2
        exit 1
    fi
    setup_log
    log_line "=== Çöp kutusu temizleme başladı ==="
    section "ÇÖP KUTUSU TEMİZLİĞİ"
    printf '  Kök: %s\n' "$TRASH_CLEAN_TARGET"
    printf '  Saklama süresi: %s gün\n' "$TRASH_RETENTION_DAYS"
    trash_cleanup "$TRASH_CLEAN_TARGET"
    rc=$?
    log_line "=== Çöp kutusu temizleme bitti (çıkış $rc) ==="
    exit $rc
fi

# --islem-gunlugu: plan/apply işlem günlüğünü gösterir (salt okunur).
if (( ISLEM_GUNLUGU_MODE == 1 )); then
    section "İŞLEM GÜNLÜĞÜ"
    _ig=""
    if [[ -n ${ISLEM_GUNLUGU_FILE:-} ]]; then
        if [[ -r "$ISLEM_GUNLUGU_FILE" ]] && LC_ALL=C head -1 "$ISLEM_GUNLUGU_FILE" 2>/dev/null | grep -q '^# islem-gunlugu'; then
            _ig="$ISLEM_GUNLUGU_FILE"
        elif [[ -r "${ISLEM_GUNLUGU_FILE}.islem.tsv" ]]; then
            _ig="${ISLEM_GUNLUGU_FILE}.islem.tsv"
        elif [[ -r "$ISLEM_GUNLUGU_FILE" ]]; then
            _ig="$ISLEM_GUNLUGU_FILE"
        else
            _ig="${ISLEM_GUNLUGU_FILE}.islem.tsv"
        fi
    else
        _state_home="${XDG_STATE_HOME:-$HOME/.local/state}"
        # Öncelik: yarım kalmış günlük, sonra en son bilinen günlükler.
        _ig=""
        for _cand in \
            "$_state_home/guvenli-temizlik-ui/plan.tsv.islem.tsv" \
            "$_state_home/guvenli-temizlik-ui/plan-yeni.tsv.islem.tsv" \
            "$_state_home/guvenli-temizlik/islem-gunlugu-big.tsv" \
            "$_state_home/guvenli-temizlik/islem-gunlugu-dup.tsv" \
            "$_state_home/guvenli-temizlik/cop-kutusu/islem-gunlugu.tsv"; do
            if [[ -r "$_cand" ]]; then
                if LC_ALL=C grep -q $'^# durum\tsuruyor$' "$_cand" 2>/dev/null && ! LC_ALL=C grep -q $'^# sonuc\t' "$_cand" 2>/dev/null; then
                    _ig="$_cand"
                    break
                fi
                [[ -z $_ig ]] && _ig="$_cand"
            fi
        done
        [[ -z $_ig ]] && _ig="$_state_home/guvenli-temizlik-ui/plan.tsv.islem.tsv"
    fi
    islem_gunlugu_goster "$_ig"
    # Ek günlükler varsa kısa bilgi ver.
    _state_home="${XDG_STATE_HOME:-$HOME/.local/state}"
    for _cand in \
        "$_state_home/guvenli-temizlik-ui/plan.tsv.islem.tsv" \
        "$_state_home/guvenli-temizlik-ui/plan-yeni.tsv.islem.tsv" \
        "$_state_home/guvenli-temizlik/islem-gunlugu-big.tsv" \
        "$_state_home/guvenli-temizlik/islem-gunlugu-dup.tsv" \
        "$_state_home/guvenli-temizlik/cop-kutusu/islem-gunlugu.tsv"; do
        if [[ -r "$_cand" && "$_cand" != "$_ig" ]]; then
            echo "  Diğer günlük: $_cand"
        fi
    done
    exit 0
fi

# --adim-gunlugu: adım günlüğünü G-kodu ayrıntıları çözülerek gösterir (salt okunur).
if (( ADIM_GUNLUGU_MODE == 1 )); then
    section "ADIM GÜNLÜĞÜ"
    if [[ -n ${ADIM_GUNLUGU_FILE:-} ]]; then
        adim_gunlugu_goster "$ADIM_GUNLUGU_FILE"
    else
        adim_gunlugu_goster "$(adim_gunlugu_dosyasi)"
    fi
    exit 0
fi

# --cop-kutusu-durum salt okunur özet basar; TTY istemez, hiçbir şeyi silmez.
if (( TRASH_STATUS_MODE == 1 )); then
    TRASH_STATUS_TARGET=$(trash_root_or_exit "${TRASH_STATUS_TARGET:-}" "kökü")
    section "ÇÖP KUTUSU DURUMU"
    trash_status "$TRASH_STATUS_TARGET"
    exit 0
fi

# --cop-kutusu-bosalt tüm oturumları onayıyla kalıcı siler; makbuz basar.
if (( TRASH_EMPTY_MODE == 1 )); then
    TRASH_EMPTY_TARGET=$(trash_root_or_exit "${TRASH_EMPTY_TARGET:-}" "kökü")
    if [[ -z ${TRASH_EMPTY_TARGET:-} || ! -d ${TRASH_EMPTY_TARGET:-} ]]; then
        echo "Boşaltılacak çöp kutusu kökü bulunamadı: ${TRASH_EMPTY_TARGET:-}" >&2
        exit 1
    fi
    setup_log
    log_line "=== Çöp kutusu boşaltma başladı ==="
    section "ÇÖP KUTUSU BOŞALTMA"
    printf '  Kök: %s\n' "$TRASH_EMPTY_TARGET"
    trash_empty_all "$TRASH_EMPTY_TARGET"
    rc=$?
    log_line "=== Çöp kutusu boşaltma bitti (çıkış $rc) ==="
    exit $rc
fi

# --ayarlar yalnızca ayarlar ekranını açar; hiçbir temizlik adımı çalışmaz.
if (( SETTINGS_MODE == 1 )); then
    settings_menu
    exit 0
fi

# --kesif yalnızca ölçer ve raporlar; ölçülen hiçbir dosya silinmez,
# taşınmaz ya da değiştirilmez (zamanlanan kipte kendi görüntü kaydı yazılır
# ve durum bütçesi tarihsel kayıtları budayabilir). Onay sormaz, TTY istemez.
if (( KESIF_MODE == 1 )); then
    kesif_report || exit 1
    exit 0
fi

if (( KURULUM_MODE == 1 )); then
    _kurulum_script="$SCRIPT_DIR/install.sh"
    if [[ ! -f $_kurulum_script ]]; then
        echo "install.sh bulunamadı: $_kurulum_script (kurulum için ana betikle birlikte gelmeli)." >&2
        exit 1
    fi
    exec bash "$_kurulum_script" "${KURULUM_ARGS[@]}"
fi

# --paketler yalnızca listeler. Kaldırma --paket-kaldir/--uygulama-kaldir ile
# ve yalnızca arayüzden yapılır (yukarıdaki GUVENLI_TEMIZLIK_UI kapısı).
if (( PAKET_MODE == 1 )); then
    paket_raporu || exit 1
    exit 0
fi
if (( PAKET_KALDIR_MODE == 1 )); then
    paket_kaldir_calistir
    exit $?
fi
if (( UYGULAMA_KALDIR_MODE == 1 )); then
    uygulama_kaldir_calistir
    exit $?
fi

# --envanter ev dizinindeki eşik üstü dosyaları kalıcı durum dosyasıyla
# izler; taradığı hiçbir dosyayı silmez/taşımaz. Yazdığı tek şey kendi
# envanter.tsv durum dosyası (0600, atomik), istenirse --json raporu ve
# durum bütçesi kapsamında kendi tarihsel kayıtlarının budanmasıdır.
# Süre sınırı SCAN_TIMEOUT kullanılır; aşılırsa kısmi görüntü "KISMİ"
# uyarısıyla saklanır, sessizce tam sayılmaz.
if (( ENVANTER_MODE == 1 )); then
    if ! command -v python3 >/dev/null 2>&1; then
        echo "python3 bulunamadı; --envanter çalıştırılamıyor." >&2
        exit 1
    fi
    if [[ ! -f $ENVANTER_HELPER || ! -r $ENVANTER_HELPER ]]; then
        echo "Envanter yardımcısı bulunamadı ya da okunamıyor: $ENVANTER_HELPER" >&2
        exit 1
    fi
    ENVANTER_DURUM="${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik/envanter.tsv"
    envanter_args=(--home "$HOME" --durum-dosya "$ENVANTER_DURUM" \
        --min-bayt "$ENVANTER_MIN_BYTES" --limit "$ENVANTER_LIMIT" \
        --zaman-asimi "$SCAN_TIMEOUT" --arsiv-siniri "$ENVANTER_HISTORY" \
        --uyari-bayti "$ENVANTER_ALERT_BYTES" --bildirim "$ENVANTER_BILDIRIM")
    if [[ -n $JSON_FILE ]]; then
        envanter_args+=(--json "$JSON_FILE")
    fi
    if [[ ${ENVANTER_ARTIMLI:-0} == 1 ]]; then
        envanter_args+=(--artimli)
    fi
    _envanter_rc=0
    python3 "$ENVANTER_HELPER" "${envanter_args[@]}" || _envanter_rc=$?
    prune_state_budget
    report_state_prune
    exit $_envanter_rc
fi

CHECKPOINT_FILE="${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik/devam.nokta"

if (( RESET_RESUME == 1 )); then
    rm -f -- "$CHECKPOINT_FILE" 2>/dev/null || true
    echo "Devam noktası silindi."
    exit 0
fi

# --devam: kesintide kalan adımdan devam. Devam noktasındaki adımdan önceki
# adımlar atlanır (kullanıcı --sadece vermediyse).
if (( RESUME_FLAG == 1 )); then
    if [[ -r $CHECKPOINT_FILE ]]; then
        resume_step=$(cat "$CHECKPOINT_FILE" 2>/dev/null)
        if [[ -n $resume_step ]]; then
            echo "Devam noktası: $resume_step"
            if [[ -z $ONLY ]]; then
                # adımları sırayla topla, resume öncesi olanları SKIP'e ekle
                resume_skip=""
                for entry in "${STEP_TABLE[@]}"; do
                    sid=${entry%%:*}
                    [[ $sid == "$resume_step" ]] && break
                    resume_skip="${resume_skip:+$resume_skip }$sid"
                done
                if [[ -n $resume_skip ]]; then
                    if [[ -n $SKIP ]]; then
                        SKIP="$SKIP $resume_skip"
                    else
                        SKIP="$resume_skip"
                    fi
                fi
            fi
        fi
    else
        echo "Devam noktası bulunamadı; normal çalıştırma." >&2
    fi
fi

# --apply yalnızca plan dosyasındaki yolları işler; tarama, ölçüm ve onay
# adımları çalışmaz.
if [[ -n $APPLY_FILE ]]; then
    apply_plan "$APPLY_FILE" || exit 1
    exit 0
fi

section "TEMİZLİK ÖNCESİ DİSK DURUMU"
df -h / || echo "Disk durumu okunamadı."

echo "KORUMA:"
echo "- Opera / Chrome / Chromium / Firefox profilleri"
echo "- Kayıtlı site şifreleri ve Google hesap bilgileri"
echo "- Çerezler, oturumlar ve tarayıcı geçmişi"
echo "- Tarayıcı önbellekleri"
echo "- Proje dosyaları, konteynere bağlı Docker imajları ve volume'lar"
echo "- Python sanal ortamları (.venv) ve node_modules dizinleri"
echo
echo "Bu betik yukarıdaki verilere müdahale ETMEZ."

if [[ $DRY_RUN -eq 1 ]]; then
    echo
    echo "KURU ÇALIŞTIRMA MODU: hiçbir dosya silinmez, onay sorulmaz."
    echo "Her adımın tahmini kazanç miktarı raporlanır."
    if (( MIN_BYTES > 0 )); then
        echo "--min yalnızca gerçek çalıştırmada soruları filtreler; burada tüm adımlar raporlanır."
    fi
else
    setup_log
    log_line "=== Çalıştırma başladı ==="
    # Seçenekler de günlüğe yazılır: sonradan "hangi ayarlarla çalıştı?" sorusu
    # yalnızca günlükten yanıtlanabilsin.
    log_line "Seçenekler: --min=${MIN_BYTES} bayt, --sadece=${ONLY:-yok}, --atla=${SKIP:-yok}, --kategori=${CATEGORY_FILTER:-yok}, argümanlar: ${*:-yok}"
fi

if [[ -n $PLAN_FILE ]]; then
    if ! plan_begin; then
        echo "Plan dosyası yazılamadı: $PLAN_FILE" >&2
        exit 1
    fi
    echo
    echo "PLAN MODU: hiçbir dosya silinmez; adaylar ve dosya özetleri $PLAN_FILE dosyasına yazılır."
    echo "Plan modunda yalnızca dosya adımları (dup, big) çalışır; diğer adımlar plana yazılamaz."
    echo "DİKKAT: büyük dosya adımındaki tüm adaylar plana yazılır; --apply bunların hepsini siler."
fi

if [[ -n $ONLY ]]; then echo "Adım seçimi (--sadece): $ONLY"; fi
if [[ -n $SKIP ]]; then echo "Atlanacak adımlar (--atla): $SKIP"; fi
if [[ -n $CATEGORY_FILTER ]]; then echo "Kategori filtresi (--kategori): $CATEGORY_FILTER"; fi

if step_wanted apt; then
    section "1. APT ÖNBELLEĞİ"
    clean_step "APT paket önbelleği" measure_apt \
        "APT indirilen paket önbelleğini temizleyelim mi?" \
        "İndirilen .deb paketleri kalıcı silinir; gerekirse yeniden indirilir." \
        "/var/cache/apt/archives boyutu" \
        do_apt
else
    skip_step apt
fi

if step_wanted journal; then
    section "2. ESKİ SİSTEM GÜNLÜKLERİ"
    clean_step "14 günden eski systemd günlükleri" measure_journal \
        "14 günden eski systemd günlüklerini temizleyelim mi?" \
        "Üst sınır: tüm günlük dosyalarının boyutu; 14 günden yeni kayıtlar kalır, eski kayıtlar geri getirilemez." \
        "/var/log/journal + /run/log/journal boyutu" \
        do_journal
else
    skip_step journal
fi

if step_wanted tmpfiles; then
    section "3. SİSTEM GEÇİCİ DOSYALARI"
    clean_step "Süresi dolmuş geçici dosyalar" measure_tmpfiles \
        "systemd tarafından süresi dolmuş geçici dosyaları temizleyelim mi?" \
        "Süresi dolmuş geçici dosyalar kalıcı silinir; geri getirilemez." \
        "tmpfiles yaş hedefleri (yapılandırmadan okunan dizinler)" \
        do_tmpfiles
else
    skip_step tmpfiles
fi

if step_wanted npm; then
    section "4. NPM ÖNBELLEĞİ"
    # Araç/yol penceresi teşhisi clean_step içindedir (10.1): npm yoksa ya da
    # önbellek dizini yoksa adım G7/G8 ile atlanır; eskiden bu kolda yalnız
    # konsol satırı vardı ve adım günlüğünde iz kalmıyordu.
    clean_step "NPM indirme önbelleği" measure_npm \
        "NPM indirme önbelleğini temizleyelim mi?" \
        "İndirme önbelleği (_cacache) kalıcı silinir; gerekirse yeniden indirilir." \
        "npm önbelleğindeki _cacache boyutu" \
        do_npm
else
    skip_step npm
fi

if step_wanted docker; then
    section "5. DOCKER"
    # Önbilgi yalnız docker var VE daemon erişilebilirken basılır; kapalı
    # pencere (araç yok / daemon yok) clean_step teşhisine bırakılır ve
    # G7/G9 kaydını o yazar. Eskiden araç yok kolu yalnız konsol satırı
    # bırakır, adım günlüğüne iz yazmazdı. Yoklama sınırlıdır: asılı
    # daemon önbilgide bekletmez.
    if command -v docker >/dev/null 2>&1 && docker_erisim_var_mi; then
        docker system df || echo "Docker alan kullanımı okunamadı."

        echo
        echo "Bu işlem kullanılmayan Docker imajlarını (herhangi bir konteynerin başvurmadığı) ve build cache'in tamamını siler."
        echo "Silinen imajlar gerektiğinde yeniden indirilir; yerelde üretilip hiçbir yere gönderilmemiş imajlar geri getirilemez; bu yüzden silme öncesi imaj listesi durum dizinine kaydedilir."
        echo "Konteynerler ve volume'lar silinmez; sonraki derlemeler önbelleği yeniden oluşturur."
        echo
        echo "Sayfa önbelleği nedeniyle ölçüm sonuçları run-to-run değişebilir;"
        echo "aynı çalıştırma içinde adımların görelilik korunur."
        echo
    fi
    clean_step "Docker kullanılmayan imajlar ve build cache" measure_docker \
        "Kullanılmayan Docker imajları ve build cache'in tamamı temizlensin mi?" \
        "Kullanılmayan imajların geri kazanılabilir boyutu ve build cache'in tamamı; konteyner, volume ve DOCKER_KORU_IMAJLAR silinmez." \
        "kullanılmayan imajların geri kazanılabilir boyutu + build cache'in tamamı" \
        do_docker
else
    skip_step docker
fi

if step_wanted pip; then
    section "6. PYTHON PAKET ÖNBELLEKLERİ"
    # SC2088 yanlış pozitif: bu dize yalnızca ekranda gösterilir, yol olarak
    # genişletilmez; $HOME yazmak kullanıcıya gösterilen metni bozardı.
    # shellcheck disable=SC2088
    clean_step "pip ve uv paket önbellekleri" measure_python_cache \
        "pip ve uv indirme önbelleklerini temizleyelim mi?" \
        "Yalnızca indirme önbelleği silinir; kurulu paketler ve sanal ortamlar korunur." \
        "~/.cache/pip ve ~/.cache/uv boyutu" \
        do_python_cache
else
    skip_step pip
fi

if step_wanted pycache; then
    section "7. PYTHON DERLEME ARTIKLARI"
    clean_step "Python __pycache__ dizinleri" measure_pycache \
        "Ev dizinindeki __pycache__ dizinlerini temizleyelim mi?" \
        "Yalnızca __pycache__ dizinleri silinir; Python kaynak dosyalarına dokunulmaz. Boyut onaydan sonra ölçülür (ev dizini taraması pahalı olduğu için bu adım her zaman sorulur)." \
        "ev dizinindeki __pycache__ dizinlerinin boyutu (maxdepth 6)" \
        do_pycache --pahalı
else
    skip_step pycache
fi

if step_wanted cache; then
    section "8. YENİDEN OLUŞAN KULLANICI ÖNBELLEKLERİ"
    # SC2088 yanlış pozitif: dize ekranda gösterilir, yol olarak genişletilmez.
    # shellcheck disable=SC2088
    clean_step "Yeniden oluşan kullanıcı önbellekleri" measure_cache \
        "Yeniden oluşan kullanıcı önbelleklerini (küçük resimler, yazı tipi, shader, Go derleme) temizleyelim mi?" \
        "Yalnızca kendiliğinden yeniden oluşan önbellekler silinir (thumbnails, fontconfig, mesa_shader_cache, go-build); uygulama durumu, parolalar ve oturumlar etkilenmez." \
        "~/.cache altındaki yeniden oluşan önbelleklerin boyutu" \
        do_cache
else
    skip_step cache
fi

if step_wanted crash; then
    section "9. ÇÖKME RAPORLARI"
    clean_step "Çökme raporları" measure_crash \
        "/var/crash altındaki çökme raporlarını temizleyelim mi?" \
        "Çökme raporları kalıcı silinir ve geri getirilemez (sorun ayıklama bilgisi kaybolur)." \
        "/var/crash boyutu" \
        do_crash
else
    skip_step crash
fi

if step_wanted coredump; then
    section "10. ÇEKİRDEK DÖKÜMLERİ"
    clean_step "Çekirdek dökümleri" measure_coredump \
        "/var/lib/systemd/coredump altındaki çekirdek dökümlerini temizleyelim mi?" \
        "Çekirdek dökümleri kalıcı silinir ve geri getirilemez." \
        "/var/lib/systemd/coredump boyutu" \
        do_coredump
else
    skip_step coredump
fi

if step_wanted oldlogs; then
    section "11. ESKİ (ROTASYONLU) GÜNLÜKLER"
    clean_step "Eski (rotasyonlu) günlük dosyaları" measure_oldlogs \
        "Rotasyonlu eski günlük dosyalarını (.gz/.xz/.bz2 ve numaralı/tarihli kopyaları) temizleyelim mi?" \
        "Yalnızca rotasyonlu eski günlükler kalıcı silinir; güncel günlük dosyaları ve systemd journal kayıtları korunur." \
        "rotasyonlu eski günlük dosyalarının boyutu" \
        do_oldlogs
else
    skip_step oldlogs
fi

if step_wanted aptlists; then
    section "12. APT PAKET LİSTELERİ"
    clean_step "APT paket listeleri" measure_aptlists \
        "APT paket listelerini temizleyelim mi?" \
        "Paket listeleri kalıcı silinir; apt update ile yeniden indirilir. Kurulu paketler etkilenmez." \
        "/var/lib/apt/lists boyutu" \
        do_aptlists
else
    skip_step aptlists
fi

if step_wanted browsercache; then
    section "13. TARAYICI ÖNBELLEKLERİ"
    clean_step "Tarayıcı önbellekleri" measure_browsercache \
        "Tarayıcı önbelleklerini (Firefox, Chromium, Chrome, Brave, Edge, Vivaldi) temizleyelim mi?" \
        "Yalnızca önbellek dizinleri silinir (cache2, Cache, Code Cache); parolalar, çerezler, geçmiş ve oturumlar etkilenmez. Tarayıcı açıksa önce kapatmanız önerilir." \
        "tarayıcı önbellek dizinlerinin boyutu" \
        do_browsercache
else
    skip_step browsercache
fi

if step_wanted dup; then
    section "14. BİREBİR AYNI DOSYALAR"

    echo "  10 MB ve üzeri, aynı içerikli dosyalar listelenir; her grupta tutulacak kopya ve silinecekler seçilir."
    echo "  Gizli dizinler, .git, node_modules ve sanal ortamlar taranmaz."

    dup_prune
else
    skip_step dup
fi

if step_wanted big; then
    section "15. BÜYÜK DOSYALAR"

    echo "  Ev dizinindeki en büyük dosyalar bilgi amaçlı listelenir."
    echo "  10 MB ve üzeri, en fazla 15 dosya; gizli dizinler, .git, node_modules ve sanal ortamlar hariç."
    echo "  Gerçek modda numarayla seçilenler silinir; seçim yapılmazsa hiçbir şey silinmez."
    echo

    report_big_files
else
    skip_step big
fi

if [[ $DRY_RUN -eq 1 ]]; then
    section "KURU ÇALIŞTIRMA ÖZETİ"

    print_table "ADIM" "TAHMİNİ KAZANÇ" "${SUMMARY[@]}"
    echo
    printf '%s %s\n' "$(pad "TOPLAM (ölçülebilen)" 38)" "$(human_bytes "$TOTAL_BYTES")"
    echo
    if [[ -n $JSON_FILE ]]; then
        {
            printf '{\n  "schema_version": %s,\n  "total_bytes": %s,\n  "total": "%s",\n  "steps": [\n' "$RAPOR_SCHEMA_VERSION" "$TOTAL_BYTES" "$(human_bytes "$TOTAL_BYTES")"
            first=1
            for entry in "${JSON_ENTRIES[@]}"; do
                if (( first )); then first=0; else printf ',\n'; fi
                printf '    %s' "$entry"
            done
            printf '\n  ]\n}\n'
        } > "$JSON_FILE"
        echo "JSON raporu yazıldı: $JSON_FILE"
    fi
    echo "Hiçbir dosya silinmedi. Gerçek temizlik için --dry-run olmadan çalıştır."
elif [[ -n $PLAN_FILE ]]; then
    plan_diff_write
    section "PLAN ÖZETİ"

    print_table "ADIM" "PLANLANAN" "${SUMMARY[@]}"
    echo
    printf '  Plan dosyası: %s\n' "$PLAN_FILE"
    printf '  Plandaki aday: %s dosya, toplam %s\n' "$PLAN_COUNT" "$(human_bytes "$TOTAL_BYTES")"
    echo "  Hiçbir dosya silinmedi; plan modu yalnızca adayları ve dosya özetlerini yazar."
    if (( PLAN_COUNT == 0 )); then
        echo "  Plana yazılacak aday bulunamadı."
    else
        printf '  Uygulamak için: %s --apply %q\n' "$0" "$PLAN_FILE"
    fi
else
    section "TEMİZLİK SONRASI"

    if [[ -n $TOTAL_GAIN ]]; then
        printf '%s %s\n' "$(pad "TOPLAM KAZANÇ (ölçülen)" 38)" "$(human_bytes "$TOTAL_GAIN")"
    else
        printf '%s %s\n' "$(pad "TOPLAM KAZANÇ (ölçülen)" 38)" "ölçülemedi"
    fi
    echo
    print_table "ADIM" "DURUM" "${RESULTS[@]}"
    echo
    echo "  Not: kazançlar önce/sonra ölçümüyle belirlenir; Docker adımı tahmine dayalıdır."
    printf '  Başarılı: %s, atlandı: %s, başarısız: %s\n' \
        "$OK_COUNT" "$SKIPPED_COUNT" "$FAILED_COUNT"
    print_receipt_block
    log_line "=== Özet: başarılı $OK_COUNT, atlandı $SKIPPED_COUNT, başarısız $FAILED_COUNT, kazanç $(gain_text "${TOTAL_GAIN:-}") ==="
    if [[ -n $LOG_FILE ]]; then
        echo "  Günlük: $LOG_FILE"
    fi
    echo
    df -h / || echo "Disk durumu okunamadı."
fi

# Başarısız adım varsa çıkış kodu 0 olmamalı: betiği bir zamanlayıcıdan ya da
# başka bir betikten çağıran, "0" görünce temizliğin tamamlandığını sanmasın.
if (( FAILED_COUNT > 0 )); then
    echo "Bazı adımlar başarısız oldu (başarısız: $FAILED_COUNT); çıkış kodu 1." >&2
    exit 1
fi

# Başarılı tamamlanma: devam noktası temizlenir.
rm -f -- "${CHECKPOINT_FILE:-}" 2>/dev/null || true






