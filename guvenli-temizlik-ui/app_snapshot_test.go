package main

import (
	"os"
	"path/filepath"
	"testing"
)

func writeSnapshotFile(t *testing.T, path, content string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
}

func TestRestoreStateSnapshot(t *testing.T) {
	root := t.TempDir()
	uiDir := filepath.Join(root, "guvenli-temizlik-ui")
	scriptDir := filepath.Join(root, "guvenli-temizlik")
	snapDir := filepath.Join(uiDir, stateSnapshotDirName)

	// Hedefler sonradan bozulmuş; görüntüler iyi hâliyle.
	writeSnapshotFile(t, filepath.Join(uiDir, "plan.tsv"), "bozuk-plan")
	writeSnapshotFile(t, filepath.Join(uiDir, "kesif-son.json"), "bozuk-kesif")
	writeSnapshotFile(t, filepath.Join(scriptDir, "envanter.tsv"), "bozuk-envanter")
	writeSnapshotFile(t, filepath.Join(snapDir, "plan.tsv"), "iyi-plan")
	writeSnapshotFile(t, filepath.Join(snapDir, "kesif-son.json"), "iyi-kesif")
	writeSnapshotFile(t, filepath.Join(snapDir, "envanter.tsv"), "iyi-envanter")
	manifest := "plan.tsv\t" + filepath.Join(uiDir, "plan.tsv") + "\n" +
		"kesif-son.json\t" + filepath.Join(uiDir, "kesif-son.json") + "\n" +
		"envanter.tsv\t" + filepath.Join(scriptDir, "envanter.tsv") + "\n"
	writeSnapshotFile(t, filepath.Join(snapDir, stateSnapshotManifest), manifest)

	ok, err := restoreStateSnapshot(uiDir)
	if err != nil || !ok {
		t.Fatalf("geri yükleme başarılı olmalı: ok=%v err=%v", ok, err)
	}
	for path, want := range map[string]string{
		filepath.Join(uiDir, "plan.tsv"):            "iyi-plan",
		filepath.Join(uiDir, "kesif-son.json"):      "iyi-kesif",
		filepath.Join(scriptDir, "envanter.tsv"):    "iyi-envanter",
	} {
		got, err := os.ReadFile(path)
		if err != nil || string(got) != want {
			t.Fatalf("%s: beklenen %q, gelen %q (err=%v)", path, want, got, err)
		}
	}
	if _, err := os.Stat(snapDir); !os.IsNotExist(err) {
		t.Fatalf("geri yükleme sonrası görüntü tüketilmeli, stat err=%v", err)
	}
	// İkinci çağrı: görüntü yok.
	ok, err = restoreStateSnapshot(uiDir)
	if ok || err != nil {
		t.Fatalf("görüntüsüz çağrı (false, nil) dönmeli: ok=%v err=%v", ok, err)
	}
}

func TestRestoreStateSnapshotRejectsTraversal(t *testing.T) {
	root := t.TempDir()
	uiDir := filepath.Join(root, "guvenli-temizlik-ui")
	snapDir := filepath.Join(uiDir, stateSnapshotDirName)
	writeSnapshotFile(t, filepath.Join(snapDir, "plan.tsv"), "kotu")
	evilDest := filepath.Join(root, "plan.tsv")
	writeSnapshotFile(t, filepath.Join(snapDir, stateSnapshotManifest),
		"plan.tsv\t"+evilDest+"\n")
	ok, err := restoreStateSnapshot(uiDir)
	if err == nil || ok {
		t.Fatalf("kapsam dışı hedef reddedilmeli: ok=%v err=%v", ok, err)
	}
	if _, err := os.Stat(evilDest); !os.IsNotExist(err) {
		t.Fatalf("kapsam dışı hedefe yazılmamalı, stat err=%v", err)
	}
}

func TestRestoreStateSnapshotRejectsSymlinkDest(t *testing.T) {
	root := t.TempDir()
	uiDir := filepath.Join(root, "guvenli-temizlik-ui")
	snapDir := filepath.Join(uiDir, stateSnapshotDirName)
	writeSnapshotFile(t, filepath.Join(snapDir, "plan.tsv"), "iyi-plan")
	dest := filepath.Join(uiDir, "plan.tsv")
	victim := filepath.Join(root, "kurban.txt")
	writeSnapshotFile(t, victim, "kurban-icerik")
	if err := os.Symlink(victim, dest); err != nil {
		t.Fatal(err)
	}
	writeSnapshotFile(t, filepath.Join(snapDir, stateSnapshotManifest),
		"plan.tsv\t"+dest+"\n")
	ok, err := restoreStateSnapshot(uiDir)
	if err != nil || ok {
		t.Fatalf("symlink hedef atlanmalı: ok=%v err=%v", ok, err)
	}
	got, err := os.ReadFile(victim)
	if err != nil || string(got) != "kurban-icerik" {
		t.Fatalf("kurban değişmemeli: %q err=%v", got, err)
	}
	if fi, err := os.Lstat(dest); err != nil || fi.Mode()&os.ModeSymlink == 0 {
		t.Fatalf("hedef symlink olarak kalmalı: err=%v", err)
	}
}

func TestRestoreStateSnapshotRejectsSymlinkedParent(t *testing.T) {
	root := t.TempDir()
	uiDir := filepath.Join(root, "guvenli-temizlik-ui")
	snapDir := filepath.Join(uiDir, stateSnapshotDirName)
	outside := filepath.Join(root, "disari")
	writeSnapshotFile(t, filepath.Join(snapDir, "plan.tsv"), "iyi-plan")
	writeSnapshotFile(t, filepath.Join(snapDir, stateSnapshotManifest),
		"plan.tsv\t"+filepath.Join(uiDir, "plan.tsv")+"\n")
	// uiDir'in kendisi yerine geçen symlink: gercek ust dizin disari olur.
	if err := os.MkdirAll(outside, 0o755); err != nil {
		t.Fatal(err)
	}
	// snapDir gercek uiDir icinde; ust cozumunden once symlink takasini
	// dogrudan sinamak icin planStateDir'i symlink yolundan cagir.
	linkRoot := filepath.Join(root, "baglanti")
	if err := os.Symlink(uiDir, linkRoot); err != nil {
		t.Fatal(err)
	}
	ok, err := restoreStateSnapshot(linkRoot)
	if err != nil {
		t.Fatal(err)
	}
	// linkRoot -> uiDir cozuldugu icin gercek ust izinli dizindir; yazilir.
	if !ok {
		t.Fatal("cozum sonrasi ayni dizine yazilabilmeli")
	}
	got, err := os.ReadFile(filepath.Join(uiDir, "plan.tsv"))
	if err != nil || string(got) != "iyi-plan" {
		t.Fatalf("beklenen %q, gelen %q (err=%v)", "iyi-plan", got, err)
	}
}
r := os.Stat(snapDir); err != nil {
		t.Fatalf("kısmi geri yüklemede görüntü korunmalı: %v", err)
	}
	got, err = os.ReadFile(victim)
	if err != nil || string(got) != "kurban-icerik" {
		t.Fatalf("kurban değişmemeli: %q err=%v", got, err)
	}
}

func TestWriteRestoredFileRejectsSymlinkedParent(t *testing.T) {
	root := t.TempDir()
	uiDir := filepath.Join(root, "guvenli-temizlik-ui")
	outside := filepath.Join(root, "disari")
	if err := os.MkdirAll(uiDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(outside, 0o755); err != nil {
		t.Fatal(err)
	}
	// uiDir/alt -> disari: izinli dizin değil, yazma reddedilmeli.
	if err := os.Symlink(outside, filepath.Join(uiDir, "alt")); err != nil {
		t.Fatal(err)
	}
	dest := filepath.Join(uiDir, "alt", "plan.tsv")
	if writeRestoredFile(dest, []byte("x"), []string{uiDir}) {
		t.Fatal("izinli olmayan üst dizine yazılmamalı")
	}
	if _, err := os.Stat(filepath.Join(outside, "plan.tsv")); !os.IsNotExist(err) {
		t.Fatalf("dışarıda dosya oluşmamalı, stat err=%v", err)
	}
	// Izinli dizin sembolik baglantisi (legit alias) hâlâ yazabilmeli.
	alias := filepath.Join(root, "baglanti")
	if err := os.Symlink(uiDir, alias); err != nil {
		t.Fatal(err)
	}
	if !writeRestoredFile(filepath.Join(alias, "plan.tsv"), []byte("y"), []string{uiDir}) {
		t.Fatal("izinli dizin takma adı üzerinden yazılabilmeli")
	}
	got, err := os.ReadFile(filepath.Join(uiDir, "plan.tsv"))
	if err != nil || string(got) != "y" {
		t.Fatalf("beklenen %q, gelen %q (err=%v)", "y", got, err)
	}
}

func TestRestoreStateSnapshotRejectsSymlinkedParent(t *testing.T) {
	root := t.TempDir()
	uiDir := filepath.Join(root, "guvenli-temizlik-ui")
	snapDir := filepath.Join(uiDir, stateSnapshotDirName)
	outside := filepath.Join(root, "disari")
	writeSnapshotFile(t, filepath.Join(snapDir, "plan.tsv"), "iyi-plan")
	writeSnapshotFile(t, filepath.Join(snapDir, stateSnapshotManifest),
		"plan.tsv\t"+filepath.Join(uiDir, "plan.tsv")+"\n")
	// uiDir'in kendisi yerine geçen symlink: gercek ust dizin disari olur.
	if err := os.MkdirAll(outside, 0o755); err != nil {
		t.Fatal(err)
	}
	// snapDir gercek uiDir icinde; ust cozumunden once symlink takasini
	// dogrudan sinamak icin planStateDir'i symlink yolundan cagir.
	linkRoot := filepath.Join(root, "baglanti")
	if err := os.Symlink(uiDir, linkRoot); err != nil {
		t.Fatal(err)
	}
	ok, err := restoreStateSnapshot(linkRoot)
	if err != nil {
		t.Fatal(err)
	}
	// linkRoot -> uiDir cozuldugu icin gercek ust izinli dizindir; yazilir.
	if !ok {
		t.Fatal("cozum sonrasi ayni dizine yazilabilmeli")
	}
	got, err := os.ReadFile(filepath.Join(uiDir, "plan.tsv"))
	if err != nil || string(got) != "iyi-plan" {
		t.Fatalf("beklenen %q, gelen %q (err=%v)", "iyi-plan", got, err)
	}
}
