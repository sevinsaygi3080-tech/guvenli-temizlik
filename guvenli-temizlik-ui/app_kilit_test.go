package main

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
)

// While a script run is in progress (runMu held), a second run must fail
// early with a clear message instead of spawning a process that the
// script's flock would reject.
func TestRunScriptBusyGuard(t *testing.T) {
	a := &App{}
	a.runMu.Lock()
	defer a.runMu.Unlock()
	_, err := a.runScriptContext(context.Background(), "--dogrula")
	if err == nil || !strings.Contains(err.Error(), "sürüyor") {
		t.Fatalf("meşgul koruması yanlış: %v", err)
	}
}

// Cancellation must kill descendants that inherit the script's flock fd, so
// both the child and the lock are gone before a subsequent script run starts.
func TestRunScriptCancelKillsChildrenAndReleasesLock(t *testing.T) {
	tmp := t.TempDir()
	t.Setenv("TMPDIR", tmp)
	childPIDFile := filepath.Join(tmp, "child.pid")
	t.Setenv("CHILD_PID_FILE", childPIDFile)

	script := filepath.Join(tmp, "fake-cleanup.sh")
	body := `#!/usr/bin/env bash
set -euo pipefail
lock_file="${TMPDIR}/guvenli-temizlik-${UID}.lock"
exec 9>>"$lock_file"
flock -n 9
: >"$lock_file"
echo "$$" >>"$lock_file"
if [[ ${1:-} == wait-child ]]; then
    sleep 30 &
    child=$!
    echo "$child" >"$CHILD_PID_FILE"
    wait "$child"
else
    echo lock-acquired
fi
`
	if err := os.WriteFile(script, []byte(body), 0o700); err != nil {
		t.Fatal(err)
	}

	a := &App{scriptPath: script}
	ctx, cancel := context.WithCancel(context.Background())
	runDone := make(chan error, 1)
	go func() {
		_, err := a.runScriptContext(ctx, "wait-child")
		runDone <- err
	}()

	var childPID int
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		if data, err := os.ReadFile(childPIDFile); err == nil {
			childPID, err = strconv.Atoi(strings.TrimSpace(string(data)))
			if err == nil && childPID > 0 {
				break
			}
		}
		time.Sleep(10 * time.Millisecond)
	}
	if childPID <= 0 {
		cancel()
		select {
		case <-runDone:
		case <-time.After(5 * time.Second):
		}
		t.Fatal("iptal edilecek çocuk süreç başlatılmadı")
	}

	cancel()
	select {
	case err := <-runDone:
		if err == nil || !strings.Contains(err.Error(), "iptal edildi") {
			t.Fatalf("iptal sonucu bekleniyordu, hata: %v", err)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("iptal edilen betik zamanında sonlanmadı")
	}

	if err := waitForProcessExit(childPID, 3*time.Second); err != nil {
		t.Fatal(err)
	}

	ctx2, cancel2 := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel2()
	output, err := a.runScriptContext(ctx2)
	if err != nil {
		t.Fatalf("iptalden sonra kilit alınamadı: %v", err)
	}
	if !strings.Contains(output, "lock-acquired") {
		t.Fatalf("kilit alındı onayı eksik: %q", output)
	}
}

func waitForProcessExit(pid int, timeout time.Duration) error {
	deadline := time.Now().Add(timeout)
	procStat := filepath.Join("/proc", strconv.Itoa(pid), "stat")
	for time.Now().Before(deadline) {
		data, err := os.ReadFile(procStat)
		if os.IsNotExist(err) {
			return nil
		}
		if err == nil {
			// The command name can contain spaces and parentheses; fields after
			// the final ')' begin with state, followed by the parent PID.
			if end := strings.LastIndexByte(string(data), ')'); end >= 0 {
				fields := strings.Fields(string(data)[end+1:])
				if len(fields) > 0 && fields[0] == "Z" {
					return nil // Killed; awaiting init's reap is harmless here.
				}
			}
		}
		time.Sleep(10 * time.Millisecond)
	}
	return fmt.Errorf("çocuk süreç PID %d iptalden sonra hâlâ çalışıyor", pid)
}
