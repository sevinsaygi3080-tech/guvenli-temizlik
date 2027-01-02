# guvenli-temizlik icin bash tamamlamasi (madde 12).
# Bayrak listesi --help ciktisindan, adim listesi STEP_TABLE'dan uretildi;
# guvenli-temizlik-test.sh ikisini de kilitler.

_guvenli_temizlik() {
    local cur prev
    cur="${COMP_WORDS[COMP_CWORD]}"
    prev="${COMP_WORDS[COMP_CWORD-1]:-}"
    local flags=(--adim-gunlugu --apply --atla --ayarlar --cop-kutusu --cop-kutusu-bosalt --cop-kutusu-durum --cop-kutusu-temizle --devam --devam-sifirla --dogrula --dry-run --dup-kategori --envanter --geri-al --guncelle --guncelle-kontrol --help --imza-dogrula --islem-gunlugu --json --kategori --kesif --kesif-zamanla --kurulum --min --paket-kaldir --paketler --plan --sadece --simulasyon --surum --uygulama-kaldir --validate --version --yardim)
    local steps=(apt journal tmpfiles npm docker pip pycache cache crash coredump oldlogs aptlists browsercache dup big)
    local atla_steps=(apt journal tmpfiles npm docker pip pycache cache crash coredump oldlogs aptlists browsercache dup big conf env man dogrula ayarlar readme go)
    local cats=(belgeler gorseller arsivler video diger)
    COMPREPLY=()
    case "$prev" in
        --sadece|--atla)
            local list=("${steps[@]}")
            [[ "$prev" == --atla ]] && list=("${atla_steps[@]}")
            local seg="${cur##*,}"
            local head="${cur%$seg}"
            local s
            for s in "${list[@]}"; do
                [[ "$s" == "$seg"* ]] && COMPREPLY+=("$head$s")
            done
            return 0
            ;;
        --kategori|--dup-kategori)
            local seg2="${cur##*,}"
            local head2="${cur%$seg2}"
            local c
            for c in "${cats[@]}"; do
                [[ "$c" == "$seg2"* ]] && COMPREPLY+=("$head2$c")
            done
            return 0
            ;;
        --min)
            return 0
            ;;
    esac
    if [[ "$cur" == -* ]]; then
        local f
        for f in "${flags[@]}"; do
            [[ "$f" == "$cur"* ]] && COMPREPLY+=("$f")
        done
    fi
    return 0
}

complete -F _guvenli_temizlik guvenli-temizlik guvenli-temizlik.sh
