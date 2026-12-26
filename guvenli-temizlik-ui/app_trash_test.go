package main

import (
	"strings"
	"testing"
)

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

func TestParseTrashStatusNewFormat(t *testing.T) {
	out := `Çöp kutusu: /home/u/.local/state/guvenli-temizlik/cop-kutusu
Toplam boyut: 2.5 GB (2684354560 bayt)
Bekleyen oturum sayısı: 4
En eski kayıt: 20260101-100000-111 (40 gün önce, 2026-01-01)
Saklama süresi: 30 gün
Azami boyut: 5 GB (kullanılan 2.5 GB / 5 GB)
Azami oturum: 10 (kullanılan 4 / 10)
Sonraki otomatik budama: 20260101-100000-111 oturumu 2026-01-31 tarihinde süre doluyor
Boşaltınca açılacak alan: 2.5 GB (kalıcı silme; geri alınamaz)
Şimdi tamamen boşalt: /usr/bin/guvenli-temizlik --cop-kutusu-bosalt
`
	st := parseTrashStatus(out)
	if st.Sessions != 4 || st.OldestName != "20260101-100000-111" || st.OldestAgeDays != 40 {
		t.Errorf("yeni biçim oturum/yaş yanlış: %+v", st)
	}
	if st.TotalBytes != 2684354560 || st.TotalText != "2.5 GB" {
		t.Errorf("yeni biçim toplam yanlış: %+v", st)
	}
	if st.ReclaimText == "" || st.EmptyCommand == "" {
		t.Errorf("yeni biçim geri kazanım/komut alanları boş: %+v", st)
	}
	if st.MaxBytesText == "" || st.MaxSessionsText == "" {
		t.Errorf("yeni biçim sınır metinleri boş: %+v", st)
	}
}

func TestTrashStatusAndEmptyTrashRunScript(t *testing.T) {
	out := "Çöp kutusu: /ev/kullanici/.local/state/guvenli-temizlik/cop\n" +
		"Toplam boyut: 1,2 MB (12345 bayt)\n" +
		"Bekleyen oturum sayısı: 3\n" +
		"En eski kayıt: eski.bin (12 gün önce, 2026-01-01)\n" +
		"Saklama süresi: 30 gün\n" +
		"Azami boyut: 500 MB\n" +
		"Azami oturum: 50\n" +
		"Sonraki otomatik budama: yarın\n" +
		"Boşaltınca açılacak alan: 1,2 MB\n" +
		"Şimdi tamamen boşalt: guvenli-temizlik --cop-kutusu-bosalt --evet\n"
	app := &App{scriptPath: writeStubScript(t, "", 0, out)}

	st, err := app.TrashStatus()
	if err != nil {
		t.Fatalf("TrashStatus hata verdi: %v", err)
	}
	if st.TotalBytes != 12345 || st.Sessions != 3 || st.RetentionDays != 30 {
		t.Errorf("çöp özeti yanlış: %+v", st)
	}
	if st.OldestName != "eski.bin" || st.OldestAgeDays != 12 || st.OldestDate != "2026-01-01" {
		t.Errorf("en eski kayıt yanlış: %+v", st)
	}
	if !strings.Contains(st.EmptyCommand, "--cop-kutusu-bosalt") {
		t.Errorf("boşalt komutu yanlış: %q", st.EmptyCommand)
	}

	args := &App{scriptPath: writeArgsStub(t)}
	out2, err := args.EmptyTrash()
	if err != nil {
		t.Fatalf("EmptyTrash hata verdi: %v", err)
	}
	if got := strings.Join(strings.Fields(out2), " "); got != "--cop-kutusu-bosalt --evet" {
		t.Errorf("EmptyTrash argümanları yanlış: %q", got)
	}
}
