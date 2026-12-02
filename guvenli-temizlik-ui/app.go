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
	ctx        context.Context
	scriptPath string
}

// NewApp creates a new App application struct
func NewApp() *App {
	return &App{}
}

// startup is called when the app starts. The context is saved
// so we can call the runtime methods
func (a *App) startup(ctx context.Context) {
	a.ctx = ctx

	// Script is expected one level above the UI project (parent of guvenli-temizlik-ui)
	exe, err := os.Executable()
	if err != nil {
		a.scriptPath = ""
		return
	}
	// Development: look relative to working directory / source
	candidates := []string{
		filepath.Join("..", "guvenli-temizlik.sh"),
		filepath.Join(filepath.Dir(exe), "..", "guvenli-temizlik.sh"),
		"/home/workdir/artifacts/güvenli-temizlik/guvenli-temizlik.sh",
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
	if len(steps) > 0 {
		// Filter empty / whitespace
		clean := make([]string, 0, len(steps))
		for _, s := range steps {
			s = strings.TrimSpace(s)
			if s != "" {
				clean = append(clean, s)
			}
		}
		if len(clean) > 0 {
			args = append(args, "--sadece", strings.Join(clean, ","))
		}
	}

	cmd := exec.Command("bash", args...)
	cmd.Env = append(os.Environ(), "LANG=C.UTF-8")

	output, err := cmd.CombinedOutput()
	outStr := strings.TrimSpace(string(output))

	if err != nil {
		// Still return output so the UI can show what happened
		return outStr, fmt.Errorf("betik hata ile bitti: %v\n\n%s", err, outStr)
	}
	return outStr, nil
}

// GetScriptPath returns the resolved path of the cleanup script (for debugging).
func (a *App) GetScriptPath() string {
	return a.scriptPath
}
