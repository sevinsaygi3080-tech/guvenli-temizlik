import os, subprocess, tempfile, textwrap, pathlib, sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "guvenli-temizlik.sh"

def run(args, home):
    env = os.environ.copy()
    env["HOME"] = str(home)
    env["XDG_STATE_HOME"] = str(home / ".local/state")
    env["XDG_CONFIG_HOME"] = str(home / ".config-home")
    env["MIN_FILE_BYTES"] = "1"
    # avoid scanning outside
    p = subprocess.run(["bash", str(SCRIPT)] + args, cwd=str(ROOT), env=env, text=True,
                       capture_output=True)
    return p

def write(path, data=b"x"*1024):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)

def main():
    with tempfile.TemporaryDirectory() as td:
        home = pathlib.Path(td)
        # duplicates: one in Documents (should be seen), one in .ssh (must be excluded)
        write(home/"Documents"/"a.pdf", b"DUPPDF"*2000000)
        write(home/"Documents"/"b.pdf", b"DUPPDF"*2000000)
        write(home/".ssh"/"id_rsa", b"DUPPDF"*2000000)  # sensitive name+path, must not be scanned
        write(home/"Documents"/"photo.jpg", b"IMG"*2000000)
        r = run(["--dry-run", "--sadece", "dup"], home)
        out = r.stdout + r.stderr
        assert r.returncode == 0, out
        assert ".ssh/id_rsa" not in out, out
        assert "Birebir aynı dosyalar" in out, out

        # category filter: only images should reduce dup candidates to none
        r2 = run(["--dry-run", "--sadece", "dup", "--kategori", "gorseller"], home)
        out2 = r2.stdout + r2.stderr
        assert r2.returncode == 0, out2
        assert "Birebir aynı dosya bulunamadı" in out2 or "kopya bulunamadı" in out2, out2
        # documents category should find dup
        r3 = run(["--dry-run", "--sadece", "dup", "--kategori", "belgeler"], home)
        out3 = r3.stdout + r3.stderr
        assert r3.returncode == 0, out3
        assert "kopya bulunamadı" not in out3, out3

        # big list respects category and excludes sensitive
        write(home/"Downloads"/"movie.mkv", b"V"*2000000)
        write(home/"Downloads"/"doc.pdf", b"P"*2000000)
        rb = run(["--dry-run", "--sadece", "big", "--kategori", "video"], home)
        outb = rb.stdout + rb.stderr
        assert rb.returncode == 0, outb
        assert "movie.mkv" in outb, outb
        assert "doc.pdf" not in outb, outb

        # sensitive files must never appear in big list
        write(home/".gnupg"/"secret.key", b"K"*2000000)
        write(home/".config"/"app.conf", b"C"*2000000)
        rs = run(["--dry-run", "--sadece", "big"], home)
        outs = rs.stdout + rs.stderr
        assert rs.returncode == 0, outs
        assert "secret.key" not in outs, outs
        assert "app.conf" not in outs, outs
    print("OK")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
