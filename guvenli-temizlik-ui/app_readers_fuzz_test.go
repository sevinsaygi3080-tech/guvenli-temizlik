package main

import (
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
)

// TSV okuyucuları için fuzz hedefleri (madde 2): plan ayrıştırıcısından
// (FuzzReadPlan, madde 8) sonra kalan günlük/karar/deneme/iz okuyucuları
// da rastgele girdide paniklememeli ve yapısal değişmezlerini korumalı.
// Tohumlar normal `go test` koşusunda birim test olarak koşulur; geniş
// tarama: go test -run FuzzRead -fuzz FuzzReadStepRuns -fuzztime 60s

func writeFuzzTSV(t *testing.T, data string) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), "fuzz.tsv")
	if err := os.WriteFile(path, []byte(data), 0o600); err != nil {
		t.Fatal(err)
	}
	return path
}

func FuzzReadDecisions(f *testing.F) {
	f.Add("2026-01-02 10:00:00\tdocker\thayır\t2\n")
	f.Add("2026-01-02 10:00:00\tpip\tevet\n")
	f.Add("garbage\n")
	f.Add("")
	f.Fuzz(func(t *testing.T, data string) {
		times, reasons := readDecisions(writeFuzzTSV(t, data))
		for id, reason := range reasons {
			if reason < 1 || reason > 3 {
				t.Errorf("geçersiz gerekçe kodu: %q=%d", id, reason)
			}
			if _, ok := times[id]; !ok {
				t.Errorf("gerekçe zamanı olmayan adımda gerekçe taşıyor: %q", id)
			}
		}
	})
}

func FuzzReadStepRuns(f *testing.F) {
	f.Add("bitti\tapt\t2026-01-02 10:00:00\tG6:2048\n")
	f.Add("basladi\tdocker\t2026-01-03 10:00:00\t\natlandi\tdocker\t2026-01-03 11:00:00\tG8\n")
	f.Add("bilinmez\tx\ty\tz\n")
	f.Add("")
	f.Fuzz(func(t *testing.T, data string) {
		for step, info := range readStepRuns(writeFuzzTSV(t, data)) {
			switch info.Status {
			case "bitti", "hata", "atlandi", "basladi":
			default:
				t.Errorf("adım %q geçersiz durum taşıyor: %q", step, info.Status)
			}
		}
	})
}

func FuzzReadStepEvents(f *testing.F) {
	f.Add("atlandi\tpip\t2026-01-02 10:00:00\tG8\n")
	f.Add("# yorum\nbasladi\tapt\t2026-01-02 10:00:00\n")
	f.Add("\x01\t\xff\t\t\n")
	f.Add("")
	f.Fuzz(func(t *testing.T, data string) {
		for _, ev := range readStepEvents(writeFuzzTSV(t, data)) {
			switch ev.Status {
			case "bitti", "hata", "atlandi", "basladi":
			default:
				t.Errorf("geçersiz olay durumu: %q", ev.Status)
			}
			if ev.Step == "" {
				t.Error("boş adımlı olay kabul edildi")
			}
		}
	})
}

func FuzzReadIslemGunlugu(f *testing.F) {
	f.Add("# durum\thazir\nbitti\tapt\t/home/x/a\tI9:100\n")
	f.Add("hata\tpip\t/home/x/b\tI12:hata-mesaji\nbasladi\tdup\t/home/x/c\t\n")
	f.Add("garbage\t\x01\n")
	f.Add("")
	f.Fuzz(func(t *testing.T, data string) {
		_, text := readIslemGunlugu(writeFuzzTSV(t, data))
		if n := strings.Count(text, "[KALDI]"); n > 30 {
			t.Errorf("en fazla 30 KALDI satırı beklenirdi, %d bulundu", n)
		}
		if n := strings.Count(text, "[HATA]"); n > 20 {
			t.Errorf("en fazla 20 HATA satırı beklenirdi, %d bulundu", n)
		}
	})
}

func FuzzReadTrialHistory(f *testing.F) {
	f.Add("2026-01-02 10:00:00\t100\t100\ttuttu\n")
	f.Add("2026-01-02 10:00:00\t\t\tbelirlenemiyor\n")
	f.Add("x\ty\tz\tbilinmez\n")
	f.Add("")
	f.Fuzz(func(t *testing.T, data string) {
		recs, err := readTrialHistory(writeFuzzTSV(t, data), 10)
		if err != nil {
			t.Fatalf("okunabilir dosya hata döndürdü: %v", err)
		}
		if len(recs) > 10 {
			t.Errorf("sınır aşıldı: %d kayıt", len(recs))
		}
		for _, rec := range recs {
			switch rec.Verdict {
			case "tuttu", "tutmadı", "belirlenemiyor":
			default:
				t.Errorf("geçersiz hüküm: %q", rec.Verdict)
			}
			// Baytlar JSON sözleşmesinde dizge: değişmezler sayısal karsilikla sinanir.
			exp, errE := strconv.ParseInt(rec.ExpectedBytes, 10, 64)
			act, errA := strconv.ParseInt(rec.ActualBytes, 10, 64)
			if errE != nil || errA != nil {
				t.Errorf("bayt dizeleri çözülemiyor: %q/%q", rec.ExpectedBytes, rec.ActualBytes)
				continue
			}
			if exp < -1 || act < -1 {
				t.Errorf("bayt değeri -1 altına indi: %d/%d", exp, act)
			}
			if (exp < 0 || act < 0) && rec.Verdict != "belirlenemiyor" {
				t.Errorf("ölçülemeyen hücre hüküm taşıyor: %q", rec.Verdict)
			}
		}
	})
}

func FuzzReadFolderTrace(f *testing.F) {
	f.Add("2026-01-02 10:00:00\thariç\t/home/x/klasör\tkullanıcı\n")
	f.Add("2026-01-02 10:00:00\tgeri-alindi\t/home/x/a\t\n")
	f.Add("zaman\tolay\trelative/yol\tkaynak\n")
	f.Add("")
	f.Fuzz(func(t *testing.T, data string) {
		events, err := readFolderTrace(writeFuzzTSV(t, data))
		if err != nil {
			t.Fatalf("okunabilir dosya hata döndürdü: %v", err)
		}
		for _, ev := range events {
			if !filepath.IsAbs(ev.path) {
				t.Errorf("göreceli yol kabul edildi: %q", ev.path)
			}
		}
	})
}

func FuzzReadConfigValue(f *testing.F) {
	f.Add("ATLA=apt,docker\n# yorum\nEVET=1\n")
	f.Add("ATLA = pip # satır sonu yorumu\n")
	f.Add("=\n=\x01=2\n")
	f.Add("")
	f.Fuzz(func(t *testing.T, data string) {
		value, ok := readConfigValue(writeFuzzTSV(t, data), "ATLA")
		if !ok && value != "" {
			t.Errorf("bulunamayan anahtar dolu değer döndürdü: %q", value)
		}
	})
}
