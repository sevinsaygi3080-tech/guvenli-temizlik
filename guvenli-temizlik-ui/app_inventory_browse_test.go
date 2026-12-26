package main

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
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

func browseTestHome(t *testing.T) string {
	t.Helper()
	home := t.TempDir()
	t.Setenv("HOME", home)
	write := func(rel, body string) string {
		t.Helper()
		p := filepath.Join(home, rel)
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte(body), 0o644); err != nil {
			t.Fatal(err)
		}
		return p
	}
	write("a.txt", "12345")
	write(filepath.Join("klasor", "b.txt"), "123")
	if err := os.Symlink("b.txt", filepath.Join(home, "klasor", "bag")); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink("a.txt", filepath.Join(home, "bag.txt")); err != nil {
		t.Fatal(err)
	}
	return home
}

func TestBrowseInventoryDirectoryListingVeBoyutlar(t *testing.T) {
	browseTestHome(t)
	app := &App{}

	info, err := app.BrowseInventoryDirectory("")
	if err != nil {
		t.Fatalf("BrowseInventoryDirectory hata verdi: %v", err)
	}
	if info.Path != "." || info.Truncated || len(info.Entries) != 3 {
		t.Fatalf("ev listesi yanlış: %+v", info)
	}
	// Klasörler önce; klasör boyutu içindeki sembolik bağı saymaz (3 bayt).
	klasor := info.Entries[0]
	if klasor.Name != "klasor" || !klasor.IsDir || klasor.SizeBytes != 3 || !klasor.SizeComplete {
		t.Errorf("klasör girdisi yanlış: %+v", klasor)
	}
	if info.Entries[1].Name != "a.txt" || info.Entries[1].SizeBytes != 5 || !info.Entries[1].SizeComplete {
		t.Errorf("dosya girdisi yanlış: %+v", info.Entries[1])
	}
	if bag := info.Entries[2]; bag.Name != "bag.txt" || !bag.IsSymlink {
		t.Errorf("sembolik girdi yanlış: %+v", bag)
	}

	sub, err := app.BrowseInventoryDirectory("klasor")
	if err != nil {
		t.Fatalf("alt dizin listesi hata verdi: %v", err)
	}
	if sub.Path != "klasor" || len(sub.Entries) != 2 {
		t.Fatalf("alt dizin listesi yanlış: %+v", sub)
	}
	if sub.Entries[0].Name != "b.txt" || sub.Entries[0].SizeBytes != 3 {
		t.Errorf("alt dosya yanlış: %+v", sub.Entries[0])
	}
	if bag := sub.Entries[1]; bag.Name != "bag" || !bag.IsSymlink {
		t.Errorf("alt sembolik girdi yanlış: %+v", bag)
	}
}

func TestBrowseInventoryDirectoryReddediyor(t *testing.T) {
	home := browseTestHome(t)
	app := &App{}
	cases := map[string]string{
		"../disari":  "dışına",
		"/etc":       "dışına",
		"a.txt":      "klasör değil",
		"yok-klasor": "",
	}
	for yol, want := range cases {
		_, err := app.BrowseInventoryDirectory(yol)
		if err == nil {
			t.Errorf("BrowseInventoryDirectory(%q) hata vermeliydi", yol)
		} else if want != "" && !strings.Contains(err.Error(), want) {
			t.Errorf("BrowseInventoryDirectory(%q) hatası %q içermeliydi, gelen: %v", yol, want, err)
		}
	}

	// Yol bileşeni sembolik bağlantıysa içerik listelenmez.
	if err := os.Symlink(filepath.Join(home, "klasor"), filepath.Join(home, "dis")); err != nil {
		t.Fatal(err)
	}
	if _, err := app.BrowseInventoryDirectory("dis"); err == nil ||
		!strings.Contains(err.Error(), "sembolik") {
		t.Errorf("sembolik bileşen reddedilmeliydi, gelen: %v", err)
	}
}

func TestBrowseInventoryDirectoryTruncates(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	for i := 0; i < inventoryBrowseMaxEntries+1; i++ {
		p := filepath.Join(home, fmt.Sprintf("f%03d.txt", i))
		if err := os.WriteFile(p, nil, 0o644); err != nil {
			t.Fatal(err)
		}
	}
	info, err := (&App{}).BrowseInventoryDirectory("")
	if err != nil {
		t.Fatalf("BrowseInventoryDirectory hata verdi: %v", err)
	}
	if !info.Truncated || len(info.Entries) != inventoryBrowseMaxEntries {
		t.Errorf("budama yanlış: truncated=%v entries=%d", info.Truncated, len(info.Entries))
	}
}

func TestInventoryBrowseDirSizeBudgetVeSure(t *testing.T) {
	dir := t.TempDir()
	for name, size := range map[string]int{"a": 1, "b": 2, "c": 3} {
		if err := os.WriteFile(filepath.Join(dir, name),
			[]byte(strings.Repeat("x", size)), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.Symlink("a", filepath.Join(dir, "bag")); err != nil {
		t.Fatal(err)
	}

	budget := 100
	size, complete := inventoryBrowseDirSize(dir, time.Now().Add(time.Minute), &budget)
	if size != 6 || !complete {
		t.Errorf("boyut hesabı yanlış: size=%d complete=%v", size, complete)
	}
	if budget >= 100 {
		t.Errorf("bütçe düşmeliydi, kalan: %d", budget)
	}

	zero := 0
	if _, complete := inventoryBrowseDirSize(dir, time.Now().Add(time.Minute), &zero); complete {
		t.Error("sıfır bütçede hesap tamamlanamamış sayılmalıydı")
	}
	budget = 100
	if _, complete := inventoryBrowseDirSize(dir, time.Now().Add(-time.Minute), &budget); complete {
		t.Error("süresi dolmuş bütçede hesap tamamlanamamış sayılmalıydı")
	}
}
