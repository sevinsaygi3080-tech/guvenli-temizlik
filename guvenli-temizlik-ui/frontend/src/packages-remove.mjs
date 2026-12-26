// Seçilen paket/uygulamaların kaldırılması: apt purge ve snap/flatpak kaldırma
// betik üzerinden doğrudan çalışır; AppImage bir dosya olduğu için doğrudan
// silinmez — güvenli silme planına eklenir (kullanıcı Temizlik sekmesinde
// Uygula'ya basınca, özet doğrulamasıyla silinir). Bu ayrım kaldırma akışının
// kendisinde uygulanır; AppImage seçimi "Seçilenleri kaldır"dan da sessizce
// yok sayılmamalıdır.
import {t} from './i18n.mjs';

export function createPackagesRemover({checked, removePackages, removeApps, addImagesToPlan, setBusy, setOutput, showStatus, showFailure, reload}) {
  return async function removeSelected() {
    const aptNames = checked('apt');
    const snapNames = checked('snap');
    const flatNames = checked('flatpak');
    const imageNames = checked('appimage');
    if (aptNames.length === 0 && snapNames.length === 0 && flatNames.length === 0 && imageNames.length === 0) {
      showStatus(t('pkgRemove.none'), 'error');
      return;
    }
    const outputs = [];
    let failed = false;
    let failure;
    if (aptNames.length > 0 || snapNames.length > 0 || flatNames.length > 0) {
      setBusy(true);
      showStatus(t('pkgRemove.running'), 'running');
      setOutput('Bekleyin...', 'paketler', false);
      try {
        // Simülasyon yok: simülasyon ayrı düğmededir; bu akış purge'tur.
        if (aptNames.length > 0) outputs.push(await removePackages(aptNames, false));
        if (snapNames.length > 0) outputs.push(await removeApps('snap', snapNames));
        if (flatNames.length > 0) outputs.push(await removeApps('flatpak', flatNames));
      } catch (err) {
        failed = true;
        failure = err;
        outputs.push(String(err));
      }
      setOutput(outputs.join('\n\n') || t('log.noOutputParen'), 'paketler');
      setBusy(false);
    }
    if (failed) {
      showFailure(
        failure,
        t('pkgRemove.failed') +
          (imageNames.length > 0 ? t('pkgRemove.failedImages') : ''),
        t('pkgRemove.busy')
      );
      return;
    }
    if (imageNames.length > 0) {
      await addImagesToPlan(imageNames);
      return;
    }
    showStatus(t('pkgRemove.done'), 'success');
    reload();
  };
}
