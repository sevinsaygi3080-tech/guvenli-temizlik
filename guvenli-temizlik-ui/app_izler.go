package main

import (
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"syscall"
	"time"
)

// Klasör izleri (klasor-izleri.tsv): betik geri alınan ve kalıcı silinen
// yolları izler; bu dosya hem o kayıtların okunması hem de kullanıcının
// klasör işaretlemesi için ortak yüzeydir.
// Biçim: zaman<TAB>olay<TAB>yol<TAB>kaynak (betikteki iz_kaydi_yaz ile aynı).
//
// Türetme iki bağımsız izlek üzerinde yapılır:
//   - elle işaret: haric / haric-kaldir
//   - geri-alma koruması: geri-alindi / silindi
//
// haric-kaldir iki izleği de sıfırlar (kullanıcının açık "geri al" işareti).
// Böylece elle işaretlenmiş dizindeki bir kalıcı silme, işareti düşürmez;
// buna karşılık geri alma koruması, dizinde dosya kalıcı silinince düşer.
// Dosya olaylarının anahtarı üst dizindir; haric olaylarında yolun kendisi.
// Anahtar ev dizininin kesin alt dizini olmalıdır: evin kendisindeki tek
// dosya olayı tüm ev taramasını gizleyemez.

const folderTraceFileName = "klasor-izleri.tsv"

const (
	traceTrackManual = 1 << iota
	traceTrackRestore
)

const (
	traceKeepWindow    = 100
	traceCompactKiB    = 65536
	traceCompactSuffix = ".lock"
)

// FolderExclusion, silme önerilerinden güncel olarak hariç tutulan bir dizindir:
// elle işareti ya da geri-alma koruması etkin olan dizinler. Source/When,
// etkinliği sağlayan en güncel olayın kaydıdır.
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

// parseFolderTraceLine tek iz satırını ayrıştırır. Yol alanı kırpılmaz:
// adı boşlukla başlayan/biten meşru klasörler bozulmamalıdır (yalnızca CRLF
// artığı düşer). Betikteki awk türetmesi de yolu olduğu gibi kullanır.
func parseFolderTraceLine(line string) (folderTraceEvent, bool) {
	parts := strings.Split(line, "\t")
	if len(parts) < 3 {
		return folderTraceEvent{}, false
	}
	p := strings.TrimSuffix(parts[2], "\r")
	if !filepath.IsAbs(p) {
		return folderTraceEvent{}, false
	}
	ev := folderTraceEvent{
		when:  strings.TrimSpace(parts[0]),
		event: strings.TrimSpace(parts[1]),
		path:  p,
	}
	if len(parts) >= 4 {
		ev.source = strings.TrimSpace(parts[3])
	}
	return ev, true
}

// folderTraceKeyTracks, olayın hariç anahtarını ve dokunduğu izlekleri
// verir. Anahtar, ev dizininin kesin alt dizini değilse olay yok sayılır.
func folderTraceKeyTracks(ev folderTraceEvent, home string) (string, int, bool) {
	var key string
	var tracks int
	switch ev.event {
	case "haric":
		key, tracks = filepath.Clean(ev.path), traceTrackManual
	case "haric-kaldir":
		key, tracks = filepath.Clean(ev.path), traceTrackManual|traceTrackRestore
	case "geri-alindi", "silindi":
		key, tracks = filepath.Dir(ev.path), traceTrackRestore
	default:
		return "", 0, false
	}
	if !filepath.IsAbs(key) || !strings.HasPrefix(key, home+string(filepath.Separator)) {
		return "", 0, false
	}
	return key, tracks, true
}

func traceHome() string {
	home, err := os.UserHomeDir()
	if err != nil {
		return ""
	}
	return filepath.Clean(home)
}

func readFolderTrace(path string) ([]folderTraceEvent, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		if os.IsNotExist(err) {
			return nil, nil
		}
		return nil, err
	}
	var events []folderTraceEvent
	for _, line := range strings.Split(string(data), "\n") {
		if ev, ok := parseFolderTraceLine(line); ok {
			events = append(events, ev)
		}
	}
	return events, nil
}

type traceTrackState struct {
	on  bool
	idx int
	ev  folderTraceEvent
}

// deriveFolderExclusions, olay listesinden etkin hariç dizinleri türetir
// (betik tarafındaki awk ile aynı iki-izlek kuralı).
func deriveFolderExclusions(events []folderTraceEvent) []FolderExclusion {
	home := traceHome()
	manual := map[string]*traceTrackState{}
	restore := map[string]*traceTrackState{}
	for i, ev := range events {
		key, tracks, ok := folderTraceKeyTracks(ev, home)
		if !ok {
			continue
		}
		if tracks&traceTrackManual != 0 {
			manual[key] = &traceTrackState{on: ev.event == "haric", idx: i, ev: ev}
		}
		if tracks&traceTrackRestore != 0 {
			restore[key] = &traceTrackState{on: ev.event == "geri-alindi", idx: i, ev: ev}
		}
	}
	keys := map[string]bool{}
	for k := range manual {
		keys[k] = true
	}
	for k := range restore {
		keys[k] = true
	}
	out := []FolderExclusion{}
	for key := range keys {
		m, r := manual[key], restore[key]
		mOn := m != nil && m.on
		rOn := r != nil && r.on
		if !mOn && !rOn {
			continue
		}
		var win folderTraceEvent
		switch {
		case mOn && rOn:
			if m.idx > r.idx {
				win = m.ev
			} else {
				win = r.ev
			}
		case mOn:
			win = m.ev
		default:
			win = r.ev
		}
		out = append(out, FolderExclusion{Path: key, Source: win.source, When: win.when})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Path < out[j].Path })
	return out
}

// FolderExclusions, silme önerilerinden hariç tutulan dizinleri döndürür
// (geri alınan klasörler + elle işaretlenenler; iki izlek kuralı).
// İz dosyası var ama okunamıyorsa hata döndürülür: okunamayan dosya boş
// liste sanılmamalı, koruma sessizce düşmemelidir.
func (a *App) FolderExclusions() ([]FolderExclusion, error) {
	path, err := folderTracePath()
	if err != nil {
		return nil, err
	}
	events, err := readFolderTrace(path)
	if err != nil {
		return nil, err
	}
	return deriveFolderExclusions(events), nil
}

// compactFolderTrace, büyüyen iz dosyasını etkin durumu koruyarak küçültür:
// her anahtarın her izlekteki son olayı + son traceKeepWindow satır tutulur.
// Böylece eski bir haric/geri-alindi satırı toplu olay gürültüsü arasında
// kaybolup korumayı sessizce düşürmez (betikteki iz_sikistir ile aynı).
func compactFolderTrace(path, home string, data []byte) error {
	text := strings.TrimRight(string(data), "\n")
	if text == "" {
		return nil
	}
	lines := strings.Split(text, "\n")
	keep := map[int]bool{}
	latestM := map[string]int{}
	latestR := map[string]int{}
	for i, line := range lines {
		ev, ok := parseFolderTraceLine(line)
		if !ok {
			continue
		}
		key, tracks, ok := folderTraceKeyTracks(ev, home)
		if !ok {
			continue
		}
		if tracks&traceTrackManual != 0 {
			latestM[key] = i
		}
		if tracks&traceTrackRestore != 0 {
			latestR[key] = i
		}
	}
	for _, idx := range latestM {
		keep[idx] = true
	}
	for _, idx := range latestR {
		keep[idx] = true
	}
	start := len(lines) - traceKeepWindow
	if start < 0 {
		start = 0
	}
	var b strings.Builder
	for i, line := range lines {
		if keep[i] || i >= start {
			b.WriteString(line)
			b.WriteByte('\n')
		}
	}
	tmp, err := os.CreateTemp(filepath.Dir(path), ".klasor-izleri.*")
	if err != nil {
		return err
	}
	tmpName := tmp.Name()
	defer os.Remove(tmpName)
	if _, err := tmp.WriteString(b.String()); err != nil {
		tmp.Close()
		return err
	}
	if err := tmp.Close(); err != nil {
		return err
	}
	return os.Rename(tmpName, path)
}

// appendFolderTrace, iz dosyasına tek olay satırı ekler. Yazma, betikle
// ortak kilit dosyası (flock) altında serileştirilir; budama da kilit
// içinde yapılır, böylece eşzamanlı yazmalar birbirinin olayını ezemez.
// Dosya 0600 ile oluşturulur (yollar diğer yerel kullanıcılardan gizli).
func appendFolderTrace(path, event, yol, source string) error {
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	lockF, err := os.OpenFile(path+traceCompactSuffix, os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		return err
	}
	defer func() {
		unlockErr := syscall.Flock(int(lockF.Fd()), syscall.LOCK_UN)
		closeErr := lockF.Close()
		if unlockErr != nil || closeErr != nil {
			// Kilit dosyası: bırakma/kapanış hatası işlemi etkilemez;
			// tanıtıcı kapanışı kilidi OS katmanında da bırakır.
		}
	}()
	if err := syscall.Flock(int(lockF.Fd()), syscall.LOCK_EX); err != nil {
		return err
	}
	if data, rerr := os.ReadFile(path); rerr == nil && len(data) > traceCompactKiB {
		// Budama başarısız olsa bile ekleme sürer (betikle aynı sözleşme:
		// iz yazımı asıl işi durdurmaz).
		_ = compactFolderTrace(path, traceHome(), data)
	}
	f, err := os.OpenFile(path, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	_, werr := fmt.Fprintf(f, "%s\t%s\t%s\t%s\n",
		time.Now().Format("2006-01-02 15:04:05"), event, yol, source)
	cerr := f.Close()
	if werr != nil {
		return werr
	}
	return cerr
}

// MarkFolderExcluded, dizini silme önerilerinden hariç işaretler ya da
// işareti kaldırır. İşaret, betiğin öneri taramasına (home_files) girer;
// yalnızca ev dizini altındaki mutlak yollar kabul edilir ve ev dizininin
// kendisi işaretlenemez (tüm taramayı boşaltırdı). TSV bozan karakter
// içeren yol reddedilir (betikteki iz_kaydi_yaz ile aynı kural).
func (a *App) MarkFolderExcluded(path string, excluded bool) error {
	clean := filepath.Clean(path)
	if !filepath.IsAbs(clean) {
		return fmt.Errorf("mutlak yol gerekli: %s", path)
	}
	if strings.ContainsAny(clean, "\t\r\n") {
		return fmt.Errorf("yolda sekme/satır sonu olamaz: %s", path)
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
