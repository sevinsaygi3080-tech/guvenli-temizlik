import {escapeHTML} from './scan-format.mjs';

function displayTimestamp(value) {
  const timestamp = String(value ?? '').trim();
  return timestamp && timestamp.toLowerCase() !== 'n/a' ? timestamp : '';
}

export function scheduledTaskResult(task) {
  if (!task?.serviceInstalled) return {label: 'Görev servisi kurulu değil', kind: 'muted'};
  if (task.serviceActive) return {label: 'Şu anda çalışıyor', kind: 'running'};

  const lastRun = displayTimestamp(task.exitTimestamp) || displayTimestamp(task.startTimestamp);
  if (task.result && task.result !== 'success' || task.exitStatus !== 0) {
    const reason = task.result && task.result !== 'success' ? ` · ${task.result}` : '';
    const code = task.exitStatus !== 0 ? ` · kod ${task.exitStatus}` : '';
    return {label: `Son çalışma başarısız${reason}${code}`, kind: 'failed'};
  }
  if (!lastRun) return {label: 'Henüz çalışmadı', kind: 'muted'};
  if (task.result === 'success' && task.exitStatus === 0) return {label: 'Son çalışma başarılı', kind: 'success'};
  return {label: 'Sonuç bilinmiyor', kind: 'muted'};
}

function timerState(task) {
  if (!task.timerInstalled) return 'Zamanlayıcı kurulu değil';
  if (task.active) return 'Zamanlayıcı etkin';
  if (task.enabled) return 'Açık, ancak şu an etkin değil';
  return 'Zamanlayıcı devre dışı';
}

export function renderScheduledTasks(data) {
  const refresh = '<button id="scheduled-task-refresh" class="btn secondary scheduled-refresh" type="button">Yenile</button>';
  if (!data?.available) {
    const message = data?.message || 'systemd --user bilgisi alınamadı.';
    return `<div class="result-card"><div class="result-head"><h3>⏱ Zamanlanmış görevler</h3>${refresh}</div><div class="result-empty">${escapeHTML(message)}</div></div>`;
  }

  const rows = (data.tasks || []).map((task) => {
    const status = scheduledTaskResult(task);
    const lastTimestamp = displayTimestamp(task.exitTimestamp) || displayTimestamp(task.startTimestamp);
    const nextTimestamp = displayTimestamp(task.nextElapseTimestamp);
    const lastLabel = status.kind === 'running' ? 'Başlangıç' : 'Son çalışma';
    return `<div class="scheduled-task-row">
      <div class="scheduled-task-title">${escapeHTML(task.label || task.id || 'Zamanlanmış görev')}</div>
      <div class="scheduled-task-details">
        <span class="scheduled-state scheduled-${status.kind}">${escapeHTML(status.label)}</span>
        <span class="scheduled-state scheduled-muted">${escapeHTML(timerState(task))}</span>
        ${lastTimestamp ? `<span>${lastLabel}: <b>${escapeHTML(lastTimestamp)}</b></span>` : ''}
        ${nextTimestamp ? `<span>Sonraki: <b>${escapeHTML(nextTimestamp)}</b></span>` : ''}
      </div>
      ${task.failureDetail ? `<div class="scheduled-detail">${escapeHTML(task.failureDetail)}</div>` : ''}
    </div>`;
  }).join('');

  return `<div class="result-card scheduled-card">
    <div class="result-head"><h3>⏱ Zamanlanmış görevler</h3><span class="when">systemd user zamanlayıcıları · salt okunur</span>${refresh}</div>
    ${rows || '<div class="result-empty">Zamanlanmış görev bulunamadı.</div>'}
  </div>`;
}
