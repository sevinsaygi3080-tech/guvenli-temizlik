import importlib.util, os, random, string, tempfile, sys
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
    return 0
if __name__=="__main__":
    sys.exit(main())
