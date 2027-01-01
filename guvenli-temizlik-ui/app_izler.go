package main

import (
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"time"
)

// Klasör izleri (klasor-izleri.tsv): betik geri alınan ve kalıcı silinen
// yolları izler; bu dosya hem o kayıtların okunması hem de kullanıcının
// klasör işaretlemesi için ortak yüzeydir.
// Biçim: zaman<TAB>olay<TAB>yol<TAB>kaynak (betikteki iz_kaydi_yaz ile aynı).

const folderTraceFileName = "klasor-izleri.tsv"

// FolderExclusion, silme önerilerinden güncel olarak hariç tutulan bir dizindir:
// son olayı geri-alindi ya da haric olan dizinler. Source/When kazanan
// olayın kaydıdır.
type FolderExclusion struct {
	Path   string `json:"path"`
	Source string `json:"source"`
	When   string `json:"when"`
}

func folderTracePath() (string, error) {
	dir, err := scriptStateDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(dir, folderTraceFileName), nil
}

type folderTraceEvent struct {
	when   string
	event  string
	path   string
	source string
}

// folderTraceKey, olayın hariç anahtarını verir: geri-alindi/silindi
// olaylarında yolun dizini, haric/haric-kaldir'da yolun kendisi.
// Betikteki iz_haric_dizinler awk türetmesiyle aynı kuraldır.
func folderTraceKey(ev folderTraceEvent) (string, bool) {
	switch ev.event {
	case "geri-alindi", "silindi":
		return filepath.Dir(ev.path), true
	case "haric", "haric-kaldir":
		return filepath.Clean(ev.path), true
	}
	return "", false
}

func folderTraceProtected(event string) bool {
	return event == "geri-alindi" || event == "haric"
}

func readFolderTrace(path string) []folderTraceEvent {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil
	}
	var events []folderTraceEvent
	for _, line := range strings.Split(string(data), "\n") {
		parts := strings.Split(line, "\t")
		if len(parts) < 3 {
			continue
		}
		p := strings.TrimSpace(parts[2])
		if !filepath.IsAbs(p) {
			continue
		}
		ev := folderTraceEvent{
			when:  strings.TrimSpace(parts[0]),
			event: strings.TrimSpace(parts[1]),
			path:  p,
		}
		if len(parts) >= 4 {
			ev.source = strings.TrimSpace(parts[3])
		}
		if _, ok := folderTraceKey(ev); !ok {
			continue
		}
		events = append(events, ev)
	}
	return events
}

// deriveFolderExclusions, olay listesinden etkin hariç dizinleri türetir:
// anahtar başına son olay kazanır (betik tarafındaki awk ile aynı).
func deriveFolderExclusions(events []folderTraceEvent) []FolderExclusion {
	winner := map[string]folderTraceEvent{}
	for _, ev := range events {
		key, _ := folderTraceKey(ev)
		winner[key] = ev
	}
	out := []FolderExclusion{}
	for key, ev := range winner {
		if folderTraceProtected(ev.event) {
			out = append(out, FolderExclusion{Path: key, Source: ev.source, When: ev.when})
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Path < out[j].Path })
	return out
}

// FolderExclusions, silme önerilerinden hariç tutulan dizinleri döndürür
// (geri alınan klasörler + elle işaretlenenler; son olay kazanır).
func (a *App) FolderExclusions() ([]FolderExclusion, error) {
	path, err := folderTracePath()
	if err != nil {
		return []FolderExclusion{}, nil
	}
	return deriveFolderExclusions(readFolderTrace(path)), nil
}

// appendFolderTrace, iz dosyasına tek olay satırı ekler. Dosya 64 KiB'ı
// aşarsa son 200 satır korunur (betikteki iz_kaydi_yaz budamasıyla aynı).
func appendFolderTrace(path, event, yol, source string) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	if data, err := os.ReadFile(path); err == nil && len(data) > 65536 {
		lines := strings.Split(strings.TrimRight(string(data), "\n"), "\n")
		if len(lines) > 200 {
			lines = lines[len(lines)-200:]
		}
		tmp, err := os.CreateTemp(dir, ".klasor-izleri.*")
		if err != nil {
			return err
		}
		tmpName := tmp.Name()
		defer os.Remove(tmpName)
		if _, err := tmp.WriteString(strings.Join(lines, "\n") + "\n"); err != nil {
			tmp.Close()
			return err
		}
		if err := tmp.Close(); err != nil {
			return err
		}
		if err := os.Rename(tmpName, path); err != nil {
			return err
		}
	}
	f, err := os.OpenFile(path, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o644)
	if err != nil {
		return err
	}
	defer f.Close()
	_, err = fmt.Fprintf(f, "%s\t%s\t%s\t%s\n",
		time.Now().Format("2006-01-02 15:04:05"), event, yol, source)
	return err
}

// MarkFolderExcluded, dizini silme önerilerinden hariç işaretler ya da
// işareti kaldırır. İşaret, betiğin öneri taramasına (home_files) girer;
// yalnızca ev dizini altındaki mutlak yollar kabul edilir ve ev dizininin
// kendisi işaretlenemez (tüm taramayı boşaltırdı).
func (a *App) MarkFolderExcluded(path string, excluded bool) error {
	clean := filepath.Clean(path)
	if !filepath.IsAbs(clean) {
		return fmt.Errorf("mutlak yol gerekli: %s", path)
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return fmt.Errorf("ev dizini belirlenemedi: %w", err)
	}
	rel, err := filepath.Rel(filepath.Clean(home), clean)
	if err != nil || rel == "." || rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
		return fmt.Errorf("yalnızca ev dizini altındaki klasörler işaretlenebilir: %s", path)
	}
	tracePath, err := folderTracePath()
	if err != nil {
		return fmt.Errorf("iz dosyası yolu belirlenemedi: %w", err)
	}
	event := "haric-kaldir"
	if excluded {
		event = "haric"
	}
	configWriteMu.Lock()
	defer configWriteMu.Unlock()
	return appendFolderTrace(tracePath, event, clean, "kullanici")
}
