package main

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
)

// App struct
type App struct {
	scriptPath string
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

// DryRunCleanup runs the safe cleanup script in dry-run mode.
// If steps is non-empty, only those steps are run via --sadece.
func (a *App) DryRunCleanup(steps []string) (string, error) {
	if a.scriptPath == "" {
		return "", fmt.Errorf("guvenli-temizlik.sh bulunamadı. Lütfen betiği UI projesinin bir üst dizinine koyun.")
	}

	args := []string{a.scriptPath, "--dry-run"}
	var clean []string
	for _, s := range steps {
		if s = strings.TrimSpace(s); s != "" {
			clean = append(clean, s)
		}
	}
	if len(clean) > 0 {
		args = append(args, "--sadece", strings.Join(clean, ","))
	}

	cmd := exec.Command("bash", args...)
	cmd.Env = append(append([]string{}, os.Environ()...), "LANG=C.UTF-8")

	output, err := cmd.CombinedOutput()
	outStr := strings.TrimSpace(string(output))

	if err != nil {
		// Still return output so the UI can show what happened
		return outStr, fmt.Errorf("betik hata ile bitti: %v\n\n%s", err, outStr)
	}
	return outStr, nil
}
