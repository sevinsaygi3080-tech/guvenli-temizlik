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
func lockVerdictForStep(disabled bool, ageDays int64, reason int, conditionChanged bool) (string, []string) {
	if !disabled {
		return "", nil
	}
	hasRecord := ageDays >= 0
	missing := []string{}
	if !(hasRecord && reason == lockReasonTemporary && ageDays >= lockContinuityDays) {
		missing = append(missing, lockCondReason)
	}
	if !hasRecord {
		missing = append(missing, lockCondFunction)
	}
	if !(hasRecord && conditionChanged && ageDays >= lockContinuityDays) {
		missing = append(missing, lockCondNewInfo)
	}
	if len(missing) == 0 {
		return lockVerdictLock, nil
	}
	return lockVerdictUnknown, missing
}
