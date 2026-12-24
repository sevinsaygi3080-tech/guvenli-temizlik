package main

import (
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
	"time"
)

// candidateSignals, big/dup adayına nötr karar bağlamı üretir: yol sınıfı,
// yaş/atime, kopya sayısı, aynı klasörde çokluk, bilinen paket izi, kullanıcı
// yükleme izi ve "yeniden indirilebilir olabilir" etiketi. Betiğin
// candidate_signals işleviyle aynı kurallar; silme kuralı değildir, yalnızca
// görüntülenen bağlamdır.

var cacheSegments = map[string]bool{
	".cache": true, ".npm": true, ".cargo": true,
	".rustup": true, ".gradle": true, ".m2": true,
}

var downloadSegments = map[string]bool{
	"İndirilenler": true, "Downloads": true, "downloads": true,
	"download": true, "Download": true,
	"Yüklenenler": true, "Uploads": true, "uploads": true,
	"upload": true, "Upload": true,
}

var projectMarkers = []string{
	".git", "package.json", "pyproject.toml", "go.mod",
	"Cargo.toml", "pom.xml", "build.gradle", "composer.json",
}

// systemPathPrefixes: betikteki sistem kökü ön ekleri (HOME dışı sistem yolu).
// Kök kendisi de eşleşir: "/usr" → "/usr/".
var systemPathPrefixes = []string{
	"/bin/", "/sbin/", "/usr/", "/lib/", "/lib64/", "/lib32/",
	"/etc/", "/var/", "/opt/", "/boot/", "/snap/", "/srv/",
	"/proc/", "/sys/", "/dev/", "/run/", "/media/", "/mnt/",
}

func hasSegmentRun(segs []string, run ...string) bool {
	for i := 0; i+len(run) <= len(segs); i++ {
		ok := true
		for j, s := range run {
			if segs[i+j] != s {
				ok = false
				break
			}
		}
		if ok {
			return true
		}
	}
	return false
}

// isSystemPath: HOME dışı sistem kökü altındaki yollar.
func isSystemPath(path string) bool {
	p := path
	if !strings.HasSuffix(p, "/") {
		p += "/"
	}
	for _, pref := range systemPathPrefixes {
		if strings.HasPrefix(p, pref) {
			return true
		}
	}
	return false
}

// candidateSignals mirrors guvenli-temizlik.sh candidate_signals().
// sameDir is true when another copy in the group shares this path's folder.
func candidateSignals(path string, copies int, copyLabel string, sameDir bool) string {
	home, _ := os.UserHomeDir()
	var parts []string

	// Sınıf/paket eşleşmeleri HOME'a göreceli yolda yapılır; HOME'un kendi
	// yolundaki ".cache" gibi segmentler yanlış sınıf üretmesin.
	var segs []string
	if rel, err := filepath.Rel(home, path); err == nil && !strings.HasPrefix(rel, "..") {
		segs = strings.Split(rel, string(filepath.Separator))
	}
	paket := hasSegmentRun(segs, ".cache", "pip") ||
		hasSegmentRun(segs, ".npm", "_cacache") ||
		hasSegmentRun(segs, ".cargo", "registry") ||
		hasSegmentRun(segs, "go", "pkg", "mod") ||
		hasSegmentRun(segs, ".gradle", "caches") ||
		hasSegmentRun(segs, ".m2", "repository") ||
		hasSegmentRun(segs, ".local", "share", "pnpm", "store")

	var sinif string
	switch {
	case !filepath.IsAbs(home) || !strings.HasPrefix(path, home+string(filepath.Separator)):
		// Ev dışı: sistem kökü → "sistem"; diğer → "sistemle-ilgisiz".
		if isSystemPath(path) {
			sinif = "sistem"
		} else {
			sinif = "sistemle-ilgisiz"
		}
	default:
		isCache := hasSegmentRun(segs, "go", "pkg", "mod")
		if !isCache {
			for _, s := range segs {
				if cacheSegments[s] {
					isCache = true
					break
				}
			}
		}
		isDownload := false
		for _, s := range segs {
			if downloadSegments[s] {
				isDownload = true
				break
			}
		}
		switch {
		case isCache:
			sinif = "önbellek"
		case isDownload:
			sinif = "indirme"
		default:
			sinif = "ev"
			for d := filepath.Dir(path); ; d = filepath.Dir(d) {
				for _, m := range projectMarkers {
					if _, err := os.Stat(filepath.Join(d, m)); err == nil {
						sinif = "proje"
						break
					}
				}
				if sinif == "proje" || d == home {
					break
				}
			}
		}
	}
	parts = append(parts, sinif)
	if sinif == "indirme" {
		parts = append(parts, "kullanıcı yükleme")
	}

	if info, err := os.Stat(path); err == nil {
		now := time.Now().Unix()
		days := func(t int64) int64 {
			d := (now - t) / 86400
			if d < 0 {
				return 0
			}
			return d
		}
		parts = append(parts, "yaş "+strconv.FormatInt(days(info.ModTime().Unix()), 10)+"g")
		if st, ok := info.Sys().(*syscall.Stat_t); ok {
			if st.Atim.Sec > 0 {
				parts = append(parts, "erişim "+strconv.FormatInt(days(st.Atim.Sec), 10)+"g")
			}
			if st.Nlink > 1 {
				parts = append(parts, "hardlink")
			}
		}
	}
	if copies > 1 {
		parts = append(parts, strconv.Itoa(copies)+" "+copyLabel)
	}
	if sameDir {
		parts = append(parts, "aynı klasör")
	}
	if paket {
		parts = append(parts, "paket izi")
	}
	if sinif == "önbellek" || paket {
		parts = append(parts, "yeniden indirilebilir olabilir")
	}
	return strings.Join(parts, " · ")
}

// candidateRecommendation, sinyallerden kısa öneri cümlesi üretir
// (betikteki candidate_recommendation ile aynı kurallar).
func candidateRecommendation(signals string) string {
	if signals == "" {
		return ""
	}
	// Sınıf belirteci başta: "sistem" / "sistem · …"
	if signals == "sistem" || strings.HasPrefix(signals, "sistem ·") {
		return "sistem yolu — temizleme önerilmez"
	}
	if strings.Contains(signals, "aynı klasör") {
		return "aynı klasörde çokluk — kopya temizliği önerilir"
	}
	if strings.Contains(signals, "yeniden indirilebilir") ||
		strings.Contains(signals, "kullanıcı yükleme") ||
		strings.Contains(signals, "önbellek") ||
		strings.Contains(signals, "indirme") {
		return "kullanıcı yüklemesi / yeniden indirilebilir — silinebilir"
	}
	if strings.HasPrefix(signals, "sistemle-ilgisiz") ||
		signals == "dış" || strings.HasPrefix(signals, "dış ·") {
		return "sistemle etkileşimi olmayan — yer kaplayan silinebilir"
	}
	if strings.Contains(signals, "proje") {
		return "proje dosyası — yedeklemeden silme"
	}
	return "incele — öneri belirsiz"
}
