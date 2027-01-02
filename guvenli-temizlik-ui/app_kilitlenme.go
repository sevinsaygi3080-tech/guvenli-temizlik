package main

// Kilitlenme hükmü (Bölüm 14.4; M1'in hüküm katmanı): kilitlenme ancak
// üç koşul birlikte gösterildiğinde adlandırılır —
//  1. kabulün içeriğinde tutarsızlık,
//  2. karşılaştırmayı kapatan işlev,
//  3. yeni bilgi karşısında gerekçesiz süreklilik.
// Koşullardan biri eksikse hüküm "belirlenemiyor" kalır ve eksik
// koşullar tek tek adlandırılır; hiçbir hücre tek başına hüküm kurmaz.
//
// Kayıt karşılıkları (yalnız kayıtlardan türetilir — 13.5):
//   - İçerik tutarsızlığı: son "hayır" kararının gerekçe kodu 2
//     ("sonra bakarım" — geçici erteleme) iken adım hâlâ ATLA'da ve
//     süreklilik yaşı dolmuş. Gerekçe 1/3 (koruma amaçlı) kalıcı
//     kapanışla uyumludur; gerekçe yoksa içerik kayıtta değildir —
//     iki durumda da koşul gösterilemez.
//   - Kapatan işlev: adım ATLA'da ve kapanışın son karar kaydı durur
//     (readDecisions'ın yalnız reddi tutması: ageDays >= 0).
//   - Yeni bilgi karşısında süreklilik: karşı örnek tetikleyicisi
//     (M5: karar sonrası taramada yeni potansiyel; kararda yenileme
//     yok — tetikleyicinin tanımı) ve süreklilik yaşı dolmuş; adım
//     hâlâ kapalı (süreklilik güncel ATLA üyeliğidir).
//
// Süreklilik yaşı (lockContinuityDays), M1'in yeniden-inceleme
// eşiğiyle aynıdır: süreklilik ancak kararın eskimesiyle kurulur;
// taze karar + yeni bilgi, ipucudur (M5), hüküm değildir.

const (
	lockVerdictLock    = "kilitlenme"
	lockVerdictUnknown = "belirlenemiyor"
)

// Eksik koşul kodları; arayüz etiketleri i18n'dedir (steps.lockMissing*).
const (
	lockCondReason   = "reason"   // kabul içeriğinde tutarsızlık
	lockCondFunction = "function" // karşılaştırmayı kapatan işlev
	lockCondNewInfo  = "newInfo"  // yeni bilgi karşısında gerekçesiz süreklilik
)

const (
	// lockReasonTemporary: gerekçe kodu 2 — "sonra bakarım" (M7).
	lockReasonTemporary = 2
	// lockContinuityDays: tutarsızlık/süreklilik hücrelerinin yaş şartı.
	lockContinuityDays = 30
)

// lockVerdictForStep, kapalı adımın kilitlenme hükmünü üç koşulun
// birlikte gösterilip gösterilemediğine göre türetir. Kapalı olmayan
// adımda hüküm yüzeyi yoktur: ("", nil).
//
// hasRecord yaşından bağımsızdır: gelecek zaman damgalı kayıt
// (saat kayması) negatif yaş üretir ama kayıt vardır — koşul
// varlığı yaşla karıştırılmaz. Son "hayır" kaydı güncel kapanışın
// kayıtlı kökeni sayılır; ATLA config'den elle çıkarılıp yeniden
// eklendiyse köken kayıttan doğrulanamaz (M1 sınır notu).
func lockVerdictForStep(disabled bool, hasRecord bool, ageDays int64, reason int, newInfo bool) (string, []string) {
	if !disabled {
		return "", nil
	}
	missing := []string{}
	if !(hasRecord && reason == lockReasonTemporary && ageDays >= lockContinuityDays) {
		missing = append(missing, lockCondReason)
	}
	if !hasRecord {
		missing = append(missing, lockCondFunction)
	}
	if !(hasRecord && newInfo && ageDays >= lockContinuityDays) {
		missing = append(missing, lockCondNewInfo)
	}
	if len(missing) == 0 {
		return lockVerdictLock, nil
	}
	return lockVerdictUnknown, missing
}

// newInfoProvenForStep, hükmün yeni-bilgi koşulunun güçlü kanıtıdır:
// karar sonrası en yeni taramada ölçülen potansiyel > 0 VE karar
// öncesi en yeni taramada adım ölçüldü ve potansiyel ölçülmüş 0
// (kısmi ölçüm 0 kanıtlamaz — eksik sayar). Tetikleyiciden (M5) farkı:
// öncesi tarama ölçülmemişse tetikleyici kurulur ama hüküm koşulu
// kurulamaz — yokluk kanıt değildir (14.4).
func newInfoProvenForStep(history []kesifCacheEntry, stepID string, decisionUnix int64) bool {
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
	return beforeAt >= 0 && before.measured && !before.partial && before.bytes == 0 && after.measured && after.bytes > 0
}
