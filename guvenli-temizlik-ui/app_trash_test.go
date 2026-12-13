package main

import "testing"

func TestParseTrashStatus(t *testing.T) {
	out := `
======================================
ÇÖP KUTUSU DURUMU
======================================
Çöp kutusu: /home/u/.local/state/guvenli-temizlik/cop-kutusu
Toplam boyut: 1.2 MB (1234567 bayt)
Oturum sayısı: 3
En eski oturum: 20260101-100000-111 (40 gün önce, 2026-11-03)
Saklama süresi: 30 gün
Azami boyut: sınırsız
Azami oturum: 5
Sonraki otomatik budama: 20260101-100000-111 oturumu 2026-12-03 tarihinde süre doluyor
`
	st := parseTrashStatus(out)
	if st.Root == "" || st.TotalText != "1.2 MB" || st.TotalBytes != 1234567 {
		t.Errorf("toplam ayrıştırılamadı: %+v", st)
	}
	if st.Sessions != 3 || st.OldestName != "20260101-100000-111" || st.OldestAgeDays != 40 || st.OldestDate != "2026-11-03" {
		t.Errorf("oturum bilgileri yanlış: %+v", st)
	}
	if st.RetentionDays != 30 || st.MaxBytesText != "sınırsız" || st.MaxSessionsText != "5" {
		t.Errorf("sınırlar yanlış: %+v", st)
	}
	if st.NextPrune == "" {
		t.Errorf("sonraki budama bilgisi boş: %+v", st)
	}
}

func TestParseTrashStatusEmpty(t *testing.T) {
	out := "Çöp kutusu: /x\nToplam boyut: 0 B (0 bayt)\nOturum sayısı: 0\nEn eski oturum: yok\nSaklama süresi: 30 gün\n"
	st := parseTrashStatus(out)
	if st.Sessions != 0 || st.OldestName != "" || st.OldestDate != "" || st.TotalBytes != 0 {
		t.Errorf("boş durum yanlış ayrıştırıldı: %+v", st)
	}
}
