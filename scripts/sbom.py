#!/usr/bin/env python3
"""SPDX 2.3 JSON SBOM üretir (Madde 12).

Kapsam: birinci taraf kaynak dosyaları (SHA-256 program özetleriyle) +
Kapsam: birinci taraf kaynak dosyaları (SHA-256 program özetleriyle) +
Go modülü ve npm kilit dosyasından bağımlılık envanteri. Lisanslar:
birinci taraf AGPL-3.0-or-later (kökteki LICENSE); Nunito yazı tipi
OFL-1.1. Bağımlılık paketleri için lisans beyan edilmez (NOASSERTION):
bu belge envanterdir, üçüncü taraf lisans yorumu yapmaz.
Kullanım: python3 scripts/sbom.py [-o SBOM.spdx.json]
Çıktı tarihi GT_SBOM_CREATED ortam değişkeninden, yoksa git HEAD
zamanından, o da yoksa sabit epoch'tan gelir (tekrarlanabilir derleme).
"""
import argparse
import hashlib
import json
import os
import re
import subprocess
import sys

KOK = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

DISLANAN_AKLAR = {".git", "node_modules", "dist", "build", "__pycache__"}
DISLANAN_EKLER = (".deb", ".rpm", ".tar.gz", ".sig", ".spdx.json")


def surum():
    yol = os.path.join(KOK, "guvenli-temizlik.sh")
    with open(yol, encoding="utf-8") as fh:
        for satir in fh:
            m = re.match(r'SCRIPT_VERSION="([^"]+)"', satir)
            if m:
                return m.group(1)
    return "0.0.0"


def olusturma_zamani():
    deger = os.environ.get("GT_SBOM_CREATED", "").strip()
    if deger:
        return deger
    try:
        cikti = subprocess.run(
            ["git", "-C", KOK, "log", "-1", "--format=%cI"],
            capture_output=True, text=True, timeout=10, check=False)
        if cikti.returncode == 0 and cikti.stdout.strip():
            return cikti.stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
        pass
    return "1970-01-01T00:00:00Z"


def sha256(dosya):
    h = hashlib.sha256()
    with open(dosya, "rb") as fh:
        for blok in iter(lambda: fh.read(1024 * 256), b""):
            h.update(blok)
    return h.hexdigest()


def go_bagimliliklari():
    yol = os.path.join(KOK, "guvenli-temizlik-ui", "go.mod")
    sonuc = []
    try:
        satirlar = open(yol, encoding="utf-8").read().splitlines()
    except OSError:
        return sonuc
    blokta = False
    for satir in satirlar:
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
            sonuc.append((parca[0], parca[1]))
    return sonuc


def npm_bagimliliklari():
    yol = os.path.join(KOK, "guvenli-temizlik-ui", "frontend", "package-lock.json")
    sonuc = set()
    try:
        veri = json.load(open(yol, encoding="utf-8"))
    except (OSError, ValueError):
        return []
    for yolcubuk, bilgi in (veri.get("packages") or {}).items():
        if not yolcubuk or not isinstance(bilgi, dict):
            continue
        ad = bilgi.get("name") or yolcubuk.rsplit("node_modules/", 1)[-1]
        sur = bilgi.get("version")
        if ad and sur:
            sonuc.add((ad, sur))
    return sorted(sonuc)


def dosyalar():
    sonuc = []
    for kok, altlar, adlar in os.walk(KOK):
        altlar[:] = [a for a in altlar
                     if a not in DISLANAN_AKLAR and not a.startswith(".")]
        for ad in adlar:
            if ad.endswith(DISLANAN_EKLER):
                continue
            tam = os.path.join(kok, ad)
            goreceli = "./" + os.path.relpath(tam, KOK).replace(os.sep, "/")
            lisans = "OFL-1.1" if (ad == "OFL.txt" or "/fonts/" in goreceli) else "AGPL-3.0-or-later"
            sonuc.append({
                "fileName": goreceli,
                "checksums": [{"algorithm": "SHA256", "checksumValue": sha256(tam)}],
                "licenseConcluded": lisans,
                "copyrightText": "NOASSERTION",
            })
    sonuc.sort(key=lambda f: f["fileName"])
    return sonuc


def belgesi():
    ver = surum()
    paketler = [{
        "name": "guvenli-temizlik",
        "SPDXID": "SPDXRef-Package-guvenli-temizlik",
        "versionInfo": ver,
        "downloadLocation": "NOASSERTION",
        "filesAnalyzed": True,
        "supplier": "NOASSERTION",
        "licenseConcluded": "AGPL-3.0-or-later",
        "externalRefs": [{
            "referenceCategory": "PACKAGE-MANAGER",
            "referenceType": "purl",
            "referenceLocator": "pkg:generic/guvenli-temizlik@" + ver,
        }],
    }]
    sayaç = 0
    for modul, sur in go_bagimliliklari():
        sayaç += 1
        paketler.append({
            "name": modul,
            "SPDXID": "SPDXRef-Package-go-%d" % sayaç,
            "versionInfo": sur,
            "downloadLocation": "NOASSERTION",
            "filesAnalyzed": False,
            "externalRefs": [{
                "referenceCategory": "PACKAGE-MANAGER",
                "referenceType": "purl",
                "referenceLocator": "pkg:golang/%s@%s" % (modul, sur),
            }],
        })
    for ad, sur in npm_bagimliliklari():
        sayaç += 1
        paketler.append({
            "name": ad,
            "SPDXID": "SPDXRef-Package-npm-%d" % sayaç,
            "versionInfo": sur,
            "downloadLocation": "NOASSERTION",
            "filesAnalyzed": False,
            "externalRefs": [{
                "referenceCategory": "PACKAGE-MANAGER",
                "referenceType": "purl",
                "referenceLocator": "pkg:npm/%s@%s" % (ad, sur),
            }],
        })
    return {
        "spdxVersion": "SPDX-2.3",
        "dataLicense": "CC0-1.0",
        "SPDXID": "SPDXRef-DOCUMENT",
        "name": "guvenli-temizlik-sbom",
        "documentNamespace": "https://github.com/sevinsaygi3080-tech/guvenli-temizlik/sbom-" + ver,
        "creationInfo": {
            "created": olusturma_zamani(),
            "creators": ["Tool: scripts/sbom.py (guvenli-temizlik)"],
        },
        "packages": paketler,
        "files": dosyalar(),
        "hasExtractedLicensingInfos": [{
            "licenseId": "OFL-1.1",
            "extractedText": "SIL Open Font License 1.1; bkz. guvenli-temizlik-ui/frontend/src/assets/fonts/OFL.txt",
            "name": "OFL-1.1",
        }],
        "documentDescribes": ["SPDXRef-Package-guvenli-temizlik"],
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("-o", "--cikti", default=None,
                    help="çıktı dosyası (varsayılan: stdout)")
    args = ap.parse_args()
    metin = json.dumps(belgesi(), indent=2, ensure_ascii=False) + "\n"
    if args.cikti:
        with open(args.cikti, "w", encoding="utf-8") as fh:
            fh.write(metin)
    else:
        sys.stdout.write(metin)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
