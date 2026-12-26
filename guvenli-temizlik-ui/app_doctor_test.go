package main

import "testing"

func TestParseDoctorFindings(t *testing.T) {
	out := `
Yapılandırma doğrulama: OK
  MIN_FILE_BYTES=10485760
Ortam doktoru (uyarılar çıkış kodunu değiştirmez):
  [OK] python3 bulundu
  [UYARI] Günlük döndürme eşiğini aşıyor (200 B > 10 B)
  [BILGI] Keşif görüntüsü yok (henüz keşif koşulmadı)
  Zamanlayıcılar:
  [OK] guvenli-temizlik-kesif.timer: aktif
  Durum tüketimi (en büyük 5 dosya; çöp hariç):
    502,7 KB  /home/elma/.local/state/guvenli-temizlik/arsiv/envanter-001.tsv
satır içi [OK] metni işaret sayılmaz
`
	got := parseDoctorFindings(out)
	if len(got) != 4 {
		t.Fatalf("bulgu sayısı yanlış: %d (%+v)", len(got), got)
	}
	want := []DoctorFinding{
		{Level: "OK", Text: "python3 bulundu"},
		{Level: "UYARI", Text: "Günlük döndürme eşiğini aşıyor (200 B > 10 B)"},
		{Level: "BILGI", Text: "Keşif görüntüsü yok (henüz keşif koşulmadı)"},
		{Level: "OK", Text: "guvenli-temizlik-kesif.timer: aktif"},
	}
	for i := range want {
		if got[i] != want[i] {
			t.Errorf("bulgu %d yanlış: got %+v want %+v", i, got[i], want[i])
		}
	}
	if got := parseDoctorFindings(""); len(got) != 0 {
		t.Errorf("boş çıktı bulgu üretmemeli: %+v", got)
	}
}

func TestDoctorHealthRunsScriptAndParses(t *testing.T) {
	out := "[OK] Python bulundu\n" +
		"Yapılandırma dökümü (işaretçisiz satır)\n" +
		"[UYARI] eski önbellek büyüyor\n" +
		"[BILGI] zamanlayıcı kurulu değil\n"
	app := &App{scriptPath: writeStubScript(t, "", 0, out)}

	findings, err := app.DoctorHealth()
	if err != nil {
		t.Fatalf("DoctorHealth hata verdi: %v", err)
	}
	if len(findings) != 3 {
		t.Fatalf("bulgu sayısı yanlış: %+v", findings)
	}
	want := []DoctorFinding{
		{Level: "OK", Text: "Python bulundu"},
		{Level: "UYARI", Text: "eski önbellek büyüyor"},
		{Level: "BILGI", Text: "zamanlayıcı kurulu değil"},
	}
	for i, w := range want {
		if findings[i] != w {
			t.Errorf("bulgu %d yanlış: %+v (beklenen %+v)", i, findings[i], w)
		}
	}

	broken := &App{scriptPath: writeStubScript(t, "", 1, "")}
	if findings, err := broken.DoctorHealth(); err == nil || findings != nil {
		t.Errorf("betik hatası bulgusuz yansımalıydı, gelen: %+v err=%v", findings, err)
	}
}
