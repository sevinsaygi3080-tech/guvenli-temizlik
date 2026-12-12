package main

import (
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func TestScheduledTasksFromShow(t *testing.T) {
	output := `NextElapseUSecRealtime=Mon 2026-12-14 00:00:00 +03
Id=guvenli-temizlik-envanter.timer
LoadState=loaded
ActiveState=active
UnitFileState=enabled

Result=success
ExecMainStatus=0
ExecMainStartTimestamp=
ExecMainExitTimestamp=
Id=guvenli-temizlik-envanter.service
LoadState=loaded
ActiveState=inactive
UnitFileState=static

NextElapseUSecRealtime=
Id=guvenli-temizlik-kesif.timer
LoadState=loaded
ActiveState=inactive
UnitFileState=disabled

Result=success
ExecMainStatus=0
ExecMainStartTimestamp=Sat 2026-12-12 14:34:06 +03
ExecMainExitTimestamp=Sat 2026-12-12 14:34:31 +03
Id=guvenli-temizlik-kesif.service
LoadState=loaded
ActiveState=inactive
UnitFileState=static

Result=success
ExecMainStatus=1
ExecMainStartTimestamp=
ExecMainExitTimestamp=
Id=guvenli-temizlik-cop-kutusu.service
LoadState=not-found
ActiveState=inactive
UnitFileState=
`
	got := scheduledTasksFromShow(output)
	if len(got) != len(scheduledTaskDefinitions) {
		t.Fatalf("görev sayısı = %d, want %d", len(got), len(scheduledTaskDefinitions))
	}

	byID := make(map[string]ScheduledTask, len(got))
	for _, task := range got {
		byID[task.ID] = task
	}

	inventory := byID["envanter"]
	if !inventory.TimerInstalled || !inventory.ServiceInstalled || !inventory.Enabled || !inventory.Active {
		t.Fatalf("envanter zamanlayıcı durumu yanlış: %+v", inventory)
	}
	if inventory.Result != "success" || inventory.StartTimestamp != "" {
		t.Fatalf("henüz çalışmamış envanter servisinin sonucu yanlış: %+v", inventory)
	}
	if inventory.NextElapseTimestamp != "Mon 2026-12-14 00:00:00 +03" {
		t.Fatalf("sonraki tetikleme yanlış: %q", inventory.NextElapseTimestamp)
	}

	discovery := byID["kesif"]
	if discovery.Result != "success" || discovery.ExitStatus != 0 || discovery.StartTimestamp == "" || discovery.ExitTimestamp == "" {
		t.Fatalf("keşif son çalışma bilgisi yanlış: %+v", discovery)
	}
	if discovery.Enabled || discovery.Active {
		t.Fatalf("devre dışı keşif zamanlayıcısı etkin görünmemeli: %+v", discovery)
	}

	trash := byID["cop-kutusu"]
	if trash.TimerInstalled || trash.ServiceInstalled || trash.StartTimestamp != "" {
		t.Fatalf("kurulu olmayan görev yanlış görünüyor: %+v", trash)
	}
}

func TestScheduledTasksFetchesFailureDetail(t *testing.T) {
	if runtime.GOOS != "linux" {
		t.Skip("systemd user units are Linux-specific")
	}
	binDir := t.TempDir()
	fixture := `Result=exit-code
ExecMainStatus=1
ExecMainStartTimestamp=Mon 2026-12-14 00:10:00 +03
ExecMainExitTimestamp=Mon 2026-12-14 00:10:01 +03
Id=guvenli-temizlik-envanter.service
LoadState=loaded
ActiveState=inactive
UnitFileState=static

Result=success
ExecMainStatus=0
ExecMainStartTimestamp=Mon 2026-12-14 00:11:00 +03
ExecMainExitTimestamp=Mon 2026-12-14 00:11:01 +03
Id=guvenli-temizlik-kesif.service
LoadState=loaded
ActiveState=inactive
UnitFileState=static
`
	writeFake := func(name, body string) {
		path := filepath.Join(binDir, name)
		if err := os.WriteFile(path, []byte(body), 0o700); err != nil {
			t.Fatal(err)
		}
	}
	writeFake("systemctl", "#!/bin/sh\nprintf '%s' '"+fixture+"'\n")
	writeFake("journalctl", "#!/bin/sh\nprintf 'eski satır\n2026-12-14 hatalı: disk dolu <x>\nson satır\n'\n")
	t.Setenv("PATH", binDir)

	got := (&App{}).ScheduledTasks()
	if !got.Available {
		t.Fatalf("fake systemctl okunamadı: %+v", got)
	}
	byID := make(map[string]ScheduledTask, len(got.Tasks))
	for _, task := range got.Tasks {
		byID[task.ID] = task
	}
	inv := byID["envanter"]
	if !strings.Contains(inv.FailureDetail, "disk dolu") || !strings.Contains(inv.FailureDetail, "son satır") {
		t.Fatalf("başarısız görevin günlüğü alınmadı: %+v", inv)
	}
	if byID["kesif"].FailureDetail != "" {
		t.Fatalf("başarılı görevin günlüğü alınmamalı: %+v", byID["kesif"])
	}
	if byID["cop-kutusu"].FailureDetail != "" {
		t.Fatalf("kurulu olmayanın günlüğü alınmamalı: %+v", byID["cop-kutusu"])
	}
}

// TestScheduledTasksRealSystemctl exercises the real systemctl when one is
// reachable; machines without a user manager skip instead of failing.
func TestScheduledTasksRealSystemctl(t *testing.T) {
	if runtime.GOOS != "linux" {
		t.Skip("systemd user units are Linux-specific")
	}
	if _, err := exec.LookPath("systemctl"); err != nil {
		t.Skip("systemctl yok")
	}
	probe := exec.Command("systemctl", "--user", "show", "-p", "LoadState", "--value", "default.target")
	if out, err := probe.CombinedOutput(); err != nil || !strings.Contains(string(out), "loaded") {
		t.Skipf("systemd --user erişilemiyor: %v: %s", err, strings.TrimSpace(string(out)))
	}
	got := (&App{}).ScheduledTasks()
	if !got.Available {
		t.Fatalf("gerçek systemctl okunamadı: %+v", got)
	}
	if len(got.Tasks) != len(scheduledTaskDefinitions) {
		t.Fatalf("görev sayısı = %d, want %d", len(got.Tasks), len(scheduledTaskDefinitions))
	}
	for _, task := range got.Tasks {
		if task.ID == "" || task.Label == "" {
			t.Fatalf("eksik kimlikli görev: %+v", task)
		}
	}
}

func TestScheduledTasksReportsSystemdUnavailable(t *testing.T) {
	if runtime.GOOS != "linux" {
		t.Skip("systemd user units are Linux-specific")
	}
	t.Setenv("PATH", t.TempDir())
	got := (&App{}).ScheduledTasks()
	if got.Available {
		t.Fatalf("systemctl yokken Available true: %+v", got)
	}
	if !strings.Contains(got.Message, "systemd --user erişilemiyor") {
		t.Fatalf("systemd yokluğu açıklanmadı: %+v", got)
	}
}

func TestScheduledTasksReadsSystemctlReadOnlyOutput(t *testing.T) {
	if runtime.GOOS != "linux" {
		t.Skip("systemd user units are Linux-specific")
	}
	binDir := t.TempDir()
	fixture := `Result=success
ExecMainStatus=0
ExecMainStartTimestamp=Mon 2026-12-14 00:10:00 +03
ExecMainExitTimestamp=Mon 2026-12-14 00:10:01 +03
Id=guvenli-temizlik-envanter.service
LoadState=loaded
ActiveState=inactive
UnitFileState=static

NextElapseUSecRealtime=Mon 2026-12-14 00:00:00 +03
Id=guvenli-temizlik-envanter.timer
LoadState=loaded
ActiveState=active
UnitFileState=enabled
`
	script := "#!/bin/sh\nprintf '%s' " + "'" + fixture + "'" + "\n"
	path := filepath.Join(binDir, "systemctl")
	if err := os.WriteFile(path, []byte(script), 0o700); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", binDir)

	got := (&App{}).ScheduledTasks()
	if !got.Available {
		t.Fatalf("fake systemctl okunamadı: %+v", got)
	}
	for _, task := range got.Tasks {
		if task.ID == "envanter" {
			if task.Result != "success" || task.StartTimestamp == "" || !task.Enabled || !task.Active {
				t.Fatalf("fake systemctl çıktısı yanlış işlendi: %+v", task)
			}
			return
		}
	}
	t.Fatal("envanter görevi bulunamadı")
}
