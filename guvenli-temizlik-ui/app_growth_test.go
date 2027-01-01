package main

import "testing"

func growthPt(day, bytes int64) growthPoint {
	return growthPoint{atUnix: day * 86400, bytes: bytes}
}

func TestFitGrowthLinear(t *testing.T) {
	f, ok := fitGrowth([]growthPoint{growthPt(0, 0), growthPt(10, 10000)})
	if !ok {
		t.Fatal("iki nokta yeterli olmalı")
	}
	// 1000 bayt/gün; son noktadan +30 gün: 10000 + 30000.
	if f.perDayBytes != 1000 || f.in30dBytes != 40000 {
		t.Fatalf("beklenmeyen tahmin: %+v", f)
	}
}

func TestFitGrowthFlat(t *testing.T) {
	f, ok := fitGrowth([]growthPoint{growthPt(0, 5000), growthPt(5, 5000), growthPt(9, 5000)})
	if !ok || f.perDayBytes != 0 || f.in30dBytes != 5000 {
		t.Fatalf("düz seride eğim 0 ve tahmin son değer olmalı: %+v ok=%v", f, ok)
	}
}

func TestFitGrowthDeclineClampsAtZero(t *testing.T) {
	f, ok := fitGrowth([]growthPoint{growthPt(0, 100000), growthPt(10, 0)})
	if !ok {
		t.Fatal("azalan seri de uydurulmalı")
	}
	if f.perDayBytes != -10000 || f.in30dBytes != 0 {
		t.Fatalf("ufuk tahmini 0 altına inmemeli: %+v", f)
	}
}

func TestFitGrowthIrregularIntervals(t *testing.T) {
	f, ok := fitGrowth([]growthPoint{growthPt(0, 0), growthPt(1, 100), growthPt(3, 300)})
	if !ok || f.perDayBytes != 100 || f.in30dBytes != 3300 {
		t.Fatalf("düzensiz aralıklı seride eğim 100 bayt/gün olmalı: %+v ok=%v", f, ok)
	}
}

func TestFitGrowthInsufficientData(t *testing.T) {
	if _, ok := fitGrowth(nil); ok {
		t.Fatal("noktasız seri tahmin üretmemeli")
	}
	if _, ok := fitGrowth([]growthPoint{growthPt(0, 100)}); ok {
		t.Fatal("tek nokta tahmin üretmemeli")
	}
	if _, ok := fitGrowth([]growthPoint{growthPt(5, 100), growthPt(5, 200)}); ok {
		t.Fatal("aynı zamanlı noktalar tahmin üretmemeli")
	}
}

func TestKesifTrendPointsAlignsHistoryAndCurrent(t *testing.T) {
	base := int64(1700000000)
	history := []kesifCacheEntry{
		{AtUnix: base, Spots: []BloatSpot{{Path: "/var/log", Bytes: 1000, Status: "ok"}}},
		{AtUnix: base + 86400, Spots: []BloatSpot{{Path: "/var/log", Bytes: 9999, Status: "partial"}}},
		{AtUnix: base + 2*86400, Spots: []BloatSpot{{Path: "/var/log", Bytes: 3000, Status: "ok"}}},
	}
	current := BloatSpot{Path: "/var/log", Bytes: 4000, Status: "ok"}
	pts := kesifTrendPoints(history, current, base+3*86400)
	if len(pts) != 3 {
		t.Fatalf("partial nokta atlanmalı, gelen: %+v", pts)
	}
	if pts[0].bytes != 1000 || pts[1].bytes != 3000 || pts[2].bytes != 4000 {
		t.Fatalf("noktalar kronolojik sırada olmalı: %+v", pts)
	}
	if pts[2].atUnix != base+3*86400 {
		t.Fatalf("güncel nokta currentAt ile basılmalı: %+v", pts[2])
	}
	if got := kesifTrendPoints(history, BloatSpot{Path: "/var/log", Bytes: 0, Status: "denied"}, base); got != nil {
		t.Fatalf("ölçülemeyen güncel konum nokta üretmemeli: %+v", got)
	}
}

func TestFitGrowthBandAbsentWithTwoPoints(t *testing.T) {
	// n=2'de kalıntı sıfırdır; kuşak sahte kesinlik üretirdi.
	f, ok := fitGrowth([]growthPoint{growthPt(0, 0), growthPt(10, 10000)})
	if !ok || f.bandLoBytes != 0 || f.bandHiBytes != 0 {
		t.Fatalf("iki noktada kuşak olmamalı: %+v ok=%v", f, ok)
	}
}

func TestFitGrowthBandWrapsPointEstimate(t *testing.T) {
	// Gürültülü seri: kuşak nokta tahminini içermeli, alt sınır ≥ 0.
	pts := []growthPoint{
		growthPt(0, 10000), growthPt(3, 14000), growthPt(6, 12500),
		growthPt(9, 19000), growthPt(12, 17500), growthPt(15, 23000),
	}
	f, ok := fitGrowth(pts)
	if !ok {
		t.Fatal("tahmin üretilmeli")
	}
	if f.bandHiBytes <= f.in30dBytes || f.bandLoBytes >= f.in30dBytes {
		t.Fatalf("kuşak tahminin iki yanında olmalı: %+v", f)
	}
	if f.bandLoBytes < 0 {
		t.Fatalf("alt sınır negatif olamaz: %+v", f)
	}
}

func TestFitGrowthBandBacktestWidens(t *testing.T) {
	// 11 nokta kusursuz eğri (1000 bayt/gün); son nokta +30000 sürpriz
	// yapar. Kalıntı σ'sı bu yapıda geri-test hatasının (~%58'i)
	// altında kalır; yarı-genişlik tam geri-test hatasına eşitlenmezse
	// (geri-test kaldırılırsa) bu sınama düşer.
	var pts []growthPoint
	for d := int64(0); d <= 20; d += 2 {
		pts = append(pts, growthPt(d, 10000+1000*d))
	}
	pts[len(pts)-1].bytes += 30000
	f, ok := fitGrowth(pts)
	if !ok {
		t.Fatal("tahmin üretilmeli")
	}
	// Alt-seri kusursuz eğri: son nokta öngörüsü 30000, gerçek 60000;
	// geri-test hatası 30000. Kuşak yarı-genişliği bunu taşımalı.
	half := f.bandHiBytes - f.in30dBytes
	if half < 29998 || half > 30002 {
		t.Fatalf("yarı-genişlik geri-test hatasına (30000) eşitlenmeli: yarı=%d tahmin=%+v", half, f)
	}
}

func TestFitGrowthBandClampsAtZero(t *testing.T) {
	pts := []growthPoint{
		growthPt(0, 90000), growthPt(3, 60000), growthPt(6, 75000),
		growthPt(9, 40000), growthPt(12, 55000),
	}
	f, ok := fitGrowth(pts)
	if !ok {
		t.Fatal("tahmin üretilmeli")
	}
	if f.bandLoBytes < 0 || f.bandHiBytes < f.bandLoBytes {
		t.Fatalf("kuşak [0, üst] aralığında olmalı: %+v", f)
	}
}

func TestFitGrowthBandAbsentWhenPerfectFit(t *testing.T) {
	// Kaleıntı ve geri-test hatası sıfırsa kuşak gönderilmez:
	// belirsizlik ölçülemiyor durumudur, kesinlik değil.
	f, ok := fitGrowth([]growthPoint{growthPt(0, 0), growthPt(5, 5000), growthPt(10, 10000)})
	if !ok {
		t.Fatal("tahmin üretilmeli")
	}
	if f.bandLoBytes != 0 || f.bandHiBytes != 0 {
		t.Fatalf("kusursuz uyumda kuşak olmamalı: %+v", f)
	}
	if f.in30dBytes != 40000 {
		t.Fatalf("nokta tahmin yine de üretilmeli: %+v", f)
	}
}
