# Fedora RPM tanımı.
#
# Sürüm build-rpm.sh tarafından --define ile verilir:
#   rpmbuild -bb --define "gt_version 1.0.92" guvenli-temizlik.spec
# Varsayılan yol kaynak ağacından ön yüzü derler (npm + Go). Hızlı paket
# denemelerinde önceden derlenmiş ikili verilebilir:
#   rpmbuild -bb --with prebuilt_ui --define gt_prebuilt_ui_path=...
# (build-rpm.sh, GT_RPM_UI_BIN ayarlıysa bu yolu otomatik açar.)
#
# Lisans: AGPL-3.0-or-later; tam metin depodaki LICENSE dosyasında.
# AUR/PPA karşılıklarıyla birlikte senkron tutulur.

%bcond_with prebuilt_ui
%{!?gt_version:%global gt_version 0.0.0}
# Go ikilisi için .debugsource alt paketi üretme (kaynak eşlemesi yok).
%global debug_package %{nil}

Name:           guvenli-temizlik
Version:        %{gt_version}
Release:        1%{?dist}
Summary:        Güvenli ve öngörülebilir Linux disk temizliği
License:        AGPL-3.0-or-later
URL:            https://github.com/sevinsaygi3080-tech/guvenli-temizlik
Source0:        %{name}-%{version}.tar.gz

BuildRequires:  bash
BuildRequires:  coreutils
BuildRequires:  findutils
BuildRequires:  gcc
BuildRequires:  glibc-devel
BuildRequires:  golang
BuildRequires:  nodejs
BuildRequires:  npm
BuildRequires:  pkgconfig(webkit2gtk-4.1)
BuildRequires:  pkgconfig(gtk+-3.0)
BuildRequires:  pkgconfig(libsoup-3.0)
BuildRequires:  pkgconfig(gdk-pixbuf-2.0)
BuildRequires:  systemd-rpm-macros
BuildRequires:  desktop-file-utils

Requires:       bash
Requires:       python3
Requires:       webkit2gtk4.1
Requires:       gtk3
Requires:       libsoup3

%description
Ev dizini ve sistem önbelleklerinde güvenli temizlik; silmeden önce
kuru çalışma/plan adımları, kalıcı envanter takibi ve zamanlanmış
systemd kullanıcı görevleriyle.

%prep
%setup -q -n %{name}-%{version}

%build
%if %{with prebuilt_ui}
install -m 0755 packaging/prebuilt/guvenli-temizlik-ui guvenli-temizlik-ui-bin
%else
pushd guvenli-temizlik-ui/frontend
npm ci --ignore-scripts
npm run build
popd
pushd guvenli-temizlik-ui
GOFLAGS=-trimpath -buildvcs=false wails build -tags webkit2_41
mv build/bin/guvenli-temizlik-ui ../guvenli-temizlik-ui-bin
popd
%endif

%install
install -dm 0755 %{buildroot}%{_prefix}/lib/%{name}
install -dm 0755 %{buildroot}%{_bindir}
install -dm 0755 %{buildroot}%{_prefix}/lib/systemd/user
install -dm 0755 %{buildroot}%{_datadir}/applications
install -dm 0755 %{buildroot}%{_datadir}/man/man1
install -dm 0755 %{buildroot}%{_datadir}/doc/%{name}/sudoers-profiles
install -dm 0755 %{buildroot}%{_datadir}/pixmaps
install -dm 0755 %{buildroot}%{_datadir}/icons/hicolor/1024x1024/apps
install -dm 0755 %{buildroot}%{_datadir}/bash-completion/completions
install -dm 0755 %{buildroot}%{_datadir}/zsh/vendor-completions

install -m 0755 guvenli-temizlik.sh %{buildroot}%{_prefix}/lib/%{name}/guvenli-temizlik.sh
install -m 0755 install.sh %{buildroot}%{_prefix}/lib/%{name}/install.sh
install -m 0644 guvenli-temizlik-safe-delete.py %{buildroot}%{_prefix}/lib/%{name}/
install -m 0644 guvenli-temizlik-envanter.py %{buildroot}%{_prefix}/lib/%{name}/
install -m 0755 guvenli-temizlik-ui-bin %{buildroot}%{_prefix}/lib/%{name}/guvenli-temizlik-ui

install -m 0644 completions/guvenli-temizlik.bash \
    %{buildroot}%{_datadir}/bash-completion/completions/%{name}
install -m 0644 completions/_guvenli-temizlik \
    %{buildroot}%{_datadir}/zsh/vendor-completions/
install -m 0644 README.en.md %{buildroot}%{_docdir}/%{name}/

ln -s ../lib/%{name}/guvenli-temizlik.sh %{buildroot}%{_bindir}/%{name}
ln -s ../lib/%{name}/guvenli-temizlik-ui %{buildroot}%{_bindir}/%{name}-ui

install -m 0644 systemd/guvenli-temizlik-*.service systemd/guvenli-temizlik-*.timer \
    %{buildroot}%{_prefix}/lib/systemd/user/
# Birimler kaynak ağacında %h/.local/bin yolunu kullanır; paket düzeni
# /usr/bin altındadır.
sed -i 's|%h/.local/bin/guvenli-temizlik|%{_bindir}/guvenli-temizlik|g' \
    %{buildroot}%{_prefix}/lib/systemd/user/*.service
# Fedora'da apt adımı yok; haftalık birim apt'yi listeden çıkarır (diğer
# adımlar journal/tmpfiles/pip/pycache aynen sürer).
sed -i 's/--sadece apt,journal/--sadece journal/' \
    %{buildroot}%{_prefix}/lib/systemd/user/guvenli-temizlik-haftalik-temizlik.service

install -m 0644 packaging/guvenli-temizlik.desktop %{buildroot}%{_datadir}/applications/
install -m 0644 guvenli-temizlik-ui/build/appicon.png %{buildroot}%{_datadir}/pixmaps/%{name}.png
install -m 0644 guvenli-temizlik-ui/build/appicon.png \
    %{buildroot}%{_datadir}/icons/hicolor/1024x1024/apps/%{name}.png

install -m 0644 README.md SECURITY.md THREAT_MODEL.md LICENSE release-signing.pub %{buildroot}%{_docdir}/%{name}/
install -m 0644 systemd/guvenli-temizlik.sudoers %{buildroot}%{_docdir}/%{name}/
install -m 0644 systemd/sudoers-profiles/*.sudoers %{buildroot}%{_docdir}/%{name}/sudoers-profiles/
install -m 0755 scripts/sudoers-kur.sh %{buildroot}%{_docdir}/%{name}/sudoers-kur.sh
install -m 0755 scripts/gercek-duman.sh %{buildroot}%{_docdir}/%{name}/gercek-duman.sh
install -m 0755 scripts/kaldir.sh %{buildroot}%{_docdir}/%{name}/kaldir.sh
install -m 0644 man/guvenli-temizlik.1 %{buildroot}%{_mandir}/man1/

%if %{with prebuilt_ui}
# (prebuilt ikili zaten yukarıda kuruldu)
%endif
desktop-file-validate %{buildroot}%{_datadir}/applications/guvenli-temizlik.desktop

%files
%{_prefix}/lib/%{name}/
%{_bindir}/%{name}
%{_bindir}/%{name}-ui
%{_prefix}/lib/systemd/user/guvenli-temizlik-*.service
%{_prefix}/lib/systemd/user/guvenli-temizlik-*.timer
%{_datadir}/applications/guvenli-temizlik.desktop
%{_datadir}/pixmaps/%{name}.png
%{_datadir}/icons/hicolor/1024x1024/apps/%{name}.png
%{_mandir}/man1/guvenli-temizlik.1*
%{_datadir}/bash-completion/completions/%{name}
%{_datadir}/zsh/vendor-completions/_%{name}
%{_docdir}/%{name}/guvenli-temizlik.sudoers
%{_docdir}/%{name}/sudoers-profiles/
%{_docdir}/%{name}/sudoers-kur.sh
%{_docdir}/%{name}/gercek-duman.sh
%{_docdir}/%{name}/kaldir.sh
%doc README.md README.en.md
%doc SECURITY.md
%doc THREAT_MODEL.md
%doc LICENSE
%doc release-signing.pub

%changelog
* Sat Jan 2 2027 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.92-1
- Deneme gecmisi GUI karti: denemeler.tsv kayitlarindan son 10 hukum (beklenen/gerceklesen, olculemedi bicimi)
- Islem gunlugu ayrinti kodlari (M9, I1-I15): betik --islem-gunlugu ve GUI ayni cozumu gosterir
- Karar alani daralmasi gostergesi (M10): katman durumu (kapali/uygulanamadi/bilinmiyor/acik) ve olay akisi
- Kilitlenme hukmu: uc kosul kayitlardan birlikte okunursa kilitlenme, eksikse belirlenemiyor + eksik kosul adlari
- Plan ayristirici fuzz duzeltmesi: govdeye gizlenmis sahte ozet satiri sayaci sisiremez
- Kabuk adim gunlugu goruntuleyicisi (--adim-gunlugu, G1-G9 cozumu)
- Erisilebilirlik: main landmarki, skip-link, eksiksiz sekme deseni, tema kontrast kilidi ve CI DOM denetimi
- Ilk-acilis Baslarken karti (Plan Olustur -> gozden gecirme -> Uygula ozeti)
* Sat Jan 2 2027 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.91-1
- Deneme kaydi (21.3): --apply beklenen ve gerceklesen kazanci denemeler.tsv'de yan yana tutar; makbuzda gosterilir
- Karsi ornek tetikleyicisi: kalici kapali adimda kosullar degisti ise yeniden-inceleme ipucu (son taramada olculen potansiyel)
- GUI'den adim acma/kapama karari da kararlar.tsv'ye yazilir
- Adim gunlugu ayrintilari G1-G6 gerekce kodlariyla denetlenebilir hucrelere tasindi (betik + yerellesik GUI etiketleri)
- Zamanlayici kesif taramasi noktalari GUI'de ait olduklari adima atfedilir
* Fri Jan 1 2027 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.90-1
- Yeni: geri alınan/silinen klasörler izlenir; geri alınan klasör silme önerilerinden hariç tutulabilir
- Yeni: kesinti sonrası önceki durum kartından tek tıkla geri yükleme
- Yeni: temizlik adımları arayüzden devre dışı bırakılabilir; eskiyen atlama kararı hatırlatılır
- Yeni: büyüme tahmininde belirsizlik kuşağı; ölçülemeyen kazanç ayrıca gösterilir
- İyileştirme: büyüyen klasörlerde büyüme hızı ve 30 günlük disk tahmini
* Fri Jan 1 2027 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.89-1
- Acilis yukleme hatalari durum etiketi ve cikti gunlugunde gorunur
- Tekrarlanabilir derleme kapisi: SOURCE_DATE_EPOCH ve repro-check
- Soguk acilis olcumu CI adimi (scripts/coldstart-check.sh)
* Thu Dec 31 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.88-1
- Arayuze Almanca (de) + tarayici dili algilama
* Thu Dec 31 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.87-1
- Adim kartlarinda son kosum ozeti
* Thu Dec 31 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.86-1
- Cekmece gunlugunde arama ve yalnizca hata/uyari sugeci (Turkce-duyarli eslesme, vurgulama)
* Thu Dec 31 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.85-1
- Tarayici kesif noktalari profil hassasiyetinde: yalnizca onbellek alt dizinleri olculur
* Thu Dec 31 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.84-1
- Zamanlanmis gorevleri arayuzden yonetme: kur, etkinlestir/devre disi birak, kaldir
* Thu Dec 31 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.83-1
- Tarayici onbellekleri adimi (Firefox/Chromium/Chrome/Brave/Edge/Vivaldi; parolalar cerezler etkilenmez) + cache adimi haftalik otomatik temizlikte
* Thu Dec 31 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.82-1
- Güvenli silinebilir öneriler genişledi: thumbnails/fontconfig/shader/Go-pip-uv önbellekleri, /tmp, çökme raporları, çekirdek dökümleri, eski günlükler, APT listeleri
* Thu Dec 31 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.81-1
- Akıllı farkındalık: güncelleme bildirimi, disk alanı uyarıları ve tek tık teknik rapor
* Thu Dec 31 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.80-1
- AUR/PPA hazırlık arşivleri Release varlığı oldu; hazırlık işi başarısızsa Release çekirdek varlıklarla yine de yayımlanır
- Kod sadeleştirme: ortak JSON rapor koşucusu, cancelSlot, arm-guard modülü; ölü v1 keşif geçmişi okuyucusu kaldırıldı
* Sat Dec 26 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.79-1
- Release iş akışı düzeltmesi: if içindeki secrets kullanımı kaldırıldı; AUR/PPA yayımlama kapıları kabuk içinde
- AUR/PPA hazırlık işleri artık etiket koşumunda sorunsuz çalışıyor; canlı yayımlama maintainer secretlarına bağlı
* Sat Dec 26 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.78-1
- İngilizce arayüz (i18n): varsayılan Türkçe, üst çubuktan English seçilebilir
- Sekmeli sadeleştirme: Sistem ana sekmesi, sekmeye duyarlı eylem çubuğu, tek kronolojik günlük akışı
- SLSA provenance attestation ve etiketle AUR/PPA hazırlığı
* Thu Dec 24 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.77-1
- Onay penceresinde seçili dizinler tek tek hariç tutulabiliyor; plan
  yeniden yazılırken hariç bırakılan rmdir kayıtları da kaldırılıyor.
* Thu Dec 24 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.76-1
- Bakım sadeleştirme: aynı klasör/kullanıcı yükleme sinyalleri korunarak
  gereksiz durumlar kaldırıldı (ölü shortRecommendation, sistem_yolu bayrağı,
  her satırdaki tekrarlı “sistemle ilgisi olmayan” eki). Öneri kuralları
  betik/Go arasında hizalandı; dup/big aynı klasör sayımı basitleştirildi;
  plan filtresi yol+sinyal+öneri araması korundu.
* Thu Dec 24 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.75-1
- Sistem geneli analiz ve öneri bağlamı: aday sinyallerine “aynı klasör”
  (kopya aynı dizinde), “kullanıcı yükleme” ve “sistemle ilgisi olmayan”
  etiketleri eklendi; dup/big listesinde ve plan arayüzünde kısa öneri
  cümleleri (silinebilir / aynı klasör / sistem yolu) gösterilir. Plan
  filtresi yol, sinyal ve öneri metninde arar; Go ve betik sinyal kuralları
  hizalı tutulur.
* Thu Dec 24 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.74-1
- Klasör gezgininde dosya/klasör seçip plana alma eklendi; seçilen klasörün
  içeriği plana eklenir ve boşalan dizinler yalnızca rmdir ile kaldırılır.
* Thu Dec 24 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.73-1
- Eksik betik iletisi AppImage/.deb/RPM kullanımına yönlendiriyor; release
  notlarına indirme rehberi eklendi.
- RPM release derlemesi ui işinin ikilisini kullanıyor; AUR wails çıktı yolu
  ve CLI kurulumu düzeltildi.
* Thu Dec 24 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.72-1
- AppImage adları ASCII'ye standartlaştırıldı; SHA256SUMS ile indirilen
  dosya adları eşleşiyor.
- Arayüze --betik-yolu denetim bayrağı eklendi; release dumanı AppImage
  içindeki betiğin çözüldüğünü doğruluyor.
- verify-release.sh ve AppImage indirme/doğrulama belgeleri eklendi.
* Thu Dec 24 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.71-1
- AppImage CPU ISA uyumluluğu: eski x86-64 (v3 öncesi) makinelerde
  “CPU ISA level is lower than required” hatası giderildi. appimagetool
  1.9.1 ve type2-runtime 20251108 sürüm + SHA-256 ile sabitlendi;
  amd64 koşucular ubuntu-24.04'e alındı; GOAMD64=v1; CI'da
  scripts/check-isa-level.sh ile baseline üstü ISA reddediliyor.
* Thu Dec 24 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.70-1
- İndirilenler ve kullanıcı klasörleri: envanter özetinde limit dışı kalsa
  bile görünür; Envanter → Klasörler sekmesinde salt okunur klasör gezgini
  (XDG kısayolları, kırılım yolu, süzme, sıralama). Envanter dizin
  satırlarındaki “İçeriği gör” aynı gezgini açar; sekme gezinmesi
  sadeleştirildi.
* Thu Dec 24 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.69-1
- Envanter tarama kök düzeltmesi, arayüz sadeleştirmesi ve AppImage yayın
  paketi: GitHub Release artık AppImage varlığını da yayımlar.
* Fri Dec 18 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.68-1
- Envanter UI eşitlemesi: alt sekmeler (Özet/Büyüyenler/Dosyalar),
  tıklanabilir satır ayrıntıları (yol/klasör aç/kopyala) ve tutarlı
  ilerleme göstergesi; Go bağımlılık güvenlik güncellemeleri (Dependabot).
* Fri Dec 18 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.67-1
- Tarama UI: büyüyen kaynaklar özeti, tıklanabilir satır ayrıntısı
  (temizle/klasör aç/yolu kopyala hazır) ve Tarama sekmesinde alt
  sekmelerle daha az kaydırma.
* Fri Dec 18 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.66-1
- Kesif taraması ilerleme göstergesi: UI geçen süreyi ve ölçülen nokta
  ilerlemesini (i/N yol) gösterir; betik yalnızca UI modunda ilerleme
  satırı yazar, Go bunu olaya çevirir.
* Fri Dec 18 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.65-1
- Kesif TSV köprüsü düzeltmesi: UI yalnızca ölçülen (ok/partial) bilinen
  noktaları zamanlayıcı TSV'sine yazar; extra dizinler ve denied/error
  satırları yazılmaz, denied nokta "eski" olarak korunur (zamanlayıcı
  davranışıyla aynı).
* Fri Dec 18 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.64-1
- UI keşif geçmişi ile zamanlayıcı anlık görüntüsü (kesif-son.tsv)
  köprülendi: UI taraması TSV'ye de yazılır, zamanlayıcı TSV'si de UI
  geçmişine katılır; böylece iki taraf aynı ölçümü görür. Ölçülemeyen
  konumlar TSV köprüsünde de "eski" olarak korunur.
* Fri Dec 18 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.63-1
- Keşif görüntüsü: bir koşuda ölçülemeyen konumun son bilinen değeri
  "eski" durumuyla korunur; kıyas tabanı tek kötü koşuda silinmez,
  büyük sıçramalar uyarısız kalmaz. --help ve man sayfası --kesif
  zaman aşımı/sudo/ek notlarıyla genişletildi; listede olmayan dizin
  ipucu "elle temizlenir"i açıkça söylüyor.
* Fri Dec 18 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.62-1
- Keşif sağlamlaştırması: asılı journalctl/Docker ve sudo du çağrıları
  nokta zaman aşımına bağlandı; kısmi sudo ölçümü artık "ok" değil
  "partial"; ek tarama kesilirse rapor bunu bildirir ve JSON
  extra_scan_partial alanı taşır; KESIF_* sayısal ayarlar diğer
  ayarlarla aynı kapıdan doğrulanır; JSON raporlarına ayrı şema
  sürümü (RAPOR_SCHEMA_VERSION); UI: tazeleme taraması geçmişi
  doldurmaz, durumlar farklıysa delta/eğilim gizlenir, tazeleme
  başarısızsa kullanıcı bilgilendirilir.
* Fri Dec 18 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.61-1
- AppImage kaldırma düzeltmesi: UI 'Seçilenleri kaldır' AppImage seçimini
  yok sayıyordu; seçim artık silme planına gider (plan/apply güvenlik
  akışından). appimage_meta: ortadaki -v<sürüm>-<platform> adları ve
  -x86_64-linux ek zincirleri tanınır, eski sürüm gruplaması doğru.
* Tue Dec 15 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.60-1
- İşlem günlüğü zincir durumu dosyadan türetilir: süreçler arası yazımda
  zincir artık kırılmaz (gizli ZINCIR_STATE kaldırıldı).

* Tue Dec 15 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.59-1
- Bağımlılık yükseltmeleri (Dependabot): vite 8, jsdom 31, wails 2.17,
  x/crypto 0.52; GitHub Actions SHA-pin güncellemeleri.

* Tue Dec 15 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.58-1
- SECURITY.md: imza zinciri/SBOM bölümü; dependabot.yml v2 şeması.

* Tue Dec 15 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.57-1
- Release'e imzalı özetlere dahil SPDX SBOM varlığı eklendi.

* Tue Dec 15 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.56-1
- LICENSE eklendi: AGPL-3.0-or-later; paket tanımları senkronlandı.

* Tue Dec 15 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.55-1
- UI yol filtresi + ekran okuyucu duyuruları; hash zincirli işlem günlüğü;
  birim kaynak sınırları; AUR/PPA otomasyonu ve SPDX SBOM.

* Tue Dec 15 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.54-1
- Plan farkı üstbilgisi ve artımlı envanter taraması.

* Mon Dec 14 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.53-1
- Kalıcı release imza anahtarı, --imza-dogrula ve imzalı --guncelle.

* Mon Dec 14 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.52-1
- Durum şeması sürüm bekçisi, tanınmayan yapılandırma anahtarı uyarısı ve
  geri alma tatbikatı testi.

* Mon Dec 14 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.51-1
- Release iş akışında RPM dosya adı tutarlılığı; sürüm 1.0.51.

* Mon Dec 14 2026 Güvenli Temizlik Maintainers <maintainers@example.invalid> - 1.0.50-1
- İlk Fedora RPM paketi: betik, Python yardımcıları, systemd kullanıcı
  birimleri, masaüstü başlatıcısı, simge, man sayfası ve belge olarak
  sudoers profilleri.
