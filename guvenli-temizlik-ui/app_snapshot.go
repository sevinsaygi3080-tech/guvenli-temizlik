package main

import (
	"os"
	"path/filepath"
	"strings"
)

// Çökme öncesi durum anlık görüntüsü: betik, plan uygulaması başlamadan
// önce planın yanındaki onceki-durum/ dizinine plan + keşif geçmişi +
// envanter durumundan birer kopya ve bunları hedef yollarıyla eşleyen
// manifest.tsv bırakır (bkz. onceki_durum_al). Uygulama yarıda kesilirse
// arayüz geri yükleme önerir (PlanInfo.SnapshotAvailable); temiz biten
// uygulama görüntüyü siler. Günlükler bilinçli görüntüye girmez.
const (
	stateSnapshotDirName      = "onceki-durum"
	stateSnapshotManifest     = "manifest.tsv"
	stateSnapshotPlanName     = planFileName
	stateSnapshotKesifName    = "kesif-son.json"
	stateSnapshotEnvanterName = "envanter.tsv"
)

// RestoreStateSnapshot, en son anlık görüntüyü geri yükler ve görüntüyü
// tüketir. Görüntü yoksa (false, nil) döner.
func (a *App) RestoreStateSnapshot() (bool, error) {
	dir, err := planDir()
	if err != nil {
		return false, err
	}
	return restoreStateSnapshot(dir)
}

func restoreStateSnapshot(planStateDir string) (bool, error) {
	snapDir := filepath.Join(planStateDir, stateSnapshotDirName)
	data, err := os.ReadFile(filepath.Join(snapDir, stateSnapshotManifest))
	if err != nil {
		return false, nil
	}
	scriptDir := filepath.Join(filepath.Dir(planStateDir), "guvenli-temizlik")
	allowed := map[string]bool{
		stateSnapshotPlanName:     true,
		stateSnapshotKesifName:    true,
		stateSnapshotEnvanterName: true,
	}
	restored := false
	for _, line := range strings.Split(strings.TrimSpace(string(data)), "\n") {
		name, dest, ok := strings.Cut(line, "\t")
		if !ok || !allowed[name] || name != filepath.Base(name) {
			continue
		}
		cleanDest := filepath.Clean(dest)
		parent := filepath.Dir(cleanDest)
		if parent != filepath.Clean(planStateDir) && parent != filepath.Clean(scriptDir) {
			continue
		}
		content, err := os.ReadFile(filepath.Join(snapDir, name))
		if err != nil {
			continue
		}
		if err := os.WriteFile(cleanDest, content, 0o644); err == nil {
			restored = true
		}
	}
	if restored {
		_ = os.RemoveAll(snapDir)
	}
	return restored, nil
}
