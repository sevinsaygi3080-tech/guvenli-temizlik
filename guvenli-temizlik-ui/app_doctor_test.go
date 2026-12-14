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
