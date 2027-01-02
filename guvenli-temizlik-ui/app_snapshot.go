package main

import (
	"crypto/rand"
	"fmt"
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

// writeRestoredFile, içeriği hedefe geçici dosya + yeniden adlandırma ile
// yazar; hedef son bir sembolik bağ ise dokunmaz (yazma bağı izlemez).
// Hedef üst dizini izinli dizinlerden biriyle aynı dizinse yazar. Tüm dosya
// işlemleri, doğrulanan dizinin açık tutamacı (os.Root) üzerinden yapılır;
// böylece doğrulamadan sonra yol değişse bile yazma o dizinin dışına çıkmaz.
func writeRestoredFile(dest string, content []byte, allowedDirs []string) bool {
	cleanDest := filepath.Clean(dest)
	parent := filepath.Dir(cleanDest)
	base := filepath.Base(cleanDest)
	parentFi, err := os.Stat(parent)
	if err != nil || !parentFi.IsDir() {
		return false
	}
	var root *os.Root
	for _, dir := range allowedDirs {
		r, err := os.OpenRoot(dir)
		if err != nil {
			continue
		}
		if fi, err := r.Stat("."); err == nil && os.SameFile(fi, parentFi) {
			root = r
			break
		}
		r.Close()
	}
	if root == nil {
		return false
	}
	defer root.Close()
	if fi, err := root.Lstat(base); err == nil && fi.Mode()&os.ModeSymlink != 0 {
		return false
	}
	var tmpName string
	var tmp *os.File
	for i := 0; i < 8 && tmp == nil; i++ {
		name := ".guvenli-temizlik-restore-" + rand.Text()
		f, err := root.OpenFile(name, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o644)
		if err == nil {
			tmpName, tmp = name, f
		} else if !os.IsExist(err) {
			return false
		}
	}
	if tmp == nil {
		return false
	}
	renamed := false
	defer func() {
		if !renamed {
			_ = root.Remove(tmpName)
		}
	}()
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
	if err := root.Rename(tmpName, base); err != nil {
		return false
	}
	renamed = true
	return true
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
	failed := 0
	for _, line := range strings.Split(strings.TrimSpace(string(data)), "\n") {
		if strings.TrimSpace(line) == "" {
			continue
		}
		name, dest, ok := strings.Cut(line, "\t")
		if !ok || !allowed[name] || name != filepath.Base(name) {
			failed++
			continue
		}
		if filepath.Base(filepath.Clean(dest)) != name {
			failed++
			continue
		}
		src := filepath.Join(snapDir, name)
		// Görüntü dosyası sembolik bağ ya da duzenli dosya degilse atla.
		if fi, err := os.Lstat(src); err != nil || !fi.Mode().IsRegular() {
			failed++
			continue
		}
		content, err := os.ReadFile(src)
		if err != nil {
			failed++
			continue
		}
		if !writeRestoredFile(dest, content, allowedDirs) {
			failed++
			continue
		}
		restored = true
	}
	// Görüntü yalnızca tüm girdiler geri yüklendiyse tüketilir; kısmi
	// geri yüklemede yedekler korunur ki yeniden denenebilsin.
	if failed > 0 {
		if restored {
			return false, fmt.Errorf("kısmi geri yükleme: %d girdi geri yüklenemedi, görüntü korundu", failed)
		}
		return false, fmt.Errorf("geri yükleme başarısız: %d girdi geri yüklenemedi", failed)
	}
	if restored {
		_ = os.RemoveAll(snapDir)
	}
	return restored, nil
}
