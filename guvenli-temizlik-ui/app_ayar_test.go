package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestXdgDirIgnoresRelativeValue(t *testing.T) {
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("XDG_STATE_HOME", "relative/state")
	got, err := xdgDir("XDG_STATE_HOME", ".local", "state")
	if err != nil {
		t.Fatal(err)
	}
	want := filepath.Join(home, ".local", "state")
	if got != want {
		t.Fatalf("göreli XDG değeri yoksayılmalı: got %q want %q", got, want)
	}

	abs := filepath.Join(home, "xdg//")
	t.Setenv("XDG_STATE_HOME", abs)
	got, err = xdgDir("XDG_STATE_HOME", ".local", "state")
	if err != nil {
		t.Fatal(err)
	}
	if want := filepath.Clean(abs); got != want {
		t.Fatalf("mutlak XDG değeri temizlenmeli: got %q want %q", got, want)
	}
}

// Yinelenen anahtarlarda betik okuyucusuyla aynı kural: ortam değişkeni
// yokken ilk değer kazanır; yazma ilk eşleşmeyi değiştirip sonrakileri
// düşürdüğünden yeni değer bir sonraki okumada etkili olur.
func TestKesifAyarlariNoHomeDoesNotUseCwd(t *testing.T) {
	// HOME yok/göreliyken ve XDG göreli/boşken CWD'ye düşülmemeli (install.sh ile aynı sınıf).
	for _, home := range []string{"", "relative/home"} {
		t.Run("HOME="+home, func(t *testing.T) {
			t.Setenv("HOME", home)
			t.Setenv("XDG_CONFIG_HOME", "relative/conf")
			os.Unsetenv("KESIF_ALERT_BYTES")
			os.Unsetenv("KESIF_ALERT_PCT")

			a := &App{}
			got := a.KesifAyarlari()
			if got.ConfigPath != "" {
				t.Fatalf("HOME geçersizken CWD'ye düşmemeli: %q", got.ConfigPath)
			}
			if got.AlertBytes != 2147483648 || got.AlertPct != 50 {
				t.Fatalf("varsayılanlar dönmeli: %+v", got)
			}
			if err := a.KesifAyarlariKaydet(123, 10); err == nil {
				t.Fatal("HOME geçersizken kayıt hata döndürmeli")
			}
		})
	}
}

func TestKesifAyarlariDuplicateKeys(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("XDG_CONFIG_HOME", dir)
	os.Unsetenv("KESIF_ALERT_BYTES")
	os.Unsetenv("KESIF_ALERT_PCT")

	conf := filepath.Join(dir, "guvenli-temizlik.conf")
	body := "KESIF_ALERT_BYTES=100\nKESIF_ALERT_PCT=10\nKESIF_ALERT_BYTES=300\nKESIF_ALERT_PCT=30\n"
	if err := os.WriteFile(conf, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
	a := &App{}
	got := a.KesifAyarlari()
	if got.AlertBytes != 100 || got.AlertPct != 10 {
		t.Fatalf("ilk değer kazanmalıydı: %+v", got)
	}
	if err := a.KesifAyarlariKaydet(200, 25); err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(conf)
	if err != nil {
		t.Fatal(err)
	}
	text := string(data)
	if strings.Count(text, "KESIF_ALERT_BYTES=") != 1 || !strings.Contains(text, "KESIF_ALERT_BYTES=200") {
		t.Fatalf("anahtar tekilleşmedi ya da yeni değer yazılmadı:\n%s", text)
	}
	if strings.Count(text, "KESIF_ALERT_PCT=") != 1 || !strings.Contains(text, "KESIF_ALERT_PCT=25") {
		t.Fatalf("anahtar tekilleşmedi ya da yeni değer yazılmadı:\n%s", text)
	}
	got = a.KesifAyarlari()
	if got.AlertBytes != 200 || got.AlertPct != 25 {
		t.Fatalf("kayıt sonrası değerler yanlış: %+v", got)
	}
}

func TestKesifAyarlariDefaultsAndSave(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("XDG_CONFIG_HOME", dir)
	t.Setenv("KESIF_ALERT_BYTES", "")
	os.Unsetenv("KESIF_ALERT_BYTES")
	os.Unsetenv("KESIF_ALERT_PCT")

	a := &App{}
	got := a.KesifAyarlari()
	if got.AlertBytes != 2147483648 || got.AlertPct != 50 || got.EnvOverride {
		t.Fatalf("varsayılanlar yanlış: %+v", got)
	}
	if got.ConfigPath != filepath.Join(dir, "guvenli-temizlik.conf") {
		t.Fatalf("config yolu yanlış: %s", got.ConfigPath)
	}

	// Var olan başka anahtar ve yorum korunarak yazılır.
	conf := filepath.Join(dir, "guvenli-temizlik.conf")
	if err := os.WriteFile(conf, []byte("ATLA=apt\n# korunacak yorum\nKESIF_ALERT_BYTES=100\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := a.KesifAyarlariKaydet(200, 25); err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(conf)
	if err != nil {
		t.Fatal(err)
	}
	text := string(data)
	for _, want := range []string{"ATLA=apt", "# korunacak yorum", "KESIF_ALERT_BYTES=200", "KESIF_ALERT_PCT=25"} {
		if !strings.Contains(text, want) {
			t.Fatalf("yapılandırma %q içermiyor:\n%s", want, text)
		}
	}
	if strings.Count(text, "KESIF_ALERT_BYTES=") != 1 {
		t.Fatalf("anahtar tekilleşmedi:\n%s", text)
	}

	got = a.KesifAyarlari()
	if got.AlertBytes != 200 || got.AlertPct != 25 {
		t.Fatalf("kayıt sonrası değerler yanlış: %+v", got)
	}

	// Ortam değişkeni yapılandırmayı ezer ve işaretlenir.
	t.Setenv("KESIF_ALERT_BYTES", "999")
	got = a.KesifAyarlari()
	if !got.EnvOverride || got.AlertBytes != 999 {
		t.Fatalf("ortam önceliği yanlış: %+v", got)
	}
	os.Unsetenv("KESIF_ALERT_BYTES")

	if err := a.KesifAyarlariKaydet(100, 101); err == nil {
		t.Fatal("yüzde > 100 kabul edilmemeliydi")
	}
	if err := a.KesifAyarlariKaydet(-1, 50); err == nil {
		t.Fatal("negatif bayt kabul edilmemeliydi")
	}
}
