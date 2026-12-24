#!/usr/bin/env python3
"""Akıllı alan takibi (--envanter) yardımcısı.

Neden ayrı bir yardımcı? --kesif tek seferlik `du` ölçümü yapar, big/dup
adımları ise silme adayları için daraltılmış (gizli dizinler yok, eşik 10 MB,
derinlik sınırlı) bir tarama kullanır. İkisi de "yer nerede şişiyor, ne
büyüyor, ne uzun süredir el değmeden duruyor" sorusunu cevaplayamaz.

Bu yardımcı HOME altında eşik üstü her dosyayı (gizli dizinler ve korunan
yollar dahil) ölçer, önceki anlık görüntüyle karşılaştırır ve sonucu
durum dosyasına yazar. Ölçüm salt okunur kapsam içindir: hiçbir dosyayı
silmez, taşımaz ya da değiştirmez; yazdığı tek şey kendi durum dosyası
(ve istenirse --json raporu)dır. Silme kararı hâlâ big/dup adımlarındadır;
burada "korumali"/"cache" etiketleri yalnızca bilgidir.

Biçimler:
  Durum (TSV): başlık satırları "#" ile başlar; veri satırı:
    yol <TAB> gorunur_bayt <TAB> disk_bayt <TAB> mtime <TAB> atime
    <TAB> dev <TAB> ino <TAB> nlink <TAB> kategori <TAB> sayildi(1/0)
  Disk baytı = st_blocks * 512: dosyaya gerçekten ayrılan alan. Görünür
  boyuttan büyük fark (sparse dosya) ve aynı inode'un ikinci yolu
  (hardlink) toplamlara ikinci kez eklenmez; ikisi de ayrıca raporlanır.
"""
import argparse
import glob
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time

KATEGORILER = {
    "belgeler": {"pdf", "txt", "md", "rst", "doc", "docx", "odt", "rtf",
                 "csv", "tsv", "xls", "xlsx", "ods", "ppt", "pptx", "odp"},
    "gorseller": {"jpg", "jpeg", "png", "gif", "bmp", "svg", "webp", "heic",
                  "heif", "tif", "tiff", "avif"},
    "arsivler": {"zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "zst"},
    "video": {"mp4", "mkv", "avi", "mov", "webm", "flv", "wmv", "m4v",
              "mpeg", "mpg"},
}
UZANTI_KATEGORI = {uz: kat for kat, uzantilar in KATEGORILER.items()
                   for uz in uzantilar}

# big/dup taramasının dışladığı yollar: ölçülür ama aday yapılamayacağı
# raporda "korumali" etiketiyle söylenir (bkz. home_files varsayılan listesi).
KORUNAN_GORELI = (
    ".ssh", ".gnupg", ".pki", ".password-store",
    ".local/share/keyrings", ".local/share/kwalletd",
    ".config", ".var", ".mozilla", ".thunderbird",
)
CACHE_BILESENLER = {".cache", "__pycache__", "node_modules", ".npm",
                    ".gradle", ".cargo", ".rustup"}
GUN = 86400
# Durum şema sürümü — ana betikteki STATE_SCHEMA_VERSION ile aynı olmalı
# (sapma tests/test_envanter.py + guvenli-temizlik-test.sh kilidiyle yakalanır).
# Desteklenenden yeni sürüm okunursa yazma durdurulur (bkz. ana()).
SCHEMA_VERSION = 1
# Dosya sistemi doluluğu izlenen büyümeden bu kadar fazla artmışsa uyar:
# aradaki alan ev dışı dizinlerde, silinmiş-açık dosyalarda ya da
# dosya sisteminin kendi ayırmalarında demektir.
IZSIZ_UYARI_BAYT = 512 * 1024 * 1024


def dosya_sistemi(home):
    """HOME'u içeren dosya sisteminin toplam/kullanılan/boş alanını döner.

    statvfs üzerinden; hata durumunda None. Kullanılan alan ayrılmış
    blokları da içerir, bu yüzden `df` ile birebir aynıdır.
    """
    try:
        v = os.statvfs(home)
    except OSError:
        return None
    birim = v.f_frsize or v.f_bsize
    toplam = v.f_blocks * birim
    return {"total_bytes": toplam,
            "available_bytes": v.f_bavail * birim,
            "used_bytes": toplam - v.f_bfree * birim}


def acik_silinmisler():
    """Silinmiş ama hâlâ açık (alanı bırakılmamış) dosyaları lsof ile bulur.

    Dönüş: (kayıtlar, durum) — kayıt: {path, size_bytes, pid, command};
    durum: "ok" | "yok" (lsof bulunamadı) | "hata". Aynı (yol, boyut,
    inode) bir kez sayılır: aynı dosyayı iki FD ile açık tutmak alanı
    ikileştirmez. /memfd:, /dev/, /proc/ gibi sözde dosya sistemleri ve
    boru/soketler elenir; yalnızca yoldan silinmiş düzenli dosyalar kalır.
    Diğer kullanıcıların süreçleri yetki nedeniyle görünmeyebilir.
    """
    lsof = shutil.which("lsof")
    if not lsof:
        return [], "yok"
    try:
        sonuc = subprocess.run([lsof, "-nP", "+L1", "-F", "pcisn"],
                               capture_output=True, text=True,
                               errors="replace", timeout=30)
    except (OSError, subprocess.TimeoutExpired):
        return [], "hata"
    if sonuc.returncode not in (0, 1):
        return [], "hata"
    kayitlar = []
    gorulen = set()
    pid = komut = ""
    boyut = inode = None
    for satir in sonuc.stdout.splitlines():
        if not satir:
            continue
        etiket, icerik = satir[0], satir[1:]
        if etiket == "p":
            pid, komut, boyut, inode = icerik, "", None, None
        elif etiket == "c":
            komut = icerik
        elif etiket == "s":
            boyut = icerik
        elif etiket == "i":
            inode = icerik
        elif etiket == "n":
            ad = icerik
            # Bu FD'nin boyut/inode'unu al ve sıfırla: boyutsuz `n` satırı
            # bir önceki FD'nin boyutunu miras almasın.
            boyut_anlik, inode_anlik = boyut, inode
            boyut = inode = None
            if not ad.endswith(" (deleted)"):
                continue
            yol = ad[: -len(" (deleted)")]
            if not yol.startswith("/") or yol.startswith(
                    ("/memfd:", "/dev/", "/proc/")):
                continue
            try:
                bayt = int(boyut_anlik)
            except (TypeError, ValueError):
                continue
            anahtar = (yol, bayt, inode_anlik)
            if anahtar in gorulen:
                continue
            gorulen.add(anahtar)
            kayitlar.append({"path": yol, "size_bytes": bayt,
                             "pid": pid, "command": komut})
    kayitlar.sort(key=lambda k: k["size_bytes"], reverse=True)
    return kayitlar, "ok"


def kategori(yol):
    ad = os.path.basename(yol)
    if "." not in ad:
        return "diger"
    return UZANTI_KATEGORI.get(ad.rsplit(".", 1)[1].lower(), "diger")


def uzanti(yol):
    ad = os.path.basename(yol)
    if "." not in ad or ad.startswith(".") and ad.count(".") == 1:
        return "(uzantisiz)"
    return "." + ad.rsplit(".", 1)[1].lower()


def insan(bayt):
    b = float(bayt)
    for birim in ("B", "KB", "MB", "GB", "TB"):
        if b < 1000 or birim == "TB":
            return "%d %s" % (b, birim) if birim == "B" else "%.1f %s" % (b, birim)
        b /= 1000.0
    return "%.1f TB" % b


def isim_guvenli(yol):
    """Yol TSV'ye/JSON'a güvenle yazılabilir mi?

    Sekme/satır sonu TSV sütunlarını bozar; geçersiz UTF-8 baytlarından
    doğan vekil (surrogateescape) karakterler katı utf-8 yazımında
    UnicodeEncodeError ile taramayı çökertirdi: ikisi de "atlandı" sayılır.
    """
    return not any(c in "\t\n" or 0xD800 <= ord(c) <= 0xDFFF for c in yol)


def goreceli(home, yol):
    return os.path.relpath(yol, home)


def etiketler(home, yol, mtime, simdi, gorunur, disk, esik):
    rel = goreceli(home, yol)
    parcalar = rel.split(os.sep)
    et = []
    for korunan in KORUNAN_GORELI:
        if rel == korunan or rel.startswith(korunan + os.sep):
            et.append("korumali")
            break
    if parcalar[0] == ".cache" or any(p in CACHE_BILESENLER for p in parcalar):
        et.append("cache")
    if any(p == "Trash" for p in parcalar):
        et.append("cop")
    yas_gun = max(0, (simdi - int(mtime)) // GUN)
    if simdi - int(mtime) > 365 * GUN:
        et.append("eski-%dg" % yas_gun)
    if gorunur >= esik and gorunur - disk >= esik and gorunur >= 2 * max(disk, 1):
        et.append("sparse")
    return et


def dir_anahtar(home, yol, seviye):
    """Dosyanın HOME'a göreli seviye 1/2 dizin anahtarı."""
    rel = goreceli(home, yol)
    parca = rel.split(os.sep)
    if len(parca) == 1:
        return "."
    return os.sep.join(parca[:seviye])


# Kullanıcının her gün baktığı seviye 1 klasörleri: boyuta göre limit dışı
# kalsalar bile rapordan düşmez (İndirilenler küçük dosyalarla dolu olsa bile
# özet görünür kalır). XDG user-dirs adları ile yaygın yerel adlar birlikte.
SABIT_KULLANICI_DIZINLERI = frozenset({
    "İndirilenler", "Downloads", "downloads", "download", "Download",
    "Belgeler", "Documents", "docs",
    "Masaüstü", "Desktop", "Masaustu",
    "Müzik", "Music",
    "Görüntüler", "Pictures", "Resimler",
    "Videolar", "Videos",
    "Genel", "Public", "Ortak",
    "Şablonlar", "Templates",
    ".cache", ".config", ".local", ".var",
    ".npm", ".cargo", ".rustup", ".gradle", ".m2",
})


def _sifir_dizinagg():
    return {"gorulen": 0, "sayi": 0, "disk": 0, "gorunur": 0,
            "kucuk_sayi": 0, "kucuk_disk": 0, "atlanan_isim": 0}


def yuru(home, esik, sure_siniri, artimli=False, onceki=None):
    """HOME altındaki düzenli dosyaları ölçer.

    Dönüş: (satırlar, istatistik sözlüğü). Satır: yol, gorunur, disk, mtime,
    atime, dev, ino, nlink, kategori, sayildi. Eşik üstü dosyalar satır
    olarak saklanır; eşik altı dosyalar tek tek saklanmaz ama dizin
    toplamlarına (seviye 1/2, sert bağlantı bir kez) ve küçük-dosya
    istatistiğine girer: binlerce küçük dosyanın şişmesi görünmez kalmasın.
    Gizli dizinler ve korunan yollar bilerek dışlanmaz; sembolik bağlantılar
    izlenmez. Süre aşılırsa yarım kalan tarama kısmi sayılır ve olduğu gibi
    döndürülür: big adımının aksine kısmi sonuç "hiçbir şey" yerine "eksik
    bilgiyle" raporlanır.

    Artımlı kip (artimli + onceki=(satırlar, meta)): derinliği >= 2 olan ve
    parmak izi (dizin mtime/ctime/dev/ino) önceki görüntüyle birebir aynı
    dizinler inilmeden atlanır; satırları ve dizin toplamları önceki
    görüntüden taşınır. Sınır: dosya İÇERİĞİNİN yerinde değişmesi üst
    dizinin mtime'ını değiştirmez; bu yüzden artımlı görüntü değişiklikleri
    ancak üst dizin değişince (ekleme/silme/yeniden adlandırma) ya da tam
    taramada görür. Envanter yalnızca izleme içindir; silme kararları
    big/dup adımlarında taze anlık görüntülerle verilir.
    """
    satirlar = []
    ist = {"gorulen": 0, "atlanen_isim": 0, "reddedilen": 0, "tamam": True,
           "kucuk_sayi": 0, "kucuk_disk": 0, "dizinler": {1: {}, 2: {}},
           "dizinagg": {}, "artimli_dizin": 0}
    son_tarih = time.monotonic() + sure_siniri
    sayilan_ino = set()
    prev_agg = {}
    prev_by_prefix = {}
    if artimli and onceki:
        _prev_rows, _prev_meta = onceki
        prev_agg = (_prev_meta or {}).get("dizinagg") or {}
        for r in _prev_rows:
            rel_r = goreceli(home, r["yol"])
            parca_r = rel_r.split(os.sep)
            for d in range(2, len(parca_r)):
                prev_by_prefix.setdefault(os.sep.join(parca_r[:d]), []).append(r)
    agg_direct = {}
    fp_map = {}

    def agg_ekle(hedef, kaynak):
        for k in ("gorulen", "sayi", "disk", "gorunur",
                  "kucuk_sayi", "kucuk_disk", "atlanan_isim"):
            hedef[k] += kaynak.get(k, 0)

    yigin = [(home, ".", None, False)]
    sayac = 0
    while yigin:
        dizin, rel, ust_rel, bitti = yigin.pop()
        if bitti:
            toplam = agg_direct.pop(rel, _sifir_dizinagg())
            kayit = dict(toplam)
            fp = fp_map.get(rel)
            if fp:
                kayit.update(fp)
            ist["dizinagg"][rel] = kayit
            if ust_rel is not None:
                agg_ekle(agg_direct.setdefault(ust_rel, _sifir_dizinagg()), toplam)
            continue
        # Parmak izi (yalnızca alt dizinlerde; kök her koşuda inilir).
        fp = None
        if rel != ".":
            try:
                st_d = os.lstat(dizin)
                fp = {"mtime_ns": st_d.st_mtime_ns, "ctime_ns": st_d.st_ctime_ns,
                      "dev": st_d.st_dev, "ino": st_d.st_ino}
                fp_map[rel] = fp
            except OSError:
                ist["reddedilen"] += 1
        # Artımlı yeniden kullanım: derinlik >= 2 ve parmak izi aynıysa inme.
        if artimli and fp is not None and os.sep in rel:
            pagg = prev_agg.get(rel)
            if pagg and all(pagg.get(k) == fp[k]
                            for k in ("mtime_ns", "ctime_ns", "dev", "ino")):
                tasinan = {k: int(pagg.get(k, 0)) for k in
                           ("gorulen", "sayi", "disk", "gorunur",
                            "kucuk_sayi", "kucuk_disk", "atlanan_isim")}
                agg_direct[rel] = tasinan
                ist["gorulen"] += tasinan["gorulen"]
                ist["atlanen_isim"] += tasinan["atlanan_isim"]
                ist["kucuk_sayi"] += tasinan["kucuk_sayi"]
                ist["kucuk_disk"] += tasinan["kucuk_disk"]
                parca = rel.split(os.sep)
                for seviye, anahtar in ((1, parca[0]), (2, os.sep.join(parca[:2]))):
                    g = ist["dizinler"][seviye].setdefault(
                        anahtar, {"disk": 0, "gorunur": 0, "sayi": 0})
                    g["disk"] += tasinan["disk"]
                    g["gorunur"] += tasinan["gorunur"]
                    g["sayi"] += tasinan["sayi"]
                for r in prev_by_prefix.get(rel, []):
                    satirlar.append(dict(r))
                    sayilan_ino.add((r["dev"], r["ino"]))
                ist["artimli_dizin"] += 1
                yigin.append((dizin, rel, ust_rel, True))
                continue
        try:
            with os.scandir(dizin) as it:
                girdiler = sorted(it, key=lambda g: g.name)
        except OSError:
            ist["reddedilen"] += 1
            continue
        dogrudan = agg_direct.setdefault(rel, _sifir_dizinagg())
        alt_dizinler = []
        for girdi in girdiler:
            sayac += 1
            if sayac % 512 == 0 and time.monotonic() > son_tarih:
                ist["tamam"] = False
                return satirlar, ist
            try:
                if girdi.is_dir(follow_symlinks=False):
                    alt_dizinler.append(girdi.path)
                    continue
                if not girdi.is_file(follow_symlinks=False):
                    continue
                st = girdi.stat(follow_symlinks=False)
            except OSError:
                ist["reddedilen"] += 1
                continue
            ist["gorulen"] += 1
            dogrudan["gorulen"] += 1
            gorunur = st.st_size
            disk = (st.st_blocks or 0) * 512
            yol = girdi.path
            anahtar = (st.st_dev, st.st_ino)
            sayildi = 1 if anahtar not in sayilan_ino else 0
            sayilan_ino.add(anahtar)
            if sayildi:
                dogrudan["sayi"] += 1
                dogrudan["disk"] += disk
                dogrudan["gorunur"] += gorunur
                for seviye in (1, 2):
                    g = ist["dizinler"][seviye].setdefault(
                        dir_anahtar(home, yol, seviye),
                        {"disk": 0, "gorunur": 0, "sayi": 0})
                    g["disk"] += disk
                    g["gorunur"] += gorunur
                    g["sayi"] += 1
            if gorunur < esik and disk < esik:
                if sayildi:
                    ist["kucuk_sayi"] += 1
                    ist["kucuk_disk"] += disk
                    dogrudan["kucuk_sayi"] += 1
                    dogrudan["kucuk_disk"] += disk
                continue
            if not isim_guvenli(yol):
                # TSV/JSON bu adları güvenle taşıyamaz; sessizce yutmak
                # yerine say. (Dizin toplamına yukarıda zaten girdi.)
                ist["atlanen_isim"] += 1
                dogrudan["atlanan_isim"] += 1
                continue
            satirlar.append({
                "yol": yol, "gorunur": gorunur, "disk": disk,
                "mtime": int(st.st_mtime), "atime": int(st.st_atime),
                "dev": st.st_dev, "ino": st.st_ino, "nlink": st.st_nlink,
                "kategori": kategori(yol), "sayildi": sayildi,
            })
        yigin.append((dizin, rel, ust_rel, True))
        for alt in alt_dizinler:
            alt_rel = alt[len(home) + 1:] if alt.startswith(home + os.sep) else \
                goreceli(home, alt)
            yigin.append((alt, alt_rel, rel, False))
    return satirlar, ist

def oncekiyi_oku(dosya):
    """Önceki durum dosyasını okur.

    Dönüş: (satırlar, home, bozuk_sayısı, meta). meta: {created, complete,
    dizinler: {1: {yol: {disk, gorunur, sayi}}, 2: {...}}}. Eski biçim
    (dizin satırları yok) dizinler={} ile döner; çağıran farkı uydurmaz.
    """
    satirlar, home, bozuk = [], None, 0
    meta = {"created": None, "complete": True, "fs": None, "schema": None,
            "dizinler": {1: {}, 2: {}}, "dizinagg": {}}
    try:
        with open(dosya, encoding="utf-8", errors="surrogateescape") as fh:
            for satir in fh:
                satir = satir.rstrip("\n")
                if satir.startswith("#"):
                    govde = satir[1:]
                    if govde.startswith(" "):
                        govde = govde[1:]
                    parca = govde.split("\t")
                    if len(parca) == 2 and parca[0] == "home":
                        home = parca[1]
                    elif len(parca) == 2 and parca[0] == "schema":
                        try:
                            meta["schema"] = int(parca[1])
                        except ValueError:
                            bozuk += 1
                    elif len(parca) == 2 and parca[0] == "created":
                        try:
                            meta["created"] = int(parca[1])
                        except ValueError:
                            bozuk += 1
                    elif len(parca) == 2 and parca[0] == "complete":
                        meta["complete"] = parca[1] == "1"
                    elif len(parca) == 4 and parca[0] == "fs":
                        try:
                            meta["fs"] = {
                                "total_bytes": int(parca[1]),
                                "available_bytes": int(parca[2]),
                                "used_bytes": int(parca[3]),
                            }
                        except ValueError:
                            bozuk += 1
                    elif len(parca) == 5 and parca[0] in ("dir1", "dir2"):
                        try:
                            meta["dizinler"][int(parca[0][-1])][parca[1]] = {
                                "disk": int(parca[2]),
                                "gorunur": int(parca[3]),
                                "sayi": int(parca[4]),
                            }
                        except ValueError:
                            bozuk += 1
                    elif len(parca) == 13 and parca[0] == "dizinagg":
                        # rel, mtime_ns, ctime_ns, dev, ino, disk, gorunur, sayi,
                        # gorulen, kucuk_sayi, kucuk_disk, atlanan_isim
                        try:
                            meta["dizinagg"][parca[1]] = {
                                "mtime_ns": int(parca[2]), "ctime_ns": int(parca[3]),
                                "dev": int(parca[4]), "ino": int(parca[5]),
                                "disk": int(parca[6]), "gorunur": int(parca[7]),
                                "sayi": int(parca[8]), "gorulen": int(parca[9]),
                                "kucuk_sayi": int(parca[10]),
                                "kucuk_disk": int(parca[11]),
                                "atlanan_isim": int(parca[12]),
                            }
                        except ValueError:
                            bozuk += 1
                    continue
                alan = satir.split("\t")
                if len(alan) != 10:
                    bozuk += 1
                    continue
                try:
                    satirlar.append({
                        "yol": alan[0], "gorunur": int(alan[1]),
                        "disk": int(alan[2]), "mtime": int(alan[3]),
                        "atime": int(alan[4]), "dev": int(alan[5]),
                        "ino": int(alan[6]), "nlink": int(alan[7]),
                        "kategori": alan[8], "sayildi": int(alan[9]),
                    })
                except ValueError:
                    bozuk += 1
    except OSError:
        return [], None, 0, meta
    return satirlar, home, bozuk, meta


def arsivle(durum_dosya, onceki_created, sinir):
    """Önceki durum dosyasını arsiv/ altına tarihli kopya olarak saklar.

    En fazla `sinir` görüntü tutulur (0 = arşivleme kapalı). Dönüş: arşiv
    dizini ya da None. Hata çağırana ait değildir: arşiv kopyası
    alınamazsa tarama yine de sürer, uyarı stderr'e yazılır.
    """
    if sinir <= 0 or not os.path.isfile(durum_dosya):
        return None
    arsiv_dizin = os.path.join(os.path.dirname(os.path.abspath(durum_dosya)),
                               "arsiv")
    try:
        os.makedirs(arsiv_dizin, mode=0o700, exist_ok=True)
        damga = onceki_created
        if damga is None:
            damga = int(os.path.getmtime(durum_dosya))
        # Sıkı ardışık çalıştırmalar (deneme, zamanlayıcı + elle) arşivi
        # birbirinin aynı görüntülerle doldurup eğilim penceresini
        # saatler içinde tüketmesin: son arşiv noktasından 1 saatten
        # yakın önceki görüntü ayrıca saklanmaz.
        for mevcut in glob.glob(os.path.join(arsiv_dizin, "envanter-*.tsv")):
            try:
                ad = os.path.basename(mevcut)
                mevcut_damga = int(ad[len("envanter-"):-len(".tsv")])
            except ValueError:
                continue
            if 0 <= damga - mevcut_damga < 3600:
                return arsiv_dizin
        hedef = os.path.join(arsiv_dizin, "envanter-%012d.tsv" % damga)
        fd, gecici = tempfile.mkstemp(dir=arsiv_dizin, prefix=".arsiv-tmp-")
        os.close(fd)
        try:
            shutil.copyfile(durum_dosya, gecici)
            os.replace(gecici, hedef)
        except BaseException:
            try:
                os.unlink(gecici)
            except OSError:
                pass
            raise
        dosyalar = sorted(glob.glob(os.path.join(arsiv_dizin,
                                                  "envanter-*.tsv")))
        for eski in dosyalar[:-sinir] if sinir else []:
            try:
                os.unlink(eski)
            except OSError:
                pass
        return arsiv_dizin
    except OSError as exc:
        print("envanter: arşiv yazılamadı (%s); tarama yine de sürüyor"
              % exc, file=sys.stderr)
        return None


def arsiv_gecmisi(arsiv_dizin, home):
    """Arşivdeki görüntülerin (epoch, toplam disk, dizin1) listesini döner."""
    noktalar = []
    if not arsiv_dizin:
        return noktalar
    for yol in sorted(glob.glob(os.path.join(arsiv_dizin, "envanter-*.tsv"))):
        satirlar, eski_home, _bozuk, meta = oncekiyi_oku(yol)
        if eski_home != home:
            continue
        epoch = meta["created"]
        if epoch is None:
            epoch = int(os.path.getmtime(yol))
        noktalar.append({
            "epoch": epoch,
            "total_disk": sum(s["disk"] for s in satirlar if s["sayildi"]),
            # Eğilim toplamı izlenen (satır) dosya toplamıdır; her görüntüde
            # aynı tanımla karşılaştırılır.
            "complete": meta["complete"],
            "dizinler1": meta["dizinler"].get(1, {}),
        })
    return noktalar


def farki_hesapla(eski, yeni):
    """Yol ve (taşınan dosyalar için) inode üzerinden fark çıkarır."""
    sonuc = {"yeni_sayi": 0, "yeni_disk": 0, "kaybolan_sayi": 0,
             "kaybolan_disk": 0, "tasinan_sayi": 0, "buyuyen_sayi": 0,
             "kucuken_sayi": 0, "ayni_sayi": 0, "buyuyen": [], "kucuken": []}
    eski_yol = {s["yol"]: s for s in eski if s["sayildi"]}
    yeni_yol = {s["yol"]: s for s in yeni if s["sayildi"]}
    eslesme = {}   # yeni yol -> (eski satır, tasindi_mi)
    kalan_eski = dict(eski_yol)
    for yol, s in yeni_yol.items():
        if yol in kalan_eski:
            eslesme[yol] = (kalan_eski.pop(yol), False)
    # Taşınan dosya: yolu değişmiş ama dev+ino aynı. Tekil eşleşme şart:
    # hardlink'lerde aynı inode birden çok yolda olabilir, yanlış eşleme
    # büyümeyi yanlış yola yazardı.
    def tekiller(satirlar):
        m, cift = {}, set()
        for s in satirlar:
            k = (s["dev"], s["ino"])
            if k in m:
                cift.add(k)
            m[k] = s
        return {k: v for k, v in m.items() if k not in cift}
    eski_tek = tekiller(kalan_eski.values())
    for yol, s in list(yeni_yol.items()):
        if yol in eslesme:
            continue
        k = (s["dev"], s["ino"])
        if k in eski_tek:
            eski_satir = eski_tek.pop(k)
            eslesme[yol] = (eski_satir, True)
            kalan_eski.pop(eski_satir["yol"], None)

    for yol, s in yeni_yol.items():
        if yol not in eslesme:
            sonuc["yeni_sayi"] += 1
            sonuc["yeni_disk"] += s["disk"]
            continue
        e, tasindi = eslesme[yol]
        if tasindi:
            sonuc["tasinan_sayi"] += 1
        delta = s["disk"] - e["disk"]
        if delta > 0:
            sonuc["buyuyen_sayi"] += 1
            sonuc["buyuyen"].append({"yol": yol, "delta_disk": delta,
                                     "disk": s["disk"], "eski_disk": e["disk"]})
        elif delta < 0:
            sonuc["kucuken_sayi"] += 1
            sonuc["kucuken"].append({"yol": yol, "delta_disk": delta,
                                     "disk": s["disk"], "eski_disk": e["disk"]})
        else:
            sonuc["ayni_sayi"] += 1
    for s in kalan_eski.values():
        sonuc["kaybolan_sayi"] += 1
        sonuc["kaybolan_disk"] += s["disk"]
    sonuc["buyuyen"].sort(key=lambda x: x["delta_disk"], reverse=True)
    sonuc["kucuken"].sort(key=lambda x: x["delta_disk"])
    return sonuc




def rapor_veri(home, satirlar, ist, eski, eski_home, limit, esik, simdi,
               sure_siniri, eski_meta=None, gecmis=None, fs_now=None,
               acik_kayitlar=None, acik_durum="yok", uyari_bayti=0):
    sayilanlar = [s for s in satirlar if s["sayildi"]]
    toplam_disk = sum(s["disk"] for s in sayilanlar)
    toplam_gorunur = sum(s["gorunur"] for s in sayilanlar)
    # Eşik üstü satır olmasa da önceki dizin toplamları fark için yeterlidir.
    onceki_var = eski_home == home and bool(
        eski or (eski_meta or {}).get("dizinler", {}).get(1))
    onceki_toplam = sum(s["disk"] for s in eski if s["sayildi"]) if onceki_var else 0
    fark = {"yeni_sayi": 0, "yeni_disk": 0, "kaybolan_sayi": 0,
            "kaybolan_disk": 0, "tasinan_sayi": 0, "buyuyen_sayi": 0,
            "kucuken_sayi": 0, "ayni_sayi": 0, "buyuyen": [], "kucuken": []}
    if onceki_var:
        fark = farki_hesapla(eski, satirlar)

    onceki_yol_disk = {s["yol"]: s["disk"] for s in eski if s["sayildi"]}

    def dosya_kaydi(s):
        yas = max(0, (simdi - s["mtime"]) // GUN)
        onceki = onceki_yol_disk.get(s["yol"])
        return {
            "path": s["yol"], "bytes": s["gorunur"], "disk_bytes": s["disk"],
            "age_days": yas, "category": s["kategori"],
            "labels": etiketler(home, s["yol"], s["mtime"], simdi,
                                 s["gorunur"], s["disk"], esik),
            "delta_disk_bytes": (s["disk"] - onceki) if onceki is not None else None,
        }

    def siral(satirlar_):
        return sorted(satirlar_, key=lambda s: s["disk"], reverse=True)

    kategoriler = {}
    uzantilar = {}
    yas_gruplari = [("0-30g", 0), ("31-180g", 0), ("181-365g", 0), ("365g+", 0)]
    yas_sayi = [0, 0, 0, 0]
    sparse_sayi = sparse_gorunur = sparse_disk = 0
    for s in sayilanlar:
        k = kategoriler.setdefault(s["kategori"],
                                   {"bytes": 0, "disk_bytes": 0, "count": 0})
        k["bytes"] += s["gorunur"]
        k["disk_bytes"] += s["disk"]
        k["count"] += 1
        u = uzantilar.setdefault(uzanti(s["yol"]),
                                 {"disk_bytes": 0, "bytes": 0, "count": 0})
        u["disk_bytes"] += s["disk"]
        u["bytes"] += s["gorunur"]
        u["count"] += 1
        yas = max(0, (simdi - s["mtime"]) // GUN)
        idx = 0 if yas <= 30 else 1 if yas <= 180 else 2 if yas <= 365 else 3
        yas_gruplari[idx] = (yas_gruplari[idx][0], yas_gruplari[idx][1] + s["disk"])
        yas_sayi[idx] += 1
        if s["gorunur"] - s["disk"] >= esik and s["gorunur"] >= 2 * max(s["disk"], 1):
            sparse_sayi += 1
            sparse_gorunur += s["gorunur"]
            sparse_disk += s["disk"]

    # Dizin toplamları BÜTÜN dosyaları kapsar (eşik altı dahil); satır bazlı
    # izlenen sayısı ayrıca verilir. Önceki dizin toplamları durum
    # dosyasındaki dir1/dir2 satırlarından gelir; eski biçimde yoksa
    # fark uydurulmaz (None).
    izlenen_dizin_sayi = {1: {}, 2: {}}
    for s in sayilanlar:
        for seviye in (1, 2):
            k = dir_anahtar(home, s["yol"], seviye)
            izlenen_dizin_sayi[seviye][k] = izlenen_dizin_sayi[seviye].get(k, 0) + 1
    onceki_dizinler = (eski_meta or {}).get("dizinler", {}) if onceki_var else {}

    def dizin_listesi(seviye):
        gruplar = ist.get("dizinler", {}).get(seviye, {})
        onceki_gruplar = onceki_dizinler.get(seviye, {})
        liste = []
        for yol, g in gruplar.items():
            onceki_g = onceki_gruplar.get(yol)
            liste.append({
                "path": yol, "level": seviye,
                "disk_bytes": g["disk"], "bytes": g["gorunur"],
                "count": g["sayi"],
                "tracked_count": izlenen_dizin_sayi[seviye].get(yol, 0),
                "prev_disk_bytes": onceki_g["disk"] if onceki_g else 0,
                # Önceki görüntüde hiç olmayan dizin: önceki toplam 0'dır.
                # Kısmi taramada fark yanıltır (eksik taranan dizin küçülmüş
                # görünür): None; başlıktaki KISMİ uyarısı toplamlar içindir.
                "delta_disk_bytes": (g["disk"] - (onceki_g["disk"] if onceki_g else 0))
                                     if onceki_gruplar and ist["tamam"] else None,
            })
        liste.sort(key=lambda x: x["disk_bytes"], reverse=True)
        if seviye != 1:
            return liste[:max(limit, 10)]
        # Seviye 1: boyuta göre ilk `limit` satır + limit dışı kalan tanınan
        # kullanıcı dizinleri (İndirilenler vb.) yine de raporda kalsın.
        ust = liste[:max(limit, 1)]
        eklenen = {k["path"] for k in ust}
        for kayit in liste[max(limit, 1):]:
            if kayit["path"] in SABIT_KULLANICI_DIZINLERI and \
                    kayit["path"] not in eklenen:
                ust.append(kayit)
                eklenen.add(kayit["path"])
        return ust


    # Geçmiş eğilimi: arşiv noktaları + bugünkü görüntü. Aynı saniyede art
    # arda çalıştırmada epoch çakışır; sözlükle tekilleştirme arşiv
    # noktasını düşürürdü. Sıralı listede ikisi de kalır (arşiv önce).
    # Dönem büyümesi, dizin toplamı içeren en eski TAM görüntüden bugüne.
    bugun = {"epoch": simdi, "total_disk": toplam_disk,
             "complete": ist["tamam"],
             "dizinler1": ist.get("dizinler", {}).get(1, {})}
    tarihce = sorted(list(gecmis or []) + [bugun], key=lambda n: n["epoch"])
    donem_buyume = []
    for n in tarihce:
        if n.get("dizinler1") and n.get("complete", True) and ist["tamam"]:
            for yol, g in ist.get("dizinler", {}).get(1, {}).items():
                onceki_g = n["dizinler1"].get(yol)
                if onceki_g is not None:
                    delta = g["disk"] - onceki_g["disk"]
                    if delta > 0:
                        donem_buyume.append({"path": yol,
                                             "delta_disk_bytes": delta,
                                             "disk_bytes": g["disk"],
                                             "since_epoch": n["epoch"]})
            break
    donem_buyume.sort(key=lambda x: x["delta_disk_bytes"], reverse=True)

    stale = [s for s in sayilanlar if simdi - s["mtime"] > 365 * GUN]

    # Dosya sistemi delta'sı: evin bulunduğu FS ne kadar doldu, bunun ne
    # kadarı izlenen (tüm dosyalar) büyümeden açıklanıyor? Açıklanamayan
    # kısım ev dışı/silinmiş-açık/FS ayırması demektir; yalnızca iki
    # taraf da tamken hesaplanır (kısmi tarama yanıltırdı).
    fs_kaydi = None
    izsiz_buyume = None
    if fs_now:
        fs_kaydi = dict(fs_now)
        onceki_fs = (eski_meta or {}).get("fs") if onceki_var else None
        simdiki_tum = sum(g["disk"] for g in ist.get("dizinler", {}).get(1, {}).values())
        onceki_d1 = onceki_dizinler.get(1, {})
        onceki_tum = (sum(g["disk"] for g in onceki_d1.values())
                      if onceki_d1 else None)
        if onceki_fs and onceki_tum is not None and ist["tamam"] \
                and (eski_meta or {}).get("complete", True):
            fs_dolumu = fs_now["used_bytes"] - onceki_fs["used_bytes"]
            izsiz_buyume = fs_dolumu - (simdiki_tum - onceki_tum)
            fs_kaydi["used_delta_bytes"] = fs_dolumu
            fs_kaydi["untracked_delta_bytes"] = izsiz_buyume
            fs_kaydi["all_files_delta_bytes"] = simdiki_tum - onceki_tum
    # Büyüme uyarısı: eşik aşıldıysa rapor + JSON bunu açıkça söyler.
    # Tüm dosyalar delta'sı varsa o, yoksa izlenen satırların delta'sı esas.
    buyume_delta = None
    if fs_kaydi and "all_files_delta_bytes" in fs_kaydi:
        buyume_delta = fs_kaydi["all_files_delta_bytes"]
    elif onceki_var:
        buyume_delta = toplam_disk - onceki_toplam
    uyari = bool(uyari_bayti) and buyume_delta is not None \
        and buyume_delta > uyari_bayti
    acik_top = list(acik_kayitlar or [])
    acik_veri = {
        "status": acik_durum,
        "count": len(acik_top),
        "total_bytes": sum(k["size_bytes"] for k in acik_top),
        "files": acik_top[:limit],
    }
    veri = {
        "schema_version": SCHEMA_VERSION,
        "created_epoch": simdi,
        "complete": ist["tamam"],
        "timeout_seconds": sure_siniri,
        "threshold_bytes": esik,
        "home": home,
        "previous_snapshot": onceki_var,
        "scanned_files": ist["gorulen"],
        "tracked_files": len(satirlar),
        "counted_files": len(sayilanlar),
        "skipped_unsafe_names": ist["atlanen_isim"],
        "denied": ist["reddedilen"],
        "small_files": ist.get("kucuk_sayi", 0),
        "small_disk_bytes": ist.get("kucuk_disk", 0),
        "incremental_reused_dirs": ist.get("artimli_dizin", 0),
        "history": [{"created_epoch": n["epoch"],
                     "total_disk_bytes": n["total_disk"],
                     "complete": n["complete"]} for n in tarihce],
        "period_growth": donem_buyume[:limit],
        "total_apparent_bytes": toplam_gorunur,
        "total_disk_bytes": toplam_disk,
        "hardlink_extra_paths": len(satirlar) - len(sayilanlar),
        "hardlink_extra_disk_bytes": sum(s["disk"] for s in satirlar
                                         if not s["sayildi"]),
        "sparse": {"count": sparse_sayi,
                   "apparent_bytes": sparse_gorunur, "disk_bytes": sparse_disk},
        "categories": sorted(
            ({"id": k, **v} for k, v in kategoriler.items()),
            key=lambda x: x["disk_bytes"], reverse=True),
        "extensions": sorted(
            ({"ext": k, **v} for k, v in uzantilar.items()),
            key=lambda x: x["disk_bytes"], reverse=True)[:limit],
        "age_buckets": [{"id": ad, "disk_bytes": b, "count": n}
                        for (ad, b), n in zip(yas_gruplari, yas_sayi)],
        "dirs_level1": dizin_listesi(1),
        "dirs_level2": dizin_listesi(2),
        "top_files": [dosya_kaydi(s) for s in siral(satirlar)[:limit]],
        "growing": fark["buyuyen"][:limit],
        "shrinking": fark["kucuken"][:limit],
        "stale": [dosya_kaydi(s) for s in siral(stale)[:limit]],
        "filesystem": fs_kaydi,
        "open_deleted": acik_veri,
        "changes": {
            "has_previous": onceki_var,
            "alert": uyari,
            "alert_threshold_bytes": uyari_bayti,
            "delta_disk_bytes": (toplam_disk - onceki_toplam) if onceki_var else None,
            "new_count": fark["yeni_sayi"], "new_disk_bytes": fark["yeni_disk"],
            "disappeared_count": fark["kaybolan_sayi"],
            "disappeared_disk_bytes": fark["kaybolan_disk"],
            "moved_count": fark["tasinan_sayi"],
            "grown_count": fark["buyuyen_sayi"],
            "shrunk_count": fark["kucuken_sayi"],
            "unchanged_count": fark["ayni_sayi"],
        },
    }
    return veri


def metin_rapor(veri, durum_dosya, bozuk_onceki):
    fs = veri.get("filesystem")
    c = veri["changes"]
    satir = []
    satir.append("ENVANTER (akıllı takip; hiçbir dosya silinmez ya da taşınmaz)")
    durum = "tamamlandı" if veri["complete"] else \
        "KISMİ (süre %ds aşıldı; toplamlar eksik olabilir)" % veri["timeout_seconds"]
    satir.append("  Tarama: %s; görülen %d dosya, izlenen %d dosya "
                 "(eşik %s ve üzeri disk/görünür boyut)."
                 % (durum, veri["scanned_files"], veri["tracked_files"],
                    insan(veri["threshold_bytes"])))
    if veri["skipped_unsafe_names"] or veri["denied"]:
        satir.append("  Atlanan: %d dosya adı sekmeli/satır sonlu biçimde "
                     "saklanamadığı için, %d konum izin nedeniyle okunamadı."
                     % (veri["skipped_unsafe_names"], veri["denied"]))
    satir.append("  İzlenen toplam: diskte %s (görünür %s). `df` toplamıyla "
                 "birebir tutmayabilir (dizin girdileri/metadata hariç)."
                 % (insan(veri["total_disk_bytes"]),
                    insan(veri["total_apparent_bytes"])))
    if fs:
        # df'in "Use%" tanımı: kullanılan / (kullanılan + kullanıcıya boş).
        payda = fs["used_bytes"] + fs["available_bytes"]
        doluluk = ("%d%% dolu" % (100 * fs["used_bytes"] // payda)) if payda else ""
        satir.append("  Ev dosya sistemi: toplam %s, boş %s (%s)."
                     % (insan(fs["total_bytes"]),
                        insan(fs["available_bytes"]), doluluk))
        if fs.get("untracked_delta_bytes") is not None:
            satir.append("  Önceki görüntüden beri FS dolumu %s, izlenen tüm "
                         "dosyaların büyümesi %s."
                         % (insan(fs["used_delta_bytes"])
                            if fs["used_delta_bytes"] >= 0
                            else "-" + insan(-fs["used_delta_bytes"]),
                            insan(fs["all_files_delta_bytes"])
                            if fs["all_files_delta_bytes"] >= 0
                            else "-" + insan(-fs["all_files_delta_bytes"])))
            if fs["untracked_delta_bytes"] > IZSIZ_UYARI_BAYT:
                satir.append("  DİKKAT: FS, izlenen büyümeden yaklaşık %s daha "
                             "fazla doldu; fark ev dışındaki dizinlerde ya da "
                             "silinmiş-açık dosyalarda olabilir (--kesif ile "
                             "birlikte bakın)."
                             % insan(fs["untracked_delta_bytes"]))
    if veri.get("changes", {}).get("alert"):
        satir.append("  DİKKAT: büyüme uyarı eşiği (%s) aşıldı."
                     % insan(veri["changes"]["alert_threshold_bytes"]))
    if veri.get("small_disk_bytes"):
        satir.append("  Eşik altı küçük dosyalar (tek tek izlenmez, dizin "
                     "toplamlarına dahildir): %d dosya, diskte %s."
                     % (veri["small_files"], insan(veri["small_disk_bytes"])))
    if veri["hardlink_extra_paths"]:
        satir.append("  Sert bağlantı: %d ek yol aynı inode'lara işaret "
                     "ediyor; %s yalnızca bir kez sayıldı."
                     % (veri["hardlink_extra_paths"],
                        insan(veri["hardlink_extra_disk_bytes"])))
    sp = veri["sparse"]
    if sp["count"]:
        satir.append("  Seyrek (sparse) dosyalar: %d dosya görünürde %s ama "
                     "diskte %s kaplıyor; fark gerçek alan değildir."
                     % (sp["count"], insan(sp["apparent_bytes"]),
                        insan(sp["disk_bytes"])))
    if not c["has_previous"]:
        satir.append("  Önceki görüntü yok: bu ilk ölçümdür. Büyüme/kaybolma "
                     "farkı bir sonraki çalıştırmada çıkar.")
        if bozuk_onceki:
            satir.append("  Uyarı: önceki durum dosyasında %d bozuk satır "
                         "atlanarak okundu." % bozuk_onceki)
    else:
        delta = c["delta_disk_bytes"]
        satir.append("  Önceki görüntüye göre: %+s (yeni %d dosya/%s, "
                     "büyüyen %d, küçülen %d, taşınan %d, kaybolan %d/%s, "
                     "aynı %d)."
                     % (insan(delta) if delta >= 0 else "-" + insan(-delta),
                        c["new_count"], insan(c["new_disk_bytes"]),
                        c["grown_count"], c["shrunk_count"], c["moved_count"],
                        c["disappeared_count"],
                        insan(c["disappeared_disk_bytes"]),
                        c["unchanged_count"]))

    def liste(baslik, kayitlar, bicim):
        if not kayitlar:
            return
        satir.append("")
        satir.append("  " + baslik)
        for kayit in kayitlar:
            satir.append("    " + bicim(kayit))

    tarihce = veri.get("history") or []
    if len(tarihce) >= 2:
        ilk, son = tarihce[0], tarihce[-1]
        fark = son["total_disk_bytes"] - ilk["total_disk_bytes"]
        satir.append("")
        satir.append("  Geçmiş eğilim (%d görüntü, izlenen toplam): %s %s → "
                     "%s %s (%s%s)"
                     % (len(tarihce),
                        time.strftime("%Y-%m-%d", time.localtime(ilk["created_epoch"])),
                        insan(ilk["total_disk_bytes"]),
                        time.strftime("%Y-%m-%d", time.localtime(son["created_epoch"])),
                        insan(son["total_disk_bytes"]),
                        "+" if fark > 0 else "" if fark == 0 else "-",
                        insan(abs(fark))))
    liste("Dönem içinde en çok büyüyen üst dizinler (en eski görüntüden beri):",
          veri.get("period_growth") or [],
          lambda g: "%10s  %s (şimdi %s)"
                    % ("+" + insan(g["delta_disk_bytes"]), g["path"],
                       insan(g["disk_bytes"])))
    liste("En büyük üst dizinler (tüm dosyalar, ev altı seviye 1):", veri["dirs_level1"],
          lambda d: "%10s  %s  (%d dosya%s)"
                    % (insan(d["disk_bytes"]), d["path"], d["count"],
                       "" if d["delta_disk_bytes"] is None
                       else ", %+s" % (insan(d["delta_disk_bytes"])
                                       if d["delta_disk_bytes"] >= 0
                                       else "-" + insan(-d["delta_disk_bytes"]))))
    liste("En büyük dosyalar (disk boyutu; ilk %d):" % len(veri["top_files"]),
          veri["top_files"],
          lambda f: "%10s  [%s] %s%s"
                    % (insan(f["disk_bytes"]), f["category"], f["path"],
                       ("  <" + ", ".join(f["labels"]) + ">") if f["labels"] else ""))
    liste("En çok büyüyenler (önceki görüntüye göre):", veri["growing"],
          lambda g: "%10s  %s (önce %s)"
                    % ("+" + insan(g["delta_disk"]), g["yol"],
                       insan(g["eski_disk"])))
    liste("Uzun süredir değişmeyen büyük dosyalar (365 günden eski mtime):",
          veri["stale"],
          lambda f: "%10s  %s  (%d gün önce değişti)"
                    % (insan(f["disk_bytes"]), f["path"], f["age_days"]))
    acik = veri.get("open_deleted") or {}
    if acik.get("status") == "ok" and acik.get("count"):
        liste("Silinmiş ama hâlâ açık dosyalar (sahipleri kapanınca boşalır; "
              "toplam %s, %d dosya):" % (insan(acik["total_bytes"]),
                                         acik["count"]),
              acik["files"],
              lambda f: "%10s  %s (pid %s, %s)"
                        % (insan(f["size_bytes"]), f["path"], f["pid"],
                           f["command"]))
    elif acik.get("status") == "hata":
        satir.append("")
        satir.append("  Silinmiş-açık dosya denetimi yapılamadı (lsof hata "
                     "verdi); bu alan eksik olabilir.")
    elif acik.get("status") == "yok":
        satir.append("")
        satir.append("  Silinmiş-açık dosya denetimi atlandı (lsof yok); "
                     "bu tür alan bu raporda görünmez.")
    liste("Kategori toplamları:",
          veri["categories"],
          lambda k: "%10s  %-10s %d dosya"
                    % (insan(k["disk_bytes"]), k["id"], k["count"]))
    liste("Yaş dağılımı (son değişikliğe göre):",
          veri["age_buckets"],
          lambda k: "%10s  %-10s %d dosya"
                    % (insan(k["disk_bytes"]), k["id"], k["count"]))
    satir.append("")
    satir.append("  Etiketler: korumali = big/dup adayı yapılmaz (yalnızca "
                 "ölçülür), cache = önbellek benzeri konum, eski-Ng = N "
                 "gündür değişmemiş, sparse = görünür boyut yanıltıcı.")
    satir.append("  Dizin toplamları eşik altı dosyaları da içerir; izlenen "
                 "dosya detayı durum dosyasındadır.")
    if veri.get("incremental_reused_dirs"):
        satir.append("  Artımlı tarama: %d dizin parmak izi değişmediği için "
                     "önceki görüntüden alındı (yerinde içerik değişikliği "
                     "üst dizin değişene dek görünmez)."
                     % veri["incremental_reused_dirs"])
    satir.append("  Bu dosya envanteri durum dosyasında saklanır: %s"
                 % durum_dosya)
    satir.append("  Alt dizin detayı için durum dosyasını yola göre "
                 "süzebilirsiniz (sütun 1 yol). Silme önerisi için big/dup "
                 "adımlarını kullanın; ev dışı bilinen şişme noktaları "
                 "--kesif raporundadır.")
    return "\n".join(satir) + "\n"


def durumu_yaz(dosya, home, satirlar, tamam, simdi, dizinler=None, fs=None,
               dizinagg=None):
    dizin = os.path.dirname(os.path.abspath(dosya))
    os.makedirs(dizin, mode=0o700, exist_ok=True)
    fd, gecici = tempfile.mkstemp(dir=dizin, prefix=".envanter-tmp-")
    try:
        os.chmod(gecici, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8",
                       errors="surrogateescape") as fh:
            fh.write("# envanter v%d\n" % SCHEMA_VERSION)
            fh.write("# schema\t%d\n" % SCHEMA_VERSION)
            fh.write("# created\t%d\n" % simdi)
            fh.write("# home\t%s\n" % home)
            fh.write("# complete\t%d\n" % (1 if tamam else 0))
            if fs:
                fh.write("# fs\t%d\t%d\t%d\n" % (fs["total_bytes"],
                                                  fs["available_bytes"],
                                                  fs["used_bytes"]))
            for seviye in (1, 2):
                for yol in sorted((dizinler or {}).get(seviye, {})):
                    if not isim_guvenli(yol):
                        continue
                    g = dizinler[seviye][yol]
                    fh.write("# dir%d\t%s\t%d\t%d\t%d\n"
                             % (seviye, yol, g["disk"], g["gorunur"], g["sayi"]))
            # Artımlı tarama parmak izleri: kök dışı her dizin için. Sekme/
            # satırsonu içeren göreli adlar TSV'de taşınamaz; o dizinler hiç
            # yeniden kullanılmaz (her koşuda yeniden inilir).
            for yol in sorted(dizinagg or {}):
                if yol == "." or "\t" in yol or "\n" in yol or "\r" in yol:
                    continue
                a = dizinagg[yol]
                fh.write("# dizinagg\t%s\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\t%d\n"
                         % (yol, a.get("mtime_ns", 0), a.get("ctime_ns", 0),
                            a.get("dev", 0), a.get("ino", 0), a.get("disk", 0),
                            a.get("gorunur", 0), a.get("sayi", 0),
                            a.get("gorulen", 0), a.get("kucuk_sayi", 0),
                            a.get("kucuk_disk", 0), a.get("atlanan_isim", 0)))
            for s in sorted(satirlar, key=lambda x: x["yol"]):
                fh.write("\t".join([
                    s["yol"], str(s["gorunur"]), str(s["disk"]),
                    str(s["mtime"]), str(s["atime"]), str(s["dev"]),
                    str(s["ino"]), str(s["nlink"]), s["kategori"],
                    str(s["sayildi"]),
                ]) + "\n")
        os.replace(gecici, dosya)
    except BaseException:
        try:
            os.unlink(gecici)
        except OSError:
            pass
        raise


def bildirim_gonder(veri):
    """Büyüme uyarısında masaüstü bildirimi gönderir; asla hata fırlatmaz.

    Bildirim bir yan etkidir: notify-send yoksa ya da oturum otobüsü
    bulunamazsa sessizce geçilir (uyarı metin raporunda ve --json'da
    zaten görünür). ENVANTER_BILDIRIM=0 ile kapatılabilir.
    """
    try:
        degisiklik = veri.get("changes", {})
        if not degisiklik.get("alert"):
            return
        notify = shutil.which("notify-send")
        if not notify:
            return
        delta = degisiklik.get("delta_disk_bytes") or 0
        satirlar = ["İzlenen disk kullanımı %s büyüdü (eşik %s)."
                    % (insan(delta),
                       insan(degisiklik.get("alert_threshold_bytes") or 0))]
        for kayit in veri.get("growing", [])[:3]:
            satirlar.append("• %s (+%s)" % (kayit.get("yol", "?"),
                                            insan(kayit.get("delta_disk", 0))))
        ortam = dict(os.environ)
        if not ortam.get("DBUS_SESSION_BUS_ADDRESS"):
            otobus = "/run/user/%d/bus" % os.getuid()
            if os.path.exists(otobus):
                ortam["DBUS_SESSION_BUS_ADDRESS"] = "unix:path=" + otobus
        subprocess.run([notify, "-a", "guvenli-temizlik",
                        "Güvenli Temizlik: disk büyüme uyarısı",
                        "\n".join(satirlar)],
                       env=ortam, timeout=10,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                       check=False)
    except Exception:
        pass


def ana(argv=None):
    # Geçersiz UTF-8'li dizin adları raporda çökertmesin, yer tutucuyla geç.
    try:
        sys.stdout.reconfigure(errors="replace")
    except (AttributeError, ValueError):
        pass
    p = argparse.ArgumentParser(description="Guvenli Temizlik envanter yardımcısı")
    p.add_argument("--home", required=True)
    p.add_argument("--durum-dosya", required=True)
    p.add_argument("--min-bayt", type=int, default=1048576)
    p.add_argument("--limit", type=int, default=20)
    p.add_argument("--zaman-asimi", type=int, default=60)
    p.add_argument("--artimli", action="store_true",
                   help="parmak izi değişmeyen alt dizinleri önceki görüntüden "
                        "al; içerik değişiklikleri üst dizin değişince görülür")
    p.add_argument("--uyari-bayti", type=int, default=0,
                   help="büyüme uyarı eşiği; 0 = kapalı")
    p.add_argument("--bildirim", type=int, default=None,
                   help="büyüme uyarısında masaüstü bildirimi (0/1); "
                        "verilmezse ENVANTER_BILDIRIM ortam değişkeni, "
                        "o da yoksa açık")
    p.add_argument("--arsiv-siniri", type=int, default=30,
                   help="saklanacak en fazla geçmiş görüntü (0 = kapalı)")
    p.add_argument("--json", dest="json_dosya", default=None)
    p.add_argument("--simdi", type=int, default=None,
                   help="iç kullanım/testler için sabit zaman")
    args = p.parse_args(argv)

    home = os.path.normpath(args.home)
    if not os.path.isabs(home) or home == os.sep or not os.path.isdir(home):
        print("envanter: HOME mutlak, var olan ve kök olmayan bir dizin "
              "olmalı: %s" % args.home, file=sys.stderr)
        return 1
    if args.min_bayt < 0 or args.limit < 1 or args.zaman_asimi < 1 \
            or args.arsiv_siniri < 0 or args.uyari_bayti < 0 \
            or args.bildirim not in (None, 0, 1):
        print("envanter: geçersiz eşik/limit/süre/arşiv sınırı", file=sys.stderr)
        return 1

    simdi = args.simdi if args.simdi is not None else int(time.time())
    eski, eski_home, bozuk, eski_meta = oncekiyi_oku(args.durum_dosya)
    # Şema bekçisi: daha yeni biçimde yazılmış durum sessizce yanlış okunup
    # üzerine yazılmaz; kullanıcı betiği güncellemedikçe durum korunur.
    eski_sema = eski_meta.get("schema")
    if isinstance(eski_sema, int) and eski_sema > SCHEMA_VERSION:
        print("envanter: durum şeması desteklenmiyor (sürüm %d, desteklenen: %d): %s — betiği güncelleyin; durum dosyası değiştirilmedi"
              % (eski_sema, SCHEMA_VERSION, args.durum_dosya), file=sys.stderr)
        return 2
    if eski_sema is None and os.path.isfile(args.durum_dosya):
        # Şema başlıksız eski biçim: v1 sayılır; yeni görüntü başlıkla yazılır.
        print("envanter: eski durum biçimi (şema başlığı yok) v1 sayıldı; yeni görüntü şema başlığıyla yazılıyor", file=sys.stderr)
    # Önceki görüntü arşive alınır (eğilim içindir); sonra tarama yapılır.
    arsiv_dizin = arsivle(args.durum_dosya, eski_meta.get("created"),
                          args.arsiv_siniri)
    gecmis = arsiv_gecmisi(arsiv_dizin, home)
    satirlar, ist = yuru(home, args.min_bayt, args.zaman_asimi,
                         artimli=args.artimli,
                         onceki=(eski, eski_meta))
    acik_kayitlar, acik_durum = acik_silinmisler()
    veri = rapor_veri(home, satirlar, ist, eski, eski_home, args.limit,
                      args.min_bayt, simdi, args.zaman_asimi,
                      eski_meta=eski_meta, gecmis=gecmis,
                      fs_now=dosya_sistemi(home),
                      acik_kayitlar=acik_kayitlar, acik_durum=acik_durum,
                      uyari_bayti=args.uyari_bayti)
    try:
        durumu_yaz(args.durum_dosya, home, satirlar, ist["tamam"], simdi,
                   ist.get("dizinler"), veri.get("filesystem"),
                   dizinagg=ist.get("dizinagg"))
    except OSError as exc:
        print("envanter: durum dosyası yazılamadı: %s" % exc, file=sys.stderr)
        return 1
    bildirim = args.bildirim
    if bildirim is None:
        bildirim = 0 if os.environ.get("ENVANTER_BILDIRIM", "1").strip().lower() \
            in ("0", "false", "no", "hayir") else 1
    if bildirim:
        bildirim_gonder(veri)
    if args.json_dosya:
        try:
            # Atomik yazım: yarım kalan rapor okuyucuyu yanıltmasın.
            gecici = args.json_dosya + ".tmp"
            with open(gecici, "w", encoding="utf-8",
                      errors="replace") as fh:
                json.dump(veri, fh, ensure_ascii=False, indent=2)
                fh.write("\n")
            os.replace(gecici, args.json_dosya)
        except OSError as exc:
            try:
                os.unlink(gecici)
            except OSError:
                pass
            print("envanter: JSON raporu yazılamadı: %s" % exc,
                  file=sys.stderr)
            return 1
    sys.stdout.write(metin_rapor(veri, args.durum_dosya, bozuk))
    return 0


if __name__ == "__main__":
    sys.exit(ana())
