package main

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// writeStubScript creates a fake cleanup script that mimics --envanter:
// it writes the given JSON report to the --json path and echoes output,
// or exits with the given code. runScript invokes it via bash.
func writeStubScript(t *testing.T, jsonBody string, exitCode int, stdout string) string {
	t.Helper()
	dir := t.TempDir()
	path := filepath.Join(dir, "stub.sh")
	var b strings.Builder
	b.WriteString("#!/bin/bash\n")
	b.WriteString("out=''\n")
	b.WriteString("while [ $# -gt 0 ]; do case \"$1\" in --json) out=\"$2\"; shift 2;; *) shift;; esac; done\n")
	if jsonBody != "" {
		b.WriteString("cat > \"$out\" <<'JSONEOF'\n")
		b.WriteString(jsonBody)
		b.WriteString("\nJSONEOF\n")
	}
	b.WriteString("printf '%s' '" + stdout + "'\n")
	b.WriteString("exit " + itoa(exitCode) + "\n")
	if err := os.WriteFile(path, []byte(b.String()), 0o755); err != nil {
		t.Fatal(err)
	}
	return path
}

func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	digits := "0123456789"
	s := ""
	for n > 0 {
		s = string(digits[n%10]) + s
		n /= 10
	}
	return s
}

const inventoryJSON = `{
  "complete": true,
  "previous_snapshot": true,
  "tracked_files": 42,
  "total_disk_bytes": 1048576,
  "total_apparent_bytes": 2097152,
  "filesystem": {"total_bytes": 100000000000, "available_bytes": 13000000000, "used_bytes": 87000000000},
  "open_deleted": {"total_bytes": 2097152, "files": [{"path": "/var/log/x.log", "size_bytes": 2097152, "pid": "4242", "command": "gunluk"}]},
  "history": [{"created_epoch": 1700000000, "total_disk_bytes": 900000, "complete": true}],
  "dirs_level1": [{"path": ".cache", "disk_bytes": 524288, "bytes": 524288, "count": 7, "delta_disk_bytes": 1024, "prev_disk_bytes": 523264}],
  "top_files": [{"path": "/home/u/film.mkv", "bytes": 1048576, "disk_bytes": 1048576, "age_days": 400, "category": "video", "labels": ["eski-400g"], "delta_disk_bytes": null}],
  "growing": [{"yol": "/home/u/film.mkv", "delta_disk": 2097152, "disk": 3145728, "eski_disk": 1048576}],
  "changes": {"has_previous": true, "delta_disk_bytes": 2048, "new_count": 1, "disappeared_count": 0, "moved_count": 0, "grown_count": 2, "shrunk_count": 0, "unchanged_count": 39}
}`

func TestScanInventoryMapsReport(t *testing.T) {
	app := &App{scriptPath: writeStubScript(t, inventoryJSON, 0, "ENVANTER ciktisi")}
	info, err := app.ScanInventory()
	if err != nil {
		t.Fatalf("ScanInventory hata verdi: %v", err)
	}
	if !info.Complete || !info.PreviousSnapshot || info.TrackedFiles != 42 {
		t.Errorf("alanlar yanlış: %+v", info)
	}
	if info.TotalDiskBytes != 1048576 || info.TotalApparentBytes != 2097152 {
		t.Errorf("toplamlar yanlış: %+v", info)
	}
	if info.Filesystem == nil || info.Filesystem.AvailableBytes != 13000000000 {
		t.Errorf("filesystem yanlış: %+v", info.Filesystem)
	}
	if len(info.History) != 1 || info.History[0].TotalDiskBytes != 900000 {
		t.Errorf("history yanlış: %+v", info.History)
	}
	if info.OpenDeletedBytes != 2097152 || len(info.OpenDeleted) != 1 ||
		info.OpenDeleted[0].PID != "4242" {
		t.Errorf("openDeleted yanlış: %d %+v", info.OpenDeletedBytes, info.OpenDeleted)
	}
	if len(info.Dirs) != 1 || info.Dirs[0].DeltaDiskBytes == nil ||
		*info.Dirs[0].DeltaDiskBytes != 1024 {
		t.Errorf("dirs yanlış: %+v", info.Dirs)
	}
	if len(info.TopFiles) != 1 || info.TopFiles[0].DeltaDiskBytes != nil ||
		len(info.TopFiles[0].Labels) != 1 {
		t.Errorf("topFiles yanlış: %+v", info.TopFiles)
	}
	if len(info.Growing) != 1 || info.Growing[0].Path != "/home/u/film.mkv" ||
		info.Growing[0].DeltaDiskBytes != 2097152 ||
		info.Growing[0].DiskBytes != 3145728 ||
		info.Growing[0].OldDiskBytes != 1048576 {
		t.Errorf("growing yanlış: %+v", info.Growing)
	}
	if info.Changes.GrownCount != 2 || info.Changes.NewCount != 1 {
		t.Errorf("changes yanlış: %+v", info.Changes)
	}
	if info.Output != "ENVANTER ciktisi" {
		t.Errorf("output yanlış: %q", info.Output)
	}
}

func TestScanInventoryMissingScript(t *testing.T) {
	if _, err := (&App{}).ScanInventory(); !errors.Is(err, errScriptMissing) {
		t.Errorf("errScriptMissing bekleniyordu, gelen: %v", err)
	}
}

func TestScanInventoryScriptFails(t *testing.T) {
	app := &App{scriptPath: writeStubScript(t, "", 3, "yardimci bulunamadi")}
	info, err := app.ScanInventory()
	if err == nil {
		t.Fatal("hata bekleniyordu")
	}
	if !strings.Contains(info.Output, "yardimci bulunamadi") {
		t.Errorf("çıktı korunmalıydı: %q", info.Output)
	}
}

func TestScanInventoryBadJSON(t *testing.T) {
	app := &App{scriptPath: writeStubScript(t, "json değil", 0, "cikti")}
	if _, err := app.ScanInventory(); err == nil ||
		!strings.Contains(err.Error(), "çözümlenemedi") {
		t.Errorf("çözümleme hatası bekleniyordu, gelen: %v", err)
	}
}

func TestScanInventoryNoFilesystem(t *testing.T) {
	body := strings.Replace(inventoryJSON,
		`"filesystem": {"total_bytes": 100000000000, "available_bytes": 13000000000, "used_bytes": 87000000000},`, `"filesystem": null,`, 1)
	app := &App{scriptPath: writeStubScript(t, body, 0, "cikti")}
	info, err := app.ScanInventory()
	if err != nil {
		t.Fatalf("ScanInventory hata verdi: %v", err)
	}
	if info.Filesystem != nil {
		t.Errorf("filesystem nil olmalıydı: %+v", info.Filesystem)
	}
}
