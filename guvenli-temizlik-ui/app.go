package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"

	runtime "github.com/wailsapp/wails/v2/pkg/runtime"
)

// planSteps are the steps the script can write to a plan file. The other steps
// clean system-wide caches, which the plan format does not cover.
var planSteps = []string{"dup", "big"}

// isPlanStep reports whether step is a file step, which goes through the
// plan/apply flow instead of running directly.
func isPlanStep(step string) bool {
	return slices.Contains(planSteps, step)
}

// errScriptMissing is returned when the UI could not locate the cleanup script,
// which every command needs.
var errScriptMissing = errors.New("guvenli-temizlik.sh bulunamadı. Masaüstü için AppImage'ı çalıştırın ya da .deb/RPM paketini kurun; kaynaktan çalışıyorsanız betiği arayüz ikilisinin yanına koyun.")

// App struct
type App struct {
	ctx        context.Context
	scriptPath string
	planPath   string

	scanCancel cancelSlot
	invCancel  cancelSlot

	// runGate serializes script executions: the script itself allows only
	// one process at a time (flock). A queued call waits its turn instead
	// of surfacing a concurrency error while a background check runs.
	runOnce sync.Once
	runGate chan struct{}
}

// cancelSlot holds the cancel function of one running scan so the UI can
// abort it. The zero value is ready to use.
type cancelSlot struct {
	mu sync.Mutex
	fn context.CancelFunc
}

func (s *cancelSlot) set(fn context.CancelFunc) {
	s.mu.Lock()
	s.fn = fn
	s.mu.Unlock()
}

func (s *cancelSlot) cancel() {
	s.mu.Lock()
	fn := s.fn
	s.mu.Unlock()
	if fn != nil {
		fn()
	}
}

// NewApp creates a new App application struct
func NewApp() *App {
	return &App{}
}

// startup resolves the cleanup script path and reattaches a plan that is still
// waiting to be applied.
func (a *App) startup(ctx context.Context) {
	a.ctx = ctx
	a.pruneStateBudget()
	a.restorePlan()

	a.scriptPath = resolveScriptPath()
}

// resolveScriptPath finds the cleanup script next to the binary or in the
// expected development/distribution locations: relative to the working dir,
// beside the executable, one level up, and three levels up (build/bin).
func resolveScriptPath() string {
	exe, err := os.Executable()
	if err != nil {
		return ""
	}
	candidates := []string{
		filepath.Join("..", "guvenli-temizlik.sh"),
		filepath.Join(filepath.Dir(exe), "guvenli-temizlik.sh"),
		filepath.Join(filepath.Dir(exe), "..", "guvenli-temizlik.sh"),
		filepath.Join(filepath.Dir(exe), "..", "..", "..", "guvenli-temizlik.sh"),
	}
	for _, c := range candidates {
		if abs, err := filepath.Abs(c); err == nil {
			if _, err := os.Stat(abs); err == nil {
				return abs
			}
		}
	}
	return ""
}

// parseScriptVersion extracts SCRIPT_VERSION="x.y.z" from script content.
// The script's SCRIPT_VERSION is the single version source casing keeps
// in sync; the first match wins.
func parseScriptVersion(content string) string {
	for _, line := range strings.Split(content, "\n") {
		line = strings.TrimSpace(line)
		if v, ok := strings.CutPrefix(line, `SCRIPT_VERSION="`); ok {
			if end := strings.Index(v, `"`); end > 0 {
				return v[:end]
			}
		}
	}
	return ""
}

// GetScriptVersion returns the located cleanup script's version (the
// single source of truth). Empty when the script is missing or unreadable.
func (a *App) GetScriptVersion() string {
	if a.scriptPath == "" {
		return ""
	}
	data, err := os.ReadFile(a.scriptPath)
	if err != nil {
		return ""
	}
	return parseScriptVersion(string(data))
}

// shutdown keeps the pending plan so applying can resume after the app is
// closed; only the leftover of an unfinished plan creation is removed.
func (a *App) shutdown(ctx context.Context) {
	if dir, err := planDir(); err == nil {
		os.Remove(filepath.Join(dir, planTempName))
	}
}

// xdgDir resolves an XDG base directory the way the script does: only an
// absolute environment value is honored (relative ones are ignored per the
// XDG spec); otherwise the HOME-relative fallback is used.
func xdgDir(envName string, fallbackElems ...string) (string, error) {
	if v := os.Getenv(envName); filepath.IsAbs(v) {
		return filepath.Clean(v), nil
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return "", err
	}
	if !filepath.IsAbs(home) {
		return "", fmt.Errorf("HOME mutlak yol değil: %q", home)
	}
	return filepath.Join(append([]string{home}, fallbackElems...)...), nil
}

// planDir returns the directory that keeps the pending plan between runs.
func planDir() (string, error) {
	base, err := xdgDir("XDG_STATE_HOME", ".local", "state")
	if err != nil {
		return "", fmt.Errorf("plan dizini bulunamadı: %v", err)
	}
	return filepath.Join(base, "guvenli-temizlik-ui"), nil
}

// restorePlan reattaches the plan left behind by an interrupted apply or by an
// app closed before applying. Applying it resumes where the interruption
// stopped; the script skips paths that are already gone.
func (a *App) restorePlan() {
	dir, err := planDir()
	if err != nil {
		return
	}
	os.Remove(filepath.Join(dir, planTempName))
	path := filepath.Join(dir, planFileName)
	if _, err := os.Stat(path); err != nil {
		return
	}
	a.planPath = path
}

// StepInfo describes a cleanup step for the UI.
type StepInfo struct {
	ID    string `json:"id"`
	Label string `json:"label"`
	// Semantics is the step's deletion semantics (see semantics constants);
	// README'deki silme semantiği matrisiyle aynı kaynak.
	Semantics string `json:"semantics"`
	// LastStatus/LastWhen/LastDetail: adım günlüğündeki son koşum (islem-gunlugu-adimlar.tsv).
	LastStatus string `json:"lastStatus"`
	LastWhen   string `json:"lastWhen"`
	LastDetail string `json:"lastDetail"`
	// Disabled: adım kalıcı atlama listesinde (ATLA); betik bu adımı koşmaz.
	Disabled bool `json:"disabled,omitempty"`
	// DecisionAgeDays: adımın son kullanıcı kararından (kararlar.tsv)
	// bu yana geçen gün; -1 = kayıt yok. Kalıcı kapalı adımda
	// yeniden-inceleme ipucunu besler (ön yüzde skipRecheckHintHTML).
	DecisionAgeDays int64 `json:"decisionAgeDays"`
	// DecisionReason: son "hayır" kararının gerekçe kodu (1..3);
	// 0 = gerekçe belirtilmedi ya da karar kaydı yok. Kod anlamı ön
	// yüzde i18n etiketleriyle verilir (steps.reason*); kod mekanizma
	// adı taşımaz (M7).
	DecisionReason int `json:"decisionReason"`
	// PotentialBytes: en son keşif taramasında bu adıma bağlı noktalarda
	// ölçülen toplam bayt; -1 = ölçüm yok. Kısmi ölçüm eksik sayar
	// (PotentialPartial). Karşı örnek tetikleyicisi (bölüm 15) bunu
	// decisionAgeDays ile birlikte türetir (app_karsi_ornek.go).
	PotentialBytes int64 `json:"potentialBytes"`
	// PotentialPartial: noktalardan biri kısmi ölçüldü; değer eksiktir.
	PotentialPartial bool `json:"potentialPartial,omitempty"`
	// ConditionChanged: karar sonrası taramada ölçülen potansiyel,
	// karar öncesi taramada zaten ölçülmemiş — koşul değişti
	// tetikleyicisi. Hüküm değildir (yalnızca yeniden gözden geçirme
	// önerisi); karar kaydı yoksa asla true olmaz.
	ConditionChanged bool `json:"conditionChanged,omitempty"`
	// LockVerdict/LockMissing: kilitlenme hükmü (14.4) — yalnız kapalı
	// adımda doldurulur; üç koşul birlikte gösterilemezse hüküm
	// "belirlenemiyor" ve eksik koşullar LockMissing'de tek tek durur
	// (app_kilitlenme.go). Açık adımda alanlar boştur.
	LockVerdict string   `json:"lockVerdict,omitempty"`
	LockMissing []string `json:"lockMissing,omitempty"`
}

// Deletion semantics for cleanup steps.
const (
	// SemanticsRedownloadable: cache that is really deleted and re-downloaded/regenerated.
	SemanticsRedownloadable = "yeniden-indirilebilir"
	// SemanticsRealDelete: really deleted and unrecoverable (old logs, expired temp files).
	SemanticsRealDelete = "gerçek-silme"
	// SemanticsCommandRemove: removed through docker/package-manager commands.
	SemanticsCommandRemove = "komut-kaldırma"
	// SemanticsUserFile: user files. Default is PERMANENT deletion (the
	// user's conscious choice; not re-downloadable); with the trash box on
	// the file goes to quarantine instead and is only permanent on empty.
	SemanticsUserFile = "kullanıcı-dosya"
	// SemanticsNeverTouch: protected paths (system dirs, config/state dirs,
	// excluded paths) are measured by inventory but never deleted. Not a
	// selectable step; defined so the matrix has one vocabulary everywhere.
	SemanticsNeverTouch = "asla-dokunulmaz"
)

type CategoryInfo struct {
	ID    string `json:"id"`
	Label string `json:"label"`
}

// GetCategories returns file categories for dup/big filtering.
func (a *App) GetCategories() []CategoryInfo {
	return []CategoryInfo{
		{ID: "belgeler", Label: "Belgeler"},
		{ID: "gorseller", Label: "Görseller"},
		{ID: "arsivler", Label: "Arşivler"},
		{ID: "video", Label: "Video"},
		{ID: "diger", Label: "Diğer"},
	}
}

// stepRunInfo, adım günlüğündeki (islem-gunlugu-adimlar.tsv) tek koşum
// kaydıdır: durum, adım, zaman damgası, ayrıntı. GUI adım kartlarındaki
// "son koşum" bilgisi buradan beslenir.
type stepRunInfo struct {
	Status string // bitti | hata | atlandi | basladi (kesinti)
	When   string // YYYY-MM-DD HH:MM:SS (betik yerel saati)
	Detail string
}

// readStepRuns, adım günlüğünü okuyup adım başına SON terminal olayı (ya da
// kesintide takılı kalan "basladi") döndürür. Bozuk kayıtlar sessizce atlanır;
// günlük yoksa boş harita döner.
// readDecisions, kararlar.tsv'de adım başına SON kararı döndürür:
// son kararı "hayır" olanların zamanları ve (varsa) gerekçe kodları.
// Biçim: zaman<TAB>adım<TAB>evet|hayır[<TAB>gerekçe] — betik
// record_decision 3 alan yazar; 4. alan yalnız GUI gerekçe seçimidir
// (M7). Son karar evet ise adım reddin ardından çalıştırılmıştır;
// güncel kapatma kayıt dışı bir config düzenlemesinden gelmiş
// olmalı ve yaşı/gerekçesi bilinemez — haritalarda yer almaz
// (çağıran -1/0 ile "kayıt yok" sayar).
func readDecisions(path string) (map[string]time.Time, map[string]int) {
	type lastDecision struct {
		when    time.Time
		refusal bool
		reason  int
	}
	last := map[string]lastDecision{}
	f, err := os.Open(path)
	if err != nil {
		return map[string]time.Time{}, map[string]int{}
	}
	defer f.Close()
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 0, 64*1024), 1024*1024)
	for sc.Scan() {
		parts := strings.Split(sc.Text(), "\t")
		if len(parts) < 3 {
			continue
		}
		when, err := time.ParseInLocation("2006-01-02 15:04:05", strings.TrimSpace(parts[0]), time.Local)
		if err != nil {
			continue
		}
		id := strings.TrimSpace(parts[1])
		if cur, ok := last[id]; !ok || !when.Before(cur.when) {
			reason := 0
			if len(parts) > 3 {
				if n, err := strconv.Atoi(strings.TrimSpace(parts[3])); err == nil && n >= 1 && n <= 3 {
					reason = n
				}
			}
			last[id] = lastDecision{when: when, refusal: strings.TrimSpace(parts[2]) == "hayır", reason: reason}
		}
	}
	out := map[string]time.Time{}
	reasons := map[string]int{}
	for id, d := range last {
		if d.refusal {
			out[id] = d.when
			if d.reason > 0 {
				reasons[id] = d.reason
			}
		}
	}
	return out, reasons
}

// readDecisionTimes, readDecisions'in zaman haritasıdır (mevcut
// çağıranlar ve testler için ince sarmalayıcı).
func readDecisionTimes(path string) map[string]time.Time {
	times, _ := readDecisions(path)
	return times
}

// recordDecision, kullanıcı kararını kararlar.tsv'ye ekler (betiğin
// record_decision biçimiyle aynı: zaman<TAB>adım<TAB>evet|hayır;
// gerekçe kodu yalnız "hayır"da 4. alan olarak eklenir, M7).
// GUI adım açma/kapama da bir karardır: M1 yaşı ve karşı örnek
// tetikleyicisi (15) bu kayda dayanır. Yazma, betikle ortak kilit
// dosyası (flock) altında serileştirilir: kabuk budaması ile çakışırsa
// kayıt yitmez. Hata çağırana döner (SetStepSkipped geri alır);
// betiğin etkileşimli yolu kendi en-iyi-çaba sözleşmesini korur.
func recordDecision(stepID string, refusal bool, reason int) error {
	dir, err := scriptStateDir()
	if err != nil {
		return err
	}
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	path := filepath.Join(dir, "kararlar.tsv")
	lockF, err := os.OpenFile(path+".lock", os.O_CREATE|os.O_RDWR, 0o600)
	if err != nil {
		return err
	}
	defer func() {
		unlockErr := syscall.Flock(int(lockF.Fd()), syscall.LOCK_UN)
		closeErr := lockF.Close()
		if unlockErr != nil || closeErr != nil {
			// Kilit dosyası: bırakma/kapanış hatası kaydı etkilemez;
			// tanıtıcı kapanışı kilidi OS katmanında da bırakır.
		}
	}()
	if err := syscall.Flock(int(lockF.Fd()), syscall.LOCK_EX); err != nil {
		return err
	}
	decision := "evet"
	if refusal {
		decision = "hayır"
	}
	line := fmt.Sprintf("%s\t%s\t%s", time.Now().Format("2006-01-02 15:04:05"), stepID, decision)
	if refusal && reason >= 1 && reason <= 3 {
		line += fmt.Sprintf("\t%d", reason)
	}
	line += "\n"
	f, err := os.OpenFile(path, os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o600)
	if err != nil {
		return err
	}
	_, werr := f.WriteString(line)
	if cerr := f.Close(); cerr != nil && werr == nil {
		werr = cerr
	}
	return werr
}

func readStepRuns(path string) map[string]stepRunInfo {
	out := map[string]stepRunInfo{}
	f, err := os.Open(path)
	if err != nil {
		return out
	}
	defer f.Close()
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 0, 64*1024), 1024*1024)
	for sc.Scan() {
		line := sc.Text()
		if strings.HasPrefix(line, "#") {
			continue
		}
		parts := strings.Split(line, "\t")
		for len(parts) < 4 {
			parts = append(parts, "")
		}
		status := strings.TrimSpace(parts[0])
		step := strings.TrimSpace(parts[1])
		when := strings.TrimSpace(parts[2])
		detail := strings.TrimSpace(parts[3])
		switch status {
		case "bitti", "hata", "atlandi":
			out[step] = stepRunInfo{Status: status, When: when, Detail: detail}
		case "basladi":
			// Kesinti olayı: yalnızca adın hiç terminali yoksa kalır; bulunan
			// terminal "basladi"yı ezmemelidir ama yeni koşumun "basladi"sı ezmeli.
			if cur, ok := out[step]; !ok || cur.Status == "basladi" {
				out[step] = stepRunInfo{Status: status, When: when, Detail: detail}
			}
		}
	}
	return out
}

// GetAvailableSteps returns the list of cleanup steps the script supports.
// stepCatalog, betiğin STEP_TABLE kimlikleriyle aynı listedir.
var stepCatalog = []StepInfo{
	{ID: "apt", Label: "APT paket önbelleği", Semantics: SemanticsRedownloadable},
	{ID: "journal", Label: "14 günden eski systemd günlükleri", Semantics: SemanticsRealDelete},
	{ID: "tmpfiles", Label: "Süresi dolmuş geçici dosyalar", Semantics: SemanticsRealDelete},
	{ID: "npm", Label: "NPM indirme önbelleği", Semantics: SemanticsRedownloadable},
	{ID: "docker", Label: "Docker kullanılmayan imajlar ve build cache", Semantics: SemanticsCommandRemove},
	{ID: "pip", Label: "pip ve uv paket önbellekleri", Semantics: SemanticsRedownloadable},
	{ID: "pycache", Label: "Python __pycache__ dizinleri", Semantics: SemanticsRedownloadable},
	{ID: "cache", Label: "Yeniden oluşan kullanıcı önbellekleri", Semantics: SemanticsRedownloadable},
	{ID: "crash", Label: "Çökme raporları", Semantics: SemanticsRealDelete},
	{ID: "coredump", Label: "Çekirdek dökümleri", Semantics: SemanticsRealDelete},
	{ID: "oldlogs", Label: "Eski (rotasyonlu) günlük dosyaları", Semantics: SemanticsRealDelete},
	{ID: "aptlists", Label: "APT paket listeleri", Semantics: SemanticsRedownloadable},
	{ID: "browsercache", Label: "Tarayıcı önbellekleri", Semantics: SemanticsRedownloadable},
	{ID: "dup", Label: "Birebir aynı dosyalar", Semantics: SemanticsUserFile},
	{ID: "big", Label: "Büyük dosyalar", Semantics: SemanticsUserFile},
}

func knownStepID(id string) bool {
	for _, s := range stepCatalog {
		if s.ID == id {
			return true
		}
	}
	return false
}

func (a *App) GetAvailableSteps() []StepInfo {
	infos := make([]StepInfo, len(stepCatalog))
	copy(infos, stepCatalog)
	for i := range infos {
		infos[i].DecisionAgeDays = -1
		infos[i].PotentialBytes = -1
	}
	var decisionTimes map[string]time.Time
	if dir, err := scriptStateDir(); err == nil {
		runs := readStepRuns(filepath.Join(dir, "islem-gunlugu-adimlar.tsv"))
		for i := range infos {
			if r, ok := runs[infos[i].ID]; ok {
				infos[i].LastStatus = r.Status
				infos[i].LastWhen = r.When
				infos[i].LastDetail = r.Detail
			}
		}
		times, reasons := readDecisions(filepath.Join(dir, "kararlar.tsv"))
		decisionTimes = times
		now := time.Now()
		for i := range infos {
			if when, ok := times[infos[i].ID]; ok {
				infos[i].DecisionAgeDays = int64(now.Sub(when).Hours() / 24)
				infos[i].DecisionReason = reasons[infos[i].ID]
			}
		}
	}
	skipped, _ := skippedStepIDs()
	for i := range infos {
		infos[i].Disabled = skipped[infos[i].ID]
	}
	// Karşı örnek tetikleyicisi (15): en son tarama potansiyeli + karar
	// öncesi/sonrası karşılaştırması. Tarama geçmişi yoksa alanlar
	// -1/false kalır (ipucu kurulamaz, M1 davranışı korunur).
	history := loadKesifHistory()
	if len(history) > 0 {
		for i := range infos {
			latest := latestScanStepPotential(history, infos[i].ID)
			infos[i].PotentialBytes = latest.bytes
			infos[i].PotentialPartial = latest.partial
			if when, ok := decisionTimes[infos[i].ID]; ok {
				infos[i].ConditionChanged, _ = conditionChangedForStep(history, infos[i].ID, when.Unix())
			}
		}
	}
	// Kilitlenme hükmü (14.4): yalnız kapalı adımda; türetim saf
	// fonksiyonda (app_kilitlenme.go). Yeni bilgi koşulu tetikleyicinin
	// güçlü hâlidir (karar öncesi ölçülmüş yokluk — newInfoProvenForStep);
	// hasRecord karar haritasının varlığıdır, yaşın işareti değil.
	type lockInput struct {
		when   time.Time
		reason int
		ok     bool
	}
	applyLockInput := func(i int, in lockInput) {
		changed := false
		if in.ok {
			changed = newInfoProvenForStep(history, infos[i].ID, in.when.Unix())
		}
		v, m := lockVerdictForStep(true, in.ok, infos[i].DecisionAgeDays, in.reason, changed)
		infos[i].LockVerdict = v
		infos[i].LockMissing = m
	}
	for i := range infos {
		if infos[i].Disabled {
			when, ok := decisionTimes[infos[i].ID]
			applyLockInput(i, lockInput{when: when, reason: infos[i].DecisionReason, ok: ok})
		}
	}
	// Yarış koruması: karar dosyası okumalar sırasında değiştiyse
	// (adım aç/kapa araya girdiyse) hüküm eski kayda dayanmasın —
	// değişen adımların alanları taze kayıttan yeniden kurulur.
	if dir, err := scriptStateDir(); err == nil {
		times2, reasons2 := readDecisions(filepath.Join(dir, "kararlar.tsv"))
		now2 := time.Now()
		for i := range infos {
			when, ok := decisionTimes[infos[i].ID]
			when2, ok2 := times2[infos[i].ID]
			if ok == ok2 && (!ok || (when.Equal(when2) && infos[i].DecisionReason == reasons2[infos[i].ID])) {
				continue
			}
			if ok2 {
				infos[i].DecisionAgeDays = int64(now2.Sub(when2).Hours() / 24)
				infos[i].DecisionReason = reasons2[infos[i].ID]
				infos[i].ConditionChanged, _ = conditionChangedForStep(history, infos[i].ID, when2.Unix())
			} else {
				infos[i].DecisionAgeDays = -1
				infos[i].DecisionReason = 0
				infos[i].ConditionChanged = false
			}
			if infos[i].Disabled {
				applyLockInput(i, lockInput{when: when2, reason: infos[i].DecisionReason, ok: ok2})
			}
		}
		decisionTimes = times2
	}
	return infos
}

// runScript runs the cleanup script with the given arguments and returns its
// combined output. Non-zero exits keep the output so the UI can show why.
// GUVENLI_TEMIZLIK_UI marks the caller as the app, which the script requires
// before it honours its auto-confirm flag (--evet).
func (a *App) runScript(args ...string) (string, error) {
	return a.runScriptContext(context.Background(), args...)
}

func (a *App) runScriptContext(ctx context.Context, args ...string) (string, error) {
	return a.runScriptContextStream(ctx, nil, args...)
}

func (a *App) lockScript(ctx context.Context) bool {
	a.runOnce.Do(func() { a.runGate = make(chan struct{}, 1) })
	select {
	case a.runGate <- struct{}{}:
		return true
	case <-ctx.Done():
		return false
	}
}

func (a *App) unlockScript() {
	<-a.runGate
}

func (a *App) runScriptContextStream(ctx context.Context, onLine func(string), args ...string) (string, error) {
	if !a.lockScript(ctx) {
		if errors.Is(ctx.Err(), context.Canceled) {
			return "", fmt.Errorf("işlem iptal edildi")
		}
		return "", fmt.Errorf("betik zaman aşımına uğradı")
	}
	defer a.unlockScript()

	cmd := exec.CommandContext(ctx, "bash", append([]string{a.scriptPath}, args...)...)
	// Process group: on cancel/timeout, kill the whole group, not just
	// bash. Grandchildren (find/du/python helpers) inherit the script's
	// flock fd; left orphaned they would keep holding the lock and fail
	// later runs with the concurrency error.
	cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
	cmd.Cancel = func() error {
		if cmd.Process == nil {
			return nil
		}
		return syscall.Kill(-cmd.Process.Pid, syscall.SIGKILL)
	}
	cmd.WaitDelay = 5 * time.Second
	cmd.Env = append(append([]string{}, os.Environ()...), "LANG=C.UTF-8", "GUVENLI_TEMIZLIK_UI=1")

	var output []byte
	var err error
	if onLine == nil {
		output, err = cmd.CombinedOutput()
	} else {
		var buf bytes.Buffer
		pr, pw := io.Pipe()
		cmd.Stdout = io.MultiWriter(&buf, pw)
		cmd.Stderr = io.MultiWriter(&buf, pw)
		if startErr := cmd.Start(); startErr != nil {
			pw.Close()
			pr.Close()
			return "", fmt.Errorf("betik başlatılamadı: %v", startErr)
		}
		done := make(chan struct{})
		go func() {
			defer close(done)
			sc := bufio.NewScanner(pr)
			sc.Buffer(make([]byte, 64*1024), 1024*1024)
			for sc.Scan() {
				onLine(sc.Text())
			}
		}()
		err = cmd.Wait()
		pw.Close()
		<-done
		_ = pr.Close()
		output = buf.Bytes()
	}
	outStr := strings.TrimSpace(string(output))
	if err != nil {
		if errors.Is(ctx.Err(), context.Canceled) {
			return outStr, fmt.Errorf("işlem iptal edildi\n\n%s", outStr)
		}
		if errors.Is(ctx.Err(), context.DeadlineExceeded) {
			return outStr, fmt.Errorf("betik zaman aşımına uğradı\n\n%s", outStr)
		}
		return outStr, fmt.Errorf("betik hata ile bitti: %v\n\n%s", err, outStr)
	}
	return outStr, nil
}

// DryRunCleanup runs the safe cleanup script in dry-run mode.
// If steps is non-empty, only those steps are run via --sadece.
func (a *App) DryRunCleanup(steps []string) (string, error) {
	return a.dryRunCleanupFiltered(steps, nil)
}

// dryRunCleanupFiltered runs dry-run with optional dup/big category filter.
// Unexported: the frontend dry-run never passes categories (yalnizca
// DryRunCleanup yuzeyi Wails'e aciktir); mantik testte dogrudan sinanir.
func (a *App) dryRunCleanupFiltered(steps []string, categories []string) (string, error) {
	if a.scriptPath == "" {
		return "", errScriptMissing
	}

	args := []string{"--dry-run"}
	if clean := cleanSteps(steps); len(clean) > 0 {
		args = append(args, "--sadece", strings.Join(clean, ","))
	}
	if clean := cleanSteps(categories); len(clean) > 0 {
		args = append(args, "--kategori", strings.Join(clean, ","))
	}
	return a.runScript(args...)
}

// CleanStep runs one cleanup step for real (no dry-run). Only system steps are
// allowed: file steps (dup, big) go through the plan/apply flow instead. The
// --evet flag auto-confirms the step's single prompt; the UI gates this behind
// its own confirmation dialog.
func (a *App) CleanStep(step string) (string, error) {
	if a.scriptPath == "" {
		return "", errScriptMissing
	}
	clean := cleanSteps([]string{step})
	if len(clean) == 0 {
		return "", fmt.Errorf("Geçersiz adım: %s", step)
	}
	if isPlanStep(clean[0]) {
		return "", fmt.Errorf("%s adımı plan/uygula akışıyla çalıştırılmalıdır.", clean[0])
	}
	// The script only accepts --evet from the app (see runScript), so the flag
	// cannot be used to run a destructive step silently from a shell.
	return a.runScript("--sadece", clean[0], "--evet")
}

// planPathLimit is how many candidate paths per step the confirmation dialog
// lists. A large-file plan can hold thousands of entries, which the dialog
// summarizes with a count instead.
const planPathLimit = 200

// planFileName is the single plan kept between runs, so an interrupted apply
// can resume instead of starting the review over.
const planFileName = "plan.tsv"

// planTempName is where a new plan is written before it replaces the pending
// one: a half-written plan file is never applied.
const planTempName = "plan-yeni.tsv"

// PlanPart is one step's share of a prepared plan.
type PlanPart struct {
	ID    string   `json:"id"`
	Count int      `json:"count"`
	Bytes int64    `json:"bytes"`
	Paths []string `json:"paths"`
	// Sizes, Paths ile hizalı dosya boyutları (bayt); aynı klasör/big grupları için.
	Sizes []int64 `json:"sizes"`
	// Signals, Paths ile hizalı nötr karar bağlamı (sınıf/yaş/kopya/paket izi).
	Signals []string `json:"signals"`
	// Recs, Paths ile hizalı kısa öneri cümleleri (sil/incele bağlamı).
	Recs []string `json:"recs"`
}

// PlanInfo describes a prepared plan. Applying it deletes exactly these files
// after the script re-verifies each one.
type PlanInfo struct {
	FileCount  int   `json:"fileCount"`
	TotalBytes int64 `json:"totalBytes"`
	// DirCount, uygulamada dosyalar silindikten sonra boş kalırsa kaldırılacak
	// seçili dizinlerin sayısıdır (plan dosyasındaki "# rmdir" satırları).
	DirCount    int      `json:"dirCount"`
	Directories []string `json:"directories"`
	// Missing counts planned files that are already gone, for example after an
	// interrupted apply. They are skipped, not deleted.
	Missing int        `json:"missing"`
	Steps   []PlanPart `json:"steps"`
	Output  string     `json:"output"`
	// Yaşam döngüsü özeti (betiğin plan üstbilgisine yazdığı "# durum" /
	// "# ozet" satırları). Status boşsa plan özet öncesi üretilmiştir.
	Status  string `json:"status"` // yazildi|yarim|uygulandi|eskimis
	Runs    int    `json:"runs"`
	LastRun string `json:"lastRun"`
	Deleted int    `json:"deleted"`
	Stale   int    `json:"stale"`
	Skipped int    `json:"skipped"`
	Failed  int    `json:"failed"`
	// Önceki plana göre fark (betiğin "# fark" üstbilgisi; ilk planda 0).
	DiffAdded        int    `json:"diffAdded"`
	DiffAddedBytes   int64  `json:"diffAddedBytes"`
	DiffRemoved      int    `json:"diffRemoved"`
	DiffRemovedBytes int64  `json:"diffRemovedBytes"`
	DiffChanged      int    `json:"diffChanged"`
	DiffPrevCreated  string `json:"diffPrevCreated"`
	// İşlem günlüğü: kesinti sonrası nerede kaldığı / ne silindi / ne kaldı.
	JournalPath   string `json:"journalPath"`
	JournalStatus string `json:"journalStatus"`
	JournalText   string `json:"journalText"`
	// SnapshotAvailable: kesinti öncesi durum görüntüsü (onceki-durum/) var.
	SnapshotAvailable bool `json:"snapshotAvailable,omitempty"`
}

// BloatSpot is one measured location from the read-only bloat scan.
type BloatSpot struct {
	Path   string `json:"path"`
	Label  string `json:"label"`
	Hint   string `json:"hint"`
	Step   string `json:"step"`
	Bytes  int64  `json:"bytes"`
	Status string `json:"status"`
	// Note marks how the size was obtained: "sudo" when measured with
	// passwordless sudo, empty otherwise. Status "partial" means some
	// subdirectories could not be read, so Bytes understates the spot.
	Note string `json:"note"`
	// Trend is this spot's measured bytes across recent scans, oldest
	// first, current scan last. Empty when there is no usable history.
	Trend []int64 `json:"trend,omitempty"`
	// Mikro büyüme modeli tahmini (app_growth.go): günlük değişim ve
	// son ölçümden +30 gün sonrası öngörülen boyut. Yetersiz geçmişte 0.
	GrowthPerDayBytes int64 `json:"growthPerDayBytes,omitempty"`
	Forecast30dBytes  int64 `json:"forecast30dBytes,omitempty"`
	// Tahmin kuşağı (app_growth.go): varlık üst sınırın gönderilmesiyle
	// gösterilir; alt sınır 0'a kenetlenebilir (omitempty yok).
	ForecastLo30dBytes int64 `json:"forecastLo30dBytes"`
	ForecastHi30dBytes int64 `json:"forecastHi30dBytes,omitempty"`
}

// ScanInfo is the bloat report: what takes space, how much, and the safe next
// step. Nothing is deleted by the scan.
type ScanInfo struct {
	Spots      []BloatSpot `json:"spots"`
	TotalBytes int64       `json:"totalBytes"`
	Output     string      `json:"output"`
	// At is when the restored scan was measured (Unix seconds). Zero for
	// a fresh scan; the caller already knows when it ran.
	At int64 `json:"at,omitempty"`
	// ExtraScanPartial is true when the extra directory scan hit a timeout
	// or read error, so large directories outside the fixed list may be
	// missing from Spots.
	ExtraScanPartial bool `json:"extraScanPartial,omitempty"`
	// PrevSpots/PrevAt are the previous scan from the state cache, so the
	// UI can show per-spot deltas. Empty/zero on the first scan.
	PrevSpots []BloatSpot `json:"prevSpots"`
	PrevAt    int64       `json:"prevAt"`
}

// InventoryDir is one level-1 directory total from the persistent inventory:
// how much disk space the tracked files under it take, and how that changed
// since the previous snapshot.
type InventoryDir struct {
	Path           string `json:"path"`
	DiskBytes      int64  `json:"diskBytes"`
	Bytes          int64  `json:"bytes"`
	Count          int    `json:"count"`
	DeltaDiskBytes *int64 `json:"deltaDiskBytes"`
	PrevDiskBytes  int64  `json:"prevDiskBytes"`
}

// InventoryFile is one large tracked file with its age, category and the
// inventory labels (korumali/cache/eski/sparse). Labels are informational:
// deletion still goes through the big/dup plan flow.
type InventoryFile struct {
	Path           string   `json:"path"`
	Bytes          int64    `json:"bytes"`
	DiskBytes      int64    `json:"diskBytes"`
	AgeDays        int64    `json:"ageDays"`
	Category       string   `json:"category"`
	Labels         []string `json:"labels"`
	DeltaDiskBytes *int64   `json:"deltaDiskBytes"`
}

// InventoryGrowFile is one tracked file that grew since the previous
// snapshot. The UI can turn picked growers into a plan; applying still
// re-verifies every path through the script.
type InventoryGrowFile struct {
	Path           string `json:"path"`
	DeltaDiskBytes int64  `json:"deltaDiskBytes"`
	DiskBytes      int64  `json:"diskBytes"`
	OldDiskBytes   int64  `json:"oldDiskBytes"`
}

// InventoryChanges summarises the diff against the previous snapshot.
type InventoryChanges struct {
	HasPrevious      bool   `json:"hasPrevious"`
	DeltaDiskBytes   *int64 `json:"deltaDiskBytes"`
	NewCount         int    `json:"newCount"`
	DisappearedCount int    `json:"disappearedCount"`
	MovedCount       int    `json:"movedCount"`
	GrownCount       int    `json:"grownCount"`
	ShrunkCount      int    `json:"shrunkCount"`
	UnchangedCount   int    `json:"unchangedCount"`
}

// InventoryPoint is one archived snapshot in the growth trend: when it was
// taken and the tracked-files disk total at that time.
type InventoryPoint struct {
	CreatedEpoch   int64 `json:"createdEpoch"`
	TotalDiskBytes int64 `json:"totalDiskBytes"`
	Complete       bool  `json:"complete"`
}

// InventoryFS is the home filesystem's totals from statvfs.
type InventoryFS struct {
	TotalBytes     int64 `json:"totalBytes"`
	AvailableBytes int64 `json:"availableBytes"`
	UsedBytes      int64 `json:"usedBytes"`
}

// InventoryOpenDeleted is one unlinked-but-open file holding space.
type InventoryOpenDeleted struct {
	Path      string `json:"path"`
	SizeBytes int64  `json:"sizeBytes"`
	PID       string `json:"pid"`
	Command   string `json:"command"`
}

// InventoryInfo is the persistent space-tracking report (--envanter):
// directory rollups, largest files and growth since the last snapshot.
// The scan writes only its own state file; nothing is deleted.
type InventoryInfo struct {
	Complete           bool                   `json:"complete"`
	PreviousSnapshot   bool                   `json:"previousSnapshot"`
	TrackedFiles       int                    `json:"trackedFiles"`
	TotalDiskBytes     int64                  `json:"totalDiskBytes"`
	TotalApparentBytes int64                  `json:"totalApparentBytes"`
	Dirs               []InventoryDir         `json:"dirs"`
	TopFiles           []InventoryFile        `json:"topFiles"`
	Growing            []InventoryGrowFile    `json:"growing"`
	Changes            InventoryChanges       `json:"changes"`
	History            []InventoryPoint       `json:"history"`
	Filesystem         *InventoryFS           `json:"filesystem"`
	OpenDeleted        []InventoryOpenDeleted `json:"openDeleted"`
	OpenDeletedBytes   int64                  `json:"openDeletedBytes"`
	Output             string                 `json:"output"`
}

// CreatePlan writes a plan for the selected file steps; nothing is deleted.
// The plan is kept in a private temporary directory until it is applied or
// replaced.
func (a *App) CreatePlan(steps []string) (PlanInfo, error) {
	return a.CreatePlanFiltered(steps, nil)
}

// CreatePlanFiltered writes a plan for selected file steps with optional category filter.
func (a *App) CreatePlanFiltered(steps []string, categories []string) (PlanInfo, error) {
	if a.scriptPath == "" {
		return PlanInfo{}, errScriptMissing
	}

	selected := cleanSteps(steps)
	var wanted []string
	for _, id := range planSteps {
		if slices.Contains(selected, id) {
			wanted = append(wanted, id)
		}
	}
	if len(wanted) == 0 {
		return PlanInfo{}, fmt.Errorf("Plan yalnızca dosya adımlarını kapsar (%s); bunlardan en az birini seçin.", strings.Join(planSteps, ", "))
	}

	dir, err := planDir()
	if err != nil {
		return PlanInfo{}, err
	}
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return PlanInfo{}, fmt.Errorf("plan dizini oluşturulamadı: %v", err)
	}
	a.discardPlan()
	planPath := filepath.Join(dir, planFileName)
	tempPath := filepath.Join(dir, planTempName)
	os.Remove(tempPath)

	args := []string{"--plan", tempPath, "--sadece", strings.Join(wanted, ",")}
	if clean := cleanSteps(categories); len(clean) > 0 {
		args = append(args, "--kategori", strings.Join(clean, ","))
	}
	out, err := a.runScript(args...)
	if err != nil {
		os.Remove(tempPath)
		return PlanInfo{Output: out}, err
	}

	info, err := readPlan(tempPath)
	info.Output = out
	if err != nil {
		os.Remove(tempPath)
		return info, err
	}

	// Plan ancak tamamlanınca yerine konur: yarıda kalan bir yazım hiçbir
	// zaman uygulanmaz, önceki bekleyen plan da bozulmaz.
	if err := os.Rename(tempPath, planPath); err != nil {
		os.Remove(tempPath)
		return info, fmt.Errorf("plan dosyası yerine konamadı: %v", err)
	}

	a.planPath = planPath
	return info, nil
}

// CreatePlanFromPaths writes a plan (as the "big" step) for specific files or
// directories, e.g. inventory growers or folder-browser picks in the UI. A
// directory is expanded recursively: regular files become snapshot rows and the
// directory itself is recorded as a "# rmdir" comment, so apply removes it with
// rmdir only after it is empty. Symlinks are never followed or planned.
// Snapshots come from the same safe-delete helper the script uses, so --apply
// re-verifies each file exactly as for script-generated plans. Nothing is
// deleted here; paths outside HOME and unsupported entries are skipped.
func (a *App) CreatePlanFromPaths(paths []string) (PlanInfo, error) {
	if a.scriptPath == "" {
		return PlanInfo{}, errScriptMissing
	}
	home, err := os.UserHomeDir()
	if err != nil || !filepath.IsAbs(home) {
		return PlanInfo{}, fmt.Errorf("ev dizini bulunamadı: %v", err)
	}
	home = filepath.Clean(home)
	helper := filepath.Join(filepath.Dir(a.scriptPath), "guvenli-temizlik-safe-delete.py")

	seen := make(map[string]bool)
	fileSeen := make(map[string]bool)
	dirSeen := make(map[string]bool)
	var rows, dirs []string
	snapshotRow := func(p string) {
		if fileSeen[p] {
			return
		}
		fileSeen[p] = true
		out, err := exec.Command("python3", helper, "snapshot", home, p).Output()
		if err != nil {
			return
		}
		snapshot := strings.TrimSpace(string(out))
		if len(strings.Split(snapshot, "\t")) != 8 {
			return
		}
		rows = append(rows, "big\t-\t"+p+"\t"+snapshot)
	}
	addDir := func(p string) {
		if !dirSeen[p] {
			dirSeen[p] = true
			dirs = append(dirs, p)
		}
	}
	for _, p := range paths {
		p = strings.TrimSpace(p)
		if p == "" || strings.ContainsAny(p, "\t\n") {
			continue
		}
		if !filepath.IsAbs(p) {
			p = filepath.Join(home, p)
		}
		p = filepath.Clean(p)
		rel, rerr := filepath.Rel(home, p)
		if rerr != nil || rel == "." || rel == ".." ||
			strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
			continue
		}
		if seen[p] {
			continue
		}
		seen[p] = true
		info, err := os.Lstat(p)
		if err != nil {
			continue
		}
		switch {
		case info.IsDir():
			_ = filepath.WalkDir(p, func(path string, d os.DirEntry, werr error) error {
				if werr != nil {
					return nil
				}
				if d.Type()&os.ModeSymlink != 0 {
					return nil
				}
				if d.IsDir() {
					addDir(path)
					return nil
				}
				if d.Type().IsRegular() {
					snapshotRow(path)
				}
				return nil
			})
		case info.Mode().IsRegular():
			snapshotRow(p)
		}
	}
	if len(rows) == 0 && len(dirs) == 0 {
		return PlanInfo{}, fmt.Errorf("Plana alınacak geçerli dosya ya da klasör yok.")
	}
	slices.SortFunc(dirs, func(x, y string) int {
		dx := strings.Count(x, string(filepath.Separator))
		dy := strings.Count(y, string(filepath.Separator))
		if dx != dy {
			return dy - dx
		}
		return strings.Compare(y, x)
	})

	dir, err := planDir()
	if err != nil {
		return PlanInfo{}, err
	}
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return PlanInfo{}, fmt.Errorf("plan dizini oluşturulamadı: %v", err)
	}
	a.discardPlan()
	planPath := filepath.Join(dir, planFileName)
	tempPath := filepath.Join(dir, planTempName)
	os.Remove(tempPath)

	var b strings.Builder
	b.WriteString("# guvenli-temizlik plan v1\n")
	b.WriteString("home\t" + home + "\n")
	b.WriteString("created\t" + time.Now().Format("2006-01-02 15:04:05") + "\n")
	for _, r := range rows {
		b.WriteString(r + "\n")
	}
	for _, d := range dirs {
		b.WriteString("# rmdir\t" + d + "\n")
	}
	if err := os.WriteFile(tempPath, []byte(b.String()), 0o600); err != nil {
		return PlanInfo{}, fmt.Errorf("plan yazılamadı: %v", err)
	}
	info, err := readPlan(tempPath)
	if err != nil {
		os.Remove(tempPath)
		return info, err
	}
	if err := os.Rename(tempPath, planPath); err != nil {
		os.Remove(tempPath)
		return info, fmt.Errorf("plan dosyası yerine konamadı: %v", err)
	}
	a.planPath = planPath
	return info, nil
}

// ExcludePlanPaths rewrites the pending plan without the excluded paths.
// The script re-verifies each path on apply; changed/missing ones are skipped.
func (a *App) ExcludePlanPaths(excluded []string) (PlanInfo, error) {
	if a.planPath == "" {
		return PlanInfo{}, fmt.Errorf("Uygulanacak plan yok.")
	}
	if len(excluded) == 0 {
		return readPlan(a.planPath)
	}
	ex := make(map[string]bool, len(excluded))
	for _, p := range excluded {
		ex[p] = true
	}
	planPath := a.planPath
	f, err := os.Open(planPath)
	if err != nil {
		return PlanInfo{}, err
	}
	defer f.Close()
	dir := filepath.Dir(planPath)
	tmp, err := os.CreateTemp(dir, "plan-*.tsv")
	if err != nil {
		return PlanInfo{}, err
	}
	tmpName := tmp.Name()
	w := bufio.NewWriter(tmp)
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		line := sc.Text()
		if strings.HasPrefix(line, "# rmdir\t") {
			if !ex[strings.TrimPrefix(line, "# rmdir\t")] {
				w.WriteString(line + "\n")
			}
			continue
		}
		fields := strings.Split(line, "\t")
		// Candidate lines have 11+ fields. Shorter lines are the plan header
		// (comment, home, created), which --apply requires: keep them as-is
		// or the rewritten plan would be rejected as invalid.
		if len(fields) < 11 {
			w.WriteString(line + "\n")
			continue
		}
		if !ex[fields[2]] {
			w.WriteString(line + "\n")
		}
	}
	if err := sc.Err(); err != nil {
		tmp.Close()
		os.Remove(tmpName)
		return PlanInfo{}, err
	}
	if err := w.Flush(); err != nil {
		tmp.Close()
		os.Remove(tmpName)
		return PlanInfo{}, err
	}
	if err := tmp.Close(); err != nil {
		os.Remove(tmpName)
		return PlanInfo{}, err
	}
	if err := os.Rename(tmpName, planPath); err != nil {
		os.Remove(tmpName)
		return PlanInfo{}, err
	}
	return readPlan(planPath)
}

// ApplyPlan deletes the files of the pending plan. The script re-checks every
// path before deleting it, so paths changed since planning are skipped, and
// paths deleted by an earlier, interrupted apply are skipped too. A failed or
// interrupted apply keeps the plan, so applying again resumes where it stopped.
func (a *App) ApplyPlan() (string, error) {
	if a.planPath == "" {
		return "", fmt.Errorf("Uygulanacak plan yok. Önce plan oluşturun.")
	}
	if _, err := os.Stat(a.planPath); err != nil {
		a.discardPlan()
		return "", fmt.Errorf("Bekleyen plan dosyası bulunamadı; planı yeniden oluşturun.")
	}

	out, err := a.runScript("--apply", a.planPath)
	if err != nil {
		// Hata ya da kesinti: plan silinmez, aynı planla yeniden
		// denenebilir; betik silinmiş yolları atlar.
		return out, err
	}
	a.discardPlan()
	return out, nil
}

// PendingPlan returns the plan that is still waiting to be applied, for example
// after an interrupted apply or an app closed before applying. It is empty when
// there is none; a plan whose files are all gone is dropped.
func (a *App) PendingPlan() (PlanInfo, error) {
	if a.planPath == "" {
		return PlanInfo{}, nil
	}
	info, err := readPlan(a.planPath)
	if err != nil {
		a.discardPlan()
		return PlanInfo{}, err
	}
	if info.FileCount == 0 && info.DirCount == 0 {
		a.discardPlan()
		return PlanInfo{}, nil
	}
	if info.Status != "" {
		info.Output = fmt.Sprintf("Plan durumu: %s (son koşu %s, %d. koşu: %d silinen, %d eski, %d atlanan, %d hatalı). Bekleyen: %d dosya; “Uygula” kaldığı yerden devam eder, silinmiş/değişmiş dosyalar atlanır.", info.Status, info.LastRun, info.Runs, info.Deleted, info.Stale, info.Skipped, info.Failed, info.FileCount)
	} else if info.FileCount == 0 {
		info.Output = fmt.Sprintf("Yarım kalan plan: %d dizin. Uygulama kaldığı yerden devam eder; boşalmayan dizinler atlanır.", info.DirCount)
	} else {
		info.Output = fmt.Sprintf("Yarım kalan plan: %d dosya. Uygulama kaldığı yerden devam eder; silinmiş dosyalar atlanır.", info.FileCount)
	}
	if info.JournalText != "" && (info.JournalStatus == "suruyor" || info.Status == "yarim" || info.JournalStatus == "yarim") {
		info.Output += "\n\nİşlem günlüğü (kesinti/son koşu):\n" + info.JournalText
	}
	return info, nil
}

// DiscardPlan drops the pending plan, for example when the step selection
// changed and the prepared plan no longer matches what the user asked for.
func (a *App) DiscardPlan() {
	a.discardPlan()
}

// ScanBloat measures the known space hogs and returns them ranked by size,
// largest first. The scan is read-only: it does not delete or move anything.
func (a *App) ScanBloat() (ScanInfo, error) {
	return a.scanBloat(true)
}

// ScanBloatNoHistory is the post-clean refresh: it re-measures and shows
// fresh sizes, but does not append to the scan history. Auto-refreshes
// seconds apart would otherwise push real earlier scans out of the
// 12-scan trend window when several spots are cleaned one after another.
func (a *App) ScanBloatNoHistory() (ScanInfo, error) {
	return a.scanBloat(false)
}

// runJSONReport runs the script with args plus --json <temp-file> and
// returns the script output and the report bytes. The temp-file lifecycle
// (create, close so the script can write, remove) is shared by the kesif,
// package and inventory report flows; etiket prefixes error messages
// ("tarama raporu …", "paket raporu …", …).
func (a *App) runJSONReport(ctx context.Context, onLine func(string), etiket string, args ...string) (string, []byte, error) {
	tmp, err := os.CreateTemp("", "guvenli-temizlik-"+etiket+"-*.json")
	if err != nil {
		return "", nil, fmt.Errorf("%s raporu için geçici dosya oluşturulamadı: %v", etiket, err)
	}
	reportPath := tmp.Name()
	tmp.Close()
	defer os.Remove(reportPath)

	out, err := a.runScriptContextStream(ctx, onLine, append(args, "--json", reportPath)...)
	if err != nil {
		return out, nil, err
	}
	data, err := os.ReadFile(reportPath)
	if err != nil {
		return out, nil, fmt.Errorf("%s raporu okunamadı: %v", etiket, err)
	}
	return out, data, nil
}

func (a *App) scanBloat(record bool) (ScanInfo, error) {
	if a.scriptPath == "" {
		return ScanInfo{}, errScriptMissing
	}

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Minute)
	defer cancel()
	a.scanCancel.set(cancel)
	defer a.scanCancel.set(nil)
	out, data, err := a.runJSONReport(ctx, func(line string) {
		if !strings.HasPrefix(line, "KESIF_PROGRESS ") {
			return
		}
		if a.ctx != nil {
			runtime.EventsEmit(a.ctx, "kesif:progress", strings.TrimPrefix(line, "KESIF_PROGRESS "))
		}
	}, "tarama", "--kesif")
	if err != nil {
		return ScanInfo{Output: out}, err
	}
	var report struct {
		TotalBytes       int64       `json:"total_bytes"`
		Spots            []BloatSpot `json:"spots"`
		ExtraScanPartial bool        `json:"extra_scan_partial"`
	}
	if err := json.Unmarshal(data, &report); err != nil {
		return ScanInfo{Output: out}, fmt.Errorf("tarama raporu çözümlenemedi: %v", err)
	}
	history := loadKesifHistory()
	var prevSpots []BloatSpot
	var prevAt int64
	if len(history) > 0 {
		prevSpots = history[len(history)-1].Spots
		prevAt = history[len(history)-1].AtUnix
	}
	scanAt := time.Now().Unix()
	for i := range report.Spots {
		pts := kesifTrendPoints(history, report.Spots[i], scanAt)
		report.Spots[i].Trend = trendValues(pts)
		if f, ok := fitGrowth(pts); ok {
			report.Spots[i].GrowthPerDayBytes = f.perDayBytes
			report.Spots[i].Forecast30dBytes = f.in30dBytes
			report.Spots[i].ForecastLo30dBytes = f.bandLoBytes
			report.Spots[i].ForecastHi30dBytes = f.bandHiBytes
		}
	}
	// Cache the current scan (without nested trend series) and keep only
	// the most recent kesifHistoryMax scans for per-spot trends. The
	// post-clean refresh (record=false) skips the cache: it reuses the
	// existing history for trends/deltas but must not fill it.
	cached := make([]BloatSpot, len(report.Spots))
	copy(cached, report.Spots)
	for i := range cached {
		cached[i].Trend = nil
		cached[i].GrowthPerDayBytes = 0
		cached[i].Forecast30dBytes = 0
		cached[i].ForecastLo30dBytes = 0
		cached[i].ForecastHi30dBytes = 0
	}
	if record {
		at := time.Now().Unix()
		history = append(history, kesifCacheEntry{AtUnix: at, Spots: cached, ExtraPartial: report.ExtraScanPartial})
		if len(history) > kesifHistoryMax {
			history = history[len(history)-kesifHistoryMax:]
		}
		saveKesifHistory(history)
		// Mirror into the timer's TSV: --kesif-zamanla then compares
		// against this scan instead of an older timer-only baseline, so
		// both sides tell the same story.
		writeKesifTSV(kesifCacheEntry{AtUnix: at, Spots: cached})
	}
	return ScanInfo{Spots: report.Spots, TotalBytes: report.TotalBytes, Output: out, ExtraScanPartial: report.ExtraScanPartial, PrevSpots: prevSpots, PrevAt: prevAt}, nil
}

// LastKesif returns the most recent stored bloat scan, so the window can show
// the last result at startup without running a new scan. Spots carry trends
// and deltas against the scan before the last one. Read-only: nothing is
// written. An empty ScanInfo means no stored scan exists yet.
func (a *App) LastKesif() (ScanInfo, error) {
	history := loadKesifHistory()
	if len(history) == 0 {
		return ScanInfo{}, nil
	}
	last := history[len(history)-1]
	spots := make([]BloatSpot, len(last.Spots))
	copy(spots, last.Spots)
	var total int64
	for i := range spots {
		pts := kesifTrendPoints(history[:len(history)-1], spots[i], last.AtUnix)
		spots[i].Trend = trendValues(pts)
		if f, ok := fitGrowth(pts); ok {
			spots[i].GrowthPerDayBytes = f.perDayBytes
			spots[i].Forecast30dBytes = f.in30dBytes
			spots[i].ForecastLo30dBytes = f.bandLoBytes
			spots[i].ForecastHi30dBytes = f.bandHiBytes
		}
		if spotMeasured(spots[i]) {
			total += spots[i].Bytes
		}
	}
	var prevSpots []BloatSpot
	var prevAt int64
	if len(history) > 1 {
		prevSpots = history[len(history)-2].Spots
		prevAt = history[len(history)-2].AtUnix
	}
	return ScanInfo{Spots: spots, TotalBytes: total, At: last.AtUnix, ExtraScanPartial: last.ExtraPartial, PrevSpots: prevSpots, PrevAt: prevAt}, nil
}

// CancelScanBloat aborts a running scan, if any. The script process is
// killed through its context and ScanBloat returns a cancellation error.
func (a *App) CancelScanBloat() {
	a.scanCancel.cancel()
}

// CancelScanInventory aborts a running inventory scan, if any.
func (a *App) CancelScanInventory() {
	a.invCancel.cancel()
}

// kesifCacheFile stores recent scans in the state directory so the UI can
// show per-spot deltas since the last scan and trends across scans.
// Format: {"version":2,"scans":[{"at":…,"spots":[…]}]} (newest last,
// capped at kesifHistoryMax). No released version ever wrote a v1
// single-scan file, so there is no legacy reader to maintain.
const kesifCacheFile = "kesif-son.json"

const kesifHistoryMax = 12

type kesifCacheEntry struct {
	AtUnix       int64       `json:"at"`
	Spots        []BloatSpot `json:"spots"`
	ExtraPartial bool        `json:"extraPartial,omitempty"`
}

type kesifCacheV2 struct {
	Version int               `json:"version"`
	Scans   []kesifCacheEntry `json:"scans"`
}

func spotMeasured(s BloatSpot) bool {
	return s.Status == "ok" || s.Status == "partial"
}

// kesifTrendPoints collects the spot's comparable measurements across the
// stored scans (oldest first) plus the current one at currentAt, skipping
// scans where the spot was missing, unmeasured, or measured at a different
// completeness (ok vs partial): a partial total next to a full one would
// fake a rise or a dip. Nil when the current scan is unmeasured or no
// comparable history exists. The same series feeds both the sparkline
// (trendValues) and the growth model (app_growth.go).
func kesifTrendPoints(history []kesifCacheEntry, current BloatSpot, currentAt int64) []growthPoint {
	if !spotMeasured(current) {
		return nil
	}
	var points []growthPoint
	for _, entry := range history {
		for _, s := range entry.Spots {
			if s.Path == current.Path && s.Status == current.Status && spotMeasured(s) {
				points = append(points, growthPoint{atUnix: entry.AtUnix, bytes: s.Bytes})
				break
			}
		}
	}
	points = append(points, growthPoint{atUnix: currentAt, bytes: current.Bytes})
	if len(points) < 2 {
		return nil
	}
	return points
}

func trendValues(points []growthPoint) []int64 {
	if points == nil {
		return nil
	}
	values := make([]int64, len(points))
	for i, p := range points {
		values[i] = p.bytes
	}
	return values
}

func loadKesifHistory() []kesifCacheEntry {
	// JSON format (kesif-son.json) is the single source of truth for the UI's
	// 12-scan trend history. The timer's TSV (kesif-son.tsv) is the timer's own
	// format; it is merged into the JSON history via mergeKesifTimerSnapshot() so
	// that a scan performed by either the UI or the CLI is visible to both sides.
	dir, err := planDir()
	if err != nil {
		return mergeKesifTimerSnapshot(nil)
	}
	data, err := os.ReadFile(filepath.Join(dir, kesifCacheFile))
	if err != nil {
		return mergeKesifTimerSnapshot(nil)
	}
	var history []kesifCacheEntry
	var v2 kesifCacheV2
	if err := json.Unmarshal(data, &v2); err == nil && v2.Version == 2 {
		history = v2.Scans
	}
	history = mergeKesifTimerSnapshot(history)
	fillSpotSteps(history)
	return history
}

func saveKesifHistory(history []kesifCacheEntry) {
	dir, err := planDir()
	if err != nil {
		return
	}
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return
	}
	history = pruneKesifHistoryForBudget(history, (&App{}).durumAyarlari(), time.Now().Unix())
	data, err := json.Marshal(kesifCacheV2{Version: 2, Scans: history})
	if err != nil {
		return
	}
	tmp := filepath.Join(dir, kesifCacheFile+".tmp")
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return
	}
	_ = os.Rename(tmp, filepath.Join(dir, kesifCacheFile))
}

// scriptStateDir is the script's own state directory. The timer
// (--kesif-zamanla) writes its last scan there as kesif-son.tsv; the UI
// keeps its 12-scan trend history separately under planDir(). The two are
// bridged so a scan made by either side is visible to the other.
func scriptStateDir() (string, error) {
	base, err := xdgDir("XDG_STATE_HOME", ".local", "state")
	if err != nil {
		return "", err
	}
	return filepath.Join(base, "guvenli-temizlik"), nil
}

func kesifTSVPath() (string, error) {
	dir, err := scriptStateDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(dir, "kesif-son.tsv"), nil
}

// readKesifTSV parses the timer's last-scan snapshot. It returns a zero
// entry when the file is missing or unreadable. The "eski" status marks a
// value carried forward from an earlier scan (not measured this run); it is
// kept as a spot so the UI knows the timer still tracks that path, but it
// does not count as a fresh measurement for trends.
func readKesifTSV() kesifCacheEntry {
	path, err := kesifTSVPath()
	if err != nil {
		return kesifCacheEntry{}
	}
	f, err := os.Open(path)
	if err != nil {
		return kesifCacheEntry{}
	}
	defer f.Close()
	var entry kesifCacheEntry
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		line := sc.Text()
		if strings.HasPrefix(line, "#at\t") {
			if v, err := strconv.ParseInt(strings.TrimPrefix(line, "#at\t"), 10, 64); err == nil {
				entry.AtUnix = v
			}
			continue
		}
		if strings.HasPrefix(line, "#") || line == "" {
			continue
		}
		parts := strings.SplitN(line, "\t", 3)
		if len(parts) != 3 {
			continue
		}
		bytes, err := strconv.ParseInt(parts[1], 10, 64)
		if err != nil {
			continue
		}
		entry.Spots = append(entry.Spots, BloatSpot{Path: parts[0], Bytes: bytes, Status: parts[2]})
	}
	if err := sc.Err(); err != nil || entry.AtUnix <= 0 || len(entry.Spots) == 0 {
		return kesifCacheEntry{}
	}
	return entry
}

// mergeKesifTimerSnapshot folds the timer's last TSV snapshot into the UI
// history when it is newer than the latest entry (a timer run happened after
// the last UI scan). Equal timestamps are treated as the same scan to avoid
// double-counting when the UI itself just wrote the TSV.
func mergeKesifTimerSnapshot(history []kesifCacheEntry) []kesifCacheEntry {
	snap := readKesifTSV()
	if snap.AtUnix <= 0 || len(snap.Spots) == 0 {
		return history
	}
	latest := int64(0)
	for _, e := range history {
		if e.AtUnix > latest {
			latest = e.AtUnix
		}
		if e.AtUnix == snap.AtUnix {
			return history
		}
	}
	if snap.AtUnix < latest {
		// Older than what we already have: keep history as the richer source.
		return history
	}
	history = append(history, snap)
	if len(history) > kesifHistoryMax {
		history = history[len(history)-kesifHistoryMax:]
	}
	return history
}

// writeKesifTSV mirrors a UI scan into the timer's TSV so --kesif-zamanla
// compares against the latest measurement regardless of which side produced
// it. Only measured (ok/partial) known spots are written, matching the
// timer's own kesif_rows filter; extra dirs and non-measured spots are
// excluded. Unmeasured known spots that existed in the previous TSV are
// carried forward as "eski" (same rule as kesif_snapshot_isle) so a partial
// UI scan does not erase the timer's baseline.
func writeKesifTSV(entry kesifCacheEntry) {
	path, err := kesifTSVPath()
	if err != nil {
		return
	}
	dir := filepath.Dir(path)
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return
	}
	prev := readKesifTSV()
	measured := map[string]struct{}{}
	for _, s := range entry.Spots {
		if s.Path == "" || s.Label == "Listede olmayan büyük dizin" {
			continue
		}
		if s.Status == "ok" || s.Status == "partial" {
			measured[s.Path] = struct{}{}
		}
	}
	var carried []BloatSpot
	for _, s := range prev.Spots {
		if _, ok := measured[s.Path]; ok {
			continue
		}
		if s.Status == "ok" || s.Status == "partial" || s.Status == "eski" {
			carried = append(carried, BloatSpot{Path: s.Path, Bytes: s.Bytes, Status: "eski"})
		}
	}
	var b strings.Builder
	fmt.Fprintf(&b, "# guvenli-temizlik kesif-tsv v1\n")
	fmt.Fprintf(&b, "#at\t%d\n", entry.AtUnix)
	for _, s := range entry.Spots {
		if s.Path == "" || s.Label == "Listede olmayan büyük dizin" {
			continue
		}
		if s.Status != "ok" && s.Status != "partial" {
			continue
		}
		fmt.Fprintf(&b, "%s\t%d\t%s\n", s.Path, s.Bytes, s.Status)
	}
	for _, s := range carried {
		fmt.Fprintf(&b, "%s\t%d\t%s\n", s.Path, s.Bytes, s.Status)
	}
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, []byte(b.String()), 0o600); err != nil {
		return
	}
	_ = os.Rename(tmp, path)
}

// OpenFolder opens a directory (or the parent directory of a file) in the
// system file manager. Absolute paths are accepted as before; home-relative
// paths (as produced by the inventory browser) are resolved under HOME and
// must stay inside it. No shell is involved, so a crafted path cannot
// execute anything.
func (a *App) OpenFolder(path string) error {
	clean := filepath.Clean(strings.TrimSpace(path))
	if clean == "" || clean == "." {
		home, err := os.UserHomeDir()
		if err != nil {
			return fmt.Errorf("ev dizini bulunamadı: %v", err)
		}
		clean = home
	} else if !filepath.IsAbs(clean) {
		home, err := os.UserHomeDir()
		if err != nil {
			return fmt.Errorf("ev dizini bulunamadı: %v", err)
		}
		home, err = filepath.EvalSymlinks(home)
		if err != nil {
			return err
		}
		if strings.Contains(clean, "..") {
			return fmt.Errorf("geçersiz yol: %s", path)
		}
		clean = filepath.Join(home, clean)
		rel, err := filepath.Rel(home, clean)
		if err != nil || rel == ".." || strings.HasPrefix(rel, ".."+string(os.PathSeparator)) {
			return fmt.Errorf("ev dizini dışına açılamaz: %s", path)
		}
	}
	info, err := os.Stat(clean)
	if err != nil {
		return fmt.Errorf("yol açılamadı: %v", err)
	}
	if !info.IsDir() {
		clean = filepath.Dir(clean)
	}
	return exec.Command("xdg-open", clean).Start()
}

// ScanInventory runs the persistent inventory (--envanter) and returns the
// directory rollups and largest files. The script diffs against its previous
// snapshot under the state directory; no file is deleted, moved or changed.
// PackageItem is one manually or externally installed package/app: an apt
// package, a snap, a flatpak or an AppImage file (Name holds the path then).
type PackageItem struct {
	Name      string `json:"name"`
	Version   string `json:"version"`
	Arch      string `json:"arch"`
	SizeBytes int64  `json:"sizeBytes"`
	Manual    bool   `json:"manual"`
	Origin    string `json:"origin"`
	// App/Latest are AppImage grouping fields: App is the base name shared
	// by versions of the same app, Latest marks the newest version in the
	// group. Empty/false for other kinds.
	App    string `json:"app"`
	Latest bool   `json:"latest"`
}

// PackageGroups mirrors the script's --paketler JSON report.
type PackageGroups struct {
	Local      []PackageItem `json:"local"`
	ThirdParty []PackageItem `json:"thirdParty"`
	Residual   []PackageItem `json:"residual"`
	Snap       []PackageItem `json:"snap"`
	Flatpak    []PackageItem `json:"flatpak"`
	AppImage   []PackageItem `json:"appImage"`
}

// ScanPackages lists manually or externally installed packages/apps via the
// script's read-only --paketler mode. Nothing is removed.
func (a *App) ScanPackages() (PackageGroups, error) {
	if a.scriptPath == "" {
		return PackageGroups{}, errScriptMissing
	}
	_, data, err := a.runJSONReport(context.Background(), nil, "paket", "--paketler")
	if err != nil {
		return PackageGroups{}, err
	}
	var groups PackageGroups
	if err := json.Unmarshal(data, &groups); err != nil {
		return PackageGroups{}, fmt.Errorf("paket raporu ayrıştırılamadı: %v", err)
	}
	return groups, nil
}

// RemovePackages purges apt packages through the script (UI-only there);
// simulation=true runs apt's own dry-run instead.
func (a *App) RemovePackages(names []string, simulation bool) (string, error) {
	if len(names) == 0 {
		return "", fmt.Errorf("kaldırılacak paket yok")
	}
	if a.scriptPath == "" {
		return "", errScriptMissing
	}
	args := []string{"--paket-kaldir"}
	if simulation {
		args = append(args, "--simulasyon")
	}
	args = append(args, "--")
	args = append(args, names...)
	return a.runScript(args...)
}

// RemoveApps removes snap/flatpak apps through the script.
func (a *App) RemoveApps(kind string, names []string) (string, error) {
	if kind != "snap" && kind != "flatpak" {
		return "", fmt.Errorf("bilinmeyen uygulama türü: %s", kind)
	}
	if len(names) == 0 {
		return "", fmt.Errorf("kaldırılacak uygulama yok")
	}
	if a.scriptPath == "" {
		return "", errScriptMissing
	}
	args := []string{"--uygulama-kaldir", kind, "--"}
	args = append(args, names...)
	return a.runScript(args...)
}

func (a *App) ScanInventory() (InventoryInfo, error) {
	if a.scriptPath == "" {
		return InventoryInfo{}, errScriptMissing
	}

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Minute)
	defer cancel()
	a.invCancel.set(cancel)
	defer a.invCancel.set(nil)
	out, data, err := a.runJSONReport(ctx, nil, "envanter", "--envanter")
	if err != nil {
		return InventoryInfo{Output: out}, err
	}
	// Field names below are the script's JSON schema (snake_case); the
	// exported structs above use camelCase for the frontend.
	var report struct {
		Complete           bool  `json:"complete"`
		PreviousSnapshot   bool  `json:"previous_snapshot"`
		TrackedFiles       int   `json:"tracked_files"`
		TotalDiskBytes     int64 `json:"total_disk_bytes"`
		TotalApparentBytes int64 `json:"total_apparent_bytes"`
		DirsLevel1         []struct {
			Path           string `json:"path"`
			DiskBytes      int64  `json:"disk_bytes"`
			Bytes          int64  `json:"bytes"`
			Count          int    `json:"count"`
			DeltaDiskBytes *int64 `json:"delta_disk_bytes"`
			PrevDiskBytes  int64  `json:"prev_disk_bytes"`
		} `json:"dirs_level1"`
		TopFiles []struct {
			Path           string   `json:"path"`
			Bytes          int64    `json:"bytes"`
			DiskBytes      int64    `json:"disk_bytes"`
			AgeDays        int64    `json:"age_days"`
			Category       string   `json:"category"`
			Labels         []string `json:"labels"`
			DeltaDiskBytes *int64   `json:"delta_disk_bytes"`
		} `json:"top_files"`
		Growing []struct {
			Path         string `json:"yol"`
			DeltaDisk    int64  `json:"delta_disk"`
			DiskBytes    int64  `json:"disk"`
			OldDiskBytes int64  `json:"eski_disk"`
		} `json:"growing"`
		Filesystem *struct {
			TotalBytes     int64 `json:"total_bytes"`
			AvailableBytes int64 `json:"available_bytes"`
			UsedBytes      int64 `json:"used_bytes"`
		} `json:"filesystem"`
		OpenDeleted struct {
			TotalBytes int64 `json:"total_bytes"`
			Files      []struct {
				Path      string `json:"path"`
				SizeBytes int64  `json:"size_bytes"`
				PID       string `json:"pid"`
				Command   string `json:"command"`
			} `json:"files"`
		} `json:"open_deleted"`
		History []struct {
			CreatedEpoch   int64 `json:"created_epoch"`
			TotalDiskBytes int64 `json:"total_disk_bytes"`
			Complete       bool  `json:"complete"`
		} `json:"history"`
		Changes struct {
			HasPrevious      bool   `json:"has_previous"`
			DeltaDiskBytes   *int64 `json:"delta_disk_bytes"`
			NewCount         int    `json:"new_count"`
			DisappearedCount int    `json:"disappeared_count"`
			MovedCount       int    `json:"moved_count"`
			GrownCount       int    `json:"grown_count"`
			ShrunkCount      int    `json:"shrunk_count"`
			UnchangedCount   int    `json:"unchanged_count"`
		} `json:"changes"`
	}
	if err := json.Unmarshal(data, &report); err != nil {
		return InventoryInfo{Output: out}, fmt.Errorf("envanter raporu çözümlenemedi: %v", err)
	}
	info := InventoryInfo{
		Complete:           report.Complete,
		PreviousSnapshot:   report.PreviousSnapshot,
		TrackedFiles:       report.TrackedFiles,
		TotalDiskBytes:     report.TotalDiskBytes,
		TotalApparentBytes: report.TotalApparentBytes,
		Output:             out,
		Changes: InventoryChanges{
			HasPrevious:      report.Changes.HasPrevious,
			DeltaDiskBytes:   report.Changes.DeltaDiskBytes,
			NewCount:         report.Changes.NewCount,
			DisappearedCount: report.Changes.DisappearedCount,
			MovedCount:       report.Changes.MovedCount,
			GrownCount:       report.Changes.GrownCount,
			ShrunkCount:      report.Changes.ShrunkCount,
			UnchangedCount:   report.Changes.UnchangedCount,
		},
	}
	for _, d := range report.DirsLevel1 {
		info.Dirs = append(info.Dirs, InventoryDir{
			Path: d.Path, DiskBytes: d.DiskBytes, Bytes: d.Bytes,
			Count: d.Count, DeltaDiskBytes: d.DeltaDiskBytes,
			PrevDiskBytes: d.PrevDiskBytes,
		})
	}
	if report.Filesystem != nil {
		info.Filesystem = &InventoryFS{
			TotalBytes:     report.Filesystem.TotalBytes,
			AvailableBytes: report.Filesystem.AvailableBytes,
			UsedBytes:      report.Filesystem.UsedBytes,
		}
	}
	info.OpenDeletedBytes = report.OpenDeleted.TotalBytes
	for _, f := range report.OpenDeleted.Files {
		info.OpenDeleted = append(info.OpenDeleted, InventoryOpenDeleted{
			Path: f.Path, SizeBytes: f.SizeBytes, PID: f.PID, Command: f.Command,
		})
	}
	for _, p := range report.History {
		info.History = append(info.History, InventoryPoint{
			CreatedEpoch: p.CreatedEpoch, TotalDiskBytes: p.TotalDiskBytes,
			Complete: p.Complete,
		})
	}
	for _, f := range report.TopFiles {
		info.TopFiles = append(info.TopFiles, InventoryFile{
			Path: f.Path, Bytes: f.Bytes, DiskBytes: f.DiskBytes,
			AgeDays: f.AgeDays, Category: f.Category, Labels: f.Labels,
			DeltaDiskBytes: f.DeltaDiskBytes,
		})
	}
	for _, g := range report.Growing {
		info.Growing = append(info.Growing, InventoryGrowFile{
			Path: g.Path, DeltaDiskBytes: g.DeltaDisk,
			DiskBytes: g.DiskBytes, OldDiskBytes: g.OldDiskBytes,
		})
	}
	return info, nil
}

func (a *App) discardPlan() {
	if a.planPath == "" {
		return
	}
	// Yalnızca plan dosyaları silinir; dizinin kendisi kalır. CreatePlan
	// MkdirAll sonrası discardPlan çağırıp betiğe yazar: dizin silinirse
	// betik plan-yeni.tsv dosyasını açamaz.
	os.Remove(a.planPath)
	os.Remove(filepath.Join(filepath.Dir(a.planPath), planTempName))
	a.planPath = ""
}

type journalRow struct {
	status string
	step   string
	path   string
	detail string
}

// islemAyrintiEtiketleri, işlem günlüğü ayrıntı kodlarının (M9) insan
// dili karşılıklarıdır; betikteki islem_ayrinti_metin tablosuyla aynı
// anlamı verir. Kodlar mekanizma adı taşımaz — anlam yalnız buradadır.
var islemAyrintiEtiketleri = map[string]string{
	"1":  "kök dışında",
	"2":  "ev dizini dışında",
	"3":  "tutulan ev dizini dışında",
	"4":  "tutulan yok",
	"5":  "tutulan olarak işaretli",
	"6":  "doğrulanamadı",
	"7":  "plandan sonra değişmiş",
	"8":  "dizin boş değil",
	"9":  "silindi",
	"10": "çöp kutusuna taşındı",
	"11": "dizin kaldırıldı",
	"12": "silinemedi",
	"13": "geçersiz plan satırı",
	"14": "silme",
	"15": "seçildi",
}

// islemBaytKodlari bayt yükü taşıyan kodlardır (9/10/15); diğerleri
// yük taşımaz. Alan sayısı katıdır: eksik/fazla yüklü ayrıntı ham
// gösterilir (bozuk kayıt geçerli sonuç gibi görünmez).
var islemBaytKodlari = map[string]bool{"9": true, "10": true, "15": true}

// islemAyrintiMetni, kodlu ayrıntıyı etikete çevirir; eski serbest
// metin (örn. "plandan_sonra_degismis") ve tanınmayan/bozuk kod
// aynen döner. Bayt yükü ham sayı olarak yazılır (denetlenebilir
// hücre; biçimlendirme arayüz katmanındadır).
// islemKodDurumu, kodun tanımlı olay durumudur; I15 ayrıca özet
// görünümünde "bekliyor" satırında da geçerlidir (Go tarafında ham
// olay durumu korunur; bekliyor eşlemesi yalnız CLI özetindedir).
var islemKodDurumu = map[string]string{
	"1": "atlandi", "2": "atlandi", "3": "atlandi", "4": "atlandi",
	"5": "atlandi", "6": "atlandi", "7": "atlandi", "8": "atlandi",
	"9": "bitti", "10": "bitti", "11": "bitti",
	"12": "hata", "13": "hata",
	"14": "basladi",
	"15": "secildi",
}

func islemAyrintiMetni(det, durum string) string {
	if !strings.HasPrefix(det, "I") {
		return det
	}
	rest := det[1:]
	kod, yuk, alanli := rest, "", false
	if i := strings.IndexByte(rest, ':'); i >= 0 {
		kod, yuk, alanli = rest[:i], rest[i+1:], true
	}
	etiket, ok := islemAyrintiEtiketleri[kod]
	if !ok {
		return det
	}
	// Kod ile olay durumu eşleşmezse çevirme: çelişkili kayıt ham kalır.
	if islemKodDurumu[kod] != durum {
		return det
	}
	if islemBaytKodlari[kod] {
		if !alanli {
			return det
		}
		if yuk == "-" {
			return etiket + " (ölçülemedi)"
		}
		// Yük yalnız rakamlardan oluşmalı (işaretli/bozuk yük ham kalır;
		// CLI çevirmeniyle aynı kural).
		sayisal := yuk != ""
		for _, r := range yuk {
			if r < '0' || r > '9' {
				sayisal = false
				break
			}
		}
		if !sayisal {
			return det
		}
		if _, err := strconv.ParseInt(yuk, 10, 64); err != nil {
			return det
		}
		return etiket + " (" + yuk + " bayt)"
	}
	if alanli {
		return det
	}
	return etiket
}

func readIslemGunlugu(path string) (status string, text string) {
	f, err := os.Open(path)
	if err != nil {
		return "", ""
	}
	defer f.Close()
	var (
		gdurum, sonuc, bas, kaynak, baglam string
		order                              []string
		seen                               = map[string]bool{}
		rows                               = map[string]journalRow{}
	)
	sc := bufio.NewScanner(f)
	for sc.Scan() {
		line := sc.Text()
		parts := strings.SplitN(line, "\t", 6)
		if len(parts) == 0 {
			continue
		}
		switch parts[0] {
		case "# durum":
			if len(parts) > 1 {
				gdurum = parts[1]
			}
		case "# sonuc":
			if len(parts) > 1 {
				sonuc = parts[1]
			}
		case "# baslangic":
			if len(parts) > 1 {
				bas = parts[1]
			}
		case "# kaynak":
			if len(parts) > 1 {
				kaynak = parts[1]
			}
		case "# baglam":
			if len(parts) > 1 {
				baglam = parts[1]
			}
		case "secildi", "basladi", "bitti", "atlandi", "hata":
			if len(parts) < 4 {
				continue
			}
			p := parts[3]
			if p == "" {
				p = parts[2]
			}
			// format: event, step, path, detail...
			step := parts[1]
			yol := parts[2]
			det := ""
			if len(parts) > 3 {
				det = strings.Join(parts[3:], " ")
			}
			if !seen[yol] {
				seen[yol] = true
				order = append(order, yol)
			}
			r := rows[yol]
			r.status = parts[0]
			r.step = step
			r.path = yol
			if det != "" || parts[0] != "secildi" {
				r.detail = islemAyrintiMetni(det, parts[0])
			}
			rows[yol] = r
		}
	}
	if err := sc.Err(); err != nil && len(order) == 0 {
		return "", ""
	}
	bitti, atlandi, hata, bekliyor, kesintide := 0, 0, 0, 0, 0
	for _, yol := range order {
		switch rows[yol].status {
		case "bitti":
			bitti++
		case "atlandi":
			atlandi++
		case "hata":
			hata++
		case "basladi":
			kesintide++
			bekliyor++
		default:
			bekliyor++
		}
	}
	status = gdurum
	if sonuc != "" {
		status = sonuc
	}
	var b strings.Builder
	if kaynak != "" {
		fmt.Fprintf(&b, "Kaynak: %s\n", kaynak)
	}
	if baglam != "" {
		fmt.Fprintf(&b, "Bağlam: %s\n", baglam)
	}
	if bas != "" {
		fmt.Fprintf(&b, "Başlangıç: %s\n", bas)
	}
	if gdurum != "" {
		fmt.Fprintf(&b, "Günlük durumu: %s\n", gdurum)
	}
	if sonuc != "" {
		fmt.Fprintf(&b, "Sonuç: %s\n", sonuc)
	}
	fmt.Fprintf(&b, "Sayım: bitti=%d atlandi=%d hata=%d bekliyor=%d kesintide=%d toplam=%d\n", bitti, atlandi, hata, bekliyor, kesintide, len(order))
	if kesintide > 0 {
		fmt.Fprintf(&b, "UYARI: %d adım 'başladı' durumunda kaldı (kesinti olabilir).\n", kesintide)
	}
	shown := 0
	for _, yol := range order {
		r := rows[yol]
		if r.status == "basladi" || r.status == "bekliyor" || r.status == "secildi" {
			fmt.Fprintf(&b, "[KALDI] %s  %s  %s\n", r.step, r.path, r.detail)
			shown++
			if shown >= 30 {
				fmt.Fprintln(&b, "... (kalanlar günlük dosyasında)")
				break
			}
		}
	}
	shown = 0
	for _, yol := range order {
		r := rows[yol]
		if r.status == "hata" {
			fmt.Fprintf(&b, "[HATA] %s  %s  %s\n", r.step, r.path, r.detail)
			shown++
			if shown >= 20 {
				fmt.Fprintln(&b, "... (hatalar günlük dosyasında)")
				break
			}
		}
	}
	if bitti > 0 {
		fmt.Fprintf(&b, "Tamamlanan: %d yol.\n", bitti)
	}
	return status, strings.TrimSpace(b.String())
}

// readPlan collects the candidates, their sizes and (up to planPathLimit) their
// paths from a plan file. A line is
// <step>\t<keeper>\t<path>\t<8 snapshot fields>; the third snapshot field is the
// size in bytes.
func readPlan(path string) (PlanInfo, error) {
	info := PlanInfo{Steps: []PlanPart{}}

	f, err := os.Open(path)
	if err != nil {
		return info, fmt.Errorf("plan dosyası okunamadı: %v", err)
	}
	defer f.Close()

	at := make(map[string]int)
	dupKeepers := make(map[string]int)
	var listedKeepers [][]string
	// Plan satırındaki isteğe bağlı sinyal/öneri kuyruğu (alan 12-13);
	// betiğin yazdığı planlarda doludur, eski planlarda boş kalır ve
	// sinyaller aşağıda hesaplanan değerlerle doldurulur.
	var listedSignals [][]string
	var listedRecs [][]string
	scanner := bufio.NewScanner(f)
	lineNo := 0
	ozetSeen := false
	for scanner.Scan() {
		lineNo++
		line := scanner.Text()
		// Yaşam döngüsü üstbilgisi koşulsuz ayrıştırılır (ham satır sayısı
		// 11 alanın altında kaldığı için aşağıdaki kapıya takılmaz).
		if strings.HasPrefix(line, "# durum: ") {
			info.Status = strings.TrimSpace(strings.TrimPrefix(line, "# durum:"))
			continue
		}
		if line == "# fark" || strings.HasPrefix(line, "# fark\t") {
			for _, kv := range strings.Split(line, "\t")[1:] {
				k, v, ok := strings.Cut(kv, "=")
				if !ok {
					continue
				}
				n, _ := strconv.ParseInt(v, 10, 64)
				switch k {
				case "eklenen":
					info.DiffAdded = int(n)
				case "eklenen_bayt":
					info.DiffAddedBytes = n
				case "cikan":
					info.DiffRemoved = int(n)
				case "cikan_bayt":
					info.DiffRemovedBytes = n
				case "degisen":
					info.DiffChanged = int(n)
				}
			}
			continue
		}
		if strings.HasPrefix(line, "# fark_oncesi\t") {
			info.DiffPrevCreated = strings.TrimSpace(strings.TrimPrefix(line, "# fark_oncesi\t"))
			continue
		}
		// # ozet yalnız başlık bölgesinde ve ilk örnekte okunur
		// (kabuk plan_summary_read ile aynı kapı; gövdedeki sahte
		// başlık yaşam döngüsü sayısını şişiremez).
		if !ozetSeen && lineNo <= 10 && (line == "# ozet" || strings.HasPrefix(line, "# ozet\t")) {
			ozetSeen = true
			for _, kv := range strings.Split(line, "\t")[1:] {
				k, v, ok := strings.Cut(kv, "=")
				if !ok {
					continue
				}
				n, _ := strconv.Atoi(v)
				switch k {
				case "kosu":
					info.Runs = n
				case "silinen":
					info.Deleted = n
				case "eski":
					info.Stale = n
				case "atlan":
					info.Skipped = n
				case "hata":
					info.Failed = n
				case "zaman":
					info.LastRun = v
				}
			}
			continue
		}
		if strings.HasPrefix(line, "# rmdir\t") {
			if d := strings.TrimSpace(strings.TrimPrefix(line, "# rmdir\t")); d != "" {
				info.DirCount++
				if len(info.Directories) < planPathLimit {
					info.Directories = append(info.Directories, d)
				}
			}
			continue
		}
		fields := strings.Split(line, "\t")
		if len(fields) < 11 {
			continue
		}
		step := fields[0]
		if !isPlanStep(step) {
			continue
		}
		size, err := strconv.ParseInt(fields[5], 10, 64)
		if err != nil {
			continue
		}
		// Zaten silinmiş (ör. yarıda kalan bir uygulamadan kalan) dosya
		// uygulanmaz ve özette sayılmaz; betik de onu atlar.
		if _, err := os.Lstat(fields[2]); err != nil {
			info.Missing++
			continue
		}

		if step == "dup" {
			dupKeepers[fields[1]]++
		}
		i, ok := at[step]
		if !ok {
			i = len(info.Steps)
			at[step] = i
			info.Steps = append(info.Steps, PlanPart{ID: step})
			listedKeepers = append(listedKeepers, nil)
			listedSignals = append(listedSignals, nil)
			listedRecs = append(listedRecs, nil)
		}
		if len(info.Steps[i].Paths) < planPathLimit {
			info.Steps[i].Paths = append(info.Steps[i].Paths, fields[2])
			info.Steps[i].Sizes = append(info.Steps[i].Sizes, size)
			listedKeepers[i] = append(listedKeepers[i], fields[1])
			sig, rec := "", ""
			if len(fields) > 11 {
				sig = fields[11]
			}
			if len(fields) > 12 {
				rec = fields[12]
			}
			listedSignals[i] = append(listedSignals[i], sig)
			listedRecs[i] = append(listedRecs[i], rec)
		}
		info.Steps[i].Count++
		info.Steps[i].Bytes += size
		info.FileCount++
		info.TotalBytes += size
	}
	if err := scanner.Err(); err != nil {
		return info, fmt.Errorf("plan dosyası okunamadı: %v", err)
	}
	for i := range info.Steps {
		step := &info.Steps[i]
		// big: aynı boyut × dizin sayımı (aynı klasör + kopya etiketi).
		sizeCount := map[int64]int{}
		dirBySize := map[int64]map[string]int{}
		// dup: keeper başına (grup boyutu, aynı dizindeki kopya sayısı).
		// Kopya sayısı plan satırlarından: dupKeepers[keeper]+1 (tutulan dahil).
		type dupMeta struct {
			copies  int
			sameDir bool
		}
		dupInfo := map[string]dupMeta{}
		if step.ID == "dup" {
			// Aynı keeper + aynı dizin → sameDir (keeper veya eş kopya).
			dirCount := map[string]map[string]int{} // keeper → dir → count
			for j, pth := range step.Paths {
				k := ""
				if j < len(listedKeepers[i]) {
					k = listedKeepers[i][j]
				}
				d := filepath.Dir(pth)
				if dirCount[k] == nil {
					dirCount[k] = map[string]int{}
				}
				dirCount[k][d]++
			}
			for k, dirs := range dirCount {
				same := false
				for _, n := range dirs {
					if n >= 2 {
						same = true
						break
					}
				}
				dupInfo[k] = dupMeta{copies: dupKeepers[k] + 1, sameDir: same}
			}
			// Keeper ile kopya aynı dizindeyse (kopya tek başına o dizinde
			// görünmese bile) sameDir: keeper dizinini kopya dizinine ekle.
			for j, pth := range step.Paths {
				k := ""
				if j < len(listedKeepers[i]) {
					k = listedKeepers[i][j]
				}
				if k == "" {
					continue
				}
				m := dupInfo[k]
				if filepath.Dir(k) == filepath.Dir(pth) {
					m.sameDir = true
					dupInfo[k] = m
				}
			}
		} else if step.ID == "big" {
			for j := range step.Paths {
				size := int64(-1)
				if j < len(step.Sizes) {
					size = step.Sizes[j]
				}
				sizeCount[size]++
				if dirBySize[size] == nil {
					dirBySize[size] = map[string]int{}
				}
				dirBySize[size][filepath.Dir(step.Paths[j])]++
			}
		}

		for j, pth := range step.Paths {
			copies, label, sameDir := 1, "kopya", false
			switch step.ID {
			case "dup":
				k := ""
				if j < len(listedKeepers[i]) {
					k = listedKeepers[i][j]
				}
				if m, ok := dupInfo[k]; ok {
					copies, sameDir = m.copies, m.sameDir
				}
			case "big":
				size := int64(-1)
				if j < len(step.Sizes) {
					size = step.Sizes[j]
				}
				copies = sizeCount[size]
				label = "aynı boyutta aday"
				sameDir = dirBySize[size][filepath.Dir(pth)] >= 2
			}
			if copies < 1 {
				copies = 1
			}
			// Plan kuyruğundaki sinyal/öneri (betiğin yazdığı) varsa
			// öncelikli; yoksa (eski plan / UI yazısı) burada hesaplanır.
			// Parite testi iki yolun birebir aynı çıktıyı verdiğini sabitler.
			sig := ""
			if j < len(listedSignals[i]) {
				sig = listedSignals[i][j]
			}
			if sig == "" {
				sig = candidateSignals(pth, copies, label, sameDir)
			}
			rec := ""
			if j < len(listedRecs[i]) {
				rec = listedRecs[i][j]
			}
			if rec == "" {
				rec = candidateRecommendation(sig)
			}
			step.Signals = append(step.Signals, sig)
			step.Recs = append(step.Recs, rec)
		}
	}
	jp := path + ".islem.tsv"
	if st, txt := readIslemGunlugu(jp); txt != "" || st != "" {
		info.JournalPath = jp
		info.JournalStatus = st
		info.JournalText = txt
	}
	if _, err := os.Stat(filepath.Join(filepath.Dir(path), stateSnapshotDirName, stateSnapshotManifest)); err == nil {
		info.SnapshotAvailable = true
	}
	return info, nil
}

// cleanSteps trims and drops empty step names.
func cleanSteps(steps []string) []string {
	var clean []string
	for _, s := range steps {
		if s = strings.TrimSpace(s); s != "" {
			clean = append(clean, s)
		}
	}
	return clean
}
