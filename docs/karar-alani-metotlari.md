# Karar Alanının Dönüşümü'nden türetilen uygulama yöntemleri

Bu belge, Vedat Şahbaz (ed.), *Karar Alanının Dönüşümü* (Ekim 2026) kitabının
yöntem çekirdeğini bu kod tabanına (betik + Wails arayüzü) uygulama denemesidir.
Kitabın kendi uyarısıyla: ampirik hane boştur; buradaki yöntemler bir vakanın
(bu uygulamanın) kayıtları üzerinde işletilir ve her iddia, kitabın 22.4 sınır
tablosundaki gibi, hangi kayıtla kurulabildiğiyle birlikte yazılır.

## Kitabın üç ilkesi (özet)

1. **Kayıt ilkesi** — Her ayrım, doldurulabilir bir hücreye karşılık gelir.
   Doldurulamayan hücre boş bırakılmaz; "belirlenemedi" yazılır ve hangi
   hükmün düştüğü kaydedilir.
2. **Üç değer ilkesi** — Uygulanabilirlik, gerçekleşebilirlik ve kaynak
   kaydı üç değerlidir. "?" olumsuza (veya olumluya) çevrilemez; çevrilirse
   bu bir eleme değil, bir kapatmadır.
3. **Hüküm ilkesi** — Sonuç üç değerden biriyle yazılır: *destekleniyor /
   desteklenmiyor / belirlenemiyor*. Beklenti gözlemden önce yazılır;
   sonuç beklendiği gibi çıkmazsa katsayılar sonradan değiştirilmez.

Beş katman ayrımı bu belgenin iskeletidir: olanakların bulunması →
görünür hâle gelmesi → değerlendirilmesi → tercihe dönüşmesi → uygulanması.
"Hesaplanmadı" ile "sıfır puan aldı" aynı kayıt değildir (Bölüm 5.2).

## Uygulanan yöntemler

### M1. Kilitlenme denetimi: kalıcı kapalı adımda karar yaşı ve gerekçe kaydı

*Kitap dayanağı:* Kilitlenme ancak üç koşul birlikte gösterildiğinde
adlandırılır (14.4): kabulün içeriğinde tutarsızlık, karşılaştırmayı kapatan
işlev, yeni bilgi karşısında gerekçesiz süreklilik. Koşullardan biri eksikse
hüküm "belirlenemiyor" kalır. Form C (21.7) korunan bilgiden bir
*yeniden kontrol tetikleyicisi* ve *geçerlilik koşulu* ister. 22.4'ün iki
ayrı cümlesi: kaynak gerekçeyi aktarmıyorsa bu bir çıkarım boşluğu değil,
bilgi sınırıdır.

*Uygulamadaki karşılığı:* `ATLA` listesindeki adım, betiğin `step_wanted`
kapısında koşumu kapatan kalıcı bir kabuldür; kökeni `kararlar.tsv`'deki
zaman damgalı "hayır" kaydıdır — ya da hiç kayıttır (config'den elle
eklenmişse, veya durum budaması kaydı silmişse).

- Go `readDecisionTimes` (app.go) adım başına son karar zamanını okur;
  `StepInfo.decisionAgeDays` kayıtsızsa -1 gönderilir.
- Ön yüzde `skipRecheckHintHTML` (step-last-run.mjs):
  - Adım kapalı ve karar ≥30 gün önceyse: "Kapatma kararı N gün önce
    alındı; yeniden inceleyin" ipucu. (Eşik, karar kayıtlarının
    varsayılan saklama ufku olan 90 günün altında tutulur; üstünde
    kayıt budanmış olur ve ipucu yerine "kayıt yok" durumu görünür.)
  - Adım kapalı ve karar kaydı yoksa: "Kapatma gerekçesi kayıtta yok".
  - İkisi de uyarı değil, *yeniden bakma önerisidir*; "gerekçesiz
    kapatıldı" hükmü kurulmaz (kaynak gerekçenin içeriğini aktarmıyor —
    22.4'ün ilk cümlesi). Kilitlenme iddiası için gereken içerik denetimi
    bu kayıtlardan kurulamaz ve kurulmuyor.

### M2. Büyüme tahmininde kuşak + geri-test (kısmi sıralama)

*Kitap dayanağı:* Ağırlıklar tam belirlenemediğinde sonuç tam sıralama değil
kısmi sıralamadır; bu bir eksik değil, hangi bilginin toplanacağını söyleyen
bir sonuçtur (6.6–6.7). Ayırt edici sınama (7–8): modelin farklı sonuç
ürettiği bölgede sınanması gerekir; yalnızca örneklem-içi uyum yeterli
değildir. Deneme kaydı (21.3): beklenti sonuçtan önce yazılır.

*Uygulamadaki karşılığı:* `fitGrowth` (app_growth.go) artık nokta tahminin
yanına kuşak verir:

- Yarı-genişlik = kalıntı varyansından öngörü standart sapması
  (ufuk uzaklaştıkça büyür).
- n≥4 ise geri-test: son nokta dışarıda bırakılıp öngörülür; tek
  örneklemlik bu hata kuşağı *daraltamaz*, genişletebilir.
- n=2'de kalıntı sıfırdır ve kuşak sahte kesinlik üretirdi; bu yüzden
  kuşak gönderilmez (bilinmiyorluk gizlenmez, gösterilmez de — alan yok).
  Aynı gerekçe sıfır yarı-genişlik için de geçerlidir: kusursuz uyum,
  belirsizliğin yokluğu değildir; kuşak yine gönderilmez.
- Arayüz, kuşak varken aralığı yazar (`scan.growthForecastBand`):
  nokta tahmin tek başına "sıralama kesin" izlenimi vermez.

### M3. Ölçülemeyen sonuç olumlu hükme çevrilmez

*Kitap dayanağı:* Üç değer ilkesi (Kural 5, 22.7): "belirlenemiyor"
olumsuza da olumluya da çevrilemez. Yasak kalıp tablosu (22.6): kayıt
taşıyabileceğinden fazlasını söyleyen kısaltmalar yazımda denetlenir.

*Uygulamadaki karşılığı:* Betik, kazancı ölçülemeyen bitmiş koşumu
`bitti` + ayrıntı "kazanç ölçülemedi" olarak yazar (kayıt korunur —
kaynak katmanı). Ön yüzde `lastRunChipHTML`, bu ayrıntıyı görünce hükmü
"kazanç ölçülemedi" olarak gösterir (`steps.lastRunUnmeasured`, sınıf
`last-bilinmiyor`); tamamlanma, ölçülemeyen kazancın yerine geçmez.
Ayrıntı metni ikinci kez yazılmaz (aynı olgu tek hücreye — çift sayım
yasağı, 21.5).

## Sınır tablosu (22.4 uyarlaması)

| Kayıt | Kurulabilecek sonuç | Kurulamayacak sonuç |
|---|---|---|
| Adım günlüğünde `bitti` + "kazanç ölçülemedi" | Koşum tamamlandı; kazanç bilinmiyor | "Adım sorunsuz çalışıyor" |
| `kararlar.tsv`'de ≥30 günlük "hayır" + `ATLA` | Kapatma kararı eski; yeniden inceleme önerilir | "Kapatma gerekçesiz / kilitlenme var" |
| `kararlar.tsv`'de adım kaydı yok + `ATLA` | Gerekçe bu kayıtlardan belirlenemiyor | "Kullanıcı gerekçesiz kapattı" |
| Büyüme kuşağı nokta tahmini içeriyor | +30g tahmini bu aralıkta (model beklentisi katmanı) | "30 gün sonra kesin olarak X bayt" |
| Kuşak yok (n=2) | Eğim tahmini var; belirsizlik ölçülemiyor | Nokta değerin kesinliği |
| Spot durumu `partial`/`eski` | Ölçüm eksik / değer taşınmış | Spot baytının güncel kesin değeri |
| Son koşum çipi (eski tarihli) | O tarihteki koşumun sonucu | Adımın *bugünkü* durumu |

Bu tablonun kuralı: bir aşamadaki yeterli kanıt, sonraki aşamaya
kendiliğinden kesinlik aktarmaz (22.4).

## Yasak cümle denetimi (22.7 uyarlaması)

Arayüz metinleri yazılırken şu kalıplar denetlenir:

- "Temizlenecek bir şey yok" — ölçüm yapılmadan veya ölçüm
  belirlenemiyorken söylenemez (betik bunu yalnız ölçülen 0 B'de söyler).
- "Başarıyla tamamlandı" — kazanç ölçülemediyse tamamlanma cümlesi kazanç
  iddiasına genişletilemez (M3).
- "Kalıcı kapalı" etiketi tek başına gerekçe ima etmez; yaşı/kaydı
  ayrıca gösterilir (M1).
- Tahmin sayıları, ölçüm gibi sunulamaz; kuşak ya da "tahmini" işareti
  zorunludur (M2).

## Henüz uygulanmayan yöntemler (tasarım notları)

- **Eleme gerekçe kodları (5.5 iki aşamalı mimari):** Adım günlüğü
  ayrıntıları bugün serbest metindir ("0 B", "esik alti: X",
  "kullanıcı atladı"). İki aşamalı mimarinin eleme katmanı ( veto
  boyutları ) için, serbest metin yerine kapalı bir kod listesi
  (24.5–24.6: kodlar mekanizma adı taşımaz, kayda tek yönlü eşlenir)
  tanımlanması; eski kayıtlarla geriye dönük uyumun ayrıca
  düşünülmesi gerekir. Serbest metin bugün bilgi taşımakla birlikte
  denetlenebilir bir hücre değildir.
- **Pencere koşulu teşhisi (10.1):** Bir adımın uygulanabilirliği;
  değerlendirme yolu, kaynak ve dış koşul pencerelerinin aynı anda
  açık olmasına bağlıdır. Hangi pencerenin kapalı olduğunu adlandıran
  bir teşhis (araç yok / yol yok / kaynak yok) bu üç değeri ayırt
  eder; bugün üçü de "adım atlandı/boş" tablosunda eriyebilir.
- **Deneme kaydı (21.3) genişletmesi:** Plan özetindeki beklenen kazanç
  zaten uygulama *öncesi* yazılmış bir beklentidir. Plan sonrası
  gerçekleşen kazançla yan yana gösterilmesi, en küçük tamamlanabilir
  deneme kaydıdır; "beklenen kazanç tuttu/tutmadı" hükmü, katsayıları
  sonradan değiştirmeden (kurtarma yasağı) kayıtlı kalır.
- **Karar alanı daralması göstergesi (11):** Zaman içinde seçilebilir
  adım sayısının ve her adımın katman durumunun (görünür mü, seçili
  mi, kapalı mı) dökümü; daralmanın hangi kanaldan (maddi/bilgisel/
  kabule bağlı) olduğunun ayrımı için kayıt altyapısı.
- **Karşı örnek denetimi (15):** Kapanmış bir adımın koşulları
  değiştiğinde (örn. araç kuruldu) kapanmanın sürdürülmesi, ilgili
  karşı örneğin sınanmasını gerektirir; M1'deki yaş ipucuna, değişen
  koşul bilgisinin (son taramada ölçülen potansiyel) tetikleyici
  olarak eklenmesi.
