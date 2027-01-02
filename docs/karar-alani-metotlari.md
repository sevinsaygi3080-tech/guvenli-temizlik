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
    kapatıldı" hükmü bu ipuçlarından kurulmaz (kaynak gerekçenin
    içeriğini aktarmıyor — 22.4'ün ilk cümlesi).
- **Hüküm katmanı (14.4):** `lockVerdictForStep` (app_kilitlenme.go)
  üç koşulu kayıtlardan türetir; hüküm ancak üçü birlikte
  gösterilirse "kilitlenme"dir, eksik koşul varsa hüküm
  "belirlenemiyor" kalır ve eksik koşullar adım kartında tek tek
  adlandırılır (eksik hücre olumsuza çevrilmez).
  - İçerik tutarsızlığı: gerekçe kodu 2 ("sonra bakarım" — geçici
    erteleme, M7) kayıttayken adım hâlâ ATLA'da ve karar ≥30 gün
    eski. Kod 1/3 kalıcı kapanışla uyumludur; kod yoksa içerik
    bilinmiyor — iki durumda da koşul gösterilemez.
  - Kapatan işlev: adım ATLA'da ve son "hayır" kararının kaydı
    duruyor (kapanışın kökeni kayıtta; elle eklenmişse işlev var
    ama kayıt yok — koşul gösterilemez).
  - Yeni bilgi karşısında süreklilik: M5 tetikleyicisinin güçlü
    hâli — karar sonrası en yeni taramada ölçülen potansiyel > 0
    VE karar öncesi en yeni taramada adım ölçüldü ve potansiyel
    ölçülmüş 0 (kısmi ölçüm yokluğu kanıtlamaz) + karar ≥30 gün
    eski + adım hâlâ kapalı. Öncesi tarama ölçülmemişse tetikleyici
    kurulur ama hüküm koşulu kurulamaz: yokluk kanıt değildir.
    Taze kararda tetikleyici ipucudur, hüküm değildir.
  - Son "hayır" kaydı güncel kapanışın kayıtlı kökeni sayılır;
    ATLA config'den elle çıkarılıp yeniden eklendiyse köken
    kayıttan doğrulanamaz (hüküm bu varsayımda kurulur).
  Arayüz satırı yalnız kapalı adımda basılır (`steps.lock*`); açık
  adımda hüküm yüzeyi yoktur.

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

### M4. Deneme kaydı: beklenen kazanç gerçekleşenle yan yana (21.3)

*Kitap dayanağı:* Deneme kaydı, uygulama *öncesi* yazılmış beklenti ile
uygulama *sonrası* gerçekleşenin aynı kayda düşmesidir (21.3). Hüküm
katsayılar sonradan değiştirilerek kurtarılmaz; tutmadı da kayda geçer
ve silinmez. Form sırası korunur: beklenti önce yazılır, hüküm sonra.

*Uygulamadaki karşılığı:* Plan satırlarının boyutları toplamı, uygulama
öncesi yazılı beklentidir (plan dosyası satırlarıyla birlikte durur).
Uygulama, doğrulanmış silmelerin bayt toplamını gerçekleşen olarak aynı
kayda düşer.

- Betik `apply_plan` sonunda `denemeler.tsv`'ye yazar:
  `zaman<TAB>beklenen<TAB>gerçekleşen<TAB>hüküm`. Bayt alanı boşsa hücre
  ölçülememiştir; hüküm o durumda "belirlenemiyor"dur (üç değer ilkesi).
- Hüküm düz karşılaştırmadır: gerçekleşen ≥ beklenen → "tuttu"; altı →
  "tutmadı". Eşik sonradan ayarlanmaz; katsayı kurtarma yasağı hükümde
  de geçerlidir — tutmayan deneme, katsayıyı gerekçe göstererek
  açıklanamaz, yanına yeni deneme eklenir.
- Devam koşusu (koşu > 1) temiz deneme değildir: ölçülen kazanç o
  koşunun olurdu, beklenen plan toplamıdır. Bu yüzden ikinci koşuda
  kayıt yazılmaz; ilk koşunun kaydı olduğu gibi durur.
- Makbuz bloğuna tek satır düşer ("deneme: beklenen X · gerçekleşen Y ·
  tuttu/tutmadı") ve arayüz makbuz kartında görünür.
- Go `LastTrial()` (app_deneme.go) son kaydı yapılandırır; baytlar
  -1 = ölçülemedi olarak sunulur.
- Kalıcı arayüz yüzeyi: `TrialHistory()` en güncel 10 kaydı yenisi
  üstte verir (sınır sunum kararıdır; dosya budanana dek tamdır) ve
  Temizlik sekmesindeki kart açılışta yüklenir, her başarılı plan
  uygulamasından sonra yenilenir. Kart hükmü kayda yazıldığı gibi
  gösterir; toplam/oran çıkarılmaz ("kaç tuttu" sayımı doğrulama
  hükmü değildir — sınır tablosundaki deneme satırı sürer).

### M5. Karşı örnek tetikleyicisi: değişen koşul bilgisi (15)

*Kitap dayanağı:* Kapanmış bir adımın koşulları değiştiğinde
(örn. araç kuruldu, artık ölçülebilir oldu) kapanmanın sürdürülmesi,
ilgili karşı örneğin sınanmasını gerektirir (15). Tetikleyici hüküm
değildir: kilitlenme demez; iki tarama kaydını yan yana koyar.

*Uygulamadaki karşılığı:* Keşif geçmişi (`kesif-son.json`) karar
zamanına göre bölünür ve iki koşul birlikte aranır:

- Karar sonrası en yeni taramada adımın noktalarında ölçülen
  potansiyel > 0 (`spotMeasured`: ok/partial; partial eksik sayar,
  ön yüzde "≥" ile gösterilir) VE
- Karar öncesine ait en az bir tarama geçmişte duruyorsa ve onda
  aynı potansiyel zaten > 0 ölçülmüş değilse tetikleyici kurulur.
  Öncesi taramada potansiyel biliniyorsa kapatma bilinçli verilmiş
  sayılır — karşı örnek yok. Öncesi tarama geçmişten budanmışsa
  (12 tarama sınırı) yokluk kanıt değildir; tetikleyici kurulamaz.
  Zamanlayıcı TSV taramalarının adım sütunu yoktur; nokta adımı
  aynı yolun JSON geçmişindeki adımıyla doldurulur.

Karar kaydı yoksa tetikleyici kurulamaz (değişim kıyaslanamaz);
M1'in gerekçe-yokluğu ipucu devreye girer. Arayüzden adım açma/
kapama da `kararlar.tsv`'ye karar olarak yazılır (`SetStepSkipped`
→ `recordDecision`); yoksa tetikleyici, artık geçerli olmayan eski
kapatma kararına dayanırdı. İpucu olguyu söyler
("karardan sonra ölçülen potansiyel X"), değişim hükmü kurmaz.
Öncelik sırası: tetikleyici > kayıt-yokluğu > yaş (en güncel kanıt
önce). Go türetimi: `conditionChangedForStep`
(app_karsi_ornek.go); StepInfo alanları
`potentialBytes`/`potentialPartial`/`conditionChanged`.

### M6. Eleme gerekçe kodları: kapalı kod listesi (5.5)

*Kitap dayanağı:* Serbest metin ayrıntı denetlenebilir hücre değildir;
eleme katmanı kapalı kod listesi ister. Kodlar mekanizma adı taşımaz
ve kayda tek yönlü eşlenir (24.5–24.6): kod yalnızca kayıt sınıfıdır,
hangi mekanizmanın çalıştığı kodun adından okunamaz.

*Uygulamadaki karşılığı:* Adım günlüğü ayrıntı hücresi
`G<kod>[:<sayı|->[:<sayı|->]]` biçiminde kod + sayısal yük taşır;
`-` ölçülemeyen yük demektir.

| Kod | Anlam (yalnız tablo verir) | Yük |
|---|---|---|
| G1 | atlandı, ölçülen 0 | — |
| G2 | atlandı, eşik altı | bayt |
| G3 | atlandı, kullanıcı hayır | — |
| G4 | hata, komut başarısız | çıkış kodu, kazanç |
| G5 | hata, ölçüm arttı | kazanç |
| G6 | bitti | kazanç (`-` = ölçülemedi) |

- Betik yazıcıdır (`adim_gunlugu_olay` çağrıları); konsol ve sonuç
  metinleri insan dilinde kalır — kod yalnız kayıt hücresindedir.
- Arayüz kodu i18n etiketiyle gösterir (`parseStepDetail` /
  `stepDetailText`); kabuk görüntüleyicisi de aynı tabloyu çözer
  (`adim_ayrinti_metin` — `--adim-gunlugu`, M9 disiplini: katı alan
  sayısı + kod↔durum eşleşmesi, uymayan ham kalır). Tanınmayan
  ayrıntı eski serbest metindir,
  olduğu gibi gösterilir ve yorumlanmaz (geriye dönüklük).
- M3 tespiti çift yolludur: yeni kayıtta `G6:-`, eski kayıtta
  "kazanç ölçülemedi" alt metni. İkisi de bilinmiyorluğu gösterir.
- İşlem günlüğü (yol başına) ayrıntıları ilk sürümde kapsam dışıydı;
  M9 ile aynı disipline alındı (oradaki sözde-kodlar kapalı tablo ve
  sayısal yük disiplininden geçmemiş serbest dizgelerdi).
- Arayüz ve betik birlikte dağıtılır (paket/AppImage aynı sürüm);
  eski arayüz yeni kodu ham gösterir: bilinmiyorluk sessizce
  yitmez, etiket yerine kodun kendisi görünür.

### M7. Kullanıcı kararı gerekçe kodları (kapanışın nedeni kayda geçer)

*Kitap dayanağı:* Gerekçeli dışlama ile gerekçelendirilmemiş kapanma
aynı kayıt hücresinde görünmezse denetim ikisini ayıramaz; M1/M5
yalnız yaş ve koşul-değişimi vekâletleriyle yetinmek zorunda kalır.
Kullanıcının kapanışta belirttiği neden, kullanıcı eliyle yazılmış
tek kayıttır — mekanizma çıkarımı değil, beyanın kendisidir.

*Uygulamadaki karşılığı:* `kararlar.tsv` biçimine isteğe bağlı 4.
alan (gerekçe kodu) eklendi: `zaman<TAB>adım<TAB>hayır<TAB><kod>`.
Kodlar kapalı listedir (M6 ile aynı disiplin; kod mekanizma adı
taşımaz, anlamı tablo verir):

| Kod | Anlam (yalnız tablo verir) |
|---|---|
| 1 | Sistem için gerekli |
| 2 | Sonra bakarım |
| 3 | Riskli buluyorum |

- Yakalama arayüzdendir: adım kartındaki "Kalıcı kapat" düğmesi
  gerekçe seçim modalını açar; vazgeçme kapatmayı iptal eder,
  "gerekçe belirtmeden" kodu alanı boş bırakır. Uçbirimdeki
  etkileşimli "hayır" gerekçe sormaz (kayıt 3 alanlı kalır) —
  belirtilmemiş gerekçe uydurulmaz, satır basılmaz.
- İpucu kuralları değişmez: gerekçe kartta olgusal satır olarak
  görünür ("Gerekçe: …"); M1 yaş ve M5 tetikleyici önceliği aynen
  sürer. Gerekçe, ipucunu bastırmaz da yükseltmez de — kayıt
  konuşur, hüküm kurulmaz.
- Betik tarafı değişmez: 4. alan budama ve okuyucularla uyumludur
  (ek alan yok sayılır); Go `readDecisions` son "hayır"ın kodunu
  verir, son karar "evet" ise gerekçe de düşer.

### M8. Pencere koşulu teşhisi: kapalı pencere adlandırılır (10.1)

*Kitap dayanağı:* Bir adımın uygulanabilirliği üç pencerenin — değerlendirme
aracı, hedef yol ve dış koşul (kaynak) — aynı anda açık olmasına bağlıdır.
Hangi pencerenin kapalı olduğu sorulmazsa üçü de "adım atlandı/boş"
tablosunda erir; oysa araç yokluğu, yol yokluğu ve kaynak yokluğu farklı
kayıt hücreleridir ve farklı envanter soruları doğurur (11). Teşhis
hüküm değildir: adımın neden çalışamayacağını söyler, çalıştırılıp
çalıştırılamayacağını değil.

*Uygulamadaki karşılığı:* Adım günlüğü ayrıntı kodlarına G7/G8/G9 eklendi
(M6 kapalı liste disiplini sürer; kod yalnız kayıt sınıfıdır, ayrıntının
insan dili cinsi konsol/günlük metnindedir):

| Kod | Kapalı pencere | Yoklama (o anda okunabilen olgu) |
|---|---|---|
| G7 | araç yok | gerekli ikili PATH'te yok |
| G8 | yol yok | hedef dizin yok (var ama boş dizin G1'dir) |
| G9 | kaynak yok | docker daemon'ına ulaşılamıyor / sudo yok / HOME-XDG kökü yok ya da geçersiz |

- Betik `pencere_teshisi` işlevi ölçümden önce sorulur; kapalı pencere
  boş yere ölçüm ve onay üretmez. Öncelik araç → yol → kaynak; XDG
  kökü geçersizse dizin listesi üretilemediğinden o adımda kaynak
  yoldan önce sorulur (yanlış "yol yok" yerine).
- Kayıt tek hücreye çift sayılmaz: G1 (ölçülen 0) yalnız yol varken
  sürer; yol yoksa G8 yazılır. İki olgu aynı cümlede birleştirilmez.
- sudo yokluğu artık onay sonrası G4 hatası değildir: adım sorulmadan
  G9 ile atlanır (ön-denetime taşınmıştır; önceki davranışla aynı
  olgu, farklı kayıt yeri). npm/docker araç yokluğu eskiden yalnız
  konsol satırıydı; artık G7 kaydı vardır.
- Teşhis bir gözlem anının kaydıdır: yoklamadan sonra ortaya çıkan
  iş (sonradan kurulan araç, açılan daemon) bir sonraki koşuda
  görünür; aynı koşuda pencere yeniden yoklanmaz. npm yol yoklaması
  varsayılan dizinle yetinmez; `NPM_CONFIG_CACHE` ve `.npmrc` adayları
  da yoklanır — yapılandırılmış önbellek "yol yok" sayılmaz. Yoklama
  `npm config get cache` çağırmaz: npm o çağrıda önbellek dizinini
  başlatırken oluşturur, yoklama yokluğu varmış gibi gösterirdi.
  Docker yoklaması sınırlıdır (5 sn): asılı daemon koşuyu bekletmez,
  G9 yazar.
- pycache'te yol penceresi sorgulanmaz: ev dizini taraması `--pahalı`
  sözü gereği onaydan önce yapılmaz; orada yalnız HOME kaynağı
  teşhis edilir. dup/big bu kapsama girmez (clean_step yolundan
  geçmezler; boş durumları kendi metinleriyle ayrıca söylenir).
- Kuru çalışmada teşhis konsola ve özete yazılır (tahmin "0 B" ya da
  salt "ölçülemedi" görünmez), adım günlüğüne yazılmaz.
- Arayüz kodu i18n etiketiyle gösterir (`steps.detailG7/G8/G9`);
  yük taşıyan bozuk pencere kaydı (örn. `G7:5`) katı alan sayısı
  kuralıyla ham gösterilir (M6).

### M9. İşlem günlüğü ayrıntı kodları: yol-başına kayıt da kodludur

*Kitap dayanağı:* M6'nın ilkesi adım günlüğüne özeldir sanılmamalıdır;
yol-başına işlem günlüğünün ayrıntı hücresi de aynı denetim sorununu
taşıyordu: "silindi 1,2 MB" gibi yerelleştirilmiş serbest metin ile
"plandan_sonra_degismis" gibi sözde-kodlar aynı hücrede yaşıyordu.
Serbest metin ayrıştırılamaz; kod + sayısal yük ayrıştırılabilir.

*Uygulamadaki karşılığı:* Ayrıntı hücresi `I<kod>[:<bayt|->]` biçimine
geçti; `-` ölçülemeyen bayt yüküdür. Kodlar mekanizma adı taşımaz,
anlamı tablo verir:

| Kod | Durum | Anlam (yalnız tablo verir) | Yük |
|---|---|---|---|
| I1 | atlandı | kök dışında | — |
| I2 | atlandı | ev dizini dışında | — |
| I3 | atlandı | tutulan ev dizini dışında | — |
| I4 | atlandı | tutulan yok | — |
| I5 | atlandı | tutulan olarak işaretli | — |
| I6 | atlandı | doğrulanamadı | — |
| I7 | atlandı | plandan sonra değişmiş | — |
| I8 | atlandı | dizin boş değil | — |
| I9 | bitti | silindi | bayt |
| I10 | bitti | çöp kutusuna taşındı | bayt |
| I11 | bitti | dizin kaldırıldı | — |
| I12 | hata | silinemedi | — |
| I13 | hata | geçersiz plan satırı | — |
| I14 | başladı | silme | — |
| I15 | seçildi | seçildi | bayt |

- Betik yazıcıdır; bayt yükü sayı değilse `-` yazılır (uydurma sayı
  yerine ölçülemedi). Konsol ve temizlik günlüğü metinleri insan
  dilinde kalır — kod yalnız kayıt hücresindedir.
- Okuyucular çevirir: CLI gösterimi (`islem_ayrinti_metin`) ve arayüz
  metni (Go `islemAyrintiMetni`) aynı tabloyu insan diline döker.
  Katı alan sayısı: eksik/fazla yüklü kod ham gösterilir.
- Geriye dönüklük: eski serbest metin ayrıntılar her iki okuyucuda
  da aynen geçer; yeni kod eski okuyucuda ham görünür (bilinmiyorluk
  sessizce yitmez — M6 notu burada da sürer).
- `# sonuc` özet hücresi (sayım anahtarları) kapsam dışıdır; zaten
  anahtar=değer disiplinindedir.
- Plan ayrıştırıcıları fuzz ile sınanır (deterministik tohum):
  kabuk tarafında rastgele bozuk plan satırları silme üretemez ve
  betiği düşürmez (nöbetçi dosyalar sağ kalır; bozuk satır I13 ile
  atlanır); Go `readPlan` üzerinde `FuzzReadPlan` aynı değişmezleri
  korur. Bozuk satırın reddi, kod tablosunun (I13) uygulanışıdır —
  kabul edilmiş sayılmaz. Fuzz bir bulgu çıkardı: gövdedeki sahte
  `# ozet` başlığı yaşam döngüsü sayısını şişiriyordu — okuyucular
  özeti artık yalnız başlık bölgesinden (ilk 10 satır, ilk örnek,
  basamak sınırı) kabul eder.

### M10. Karar alanı daralması göstergesi: katman durumu + kanal dökümü (11)

*Kitap dayanağı:* Daralma tek olgu değildir: adımın görünür olmaması
(olanak yok), ölçülememesi (bilgi yok) ve kullanıcıca kapatılması
(kabul) aynı "yok" hücresinde görünürse kanal ayrımı kurulamaz.
Gösterge hüküm değildir: her adımın katman durumunu ve daralma
olaylarının kanalını kayıttan döker; neden sorusu ayrıca sorulur.

*Uygulamadaki karşılığı:* Go `DecisionArea()` (app_karar_alani.go)
yalnız kayıtlardan türetir — ATLA üyeliği, adım günlüğünün son olayı,
terminal olay dökümü. Katman durumu önceliği:

| Durum | Koşul | Kanal |
|---|---|---|
| kapalı | ATLA'da (son koşu koduna bakılmaksızın) | kabul |
| uygulanamadı | son koşu atlandı, kodu G7/G8/G9 (pencere) ya da G1/G2 (ölçülen 0/eşik altı) | maddi |
| bilinmiyor | kayıt yok, yalnız "başladı" izi, ya da eski serbest metinli atlandı | bilgisel |
| açık | diğer her şey (bitti/hata/atlandı-G3) | — |

- Son koşuda G3 (geçici hayır) kalıcı kapanış değildir: adım açık
  sayılır; olay dökümünde kabul kanalında koduyla durur — geçici
  red ile kalıcı kapama aynı hücreye yazılmaz.
- Döküm olayları yalnız kanalı belirlenebilen atlamalardır
  (G1/G2/G7/G8/G9 maddi, G3 kabul), yenisi üstte, en güncel 20 kayıt.
  Eski serbest metinli atlamalar uydurulmaz; döküm dışı kalırlar.
- Sınır: döküm, adım günlüğünün saklama ufku kadardır; ATLA
  üyeliğinin geçmişi kayıtta yoktur (yalnız güncel yapılandırma ve
  karar zamanları durur) — geçmişe dönük seçilebilir-adım sayısı
  bu kayıtlardan kurulamaz ve kurulmuyor.
- Arayüz: Temizlik sekmesinde kalıcı kart (açılışta yüklenir, plan
  uygulaması ve adım aç/kapa sonrasında tazelenir) + adım kartında
  kanal çipi (açık adımda çip basılmaz).

## Sınır tablosu (22.4 uyarlaması)

| Kayıt | Kurulabilecek sonuç | Kurulamayacak sonuç |
|---|---|---|
| Adım günlüğünde `bitti` + "kazanç ölçülemedi" | Koşum tamamlandı; kazanç bilinmiyor | "Adım sorunsuz çalışıyor" |
| `kararlar.tsv`'de ≥30 günlük "hayır" + `ATLA` | Kapatma kararı eski; yeniden inceleme önerilir | "Kilitlenme var" — yaş tek başına koşul değildir; hüküm üç koşulun birlikte gösterilmesini ister (aşağıdaki satır) |
| `kararlar.tsv`'de adım kaydı yok + `ATLA` | Gerekçe bu kayıtlardan belirlenemiyor | "Kullanıcı gerekçesiz kapattı" |
| Büyüme kuşağı nokta tahmini içeriyor | +30g tahmini bu aralıkta (model beklentisi katmanı) | "30 gün sonra kesin olarak X bayt" |
| Kuşak yok (n=2) | Eğim tahmini var; belirsizlik ölçülemiyor | Nokta değerin kesinliği |
| Spot durumu `partial`/`eski` | Ölçüm eksik / değer taşınmış | Spot baytının güncel kesin değeri |
| Son koşum çipi (eski tarihli) | O tarihteki koşumun sonucu | Adımın *bugünkü* durumu |
| `denemeler.tsv` kaydı (beklenen/gerçekleşen) | Beklentinin bu koşuda tuttuğu/tutmadı (düz karşılaştırma) | "Model doğrulandı" — tek deneme katsayıları doğrulamaz |
| Koşul değişti tetikleyicisi (M5) | Karardan sonra ölçülen potansiyel var; gözden geçirme önerilir | "Kilitlenme var" — tetikleyici ipucudur (15); hüküm M1'deki üç koşul birlikteyse kurulur / "kullanıcı yanıldı" |
| Kodlu ayrıntı (G1–G9) | Ayrıntı denetlenebilir kayıt sınıfı olarak okunur; kabuk `--adim-gunlugu` ve arayüz aynı tabloyu insan diline döker | "Kod mekanizmayı kanıtlar" — kod yalnız sınıftır |
| Kodlu ayrıntı (I1–I15) | Yol-başına olayın kayıt sınıfı + bayt yükü okunur | "Kod silmenin nedenini kanıtlar" — sınıf yalnız kayıttır; eski serbest metin aynen kalır |
| Karar alanı dökümü (M10) | Adımın katman durumu + kanal sınıfı kayıtlardan okunur | "Daralma şu kanaldan oldu / adım kilitlendi" — döküm olayı söyler, neden hükmü kurmaz; geçmiş ATLA durumu kayıtta yok |
| Kilitlenme hükmü (14.4) | Üç koşul kayıtlardan birlikte okunursa (içerik tutarsızlığı + kapatan işlevin karar kaydı + yeni bilgi karşısında ≥30g süreklilik) "kilitlenme"; eksikse "belirlenemiyor" ve eksik listesi | "Kullanıcı gerekçesiz kapattı" — gerekçe içeriği kodun taşıdığıyla sınırlıdır; bir koşul eksikken hüküm kurulmaz |
| Karar gerekçe kodu (1–3) | Kullanıcının kapanışta belirttiği neden kartta görünür | "Gerekçe ipucunu bastırır/yükseltir" — kural değişmez |
| Pencere kodu (G7/G8/G9) | Kapalı pencerenin cinsi (araç/yol/kaynak) kayıtta adlandırılır | "Adım o pencereden kilitlendi/içerik denetimi yapıldı" — teşhis yalnız yoklamayı söyler |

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
- Deneme hükmü ("tuttu") yalnız kayıtlı iki sayının düz
  karşılaştırmasıdır; katsayı sonradan ayarlanarak hüküm kurtarılamaz,
  tutmadı kaydı da durur (M4).

## Henüz uygulanmayan yöntemler

Bu belgede ertelenen yöntem kalmadı: 10.1 (M8) ve 11 (M10) uygulandı;
M1–M10'un tamamı kayıt + türetim + arayüz yüzeyiyle durur.

