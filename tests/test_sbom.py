#!/usr/bin/env python3
"""scripts/sbom.py için birim testler.

Çalıştırma: python3 tests/test_sbom.py

Belge yapısı, sürüm/sağlama toplamı doğruluğu, go.mod ve package-lock
bağımlılık envanteri, OFL lisans işareti, tekrarlanabilirlik (GT_SBOM_CREATED
ile aynı baytlar) ve eksik girdilerde yedek davranışları sınanır.
"""
import hashlib
import importlib.util
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SBOM_PY = os.path.join(ROOT, "scripts", "sbom.py")
SABIT_ZAMAN = "2026-01-01T00:00:00Z"


def kos(cikti=None):
    env = dict(os.environ)
    env["GT_SBOM_CREATED"] = SABIT_ZAMAN
    cmd = [sys.executable, SBOM_PY]
    if cikti:
        cmd += ["-o", cikti]
    return subprocess.run(cmd, capture_output=True, text=True,
                          env=env, cwd=ROOT, timeout=180)


def repo_surumu():
    with open(os.path.join(ROOT, "guvenli-temizlik.sh"), encoding="utf-8") as fh:
        for satir in fh:
            m = re.match(r'SCRIPT_VERSION="([^"]+)"', satir)
            if m:
                return m.group(1)
    raise AssertionError("SCRIPT_VERSION bulunamadı")


def go_mod_bagimliliklari():
    yol = os.path.join(ROOT, "guvenli-temizlik-ui", "go.mod")
    sonuc = set()
    blokta = False
    with open(yol, encoding="utf-8") as fh:
        for satir in fh:
            s = satir.strip()
            if s.startswith("require ("):
                blokta = True
                continue
            if blokta and s == ")":
                blokta = False
                continue
            if s.startswith("require "):
                s = s[len("require "):]
            elif not blokta:
                continue
            parca = s.split()
            if len(parca) >= 2 and "/" in parca[0]:
                sonuc.add((parca[0], parca[1]))
    return sonuc


def purl_ver(paket):
    for ref in paket.get("externalRefs") or []:
        if ref.get("referenceType") == "purl":
            return ref.get("referenceLocator", "")
    return ""


class TestSbomBelgesi(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.yol = os.path.join(cls.tmp.name, "sbom.spdx.json")
        sonuc = kos(cls.yol)
        assert sonuc.returncode == 0, sonuc.stderr
        with open(cls.yol, encoding="utf-8") as fh:
            cls.ham = fh.read()
        cls.belge = json.loads(cls.ham)
        cls.paketler = {p.get("name"): p for p in cls.belge.get("packages", [])}

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def test_baslik(self):
        b = self.belge
        self.assertEqual(b.get("spdxVersion"), "SPDX-2.3")
        self.assertEqual(b.get("dataLicense"), "CC0-1.0")
        self.assertEqual(b.get("SPDXID"), "SPDXRef-DOCUMENT")
        self.assertEqual(b.get("name"), "guvenli-temizlik-sbom")
        self.assertTrue(b.get("documentNamespace", "").endswith("/sbom-" + repo_surumu()))
        self.assertEqual(b.get("documentDescribes"), ["SPDXRef-Package-guvenli-temizlik"])
        self.assertEqual(b["creationInfo"].get("created"), SABIT_ZAMAN)
        self.assertTrue(any(c.startswith("Tool: scripts/sbom.py")
                            for c in b["creationInfo"].get("creators", [])))

    def test_birinci_taraf_paketi(self):
        p = self.paketler.get("guvenli-temizlik")
        self.assertIsNotNone(p)
        self.assertEqual(p.get("versionInfo"), repo_surumu())
        self.assertEqual(p.get("licenseConcluded"), "AGPL-3.0-or-later")
        self.assertTrue(p.get("filesAnalyzed"))
        self.assertIn("pkg:generic/guvenli-temizlik@" + repo_surumu(), purl_ver(p))

    def test_go_bagimliliklari(self):
        beklenen = go_mod_bagimliliklari()
        self.assertTrue(beklenen, "go.mod'dan bağımlılık okunamadı")
        bulunan = {}
        for p in self.belge.get("packages", []):
            purl = purl_ver(p)
            if purl.startswith("pkg:golang/"):
                bulunan[p["name"]] = p["versionInfo"]
                self.assertEqual(purl, "pkg:golang/%s@%s" % (p["name"], p["versionInfo"]))
                self.assertFalse(p.get("filesAnalyzed"))
        self.assertEqual(bulunan, dict(beklenen))

    def test_npm_bagimliliklari(self):
        kilit = os.path.join(ROOT, "guvenli-temizlik-ui", "frontend", "package-lock.json")
        if not os.path.exists(kilit):
            self.skipTest("package-lock.json yok")
        with open(kilit, encoding="utf-8") as fh:
            veri = json.load(fh)
        beklenen = set()
        for yolcubuk, bilgi in (veri.get("packages") or {}).items():
            if not yolcubuk or not isinstance(bilgi, dict):
                continue
            ad = bilgi.get("name") or yolcubuk.rsplit("node_modules/", 1)[-1]
            sur = bilgi.get("version")
            if ad and sur:
                beklenen.add((ad, sur))
        self.assertTrue(beklenen)
        bulunan = set()
        for p in self.belge.get("packages", []):
            purl = purl_ver(p)
            if purl.startswith("pkg:npm/"):
                bulunan.add((p["name"], p["versionInfo"]))
        self.assertEqual(bulunan, beklenen)

    def test_dosyalar_ve_saglama_toplamlari(self):
        dosyalar = self.belge.get("files", [])
        self.assertTrue(dosyalar)
        adlar = [f["fileName"] for f in dosyalar]
        self.assertEqual(adlar, sorted(adlar), "dosyalar sıralı olmalı")
        self.assertIn("./LICENSE", adlar)
        self.assertIn("./guvenli-temizlik.sh", adlar)
        for ad in adlar:
            self.assertFalse(ad.startswith("./.git/"), ad)
            self.assertNotIn("node_modules/", ad)
            self.assertFalse(ad.endswith((".deb", ".rpm", ".tar.gz", ".sig", ".spdx.json")), ad)
        giris = next(f for f in dosyalar if f["fileName"] == "./guvenli-temizlik.sh")
        with open(os.path.join(ROOT, "guvenli-temizlik.sh"), "rb") as fh:
            gercek = hashlib.sha256(fh.read()).hexdigest()
        self.assertEqual(giris["checksums"][0]["algorithm"], "SHA256")
        self.assertEqual(giris["checksums"][0]["checksumValue"], gercek)
        self.assertEqual(giris["licenseConcluded"], "AGPL-3.0-or-later")
        self.assertEqual(giris["copyrightText"], "NOASSERTION")

    def test_ofl_lisans_isareti(self):
        ofl = [f for f in self.belge.get("files", []) if f["fileName"].endswith("OFL.txt")]
        self.assertTrue(ofl, "OFL.txt dosyalar listesinde olmalı")
        for f in ofl:
            self.assertEqual(f["licenseConcluded"], "OFL-1.1")
        cikarilan = self.belge.get("hasExtractedLicensingInfos", [])
        self.assertTrue(any(c.get("licenseId") == "OFL-1.1" for c in cikarilan))

    def test_tekrarlanabilir(self):
        with tempfile.TemporaryDirectory() as td:
            ikinci = os.path.join(td, "ikinci.spdx.json")
            self.assertEqual(kos(ikinci).returncode, 0)
            with open(ikinci, encoding="utf-8") as fh:
                self.assertEqual(fh.read(), self.ham)

    def test_stdout_ayni_belgeyi_verir(self):
        sonuc = kos()
        self.assertEqual(sonuc.returncode, 0, sonuc.stderr)
        self.assertEqual(json.loads(sonuc.stdout), self.belge)

    def test_yazilamayan_cikti_hata_verir(self):
        sonuc = kos(os.path.join(self.tmp.name, "olmayan-dizin", "x.json"))
        self.assertNotEqual(sonuc.returncode, 0)


class TestSbomYedekleri(unittest.TestCase):
    """Eksik girdilerde çökmek yerine yedek değerler üretilmeli."""

    @classmethod
    def setUpClass(cls):
        spec = importlib.util.spec_from_file_location("sbom_modulu", SBOM_PY)
        cls.modul = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(cls.modul)

    def test_eksik_girdiler(self):
        with tempfile.TemporaryDirectory() as td:
            with open(os.path.join(td, "guvenli-temizlik.sh"), "w", encoding="utf-8") as fh:
                fh.write("# sürüm satırı yok\n")
            with mock.patch.object(self.modul, "KOK", td):
                self.assertEqual(self.modul.surum(), "0.0.0")
                self.assertEqual(self.modul.go_bagimliliklari(), [])
                self.assertEqual(self.modul.npm_bagimliliklari(), [])
                dosyalar = self.modul.dosyalar()
            self.assertEqual(len(dosyalar), 1)
            self.assertEqual(dosyalar[0]["fileName"], "./guvenli-temizlik.sh")
            self.assertEqual(dosyalar[0]["licenseConcluded"], "AGPL-3.0-or-later")

    def test_zaman_ortam_degiskeni_kirpilir(self):
        with mock.patch.dict(os.environ, {"GT_SBOM_CREATED": "  2030-01-01T00:00:00Z  "}):
            self.assertEqual(self.modul.olusturma_zamani(), "2030-01-01T00:00:00Z")


if __name__ == "__main__":
    unittest.main(verbosity=2)
