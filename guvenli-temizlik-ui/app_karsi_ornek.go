package main

// Karşı örnek tetikleyicisi (Karar Alanının Dönüşümü 15): kapalı bir
// adımın koşul bilgisi değiştiyse yeniden-inceleme ipucunu (M1) besler.
// Tetikleyici hüküm değildir: "kilitlenme var" demez; karar öncesi ve
// sonrası tarama kayıtlarını yan yana koyar — son kararı kullanıcı
// kendisi gözden geçirir.
//
// Kural (kayda dayalı, geriye dönük uydurma yok):
//   - Karar sonrası en son taramada adımın noktalarında ölçülen
//     potansiyel > 0 (spotMeasured: ok/partial; partial eksik sayar), ve
//   - Karar öncesine ait en az bir tarama geçmişte duruyorsa ve onda
//     aynı potansiyel zaten > 0 ölçülmüş değilse (yoksa kapatma,
//     potansiyel bilinerek verilmiştir — karşı örnek kurulamaz).
// Karar öncesi tarama geçmişten budanmışsa (12 tarama sınırı) değişim
// kurulamaz: yokluk, ölçülmemişliğin kanıtı değildir. Karar kaydı
// yoksa da tetikleyici kurulamaz; M1'in gerekçe-yokluğu ipucu
// devreye girer.

type stepPotential struct {
	bytes    int64 // -1: bu taramada ölçülemedi
	partial  bool  // noktalardan biri kısmi ölçüldüyse bayt eksik sayar
	measured bool
}

// scanStepPotential tek taramanın adım noktalarındaki ölçülen toplamı.
func scanStepPotential(spots []BloatSpot, stepID string) stepPotential {
	p := stepPotential{bytes: -1}
	for _, s := range spots {
		if s.Step != stepID || !spotMeasured(s) {
			continue
		}
		if p.bytes < 0 {
			p.bytes = 0
		}
		p.bytes += s.Bytes
		p.measured = true
		if s.Status == "partial" {
			p.partial = true
		}
	}
	return p
}

// latestScanStepPotential geçmişin en yeni taramasındaki potansiyel.
func latestScanStepPotential(history []kesifCacheEntry, stepID string) stepPotential {
	var latest stepPotential = stepPotential{bytes: -1}
	latestAt := int64(-1)
	for _, e := range history {
		if e.AtUnix >= latestAt {
			latestAt = e.AtUnix
			latest = scanStepPotential(e.Spots, stepID)
		}
	}
	return latest
}

// fillSpotSteps, zamanlayıcı TSV girdilerindeki boş Step alanlarını
// JSON geçmişindeki aynı yolun adımıyla doldurur (TSV biçiminde adım
// sütunu yoktur; yol sabit nokta listesinden gelir). Bilinmeyen yol
// boş kalır — o nokta adıma atfedilmez (uydurma yok).
func fillSpotSteps(history []kesifCacheEntry) {
	byPath := map[string]string{}
	for _, e := range history {
		for _, s := range e.Spots {
			if s.Step != "" && s.Path != "" {
				byPath[s.Path] = s.Step
			}
		}
	}
	if len(byPath) == 0 {
		return
	}
	for i := range history {
		for j := range history[i].Spots {
			if history[i].Spots[j].Step == "" {
				if step, ok := byPath[history[i].Spots[j].Path]; ok {
					history[i].Spots[j].Step = step
				}
			}
		}
	}
}

// conditionChangedForStep, karar (son "hayır") zamanına göre öncesi/sonrası
// taramaları karşılaştırır. Dönüş: koşul değişti tetikleyicisi ve karar
// sonrası en son taramanın potansiyeli.
// Zamanlar saniye çözünürlüklüdür: karar saniyesindeki tarama "öncesi"
// sayılır (sıra o çözünürlükte belirlenemez; belirsizlikte ipucu
// kurulmaması muhafazakâr seçimdir).
func conditionChangedForStep(history []kesifCacheEntry, stepID string, decisionUnix int64) (bool, stepPotential) {
	var before, after stepPotential
	before.bytes, after.bytes = -1, -1
	beforeAt, afterAt := int64(-1), int64(-1)
	for _, e := range history {
		p := scanStepPotential(e.Spots, stepID)
		if e.AtUnix > decisionUnix {
			if e.AtUnix >= afterAt {
				afterAt, after = e.AtUnix, p
			}
		} else if e.AtUnix >= beforeAt {
			beforeAt, before = e.AtUnix, p
		}
	}
	if !after.measured || after.bytes <= 0 {
		return false, after
	}
	if beforeAt < 0 {
		// Karar öncesi tarama geçmişte yok (budanmış ya da hiç
		// yapılmamış): değişim kurulamaz.
		return false, after
	}
	if before.measured && before.bytes > 0 {
		return false, after
	}
	return true, after
}
