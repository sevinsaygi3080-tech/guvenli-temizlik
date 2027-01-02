import contextlib, importlib.util, io, os, random, string, tempfile, sys
spec = importlib.util.spec_from_file_location("sd", os.path.join(os.path.dirname(__file__), "..", "guvenli-temizlik-safe-delete.py"))
sd = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sd)

def rand_name():
    return "".join(random.choice(string.ascii_letters + "._-") for _ in range(random.randint(1,6)))

def main():
    n = int(sys.argv[1]) if len(sys.argv)>1 else 10000
    # Deterministik seed: aynı argv ile aynı vakalar üretilir; hata olursa
    # SEED satırı koşuyu tekrarlanabilir kılar. GT_FUZZ_SEED ortam değişkeni
    # ya da 2. argüman tohumu ezer (geniş tarama için farklı tohumlar).
    seed = int(sys.argv[2]) if len(sys.argv)>2 else int(os.environ.get("GT_FUZZ_SEED", "1"))
    random.seed(seed)
    print("SEED", seed, "N", n)
    with tempfile.TemporaryDirectory() as home:
        os.makedirs(os.path.join(home,"sub"), exist_ok=True)
        # create a symlink trap
        try: os.symlink("/etc", os.path.join(home,"link"))
        except FileExistsError: pass
        fd = sd.open_home(home)[1]
        for _ in range(n):
            parts = [rand_name() for _ in range(random.randint(1,4))]
            # inject occasional traversal/symlink attempts
            if random.random()<0.3: parts.insert(random.randrange(len(parts)+1), "..")
            if random.random()<0.2: parts[0] = "link"
            path = os.path.join(home, *parts)
            try:
                sd.open_parent_at_home(fd, home, path)
            except (sd.SafetyError, OSError, ValueError):
                pass
            except Exception as e:
                print("UNEXPECTED", type(e).__name__, e, path); return 1
        os.close(fd)
    print("OK", n)
    try:
        scenarios()
    except AssertionError as e:
        print("SCENARIO FAIL", e)
        return 1
    return 0


# --- Düşmanca senaryolar (madde 3): plan sonrası takaslar reddedilmeli ---
# Her senaryo: plan anlık görüntüsü alınır, sonra yol/belge takas edilir;
# silme ya da çöp taşıma reddedilmeli ve kurban içerik aynen kalmalı.

def _snap(home, path):
    buf = io.StringIO()
    with contextlib.redirect_stdout(buf):
        sd.snapshot(home, path)
    return tuple(int(v) for v in buf.getvalue().split())

def _write(path, data):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(data)

def _read(path):
    with open(path, encoding="utf-8") as fh:
        return fh.read()

def _quiet(fn, *args):
    with contextlib.redirect_stdout(io.StringIO()):
        return fn(*args)

def _refused(fn, label):
    try:
        fn()
    except (sd.SafetyError, OSError, ValueError):
        return
    raise AssertionError(label + ": islem reddedilmeliydi ama basardi")

def scenarios():
    with tempfile.TemporaryDirectory() as home:
        outside = tempfile.mkdtemp(prefix="guvenli-disari-")
        # S1: son bilesen symlink takasi (ayni boyutta kurban icerik)
        d = os.path.join(home, "s1"); os.makedirs(d)
        f = os.path.join(d, "f.txt"); _write(f, "X" * 32)
        exp = _snap(home, f)
        victim = os.path.join(outside, "victim.txt"); _write(victim, "X" * 32)
        os.unlink(f); os.symlink(victim, f)
        _refused(lambda: sd.remove(home, f, exp), "S1")
        assert _read(victim) == "X" * 32 and os.path.islink(f)
        # S2: ust dizin symlink takasi
        d2 = os.path.join(home, "s2"); os.makedirs(d2)
        f2 = os.path.join(d2, "f.txt"); _write(f2, "Y" * 16)
        exp2 = _snap(home, f2)
        os.rename(d2, d2 + "-real")
        odir = os.path.join(outside, "odir"); os.makedirs(odir)
        _write(os.path.join(odir, "f.txt"), "Y" * 16)
        os.symlink(odir, d2)
        _refused(lambda: sd.remove(home, f2, exp2), "S2")
        assert _read(os.path.join(odir, "f.txt")) == "Y" * 16
        # S3: tutulan dosya silinmis (dup son kopya korumasi)
        d3 = os.path.join(home, "s3"); os.makedirs(d3)
        keeper = os.path.join(d3, "keeper.txt"); dup = os.path.join(d3, "dup.txt")
        _write(keeper, "Z" * 24); _write(dup, "Z" * 24)
        exp3 = _snap(home, dup)
        os.unlink(keeper)
        _refused(lambda: sd.remove(home, dup, exp3, keeper), "S3")
        assert _read(dup) == "Z" * 24
        # S4: tutulan dosya icerigi degismis (ayni boyut, farkli icerik)
        _write(keeper, "Q" * 24)
        _refused(lambda: sd.remove(home, dup, exp3, keeper), "S4")
        assert _read(dup) == "Z" * 24
        # S5: hardlink buyumesi (nlink 1 -> 2)
        d5 = os.path.join(home, "s5"); os.makedirs(d5)
        f5 = os.path.join(d5, "f.txt"); _write(f5, "W" * 8)
        exp5 = _snap(home, f5)
        os.link(f5, os.path.join(d5, "f2.txt"))
        _refused(lambda: sd.remove(home, f5, exp5), "S5")
        assert _read(f5) == "W" * 8
        # S6: ayni boyutta icerik degisimi (ctime damgasi yakalar)
        d6 = os.path.join(home, "s6"); os.makedirs(d6)
        f6 = os.path.join(d6, "f.txt"); _write(f6, "A" * 10)
        exp6 = _snap(home, f6)
        # Gercek plan->uygulama araligi gibi davran: damga cozunurlugu
        # asacak kadar bekle ve mtime'i ayri isaretle.
        import time; time.sleep(0.03)
        _write(f6, "B" * 10)
        os.utime(f6, ns=(exp6[3] + 5_000_000, exp6[3] + 5_000_000))
        _refused(lambda: sd.remove(home, f6, exp6), "S6")
        assert _read(f6) == "B" * 10
        # S7: cop kutusu gidis-donus (karantina + geri alma)
        d7 = os.path.join(home, "s7"); os.makedirs(d7)
        f7 = os.path.join(d7, "t.txt"); _write(f7, "cop-icerik-123")
        exp7 = _snap(home, f7)
        quar = os.path.join(home, ".cop")
        assert _quiet(sd.trash, home, f7, exp7, quar) == 0
        assert not os.path.lexists(f7)
        assert os.path.isfile(os.path.join(quar, "manifest.tsv"))
        _quiet(sd.restore, home, quar)
        assert _read(f7) == "cop-icerik-123"
        # S8: cop yolunda tutulan yoksa reddet (S3'un trash varyanti)
        d8 = os.path.join(home, "s8"); os.makedirs(d8)
        keeper8 = os.path.join(d8, "k.txt"); dup8 = os.path.join(d8, "d.txt")
        _write(keeper8, "M" * 12); _write(dup8, "M" * 12)
        exp8 = _snap(home, dup8)
        os.unlink(keeper8)
        _refused(lambda: sd.trash(home, dup8, exp8, quar, keeper8), "S8")
        assert _read(dup8) == "M" * 12
        # S10: karantina dosyasi symlink takasiyla degismis geri alma
        d10 = os.path.join(home, "s10"); os.makedirs(d10)
        f10 = os.path.join(d10, "r.txt"); _write(f10, "geri-alinacak-1")
        exp10 = _snap(home, f10)
        assert _quiet(sd.trash, home, f10, exp10, quar) == 0
        quar_files = []
        for _root, _dirs, _files in os.walk(quar):
            for _n in _files:
                if _n != "manifest.tsv":
                    quar_files.append(os.path.join(_root, _n))
        assert len(quar_files) == 1, quar_files
        qf = quar_files[0]
        victim10 = os.path.join(outside, "victim10.txt"); _write(victim10, "geri-alinacak-1")
        os.unlink(qf); os.symlink(victim10, qf)
        _quiet(sd.restore, home, quar)
        assert not os.path.lexists(f10), "S10: symlink karantina geri alinmamali"
        assert _read(victim10) == "geri-alinacak-1"
        # S9: snapshot'in kendisi symlink yolda reddeder
        link = os.path.join(d8, "link.txt"); os.symlink(keeper, link)
        _refused(lambda: _snap(home, link), "S9")
    print("SCENARIOS OK")


if __name__=="__main__":
    sys.exit(main())
