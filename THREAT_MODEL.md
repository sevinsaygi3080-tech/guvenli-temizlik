# Tehdit modeli

Bu araç iki riskli yüzeyi vardır: **kalıcı silme** (geri dönüşü yok) ve
**parolasız sudo kuralı** (dar kapsamlı). Bu belge, güven sınırlarının,
korunan varsayımların ve bilinen sınırların beyanıdır.

## Güven sınırları

| Yüzey | Kim güvenir | Nasıl korunur |
|---|---|---|
| **HOME ve XDG kökleri** | Kullanıcı | HOME kapısı: mutlak yol, `/` reddi, var olmayanın reddi. XDG göresi yok sayılır (XDG spec). Kökeni ne olursa olsun `"$HOME"/*` önek kontrolü betik SDL altında. |
| **Kalıcı plan dosyası** | Kullanıcı/aarayüz | `# home:` başlığı yazımı ve apply'daki uyum kontrolü; HOME uyuşmazlığında uyarı. Plan yaşam döngüsü başlığı (`durum`, koşu sayıları) koşudan koparsa kesinti kanıtı bırakır. |
| **İşlem günlüğü** (journal) | Kullanıcı | Append-only TSV; `secildi → basladi → bitti/atlandi/hata`, son satır yol durumunu belirler. Yarım günlük kesinti kanıtıdır. |
| **Silme makbuzu** | Kullanıcı | Öniz toplam + sonrası `stat`/varlık kontrolü; `FAILED_COUNT` → çıkış 1. Tek blok stdout + günlük. |
| **Çöp kutusu** | Kullanıcı | Kalıcı silme yerine karantina; ayrı `trash_empty_all` boşaltma kanalı. |
| **sudoers kuralı** | Sistem | Dar varsayılan: `true`, `du`, `apt clean/autoclean`, `journalctl --vacuum-time=14d`, `systemd-tmpfiles --clean`. Geniş (purge/snap) yalnız bilinçli opt-in (`scripts/sudoers-kur.sh kur apt-snap-kaldirma`, visudo doğrulamalı, yedekli/geri alınabilir). |
| **Durum dosyaları** | Kullanıcı | Bütçe üst sınırı + atomik budama (tmp+mv); güncel envanter/keşif/plan korunur. |

## Varsayımlar (TOOL varsayımı)

### 1. Tek kullanıcı, tek oturum
- Betik `runMu`/flock ile tek süreç çalışır; ikinci süreç pid'li meşgul mesajı verir.
- Zamanlayıcılar kullanıcı systemd servisleri; çok kullanıcılı sistemde her kullanıcı kendi örneğini kurar.

### 2. Aday yollar HOME altı
- Big/dup yolları `"$HOME"/*` altında olmalı; `..` kırpma ve kök dışı yol reddi var.
- `trash_root_or_exit` çöp kökünü HOME/XDG özel alt dizinine zorlar.

### 3. Silme güveni kullanıcı seçimine bağlı
- Silme kararı kullanıcıda; risk sinyalleri (yol sınıfı/yaş/atime/kopya/paket izi/yeniden indirilebilir) yalnızca nötr bağlam sunar.
- Onay ekranı + plan/apply ayrımı olmadan silme yok.

### 4. Komut tabanlı adımlar doğru boyut ölçer
- apt/npm/pip/docker adımları önce-sonra ölçümüyle aynı raporu paylaşır.
- Başarısız ölçüm "0" sayılmaz; ölçülemezse uyarı çıkar (keşif `du` ile ölçümlenir).

### 5. sudo kurulumu kullanıcı bilinçli
- Varsayılan dar kural; geniş kural opt-in.
- Kullanıcı `apt-cache` profiler'ı kurmazsa haftalık temizlik çalışmaz (sudo yoksa üçü başarısız yazılır, diğerleri sürer).

## Bilinen sınırlar ve kabul edilen riskler

- **Yanlış pozitifler:** Big/dup taraması yanlış eşleştirerse kullanıcı
  onayı yine de gerekir; sinyaller yanlış silme riskini azaltır ama
  ortadan kaldırmaz.
- **Dosya sistemi yarış koşulları:** Silme öncesi yol değişirse (symlink
  yarışı) sonrası doğrulama bunu yakalar; kilit dosyası flock ile korunur.
- **Sanal makine konteyner karmaşası:** Container içinde `systemd-detect-virt`
  ve sudo durumunda kilit/kapsam yanlış algılanabilir; kit bunu raporda
  belirtir ( gerçek donanım duman kiti).
- **Kullanıcı hatası:** Onay vermeden silme yok ama onayı yanlış verince
  araç bunu engelleyemez.
- **Yedek yok:** Araç kendi yedeğini almaz; plan/apply ve işlem günlüğü
  denetim içindir. Çöp kutusu asla otomatik silmez.

## Tasarım kararları (güven)

- **Çöp kutusu mu, gerçek silme mi?** Kullanıcı dosyası silmelerinde
  `--cop-kutusu` açıksa karantina; kapalıysa kalıcı silme (önbellek geri
  indirilebilir olduğu için varsayılan). 3 kipli semantik matrisi
  (gerçek silme / geçici karantina / asla dokunma) tek kaynakta kilitlidir.
- **Sudoers:** Varsayılan dar; geniş kural opt-in. `SETENV` yalnız geniş
  profilde (bulk/noninteractive gereksinimi).
- **Gizli ada:** TMPDIR çevrimdışı ve testler geçici HOME kullanır; gerçek
  `$HOME` dokunulmaz.

## İlgili belgeler

- `SECURITY.md` — bildirim kanalı ve süreç.
- README "Kaldırma" — tam kaldırma yolu (sudoers dahil).
- `scripts/gercek-duman.sh` — gerçek donanımda sudoers NEGATIVE denetimi.
