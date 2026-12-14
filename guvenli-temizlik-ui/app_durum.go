package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"time"
)

// stateUsageBytes, aracın kendi kalıcı kayıtlarının toplam baytını verir:
// betik durumu (çöp kutusu içeriği hariç) + arayüz durumu. Çöp kutusu ayrı
// saklama sınırlarıyla yönetilir; geri alınabilir kullanıcı dosyaları bu
// bütçeyle silinmez.
func stateUsageBytes() int64 {
	base, err := xdgDir("XDG_STATE_HOME", ".local", "state")
	if err != nil {
		return 0
	}
	var total int64
	scriptDir := filepath.Join(base, "guvenli-temizlik")
	trashDir := filepath.Join(scriptDir, "cop-kutusu")
	_ = filepath.WalkDir(scriptDir, func(path string, d os.DirEntry, err error) error {
		if err != nil {
			return nil
		}
		if d.IsDir() && path == trashDir {
			return filepath.SkipDir
		}
		if !d.IsDir() {
			if info, err := d.Info(); err == nil {
				total += info.Size()
			}
		}
		return nil
	})
	uiDir := filepath.Join(base, "guvenli-temizlik-ui")
	_ = filepath.WalkDir(uiDir, func(path string, d os.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return nil
		}
		if info, err := d.Info(); err == nil {
			total += info.Size()
		}
		return nil
	})
	return total
}

// pruneKesifHistoryForBudget drops oldest kesif scans by age, then by byte
// budget. The newest scan is always kept: it is the current baseline.
func pruneKesifHistoryForBudget(history []kesifCacheEntry, settings DurumAyarlari, now int64) []kesifCacheEntry {
	if len(history) == 0 {
		return history
	}
	out := append([]kesifCacheEntry(nil), history...)
	if settings.MaxAgeDays > 0 {
		cutoff := now - int64(settings.MaxAgeDays)*86400
		for len(out) > 1 && out[0].AtUnix < cutoff {
			out = out[1:]
		}
	}
	if settings.MaxBytes <= 0 || len(out) <= 1 {
		return out
	}
	dir, err := planDir()
	if err != nil {
		return out
	}
	var currentSize int64
	if info, err := os.Stat(filepath.Join(dir, kesifCacheFile)); err == nil {
		currentSize = info.Size()
	}
	other := stateUsageBytes() - currentSize
	if other < 0 {
		other = 0
	}
	for len(out) > 1 {
		data, err := json.Marshal(kesifCacheV2{Version: 2, Scans: out})
		if err != nil {
			return out
		}
		if other+int64(len(data)) <= settings.MaxBytes {
			break
		}
		out = out[1:]
	}
	return out
}

// pruneStateBudget removes stale UI temp files and trims kesif history to
// the configured age/byte budget. It never touches the pending plan or the
// script's managed state files; the script prunes those on its write runs.
func (a *App) pruneStateBudget() {
	dir, err := planDir()
	if err != nil {
		return
	}
	cutoff := time.Now().Add(-24 * time.Hour)
	if entries, err := os.ReadDir(dir); err == nil {
		for _, entry := range entries {
			if entry.IsDir() {
				continue
			}
			name := entry.Name()
			if !strings.HasSuffix(name, ".tmp") && !strings.Contains(name, ".tmp.") {
				continue
			}
			info, err := entry.Info()
			if err != nil || !info.ModTime().Before(cutoff) {
				continue
			}
			_ = os.Remove(filepath.Join(dir, name))
		}
	}
	history := loadKesifHistory()
	if len(history) == 0 {
		return
	}
	pruned := pruneKesifHistoryForBudget(history, a.durumAyarlari(), time.Now().Unix())
	if len(pruned) != len(history) {
		saveKesifHistory(pruned)
	}
}
