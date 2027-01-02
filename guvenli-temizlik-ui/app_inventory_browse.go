package main

import (
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

const (
	inventoryBrowseMaxEntries = 500
	inventoryBrowseMaxWalk    = 12000
	inventoryBrowseMaxTime    = 1500 * time.Millisecond
)

// InventoryShortcut is one well-known home subfolder offered as a quick
// jump target in the folder browser (İndirilenler, Belgeler, …). Path is
// relative to home ("." for home itself). Only directories that exist
// right now are returned, so there is no separate Exists/AbsPath field.
type InventoryShortcut struct {
	ID    string `json:"id"`
	Label string `json:"label"`
	Path  string `json:"path"`
}

// inventoryShortcutSpecs are candidate relative paths per shortcut, tried
// in order (XDG English name first, then common Turkish/local names).
var inventoryShortcutSpecs = []struct {
	id, label string
	cands     []string
}{
	{"home", "Ev", []string{"."}},
	{"indirilenler", "İndirilenler", []string{"Downloads", "İndirilenler", "download", "downloads", "Download"}},
	{"belgeler", "Belgeler", []string{"Documents", "Belgeler", "docs"}},
	{"masaustu", "Masaüstü", []string{"Desktop", "Masaüstü", "Masaustu"}},
	{"gorseller", "Görüntüler", []string{"Pictures", "Görüntüler", "Resimler"}},
	{"muzik", "Müzik", []string{"Music", "Müzik"}},
	{"videolar", "Videolar", []string{"Videos", "Videolar"}},
	{"genel", "Genel", []string{"Public", "Genel", "Ortak"}},
	{"onbellek", "Önbellek", []string{".cache"}},
	{"yapilandirma", "Yapılandırma", []string{".config"}},
	{"yerel", "Yerel veri", []string{".local"}},
}

// InventoryShortcuts returns the well-known user folders that currently
// exist under home, for the folder browser's quick navigation. Paths are
// home-relative so BrowseInventoryDirectory can open them directly.
func (a *App) InventoryShortcuts() []InventoryShortcut {
	home, err := os.UserHomeDir()
	if err != nil {
		return nil
	}
	home, err = filepath.EvalSymlinks(home)
	if err != nil {
		return nil
	}

	// XDG user-dirs.dirs (varsa) birincil kaynaktır: kullanıcının gerçek
	// İndirilenler yolu örneğin /data/indir olabilir.
	xdg := loadXDGUserDirs(home)

	out := make([]InventoryShortcut, 0, len(inventoryShortcutSpecs)+len(xdg))
	seen := map[string]bool{}

	add := func(id, label, rel string) {
		rel = strings.TrimSpace(rel)
		if rel == "" || seen[id] {
			return
		}
		rel = filepath.Clean(rel)
		// Ev dışı (mutlak / "..") yollar reddedilir; tarayıcı yalnız ev altı.
		if filepath.IsAbs(rel) || rel == ".." ||
			strings.HasPrefix(rel, ".."+string(os.PathSeparator)) {
			return
		}
		full := filepath.Join(home, rel)
		fi, err := os.Lstat(full)
		if err != nil || !fi.IsDir() || fi.Mode()&os.ModeSymlink != 0 {
			return
		}
		r, err := filepath.Rel(home, full)
		if err != nil || r == ".." || strings.HasPrefix(r, ".."+string(os.PathSeparator)) {
			return
		}
		seen[id] = true
		out = append(out, InventoryShortcut{
			ID: id, Label: label, Path: filepath.ToSlash(r),
		})
	}

	// XDG karşılıkları önce; kalan adaylar tamamlayıcıdır.
	xdgOrder := map[string][]string{}
	for _, x := range xdg {
		xdgOrder[x.id] = []string{x.rel}
	}
	for _, spec := range inventoryShortcutSpecs {
		cands := xdgOrder[spec.id]
		cands = append(cands, spec.cands...)
		for _, c := range cands {
			before := len(out)
			add(spec.id, spec.label, c)
			if len(out) > before {
				break
			}
		}
	}
	return out
}

// loadXDGUserDirs parses ~/.config/user-dirs.dirs for the XDG_*_DIR keys
// we care about. Values are either $HOME-relative or absolute; absolute
// paths outside home are ignored by the caller.
func loadXDGUserDirs(home string) []struct{ id, rel string } {
	path := filepath.Join(home, ".config", "user-dirs.dirs")
	data, err := os.ReadFile(path)
	if err != nil {
		return nil
	}
	want := map[string]string{
		"XDG_DOWNLOAD_DIR":     "indirilenler",
		"XDG_DOCUMENTS_DIR":    "belgeler",
		"XDG_DESKTOP_DIR":      "masaustu",
		"XDG_PICTURES_DIR":     "gorseller",
		"XDG_MUSIC_DIR":        "muzik",
		"XDG_VIDEOS_DIR":       "videolar",
		"XDG_PUBLIC_SHARE_DIR": "genel",
	}
	var out []struct{ id, rel string }
	for _, line := range strings.Split(string(data), "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "#") {
			continue
		}
		key, val, ok := strings.Cut(line, "=")
		if !ok {
			continue
		}
		id, ok := want[strings.TrimSpace(key)]
		if !ok {
			continue
		}
		val = strings.TrimSpace(val)
		val = strings.Trim(val, `"`)
		val = strings.ReplaceAll(val, "$HOME", home)
		val = strings.ReplaceAll(val, "${HOME}", home)
		if !filepath.IsAbs(val) {
			val = filepath.Join(home, val)
		}
		if r, err := filepath.Rel(home, val); err == nil &&
			r != ".." && !strings.HasPrefix(r, ".."+string(os.PathSeparator)) {
			out = append(out, struct{ id, rel string }{id, filepath.ToSlash(r)})
		}
	}
	return out
}

type InventoryBrowseEntry struct {
	Name         string `json:"name"`
	Path         string `json:"path"`
	IsDir        bool   `json:"isDir"`
	IsSymlink    bool   `json:"isSymlink"`
	SizeBytes    int64  `json:"sizeBytes"`
	SizeComplete bool   `json:"sizeComplete"`
}

type InventoryBrowseInfo struct {
	Path      string                 `json:"path"`
	Entries   []InventoryBrowseEntry `json:"entries"`
	Truncated bool                   `json:"truncated"`
	Warnings  []string               `json:"warnings"`
}

// BrowseInventoryDirectory returns a browsable view of a directory under the
// user's home directory. It is restricted to the home tree and disallows
// symbolic links for security.
func (a *App) BrowseInventoryDirectory(requested string) (InventoryBrowseInfo, error) {
	home, err := os.UserHomeDir()
	if err != nil {
		return InventoryBrowseInfo{}, err
	}

	home, err = filepath.EvalSymlinks(home)
	if err != nil {
		return InventoryBrowseInfo{}, err
	}

	requested = strings.TrimSpace(requested)

	if requested == "" || requested == "." {
		requested = home
	} else if !filepath.IsAbs(requested) {
		requested = filepath.Join(home, filepath.Clean(requested))
	}

	requested = filepath.Clean(requested)

	rel, err := filepath.Rel(home, requested)
	if err != nil || rel == ".." ||
		strings.HasPrefix(rel, ".."+string(os.PathSeparator)) ||
		filepath.IsAbs(rel) {
		return InventoryBrowseInfo{}, fmt.Errorf("ev dizini dışına çıkılamaz")
	}

	// Yol üzerindeki sembolik bağlantılar reddedilir.
	cur := home
	if rel != "." {
		for _, part := range strings.Split(rel, string(os.PathSeparator)) {
			if part == "" || part == "." || part == ".." {
				return InventoryBrowseInfo{}, fmt.Errorf("geçersiz yol")
			}
			cur = filepath.Join(cur, part)

			fi, err := os.Lstat(cur)
			if err != nil {
				return InventoryBrowseInfo{}, err
			}
			if fi.Mode()&os.ModeSymlink != 0 {
				return InventoryBrowseInfo{}, fmt.Errorf("sembolik bağlantıya izin verilmiyor")
			}
			if !fi.IsDir() {
				return InventoryBrowseInfo{}, fmt.Errorf("klasör değil")
			}
		}
	}

	f, err := os.Open(cur)
	if err != nil {
		return InventoryBrowseInfo{}, err
	}
	defer f.Close()

	items, err := f.ReadDir(inventoryBrowseMaxEntries + 1)
	if err != nil && len(items) == 0 {
		return InventoryBrowseInfo{}, err
	}

	info := InventoryBrowseInfo{
		Path:    rel,
		Entries: make([]InventoryBrowseEntry, 0, len(items)),
	}

	if len(items) > inventoryBrowseMaxEntries {
		info.Truncated = true
		items = items[:inventoryBrowseMaxEntries]
	}

	deadline := time.Now().Add(inventoryBrowseMaxTime)
	budget := inventoryBrowseMaxWalk

	for _, item := range items {
		full := filepath.Join(cur, item.Name())

		fi, err := os.Lstat(full)
		if err != nil {
			info.Warnings = append(info.Warnings, item.Name()+": "+err.Error())
			continue
		}

		entry := InventoryBrowseEntry{
			Name:      item.Name(),
			Path:      filepath.Join(rel, item.Name()),
			IsDir:     fi.IsDir(),
			IsSymlink: fi.Mode()&os.ModeSymlink != 0,
		}

		switch {
		case fi.Mode().IsRegular():
			entry.SizeBytes = fi.Size()
			entry.SizeComplete = true
		case fi.IsDir():
			entry.SizeBytes, entry.SizeComplete = inventoryBrowseDirSize(full, deadline, &budget)
			if !entry.SizeComplete {
				info.Warnings = append(info.Warnings, item.Name()+": boyut hesabı tamamlanamadı")
			}
		case entry.IsSymlink:
			entry.SizeBytes = fi.Size()
			entry.SizeComplete = true
		}

		info.Entries = append(info.Entries, entry)
	}

	sort.Slice(info.Entries, func(i, j int) bool {
		if info.Entries[i].IsDir != info.Entries[j].IsDir {
			return info.Entries[i].IsDir
		}
		return strings.ToLower(info.Entries[i].Name) < strings.ToLower(info.Entries[j].Name)
	})

	return info, nil
}

// inventoryBrowseDirSize recursively counts directory size with budget/deadline limits.
func inventoryBrowseDirSize(root string, deadline time.Time, budget *int) (int64, bool) {
	var total int64
	complete := true

	err := filepath.WalkDir(root, func(path string, d os.DirEntry, walkErr error) error {
		if time.Now().After(deadline) || *budget <= 0 {
			complete = false
			return filepath.SkipAll
		}

		*budget = *budget - 1

		if walkErr != nil {
			complete = false
			if d != nil && d.IsDir() {
				return filepath.SkipDir
			}
			return nil
		}

		if path != root && d.Type()&os.ModeSymlink != 0 {
			if d.IsDir() {
				return filepath.SkipDir
			}
			return nil
		}

		if d.IsDir() {
			return nil
		}

		fi, err := d.Info()
		if err != nil {
			complete = false
			return nil
		}

		if fi.Mode().IsRegular() {
			total += fi.Size()
		}

		return nil
	})

	if err != nil {
		complete = false
	}

	return total, complete
}
