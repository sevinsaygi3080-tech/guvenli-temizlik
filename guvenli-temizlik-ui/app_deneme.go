package main

import (
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

// Deneme kayıtları (denemeler.tsv): her --apply koşusu, planın uygulama
// öncesi yazılı beklentisiyle (big/dup satır boyutları toplamı) gerçekleşen
// kazancı yan yana yazar (Karar Alanının Dönüşümü 21.3). Biçim:
// zaman<TAB>beklenen_bayt<TAB>gerceklesen_bayt<TAB>hukum; boş bayt alanı
// "ölçülemedi" demektir (-1 olarak sunulur). Hüküm katsayısız düz
// karşılaştırmadır ve kayda yazıldığı haliyle okunur.

const trialFileName = "denemeler.tsv"

// TrialRecord, son deneme kaydının yapılandırılmış hâlidir.
// Baytlar JSON'da ondalık DİZGE taşınır ("-1" ölçülemedi): JS Number
// 2^53 üstünde yuvarlar; dizge sözleşmesi kesinliği korur (madde 6,
// PR #88 artığı). Ayrıştırma içeride int64 ile yapılır.
type TrialRecord struct {
	When          string `json:"when"`
	ExpectedBytes string `json:"expectedBytes"`
	ActualBytes   string `json:"actualBytes"`
	Verdict       string `json:"verdict"`
}

func trialPath() (string, error) {
	dir, err := scriptStateDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(dir, trialFileName), nil
}

// parseTrialBytes boş alanı ölçülemedi (-1) sayar; sayı olmayan ya da
// negatif içerik satırı geçersiz kılar (ikinci dönüş false).
func parseTrialBytes(s string) (int64, bool) {
	s = strings.TrimSpace(s)
	if s == "" {
		return -1, true
	}
	n, err := strconv.ParseInt(s, 10, 64)
	if err != nil || n < 0 {
		return -1, false
	}
	return n, true
}

// parseTrialLine tek deneme satırını ayrıştırır. Hüküm tanınan üç değerden
// biri değilse "belirlenemiyor"a indirgenir (kayıt ilkesi: doldurulamayan
// hücre uydurulmaz).
func parseTrialLine(line string) (TrialRecord, bool) {
	parts := strings.Split(line, "\t")
	if len(parts) < 4 {
		return TrialRecord{}, false
	}
	beklenen, okB := parseTrialBytes(parts[1])
	gerceklesen, okG := parseTrialBytes(parts[2])
	if !okB || !okG {
		return TrialRecord{}, false
	}
	verdict := strings.TrimSpace(parts[3])
	switch verdict {
	case "tuttu", "tutmadı", "belirlenemiyor":
	default:
		verdict = "belirlenemiyor"
	}
	// Ölçülemeyen hücre hükmü taşıyamaz: tuttu/tutmadı ancak iki sayı da
	// ölçülmüşse geçerlidir (kayıt ilkesi).
	if beklenen < 0 || gerceklesen < 0 {
		verdict = "belirlenemiyor"
	}
	return TrialRecord{
		When:          strings.TrimSpace(parts[0]),
		ExpectedBytes: strconv.FormatInt(beklenen, 10),
		ActualBytes:   strconv.FormatInt(gerceklesen, 10),
		Verdict:       verdict,
	}, true
}

// trialHistoryLimit, arayüze sunulan en güncel deneme sayısıdır. Kalıcı
// yüzey geçmişi gösterir; dosyanın tamamı (budanana dek) kayıtta durur,
// arayüz yalnız pencereyi taşır — sınır kayıt değil sunum kararıdır.
const trialHistoryLimit = 10

// readTrialHistory, en güncel limit kaydı yenisi üstte döndürür. Dosya
// yoksa boş dilim; okunamazsa hata (boş kayıt sanılmasın).
func readTrialHistory(path string, limit int) ([]TrialRecord, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		if os.IsNotExist(err) {
			return []TrialRecord{}, nil
		}
		return nil, err
	}
	// Sondan geriye topla: pencere dolunca dur; dosyanın kalanı (budama
	// sınırının ~512 KiB üstünde büyüyemeyen dosyanın eski kayıtları)
	// ayrıştırılmaz. Sonuç yenisi üstte doğar.
	lines := strings.Split(string(data), "\n")
	recs := []TrialRecord{}
	for i := len(lines) - 1; i >= 0; i-- {
		if limit >= 0 && len(recs) >= limit {
			break
		}
		if rec, ok := parseTrialLine(lines[i]); ok {
			recs = append(recs, rec)
		}
	}
	return recs, nil
}

func readLastTrial(path string) (*TrialRecord, error) {
	recs, err := readTrialHistory(path, 1)
	if err != nil || len(recs) == 0 {
		return nil, err
	}
	return &recs[0], nil
}

// LastTrial, en güncel deneme kaydını döndürür; kayıt yoksa nil. Dosya var
// ama okunamıyorsa hata döndürülür (boş kayıt sanılmasın).
func (a *App) LastTrial() (*TrialRecord, error) {
	path, err := trialPath()
	if err != nil {
		return nil, err
	}
	return readLastTrial(path)
}

// TrialHistory, deneme geçmişinin kalıcı arayüz yüzeyidir: en güncel
// trialHistoryLimit kayıt yenisi üstte. Dosya yoksa boş dilim; okunamazsa
// hata. Hüküm kayda yazıldığı hâliyle okunur (parseTrialLine indirgemesi
// geçerlidir) — geçmiş, tutmayan denemeleri de aynen taşır.
func (a *App) TrialHistory() ([]TrialRecord, error) {
	path, err := trialPath()
	if err != nil {
		return nil, err
	}
	return readTrialHistory(path, trialHistoryLimit)
}
