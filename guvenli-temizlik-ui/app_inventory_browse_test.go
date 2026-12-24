package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestInventoryShortcutsIncludesExistingDownloads(t *testing.T) {
	home, err := os.UserHomeDir()
	if err != nil {
		t.Skipf("HOME yok: %v", err)
	}
	dl := filepath.Join(home, "Downloads")
	if err := os.MkdirAll(dl, 0o755); err != nil {
		t.Skipf("Downloads oluşturulamadı: %v", err)
	}
	marker := filepath.Join(dl, "guvenli-temizlik-shortcut-test.tmp")
	if err := os.WriteFile(marker, []byte("x"), 0o600); err != nil {
		t.Skipf("marker yazılamadı: %v", err)
	}
	t.Cleanup(func() { _ = os.Remove(marker) })

	list := (&App{}).InventoryShortcuts()
	if len(list) == 0 {
		t.Fatal("kısayol listesi boş")
	}
	ids := map[string]InventoryShortcut{}
	for _, s := range list {
		ids[s.ID] = s
	}
	homeSC, ok := ids["home"]
	if !ok || homeSC.Path != "." {
		t.Errorf("Ev kısayolu yok/yanlış: %+v", ids["home"])
	}
	dlSC, ok := ids["indirilenler"]
	if !ok {
		t.Fatalf("İndirilenler kısayolu yok: %+v", ids)
	}
	if dlSC.Path == "" || dlSC.Path == "." {
		t.Errorf("İndirilenler yolu boş: %+v", dlSC)
	}
}

func TestInventoryShortcutsOnlyHomeRelative(t *testing.T) {
	for _, s := range (&App{}).InventoryShortcuts() {
		if s.Path == "" {
			t.Errorf("boş yol: %+v", s)
		}
		if strings.HasPrefix(s.Path, "/") || strings.Contains(s.Path, "..") {
			t.Errorf("ev dışı/tehlikeli yol: %+v", s)
		}
	}
}

func TestLoadXDGUserDirsParsesHomeRelative(t *testing.T) {
	dir := t.TempDir()
	cfg := filepath.Join(dir, ".config")
	if err := os.MkdirAll(cfg, 0o755); err != nil {
		t.Fatal(err)
	}
	body := "# yorum\n" +
		"XDG_DOWNLOAD_DIR=\"$HOME/veri/indir\"\n" +
		"XDG_DOCUMENTS_DIR=\"Belgeler\"\n" +
		"XDG_UNKNOWN_DIR=\"$HOME/Atla\"\n"
	if err := os.WriteFile(filepath.Join(cfg, "user-dirs.dirs"), []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	got := loadXDGUserDirs(dir)
	byID := map[string]string{}
	for _, g := range got {
		byID[g.id] = g.rel
	}
	if byID["indirilenler"] != "veri/indir" {
		t.Errorf("download: %q", byID["indirilenler"])
	}
	if byID["belgeler"] != "Belgeler" {
		t.Errorf("documents: %q", byID["belgeler"])
	}
	if _, ok := byID["yok"]; ok {
		t.Error("bilinmeyen anahtar gelmemeli")
	}
}

func TestOpenFolderRejectsEscapeFromHome(t *testing.T) {
	err := (&App{}).OpenFolder("../dışarı")
	if err == nil {
		t.Fatal("'..' ile ev dışı açma reddedilmeli")
	}
	if !strings.Contains(err.Error(), "geçersiz") && !strings.Contains(err.Error(), "dışına") {
		t.Errorf("beklenmeyen hata: %v", err)
	}
}
