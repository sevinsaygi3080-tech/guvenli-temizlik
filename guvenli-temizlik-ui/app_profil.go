package main

import (
	"os"
	"path/filepath"
	"runtime"
	"slices"
	"strconv"
	"strings"
	"syscall"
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
	if home, err := os.UserHomeDir(); err == nil {
		p.HomePath = home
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
}

// inventoryStatePath mirrors the script's state location:
// ${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik/envanter.tsv.
func inventoryStatePath() string {
	dir := os.Getenv("XDG_STATE_HOME")
	if dir == "" {
		home, err := os.UserHomeDir()
		if err != nil {
			return ""
		}
		dir = filepath.Join(home, ".local", "state")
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
// no inventory has been taken yet.
func (a *App) LastInventory() (RememberedInventory, error) {
	path := inventoryStatePath()
	if path == "" {
		return RememberedInventory{}, nil
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return RememberedInventory{}, nil
	}
	return parseInventoryState(string(data)), nil
}
