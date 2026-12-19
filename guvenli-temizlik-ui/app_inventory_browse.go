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
				entry.SizeBytes, entry.SizeComplete =
					inventoryBrowseDirSize(full, deadline, &budget)

				if !entry.SizeComplete {
					info.Warnings = append(info.Warnings,
						item.Name()+": boyut hesabı tamamlanamadı",
					)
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
			return strings.ToLower(info.Entries[i].Name) <
				strings.ToLower(info.Entries[j].Name)
		})

		return info, nil
	}

	return InventoryBrowseInfo{}, fmt.Errorf("ev dizini dışına çıkılamaz")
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
