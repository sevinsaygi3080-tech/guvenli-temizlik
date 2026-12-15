# Güvenlik Politikası

## Desteklenen sürümler

Yalnızca en güncel yayın (Release sayfasındaki son sürüm) güvenlik düzeltmeleri
alır. Eski sürümlerden yükseltme önerilir.

## Açığı bildirme (tercih sırası)

### 1. GitHub gizli açık raporu (en güvenli — tercih edilen)

Repo ayarlarında **Private vulnerability reporting** etkindir;
bildirimleriniz yalnızca proje sahiplerine ulaşır, kamuya açıklanmaz.
Kanıtı buradan gönderin:

- <https://github.com/sevinsaygi3080-tech/guvenli-temizlik/security/advisories/new>

### 2. E-posta (yedek)

Repo sahibi `sevinsaygi3080-tech` hesabına iletildiğinde el ile ve gizlilik
içinde ele alınacak birkaç zararsız veriyi eklemekten çekinmeyin.

## İyi niyetli araştırmacılardan beklenenler

- Bu araç kalıcı silme ve sudo komutları çalıştırır: **çalışma ortamınızda
  kendi kullandığınız gerçek dizinlerde test yapmayın.** Varsa özel bir VM
  veya geçici `HOME` kullanın.
- Veriyi yok etmeye yarayan veya sudo kuralını aşan kanıtları minimum yeniden
  üretilebilir örneklerle paylaşın; gerçek kullanıcı dosyalarını silen PoC
  çalıştırıldı bile üretmeyin. Güvenli geri bildirime örnek:
  "Geçici HOME'da, sahte `.iso` dosyası ile `--apply` planı
  `/yol/ici` dışını sildi" gibi davranış tanımı yeterlidir.
- Gözlenen verilerin nasıl toplandığını/gizliliğini saklayın —
  proje sahipleri yalnızca kanıtın kendisini görür; size ne
  gönderdiğinize dair sorumluluk sizdedir.

## Süreç

1. **İlk değerlendirme:** en geç 72 saat içinde onay e-postası almanız
   hedeflenir. Spam filtrelerinizi kontrol edin.
2. **Doğrulama:** bildirim, sahte `HOME`/VM ortamında yeniden üretilmeyi
   dener. Gerekirse sizden küçük ek ayrıntılar isteyebiliriz.
3. **Düzeltme ve yayın:** gizli dalda yamalanır, yeni sürüm ve güncellenmiş
   SHA256SUMS ile yayınlanır. Yayınlanan sürümün duyurusu ana README'de
   yer alır.
4. **Açıklama:** Düzeltme sonrası (maks. 90 gün içinde) raporun özü
   krediyle birlikte kamuya açıklanır. İsterseniz isminiz gizli tutulur.

## Kapsam dışı

- Bu aracın belgellediği ve bildiği davranışlar:
  - `HOME` altındaki kullanıcı seçimiyle silmeler (big/dup) — onay ve
    kalıcı makbuz vardır.
  - Sudoers geniş kuralı kullanılıyorsa `apt-get purge *` /
    `snap remove *` jokerleri — opt-in profili olarak belgelenir.
- Güncel olmayan sürümlerin sorunları (yükseltin).
- Üçüncü taraf bağımlılıkların (bash, python3, systemd, Wails/WebKit)
  kendi açıkları — upstream'e raporlayın. Etkileyen sonuç varsa yine de
  bize bildirin; sürüm yükseltmesi bilgilendirilir.

## Tehdit modeli

Aracın **güven sınırları** ve varsayımları `THREAT_MODEL.md` içindedir.

## Yayın doğruluğu (imza zinciri)

- Her Release `SHA256SUMS` + Ed25519 imzası (`SHA256SUMS.sig/.pub`) ile
  yayımlanır. İmza, betiğe gömülü **kalıcı** anahtarla atılır; gizli
  anahtar repoda değil, yalnızca dağıtım secret'ındadır.
  Açık anahtar parmak izi (SPKI DER sha256):
  `b2db14bb46d5fb599b68c69205a0c7221d814736da3399c2df539248b20b36bd`.
- Doğrulama: `guvenli-temizlik --imza-dogrula SHA256SUMS` (imza + özetler)
  ya da `openssl pkeyutl -verify -pubin -inkey SHA256SUMS.pub -rawin
  -in SHA256SUMS -sigfile SHA256SUMS.sig`.
- `guvenli-temizlik --guncelle` imza ve özet geçmeden hiçbir şey kurmaz.
- Her Release'de SPDX SBOM (`*.sbom.spdx.json`) da yayımlanır; bağımlılık
  zafiyeti denetimi için `osv-scanner --sbom` vb. araçlarla taranabilir.
- Otomasyon bağımlılıkları SHA ile sabitlenir; Dependabot güncellemeleri
  aylık PR olarak gelir, güvenlik güncellemeleri (secret scanning açık)
  repo üzerinden otomatik önerilir.

## Bu politika dışında

İletişim ve gizlilik için: [GitHub Issues](https://github.com/sevinsaygi3080-tech/guvenli-temizlik/issues)
yalnızca kamuya uygun konular içindir; güvenlik açıklarını buraya **yazmayın**.
