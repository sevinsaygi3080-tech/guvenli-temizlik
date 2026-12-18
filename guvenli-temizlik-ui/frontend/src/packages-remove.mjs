// Seçilen paket/uygulamaların kaldırılması: apt purge ve snap/flatpak kaldırma
// betik üzerinden doğrudan çalışır; AppImage bir dosya olduğu için doğrudan
// silinmez — güvenli silme planına eklenir (kullanıcı Temizlik sekmesinde
// Uygula'ya basınca, özet doğrulamasıyla silinir). Bu ayrım kaldırma akışının
// kendisinde uygulanır; AppImage seçimi "Seçilenleri kaldır"dan da sessizce
// yok sayılmamalıdır.
export function createPackagesRemover({checked, removePackages, removeApps, addImagesToPlan, setBusy, setOutput, showStatus, showFailure, reload}) {
  return async function removeSelected() {
    const aptNames = checked('apt');
    const snapNames = checked('snap');
    const flatNames = checked('flatpak');
    const imageNames = checked('appimage');
    if (aptNames.length === 0 && snapNames.length === 0 && flatNames.length === 0 && imageNames.length === 0) {
      showStatus('Kaldırmak için en az bir paket/uygulama ya da AppImage seçin.', 'error');
      return {ok: false, reason: 'empty'};
    }
    const outputs = [];
    let failed = false;
    let failure;
    if (aptNames.length > 0 || snapNames.length > 0 || flatNames.length > 0) {
      setBusy(true);
      showStatus('Kaldırma çalışıyor...', 'running');
      setOutput('Bekleyin...', 'paketler', false);
      try {
        if (aptNames.length > 0) outputs.push(await removePackages(aptNames, false));
        if (snapNames.length > 0) outputs.push(await removeApps('snap', snapNames));
        if (flatNames.length > 0) outputs.push(await removeApps('flatpak', flatNames));
      } catch (err) {
        failed = true;
        failure = err;
        outputs.push(String(err));
      }
      setOutput(outputs.join('\n\n') || '(çıktı yok)', 'paketler');
      setBusy(false);
    }
    if (failed) {
      showFailure(
        failure,
        'Kaldırma tamamlanamadı (günlüğe bakın).' +
          (imageNames.length > 0 ? " Seçilen AppImage'lar plana eklenmedi; yeniden deneyin." : ''),
        'Meşgul: başka işlem kilidi tuttu. Kaldırma kısmen uygulanmış olabilir; günlüğü kontrol edip kilit kalkınca yeniden deneyin.'
      );
      return {ok: false, reason: 'failed'};
    }
    if (imageNames.length > 0) {
      await addImagesToPlan(imageNames);
      return {ok: true, reason: 'planned'};
    }
    showStatus('Seçilen uygulamalar kaldırıldı.', 'success');
    reload();
    return {ok: true, reason: 'removed'};
  };
}
