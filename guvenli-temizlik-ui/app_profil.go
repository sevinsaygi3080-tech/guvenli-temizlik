package main

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"slices"
	"strconv"
	"strings"
	"syscall"
	"time"
)

// DiskInfo is one mounted filesystem's capacity from statfs.
type DiskInfo struct {
	Path           string `json:"path"`
	TotalBytes     int64  `json:"totalBytes"`
	UsedBytes      int64  `json:"usedBytes"`
	AvailableBytes int64  `json:"availableBytes"`
}

// SystemProfile is the running system's identity card: OS, kernel, CPU,
// memory and the main disks. Read-only; every field is filled best-effort
// so a missing source leaves it empty instead of failing the whole call.
type SystemProfile struct {
	Hostname          string     `json:"hostname"`
	OS                string     `json:"os"`
	Kernel            string     `json:"kernel"`
	CPU               string     `json:"cpu"`
	Cores             int        `json:"cores"`
	RAMTotalBytes     int64      `json:"ramTotalBytes"`
	RAMAvailableBytes int64      `json:"ramAvailableBytes"`
	HomePath          string     `json:"homePath"`
	Disks             []DiskInfo `json:"disks"`
}

// ScheduledTask reports the read-only user systemd timer/service status.
// A missing systemd user manager is reported in Available instead of as an error.
type ScheduledTask struct {
	ID                  string `json:"id"`
	Label               string `json:"label"`
	TimerInstalled      bool   `json:"timerInstalled"`
	ServiceInstalled    bool   `json:"serviceInstalled"`
	Enabled             bool   `json:"enabled"`
	Active              bool   `json:"active"`
	ServiceActive       bool   `json:"serviceActive"`
	Result              string `json:"result"`
	ExitStatus          int    `json:"exitStatus"`
	StartTimestamp      string `json:"startTimestamp"`
	ExitTimestamp       string `json:"exitTimestamp"`
	NextElapseTimestamp string `json:"nextElapseTimestamp"`
	// FailureDetail holds the last journal lines for a failed run (empty
	// otherwise), so the UI can show why without a terminal.
	FailureDetail string `json:"failureDetail"`
}

type ScheduledTasks struct {
	Available bool            `json:"available"`
	Message   string          `json:"message"`
	Tasks     []ScheduledTask `json:"tasks"`
}

type systemdUnitProperties struct {
	id             string
	loadState      string
	activeState    string
	unitFileState  string
	result         string
	execMainStatus int
	startTimestamp string
	exitTimestamp  string
	nextElapse     string
}

func parseSystemdShow(text string) systemdUnitProperties {
	var props systemdUnitProperties
	for _, line := range strings.Split(text, "\n") {
		key, value, ok := strings.Cut(line, "=")
		if !ok {
			continue
		}
		value = strings.TrimSpace(value)
		switch key {
		case "Id":
			props.id = value
		case "LoadState":
			props.loadState = value
		case "ActiveState":
			props.activeState = value
		case "UnitFileState":
			props.unitFileState = value
		case "Result":
			props.result = value
		case "ExecMainStatus":
			props.execMainStatus, _ = strconv.Atoi(value)
		case "ExecMainStartTimestamp":
			props.startTimestamp = value
		case "ExecMainExitTimestamp":
			props.exitTimestamp = value
		case "NextElapseUSecRealtime":
			props.nextElapse = value
		}
	}
	return props
}

var scheduledTaskDefinitions = []struct {
	id, label string
}{
	{"cop-kutusu", "Çöp kutusu temizliği"},
	{"envanter", "Akıllı envanter"},
	{"haftalik-temizlik", "Haftalık düşük riskli temizlik"},
	{"kesif", "Zamanlanmış keşif"},
}

// scheduledTasksFromShow turns systemctl's blank-line-separated unit records
// into the small, stable shape used by the UI.
func scheduledTasksFromShow(output string) []ScheduledTask {
	unitProps := map[string]systemdUnitProperties{}
	for _, block := range strings.Split(strings.TrimSpace(output), "\n\n") {
		props := parseSystemdShow(block)
		if props.id != "" {
			unitProps[props.id] = props
		}
	}

	tasks := make([]ScheduledTask, 0, len(scheduledTaskDefinitions))
	for _, def := range scheduledTaskDefinitions {
		base := "guvenli-temizlik-" + def.id
		timer := unitProps[base+".timer"]
		service := unitProps[base+".service"]
		tasks = append(tasks, ScheduledTask{
			ID: def.id, Label: def.label,
			TimerInstalled:      timer.loadState != "" && timer.loadState != "not-found",
			ServiceInstalled:    service.loadState != "" && service.loadState != "not-found",
			Enabled:             timer.unitFileState == "enabled" || timer.unitFileState == "enabled-runtime" || timer.unitFileState == "linked" || timer.unitFileState == "linked-runtime",
			Active:              timer.activeState == "active",
			ServiceActive:       service.activeState == "active",
			Result:              service.result,
			ExitStatus:          service.execMainStatus,
			StartTimestamp:      service.startTimestamp,
			ExitTimestamp:       service.exitTimestamp,
			NextElapseTimestamp: timer.nextElapse,
		})
	}
	return tasks
}

// ScheduledTasks reads user timer and service metadata in one bounded,
// read-only systemctl call. Management (install/enable/remove) lives in
// the SetScheduledTaskEnabled/InstallScheduledTask/UninstallScheduledTask
// methods below.
func (a *App) ScheduledTasks() ScheduledTasks {
	if runtime.GOOS != "linux" {
		return ScheduledTasks{Message: "Zamanlanmış görevler yalnızca Linux systemd ortamında izlenebilir."}
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	args := []string{"--user", "show", "--no-pager"}
	for _, property := range []string{"Id", "LoadState", "ActiveState", "UnitFileState", "Result", "ExecMainStatus", "ExecMainStartTimestamp", "ExecMainExitTimestamp", "NextElapseUSecRealtime"} {
		args = append(args, "-p", property)
	}
	for _, task := range scheduledTaskDefinitions {
		base := "guvenli-temizlik-" + task.id
		args = append(args, base+".timer", base+".service")
	}
	output, err := exec.CommandContext(ctx, "systemctl", args...).CombinedOutput()
	if err != nil {
		message := strings.TrimSpace(string(output))
		if message == "" {
			message = err.Error()
		}
		return ScheduledTasks{Message: "systemd --user erişilemiyor: " + message}
	}
	tasks := scheduledTasksFromShow(string(output))
	for i := range tasks {
		if scheduledTaskFailed(tasks[i]) {
			tasks[i].FailureDetail = fetchFailureDetail(tasks[i].ID)
		}
	}
	return ScheduledTasks{Available: true, Tasks: tasks}
}

// --- Zamanlanmış görev yönetimi (kur / etkinleştir / kaldır) ---
// Okuyucunun (ScheduledTasks) aksine bunlar systemctl --user üzerinde yazar;
// yalnızca kullanıcı birimlerine dokunur, sudo gerekmez. Her çağrı güncel
// listeyi döndürür ki arayüz tek yenilemeyle son durumu göstersin.

func validScheduledTaskID(id string) bool {
	for _, def := range scheduledTaskDefinitions {
		if def.id == id {
			return true
		}
	}
	return false
}

func runSystemctlUser(args ...string) error {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, "systemctl", append([]string{"--user"}, args...)...).CombinedOutput()
	if err != nil {
		msg := strings.TrimSpace(string(out))
		if msg == "" {
			msg = err.Error()
		}
		return fmt.Errorf("%s", msg)
	}
	return nil
}

func scheduledTaskBase(id string) string { return "guvenli-temizlik-" + id }

func (a *App) checkScheduledTask(id string) error {
	if runtime.GOOS != "linux" {
		return fmt.Errorf("zamanlanmış görevler yalnızca Linux systemd ortamında yönetilir")
	}
	if !validScheduledTaskID(id) {
		return fmt.Errorf("bilinmeyen görev: %s", id)
	}
	return nil
}

// SetScheduledTaskEnabled enables or disables (and starts/stops) a task timer.
func (a *App) SetScheduledTaskEnabled(id string, enabled bool) (ScheduledTasks, error) {
	if err := a.checkScheduledTask(id); err != nil {
		return a.ScheduledTasks(), err
	}
	verb := "disable"
	if enabled {
		verb = "enable"
	}
	if err := runSystemctlUser(verb, "--now", scheduledTaskBase(id)+".timer"); err != nil {
		return a.ScheduledTasks(), err
	}
	return a.ScheduledTasks(), nil
}

// scheduledUnitSourceDir finds the directory holding the packaged unit
// files for a task, mirroring install.sh's search order.
func (a *App) scheduledUnitSourceDir(id string) (string, bool) {
	base := scheduledTaskBase(id)
	var dirs []string
	if a.scriptPath != "" {
		scriptDir := filepath.Dir(a.scriptPath)
		dirs = append(dirs, filepath.Join(scriptDir, "systemd"), filepath.Join(scriptDir, "..", "systemd", "user"))
	}
	dirs = append(dirs, "/usr/lib/systemd/user")
	for _, dir := range dirs {
		if _, err := os.Stat(filepath.Join(dir, base+".service")); err == nil {
			if _, err := os.Stat(filepath.Join(dir, base+".timer")); err == nil {
				return dir, true
			}
		}
	}
	return "", false
}

func userSystemdDir() (string, error) {
	cfg, err := os.UserConfigDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(cfg, "systemd", "user"), nil
}

func copyUnitFile(src, dst string) error {
	data, err := os.ReadFile(src)
	if err != nil {
		return err
	}
	return os.WriteFile(dst, data, 0o644)
}

// InstallScheduledTask copies a task's units into the user unit dir (like
// install.sh), reloads, and enables the timer.
func (a *App) InstallScheduledTask(id string) (ScheduledTasks, error) {
	if err := a.checkScheduledTask(id); err != nil {
		return a.ScheduledTasks(), err
	}
	srcDir, ok := a.scheduledUnitSourceDir(id)
	if !ok {
		return a.ScheduledTasks(), fmt.Errorf("birim dosyaları bulunamadı: %s (.service/.timer)", scheduledTaskBase(id))
	}
	destDir, err := userSystemdDir()
	if err != nil {
		return a.ScheduledTasks(), err
	}
	if err := os.MkdirAll(destDir, 0o755); err != nil {
		return a.ScheduledTasks(), err
	}
	base := scheduledTaskBase(id)
	for _, ext := range []string{".service", ".timer"} {
		if err := copyUnitFile(filepath.Join(srcDir, base+ext), filepath.Join(destDir, base+ext)); err != nil {
			return a.ScheduledTasks(), fmt.Errorf("%s kopyalanamadı: %w", base+ext, err)
		}
	}
	// OnFailure hedefi bildirim birimi görevler arası ortaktır; yoksa kur,
	// varsa kullanıcının kopyasına dokunma.
	bildirimSrc := filepath.Join(srcDir, "guvenli-temizlik-bildirim.service")
	bildirimDst := filepath.Join(destDir, "guvenli-temizlik-bildirim.service")
	if _, err := os.Stat(bildirimSrc); err == nil {
		if _, err := os.Stat(bildirimDst); os.IsNotExist(err) {
			_ = copyUnitFile(bildirimSrc, bildirimDst)
		}
	}
	if err := runSystemctlUser("daemon-reload"); err != nil {
		return a.ScheduledTasks(), err
	}
	if err := runSystemctlUser("enable", "--now", base+".timer"); err != nil {
		return a.ScheduledTasks(), err
	}
	return a.ScheduledTasks(), nil
}

// UninstallScheduledTask disables the timer and removes the user-local unit
// copies. System-wide units (packaged installs) are only disabled, never
// deleted without root.
func (a *App) UninstallScheduledTask(id string) (ScheduledTasks, error) {
	if err := a.checkScheduledTask(id); err != nil {
		return a.ScheduledTasks(), err
	}
	base := scheduledTaskBase(id)
	if err := runSystemctlUser("disable", "--now", base+".timer"); err != nil {
		return a.ScheduledTasks(), err
	}
	destDir, err := userSystemdDir()
	if err != nil {
		return a.ScheduledTasks(), err
	}
	for _, ext := range []string{".service", ".timer"} {
		if err := os.Remove(filepath.Join(destDir, base+ext)); err != nil && !os.IsNotExist(err) {
			return a.ScheduledTasks(), err
		}
	}
	_ = runSystemctlUser("daemon-reload")
	return a.ScheduledTasks(), nil
}

// scheduledTaskFailed mirrors the UI's failure rule: an installed service
// that is not currently running and whose last run did not succeed.
func scheduledTaskFailed(t ScheduledTask) bool {
	return t.ServiceInstalled && !t.ServiceActive &&
		(t.ExitStatus != 0 || (t.Result != "" && t.Result != "success"))
}

// fetchFailureDetail returns the last few journal lines of a unit's most
// recent run, bounded in time and size. Any failure leaves it empty.
func fetchFailureDetail(id string) string {
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, "journalctl", "--user", "-u", "guvenli-temizlik-"+id+".service", "-n", "8", "--no-pager", "--no-hostname").Output()
	if err != nil {
		return ""
	}
	lines := []string{}
	for _, line := range strings.Split(strings.TrimSpace(string(out)), "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		runes := []rune(line)
		if len(runes) > 200 {
			line = string(runes[:200]) + "…"
		}
		lines = append(lines, line)
	}
	if len(lines) > 5 {
		lines = lines[len(lines)-5:]
	}
	return strings.Join(lines, "\n")
}

// parseOSRelease extracts PRETTY_NAME from /etc/os-release content.
func parseOSRelease(text string) string {
	for _, line := range strings.Split(text, "\n") {
		if name, ok := strings.CutPrefix(line, "PRETTY_NAME="); ok {
			return strings.Trim(strings.TrimSpace(name), "\"'")
		}
	}
	return ""
}

// parseCPUModel returns the first "model name" value from /proc/cpuinfo.
func parseCPUModel(text string) string {
	for _, line := range strings.Split(text, "\n") {
		if before, after, ok := strings.Cut(line, ":"); ok && strings.TrimSpace(before) == "model name" {
			return strings.TrimSpace(after)
		}
	}
	return ""
}

// parseMeminfo reads MemTotal/MemAvailable (kB) from /proc/meminfo content
// and returns both in bytes.
func parseMeminfo(text string) (total, available int64) {
	for _, line := range strings.Split(text, "\n") {
		fields := strings.Fields(line)
		if len(fields) < 2 {
			continue
		}
		kb, err := strconv.ParseInt(fields[1], 10, 64)
		if err != nil {
			continue
		}
		switch fields[0] {
		case "MemTotal:":
			total = kb * 1024
		case "MemAvailable:":
			available = kb * 1024
		}
	}
	return total, available
}

func readSmallFile(path string) string {
	data, err := os.ReadFile(path)
	if err != nil {
		return ""
	}
	return string(data)
}

func diskInfoFor(path string) (DiskInfo, bool) {
	var st syscall.Statfs_t
	if err := syscall.Statfs(path, &st); err != nil {
		return DiskInfo{}, false
	}
	bs := int64(st.Bsize)
	return DiskInfo{
		Path:           path,
		TotalBytes:     bs * int64(st.Blocks),
		UsedBytes:      bs * int64(st.Blocks-st.Bfree),
		AvailableBytes: bs * int64(st.Bavail),
	}, true
}

// SystemProfile tanıma çıkarır: çalışan sistemin kimliği ve diskleri.
// Hiçbir şeyi değiştirmez; okunamayan alan boş kalır.
func (a *App) SystemProfile() (SystemProfile, error) {
	p := SystemProfile{Cores: runtime.NumCPU()}
	p.Hostname, _ = os.Hostname()
	p.OS = parseOSRelease(readSmallFile("/etc/os-release"))
	if p.OS == "" {
		p.OS = runtime.GOOS
	}
	p.Kernel = strings.TrimSpace(readSmallFile("/proc/sys/kernel/osrelease"))
	p.CPU = parseCPUModel(readSmallFile("/proc/cpuinfo"))
	p.RAMTotalBytes, p.RAMAvailableBytes = parseMeminfo(readSmallFile("/proc/meminfo"))
	if home, err := os.UserHomeDir(); err == nil && filepath.IsAbs(home) {
		p.HomePath = filepath.Clean(home)
	}
	seen := map[string]bool{}
	for _, path := range []string{"/", p.HomePath} {
		if path == "" || seen[path] {
			continue
		}
		seen[path] = true
		if d, ok := diskInfoFor(path); ok {
			p.Disks = append(p.Disks, d)
		}
	}
	return p, nil
}

// RememberedInventory is the last persistent inventory snapshot as the
// script left it in its state file (envanter.tsv): totals and level-1
// directory rollups without rescanning the disk.
type RememberedInventory struct {
	HasPrevious        bool           `json:"hasPrevious"`
	CreatedEpoch       int64          `json:"createdEpoch"`
	Complete           bool           `json:"complete"`
	TrackedFiles       int            `json:"trackedFiles"`
	TotalDiskBytes     int64          `json:"totalDiskBytes"`
	TotalApparentBytes int64          `json:"totalApparentBytes"`
	Filesystem         *InventoryFS   `json:"filesystem"`
	Dirs               []InventoryDir `json:"dirs"`
	// EarlierRecord, when present, is the newest archived snapshot before
	// this one, so the startup card can show the change since then without
	// rescanning.
	HasEarlierRecord   bool  `json:"hasEarlierRecord"`
	PrevCreatedEpoch   int64 `json:"prevCreatedEpoch"`
	PrevTrackedFiles   int   `json:"prevTrackedFiles"`
	PrevTotalDiskBytes int64 `json:"prevTotalDiskBytes"`
}

// inventoryStatePath mirrors the script's state location:
// ${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik/envanter.tsv.
func inventoryStatePath() string {
	dir, err := xdgDir("XDG_STATE_HOME", ".local", "state")
	if err != nil {
		return ""
	}
	return filepath.Join(dir, "guvenli-temizlik", "envanter.tsv")
}

// parseInventoryState parses the envanter.tsv state format (v1): "#"
// header lines (created/complete/fs/dir1/dir2) and 10-column data rows
// (path, apparent, disk, ...). Malformed lines are skipped, mirroring
// the script's own reader.
func parseInventoryState(text string) RememberedInventory {
	rem := RememberedInventory{Complete: true}
	for _, line := range strings.Split(text, "\n") {
		if strings.HasPrefix(line, "#") {
			body := strings.TrimPrefix(strings.TrimPrefix(line, "#"), " ")
			parts := strings.Split(body, "\t")
			switch {
			case len(parts) == 2 && parts[0] == "created":
				if n, err := strconv.ParseInt(parts[1], 10, 64); err == nil {
					rem.CreatedEpoch = n
				}
			case len(parts) == 2 && parts[0] == "complete":
				rem.Complete = parts[1] == "1"
			case len(parts) == 4 && parts[0] == "fs":
				total, e1 := strconv.ParseInt(parts[1], 10, 64)
				avail, e2 := strconv.ParseInt(parts[2], 10, 64)
				used, e3 := strconv.ParseInt(parts[3], 10, 64)
				if e1 == nil && e2 == nil && e3 == nil {
					rem.Filesystem = &InventoryFS{TotalBytes: total, AvailableBytes: avail, UsedBytes: used}
				}
			case len(parts) == 5 && parts[0] == "dir1":
				disk, e1 := strconv.ParseInt(parts[2], 10, 64)
				apparent, e2 := strconv.ParseInt(parts[3], 10, 64)
				count, e3 := strconv.Atoi(parts[4])
				if e1 == nil && e2 == nil && e3 == nil {
					rem.Dirs = append(rem.Dirs, InventoryDir{
						Path:      parts[1],
						DiskBytes: disk,
						Bytes:     apparent,
						Count:     count,
					})
				}
			}
			continue
		}
		cols := strings.Split(line, "\t")
		if len(cols) != 10 {
			continue
		}
		apparent, e1 := strconv.ParseInt(cols[1], 10, 64)
		disk, e2 := strconv.ParseInt(cols[2], 10, 64)
		if e1 != nil || e2 != nil {
			continue
		}
		rem.TrackedFiles++
		rem.TotalApparentBytes += apparent
		rem.TotalDiskBytes += disk
	}
	slices.SortFunc(rem.Dirs, func(x, y InventoryDir) int {
		return int(y.DiskBytes - x.DiskBytes)
	})
	rem.HasPrevious = rem.CreatedEpoch > 0 || rem.TrackedFiles > 0
	return rem
}

// LastInventory returns the remembered inventory from the state file the
// script maintains. A missing state file is not an error: it simply means
// no inventory has been taken yet. When the script's archive holds an older
// snapshot, its totals are attached for a since-last-time delta.
func (a *App) LastInventory() (RememberedInventory, error) {
	path := inventoryStatePath()
	if path == "" {
		return RememberedInventory{}, nil
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return RememberedInventory{}, nil
	}
	rem := parseInventoryState(string(data))
	if prevPath, ok := earlierInventoryArchive(filepath.Join(filepath.Dir(path), "arsiv"), rem.CreatedEpoch); ok {
		if prevData, err := os.ReadFile(prevPath); err == nil {
			prev := parseInventoryState(string(prevData))
			if prev.HasPrevious {
				rem.HasEarlierRecord = true
				rem.PrevCreatedEpoch = prev.CreatedEpoch
				rem.PrevTrackedFiles = prev.TrackedFiles
				rem.PrevTotalDiskBytes = prev.TotalDiskBytes
			}
		}
	}
	return rem, nil
}

// earlierInventoryArchive returns the newest envanter-<epoch>.tsv in dir
// whose epoch is before beforeEpoch (or the newest overall when that is 0).
func earlierInventoryArchive(dir string, beforeEpoch int64) (string, bool) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return "", false
	}
	bestEpoch := int64(-1)
	bestPath := ""
	for _, e := range entries {
		name := e.Name()
		if !strings.HasPrefix(name, "envanter-") || !strings.HasSuffix(name, ".tsv") {
			continue
		}
		epoch, err := strconv.ParseInt(strings.TrimSuffix(strings.TrimPrefix(name, "envanter-"), ".tsv"), 10, 64)
		if err != nil {
			continue
		}
		if beforeEpoch > 0 && epoch >= beforeEpoch {
			continue
		}
		if epoch > bestEpoch {
			bestEpoch = epoch
			bestPath = filepath.Join(dir, name)
		}
	}
	return bestPath, bestPath != ""
}
