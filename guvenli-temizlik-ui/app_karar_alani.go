package main

import (
	"bufio"
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

// Karar alanı daralması göstergesi (Bölüm 11, M10): her adımın katman
// durumu (kapalı / uygulanamadı / bilinmiyor / açık) ve daralmanın
// kanalı (kabul / maddi / bilgisel) — yalnız kayıtlardan türetilir:
// ATLA üyeliği (yapılandırma), adım günlüğünün son olayı ve terminal
// olay dökümü. Hüküm kurulmaz: kanal, kaydın sınıfıdır; davranıştan
// mekanizma çıkarılmaz (13.5). Ayrıntı kodları katı alan sayısıyla
// okunur (M6 tablosu); eski serbest metinden kanal çıkarılmaz —
// o adım "bilinmiyor"dur, uydurma sınıflama yapılmaz.
//
// Katman durumu önceliği:
//   kapalı      ATLA'da (kalıcı kabul kapanışı) — kanal kabul
//   uygulanamadı son koşu atlandı ve kodu maddi pencerelerden
//               (G7 araç / G8 yol / G9 kaynak) ya da ölçülen 0/eşik
//               altından (G1/G2) — kanal maddi
//   bilinmiyor  kayıt yok, yalnız başladı izi, ya da eski serbest
//               metinli atlandı — kanal bilgisel
//   açık        diğer her şey (bitti/hata/atlandı-G3): adım
//               seçilebilir; son koşuda kullanıcı hayırı kalıcı
//               kapanış değildir (kod dökümde ayrıca durur)

// Katman durumları.
const (
	areaStateClosed      = "kapali"
	areaStateUnavailable = "uygulanamadi"
	areaStateUnknown     = "bilinmiyor"
	areaStateOpen        = "acik"
)

// Kanallar.
const (
	areaChannelAcceptance = "kabul"
	areaChannelMaterial   = "maddi"
	areaChannelInfo       = "bilgisel"
)

// areaEventLimit, döküme giren en güncel daralma olayı sayısıdır
// (sunum penceresi; kayıt günlüğün saklama sınırına dek tamdır).
const areaEventLimit = 20

// StepArea, tek adımın katman durumudur. LastCode/LastStatus/LastWhen
// son koşumun ham sınıfını ayrıca taşır (türetimin denetlenebilirliği).
type StepArea struct {
	ID         string `json:"id"`
	State      string `json:"state"`
	Channel    string `json:"channel"`
	LastCode   string `json:"lastCode"`
	LastStatus string `json:"lastStatus"`
	LastWhen   string `json:"lastWhen"`
}

// AreaEvent, daralma dökümünün tek olgusudur: atlanan terminal koşu.
// Yalnız kanalı belirlenebilen olaylar girer (G1/G2/G7/G8/G9 maddi,
// G3 kabul); eski serbest metinli atlamalar uydurulmadan döküm dışıdır.
type AreaEvent struct {
	When    string `json:"when"`
	StepID  string `json:"stepId"`
	Channel string `json:"channel"`
	Code    string `json:"code"`
}

// DecisionAreaInfo, karar alanının anlık dökümüdür.
type DecisionAreaInfo struct {
	Total               int        `json:"total"`
	Selectable          int        `json:"selectable"`
	ClosedAcceptance    int        `json:"closedAcceptance"`
	UnavailableMaterial int        `json:"unavailableMaterial"`
	Unknown             int        `json:"unknown"`
	Steps               []StepArea `json:"steps"`
	Events              []AreaEvent `json:"events"`
}

// stepDetailArity, M6 kod tablosunun alan sayısıdır (Go okuyucusu).
var stepDetailArity = map[string]int{"1": 0, "2": 1, "3": 0, "4": 2, "5": 1, "6": 1, "7": 0, "8": 0, "9": 0}

// parseStepDetailCode, kodlu ayrıntıyı ("G7", "G2:300") koduna
// indirger; katı alan sayısına uymayan ya da tanınmayan ayrıntı
// ("", "") döner — eski serbest metin kanal taşımaz.
func parseStepDetailCode(detail string) string {
	d := strings.TrimSpace(detail)
	if !strings.HasPrefix(d, "G") {
		return ""
	}
	parts := strings.Split(d[1:], ":")
	code := parts[0]
	arity, ok := stepDetailArity[code]
	if !ok || len(parts)-1 != arity {
		return ""
	}
	for _, f := range parts[1:] {
		if f == "-" {
			continue
		}
		if _, err := strconv.ParseInt(f, 10, 64); err != nil {
			return ""
		}
	}
	return "G" + code
}

// areaForStep türetimin çekirdeğidir (saf: kaynaklar parametre).
func areaForStep(id string, disabled bool, last *stepRunInfo) StepArea {
	area := StepArea{ID: id, State: areaStateOpen}
	if disabled {
		area.State = areaStateClosed
		area.Channel = areaChannelAcceptance
	} else if last == nil {
		area.State = areaStateUnknown
		area.Channel = areaChannelInfo
	}
	if last != nil {
		area.LastStatus = last.Status
		area.LastWhen = last.When
		area.LastCode = parseStepDetailCode(last.Detail)
		if !disabled {
			switch {
			case last.Status == "atlandi" && (area.LastCode == "G7" || area.LastCode == "G8" || area.LastCode == "G9" || area.LastCode == "G1" || area.LastCode == "G2"):
				area.State = areaStateUnavailable
				area.Channel = areaChannelMaterial
			case last.Status == "atlandi" && area.LastCode != "G3":
				// Eski metin/uyumsuz kod: kanal kayıttan çıkmaz (bilgisel);
				// G3 (geçici hayır) açık kalır — kalıcı kapanış değildir.
				area.State = areaStateUnknown
				area.Channel = areaChannelInfo
			case last.Status == "basladi":
				area.State = areaStateUnknown
				area.Channel = areaChannelInfo
			}
		}
	}
	return area
}

// areaEventFor, terminal atlamayı daralma olayına çevirir; kanal
// belirlenemiyorsa (eski metin/bozuk kod) ikinci dönüş false'dur.
func areaEventFor(ev stepRunEvent) (AreaEvent, bool) {
	if ev.Status != "atlandi" {
		return AreaEvent{}, false
	}
	code := parseStepDetailCode(ev.Detail)
	switch code {
	case "G1", "G2", "G7", "G8", "G9":
		return AreaEvent{When: ev.When, StepID: ev.Step, Channel: areaChannelMaterial, Code: code}, true
	case "G3":
		return AreaEvent{When: ev.When, StepID: ev.Step, Channel: areaChannelAcceptance, Code: code}, true
	}
	return AreaEvent{}, false
}

// stepRunEvent, adım günlüğünün tek satırıdır (döküm için adım kimliği
// gerekir; readStepRuns'ın haritası son durumu verir, döküm bunu ister).
type stepRunEvent struct {
	Status string
	Step   string
	When   string
	Detail string
}

// readStepEvents, dosya sırasıyla tüm olayları okur. Bozuk satırlar
// atlanır; günlük yoksa boş dilim döner.
func readStepEvents(path string) []stepRunEvent {
	out := []stepRunEvent{}
	f, err := os.Open(path)
	if err != nil {
		return out
	}
	defer f.Close()
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 0, 64*1024), 1024*1024)
	for sc.Scan() {
		line := sc.Text()
		if strings.HasPrefix(line, "#") {
			continue
		}
		parts := strings.Split(line, "\t")
		if len(parts) < 3 {
			continue
		}
		detail := ""
		if len(parts) > 3 {
			detail = strings.TrimSpace(parts[3])
		}
		ev := stepRunEvent{
			Status: strings.TrimSpace(parts[0]),
			Step:   strings.TrimSpace(parts[1]),
			When:   strings.TrimSpace(parts[2]),
			Detail: detail,
		}
		switch ev.Status {
		case "bitti", "hata", "atlandi", "basladi":
			if ev.Step != "" {
				out = append(out, ev)
			}
		}
	}
	return out
}

// lastEventsByStep, olay listesinden adım başına SON olayı verir
// ("basladi" dahil). readStepRuns terminal olayı korur; karar alanı
// ise kesintide takılı koşuyu eski sonucun üstüne yazmalı — tek
// okuma hem katman durumunu hem dökümü aynı andan türetir.
func lastEventsByStep(events []stepRunEvent) map[string]*stepRunInfo {
	out := map[string]*stepRunInfo{}
	for i := range events {
		ev := events[i]
		out[ev.Step] = &stepRunInfo{Status: ev.Status, When: ev.When, Detail: ev.Detail}
	}
	return out
}

// DecisionArea, karar alanının anlık dökümünü döndürür. Son durum
// günlük tek okumadan türetilir (yarı kesik koşu terminali baskılar); döküm
// olayları en güncel areaEventLimit kayıtla sınırlıdır.
func (a *App) DecisionArea() (*DecisionAreaInfo, error) {
	dir, err := scriptStateDir()
	if err != nil {
		return nil, err
	}
	skipped, _ := skippedStepIDs()
	journal := filepath.Join(dir, "islem-gunlugu-adimlar.tsv")
	events := readStepEvents(journal)
	runs := lastEventsByStep(events)

	info := &DecisionAreaInfo{
		Total:      len(stepCatalog),
		Steps:      []StepArea{},
		Events:     []AreaEvent{},
	}
	for _, s := range stepCatalog {
		last := runs[s.ID] // yoksa nil: kayıt yok durumu
		area := areaForStep(s.ID, skipped[s.ID], last)
		switch area.State {
		case areaStateClosed:
			info.ClosedAcceptance++
		case areaStateUnavailable:
			info.UnavailableMaterial++
		case areaStateUnknown:
			info.Unknown++
		}
		info.Steps = append(info.Steps, area)
	}
	info.Selectable = info.Total - info.ClosedAcceptance

	// Döküm: sondan geriye daralma olaylarını topla (yenisi üstte).
	for i := len(events) - 1; i >= 0 && len(info.Events) < areaEventLimit; i-- {
		if ev, ok := areaEventFor(events[i]); ok {
			info.Events = append(info.Events, ev)
		}
	}
	return info, nil
}
