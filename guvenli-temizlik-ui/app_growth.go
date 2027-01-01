package main

import "math"

// Mikro büyüme modeli: keşif geçmişi cihazda zaten durur (kesif-son.json,
// en fazla kesifHistoryMax tarama). Spot başına bayt ~ gün doğrusal
// regresyonu (en küçük kareler, kapalı form) eğitilir; dışa bağımlılık
// yoktur. Tahmin ufku: son ölçüm noktasından +30 gün.
const growthForecastHorizonDays = 30.0

type growthPoint struct {
	atUnix int64
	bytes  int64
}

type growthForecast struct {
	perDayBytes int64
	in30dBytes  int64
	points      int
}

// fitGrowth, kronolojik noktalara en küçük kareler doğrusunu oturtur.
// En az iki nokta ve iki farklı zaman gerekir; aksi halde false döner.
// Eğim bayt/gün cinsindendir; ufuk tahmini 0'ın altına inmez.
func fitGrowth(points []growthPoint) (growthForecast, bool) {
	if len(points) < 2 {
		return growthForecast{}, false
	}
	origin := float64(points[0].atUnix)
	day := func(at int64) float64 { return (float64(at) - origin) / 86400.0 }
	n := float64(len(points))
	var sx, sy float64
	for _, p := range points {
		sx += day(p.atUnix)
		sy += float64(p.bytes)
	}
	mx, my := sx/n, sy/n
	var sxx, sxy float64
	for _, p := range points {
		dx := day(p.atUnix) - mx
		sxx += dx * dx
		sxy += dx * (float64(p.bytes) - my)
	}
	if sxx <= 0 {
		return growthForecast{}, false
	}
	slope := sxy / sxx // bayt/gün
	lastX := day(points[len(points)-1].atUnix)
	atHorizon := my + slope*(lastX+growthForecastHorizonDays-mx)
	if atHorizon < 0 {
		atHorizon = 0
	}
	return growthForecast{
		perDayBytes: int64(math.Round(slope)),
		in30dBytes:  int64(math.Round(atHorizon)),
		points:      len(points),
	}, true
}
