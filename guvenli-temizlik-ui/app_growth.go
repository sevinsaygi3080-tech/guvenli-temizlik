package main

import "math"

// Mikro büyüme modeli: keşif geçmişi cihazda zaten durur (kesif-son.json,
// en fazla kesifHistoryMax tarama). Spot başına bayt ~ gün doğrusal
// regresyonu (en küçük kareler, kapalı form) eğitilir; dışa bağımlılık
// yoktur. Tahmin ufku: son ölçüm noktasından +30 gün.
//
// Kuşak: nokta tahmin tek başına "sıralama kesinmiş" izlenimi verir;
// ağırlıklar/kalıntı belirsizken dürüst sonuç kısmi sıralamadır —
// bu yüzden tahmin ±1σ öngörü aralığıyla (kalıntıdan) ve mümkünse
// geri-test hatasıyla genişletilmiş olarak raporlanır.
const growthForecastHorizonDays = 30.0

type growthPoint struct {
	atUnix int64
	bytes  int64
}

type growthForecast struct {
	perDayBytes int64
	in30dBytes  int64
	// bandLoBytes/bandHiBytes: ufuk tahmininin kuşağı. Kuşak yoksa
	// (n<3 ya da sıfır yarı-genişlik) ikisi de 0 kalır; BloatSpot'ta
	// üst sınır omitempty ile varlık işaretidir.
	bandLoBytes int64
	bandHiBytes int64
}

// growthLine, noktaların gün eksenindeki en küçük kareler doğrusudur;
// x (gün) orijini ilk noktanın zamanıdır.
type growthLine struct {
	slope  float64 // bayt/gün
	mx, my float64
	sxx    float64
	n      float64
	origin float64
}

func (l growthLine) dayX(at int64) float64 { return (float64(at) - l.origin) / 86400.0 }

func (l growthLine) at(dayX float64) float64 { return l.my + l.slope*(dayX-l.mx) }

// fitGrowthLine, kronolojik noktalara en küçük kareler doğrusunu oturtur.
// En az iki nokta ve iki farklı zaman gerekir; aksi halde false döner.
func fitGrowthLine(points []growthPoint) (growthLine, bool) {
	if len(points) < 2 {
		return growthLine{}, false
	}
	l := growthLine{origin: float64(points[0].atUnix), n: float64(len(points))}
	var sx, sy float64
	for _, p := range points {
		sx += l.dayX(p.atUnix)
		sy += float64(p.bytes)
	}
	l.mx, l.my = sx/l.n, sy/l.n
	var sxy float64
	for _, p := range points {
		dx := l.dayX(p.atUnix) - l.mx
		l.sxx += dx * dx
		sxy += dx * (float64(p.bytes) - l.my)
	}
	if l.sxx <= 0 {
		return growthLine{}, false
	}
	l.slope = sxy / l.sxx
	return l, true
}

// fitGrowth, ufuk tahminini ve (varsa) kuşağını üretir. Eğim bayt/gün
// cinsindendir; ufuk tahmini 0'ın altına inmez.
//
// Kuşak yarı-genişliği, kalıntı varyansından öngörü standart sapmasıdır
// (1 + 1/n + (x-mx)²/Sxx çarpanı ufuk uzaklaştıkça aralığı büyütür).
// n≥4 ise geri-test de koşulur: son nokta dışarıda bırakılıp öngörülür;
// tek örneklemlik bu hata kuşağı daraltamaz, ancak genişletebilir —
// böylece kuşak, aykırı son davranışa karşı da dürüst kalır.
func fitGrowth(points []growthPoint) (growthForecast, bool) {
	line, ok := fitGrowthLine(points)
	if !ok {
		return growthForecast{}, false
	}
	last := points[len(points)-1]
	lastX := line.dayX(last.atUnix)
	horizonX := lastX + growthForecastHorizonDays
	atHorizon := line.at(horizonX)
	if atHorizon < 0 {
		atHorizon = 0
	}
	f := growthForecast{
		perDayBytes: int64(math.Round(line.slope)),
		in30dBytes:  int64(math.Round(atHorizon)),
	}
	// n=2'de kalıntı sıfırdır: kuşak hesaplamak sahte kesinlik üretir.
	if len(points) >= 3 {
		var ss float64
		for _, p := range points {
			r := float64(p.bytes) - line.at(line.dayX(p.atUnix))
			ss += r * r
		}
		s2 := ss / float64(len(points)-2)
		dx := horizonX - line.mx
		half := math.Sqrt(s2 * (1 + 1/line.n + dx*dx/line.sxx))
		if sub, ok := fitGrowthLine(points[:len(points)-1]); ok {
			if errBT := math.Abs(float64(last.bytes) - sub.at(lastX)); errBT > half {
				half = errBT
			}
		}
		// Sıfır yarı-genişlik (kusursuz uyum) kuşak sayılmaz: kalıntı
		// yokluğu belirsizliğin yokluğu değildir; alanlar 0 kalır ve
		// kuşak "ölçülemiyor" olarak yok sayılır (n=2 ile aynı durum).
		if half > 0 {
			lo := atHorizon - half
			if lo < 0 {
				lo = 0
			}
			f.bandLoBytes = int64(math.Round(lo))
			f.bandHiBytes = int64(math.Round(atHorizon + half))
		}
	}
	return f, true
}
