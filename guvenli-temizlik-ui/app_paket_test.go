package main

import (
	"errors"
	"strings"
	"testing"
)

// Doğrulama, betik yolundan önce gelir: boş liste ve bilinmeyen tür, betik
// bulunmasa bile anlaşılır hatalarla reddedilir.
func TestRemoveValidation(t *testing.T) {
	a := &App{}
	if _, err := a.RemovePackages(nil, false); err == nil {
		t.Fatal("boş paket listesi hata vermeli")
	}
	if _, err := a.RemoveApps("apt", []string{"bash"}); err == nil {
		t.Fatal("bilinmeyen uygulama türü hata vermeli")
	}
	if _, err := a.RemoveApps("snap", nil); err == nil {
		t.Fatal("boş uygulama listesi hata vermeli")
	}
}

func TestScanPackagesParsesReport(t *testing.T) {
	body := `{"local":[{"name":"ffmpeg","version":"6.1","arch":"amd64","sizeBytes":123,"manual":true}],` +
		`"thirdParty":[{"name":"google-chrome","version":"120.0"}],` +
		`"snap":[{"name":"hello","version":"1.0"}],` +
		`"flatpak":[],` +
		`"appImage":[{"name":"Guvenli_Temizlik-1.0.79-x86_64.AppImage","app":"Guvenli_Temizlik","latest":true}]}`
	app := &App{scriptPath: writeStubScript(t, body, 0, "ok\n")}

	groups, err := app.ScanPackages()
	if err != nil {
		t.Fatalf("ScanPackages hata verdi: %v", err)
	}
	if len(groups.Local) != 1 || groups.Local[0].Name != "ffmpeg" ||
		groups.Local[0].Version != "6.1" || !groups.Local[0].Manual ||
		groups.Local[0].SizeBytes != 123 {
		t.Errorf("local grubu yanlış: %+v", groups.Local)
	}
	if len(groups.ThirdParty) != 1 || groups.ThirdParty[0].Name != "google-chrome" {
		t.Errorf("thirdParty grubu yanlış: %+v", groups.ThirdParty)
	}
	if len(groups.Snap) != 1 || groups.Snap[0].Name != "hello" {
		t.Errorf("snap grubu yanlış: %+v", groups.Snap)
	}
	if len(groups.AppImage) != 1 || !groups.AppImage[0].Latest ||
		groups.AppImage[0].App != "Guvenli_Temizlik" {
		t.Errorf("appImage grubu yanlış: %+v", groups.AppImage)
	}

	if _, err := (&App{}).ScanPackages(); !errors.Is(err, errScriptMissing) {
		t.Errorf("betik yokken errScriptMissing bekleniyordu, gelen: %v", err)
	}
	bad := &App{scriptPath: writeStubScript(t, "{bozuk json", 0, "")}
	if _, err := bad.ScanPackages(); err == nil || !strings.Contains(err.Error(), "ayrıştırılamadı") {
		t.Errorf("bozuk rapor ayrıştırma hatasıyla dönmeliydi, gelen: %v", err)
	}
}

func TestRemovePackagesAndAppsArgs(t *testing.T) {
	app := &App{scriptPath: writeArgsStub(t)}
	flat := func(out string) string { return strings.Join(strings.Fields(out), " ") }

	out, err := app.RemovePackages([]string{"ffmpeg", "vlc"}, true)
	if err != nil {
		t.Fatalf("RemovePackages hata verdi: %v", err)
	}
	if got := flat(out); got != "--paket-kaldir --simulasyon -- ffmpeg vlc" {
		t.Errorf("simülasyon argümanları yanlış: %q", got)
	}

	out, err = app.RemovePackages([]string{"ffmpeg"}, false)
	if err != nil {
		t.Fatalf("RemovePackages hata verdi: %v", err)
	}
	if got := flat(out); got != "--paket-kaldir -- ffmpeg" {
		t.Errorf("gerçek kaldırma argümanları yanlış: %q", got)
	}

	out, err = app.RemoveApps("snap", []string{"hello"})
	if err != nil {
		t.Fatalf("RemoveApps hata verdi: %v", err)
	}
	if got := flat(out); got != "--uygulama-kaldir snap -- hello" {
		t.Errorf("snap argümanları yanlış: %q", got)
	}

	out, err = app.RemoveApps("flatpak", []string{"org.example.App"})
	if err != nil {
		t.Fatalf("RemoveApps hata verdi: %v", err)
	}
	if got := flat(out); got != "--uygulama-kaldir flatpak -- org.example.App" {
		t.Errorf("flatpak argümanları yanlış: %q", got)
	}
}
