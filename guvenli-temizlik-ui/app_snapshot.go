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

// resolvedDir, dizinin sembolik bağları çözülmüş mutlak hâlini döner;
// çözülemezse temizlenmiş yolun kendisini (sözlüksel yedek).
func resolvedDir(dir string) string {
	if real, err := filepath.EvalSymlinks(filepath.Clean(dir)); err == nil {
		return real
	}
	return filepath.Clean(dir)
}

// writeRestoredFile, içeriği hedefe geçici dosya + yeniden adlandırma ile
// yazar; hedef son bir sembolik bağ ise dokunmaz (yazma bağı izlemez).
// Hedef üst dizininin çözülmüş hâli izinli dizinlerden biriyse yazar.
func writeRestoredFile(dest string, content []byte, allowedDirs []string) bool {
	cleanDest := filepath.Clean(dest)
	parent := filepath.Dir(cleanDest)
	realParent := resolvedDir(parent)
	parentOK := false
	for _, dir := range allowedDirs {
		if realParent == resolvedDir(dir) {
			parentOK = true
			break
		}
	}
	if !parentOK {
		return false
	}
	if fi, err := os.Lstat(cleanDest); err == nil && fi.Mode()&os.ModeSymlink != 0 {
		return false
	}
	tmp, err := os.CreateTemp(parent, ".guvenli-temizlik-restore-*")
	if err != nil {
		return false
	}
	tmpName := tmp.Name()
	defer os.Remove(tmpName)
	if _, err := tmp.Write(content); err != nil {
		tmp.Close()
		return false
	}
	if err := tmp.Chmod(0o644); err != nil {
		tmp.Close()
		return false
	}
	if err := tmp.Close(); err != nil {
		return false
	}
	return os.Rename(tmpName, cleanDest) == nil
}

func restoreStateSnapshot(planStateDir string) (bool, error) {
	snapDir := filepath.Join(planStateDir, stateSnapshotDirName)
	// Görüntü dizini sembolik bağ ise izleme: manifest/icerik disari okunur.
	if fi, err := os.Lstat(snapDir); err != nil || !fi.IsDir() || fi.Mode()&os.ModeSymlink != 0 {
		return false, nil
	}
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
	allowedDirs := []string{planStateDir, scriptDir}
	restored := false
	for _, line := range strings.Split(strings.TrimSpace(string(data)), "\n") {
		name, dest, ok := strings.Cut(line, "\t")
		if !ok || !allowed[name] || name != filepath.Base(name) {
			continue
		}
		if filepath.Base(filepath.Clean(dest)) != name {
			continue
		}
		src := filepath.Join(snapDir, name)
		// Görüntü dosyası sembolik bağ ya da duzenli dosya degilse atla.
		if fi, err := os.Lstat(src); err != nil || !fi.Mode().IsRegular() {
			continue
		}
		content, err := os.ReadFile(src)
		if err != nil {
			continue
		}
		if writeRestoredFile(dest, content, allowedDirs) {
			restored = true
		}
	}
	if restored {
		_ = os.RemoveAll(snapDir)
	}
	return restored, nil
}
