package main

import (
	"bufio"
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
)

// planSteps are the steps the script can write to a plan file. The other steps
// clean system-wide caches, which the plan format does not cover.
var planSteps = []string{"dup", "big"}

// App struct
type App struct {
	scriptPath string
	planPath   string
}

// NewApp creates a new App application struct
func NewApp() *App {
	return &App{}
}

// startup resolves the cleanup script path.
func (a *App) startup(ctx context.Context) {
	// Script is expected one level above the UI project (parent of guvenli-temizlik-ui)
	exe, err := os.Executable()
	if err != nil {
		a.scriptPath = ""
		return
	}
	// Development: relative to working dir; production: relative to the binary.
	// A build places the binary in build/bin, so climb three levels to the
	// project root's parent.
	candidates := []string{
		filepath.Join("..", "guvenli-temizlik.sh"),
		filepath.Join(filepath.Dir(exe), "..", "..", "..", "guvenli-temizlik.sh"),
	}
	for _, c := range candidates {
		if abs, err := filepath.Abs(c); err == nil {
			if _, err := os.Stat(abs); err == nil {
				a.scriptPath = abs
				return
			}
		}
	}
	a.scriptPath = ""
}

// shutdown discards a prepared plan that was never applied.
func (a *App) shutdown(ctx context.Context) {
	a.discardPlan()
}

// StepInfo describes a cleanup step for the UI.
type StepInfo struct {
	ID    string `json:"id"`
	Label string `json:"label"`
}

// GetAvailableSteps returns the list of cleanup steps the script supports.
func (a *App) GetAvailableSteps() []StepInfo {
	return []StepInfo{
		{ID: "apt", Label: "APT paket önbelleği"},
		{ID: "journal", Label: "14 günden eski systemd günlükleri"},
		{ID: "tmpfiles", Label: "Süresi dolmuş geçici dosyalar"},
		{ID: "npm", Label: "NPM indirme önbelleği"},
		{ID: "docker", Label: "Docker build cache (7 günden eski)"},
		{ID: "pip", Label: "pip ve uv paket önbellekleri"},
		{ID: "pycache", Label: "Python __pycache__ dizinleri"},
		{ID: "dup", Label: "Birebir aynı dosyalar"},
		{ID: "big", Label: "Büyük dosyalar"},
	}
}

// runScript runs the cleanup script with the given arguments and returns its
// combined output. Non-zero exits keep the output so the UI can show why.
func (a *App) runScript(args ...string) (string, error) {
	cmd := exec.Command("bash", append([]string{a.scriptPath}, args...)...)
	cmd.Env = append(append([]string{}, os.Environ()...), "LANG=C.UTF-8")

	output, err := cmd.CombinedOutput()
	outStr := strings.TrimSpace(string(output))
	if err != nil {
		return outStr, fmt.Errorf("betik hata ile bitti: %v\n\n%s", err, outStr)
	}
	return outStr, nil
}

// DryRunCleanup runs the safe cleanup script in dry-run mode.
// If steps is non-empty, only those steps are run via --sadece.
func (a *App) DryRunCleanup(steps []string) (string, error) {
	if a.scriptPath == "" {
		return "", fmt.Errorf("guvenli-temizlik.sh bulunamadı. Lütfen betiği UI projesinin bir üst dizinine koyun.")
	}

	args := []string{"--dry-run"}
	if clean := cleanSteps(steps); len(clean) > 0 {
		args = append(args, "--sadece", strings.Join(clean, ","))
	}
	return a.runScript(args...)
}

// planPathLimit is how many candidate paths per step the confirmation dialog
// lists. A large-file plan can hold thousands of entries, which the dialog
// summarizes with a count instead.
const planPathLimit = 8

// PlanPart is one step's share of a prepared plan.
type PlanPart struct {
	ID    string   `json:"id"`
	Count int      `json:"count"`
	Bytes int64    `json:"bytes"`
	Paths []string `json:"paths"`
}

// PlanInfo describes a prepared plan. Applying it deletes exactly these files
// after the script re-verifies each one.
type PlanInfo struct {
	FileCount  int        `json:"fileCount"`
	TotalBytes int64      `json:"totalBytes"`
	Steps      []PlanPart `json:"steps"`
	Output     string     `json:"output"`
}

// CreatePlan writes a plan for the selected file steps; nothing is deleted.
// The plan is kept in a private temporary directory until it is applied or
// replaced.
func (a *App) CreatePlan(steps []string) (PlanInfo, error) {
	if a.scriptPath == "" {
		return PlanInfo{}, fmt.Errorf("guvenli-temizlik.sh bulunamadı. Lütfen betiği UI projesinin bir üst dizinine koyun.")
	}

	selected := cleanSteps(steps)
	index := make(map[string]bool, len(selected))
	for _, id := range selected {
		index[id] = true
	}
	var wanted []string
	for _, id := range planSteps {
		if index[id] {
			wanted = append(wanted, id)
		}
	}
	if len(wanted) == 0 {
		return PlanInfo{}, fmt.Errorf("Plan yalnızca dosya adımlarını kapsar (%s); bunlardan en az birini seçin.", strings.Join(planSteps, ", "))
	}

	a.discardPlan()
	dir, err := os.MkdirTemp("", "guvenli-temizlik-ui-")
	if err != nil {
		return PlanInfo{}, fmt.Errorf("plan için geçici dizin oluşturulamadı: %v", err)
	}
	planPath := filepath.Join(dir, "plan.tsv")

	out, err := a.runScript("--plan", planPath, "--sadece", strings.Join(wanted, ","))
	if err != nil {
		os.RemoveAll(dir)
		return PlanInfo{Output: out}, err
	}

	info, err := readPlan(planPath)
	info.Output = out
	if err != nil {
		os.RemoveAll(dir)
		return info, err
	}

	a.planPath = planPath
	return info, nil
}

// ApplyPlan deletes the files of the plan created by CreatePlan. The script
// re-checks every path before deleting it, so files changed since planning are
// skipped.
func (a *App) ApplyPlan() (string, error) {
	if a.planPath == "" {
		return "", fmt.Errorf("Uygulanacak plan yok. Önce plan oluşturun.")
	}

	planPath := a.planPath
	a.planPath = ""
	out, err := a.runScript("--apply", planPath)
	os.RemoveAll(filepath.Dir(planPath))
	return out, err
}

func (a *App) discardPlan() {
	if a.planPath == "" {
		return
	}
	os.RemoveAll(filepath.Dir(a.planPath))
	a.planPath = ""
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
	scanner := bufio.NewScanner(f)
	for scanner.Scan() {
		fields := strings.Split(scanner.Text(), "\t")
		if len(fields) < 11 {
			continue
		}
		step := fields[0]
		if step != "dup" && step != "big" {
			continue
		}
		size, err := strconv.ParseInt(fields[5], 10, 64)
		if err != nil {
			continue
		}

		i, ok := at[step]
		if !ok {
			i = len(info.Steps)
			at[step] = i
			info.Steps = append(info.Steps, PlanPart{ID: step})
		}
		if len(info.Steps[i].Paths) < planPathLimit {
			info.Steps[i].Paths = append(info.Steps[i].Paths, fields[2])
		}
		info.Steps[i].Count++
		info.Steps[i].Bytes += size
		info.FileCount++
		info.TotalBytes += size
	}
	if err := scanner.Err(); err != nil {
		return info, fmt.Errorf("plan dosyası okunamadı: %v", err)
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
