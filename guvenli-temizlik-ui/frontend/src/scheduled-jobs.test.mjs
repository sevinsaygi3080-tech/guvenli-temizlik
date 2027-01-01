import test from 'node:test';
import assert from 'node:assert/strict';

import {renderScheduledTasks, scheduledTaskResult} from './scheduled-jobs.mjs';

const task = {
  id: 'envanter',
  label: 'Akıllı envanter',
  timerInstalled: true,
  serviceInstalled: true,
  enabled: true,
  active: true,
  serviceActive: false,
  result: 'success',
  exitStatus: 0,
  startTimestamp: '',
  exitTimestamp: '',
  nextElapseTimestamp: 'Mon 2026-12-14 00:00:00 +03',
};

test('başarılı systemd varsayılanı, çalışma zamanı yoksa başarı gibi gösterilmez', () => {
  assert.deepEqual(scheduledTaskResult(task), {label: 'Henüz çalışmadı', kind: 'muted'});
});

test('kurulu olmayan servis ve systemd erişim hatası açıkça gösterilir', () => {
  assert.deepEqual(scheduledTaskResult({...task, serviceInstalled: false}), {
    label: 'Görev servisi kurulu değil', kind: 'muted',
  });
  const html = renderScheduledTasks({available: false, message: 'systemd yok <test>'});
  assert.match(html, /systemd yok &lt;test&gt;/);
  assert.match(html, /scheduled-task-refresh/);
});

test('son başarı, hata, devam eden çalışma ve eksik zaman damgası ayrıştırılır', () => {
  assert.deepEqual(scheduledTaskResult({...task, startTimestamp: 'Mon 2026-12-14 00:10:00 +03'}), {
    label: 'Son çalışma başarılı', kind: 'success',
  });
  assert.deepEqual(scheduledTaskResult({...task, startTimestamp: 'Mon 2026-12-14 00:10:00 +03', result: 'exit-code', exitStatus: 1}), {
    label: 'Son çalışma başarısız · exit-code · kod 1', kind: 'failed',
  });
  assert.deepEqual(scheduledTaskResult({...task, serviceActive: true}), {
    label: 'Şu anda çalışıyor', kind: 'running',
  });
  assert.deepEqual(scheduledTaskResult({...task, startTimestamp: 'n/a', exitTimestamp: 'n/a', result: 'success'}), {
    label: 'Henüz çalışmadı', kind: 'muted',
  });
});

test('başarısız görevin günlük ayrıntısı escaped olarak gösterilir', () => {
  const html = renderScheduledTasks({available: true, tasks: [{
    ...task,
    result: 'exit-code', exitStatus: 1,
    startTimestamp: 'Mon 2026-12-14 00:10:00 +03',
    failureDetail: 'hata: disk dolu <x>\nson satır',
  }]});
  assert.match(html, /scheduled-detail/);
  assert.match(html, /disk dolu &lt;x&gt;/);
  assert.match(html, /Son çalışma başarısız/);
});

test('görev listesi sonraki tetiklemeyi, son durumu ve escaped etiketleri gösterir', () => {
  const html = renderScheduledTasks({available: true, tasks: [{
    ...task,
    label: '<envanter>',
    startTimestamp: 'Mon 2026-12-14 00:10:00 +03',
  }]});
  assert.match(html, /&lt;envanter&gt;/);
  assert.match(html, /Son çalışma başarılı/);
  assert.match(html, /Sonraki: <b>Mon 2026-12-14 00:00:00 \+03<\/b>/);
  assert.match(html, /Zamanlayıcı etkin/);
});

test('kurulu olmayana kur, kuruluya aç/kapat ve kaldır düğmeleri basılır', () => {
  const html = renderScheduledTasks({available: true, tasks: [
    {...task, id: 'kesif', timerInstalled: false, serviceInstalled: false, enabled: false, active: false},
    {...task, id: 'envanter', enabled: true, active: false},
    {...task, id: 'cop-kutusu', enabled: false, active: false},
  ]});
  assert.match(html, /data-action="install" data-task-id="kesif"/);
  assert.match(html, /data-action="toggle" data-task-id="envanter" data-enabled="true"/);
  assert.match(html, /Devre dışı bırak/);
  assert.match(html, /data-action="toggle" data-task-id="cop-kutusu" data-enabled="false"/);
  assert.match(html, /data-action="uninstall" data-task-id="envanter"/);
  assert.match(html, /Kaldır/);
});

test('görev kimliği düğme özniteliklerinde kaçışlanır', () => {
  const html = renderScheduledTasks({available: true, tasks: [
    {...task, id: 'x"><b>', timerInstalled: false, serviceInstalled: false},
  ]});
  assert.ok(!html.includes('data-task-id="x"><b>"'));
});

test('null görev kurulu değil sayılır; yalnızca çıkış kodu da başarısızlıktır', () => {
  assert.deepEqual(scheduledTaskResult(null), {label: 'Görev servisi kurulu değil', kind: 'muted'});
  assert.deepEqual(
    scheduledTaskResult({...task, result: 'success', exitStatus: 2, startTimestamp: 'Mon 2026-12-14 00:10:00 +03'}),
    {label: 'Son çalışma başarısız · kod 2', kind: 'failed'});
});

test('sonuç alanı boşsa durum bilinmiyor sayılır', () => {
  assert.deepEqual(
    scheduledTaskResult({...task, result: '', startTimestamp: 'Mon 2026-12-14 00:10:00 +03'}),
    {label: 'Sonuç bilinmiyor', kind: 'muted'});
});

test('veri yoksa varsayılan unavailable mesajı; boş listede yer tutucu', () => {
  assert.match(renderScheduledTasks(null), /systemd --user bilgisi alınamadı\./);
  assert.match(renderScheduledTasks({available: true, tasks: []}), /Zamanlanmış görev bulunamadı\./);
});

test('zamanlayıcı durumu kurulu değil/etkin olmayan açık/devre dışı ayrıştırılır', () => {
  const render = (over) => renderScheduledTasks({available: true, tasks: [{...task, ...over}]});
  assert.match(render({timerInstalled: false, serviceInstalled: true}), /Zamanlayıcı kurulu değil/);
  assert.match(render({timerInstalled: true, active: false, enabled: true}), /Açık, ancak şu an etkin değil/);
  assert.match(render({timerInstalled: true, active: false, enabled: false}), /Zamanlayıcı devre dışı/);
});
