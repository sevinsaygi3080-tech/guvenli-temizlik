package main

import (
	"fmt"
	"os"
	"path/filepath"
	"testing"
)

func mustRun(status, detail string) *stepRunInfo {
	return &stepRunInfo{Status: status, When: "2026-01-01 10:00:00", Detail: detail}
}

func TestAreaForStepClassification(t *testing.T) {
	cases := []struct {
		name     string
		disabled bool
		last     *stepRunInfo
		state    string
		channel  string
		code     string
	}{
		{"kalıcı kapalı kabul", true, mustRun("atlandi", "G3"), "kapali", "kabul", "G3"},
		{"kapalı öncelikli maddi kodu ezmez", true, mustRun("atlandi", "G8"), "kapali", "kabul", "G8"},
		{"araç yok maddi", false, mustRun("atlandi", "G7"), "uygulanamadi", "maddi", "G7"},
		{"yol yok maddi", false, mustRun("atlandi", "G8"), "uygulanamadi", "maddi", "G8"},
		{"kaynak yok maddi", false, mustRun("atlandi", "G9"), "uygulanamadi", "maddi", "G9"},
		{"ölçülen sıfır maddi", false, mustRun("atlandi", "G1"), "uygulanamadi", "maddi", "G1"},
		{"eşik altı maddi", false, mustRun("atlandi", "G2:300"), "uygulanamadi", "maddi", "G2"},
		{"geçici hayır açık kalır", false, mustRun("atlandi", "G3"), "acik", "", "G3"},
		{"kayıt yok bilgisiel", false, nil, "bilinmiyor", "bilgisel", ""},
		{"yalnız başladı bilgisiel", false, mustRun("basladi", ""), "bilinmiyor", "bilgisel", ""},
		{"eski serbest metin bilgisiel", false, mustRun("atlandi", "kazanç ölçülemedi"), "bilinmiyor", "bilgisel", ""},
		{"duruma uymayan kod bilgisiel", false, mustRun("atlandi", "G4:1:0"), "bilinmiyor", "bilgisel", "G4"},
		{"bitmiş koşu açık", false, mustRun("bitti", "G6:100"), "acik", "", "G6"},
		{"hatalı koşu açık", false, mustRun("hata", "G4:1:-"), "acik", "", "G4"},
	}
	for _, c := range cases {
		area := areaForStep("docker", c.disabled, c.last)
		if area.State != c.state || area.Channel != c.channel || area.LastCode != c.code {
			t.Errorf("%s: got state=%q channel=%q code=%q, want %q/%q/%q",
				c.name, area.State, area.Channel, area.LastCode, c.state, c.channel, c.code)
		}
	}
}

func TestParseStepDetailCodeStrict(t *testing.T) {
	cases := map[string]string{
		"G7": "G7", "G2:300": "G2", "G6:-": "G6", "G4:1:250": "G4",
		"G1:5": "", "G9:1": "", "G0": "", "G10": "", "": "",
		"kazanç ölçülemedi": "", "G6": "",
	}
	for in, want := range cases {
		if got := parseStepDetailCode(in); got != want {
			t.Errorf("parseStepDetailCode(%q) = %q, beklenen %q", in, got, want)
		}
	}
}

func kararAlaniEnv(t *testing.T, journalBody string, atla string) {
	t.Helper()
	home := t.TempDir()
	state := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("XDG_STATE_HOME", state)
	t.Setenv("ATLA", atla)
	if journalBody != "" {
		dir := filepath.Join(state, "guvenli-temizlik")
		if err := os.MkdirAll(dir, 0o755); err != nil {
			t.Fatal(err)
		}
		p := filepath.Join(dir, "islem-gunlugu-adimlar.tsv")
		if err := os.WriteFile(p, []byte(journalBody), 0o644); err != nil {
			t.Fatal(err)
		}
	}
}

func TestDecisionAreaCountsAndStates(t *testing.T) {
	body := "# zincir\tx\n" +
		"bitti\tapt\t2026-01-01 10:00:00\tG6:100\n" +
		"atlandi\tnpm\t2026-01-02 10:00:00\tG7\n" +
		"atlandi\tpip\t2026-01-03 10:00:00\tG2:300\n" +
		"atlandi\tcache\t2026-01-04 10:00:00\tG3\n" +
		"basladi\tcrash\t2026-01-05 10:00:00\t\n" +
		"atlandi\toldlogs\t2026-01-06 10:00:00\t0 B, sorulmadı\n"
	kararAlaniEnv(t, body, "docker")
	app := &App{}
	info, err := app.DecisionArea()
	if err != nil {
		t.Fatal(err)
	}
	if info.Total != 15 || info.Selectable != 14 || info.ClosedAcceptance != 1 {
		t.Fatalf("toplam/seçilebilir yanlış: %+v", info)
	}
	// npm+pip maddi; crash (basladi) + oldlogs (eski metin) + geri kalan 8 kayıtsız = 10 bilinmiyor.
	if info.UnavailableMaterial != 2 {
		t.Fatalf("maddi sayısı yanlış: %+v", info)
	}
	if info.Unknown != 10 {
		t.Fatalf("bilgisiel sayısı yanlış: %+v", info)
	}
	byID := map[string]StepArea{}
	for _, s := range info.Steps {
		byID[s.ID] = s
	}
	if byID["docker"].State != "kapali" || byID["docker"].Channel != "kabul" {
		t.Fatalf("docker kapalı/kabul olmalı: %+v", byID["docker"])
	}
	if byID["apt"].State != "acik" || byID["cache"].State != "acik" {
		t.Fatalf("apt/cache açık olmalı: %+v %+v", byID["apt"], byID["cache"])
	}
	if byID["npm"].State != "uygulanamadi" {
		t.Fatalf("npm uygulanamadı olmalı: %+v", byID["npm"])
	}
}

func TestDecisionAreaEventsTimeline(t *testing.T) {
	body := "atlandi\tpip\t2026-01-01 10:00:00\tG3\n" +
		"bitti\tnpm\t2026-01-01 11:00:00\tG6:100\n" +
		"atlandi\tnpm\t2026-01-02 10:00:00\tG7\n" +
		"atlandi\tcrash\t2026-01-03 10:00:00\tG1\n" +
		"atlandi\toldlogs\t2026-01-04 10:00:00\tsorulmadı\n" +
		"hata\tapt\t2026-01-05 10:00:00\tG4:1:0\n"
	kararAlaniEnv(t, body, "")
	info, err := (&App{}).DecisionArea()
	if err != nil {
		t.Fatal(err)
	}
	if len(info.Events) != 3 {
		t.Fatalf("3 daralma olayı bekleniyordu: %+v", info.Events)
	}
	// Yenisi üstte.
	if info.Events[0].StepID != "crash" || info.Events[0].Channel != "maddi" || info.Events[0].Code != "G1" {
		t.Fatalf("en güncel olay yanlış: %+v", info.Events[0])
	}
	if info.Events[2].StepID != "pip" || info.Events[2].Channel != "kabul" {
		t.Fatalf("en eski olay yanlış: %+v", info.Events[2])
	}
}

func TestDecisionAreaEventLimit(t *testing.T) {
	body := ""
	for i := 1; i <= 25; i++ {
		body += fmt.Sprintf("atlandi\tpip\t2026-01-%02d 10:00:00\tG8\n", i)
		body += fmt.Sprintf("bitti\tapt\t2026-01-%02d 11:00:00\tG6:1\n", i)
	}
	kararAlaniEnv(t, body, "")
	info, err := (&App{}).DecisionArea()
	if err != nil {
		t.Fatal(err)
	}
	if len(info.Events) != areaEventLimit {
		t.Fatalf("pencere %d olay olmalı: %d", areaEventLimit, len(info.Events))
	}
	if info.Events[0].When != "2026-01-25 10:00:00" {
		t.Fatalf("en güncel olay başta olmalı: %+v", info.Events[0])
	}
}

func TestDecisionAreaMissingJournal(t *testing.T) {
	kararAlaniEnv(t, "", "")
	info, err := (&App{}).DecisionArea()
	if err != nil {
		t.Fatal(err)
	}
	if info.Total != 15 || info.Unknown != 15 || len(info.Events) != 0 {
		t.Fatalf("günlük yokken hepsi bilinmiyor olmalı: %+v", info)
	}
}

func TestDecisionAreaInterruptedRun(t *testing.T) {
	kararAlaniEnv(t, "bitti\tdocker\t2026-01-01 10:00:00\tG6:100\n"+"basladi\tdocker\t2026-01-01 10:05:00\t\n", "")
	info, err := (&App{}).DecisionArea()
	if err != nil {
		t.Fatal(err)
	}
	for _, a := range info.Steps {
		if a.ID == "docker" {
			if a.State != "bilinmiyor" || a.Channel != "bilgisel" || a.LastStatus != "basladi" {
				t.Fatalf("kesintili koşu terminali baskılamalı, gelen: %+v", a)
			}
			return
		}
	}
	t.Fatal("docker adımı bulunamadı")
}
