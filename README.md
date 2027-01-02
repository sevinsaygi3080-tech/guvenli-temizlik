# Güvenli Temizlik (Safe Disk Cleanup)

Türkçe, güvenli ve öngörülebilir bir Linux disk temizlik betiği ve ona eşlik
eden test betikleri.

Kısa İngilizce özet: [`README.en.md`](README.en.md). Bash/zsh tamamlama
betikleri `completions/` altındadır (paketler `.deb`/`.rpm` ile kurar).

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
- `guvenli-temizlik-envanter.py` — `--envanter` akıllı takibinin ölçüm/fark
  yardımcısı (ana betikle aynı dizinde olmalı).
- `guvenli-temizlik-test.sh` — ana betiğin birim/entegrasyon testleri.
- `scripts/kaldir.sh` — tam kaldırma yolu (birimler/binary/sudoers + isteğe
  bağlı durum/çöp; `--rapor` salt gösterim).
- `scripts/kaldir-test.sh` — kaldırma yolunun fixture testleri.
- `guvenli-temizlik-docker-test.sh` — Docker ölçüm fonksiyonunun fixture testleri.
- `guvenli-temizlik-ui/` — Go + Wails masaüstü arayüzü ve ön yüz testleri.

## Kullanım

```bash
./guvenli-temizlik.sh [--dry-run | --plan DOSYA | --apply DOSYA] [--envanter] [--kesif] [--kesif-zamanla] [--paketler] [--kategori KATEGORİLER] [--ayarlar] [--dogrula] [--kurulum] [--devam] [--devam-sifirla] [--islem-gunlugu [DOSYA]] [--adim-gunlugu [DOSYA]] [--cop-kutusu [DİZİN]] [--geri-al [DİZİN]] [--cop-kutusu-temizle [DİZİN] [GÜN]] [--cop-kutusu-durum [DİZİN]] [--cop-kutusu-bosalt [DİZİN]] [--min BOYUT] [--sadece ADIMLAR] [--atla ADIMLAR] [--json DOSYA] [--evet] [--guncelle] [--guncelle-kontrol] [--imza-dogrula DOSYA] [--help]
```

- `--dry-run` — hiçbir şey silinmez, tahmini kazanç raporlanır.
- `--plan DOSYA` — adayları ve dosya özetlerini DOSYA'ya yazar; hiçbir şey silinmez, TTY gerekmez.
- `--apply DOSYA` — yalnızca DOSYA'daki ve hâlâ değişmemiş yolları siler; TTY gerekmez.
- `--min BOYUT` — yalnızca bu boyut ve üzerindeki adımlar sorulur (ör. `100M`, `512k`, `1048576`).
- `--sadece ADIMLAR` — yalnızca bu adımlar çalışır (virgül ya da boşlukla).
- `--atla ADIMLAR` — bu adımlar atlanır.
- `--kategori KATEGORİLER` (takma adı `--dup-kategori`) — dup/big taramasında
  yalnızca seçilen dosya kategorilerini önerir (belgeler, gorseller,
  arsivler, video, diger).
- `--envanter` — ev dizininde eşik üstü dosyaları kalıcı durum dosyasıyla izler:
  dizin toplamları, yaş, önceki görüntüye göre büyüme. Hiçbir dosya silinmez;
  yalnızca kendi durum dosyası yazılır (ayrıntı: "Akıllı takip" bölümü).
- `--paketler` — elle ya da harici kaynaktan yüklenmiş paket ve uygulamaları
  gruplar hâlinde listeler (yerel `.deb`, üçüncü taraf depoları, artık `rc`
  yapılandırmaları, snap, flatpak, AppImage); hiçbir şey silmez. Kaynak,
  `apt-cache policy` tablosundan tahmin edilir. Kaldırma ayrıdır:
  `--paket-kaldir --simulasyon` ile apt simülasyonu (snap/flatpak için
  `--uygulama-kaldir snap|flatpak --simulasyon`), gerçek kaldırma yalnızca
  arayüzden seçim ve onayla yapılır (`apt-get purge`; parolasız sudo kuralı
  ister — 1.0.42 dar varsayılanda yoktur, `scripts/sudoers-kur.sh kur
  apt-snap-kaldirma` ile bilinçli opt-in).
- `--kesif` — salt okunur sistem şişmesi taraması: bilinen noktalar
  (coredump, Docker (`docker system df`), systemd günlükleri
  (`journalctl --disk-usage`), apt önbelleği ve listeleri, flatpak,
  `/var/tmp`, `/var/log` (journald hariç), `~/.cache`, `~/.npm`, masaüstü
  çöp kutusu, çekirdek raporları, snap revizyonları, podman/libvirt
  depolama) `du` ile ölçülür; ayrıca `/var` (derinlik 2) ve ev dizininde
  listede olmayan eşik üstü dizinler de eklenir (`KESIF_EXTRA_MIN_BYTES`,
  varsayılan 200 MB; en fazla `KESIF_EXTRA_LIMIT`, varsayılan 5). Satır
  durumları: `ok` (tam ölçüm), `partial` (bazı alt dizinler okunamadı;
  boyut eksik olabilir), `denied` (izin yok), `error` (yetki dışı ölçüm
  hatası), `missing` (yol ya da komut yok; raporda listelenmez). `note`
  alanı `sudo` ise boyut parolasız sudo ile ölçülmüştür (kapatmak için
  `GUVENLI_TEMIZLIK_KESIF_SUDO=0`). Ölçümler süre sınırlarıyla çalışır
  (`KESIF_SPOT_TIMEOUT` varsayılan 180 sn, `KESIF_EXTRA_TIMEOUT` 120 sn).
  Hiçbir dosya silinmez.
- `--json DOSYA` — `--dry-run`, `--kesif`, `--envanter` ve `--paketler` için makinece okunabilir JSON raporu yazar.
- `--ayarlar` — ayarlar ekranını açar: dosya eşiği, karar geçmişi, kalıcı atlanan adımlar.
- `--dogrula`, `--validate` — yapılandırma ve ortam ayarlarını doğrular; temizlik yapmaz. Ayrıca ortam doktoru bölümü bağımlılıkları, yardımcıları/parolasız sudo durumunu, zamanlayıcı ve systemd birim senkronunu, kilit/plan artığı, yapılandırma yinelenen anahtarını ve durum/log dizini-dosyası sağlık sinyallerini yerel/çevrimdışı raporlar (uyarılar çıkış kodunu değiştirmez).
- `--kurulum` — betikleri, arayüz ikilisini (varsa), systemd kullanıcı birimlerini ve masaüstü başlatıcısını kurar; kalan argümanlar betiğin yanındaki `install.sh`'e iletilir. `--zamanlayicilar` dört zamanlayıcıyı da etkinleştirir, `--kaldır` her şeyi kaldırır. Temizlik yapmaz. Doğrudan kullanım: `./install.sh`.
- `--devam` — kesintide kalan adımdan devam eder (işlem günlüğü/devam noktası).
- `--devam-sifirla` — devam noktasını siler.
- `--islem-gunlugu [DOSYA]` — plan/apply işlem günlüğünü gösterir (seçilen yollar, başladı/bitti/atlandı/hata, kesintide kalan).
- `--adim-gunlugu [DOSYA]` — adım günlüğünü gösterir; adım başına son koşum, G-kodu ayrıntıları insan diline çevrilerek.
- `--cop-kutusu [DİZİN]` — silinen ev dizini dosyalarını DİZİN'e (varsayılan:
  `$XDG_STATE_HOME/guvenli-temizlik/cop-kutusu`) taşır, manifest yazar; kalıcı
  silme yerine. Yalnızca `dup`/`big` dosya silmelerini kapsar; sistem
  önbellekleri yeniden üretilebilir olduğundan kalıcı silinir.
- `--geri-al [DİZİN]` — çöp kutusu oturumundaki dosyaları geri alır; DİZİN
  verilmezse en son oturum kullanılır.
- `--cop-kutusu-temizle [DİZİN] [GÜN]` — çöp kutusundaki GÜN'den (varsayılan:
  `TRASH_RETENTION_DAYS`, 30) eski oturumları temizler; DİZİN verilmezse
  varsayılan çöp kutusu kökü kullanılır.
- `--cop-kutusu-durum [DİZİN]` — çöp kutusu özeti: toplam boyut, oturum
  sayısı, en eski oturum ve sonraki otomatik budama bilgisi (salt okunur).
- `--cop-kutusu-bosalt [DİZİN]` — TÜM oturumları onayıyla kalıcı siler ve
  doğrulanmış boşaltma makbuzu basar. Arayüzdeki “Çöp kutusunu tamamen
  boşalt” düğmesi aynı akışı kullanır.
- `--help`, `--yardim` — yardım metnini stdout'a yazar (çıkış 0).
  `--version`, `--surum` — sürümü gösterir.

Adım adları: `apt`, `journal`, `tmpfiles`, `npm`, `docker`, `pip`, `pycache`,
`cache`, `crash`, `coredump`, `oldlogs`, `aptlists`, `browsercache`, `dup`, `big`.

### Silme semantiği matrisi

Her adımın ne yaptığı ve geri kazanılabilirliği (arayüzdeki adım kartları da
bu ayrımı gösterir). Üç kip vardır: **gerçek silme** (kalıcı; çöp kutusu
kullanılmaz), **geçici karantina** (yalnızca çöp kutusu açıkken ev dosyalarında;
kalıcı silme ancak çöp boşaltmayla olur) ve **asla dokunma** (korunan yollar
ölçülür ama silinmez). Önbellek adımları gerçek silmedir: içerik yeniden
indirilir/üretilir, "çöpte kaldı, yer açılmadı" sürprizi olmaz. `dup`/`big`
kullanıcı dosyalarında varsayılan davranış bilinçli KALICI silmedir; geri
indirilemez, onay bunu kabul eder.

| Adım | Semantik | Geri kazanım |
| --- | --- | --- |
| `apt` | Gerçek silme (önbellek) | Yeniden indirilir |
| `journal` | Gerçek silme | Geri getirilemez (eski sistem günlükleri) |
| `tmpfiles` | Gerçek silme | Geri getirilemez (süresi dolmuş geçici dosyalar) |
| `npm` | Gerçek silme (önbellek) | Yeniden indirilir/üretilir |
| `docker` | Komutla kaldırma | İmajlar yeniden çekilir; yerel imajlar geri getirilemez |
| `pip` | Gerçek silme (önbellek) | Yeniden indirilir |
| `pycache` | Gerçek silme (derleme artığı) | Yeniden üretilir |
| `cache` | Gerçek silme (önbellek) | Yeniden üretilir (küçük resimler, yazı tipi, shader, Go derleme) |
| `aptlists` | Gerçek silme (önbellek) | Yeniden indirilir (`apt update`) |
| `browsercache` | Gerçek silme (önbellek) | Yeniden üretilir (tarayıcı önbellekleri; parolalar/çerezler etkilenmez) |
| `crash` | Gerçek silme | Geri getirilemez (çökme raporları) |
| `coredump` | Gerçek silme | Geri getirilemez (çekirdek dökümleri) |
| `oldlogs` | Gerçek silme | Geri getirilemez (rotasyonlu eski günlükler) |
| `dup`, `big` | Onaylı KALICI silme (varsayılan) | Geri indirilemez; çöp kutusu açıksa geçici karantinaya alınır, boşaltınca kalıcı olur |
| korunan yollar | Asla dokunma | Sistem dizinleri, yapılandırma/durum dizinleri ve dışlanan yollar envanterde ölçülür ama silinmez |
| `--paket-kaldir` (arayüz) | Komutla kaldırma | Paket yeniden kurulabilir |
| `--kesif`, `--envanter`, `--paketler` | Salt okunur | — |

Sistem önbellek adımları çöp kutusunu kullanmaz: yeniden üretilebilir
içerik kalıcı silinir. Çöp kutusu yalnızca ev dizini dosya silmelerinde
(`dup`/`big` ve plan uygulama) geçerlidir; diğer adımlar (apt, journal,
tmpfiles, npm, pip, pycache, cache, browsercache, aptlists, crash, coredump, oldlogs) kalıcı siler, docker/paket kaldırma ise
ilgili komutlarla yapılır.

Etkileşimli mod onayları stdin'den okunur ve bir uçbirim (TTY) ister; `--dry-run`,
`--plan`, `--apply`, `--geri-al` ve `--envanter` TTY istemez.

## Birebir aynı dosyalar (dup)

Her grupta kopyalar numarayla listelenir; önce tutulacak kopyanın numarası
(Enter = en eski kopya), sonra silineceklerin numaraları sorulur (`1,3` gibi;
`t` kalan tümü, Enter hiçbiri). Seçilen her dosya silinmeden hemen önce yeniden
doğrulanır; seçim yapılmazsa hiçbir kopya silinmez. `--dry-run` yalnızca
listeler, `--plan` ise en eski kopyayı tutacak biçimde planı yazar.

`dup`/`big` aday satırları nötr karar bağlamı (`sinyaller:`) taşır. Sinyaller
silme kuralı değildir — karar yine kullanıcınındır; arayüz onay penceresinde de
aynı sinyaller yolların yanında görünür. Aynı kurallar betikte
(`candidate_signals`) ve arayüzde (`candidateSignals`) uygulanır; parite testi
iki ucun birebir aynı çıktıyı ürettiğini CI'da sabitler.

### Sinyal ve öneri sözlüğü

Sinyal dizisi ` · ` ile ayrılmış belirteçlerden oluşur ve soldan sağa sabit
sıralıdır:

1. **Sınıf belirteci** (her zaman başta, tam bir tane):
   - `sistem` — ev dizini dışında, sistem kökü altında (`/bin`, `/usr`,
     `/etc`, `/var`, `/opt`, `/boot`, `/snap`, `/srv`, `/proc`, `/sys`, `/dev`,
     `/run`, `/media`, `/mnt` ve karşılıkları)
   - `sistemle-ilgisiz` — ev dizini dışında, sistem kökü olmayan yol
   - `önbellek` — ev göreceli yolunda `.cache`, `.npm`, `.cargo`, `.rustup`,
     `.gradle`, `.m2` kırılımı ya da `go/pkg/mod` kesimi
   - `indirme` — `İndirilenler`/`Downloads`/`download`/`Download` ya da
     `Yüklenenler`/`Uploads`/`upload`/`Upload` kırılımı; bu sınıf ayrıca
     `kullanıcı yükleme` belirtecini de taşır
   - `proje` — üst dizinlerden birinde proje işareti: `.git`, `package.json`,
     `pyproject.toml`, `go.mod`, `Cargo.toml`, `pom.xml`, `build.gradle`,
     `composer.json`
   - `ev` — yukarıdakilerin hiçbiri (ev dizini içi düz yol)
2. **Yaş/erişim/sahip** (dosya durumu okunabiliyorsa): `yaş Ng` (son
   değişiklik), `erişim Ng` (son erişim; sıfırsa yazılmaz), `hardlink`
   (bağlantı sayısı birden çoksa), `başka sahip` (dosya sahibi etkin
   kullanıcıdan farklıysa) ve `yetki yok` (üst dizin etkin kullanıcıya
   yazma izni vermiyorsa ya da yapışkan bitli dizinde dosya başka sahibe
   aitse). Yetki, dosyanın kendi yazma bitine değil silmeyi belirleyen üst
   dizine bakılarak değerlendirilir; kök kullanıcıda `yetki yok` üretilmez.
3. **Çoğunluk**: `N kopya` (`dup`, tutulan dahil grup büyüklüğü) ya da
   `N aynı boyutta aday` (`big`), yalnızca N > 1 iken. Aynı dizinde başka
   kopya/aday varsa `aynı klasör`.
4. **Paket izi**: ev göreceli bilinen paket önbelleği kırılımı varsa
   `paket izi` (`.cache/pip`, `.npm/_cacache`, `.cargo/registry`,
   `go/pkg/mod`, `.gradle/caches`, `.m2/repository`,
   `.local/share/pnpm/store`). Sınıf `önbellek` ise ya da paket izi varsa son
   belirteç `yeniden indirilebilir olabilir` olur.

Örnekler:

- `önbellek · yaş 10g · erişim 10g · paket izi · yeniden indirilebilir olabilir`
- `indirme · kullanıcı yükleme · yaş 0g · erişim 0g`
- `ev · yaş 0g · hardlink · 2 kopya · aynı klasör`
- `sistem`
- `sistemle-ilgisiz · yaş 3g · erişim 1g`
- `ev · yaş 0g · erişim 0g · başka sahip · yetki yok`

`Öneri:` satırı sinyallerden kısa bir karşılık üretir (silme emri değildir;
ilk eşleşen kural uygulanır):

| Koşul (sinyal dizisine göre) | Öneri |
|---|---|
| `sistem` ile başlar | `sistem yolu — temizleme önerilmez` |
| `yetki yok` içerir | `yetki gerekli — silmeden önce incele` |
| `aynı klasör` içerir | `aynı klasörde çokluk — kopya temizliği önerilir` |
| `yeniden indirilebilir`, `kullanıcı yükleme`, `önbellek` ya da `indirme` içerir | `kullanıcı yüklemesi / yeniden indirilebilir — silinebilir` |
| `sistemle-ilgisiz` ile başlar | `sistemle etkileşimi olmayan — yer kaplayan silinebilir` |
| `proje` içerir | `proje dosyası — yedeklemeden silme` |
| diğer | `incele — öneri belirsiz` |

Sinyal ve öneri, `--plan` dosyasında her aday satırının 12. ve 13. alanları
olarak da taşınır (öneri 13. alandadır); kuyruksuz eski planlar da
okunabilir. `--apply` bu alanları silme kararına katmaz.

## Ayarlar

`--ayarlar` temizlik yapmaz; bir uçbirimde ayar ekranını açar ve şunları gösterir:

- yapılandırma dosyasının yolu ve başlıca etkin değerler (dosya eşiği,
  tarama sınırları, envanter/keşif eşikleri, günlük ve durum bütçesi),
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
6. **Çöp kutusu kapasitesini yönet** — azami toplam boyut (`TRASH_MAX_BYTES`) ve
   azami oturum sayısı (`TRASH_MAX_SESSIONS`) sınırlarını sorar; 0 sınırsızdır.
7. **Korunan yolları yönet** — taramadan hariç tutulacak yolları (KORUNAN)
   görüntüleyip düzenler; boş bırakırsanız liste temizlenir.
8. **Keşif büyüme uyarı eşiklerini yönet** — `KESIF_ALERT_BYTES`/`KESIF_ALERT_PCT`
   uyarı eşiklerini sorar.
9. **Çıkış**.

Kararlar `$XDG_STATE_HOME/guvenli-temizlik/kararlar.tsv` (varsayılan
`~/.local/state/...`) altında `zaman<TAB>adım<TAB>karar` satırları olarak
tutulur; arayüzden adım kapatılırken istenirse gerekçe kodu (1–3) 4. alan
olarak eklenir. Dosya 64 KiB'ı geçince son 200 satıra indirilir.

## Plan / uygula

```bash
./guvenli-temizlik.sh --plan /tmp/temizlik.plani   # adayları yaz, hiçbir şey silme
$EDITOR /tmp/temizlik.plani                         # planı gözden geçir
./guvenli-temizlik.sh --apply /tmp/temizlik.plani  # yalnızca değişmemiş yolları sil
```

- `--plan` yalnızca dosya yolu üreten adımları (`dup`, `big`) çalıştırır; her
  adayın yolu ve dosya özeti (HOME aygıt/inode, boyut, aygıt, inode, mtime,
  ctime, bağlantı sayısı) plana yazılır. Plan dosyası `0600` izinleriyle
  oluşturulur; dosya yolu üretmeyen diğer adımlar plana yazılamaz ve plan
  modunda çalışmaz.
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
- Aynı dosyaya yeniden plan üretmek önceki aday kümesiyle farkı yazar
  (plan üstbilgisinde `# fark` satırı: eklenen/çıkan/değişen sayıları ve
  baytları) ve özet çıktısında tek satırla gösterir; öncekinin zamanı
  `# fark_oncesi` satırındadır. UI aynı bilgiyi `diff*` alanlarıyla okur.
- Plan biçimi sekmeyle ayrılmıştır ve elle düzenlemek için tasarlanmamıştır;
  değiştirilen satırların özeti eşleşmeyeceği için o yollar silinmez.
- Aday satırının son iki alanı (12: sinyaller, 13: öneri) inceleme
  bağlamıdır; bkz. "Sinyal ve öneri sözlüğü".
- Uygulama sonunda durum dizinine **deneme kaydı** (`denemeler.tsv`:
  beklenen toplam, gerçekleşen, hüküm) yazılır ve makbuzda gösterilir;
  arayüzdeki deneme geçmişi kartı son kayıtları listeler.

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

`--apply` (plan uygulama) ayrıca planın yanında küçük bir **işlem günlüğü**
(`<plan>.islem.tsv`) yazar: seçilen yollar önceden kaydedilir, her yol
`başladı/bitti/atlandı/hata` olarak işlenir. Kesinti sonrası nerede kaldığını
görmek için:

```bash
./guvenli-temizlik.sh --islem-gunlugu /yol/plan.tsv
```

Yarım kalmış bir günlük varsa bir sonraki `--apply` bunu önce gösterir, sonra
yeni koşunun günlüğünü yazar. Çöp kutusu boşaltma ve etkileşimli big/dup
silme adımları da kendi işlem günlüğünü bırakır. Her olay satırının ardına
hash zinciri satırı (`# zincir`) yazılır: `sha256(önceki + olay)`. Günlük
kurcalanırsa (satır değiştirme/ekleme/silme) zincir kırılır; doctor plan
günlüğünde bunu `[OK]/[UYARI]` olarak raporlar, yarım günlük gösteriminde
`--apply` sonucu ayrıca basar.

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
dizini `HOME` altındaysa taramaya dahil edilmez. Sistem adımları çöp
kutusuna alınmaz; yeniden üretilebilir içerik kalıcı silinir.

## Akıllı takip (--envanter)

`big`/`dup` yalnız silme adaylarını görür: gizli dizinler, korunan yollar,
10 MB altı dosyalar ve 5 derinlikten ötesi tarama dışıdır; her çalıştırma
sıfırdan başlar. Alanın gerçekten nerede şiştiğini, neyin büyüdüğünü ve neyin
yıllardır el değmeden durduğunu görmek için `--envanter` bu daraltmaların
hepsini ölçümden kaldırır ve sonucu kalıcı durum dosyasına yazar:

```bash
./guvenli-temizlik.sh --envanter                 # ilk görüntü (temel)
# ... zaman geçer, dosyalar büyür/silinir ...
./guvenli-temizlik.sh --envanter --json rapor.json  # fark + makinece rapor
```

- **Kapsam**: HOME altındaki her düzenli dosya (gizli dizinler ve korunan
  yollar dahil — ölçülürler ama "korumali" etiketlenir, silme adayı yapılmazlar).
  Sembolik bağlantılar izlenmez. Sekme/satır sonu içeren adlar TSV durum
  dosyasında saklanamadığı için atlanır ve sayısı raporlanır.
- **Boyut**: diskteki gerçek alan (`st_blocks × 512`) sıralama ve toplamların
  esasidir; görünür boyut ayrı gösterilir. Seyrek (sparse) dosyalar
  "sparse" etiketlenir — görünür boyuttaki fark gerçek kazanç değildir.
  Aynı inode'a işaret eden sert bağlantı yolları toplamda bir kez sayılır.
- **Önceki görüntü farkı**: sonraki çalıştırmalar yeni/büyüyen/küçülen/
  taşınan (yol değişmiş, inode aynı)/kaybolan dosyaları ve dizin bazında
  disk farkını raporlar. Durum dosyası eski bir HOME'a aitse fark üretilmez.
- **Durum dosyası**: `$XDG_STATE_HOME/guvenli-temizlik/envanter.tsv`
  (0600 izinli, atomik yazılır). Birinci sütun yoldur; alt dizin detayı için
  dosyayı yola göre süzebilirsiniz. Silmek isterseniz bu dosyayı elle değil,
  `big`/`dup` adımlarını kullanın (öneriler envanterden değil, güvenli
  silme akışından gelir).
- **Süre**: tarama `SCAN_TIMEOUT` saniyeyle sınırlıdır; aşılırsa kısmi
  görüntü "KISMİ" uyarısıyla saklanır, sessizce tam sayılmaz. Büyük ev
  dizinlerinde `SCAN_TIMEOUT` yükseltin.
- **Eşik/limit**: `ENVANTER_MIN_BYTES` (varsayılan 1048576; altındaki dosyalar
  tek tek izlenmez ama dizin toplamlarına ve "eşik altı" özetine girer, bu
  yüzden binlerce küçük dosyanın şişmesi de görünür) ve `ENVANTER_LIMIT`
  (varsayılan 20; üst liste satır sayısı).
- **Dosya sistemi farkı**: rapor evi içeren dosya sisteminin doluluğunu da
  gösterir. FS dolumu, izlenen tüm dosyaların büyümesini belirgin biçimde
  (≥512 MiB) aşıyorsa "izsiz büyüme" uyarısı verir: fark ev dışındaki
  dizinlerde, dosya sisteminde ya da silinmiş-açık dosyalarda demektir.
- **Silinmiş-açık dosyalar**: `lsof` varsa, yolu silinmiş ama süreci hâlâ
  açık tuttuğu için alanı bırakılmamış dosyalar (pid/komutlarıyla) listelenir;
  sahipleri kapanınca alan kendiliğinden boşalır. `lsof` yoksa ya da hata
  verirse bu bölüm atlandığını söyler.
- **Büyüme uyarısı**: `ENVANTER_ALERT_BYTES` (varsayılan 0 = kapalı) bayt
  büyümeyi aşarsa rapor DİKKAT satırı basar ve JSON'da `changes.alert`
  işaretlenir; çıkış kodu değişmez (zamanlayıcıyı kırmaz). Uyarı ayrıca
  masaüstü bildirimi (`notify-send`, varsa) gönderir; `ENVANTER_BILDIRIM=0`
  ile kapatılır. Bildirim gönderilemezse sessizce geçilir.
- **Artımlı tarama** (`ENVANTER_ARTIMLI=1`): derinliği en az 2 olan ve dizin
  parmak izi (mtime/ctime/dev/ino) önceki görüntüyle aynı olan dizinler
  inilmeden atlanır; satırları ve toplamları taşınır. Sınır: dosya içeriğinin
  yerinde değişmesi üst dizinin mtime'ını değiştirmez, değişikliği ancak
  üst dizin değişince (ekleme/silme/yeniden adlandırma) ya da tam taramada
  görürsünüz. Envanter izleme içindir; silme kararları `big`/`dup`
  adımlarında taze anlık görüntülerle verilir.
- **Zamanlama**: `systemd/` altındaki kullanıcı birimleriyle haftalık
  otomatik takip kurulabilir:

  ```bash
  cp systemd/guvenli-temizlik-envanter.{service,timer} ~/.config/systemd/user/
  cp systemd/guvenli-temizlik-bildirim.service ~/.config/systemd/user/
  systemctl --user daemon-reload && systemctl --user enable --now guvenli-temizlik-envanter.timer
  ```

  Birimlerde kullanıcı işini yavaşlatmamak için kaynak sınırları önceden
gelir (`Nice=10`, `CPUQuota=50%`, `MemoryMax`, taramalarda
`IOSchedulingClass=idle`); gerekirse birim kopyasında gevşetin.

  Envanter hizmeti başarısız olursa `guvenli-temizlik-bildirim.service`
  (`OnFailure=`) masaüstü bildirimi gönderir; sessiz arızayı önler.

- **Zamanlanmış keşif** (isteğe bağlı): `--kesif-zamanla` sabit noktaların
  ölçümünü durum dosyasına (`kesif-son.tsv`) yazar, önceki görüntüden
  eşik üstü büyümeleri (`KESIF_ALERT_BYTES` varsayılanı 2 GiB,
  `KESIF_ALERT_PCT` varsayılanı %50) raporlar ve masaüstü bildirimi
  gönderir; hiçbir şey silmez:

  ```bash
  cp systemd/guvenli-temizlik-kesif.{service,timer} ~/.config/systemd/user/
  systemctl --user daemon-reload && systemctl --user enable --now guvenli-temizlik-kesif.timer
  ```

- **Haftalık otomatik temizlik** (isteğe bağlı): yalnızca düşük riskli
  adımlar (`apt`, `journal`, `tmpfiles`, `pip`, `pycache`, `cache`)
  zamanlayıcıyla koşar; `browsercache`, `docker`, `dup` ve `big` bilerek
  otomatik değildir. Adımlar
  `sudo` ister — parolasız sudo yoksa bu üçü başarısız yazılıp diğerleri
  sürer. Aynı parolasız sudo, `--kesif` kök alan ölçümünü de açar.
  1.0.42 ile kurulum varsayılanı **en az-yetki** profilidir: ölçüm + haftalık
  temizlik; arayüzden paket/snap kaldırma jokerleri (`apt-get purge *`,
  `snap remove *`) artık yalnız bilinçli opt-in ile kurulur.

  Hazır **sudoers profilleri** (`systemd/sudoers-profiles/` +
  `scripts/sudoers-kur.sh`):

  | Profil | İzinli | Yapamaz |
  |---|---|---|
  | `olcum` | `true`, `du` | tüm temizlik adımları, paket/snap kaldırma |
  | `apt-cache` (DAR VARSAYILAN) | ölçüm + `apt clean/autoclean`, `journalctl` vacuum, `tmpfiles` | `apt-get purge`, `snap remove` |
  | `apt-snap-kaldirma` (opt-in) | apt-cache + `apt-get purge *`, `snap remove *` | listelenen komutlar dışı her şey |

  ```bash
  scripts/sudoers-kur.sh list                 # profiller + yapamaz listeleri
  scripts/sudoers-kur.sh dogrula apt-cache    # kurmadan visudo -c -f denetimi
  scripts/sudoers-kur.sh kur apt-cache        # dar varsayılan: doğrula -> yedekle -> kur -> visudo -c
  scripts/sudoers-kur.sh kur apt-snap-kaldirma  # paket kaldırmayı açıyorsan (geniş opt-in)
  scripts/sudoers-kur.sh kaldir               # kuralı kaldır (geri alma)
  ```

  Kurulum, mevcut kuralı `/var/backups/` altına yedekler; kurulum sonrası
  genel `visudo -c` başarısız olursa kural geri alınır. Profil dosyalarında
  kullanıcı adı `@GT_USER@` yer tutucusudur, betik etkin kullanıcıyla işler.
  `systemd/guvenli-temizlik.sudoers` doğrudan `sudo install` ile de
  kurulabilir (kullanıcı adı `elma` ise) ve dar varsayılan kapsamı taşır:

  ```bash
  sudo install -m 0440 systemd/guvenli-temizlik.sudoers /etc/sudoers.d/guvenli-temizlik
  sudo visudo -c
  ```

  1.0.42 öncesi kurulmuş geniş kuralı olan sistemler, dokunulmazsa aynı şekilde
  çalışmayı sürdürür; dara çekmek için `scripts/sudoers-kur.sh kur apt-cache`.

  ```bash
  cp systemd/guvenli-temizlik-haftalik-temizlik.{service,timer} ~/.config/systemd/user/
  systemctl --user daemon-reload && systemctl --user enable --now guvenli-temizlik-haftalik-temizlik.timer
  ```

  Rapor: `journalctl --user -u guvenli-temizlik-haftalik-temizlik` ve durum
  dizinindeki `temizlik.log`.

- **Geçmiş eğilimi**: her çalıştırma önceki görüntüyü durum dosyasının
  yanındaki `arsiv/` dizinine tarihli kopya olarak saklar (`ENVANTER_HISTORY`,
  varsayılan 30 görüntü, 0 = kapalı). Rapor ilk→son toplam farkını ve dönem
  içinde en çok büyüyen üst dizinleri gösterir; `--json` çıktısında
  `history` ve `period_growth` alanları vardır.
- HOME dışı bilinen şişme noktaları (`/var`, Docker, journal…) bu modda
  değil, `--kesif` raporundadır.

## Güvenlik

- Tehdit modeli — `THREAT_MODEL.md` ve `SECURITY.md` (güven sınırları, varsayımlar, bildirim kanalı ve süreç).
- Güven yolu: `SECURITY.md` (bildirim) + `THREAT_MODEL.md` (güven sınırları).

- Tarayıcı profillerine, şifrelere, çerezlere, oturumlara ve tarayıcı verilerine
  dokunmaz; proje dosyaları, konteynere bağlı Docker imajları, volume'lar ve
  sanal ortamlar korunur.
- Docker adımında silme öncesi imaj listesi durum dizinine
  (`docker-imajlar-<zaman>.txt`, son 10 kayıt) yazılır; `DOCKER_KORU_IMAJLAR`
  (ortam değişkeni ya da ayar dosyası; boşluk/virgülle ayrılmış imaj
  başvuruları) listesindekiler silinmez. `--dry-run` önizlemesinde ve gerçek çalıştırmada silinecek/korunan imajlar listelenir; korunanlar `[korunuyor]` imiyle işaretlenir.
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
- `LOG_MAX_BYTES` — günlük döndürme eşiği (varsayılan 1048576). Karar geçmişi gibi büyüyen durum kayıtları da bu üst sınırı aşınca budanır.
- `DURUM_MAX_BYTES` — aracın kalıcı kayıtlarının toplam üst sınırı, bayt (varsayılan 52428800; 0 = kapalı). Çöp kutusu içeriği hariçtir; güncel envanter/keşif görüntüleri ve bekleyen plan korunur, tarihsel arşivler/Docker imaj kayıtları/karar geçmişi/işlem günlükleri (plan artıkları) yaş+boyut bütçesiyle atomik budanır. `--dogrula` bütçe satırının altında **durum tüketimi dökümü** (en büyük 5 durum dosyası, çöp hariç) basar; "neyi budarsam yer açılır" sorusunun ilk bakışıdır.
- `DURUM_MAX_AGE_DAYS` — tarihsel durum kayıtlarının yaş sınırı, gün (varsayılan 90; 0 = kapalı, 0–3650).
- `SCAN_TIMEOUT`, `SCAN_DEPTH`, `SCAN_MAX_FILES` — tarama sınırları (süre,
  derinlik ve en çok işlenecek dosya sayısı; varsayılan 200000). Dosya
  sınırına ulaşılan tarama kısmi sayılır ve `dup`/`big` eksik sonuçlarla
  çalışmaz.
- `TRASH_DIR` — `--cop-kutusu` verilmediğinde kullanılan varsayılan çöp kutusu
  kökü (varsayılan `$XDG_STATE_HOME/guvenli-temizlik/cop-kutusu`). Mutlak yol
  olmalı; göreli değer açık hatayla reddedilir.
- `XDG_CONFIG_HOME`, `XDG_STATE_HOME`, `XDG_CACHE_HOME` — göreli değerler
  yoksayılıp varsayılan (`~/.config`, `~/.local/state`, `~/.cache`)
  kullanılır; sondaki eğik çizgiler kırpılır. Arayüz de aynı kuralı uygular.
- `TRASH_RETENTION_DAYS` — çöp kutusu oturumlarının saklama süresi, gün
  (varsayılan 30; 1–3650).
- `TRASH_MAX_BYTES` — çöp kutusunun azami toplam boyutu, bayt (varsayılan
  0 = sınırsız); aşılınca en eski oturumlar otomatik budanır.
- `TRASH_MAX_SESSIONS` — çöp kutusunun azami oturum sayısı (varsayılan
  0 = sınırsız; 0–100000).
- `KORUNAN` — taramadan hariç tutulacak yollar (boşluk/virgülle ayrılmış);
  ev dizinine göreli ya da mutlak yol olabilir (`~` desteklenir).
- `HARIC` (takma ad: `EXCLUDE`) — `dup`/`big` taramalarından hariç tutulacak
  yol/kalıp (boşluk/virgülle ayrılmış); ev dizinine göreli ya da mutlak yol
  olabilir (`~` desteklenir). `/` içeren tokenlar yol kalıbı (`-path`),
  içermeyenler dosya adı (`-name`) olarak uygulanır (ör. `HARIC="*.log,/tmp"`).
- `ENVANTER_MIN_BYTES` — `--envanter` takip eşiği (varsayılan 1048576).
- `ENVANTER_LIMIT` — `--envanter` üst liste satır sayısı (varsayılan 20; 1–10000).
- `ENVANTER_HISTORY` — `--envanter` arşivinde saklanacak geçmiş görüntü sayısı (varsayılan 30; 0–365).
- `ENVANTER_ALERT_BYTES` — `--envanter` büyüme uyarı eşiği (varsayılan 0 = kapalı; örn. 1073741824 = 1 GiB).
- `ENVANTER_BILDIRIM` — büyüme uyarısında masaüstü bildirimi (varsayılan 1; 0 = kapalı).
- `DUP_HASH` — duplicate tespitinde içerik hash'i stratejisi: `sample`
  (varsayılan; dosyanın başından ve sonundan 64 KiB) ya da `full` (tüm dosyanın
  SHA-256). `full` daha yavaştır ama daha kesindir.

`SAMPLE_BYTES` sabittir (65536).

Ayarlar çalışma başlamadan doğrulanır: tam sayı olmayan ya da aralık dışı bir
değer (ör. `MIN_FILE_BYTES=abc`, `BIG_LIST_LIMIT=0`) açık hata verip betiği
durdurur. `MIN_FILE_BYTES` ve `LOG_MAX_BYTES` negatif olamaz (en çok 15 hane);
`BIG_LIST_LIMIT` 1–100000, `SCAN_DEPTH` 0–64, `SCAN_TIMEOUT` 1–86400,
`SCAN_MAX_FILES` 1–100000000.

## Günlük

`$XDG_STATE_HOME/guvenli-temizlik/temizlik.log` (varsayılan
`~/.local/state/...`). 1 MiB'ı geçince tek yedek (`temizlik.log.1`) olarak
döndürülür. Seçenekler de günlüğe yazılır.

Durum dizinindeki başlıca kayıt dosyaları:

- `islem-gunlugu-adimlar.tsv` — adım günlüğü: `durum<TAB>adım<TAB>zaman<TAB>ayrıntı`;
  ayrıntı G-kodu biçimindedir (G1–G9; `--adim-gunlugu` çözer).
- `kararlar.tsv` — kullanıcı kararları (bkz. "Ayarlar").
- `denemeler.tsv` — plan deneme kayıtları: `zaman<TAB>beklenen<TAB>gerçekleşen<TAB>hüküm`
  (hüküm `tuttu`/`tutmadı`/`belirlenemiyor`).
- `klasor-izleri.tsv` — klasör izleri: `zaman<TAB>olay<TAB>yol<TAB>kaynak`
  (olaylar: `geri-alindi`, `silindi`, `haric`, `haric-kaldir`).
- `devam.nokta` — kesintiden devam noktası (bkz. "Kesintiden devam").

## Yapılandırma

İsteğe bağlı: `${XDG_CONFIG_HOME:-$HOME/.config}/guvenli-temizlik.conf`
anahtar=değer satırları (MIN_FILE_BYTES, BIG_LIST_LIMIT, LOG_MAX_BYTES, DURUM_MAX_BYTES, DURUM_MAX_AGE_DAYS,
SCAN_DEPTH, SCAN_TIMEOUT, SCAN_MAX_FILES, ENVANTER_MIN_BYTES, ENVANTER_LIMIT, ENVANTER_HISTORY, ENVANTER_ALERT_BYTES, ENVANTER_BILDIRIM, ENVANTER_ARTIMLI, KESIF_ALERT_BYTES, KESIF_ALERT_PCT, KESIF_EXTRA_MIN_BYTES, KESIF_EXTRA_LIMIT, KESIF_EXTRA_TIMEOUT, KESIF_SPOT_TIMEOUT, ATLA, TRASH_DIR, TRASH_RETENTION_DAYS, TRASH_MAX_BYTES, TRASH_MAX_SESSIONS, KORUNAN,
HARIC/EXCLUDE, DUP_HASH, DOCKER_KORU_IMAJLAR). Öncelik: CLI > ortam değişkeni > yapılandırma > varsayılan.
Anahtarların varsayılanları, aralıkları, birimleri ve hangi yüzeylerde
(man, `--dogrula`, `--ayarlar`, README, arayüz) göründükleri
`config-schema.tsv` dosyasında tek kaynaktan tanımlanır; senkron testleri
bu şemaya göre sapmayı yakalar.
`HARIC` ve `EXCLUDE` yapılandırma anahtarları eşdeğerdir (ikisi de `HARIC`
değişkenine yazılır). `DUP_HASH` yalnızca `sample` ya da `full` değerini alır.
`ATLA` virgül ya da boşlukla ayrılmış adım adlarıdır (`apt`, `dup`, `big`, …);
`--atla` ile birleşir; `--ayarlar` ekranı bu listeye ekleme, adım çıkarma ve
sıfırlama yapabilir.

## Kök alanlar

Kullanıcının doğrudan ölçemediği kök alanlar için yaklaşım:

- **Envanter** yalnızca ev dizinini izler (ölçüm/silme ayrımı: korunan yollar
  da ölçülür ama silme adayı olmaz). Ev dışı yollar plana giremez; güvenli
  silme yardımcısı bunu reddeder.
- **Keşif** bilinen kök noktaları (`/var/lib/docker`, günlükler, apt
  önbellekleri, `/var/tmp`, `/var/log` vb.) listeler. Ölçüm önce kullanıcı
  yetkisiyle yapılır (`du`, `journalctl --disk-usage`, docker API'si); izin
  hatası olursa ve yol ev dışıysa, parolasız sudo (`sudo -n`) varsa aynı
  ölçüm bir kez sudo ile yinelenir. Parola sorulmaz; sudo yoksa satır
  "yetki yok" kalır ve boyut uydurulmaz. Ev altı yollar sudo ile ölçülmez.
- **Temizlik** kök alanlarda yalnızca ilgili adımla olur: `apt`, `journal`,
  `tmpfiles` sudo ister; docker kendi daemon API'siyle ölçülür ve silinir.
  Zamanlanmış haftalık temizlikte parolasız sudo yoksa bu adımlar başarısız
  yazılıp diğerleri sürer.
- Bölüm toplamı kök alanları da kapsar: envanter raporundaki dosya sistemi
  mutabakatı (`statvfs`), izlenen ev alanı ile sistem toplamı arasındaki
  farkı görünür kılar.

## Eşzamanlı Çalışma

Aynı kullanıcı için aynı anda yalnızca bir süreç çalışır (flock). İkincisi açık
mesajla çıkar.

## Kaldırma (ayak izi bırakmadan)

`install.sh --kaldır` yalnız binary/birim/başlatıcıyı söker. Tam kaldırma yolu
`scripts/kaldir.sh` katmanlıdır ve çöp kutusunu koruma ilkesiyle gelir:

```bash
scripts/kaldir.sh --rapor             # hiçbir şey silmeden envanteri çıkar
scripts/kaldir.sh                     # yazılım katmanı (onaylı)
scripts/kaldir.sh --evet --durum      # + durum/config silinir (ÇÖP KORUNUR)
scripts/kaldir.sh --evet --durum --cop  # çöp kutusu içeriği de silinir
```

- Kapsam: systemd kullanıcı timer'ları (disable --now) ve birim dosyaları,
  `~/.local/bin` binaryleri, masaüstü başlatıcısı, **sudoers parçası**
  (`sudoers-kur.sh kaldir` ile; yedek `/var/backups`'ta kalır), alganırsa
  dpkg paketi (`apt remove`), `--durum` ile XDG durum dizinleri/config/devam
  noktası.
- **Çöp kutusu kullanıcı verisidir:** `--cop` verilmeden tek baytı silinmez;
  etkileşimli modda ayrıca son uyarıyla sorulur. `--cop` verildiğinde son
  onaydan sonra durum dizininin tamamı sökülür.
- Sonda **iz denetimi** koşar: kalan birim/binary/sudoers/paket varsa
  `KALINTI` satırları basar ve çıkış 1 olur; temizse "İZ BIRAKMADAN
  KALDIRILDI" (durum korunduysa ayrıca belirtilir).
- `.deb` kurulumunda betik `/usr/share/doc/guvenli-temizlik/kaldir.sh`
  altındadır; dpkg dosyaları için `sudo apt remove guvenli-temizlik` ile
  birlikte koşulabilir (kaldir.sh paketi algılayıp kendisi de dener).

## Arayüz (Wails)

Arayüz Go + Wails ile derlenir; kalıcı kurulum betiklerin yanına, `~/.local/bin`
altına yapılır:

```bash
export PATH="$HOME/go/bin:$PATH"
(cd guvenli-temizlik-ui && wails build -tags webkit2_41)
cp guvenli-temizlik-ui/build/bin/guvenli-temizlik-ui ~/.local/bin/
```

Etiket gereklidir: Debian trixie'de yalnızca `webkit2gtk-4.1` vardır.
Arayüz varsayılan Türkçe açılır; üst bardaki seçiciyle İngilizce'ye ya da
Almanca'ya geçilebilir (betik/CLI Türkçe kalır, plan biçimi değişmez).
Başlatıcı kaydı `~/.local/share/applications/guvenli-temizlik.desktop`;
kurulumda `guvenli-temizlik`, `guvenli-temizlik-envanter.py`,
`guvenli-temizlik-safe-delete.py` ve `guvenli-temizlik-ui` birlikte durur.

Arayüz tek pencerede sekmelidir: **Temizlik** (adımlar, kategoriler, plan),
**Envanter**, **Tarama** (keşif sonuçları ve harici uygulamalar) ve
**Sistem** bölümleri üst barın altındaki sekme çubuğundan geçilir. Alt
eylem çubuğu aktif sekmeye göre yalnız ilgili eylemleri gösterir
(Temizlik'te plan/uygulama, Envanter'de ölçüm, Tarama'da sistem tarama;
Sistem sekmesinde çubuk gizlidir). Sistem sekmesi çalışan sistemin
profilini (OS, çekirdek, CPU, RAM, diskler) anlık ölçümle gösterir;
zamanlanmış görevler kartı
dört systemd kullanıcı zamanlayıcısının (çöp kutusu, envanter, haftalık
temizlik, keşif) kurulu/etkin durumunu, son çalışma sonucunu ve zamanını,
sonraki tetiklemeyi gösterir — başarısız görevde son günlük satırlarıyla
birlikte. Kart salt okunur bilgi verir, birimleri değiştirmez.
Envanter sekmesi, betiğin sakladığı
son ölçümün özetini (`envanter.tsv`) tarama yapmadan hatırlatır ve varsa
önceki arşiv kaydına göre değişimi de gösterir; yeni ölçüm
bu özeti günceller. Sonuç kartlarının ilgili bölümleri kart içinde alt
sekmelidir (**Özet**, **Büyüyenler**, **Dosyalar**, **Klasörler**).
Klasörler sekmesi ev altındaki İndirilenler, Belgeler gibi klasörleri
salt okunur listeler (XDG kısayolları, kırılım yolu, süzme, sıralama);
envanter dizin satırlarındaki “İçeriği gör” aynı gezgini açar. Tanınan
kullanıcı klasörleri envanter boyut limitine takılsa bile özet raporunda
görünür kalır. Çıktı günlüğü de sekmelidir: her işlemin çıktısı kendi
sekmesinde saklanır. Plan kartında bir yol arama kutusu gösterilen aday
satırlarını süzer (alt sekmeleri de etkiler; sonuç sayısı canlı bölgeyle
duyurulur) — onay penceresindeki adım filtrelerinden bağımsız, yalnızca
görünümü değiştirir.

İlk açılışta Temizlik sekmesinin üstünde üç adımlık akışı özetleyen
bir **Başlarken** kartı belirir (Plan Oluştur → planı gözden geçirme →
Uygula; bu aşamada hiçbir şey silinmez. Uygula'da her yol yeniden
doğrulanır; yeniden indirilebilir öğeler kalıcı silinir, kullanıcı
dosyaları (dup/big) yalnızca çöp kutusu açıkken karantinaya alınır ve
geri yüklenebilir). **Anladım** ile kapatılınca localStorage'a
yazılabildiği sürece işareti sayesinde bir daha gösterilmez; üstbardaki
**Başlarken kartını göster** düğmesi kartı her zaman yeniden açar.
Arayüz ayrıca son açık sekmeyi ve işaretli temizlik adımlarını hatırlar
(`gt-ui-tab` / `gt-ui-steps`); bozuk ya da bilinmeyen kayıtlar sessizce
varsayılana (Temizlik sekmesi, etkin adımların tamamı) döner.
Klavye kısayolları: üstbardaki düğme ya da `?` tuşu kısayol yardımını
açar; `1`–`4` ana sekmeler arasında geçiş yapar (yazı alanlarındayken ve
onay penceresi açıkken etkisizdir). Yeni plan oluştuğunda odak plan
kartının başlığına taşınır; açılışta geri yüklenen planda odak çalınmaz.
Uygulama bitince beliren **temizlik raporu** kartından bu koşunun düz
metin raporu (plan beklentisi, adım dökümü, hariç tutulan yollar, makbuz
satırları) indirilebilir ya da panoya kopyalanabilir.

Temizlik sekmesinde iki kalıcı kayıt kartı durur: **deneme geçmişi**
(`denemeler.tsv` kayıtlarından son 10 hüküm; beklenen/gerçekleşen yan yana,
ölçülemeyen hüküm "belirlenemiyor" görünür) ve **karar alanı daralması**
(adım başına katman durumu ve kanal dökümü; ATLA üyeliği ile adım
günlüğünden türetilir). Adım kartları ayrıca son koşum çipini (durum +
G-kodu ayrıntısı çevrilerek), kayıtlı gerekçe kodunu, kapalı adımda
koşul-değişti ipucunu ve geçerliyse **kilitlenme hükmü** satırını gösterir:
hüküm ancak üç koşul (içerik tutarsızlığı, kapatan işlev kaydı, yeni bilgi
karşısında süreklilik) kayıtlardan birlikte okunursa kurulur, eksikse
"belirlenemiyor" ve eksik koşullar adlandırılır. Arayüzden adım kapatma,
gerekçe seçimiyle birlikte karara işlenir. Plan uygulama öncesi alınan
durum anlık görüntüsü arayüzden geri yüklenebilir.

**Ekran okuyucu duyuruları:** Asenkron sonuçlar (plan hazır/geri yüklendi,
uygulama bitti/kaldı, envanter, sağlık özeti, hatalar) görsel durum hapının
yanında gizli canlı bölgelerle sözlü bildirilir: normal sonuçlar `polite`,
hata ve meşgul durumları `assertive` (acele) kanaldan. Durum hapının kendisi
canlı bölge değildir (içinde “Yeniden dene” düğmesi taşır).

**Erişilebilirlik (AT-SPI kanıtı):** Arayüzün klavye akışı ve odak
sırası gerçek bir masaüstü oturumunda (`DISPLAY` + AT-SPI bus)
ölçülür: `scripts/atispi-denetim.py` koşan uygulamanın erişilebilirlik
ağacını gezerek her odaklanabilir öğenin **erisilebilir adını** (AT-SPI
`get_name`) ve odak sırasını raporlar. `scripts/atspi-test.sh` bunu
otomatik denetime bağlar: her odaklanabilir öğe isimli olmalı
(WebKit'in kendi `scroll pane` kabı hariç), sekmeler ana komutlardan
önce gelmeli. Grafik oturum yoksa SKIP sayılır (CI emülasyonu AT-SPI
sağlamaz).

Buna ek olarak CI'da DOM denetimi koşar (`src/a11y-audit.test.mjs`):
gerçek açılış sonrası her etkileşimli öğenin erişilebilir adı, tek
`main` landmarkı ve skip-link, sekme deseninin tabpanel bağlantısı ve
roving tabindex'i, başlık sırası ve tema renk kontrastı (AA) doğrulanır.
Koyu temada soluk metin rengi `#94a3b8` tabanlı değişkenlerden gelir;
açık temada da aynı kontrast eşiği geçerlidir. Yüzey renkleri (kartlar,
sekme hapları, ikincil düğme, girdiler) de tema değişkenlerindedir: açık
temada koyu "ada" bileşen kalmaz ve denetim bunu sabitler.

## Testler

CI'daki adımların tamamını yerelde tek komutla koşmak için:

```bash
./scripts/check.sh          # --ui: Wails derlemesini de ekler
```

```bash
bash -n guvenli-temizlik.sh guvenli-temizlik-test.sh guvenli-temizlik-docker-test.sh
bash ./guvenli-temizlik-test.sh
bash ./guvenli-temizlik-docker-test.sh
bash scripts/kaldir-test.sh
bash scripts/atspi-test.sh        # AT-SPI odak denetimi (grafik oturumda)
(cd guvenli-temizlik-ui && go test ./...)
(cd guvenli-temizlik-ui/frontend && npm test)
python3 tests/test_envanter.py
python3 tests/test_category_and_safety.py
python3 tests/fuzz_safe_delete.py 2000   # deterministik tohum (GT_FUZZ_SEED)
```

Plan ayrıştırıcı fuzz'ı kabuk paketinin içindedir (deterministik tohum;
`GT_FUZZ_SEED`/`GT_FUZZ_N` ile genişletilir) ve Go `FuzzReadPlan` tohumları
`go test` koşusunda birim test olarak çalışır.

`guvenli-temizlik-test.sh` önce üç betiği `shellcheck -S warning` ile denetler:
shellcheck hata ya da uyarı bildirirse test başarısız olur; shellcheck kurulu
değilse denetim `SKIP` satırıyla atlandığını bildirir ve testin geri kalanı
çalışır.

`GUVENLI_TEMIZLIK_SHELLCHECK_ZORUNLU=1` ise shellcheck yokluğu da başarısız sayılır; CI bu değişkenle çalışır ve ana betiği de zorunlu denetler.

Testler için de Python 3, GNU/Linux araçları ve util-linux `script` gerekir.
Test betikleri gerçek `$HOME`'a dokunmaz; geçici HOME ve stub PATH kullanır.
Gerçek mod testleri bir PTY (`script`) içinde çalıştırılır. `unshare` varsa
root-koruması testi de denenir; kullanıcı ad alanları kullanılamıyorsa bu test
atlanır.

## Sürüm indirme (Release)

`v*` etiketi itildiğinde `.github/workflows/release.yml` hazır arayüz
ikilisini derleyip GitHub Release yayımlar:

- `Guvenli_Temizlik-X.Y.Z-x86_64.AppImage` ve
  `Guvenli_Temizlik-X.Y.Z-aarch64.AppImage` — masaüstü için tek dosyalık
  paket: arayüz, `guvenli-temizlik.sh` ve Python yardımcıları birlikte
  gelir. İndirip `chmod +x` sonrası doğrudan çalıştırın; ayrıca betik
  aramaya gerek yoktur. x86_64 imajı x86-64 baseline CPU'larda çalışacak
  şekilde denetlenir.
  **Sınırlar:** AppImage tek dosyalıktır; systemd kullanıcı zamanlayıcıları,
  sudoers profilleri ve man sayfası içermez. Zamanlanmış görevler ve
  parolasız/otorize sistem adımları için `.deb` veya RPM paketini kurun;
  aksi hâlde zamanlayıcı kartı "kurulu değil" gösterir ve sudo isteyen
  adımlar yönetici parolası sorar.
- `guvenli-temizlik-ui-vX.Y.Z-linux-amd64` ve
  `guvenli-temizlik-ui-vX.Y.Z-linux-arm64` — yalnızca derlenmiş **ham
  arayüz ikilileri** (her biri 25 sn duman testinden geçmiş). Tek başına
  çalıştırılmaz: yanında veya üst dizininde `guvenli-temizlik.sh` arar;
  eksikse "guvenli-temizlik.sh bulunamadı" hatası verir. Masaüstü kullanımı
  için AppImage'ı seçin; bu ikililer paketler ve kaynak arşivindeki
  `guvenli-temizlik-ui/build/bin/guvenli-temizlik-ui` yolu ya da
  `GUVENLI_TEMIZLIK_UI_BIN` ortam değişkeni içindir.
- `guvenli-temizlik_X.Y.Z_amd64.deb` ve `guvenli-temizlik_X.Y.Z_arm64.deb`
  — Debian paketi: betik + yardımcılar `/usr/lib/guvenli-temizlik` altında,
  `guvenli-temizlik` ve `guvenli-temizlik-ui` komutları `/usr/bin` altında,
  systemd kullanıcı birimleri, başlatıcı kaydı, `man guvenli-temizlik` sayfası
  ve belge olarak sudoers örneği dahil
  (`sudo apt install ./guvenli-temizlik_X.Y.Z_amd64.deb`). Sudoers örneği
  `/etc/sudoers.d` altına kurulmaz; etkinleştirmek bilinçli bir yönetici
  adımıdır. Zamanlayıcılar ayrıca `--zamanlayicilar` ile etkinleştirilir.
  arm64 ikilisinin kitaplık bağımlılıkları (WebKitGTK 4.1, GTK 3, Soup 3)
  Debian bookworm/trixie arm64 depolarında doğrulandı; cihaz üzerinde
  açılış duman testi fiziksel Raspberry Pi gerektirir. Gerçek donanımda
  tek komutla çalıştırılabilir duman kiti pakete dâhildir:
  `bash /usr/share/doc/guvenli-temizlik/gercek-duman.sh` — gerçek systemd
  kullanıcı oturumu/timer'lar, XDG, sudoers NEGATIVE en az-yetki denetimi
  (dar kuralda `apt-get purge` parolasız reddedilmeli) ve masaüstü
  DISPLAY'sinde arayüz açılışını sınar; raporu
  `~/guvenli-temizlik-gercek-duman-raporu.txt` dosyasına yazar. Hiçbir
  kullanıcı dosyası silmez; kurduğu test sudoers kuralını sonunda geri alır.
- `guvenli-temizlik-vX.Y.Z-1.fc42.x86_64.rpm` ve
  `guvenli-temizlik-vX.Y.Z-1.fc42.aarch64.rpm` — Fedora RPM paketi: aynı
  kurulum düzeni (betikler `/usr/lib/guvenli-temizlik`, komutlar `/usr/bin`,
  systemd kullanıcı birimleri, masaüstü başlatıcısı, man sayfası ve belge
  olarak sudoers/kaldırma/duman betikleri). Fedora konteynerinde kaynaktan
  derlenir ve kur/kaldır turundan geçirilir
  (`sudo dnf install ./guvenli-temizlik-vX.Y.Z-1.fc42.x86_64.rpm`). Dizine
  özgü `apt` adımı bu pakette haftalık birimden çıkarılır.
- `guvenli-temizlik-vX.Y.Z-src.tar.gz` — `git archive` ile üretilmiş temiz
  kaynak arşivi (`tar xzf ... && ./install.sh` ile kurulur).
- `guvenli-temizlik-vX.Y.Z.sbom.spdx.json` — SPDX SBOM belgesi (dosya
  özetleri + Go/npm bağımlılık envanteri); `SHA256SUMS` içindedir.
- `SHA256SUMS` — varlıkların SHA-256 özetleri (`sha256sum -c SHA256SUMS`).
- `SHA256SUMS.pub` / `SHA256SUMS.sig` — özet dosyasının Ed25519 imzası.
  İmza, betiğe gömülü **kalıcı** açık anahtarla doğrulanır
  (`release-signing.pub` dosyası da Release'e eklenir; gizli anahtar
  repoda tutulmaz, yalnızca dağıtım secret'ındadır — kurulum:
  `scripts/release-imza-kur.sh`). Secret tanımlı değilse Release işi
  uçucu anahtara düşer ve adımda UYARI basılır. Doğrulama:

  ```bash
  guvenli-temizlik --imza-dogrula SHA256SUMS   # imza + özetler (aynı dizinde)
  # ya da elle:
  openssl pkeyutl -verify -pubin -inkey release-signing.pub -rawin \
    -in SHA256SUMS -sigfile SHA256SUMS.sig
  ```

  Tüm sürümün indirilip doğrulanması için: `scripts/verify-release.sh vX.Y.Z`
  (imza, SHA-256 özetleri, AppImage ISA notu ve AppImage içindeki betik yolu).

- Güncelleme: `guvenli-temizlik --guncelle` en yeni sürümü indirir, imza ve
  özeti doğrulamadan hiçbir şeyi değiştirmez; yerel kurulumda betik ve
  yardımcılar atomik güncellenir (eskisi durum dizinine yedeklenir),
  sistem paketinde apt/dnf kullanılır. `--guncelle-kontrol` yalnızca
  yeni sürüm var mı diye bakar.

Diğer dağıtımlar için paket tanımları repodadır (`packaging/README.md`):
Arch için AUR `PKGBUILD`, Ubuntu için Launchpad PPA kaynak paketi
şablonları. AUR yayını sürdürücünün AUR hesabını/SSH anahtarını, PPA
imzası ve yüklemesi Launchpad/OpenPGP kimliğini gerektirir; yerelde
`scripts/build-rpm.sh` ve `scripts/build-ppa-source.sh` ile deneme
derlemesi yapılabilir.

Yeni sürüm kesmek için: `git tag vX.Y.Z && git push origin vX.Y.Z`.

## Lisans

Proje **AGPL-3.0-or-later** ile lisanslanır; tam metin kökteki `LICENSE`
dosyasındadır. Arayüzdeki Nunito yazı tipi ayrıca OFL-1.1 altındadır
(bkz. `guvenli-temizlik-ui/frontend/src/assets/fonts/OFL.txt`). Paket
tanımları (Fedora spec, AUR PKGBUILD, PPA `copyright`) bu lisansı beyan
eder; SPDX SBOM (`scripts/sbom.py`) dosya düzeyinde aynı ayrımı taşır.