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

// --- Zamanlanmış görev yönetimi (kur/etkinleştir/kaldır) ---

func fakeSystemctlLogger(t *testing.T, failVerb string) string {
	t.Helper()
	dir := t.TempDir()
	logPath := filepath.Join(dir, "systemctl.log")
	script := "#!/bin/sh\n" +
		"printf '%s\\n' \"$*\" >> \"" + logPath + "\"\n"
	if failVerb != "" {
		script += "case \" $* \" in *\" " + failVerb + " \"*) echo 'fake systemctl hatası: " + failVerb + "' >&2; exit 1 ;; esac\n"
	}
	script += "exit 0\n"
	if err := os.WriteFile(filepath.Join(dir, "systemctl"), []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PATH", dir+string(os.PathListSeparator)+os.Getenv("PATH"))
	return logPath
}

func readFakeSystemctlLog(t *testing.T, logPath string) string {
	t.Helper()
	data, err := os.ReadFile(logPath)
	if err != nil {
		return ""
	}
	return string(data)
}

func TestSetScheduledTaskEnabled(t *testing.T) {
	logPath := fakeSystemctlLogger(t, "")
	app := &App{}
	if _, err := app.SetScheduledTaskEnabled("kesif", true); err != nil {
		t.Fatalf("etkinleştirme hatası: %v", err)
	}
	if _, err := app.SetScheduledTaskEnabled("kesif", false); err != nil {
		t.Fatalf("devre dışı bırakma hatası: %v", err)
	}
	log := readFakeSystemctlLog(t, logPath)
	if !strings.Contains(log, "enable --now guvenli-temizlik-kesif.timer") {
		t.Errorf("enable çağrısı yok:\n%s", log)
	}
	if !strings.Contains(log, "disable --now guvenli-temizlik-kesif.timer") {
		t.Errorf("disable çağrısı yok:\n%s", log)
	}
}

func TestScheduledTaskManagementRejectsUnknownID(t *testing.T) {
	logPath := fakeSystemctlLogger(t, "")
	app := &App{}
	for name, call := range map[string]func() error{
		"enable":    func() error { _, err := app.SetScheduledTaskEnabled("yok-gorev", true); return err },
		"install":   func() error { _, err := app.InstallScheduledTask("yok-gorev"); return err },
		"uninstall": func() error { _, err := app.UninstallScheduledTask("yok-gorev"); return err },
	} {
		if err := call(); err == nil {
			t.Errorf("%s: bilinmeyen görev kabul edildi", name)
		}
	}
	if log := readFakeSystemctlLog(t, logPath); strings.Contains(log, "yok-gorev") {
		t.Errorf("bilinmeyen görev systemctl'e ulaştı:\n%s", log)
	}
}

func TestSetScheduledTaskEnabledFailure(t *testing.T) {
	fakeSystemctlLogger(t, "enable")
	app := &App{}
	got, err := app.SetScheduledTaskEnabled("envanter", true)
	if err == nil {
		t.Fatal("systemctl hatası yutulmamalıydı")
	}
	if !strings.Contains(err.Error(), "fake systemctl hatası") {
		t.Errorf("hata çıktısı içermiyor: %v", err)
	}
	if !got.Available {
		t.Errorf("hata durumunda da güncel liste dönmeliydi: %+v", got)
	}
}

func writeUnitFixtures(t *testing.T, root string) {
	t.Helper()
	dir := filepath.Join(root, "systemd")
	if err := os.MkdirAll(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"guvenli-temizlik-kesif.service", "guvenli-temizlik-kesif.timer", "guvenli-temizlik-bildirim.service"} {
		if err := os.WriteFile(filepath.Join(dir, name), []byte("# fikstür: "+name+"\n"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.WriteFile(filepath.Join(root, "guvenli-temizlik.sh"), []byte("#!/bin/sh\n"), 0o755); err != nil {
		t.Fatal(err)
	}
}

func TestInstallScheduledTask(t *testing.T) {
	root := t.TempDir()
	writeUnitFixtures(t, root)
	configHome := filepath.Join(root, "config")
	t.Setenv("XDG_CONFIG_HOME", configHome)
	logPath := fakeSystemctlLogger(t, "")
	app := &App{scriptPath: filepath.Join(root, "guvenli-temizlik.sh")}
	if _, err := app.InstallScheduledTask("kesif"); err != nil {
		t.Fatalf("kurulum hatası: %v", err)
	}
	destDir := filepath.Join(configHome, "systemd", "user")
	for _, name := range []string{"guvenli-temizlik-kesif.service", "guvenli-temizlik-kesif.timer", "guvenli-temizlik-bildirim.service"} {
		data, err := os.ReadFile(filepath.Join(destDir, name))
		if err != nil {
			t.Fatalf("%s kopyalanmadı: %v", name, err)
		}
		if !strings.Contains(string(data), "# fikstür:") {
			t.Errorf("%s içeriği bozuk: %q", name, data)
		}
	}
	log := readFakeSystemctlLog(t, logPath)
	reloadAt := strings.Index(log, "daemon-reload")
	enableAt := strings.Index(log, "enable --now guvenli-temizlik-kesif.timer")
	if reloadAt < 0 || enableAt < 0 || reloadAt > enableAt {
		t.Errorf("daemon-reload enable'dan önce gelmeliydi:\n%s", log)
	}
}

func TestInstallScheduledTaskMissingSource(t *testing.T) {
	if _, err := os.Stat("/usr/lib/systemd/user/guvenli-temizlik-kesif.timer"); err == nil {
		t.Skip("birimler sistemde kurulu")
	}
	root := t.TempDir()
	t.Setenv("XDG_CONFIG_HOME", filepath.Join(root, "config"))
	fakeSystemctlLogger(t, "")
	app := &App{scriptPath: filepath.Join(root, "guvenli-temizlik.sh")}
	if _, err := app.InstallScheduledTask("kesif"); err == nil {
		t.Fatal("kaynak yokken kurulum başarılı sayılmamalıydı")
	}
}

func TestUninstallScheduledTaskKeepsFilesWhenDisableFails(t *testing.T) {
	root := t.TempDir()
	configHome := filepath.Join(root, "config")
	destDir := filepath.Join(configHome, "systemd", "user")
	if err := os.MkdirAll(destDir, 0o755); err != nil {
		t.Fatal(err)
	}
	names := []string{"guvenli-temizlik-envanter.service", "guvenli-temizlik-envanter.timer"}
	for _, name := range names {
		if err := os.WriteFile(filepath.Join(destDir, name), []byte("# fikstür\n"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	t.Setenv("XDG_CONFIG_HOME", configHome)
	fakeSystemctlLogger(t, "disable")
	app := &App{}
	_, err := app.UninstallScheduledTask("envanter")
	if err == nil {
		t.Fatal("disable başarısızken kaldırma hata döndürmeliydi")
	}
	if !strings.Contains(err.Error(), "fake systemctl hatası") {
		t.Errorf("systemctl tanısı hataya taşınmadı: %v", err)
	}
	for _, name := range names {
		if _, err := os.Stat(filepath.Join(destDir, name)); err != nil {
			t.Errorf("%s silinmemeliydi: %v", name, err)
		}
	}
}

func TestUninstallScheduledTask(t *testing.T) {
	root := t.TempDir()
	configHome := filepath.Join(root, "config")
	destDir := filepath.Join(configHome, "systemd", "user")
	if err := os.MkdirAll(destDir, 0o755); err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"guvenli-temizlik-envanter.service", "guvenli-temizlik-envanter.timer"} {
		if err := os.WriteFile(filepath.Join(destDir, name), []byte("# fikstür\n"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	t.Setenv("XDG_CONFIG_HOME", configHome)
	logPath := fakeSystemctlLogger(t, "")
	app := &App{}
	if _, err := app.UninstallScheduledTask("envanter"); err != nil {
		t.Fatalf("kaldırma hatası: %v", err)
	}
	for _, name := range []string{"guvenli-temizlik-envanter.service", "guvenli-temizlik-envanter.timer"} {
		if _, err := os.Stat(filepath.Join(destDir, name)); !os.IsNotExist(err) {
			t.Errorf("%s kaldırılmalıydı (stat err: %v)", name, err)
		}
	}
	log := readFakeSystemctlLog(t, logPath)
	if !strings.Contains(log, "disable --now guvenli-temizlik-envanter.timer") {
		t.Errorf("disable çağrısı yok:\n%s", log)
	}
	if !strings.Contains(log, "daemon-reload") {
		t.Errorf("daemon-reload yok:\n%s", log)
	}
}
