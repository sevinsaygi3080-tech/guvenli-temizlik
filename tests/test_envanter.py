#!/usr/bin/env python3
"""--envanter yardımcısının birim testleri.

Çalıştırma: python3 tests/test_envanter.py
Gerçek ayrılmış bloklar gerekir (truncate sparse dosya yapar, disk boyutu
0 olur); fixture bu yüzden dd ile sıfır yazar. Blok boyutu dosya sistemine
göre değişebileceğinden toplamlar bayt bayt değil aralık olarak doğrulanır.
"""
import importlib.util
import json
import os
import sys
import tempfile
import unittest

KOK = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
YARDIMCI = os.path.join(KOK, "guvenli-temizlik-envanter.py")
spec = importlib.util.spec_from_file_location("envanter", YARDIMCI)
envanter = importlib.util.module_from_spec(spec)
spec.loader.exec_module(envanter)

SIMDI = 1_800_000_000
MB = 1024 * 1024


def dolu(yol, mb):
    # truncate ile uzatmak sparse dosya yapar (disk boyutu ~0 kalır); gerçek
    # alan için içeriğin tamamı yazılır. Rastgele veri çoğu dosya sisteminde
    # sıkıştırma/dedupe'a da takılmaz.
    os.makedirs(os.path.dirname(yol), exist_ok=True)
    blok = os.urandom(256 * 1024)
    with open(yol, "wb") as fh:
        for _ in range(mb * MB // len(blok)):
            fh.write(blok)


def calistir(home, durum, json_yol=None, esik=MB, limit=20):
    argv = ["--home", home, "--durum-dosya", durum,
            "--min-bayt", str(esik), "--limit", str(limit),
            "--zaman-asimi", "60", "--simdi", str(SIMDI)]
    if json_yol:
        argv += ["--json", json_yol]
    rc = envanter.ana(argv)
    assert rc == 0, rc


class EnvanterTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = os.path.join(self.tmp.name, "home")
        self.durum = os.path.join(self.tmp.name, "state", "envanter.tsv")
        os.makedirs(self.home)

    def tearDown(self):
        self.tmp.cleanup()

    def kur(self):
        dolu(os.path.join(self.home, "Videolar", "film.mkv"), 6)
        dolu(os.path.join(self.home, ".cache", "uyg", "onbellek.bin"), 3)
        dolu(os.path.join(self.home, ".config", "korumali", "ayar.bin"), 2)
        dolu(os.path.join(self.home, "Belgeler", "eski.pdf"), 2)
        # Seyrek dosya: görünürde 8 MB, diskte ~0.
        seyrek = os.path.join(self.home, "Videolar", "seyrek.img")
        with open(seyrek, "wb") as fh:
            fh.truncate(8 * MB)
        with open(os.path.join(self.home, "Belgeler", "kucuk.txt"), "wb") as fh:
            fh.write(b"kucuk")
        eski = os.path.join(self.home, "Belgeler", "eski.pdf")
        os.utime(eski, (SIMDI - 400 * envanter.GUN, SIMDI - 400 * envanter.GUN))
        os.link(os.path.join(self.home, "Videolar", "film.mkv"),
                os.path.join(self.home, "Videolar", "film-kopya.mkv"))

    def _json(self, ad):
        yol = os.path.join(self.tmp.name, ad)
        calistir(self.home, self.durum, yol)
        with open(yol, encoding="utf-8") as fh:
            return json.load(fh)

    def test_ilk_goruntu_toplamlari_ve_etiketler(self):
        self.kur()
        d = self._json("1.json")
        self.assertTrue(d["complete"])
        self.assertFalse(d["previous_snapshot"])
        self.assertIsNone(d["changes"]["delta_disk_bytes"])
        # 7 dosyadan yalnızca eşik üstü 6'sı izlenir (kucuk.txt hariç).
        self.assertEqual(d["scanned_files"], 7)
        self.assertEqual(d["tracked_files"], 6)
        # Hardlink ikinci kez sayılmaz: film.mkv 5 MB disk toplamda bir kez.
        self.assertEqual(d["hardlink_extra_paths"], 1)
        self.assertLess(d["total_disk_bytes"], 14 * MB)
        self.assertGreater(d["total_disk_bytes"], 8 * MB)
        # Sparse dosya görünür toplamda var, disk toplamında fiilen yok.
        self.assertGreater(d["total_apparent_bytes"], d["total_disk_bytes"])
        self.assertEqual(d["sparse"]["count"], 1)
        # Dizin toplamları gizli dizinleri de içerir (big taramasının aksine).
        kokler = {k["path"] for k in d["dirs_level1"]}
        self.assertTrue({".cache", ".config", "Videolar", "Belgeler"} <= kokler)
        # Etiketler: korumalı yol silme adayı değil ama ölçülüyor; eski dosya.
        etiket = {}
        for f in d["top_files"]:
            etiket[os.path.basename(f["path"])] = f["labels"]
        self.assertIn("korumali", etiket["ayar.bin"])
        self.assertIn("cache", etiket["onbellek.bin"])
        self.assertIn("eski-400g", etiket["eski.pdf"])
        self.assertIn("sparse", etiket["seyrek.img"])
        self.assertNotIn("kucuk.txt", etiket)
        # Kategori video diskte en büyük olmalı (sparse .img sayılmaz).
        self.assertEqual(d["categories"][0]["id"], "video")
        # Durum dosyası 0600 ve atomik yazılmış.
        self.assertEqual(os.stat(self.durum).st_mode & 0o777, 0o600)
        self.assertFalse(any(n.startswith(".envanter-tmp-")
                             for n in os.listdir(os.path.dirname(self.durum))))

    def test_ikinci_goruntu_farki(self):
        self.kur()
        self._json("1.json")
        film = os.path.join(self.home, "Videolar", "film.mkv")
        dolu(film, 11)  # büyüdü ("wb" aynı inode'u korur)
        os.remove(os.path.join(self.home, "Belgeler", "eski.pdf"))
        os.rename(os.path.join(self.home, ".cache", "uyg", "onbellek.bin"),
                  os.path.join(self.home, ".cache", "uyg", "tasindi.bin"))
        dolu(os.path.join(self.home, "Yeni", "yeni.bin"), 4)
        d = self._json("2.json")
        c = d["changes"]
        self.assertTrue(c["has_previous"])
        self.assertEqual(c["grown_count"], 1)
        self.assertEqual(c["disappeared_count"], 1)
        # Taşınan dosya yeni/kaybolan sayılmaz, ayrıca raporlanır.
        self.assertEqual(c["moved_count"], 1)
        # yeni.bin counted yeni; film-kopya hardlink (sayildi=0) farka girmez.
        self.assertEqual(c["new_count"], 1)
        # growing yalnızca sayılan tek yolu (film.mkv ya da hardlink eşi)
        # içermeli; ikisi de aynı inode/boyut olduğundan delta aynıdır.
        self.assertIn(os.path.basename(d["growing"][0]["yol"]),
                      {"film.mkv", "film-kopya.mkv"})
        self.assertEqual(len(d["growing"]), 1)
        self.assertGreater(d["growing"][0]["delta_disk"], 3 * MB)
        # Dizin deltası: Videolar büyümüş, .cache aynı kalmış olmalı.
        delta = {k["path"]: k["delta_disk_bytes"] for k in d["dirs_level1"]}
        self.assertGreater(delta["Videolar"], 3 * MB)
        self.assertEqual(delta[".cache"], 0)

    def test_kismi_tarama_ve_bozuk_onceki(self):
        self.kur()
        # Süre aşımı denetimi 512 girdide bir yapılır; denetimi tetiklemek
        # için yeterince girdi gerekir. Kısmi yol: deadline geçmişken tarama
        # tamamlanmadan durmalı ve tamam=False dönmeli.
        cok = os.path.join(self.home, "Cok")
        os.makedirs(cok)
        for i in range(600):
            open(os.path.join(cok, "f%03d" % i), "wb").close()
        satirlar, ist = envanter.yuru(self.home, MB, -1)
        self.assertFalse(ist["tamam"])
        # Kısmi taramada dizin farkı uydurulmamalı (None): eksik taranan
        # dizin küçülmüş görünürdü.
        meta = {"complete": True, "dizinler": {
            1: {"Cok": {"disk": 1, "gorunur": 1, "sayi": 1}}, 2: {}}}
        veri = envanter.rapor_veri(self.home, satirlar, ist, satirlar,
                                   self.home, 20, MB, SIMDI, 60,
                                   eski_meta=meta, gecmis=[])
        self.assertTrue(veri["dirs_level1"])
        self.assertTrue(all(k["delta_disk_bytes"] is None
                            for k in veri["dirs_level1"]))
        # Bozuk durum dosyası çökertmez, önceki görüntü yok sayılır.
        os.makedirs(os.path.dirname(self.durum), exist_ok=True)
        with open(self.durum, "w", encoding="utf-8") as fh:
            fh.write("# envanter v1\n# home\t%s\nbozuk\tsatir\n" % self.home)
        eski, home, bozuk, meta = envanter.oncekiyi_oku(self.durum)
        self.assertEqual(eski, [])
        self.assertEqual(bozuk, 1)
        d = self._json("x.json")
        self.assertFalse(d["previous_snapshot"])

    def test_farkli_home_onceki_sayilmaz(self):
        self.kur()
        self._json("1.json")
        # Durum dosyasındaki home farklıysa (HOME taşındı) eski görüntü
        # yanlış fark üretmemeli.
        satirlar, ist = envanter.yuru(self.home, MB, 60)
        veri = envanter.rapor_veri(self.home, satirlar, ist, [], "/baska/home",
                                   20, MB, SIMDI, 60, eski_meta={}, gecmis=[])
        self.assertFalse(veri["previous_snapshot"])


    def test_kucuk_dosyalar_dizin_toplaminda(self):
        # Eşik altı dosyalar tek tek izlenmez ama dizin toplamından düşmez:
        # binlerce küçük dosyanın şişmesi tam da böyle görünür olurdu.
        self.kur()
        kucukler = os.path.join(self.home, "Kucukler")
        for i in range(3):
            dolu(os.path.join(kucukler, "k%d.bin" % i), 0)
            with open(os.path.join(kucukler, "k%d.bin" % i), "ab") as fh:
                fh.write(os.urandom(200 * 1024))
        d = self._json("kucuk.json")
        self.assertGreaterEqual(d["small_files"], 3)
        self.assertGreater(d["small_disk_bytes"], 500 * 1024)
        girdiler = {k["path"]: k for k in d["dirs_level1"]}
        self.assertIn("Kucukler", girdiler)
        self.assertGreaterEqual(girdiler["Kucukler"]["count"], 3)
        self.assertEqual(girdiler["Kucukler"]["tracked_count"], 0)
        self.assertGreater(girdiler["Kucukler"]["disk_bytes"], 500 * 1024)

    def test_arsiv_ve_gecmis_egilimi(self):
        self.kur()
        # calistir() sabit SIMDI kullanıyor; eğilim için zamanı elle kaydır.
        def kos(ad, simdi):
            yol = os.path.join(self.tmp.name, ad)
            rc = envanter.ana(["--home", self.home, "--durum-dosya", self.durum,
                               "--min-bayt", str(MB), "--limit", "20",
                               "--zaman-asimi", "60", "--simdi", str(simdi),
                               "--json", yol])
            self.assertEqual(rc, 0)
            with open(yol, encoding="utf-8") as fh:
                return json.load(fh)

        kos("a1.json", SIMDI)
        dolu(os.path.join(self.home, "Videolar", "film.mkv"), 11)
        d2 = kos("a2.json", SIMDI + 7 * envanter.GUN)
        self.assertEqual(len(d2["history"]), 2)
        self.assertGreater(d2["history"][1]["total_disk_bytes"],
                           d2["history"][0]["total_disk_bytes"])
        dolu(os.path.join(self.home, "Videolar", "film.mkv"), 14)
        d3 = kos("a3.json", SIMDI + 14 * envanter.GUN)
        self.assertEqual(len(d3["history"]), 3)
        arsiv = os.path.join(os.path.dirname(self.durum), "arsiv")
        self.assertEqual(len(os.listdir(arsiv)), 2)
        # Dönem büyümesi, en eski görüntüden bugüne Videolar artışını vermeli.
        buyume = {g["path"]: g["delta_disk_bytes"] for g in d3["period_growth"]}
        self.assertGreater(buyume.get("Videolar", 0), 7 * MB)

    def test_eski_bicim_dizin_farki_uydurmaz(self):
        # dir1/dir2 satırları olmayan eski durum dosyası: satır farkı yine
        # hesaplanır ama dizin farkı None kalır (uydurma toplam yok).
        self.kur()
        self._json("e1.json")
        satirlar = []
        with open(self.durum, encoding="utf-8") as fh:
            for satir in fh:
                if satir.startswith("# dir"):
                    continue
                satirlar.append(satir)
        with open(self.durum, "w", encoding="utf-8") as fh:
            fh.writelines(satirlar)
        dolu(os.path.join(self.home, "Videolar", "film.mkv"), 11)
        d = self._json("e2.json")
        self.assertTrue(d["changes"]["has_previous"])
        self.assertEqual(d["changes"]["grown_count"], 1)
        self.assertTrue(all(k["delta_disk_bytes"] is None
                            for k in d["dirs_level1"]))


    def test_acik_silinmis_ayristirma(self):
        # Sahte lsof: aynı dosyanın iki FD'si bir kez sayılır, memfd elenir,
        # silinmiş düzenli dosya pid/komut bilgisiyle listelenir.
        sahte = os.path.join(self.tmp.name, "lsof-sahte")
        with open(sahte, "w", encoding="utf-8") as fh:
            fh.write("#!/bin/sh\n")
            fh.write("printf '%s\\n' "
                     "'p4242' 'cgunlukyazici' 's536870912' 'i777' "
                     "'n/var/log/musrif.log (deleted)' "
                     "'s536870912' 'i777' 'n/var/log/musrif.log (deleted)' "
                     "'s1048576' 'n/memfd:birsey (deleted)' "
                     "'p99' 'cyardimci' 's2097152' 'i888' "
                     "'n" + os.path.join(self.home, "silindi.txt") +
                     " (deleted)'\n")
        os.chmod(sahte, 0o755)
        import unittest.mock as mock
        with mock.patch.object(envanter.shutil, "which", return_value=sahte):
            kayitlar, durum = envanter.acik_silinmisler()
        self.assertEqual(durum, "ok")
        self.assertEqual(len(kayitlar), 2)
        self.assertEqual(kayitlar[0]["path"], "/var/log/musrif.log")
        self.assertEqual(kayitlar[0]["size_bytes"], 512 * MB)
        self.assertEqual(sum(k["size_bytes"] for k in kayitlar),
                         512 * MB + 2 * MB)
        with mock.patch.object(envanter.shutil, "which", return_value=None):
            self.assertEqual(envanter.acik_silinmisler(), ([], "yok"))

    def test_fs_farki_izsiz_buyume_ve_uyari(self):
        self.kur()
        satirlar, ist = envanter.yuru(self.home, MB, 60)
        simdiki_tum = sum(g["disk"] for g in ist["dizinler"][1].values())
        # Önceki görüntü: toplam 1 MB küçüktü, FS 600 MB daha doluydu.
        onceki_d1 = {ad: dict(g) for ad, g in ist["dizinler"][1].items()}
        ilk_ad = next(iter(onceki_d1))
        onceki_d1[ilk_ad]["disk"] -= MB
        onceki_tum = simdiki_tum - MB
        eski_meta = {
            "complete": True,
            "fs": {"total_bytes": 10 ** 12, "available_bytes": 9 * 10 ** 11,
                   "used_bytes": 10 ** 11},
            "dizinler": {1: onceki_d1, 2: {}},
        }
        fs_now = {"total_bytes": 10 ** 12,
                  "available_bytes": 9 * 10 ** 11 - MB
                                   - (600 * MB),
                  "used_bytes": 10 ** 11 + MB + 600 * MB}
        veri = envanter.rapor_veri(
            self.home, satirlar, ist, satirlar, self.home, 20, MB, SIMDI, 60,
            eski_meta=eski_meta, gecmis=[], fs_now=fs_now,
            acik_kayitlar=[], acik_durum="ok", uyari_bayti=1)
        fs = veri["filesystem"]
        self.assertEqual(fs["all_files_delta_bytes"], MB)
        self.assertAlmostEqual(fs["untracked_delta_bytes"], 600 * MB,
                               delta=2 * MB)
        self.assertGreater(fs["untracked_delta_bytes"],
                           envanter.IZSIZ_UYARI_BAYT)
        # Büyüme uyarı eşiği (1 bayt) aşıldı: tüm dosyalar delta'sı kullanıldı.
        self.assertTrue(veri["changes"]["alert"])
        metin = envanter.metin_rapor(veri, self.durum, 0)
        self.assertIn("izlenen büyümeden", metin)
        self.assertIn("uyarı eşiği", metin)


    def test_gecersiz_utf8_isimli_dosya_cokertmez(self):
        # Latin-5 vb. eski kodlamalı adlar bayt düzeyinde geçersiz UTF-8
        # taşır; katı yazım dosyayı çökertmemeli, dosya atlandı sayılmalı.
        self.kur()
        ham = os.path.join(os.fsencode(self.home), b"bozuk-\xff.bin")
        with open(ham, "wb") as fh:
            fh.write(os.urandom(2 * MB))
        d = self._json("utf8.json")
        self.assertGreaterEqual(d["skipped_unsafe_names"], 1)
        self.assertTrue(all("\udcff" not in f["path"]
                            for f in d["top_files"]))

    def test_arsiv_sik_calistirmada_sel_tasinmiyor(self):
        self.kur()

        def kos(ad, simdi):
            yol = os.path.join(self.tmp.name, ad)
            rc = envanter.ana(["--home", self.home, "--durum-dosya", self.durum,
                               "--min-bayt", str(MB), "--limit", "20",
                               "--zaman-asimi", "60", "--simdi", str(simdi),
                               "--json", yol])
            self.assertEqual(rc, 0)
            with open(yol, encoding="utf-8") as fh:
                return json.load(fh)

        kos("s1.json", SIMDI)
        kos("s2.json", SIMDI + 60)
        d3 = kos("s3.json", SIMDI + 120)
        arsiv = os.path.join(os.path.dirname(self.durum), "arsiv")
        # Üç hızlı çalıştırma tek arşiv noktası üretir (1 saatlik aralık kuralı).
        self.assertEqual(len(os.listdir(arsiv)), 1)
        self.assertEqual([h["created_epoch"] for h in d3["history"]],
                         [SIMDI, SIMDI + 120])


class SafFonkTest(unittest.TestCase):
    def test_insan_sinirlari(self):
        self.assertEqual(envanter.insan(0), "0 B")
        self.assertEqual(envanter.insan(999), "999 B")
        self.assertEqual(envanter.insan(1000), "1.0 KB")
        self.assertEqual(envanter.insan(1500), "1.5 KB")
        self.assertEqual(envanter.insan(1048576), "1.0 MB")
        self.assertEqual(envanter.insan(2500000000), "2.5 GB")
        self.assertEqual(envanter.insan(10 ** 12), "1.0 TB")
        self.assertEqual(envanter.insan(5 * 10 ** 12), "5.0 TB")

    def test_kategori_esleme(self):
        self.assertEqual(envanter.kategori("a/b.PDF"), "belgeler")
        self.assertEqual(envanter.kategori("x.JPG"), "gorseller")
        self.assertEqual(envanter.kategori("film.mkv"), "video")
        self.assertEqual(envanter.kategori("arsiv.TAR.GZ"), "arsivler")
        self.assertEqual(envanter.kategori("bilinmeyen.xyz"), "diger")
        self.assertEqual(envanter.kategori("README"), "diger")
        self.assertEqual(envanter.kategori(".bashrc"), "diger")

    def test_uzanti(self):
        self.assertEqual(envanter.uzanti("film.MKV"), ".mkv")
        self.assertEqual(envanter.uzanti("README"), "(uzantisiz)")
        self.assertEqual(envanter.uzanti(".bashrc"), "(uzantisiz)")
        self.assertEqual(envanter.uzanti(".config.json"), ".json")
        self.assertEqual(envanter.uzanti("a.tar.gz"), ".gz")

    def test_dir_anahtar(self):
        ev = "/ev/kullanici"
        self.assertEqual(envanter.dir_anahtar(ev, ev + "/dosya.txt", 1), ".")
        self.assertEqual(envanter.dir_anahtar(ev, ev + "/dosya.txt", 2), ".")
        self.assertEqual(envanter.dir_anahtar(ev, ev + "/Ev/a/b/c.bin", 1), "Ev")
        self.assertEqual(envanter.dir_anahtar(ev, ev + "/Ev/a/b/c.bin", 2), "Ev/a")

    def test_isim_guvenli(self):
        self.assertTrue(envanter.isim_guvenli("/ev/dosya adı.bin"))
        self.assertFalse(envanter.isim_guvenli("/ev/sekme\tt.bin"))
        self.assertFalse(envanter.isim_guvenli("/ev/satir\nsonu.bin"))
        self.assertFalse(envanter.isim_guvenli("/ev/bozuk-\udcff.bin"))

    def test_etiket_sinirlari(self):
        ev = "/ev"
        # Korumalı önekler ve sınırları: `.configurate` korumalı değildir.
        self.assertIn("korumali", envanter.etiketler(
            ev, "/ev/.ssh/anahtar", SIMDI, SIMDI, 2 * MB, 2 * MB, MB))
        self.assertIn("korumali", envanter.etiketler(
            ev, "/ev/.config/ayar/x", SIMDI, SIMDI, 2 * MB, 2 * MB, MB))
        self.assertNotIn("korumali", envanter.etiketler(
            ev, "/ev/.configurate/x", SIMDI, SIMDI, 2 * MB, 2 * MB, MB))
        self.assertIn("cache", envanter.etiketler(
            ev, "/ev/a/node_modules/paket/f", SIMDI, SIMDI, 2 * MB, 2 * MB, MB))
        self.assertIn("cop", envanter.etiketler(
            ev, "/ev/.local/share/Trash/files/f", SIMDI, SIMDI,
            2 * MB, 2 * MB, MB))
        # Yaş sınırı katı büyüktür: tam 365 gün eski değil, 365 gün + 1 sn eski.
        tam = SIMDI - 365 * envanter.GUN
        self.assertNotIn("eski-365g", envanter.etiketler(
            ev, "/ev/f", tam, SIMDI, 2 * MB, 2 * MB, MB))
        self.assertIn("eski-365g", envanter.etiketler(
            ev, "/ev/f", tam - 1, SIMDI, 2 * MB, 2 * MB, MB))
        # Sparse: oran ve fark koşulu birlikte aranır; disk 0 da sayılır.
        self.assertIn("sparse", envanter.etiketler(
            ev, "/ev/f", SIMDI, SIMDI, 4 * MB, MB, MB))
        self.assertIn("sparse", envanter.etiketler(
            ev, "/ev/f", SIMDI, SIMDI, 2 * MB, 0, MB))
        self.assertNotIn("sparse", envanter.etiketler(
            ev, "/ev/f", SIMDI, SIMDI, 2 * MB, 1500 * 1024, MB))


class YuruTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = os.path.join(self.tmp.name, "home")
        os.makedirs(self.home)

    def tearDown(self):
        self.tmp.cleanup()

    def test_sembolik_baglanti_izlenmez(self):
        dolu(os.path.join(self.home, "Gercek", "dosya.bin"), 2)
        os.symlink(os.path.join(self.home, "Gercek", "dosya.bin"),
                   os.path.join(self.home, "baglantili.bin"))
        os.symlink(os.path.join(self.home, "Gercek"),
                   os.path.join(self.home, "baglantili-dizin"))
        satirlar, ist = envanter.yuru(self.home, MB, 60)
        self.assertEqual([s["yol"] for s in satirlar],
                         [os.path.join(self.home, "Gercek", "dosya.bin")])
        self.assertEqual(ist["gorulen"], 1)

    def test_cok_derin_klasor(self):
        # big taraması 5 derinlikte keser; takibin kesmediği regresyon testi.
        yol = os.path.join(self.home, *("d%d" % i for i in range(8)), "derin.bin")
        dolu(yol, 2)
        satirlar, _ist = envanter.yuru(self.home, MB, 60)
        self.assertEqual([s["yol"] for s in satirlar], [yol])

    def test_esik_siniri(self):
        # Tam eşikteki dosya izlenir; 1 bayt altı küçük sayılır.
        tam = os.path.join(self.home, "tam.bin")
        with open(tam, "wb") as fh:
            fh.write(os.urandom(MB))
        # NOT: MB-1 baytlık dosya blok yuvarlamasıyla diskte tam 1 MiB
        # kaplar ve "disk >= eşik" koşuluyla izlenir; o yüzden sınırın
        # hemen altı değil, blok farkından belirgin küçük değer kullanılır.
        alt = os.path.join(self.home, "alt.bin")
        with open(alt, "wb") as fh:
            fh.write(os.urandom(MB - 8192))
        satirlar, ist = envanter.yuru(self.home, MB, 60)
        yollar = [s["yol"] for s in satirlar]
        self.assertIn(tam, yollar)
        self.assertNotIn(alt, yollar)
        self.assertGreaterEqual(ist["kucuk_sayi"], 1)
        # Küçük dosya dizin toplamında (. = ev kökü) yine de var.
        self.assertGreater(ist["dizinler"][1]["."]["disk"], 0)

    def test_bos_ev(self):
        satirlar, ist = envanter.yuru(self.home, MB, 60)
        self.assertEqual(satirlar, [])
        self.assertEqual(ist["gorulen"], 0)
        self.assertTrue(ist["tamam"])

    def test_izin_reddi_tamam_sayilir(self):
        if os.geteuid() == 0:
            self.skipTest("root izinleri atlar")
        gizli = os.path.join(self.home, "Gizli")
        dolu(os.path.join(gizli, "dosya.bin"), 2)
        os.chmod(gizli, 0o000)
        try:
            satirlar, ist = envanter.yuru(self.home, MB, 60)
        finally:
            os.chmod(gizli, 0o755)
        self.assertGreaterEqual(ist["reddedilen"], 1)
        self.assertTrue(ist["tamam"])


class OncekiOkumaTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()

    def tearDown(self):
        self.tmp.cleanup()

    def _yaz(self, metin):
        yol = os.path.join(self.tmp.name, "durum.tsv")
        with open(yol, "w", encoding="utf-8") as fh:
            fh.write(metin)
        return yol

    def test_bozuk_satirlar_sayilir(self):
        yol = self._yaz(
            "# envanter v1\n"
            "# created\tbozuk\n"
            "# home\t/ev\n"
            "# fs\tx\ty\tz\n"
            "# dir1\tEv\tx\t1\t1\n"
            "# dir1\tEv\t1024\t2048\t3\n"
            "az-sutun\n"
            "/ev/f\t10\t10\t100\t100\t1\t2\t1\tdiger\t1\n")
        satirlar, home, bozuk, meta = envanter.oncekiyi_oku(yol)
        self.assertEqual(home, "/ev")
        self.assertIsNone(meta["created"])
        self.assertEqual(meta["dizinler"][1]["Ev"]["disk"], 1024)
        self.assertEqual(len(satirlar), 1)
        self.assertGreaterEqual(bozuk, 4)

    def test_olmayan_dosya_bos_doner(self):
        satirlar, home, bozuk, meta = envanter.oncekiyi_oku(
            os.path.join(self.tmp.name, "yok.tsv"))
        self.assertEqual((satirlar, home, bozuk), ([], None, 0))
        self.assertEqual(meta["dizinler"], {1: {}, 2: {}})

    def test_sema_basligi_yazilir_ve_okunur(self):
        home = os.path.join(self.tmp.name, "home")
        durum = os.path.join(self.tmp.name, "state", "envanter.tsv")
        os.makedirs(home)
        dolu(os.path.join(home, "dosya.bin"), 2)
        calistir(home, durum)
        _s, _h, _b, meta = envanter.oncekiyi_oku(durum)
        self.assertEqual(meta["schema"], envanter.SCHEMA_VERSION)
        with open(durum, encoding="utf-8") as fh:
            ilk_satirlar = fh.read().splitlines()[:3]
        self.assertIn("# schema\t%d" % envanter.SCHEMA_VERSION, ilk_satirlar)

    def test_basliksiz_eski_bicim_v1_sayilir(self):
        yol = self._yaz("# envanter v1\n# home\t/ev\n")
        _s, _h, _b, meta = envanter.oncekiyi_oku(yol)
        self.assertIsNone(meta["schema"])

    def test_yeni_sema_surumu_yazmayi_durdurur(self):
        # Daha yeni sürümle yazılmış durum: ana() 2 döner, dosya değişmez.
        home = os.path.join(self.tmp.name, "home")
        durum = os.path.join(self.tmp.name, "state", "envanter.tsv")
        os.makedirs(home)
        os.makedirs(os.path.dirname(durum), exist_ok=True)
        icerik = ("# envanter v99\n# schema\t99\n"
                  "# home\t%s\n" % home)
        with open(durum, "w", encoding="utf-8") as fh:
            fh.write(icerik)
        rc = envanter.ana(["--home", home,
                          "--durum-dosya", durum,
                          "--simdi", str(SIMDI)])
        self.assertEqual(rc, 2)
        with open(durum, encoding="utf-8") as fh:
            self.assertEqual(fh.read(), icerik)


class ArsivTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.durum = os.path.join(self.tmp.name, "envanter.tsv")
        with open(self.durum, "w", encoding="utf-8") as fh:
            fh.write("# envanter v1\n")

    def tearDown(self):
        self.tmp.cleanup()

    def test_sinir_sifir_kapali(self):
        self.assertIsNone(envanter.arsivle(self.durum, SIMDI, 0))
        self.assertFalse(os.path.exists(
            os.path.join(self.tmp.name, "arsiv")))

    def test_budama_en_eskiyi_atlar(self):
        for i in range(5):
            d = envanter.arsivle(self.durum, SIMDI + i * 7200, 2)
            self.assertIsNotNone(d)
        kalan = sorted(os.listdir(os.path.join(self.tmp.name, "arsiv")))
        self.assertEqual(len(kalan), 2)
        self.assertFalse(any(str(SIMDI) in ad for ad in kalan))

    def test_arsiv_yolu_dosya_ise_hata_yayalmaz(self):
        with open(os.path.join(self.tmp.name, "arsiv"), "w") as fh:
            fh.write("bu bir dosya")
        self.assertIsNone(envanter.arsivle(self.durum, SIMDI, 30))

    def test_gecmis_farkli_evi_eler(self):
        arsiv = os.path.join(self.tmp.name, "arsiv")
        os.makedirs(arsiv)
        def yaz(ad, ev, epoch, disk):
            with open(os.path.join(arsiv, ad), "w", encoding="utf-8") as fh:
                fh.write("# envanter v1\n# created\t%d\n# home\t%s\n" % (epoch, ev))
                fh.write("/x/f\t%d\t%d\t1\t1\t1\t1\t1\tdiger\t1\n" % (disk, disk))
        yaz("envanter-000000000100.tsv", "/ev", 100, 10)
        yaz("envanter-000000000200.tsv", "/baska", 200, 20)
        noktalar = envanter.arsiv_gecmisi(arsiv, "/ev")
        self.assertEqual(len(noktalar), 1)
        self.assertEqual(noktalar[0]["total_disk"], 10)


def _satir(yol, disk, ino=1, sayildi=1, dev=1):
    return {"yol": yol, "gorunur": disk, "disk": disk, "mtime": SIMDI,
            "atime": SIMDI, "dev": dev, "ino": ino, "nlink": 1,
            "kategori": "diger", "sayildi": sayildi}


class FarkTest(unittest.TestCase):
    def test_buyume_kucukme_ayni(self):
        eski = [_satir("/a", 100, 1), _satir("/b", 100, 2), _satir("/c", 100, 3)]
        yeni = [_satir("/a", 150, 1), _satir("/b", 40, 2), _satir("/c", 100, 3)]
        f = envanter.farki_hesapla(eski, yeni)
        self.assertEqual(f["buyuyen_sayi"], 1)
        self.assertEqual(f["kucuken_sayi"], 1)
        self.assertEqual(f["ayni_sayi"], 1)
        self.assertEqual(f["buyuyen"][0]["delta_disk"], 50)
        self.assertEqual(f["kucuken"][0]["delta_disk"], -60)

    def test_tasinma_tekil_inode(self):
        f = envanter.farki_hesapla([_satir("/eski/yol", 100, 7)],
                                   [_satir("/yeni/yol", 100, 7)])
        self.assertEqual(f["tasinan_sayi"], 1)
        self.assertEqual(f["yeni_sayi"], 0)
        self.assertEqual(f["kaybolan_sayi"], 0)

    def test_yeni_ve_kaybolan(self):
        f = envanter.farki_hesapla([_satir("/a", 100, 1)],
                                   [_satir("/b", 200, 2)])
        self.assertEqual((f["yeni_sayi"], f["yeni_disk"]), (1, 200))
        self.assertEqual((f["kaybolan_sayi"], f["kaybolan_disk"]), (1, 100))

    def test_hardlink_ikinci_yol_farka_girmez(self):
        eski = [_satir("/a", 100, 5, 1), _satir("/b", 100, 5, 0)]
        yeni = [_satir("/a", 100, 5, 1), _satir("/b", 100, 5, 0)]
        f = envanter.farki_hesapla(eski, yeni)
        self.assertEqual(f["ayni_sayi"], 1)
        self.assertEqual(f["kaybolan_sayi"], 0)


class RaporEkTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = os.path.join(self.tmp.name, "home")
        self.durum = os.path.join(self.tmp.name, "state", "envanter.tsv")
        os.makedirs(self.home)

    def tearDown(self):
        self.tmp.cleanup()

    def _json(self, ad):
        yol = os.path.join(self.tmp.name, ad)
        calistir(self.home, self.durum, yol)
        with open(yol, encoding="utf-8") as fh:
            return json.load(fh)

    def test_yas_gruplari_sinirlari(self):
        for yas in (30, 31, 180, 181, 365, 366):
            yol = os.path.join(self.home, "yas%d.bin" % yas)
            dolu(yol, 0)
            with open(yol, "ab") as fh:
                fh.write(os.urandom(2 * MB))
            t = SIMDI - yas * envanter.GUN
            os.utime(yol, (t, t))
        d = self._json("yas.json")
        kovalar = {k["id"]: k["count"] for k in d["age_buckets"]}
        self.assertEqual(kovalar, {"0-30g": 1, "31-180g": 2,
                                   "181-365g": 2, "365g+": 1})

    def test_uyari_esigi_katı_buyuktur(self):
        dolu(os.path.join(self.home, "f.bin"), 2)
        satirlar, ist = envanter.yuru(self.home, MB, 60)
        self.assertEqual(len(satirlar), 1)
        eski = [dict(satirlar[0])]
        eski[0]["disk"] -= 100
        # Delta tam 100 bayt: eşik 100 -> uyarı yok; eşik 99 -> uyarı var.
        for esik, uyari in ((100, False), (99, True)):
            veri = envanter.rapor_veri(self.home, satirlar, ist, eski,
                                        self.home, 20, MB, SIMDI, 60,
                                        uyari_bayti=esik)
            self.assertEqual(veri["changes"]["alert"], uyari)
            self.assertEqual(veri["changes"]["alert_threshold_bytes"], esik)

    def test_buyume_uyarisinda_bildirim_gider(self):
        # notify-send sahte ikilisiyle: uyarı çıkınca bildirim gidiyor mu,
        # ENVANTER_BILDIRIM=0 iken gitmiyor mu?
        kayit = os.path.join(self.tmp.name, "bildirim.txt")
        bdir = os.path.join(self.tmp.name, "bin")
        os.makedirs(bdir)
        stub = os.path.join(bdir, "notify-send")
        with open(stub, "w") as fh:
            fh.write("#!/bin/sh\nprintf '%s\\n' \"$@\" >> \"$BILDIRIM_KAYIT\"\n")
        os.chmod(stub, 0o755)
        eski_path = os.environ.get("PATH", "")
        eski_bildirim = os.environ.get("ENVANTER_BILDIRIM")
        os.environ["PATH"] = bdir + os.pathsep + eski_path
        os.environ["BILDIRIM_KAYIT"] = kayit
        os.environ.pop("ENVANTER_BILDIRIM", None)

        def geri_al():
            os.environ["PATH"] = eski_path
            os.environ.pop("BILDIRIM_KAYIT", None)
            if eski_bildirim is None:
                os.environ.pop("ENVANTER_BILDIRIM", None)
            else:
                os.environ["ENVANTER_BILDIRIM"] = eski_bildirim
        self.addCleanup(geri_al)

        def kos(simdi, bildirim_env=None):
            if bildirim_env is None:
                os.environ.pop("ENVANTER_BILDIRIM", None)
            else:
                os.environ["ENVANTER_BILDIRIM"] = bildirim_env
            return envanter.ana([
                "--home", self.home, "--durum-dosya", self.durum,
                "--min-bayt", str(MB), "--zaman-asimi", "60",
                "--simdi", str(simdi), "--uyari-bayti", "1"])

        dolu(os.path.join(self.home, "Videolar", "film.mkv"), 6)
        self.assertEqual(kos(SIMDI), 0)
        self.assertFalse(os.path.exists(kayit))
        film = os.path.join(self.home, "Videolar", "film.mkv")
        with open(film, "ab") as fh:
            fh.write(os.urandom(2 * MB))
        self.assertEqual(kos(SIMDI + 3600), 0)
        with open(kayit, encoding="utf-8") as fh:
            icerik = fh.read()
        self.assertIn("disk büyüme uyarısı", icerik)
        self.assertIn("film.mkv", icerik)
        # Kapatılınca bildirim gitmez.
        os.remove(kayit)
        with open(film, "ab") as fh:
            fh.write(os.urandom(MB))
        self.assertEqual(kos(SIMDI + 7200, bildirim_env="0"), 0)
        self.assertFalse(os.path.exists(kayit))

    def test_acik_durum_json_bicimi(self):
        dolu(os.path.join(self.home, "f.bin"), 2)
        satirlar, ist = envanter.yuru(self.home, MB, 60)
        for durum in ("hata", "yok", "ok"):
            veri = envanter.rapor_veri(self.home, satirlar, ist, [], None,
                                        20, MB, SIMDI, 60, acik_durum=durum)
            acik = veri["open_deleted"]
            self.assertEqual(acik["status"], durum)
            self.assertEqual(acik["count"], 0)
            self.assertEqual(acik["files"], [])

    def test_fs_onceki_yoksa_izsiz_alanı_yok(self):
        dolu(os.path.join(self.home, "f.bin"), 2)
        satirlar, ist = envanter.yuru(self.home, MB, 60)
        veri = envanter.rapor_veri(
            self.home, satirlar, ist, [], None, 20, MB, SIMDI, 60,
            fs_now={"total_bytes": 1000, "available_bytes": 400,
                    "used_bytes": 600})
        self.assertIsNotNone(veri["filesystem"])
        self.assertNotIn("untracked_delta_bytes", veri["filesystem"])

    def test_metin_bolumleri_kosullu(self):
        dolu(os.path.join(self.home, "f.bin"), 2)
        d1 = self._json("m1.json")
        metin1 = envanter.metin_rapor(d1, self.durum, 0)
        self.assertIn("Önceki görüntü yok", metin1)
        self.assertNotIn("Geçmiş eğilim", metin1)
        self.assertIn("Ev dosya sistemi", metin1)
        d2 = self._json("m2.json")
        metin2 = envanter.metin_rapor(d2, self.durum, 0)
        self.assertIn("Önceki görüntüye göre", metin2)
        self.assertIn("Geçmiş eğilim", metin2)

    def test_tum_ev_dosyasi_tek_dizin(self):
        # Doğrudan HOME altındaki dosyalar "." grubunda toplanır.
        dolu(os.path.join(self.home, "kok.bin"), 2)
        d = self._json("kok.json")
        kokler = {k["path"] for k in d["dirs_level1"]}
        self.assertIn(".", kokler)

    def test_indirilenler_limit_disinda_kalsa_raporda_kalir(self):
        # ENVANTER_LIMIT'e uymayan küçük ama önemli klasör (İndirilenler)
        # boyuta göre kırpılmamalı: kullanıcı içeriği raporda göremiyordu.
        dl = os.path.join(self.home, "Downloads")
        os.makedirs(dl, exist_ok=True)
        with open(os.path.join(dl, "kucuk.txt"), "wb") as fh:
            fh.write(b"indirme" * 100)
        # 30 büyük dizin: Downloads top-20'ye girmez.
        for i in range(30):
            dolu(os.path.join(self.home, "dir%02d" % i, "f.bin"), 2)
        d = self._json("pin.json")
        paths = [k["path"] for k in d["dirs_level1"]]
        self.assertIn("Downloads", paths)
        # Boyut sırası korunur: ilk `limit` satır yine en büyüklerdir.
        big = [p for p in paths if p.startswith("dir")]
        self.assertEqual(len(big), 20)
        # Pin ek satır olarak gelir; ana liste sınırlanmaz.
        self.assertGreaterEqual(len(paths), 21)
        kayit = next(k for k in d["dirs_level1"] if k["path"] == "Downloads")
        self.assertGreaterEqual(kayit["count"], 1)
        self.assertGreater(kayit["disk_bytes"], 0)


class AcikSilinmisEkTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()

    def tearDown(self):
        self.tmp.cleanup()

    def _sahte(self, govde, kod="0"):
        yol = os.path.join(self.tmp.name, "lsof-sahte")
        with open(yol, "w", encoding="utf-8") as fh:
            fh.write("#!/bin/sh\n" + govde + "exit " + kod + "\n")
        os.chmod(yol, 0o755)
        return yol

    def _calistir(self, sahte):
        import unittest.mock as mock
        with mock.patch.object(envanter.shutil, "which", return_value=sahte):
            return envanter.acik_silinmisler()

    def test_cikis1_eslesme_yok_ok(self):
        self.assertEqual(self._calistir(self._sahte("", "1")), ([], "ok"))

    def test_cikis2_hata(self):
        self.assertEqual(self._calistir(self._sahte("", "2")), ([], "hata"))

    def test_zaman_asimi_hata(self):
        import unittest.mock as mock
        sahte = self._sahte("")
        with mock.patch.object(envanter.shutil, "which", return_value=sahte), \
                mock.patch.object(envanter.subprocess, "run",
                                  side_effect=envanter.subprocess.TimeoutExpired("lsof", 30)):
            self.assertEqual(envanter.acik_silinmisler(), ([], "hata"))

    def test_boyutsuz_satir_onceki_boyutu_miras_almaz(self):
        govde = ("printf '%s\\n' 'p1' 'cc' 's100' 'i1' "
                 "'n/a.log (deleted)' 'n/b.log (deleted)'\n")
        kayitlar, durum = self._calistir(self._sahte(govde))
        self.assertEqual(durum, "ok")
        self.assertEqual([k["path"] for k in kayitlar], ["/a.log"])


class AnaTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = os.path.join(self.tmp.name, "home")
        os.makedirs(self.home)
        self.durum = os.path.join(self.tmp.name, "envanter.tsv")

    def tearDown(self):
        self.tmp.cleanup()

    def _argv(self, **degis):
        taban = ["--home", self.home, "--durum-dosya", self.durum]
        for k, v in degis.items():
            taban += ["--" + k.replace("_", "-"), str(v)]
        return taban

    def test_gecersiz_home(self):
        for ev in ("goreceli", "/", os.path.join(self.tmp.name, "yok")):
            rc = envanter.ana(["--home", ev, "--durum-dosya", self.durum])
            self.assertEqual(rc, 1, ev)

    def test_gecersiz_sinirlar(self):
        for degis in ({"min_bayt": -1}, {"limit": 0}, {"zaman_asimi": 0},
                      {"arsiv_siniri": -1}, {"uyari_bayti": -1}):
            self.assertEqual(envanter.ana(self._argv(**degis)), 1, degis)

    def test_json_yazilamiyor(self):
        dolu(os.path.join(self.home, "f.bin"), 2)
        rc = envanter.ana(self._argv(json=os.path.join(
            self.tmp.name, "olmayan", "r.json")))
        self.assertEqual(rc, 1)
        # Durum yine de yazılmış olmalı (ek kayıp yok).
        self.assertTrue(os.path.isfile(self.durum))

    def test_durum_yolu_dosya_ise_hata(self):
        dolu(os.path.join(self.home, "f.bin"), 2)
        engel = os.path.join(self.tmp.name, "engel")
        with open(engel, "w") as fh:
            fh.write("dosya")
        rc = envanter.ana(["--home", self.home, "--durum-dosya",
                           os.path.join(engel, "envanter.tsv")])
        self.assertEqual(rc, 1)


class ArtimliEnvanterTest(unittest.TestCase):
    """Artımlı tarama: parmak izi aynı derin dizinler atlanır; üst dizin
    değişince yeni içerik yeniden taranır."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = os.path.join(self.tmp.name, "home")
        self.durum = os.path.join(self.tmp.name, "state", "envanter.tsv")
        self.json_yol = os.path.join(self.tmp.name, "r.json")
        os.makedirs(self.home)
        dolu(os.path.join(self.home, "Videolar", "film.mkv"), 3)
        dolu(os.path.join(self.home, ".cache", "uyg", "onbellek.bin"), 2)

    def tearDown(self):
        self.tmp.cleanup()

    def _kos(self, artimli=False):
        argv = ["--home", self.home, "--durum-dosya", self.durum,
                "--min-bayt", str(MB), "--limit", "20",
                "--zaman-asimi", "60", "--simdi", str(SIMDI),
                "--json", self.json_yol]
        if artimli:
            argv.append("--artimli")
        self.assertEqual(envanter.ana(argv), 0)
        with open(self.json_yol, encoding="utf-8") as fh:
            return json.load(fh)

    def test_degismeyen_agac_yeniden_kullanilir(self):
        tam = self._kos()
        artimli = self._kos(artimli=True)
        # .cache/uyg (derinlik 2) yeniden kullanıldı; Videolar köke yakın
        # (derinlik 1) olduğu için her koşuda yeniden inilir.
        self.assertGreaterEqual(artimli["incremental_reused_dirs"], 1)
        # Toplamlar tam taramayla aynı: taşınan dizin toplamları kaybolmadı.
        for alan in ("total_disk_bytes", "total_apparent_bytes",
                     "scanned_files", "tracked_files", "counted_files"):
            self.assertEqual(artimli[alan], tam[alan], alan)

    def test_icerik_degiskligi_ust_dizin_degisene_kadar_gorulmez(self):
        self._kos()
        yol = os.path.join(self.home, ".cache", "uyg", "onbellek.bin")
        dolu(yol, 4)  # Yerinde yazım: .cache/uyg mtime'ı değişmez.
        artimli = self._kos(artimli=True)
        self.assertGreaterEqual(artimli["incremental_reused_dirs"], 1)
        self.assertEqual(artimli["total_apparent_bytes"], 5 * MB)

    def test_yeni_dosya_ust_dizin_mtime_degistirir(self):
        tam = self._kos()
        uyg = os.path.join(self.home, ".cache", "uyg")
        dolu(os.path.join(uyg, "yeni.bin"), 2)
        # Bazı dosya sistemleri (sandbox/overlay/tmpfs) dizin mtime'ını
        # dosya eklemede güncellemeyebilir; parmak izi değişikliğini zorla.
        st = os.stat(uyg)
        os.utime(uyg, ns=(st.st_atime_ns, st.st_mtime_ns + 2_000_000_000))
        artimli = self._kos(artimli=True)
        self.assertEqual(artimli["incremental_reused_dirs"], 0)
        self.assertEqual(artimli["total_apparent_bytes"],
                         tam["total_apparent_bytes"] + 2 * MB)
        # Taşınan satırlar artımlı koşuda da duruyor.
        satirlar, _home, _bozuk, _meta = envanter.oncekiyi_oku(self.durum)
        yollar = [s["yol"] for s in satirlar]
        self.assertTrue(any(y.endswith("yeni.bin") for y in yollar))
        self.assertTrue(any(y.endswith("onbellek.bin") for y in yollar))


if __name__ == "__main__":
    unittest.main(verbosity=2)
