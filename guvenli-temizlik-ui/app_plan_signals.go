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
// yaş/atime, kopya sayısı, bilinen paket izi ve "yeniden indirilebilir
// olabilir" etiketi. Betiğin candidate_signals işleviyle aynı kurallar;
// silme kuralı değildir, yalnızca görüntülenen bağlamdır.

var cacheSegments = map[string]bool{
	".cache": true, ".npm": true, ".cargo": true,
	".rustup": true, ".gradle": true, ".m2": true,
}

var downloadSegments = map[string]bool{
	"İndirilenler": true, "Downloads": true, "downloads": true,
	"download": true, "Download": true,
}

var projectMarkers = []string{
	".git", "package.json", "pyproject.toml", "go.mod",
	"Cargo.toml", "pom.xml", "build.gradle", "composer.json",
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

func candidateSignals(path string, copies int, copyLabel string) string {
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
		sinif = "dış"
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
	if paket {
		parts = append(parts, "paket izi")
	}
	if sinif == "önbellek" || paket {
		parts = append(parts, "yeniden indirilebilir olabilir")
	}
	return strings.Join(parts, " · ")
}
