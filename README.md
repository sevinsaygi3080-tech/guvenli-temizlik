# Güvenli Temizlik (Safe Disk Cleanup)

Türkçe, güvenli ve öngörülebilir bir Linux disk temizlik betiği ve ona eşlik
eden test betikleri.

## Gereksinimler

- GNU/Linux, Bash 4 veya üzeri, GNU findutils/coreutils, `awk`, `sed` ve
  `grep`.
- Etkileşimli modda ve `--plan`/`--apply` ile `dup` ve `big` adımlarının dosya
  özeti alabilmesi ve dosya silebilmesi için Python 3 ve
  `guvenli-temizlik-safe-delete.py` yardımcısı ana betikle aynı dizinde olmalı.
  Bu adımlar çalışmadan önce ikisi de kontrol edilir; eksik gereksinim halinde
  açık hata verilir ve hiçbir dosya silinmez. `--dry-run` bu gereksinimi istemez.
- `journalctl`, `systemd-tmpfiles`, `sudo`, `npm` ve `docker` yalnızca ilgili
  sistem temizliği adımlarında kullanılır.

## Dosyalar

- `guvenli-temizlik.sh` — ana temizlik betiği.
- `guvenli-temizlik-safe-delete.py` — ev dizinindeki dosyaları güvenli biçimde
  (yeniden doğrulayarak) silen Python yardımcı.
- `guvenli-temizlik-test.sh` — ana betiğin birim/entegrasyon testleri.
- `guvenli-temizlik-docker-test.sh` — Docker ölçüm fonksiyonunun fixture testleri.

## Kullanım

```bash
./guvenli-temizlik.sh [--dry-run | --plan DOSYA | --apply DOSYA] [--ayarlar] [--dogrula] [--devam] [--cop-kutusu [DİZİN]] [--geri-al [DİZİN]] [--min BOYUT] [--sadece ADIMLAR] [--atla ADIMLAR] [--json DOSYA] [--help]
```

- `--dry-run` — hiçbir şey silinmez, tahmini kazanç raporlanır.
- `--plan DOSYA` — adayları ve dosya özetlerini DOSYA'ya yazar; hiçbir şey silinmez, TTY gerekmez.
- `--apply DOSYA` — yalnızca DOSYA'daki ve hâlâ değişmemiş yolları siler; TTY gerekmez.
- `--min BOYUT` — yalnızca bu boyut ve üzerindeki adımlar sorulur (ör. `100M`, `512k`, `1048576`).
- `--sadece ADIMLAR` — yalnızca bu adımlar çalışır (virgül ya da boşlukla).
- `--atla ADIMLAR` — bu adımlar atlanır.
- `--json DOSYA` — kuru çalıştırmada makinece okunabilir JSON raporu yazar.
- `--ayarlar` — ayarlar ekranını açar: dosya eşiği, karar geçmişi, kalıcı atlanan adımlar.
- `--dogrula`, `--validate` — yapılandırma ve ortam ayarlarını doğrular; temizlik yapmaz.
- `--devam` — kesintide kalan adımdan devam eder (işlem günlüğü/devam noktası).
- `--devam-sifirla` — devam noktasını siler.
- `--cop-kutusu [DİZİN]` — silinen ev dizini dosyalarını DİZİN'e (varsayılan:
  `$XDG_STATE_HOME/guvenli-temizlik/cop-kutusu`) taşır, manifest yazar; kalıcı
  silme yerine. Yalnızca `dup`/`big` dosya silmelerini kapsar; sistem
  önbellekleri yeniden üretilebilir olduğundan kalıcı silinir.
- `--geri-al [DİZİN]` — çöp kutusu oturumundaki dosyaları geri alır; DİZİN
  verilmezse en son oturum kullanılır.
- `--cop-kutusu-temizle [DİZİN] [GÜN]` — çöp kutusundaki GÜN'den (varsayılan:
  `TRASH_RETENTION_DAYS`, 30) eski oturumları temizler; DİZİN verilmezse
  varsayılan çöp kutusu kökü kullanılır.
- `--help`, `--yardim` — yardım metnini stdout'a yazar (çıkış 0).

Adım adları: `apt`, `journal`, `tmpfiles`, `npm`, `docker`, `pip`, `pycache`,
`dup`, `big`.

Etkileşimli mod onayları stdin'den okunur ve bir uçbirim (TTY) ister; `--dry-run`,
`--plan`, `--apply` ve `--geri-al` TTY istemez.

## Birebir aynı dosyalar (dup)

Her grupta kopyalar numarayla listelenir; önce tutulacak kopyanın numarası
(Enter = en eski kopya), sonra silineceklerin numaraları sorulur (`1,3` gibi;
`t` kalan tümü, Enter hiçbiri). Seçilen her dosya silinmeden hemen önce yeniden
doğrulanır; seçim yapılmazsa hiçbir kopya silinmez. `--dry-run` yalnızca
listeler, `--plan` ise en eski kopyayı tutacak biçimde planı yazar.

## Ayarlar

`--ayarlar` temizlik yapmaz; bir uçbirimde ayar ekranını açar ve şunları gösterir:

- yapılandırma dosyasının yolu ve etkin değerler (`MIN_FILE_BYTES`,
  `BIG_LIST_LIMIT`, `SCAN_DEPTH`, `SCAN_TIMEOUT`, `LOG_MAX_BYTES`),
- son 30 günde her adımda verdiğin `evet`/`hayır` yanıtları,
- kalıcı olarak atlanan adımlar (`ATLA`).

Ekrandan yapılabilecekler:

1. **Yalnızca büyük öğeler** — dosya eşiğini (`MIN_FILE_BYTES`) sorup
   yapılandırmaya yazar; örneğin `100M` yazınca yalnızca 100 MB ve üzeri
   dosyalar önerilir, `0` sınırı kaldırır.
2. **Hayır dediklerimi bir daha sorma** — son 30 günde `hayır` dediğin
   adımları yapılandırmadaki `ATLA` listesine ekler; sonraki çalıştırmalarda bu
   adımlar `--atla` verilmiş gibi sessizce atlanır.
3. **ATLA listesinden adım çıkar / listeyi sıfırla** — numaralı listeyi gösterir;
   `1,3` gibi numaralar seçilen adımları, `t` listeyi tamamen sıfırlar (Enter
   vazgeçer). Değişiklik yapılandırma dosyasına yazılır, diğer satırlar korunur;
   liste boşalırsa `ATLA=` olarak kalır.
4. **Karar geçmişini temizle** — karar dosyasını boşaltır.
5. **Çöp kutusunu temizle** — `${TRASH_RETENTION_DAYS}` günden eski oturumları
   temizler.
6. **Korunan yolları yönet** — taramadan hariç tutulacak yolları (KORUNAN)
   görüntüleyip düzenler; boş bırakırsanız liste temizlenir.
7. **Çıkış**.

Kararlar `$XDG_STATE_HOME/guvenli-temizlik/kararlar.tsv` (varsayılan
`~/.local/state/...`) altında `zaman<TAB>adım<TAB>karar` satırları olarak
tutulur; dosya 64 KiB'ı geçince son 200 satıra indirilir.

## Plan / uygula

```bash
./guvenli-temizlik.sh --plan /tmp/temizlik.plani   # adayları yaz, hiçbir şey silme
$EDITOR /tmp/temizlik.plani                         # planı gözden geçir
./guvenli-temizlik.sh --apply /tmp/temizlik.plani  # yalnızca değişmemiş yolları sil
```

- `--plan` yalnızca dosya yolu üreten adımları (`dup`, `big`) çalıştırır; her
  adayın yolu ve dosya özeti (HOME aygıt/inode, boyut, aygıt, inode, mtime,
  ctime, bağlantı sayısı) plana yazılır. Plan dosyası `0600` izinleriyle
  oluşturulur; diğer adımlar (apt, journal, tmpfiles, npm, docker, pip,
  pycache) plana yazılamaz ve plan modunda çalışmaz.
- `--apply` planı yalnızca aynı ev dizini için kabul eder (`home` satırı `HOME`
  ile eşleşmeli). Her yol silinmeden hemen önce plan özetiyle karşılaştırılır;
  plan yazıldıktan sonra değişmiş, taşınmış ya da silinmiş yollar atlanır. Son
  karar güvenli silme yardımcısında verilir.
- `dup` adımında tutulacak dosya `big` adımında aday olarak yinelenmez; elle
  düzenlenmiş bir planda aynı yol hem tutulan hem silinecek olarak geçiyorsa
  `--apply` o yolu silmez.
- `big` adımında listedeki **tüm** adaylar plana yazılır ve `--apply` bunların
  hepsini siler; planı uygulamadan önce gözden geçir. Kapsamı değiştirmek için
  planı `--sadece`/`--atla` ile yeniden üret.
- Plan biçimi sekmeyle ayrılmıştır ve elle düzenlemek için tasarlanmamıştır;
  değiştirilen satırların özeti eşleşmeyeceği için o yollar silinmez.

## Kesintiden devam (--devam)

Betik her adımı başlarken `${XDG_STATE_HOME:-$HOME/.local/state}/guvenli-temizlik/devam.nokta`
dosyasına o adın kimliğini yazar. Bir çalıştırma kesintiye uğrarsa (Ctrl+C,
SIGTERM ya da hata) bu dosya kalır; sonraki çalıştırmada:

```bash
./guvenli-temizlik.sh --devam
```

verilirse devam noktasındaki adımdan önceki adımlar atlanır ve o adımdan
itibaren devam edilir. `--devam` başka modlarla (`--dry-run`, `--plan`,
`--apply`, `--ayarlar`, çöp kutusu modları, `--dogrula`) birlikte kullanılamaz;
`--sadece` verilmişse devam noktası yoksayılır. Devam noktasını elle silmek
için:

```bash
./guvenli-temizlik.sh --devam-sifirla
```

## Çöp kutusu (geri alınabilir silme)

`--cop-kutusu` verildiğinde `dup`/`big` adımlarında silinen dosyalar kalıcı
olarak silinmez; her çalıştırma için tarih-saat ve PID'den oluşan bir oturum
dizini (`cop-kutusu/<oturum>/`) oluşturulur, dosyalar ev dizinine göreli yolları
korunarak oraya taşınır ve `manifest.tsv`'ye özgün yol, çöp kutusu yolu, boyut,
mtime, aygıt, inode ve içerik SHA-256 hash'i kaydedilir. Geri almak için:

```bash
./guvenli-temizlik.sh --geri-al /yol/cop-kutusu/<oturum>
# ya da en son oturumu otomatik seç:
./guvenli-temizlik.sh --geri-al
```

Geri alma yalnızca çöp kutusundaki dosya manifest ile birebir aynıysa (boyut,
mtime, aygıt, inode ve içerik hash'i) yapılır; hedefte zaten bir dosya varsa atlanır. Çöp kutusu
dizini `HOME` altındaysa taramaya dahil edilmez. Sistem önbellekleri (apt,
journal, tmpfiles, npm, docker, pip, pycache) çöp kutusuna alınmaz; bunlar
yeniden üretilebilir olduğundan kalıcı silinir.

## Güvenlik

- Tarayıcı profillerine, şifrelere, çerezlere, oturumlara ve tarayıcı verilerine
  dokunmaz; proje dosyaları, Docker imajları ve sanal ortamlar korunur.
- `HOME` boş, göreli, kök (`/`) ya da var olmayan bir dizin ise betik durur.
- `HOME` sondaki `/` karakteri normalleştirilir.
- sudo gerektiren adımlar (`apt`, `journal`, `tmpfiles`) sudo yoksa açık bir
  mesajla başarısız olur.
- Ev dizini dosyaları silinmeden önce Python yardımcısıyla yeniden doğrulanır:
  boyut, aygıt, inode, mtime, ctime, bağlantı sayısı ve (birebir aynı dosyalarda)
  içerik karşılaştırılır; sembolik bağlantıya dönüştürülmüş ya da taşınmış
  hedefler silinmez.
- Sinyaller (SIGINT/SIGTERM) yakalanır; hangi adımda kesildiği raporlanır.

## Ortam değişkenleri

- `MIN_FILE_BYTES` — büyük dosya eşiği (varsayılan 10485760).
- `BIG_LIST_LIMIT` — listelenecek büyük dosya sayısı (varsayılan 15).
- `LOG_MAX_BYTES` — günlük döndürme eşiği (varsayılan 1048576).
- `SCAN_TIMEOUT`, `SCAN_DEPTH` — tarama sınırları.
- `TRASH_DIR` — `--cop-kutusu` verilmediğinde kullanılan varsayılan çöp kutusu
  kökü (varsayılan `$XDG_STATE_HOME/guvenli-temizlik/cop-kutusu`).
- `TRASH_RETENTION_DAYS` — çöp kutusu oturumlarının saklama süresi, gün
  (varsayılan 30; 1–3650).
- `KORUNAN` — taramadan hariç tutulacak yollar (boşluk/virgülle ayrılmış);
  ev dizinine göreli ya da mutlak yol olabilir (`~` desteklenir).
- `HARIC` (takma ad: `EXCLUDE`) — `dup`/`big` taramalarından hariç tutulacak
  yol/kalıp (boşluk/virgülle ayrılmış); ev dizinine göreli ya da mutlak yol
  olabilir (`~` desteklenir). `/` içeren tokenlar yol kalıbı (`-path`),
  içermeyenler dosya adı (`-name`) olarak uygulanır (ör. `HARIC="*.log,/tmp"`).
- `DUP_HASH` — duplicate tespitinde içerik hash'i stratejisi: `sample`
  (varsayılan; dosyanın başından ve sonundan 64 KiB) ya da `full` (tüm dosyanın
  SHA-256). `full` daha yavaştır ama daha kesindir.

`SAMPLE_BYTES` sabittir (65536).

Ayarlar çalışma başlamadan doğrulanır: tam sayı olmayan ya da aralık dışı bir
değer (ör. `MIN_FILE_BYTES=abc`, `BIG_LIST_LIMIT=0`) açık hata verip betiği
durdurur. `MIN_FILE_BYTES` ve `LOG_MAX_BYTES` negatif olamaz (en çok 15 hane);
`BIG_LIST_LIMIT` 1–100000, `SCAN_DEPTH` 0–64, `SCAN_TIMEOUT` 1–86400.

## Günlük

`$XDG_STATE_HOME/guvenli-temizlik/temizlik.log` (varsayılan
`~/.local/state/...`). 1 MiB'ı geçince tek yedek (`temizlik.log.1`) olarak
döndürülür. Seçenekler de günlüğe yazılır.

## Yapılandırma

İsteğe bağlı: `${XDG_CONFIG_HOME:-$HOME/.config}/guvenli-temizlik.conf`
anahtar=değer satırları (MIN_FILE_BYTES, BIG_LIST_LIMIT, LOG_MAX_BYTES,
SCAN_DEPTH, SCAN_TIMEOUT, ATLA, TRASH_DIR, TRASH_RETENTION_DAYS, KORUNAN,
HARIC/EXCLUDE, DUP_HASH). Öncelik: CLI > ortam değişkeni > yapılandırma > varsayılan.
`HARIC` ve `EXCLUDE` yapılandırma anahtarları eşdeğerdir (ikisi de `HARIC`
değişkenine yazılır). `DUP_HASH` yalnızca `sample` ya da `full` değerini alır.
`ATLA` virgül ya da boşlukla ayrılmış adım adlarıdır (`apt`, `dup`, `big`, …);
`--atla` ile birleşir; `--ayarlar` ekranı bu listeye ekleme, adım çıkarma ve
sıfırlama yapabilir.

## Eşzamanlı Çalışma

Aynı kullanıcı için aynı anda yalnızca bir süreç çalışır (flock). İkincisi açık
mesajla çıkar.

## Testler

```bash
bash -n guvenli-temizlik.sh guvenli-temizlik-test.sh guvenli-temizlik-docker-test.sh
bash ./guvenli-temizlik-test.sh
bash ./guvenli-temizlik-docker-test.sh
```

`guvenli-temizlik-test.sh` önce üç betiği `shellcheck -S warning` ile denetler:
shellcheck hata ya da uyarı bildirirse test başarısız olur; shellcheck kurulu
değilse denetim `SKIP` satırıyla atlandığını bildirir ve testin geri kalanı
çalışır.

Testler için de Python 3, GNU/Linux araçları ve util-linux `script` gerekir.
Test betikleri gerçek `$HOME`'a dokunmaz; geçici HOME ve stub PATH kullanır.
Gerçek mod testleri bir PTY (`script`) içinde çalıştırılır. `unshare` varsa
root-koruması testi de denenir; kullanıcı ad alanları kullanılamıyorsa bu test
atlanır.