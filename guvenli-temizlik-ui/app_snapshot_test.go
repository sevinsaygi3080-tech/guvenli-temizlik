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
	if err != nil || ok {
		t.Fatalf("kapsam dışı hedef atlanmalı: ok=%v err=%v", ok, err)
	}
	if _, err := os.Stat(evilDest); !os.IsNotExist(err) {
		t.Fatalf("kapsam dışı hedefe yazılmamalı, stat err=%v", err)
	}
}
