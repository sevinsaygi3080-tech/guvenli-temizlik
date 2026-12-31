import {escapeHTML} from './scan-format.mjs';
import {t, scheduledTaskLabel} from './i18n.mjs';

function displayTimestamp(value) {
  const timestamp = String(value ?? '').trim();
  return timestamp && timestamp.toLowerCase() !== 'n/a' ? timestamp : '';
}

export function scheduledTaskResult(task) {
  if (!task?.serviceInstalled) return {label: t('sched.notInstalled'), kind: 'muted'};
  if (task.serviceActive) return {label: t('sched.runningNow'), kind: 'running'};

  const lastRun = displayTimestamp(task.exitTimestamp) || displayTimestamp(task.startTimestamp);
  if (task.result && task.result !== 'success' || task.exitStatus !== 0) {
    const reason = task.result && task.result !== 'success' ? ` · ${task.result}` : '';
    const code = task.exitStatus !== 0 ? t('sched.codeSuffix', {code: task.exitStatus}) : '';
    return {label: `${t('sched.lastFailed')}${reason}${code}`, kind: 'failed'};
  }
  if (!lastRun) return {label: t('sched.notRunYet'), kind: 'muted'};
  if (task.result === 'success' && task.exitStatus === 0) return {label: t('sched.lastOk'), kind: 'success'};
  return {label: t('sched.unknown'), kind: 'muted'};
}

function timerState(task) {
  if (!task.timerInstalled) return t('sched.timerMissing');
  if (task.active) return t('sched.timerActive');
  if (task.enabled) return t('sched.timerEnabledInactive');
  return t('sched.timerDisabled');
}

function taskActions(task) {
  const id = escapeHTML(task.id || '');
  if (!task.timerInstalled && !task.serviceInstalled) {
    return `<div class="scheduled-actions"><button type="button" class="btn small scheduled-action" data-action="install" data-task-id="${id}">${t('sched.install')}</button></div>`;
  }
  const isOn = Boolean(task.enabled || task.active);
  const toggle = `<button type="button" class="btn small scheduled-action" data-action="toggle" data-task-id="${id}" data-enabled="${isOn}">${isOn ? t('sched.disable') : t('sched.enable')}</button>`;
  const remove = `<button type="button" class="btn danger small scheduled-action" data-action="uninstall" data-task-id="${id}">${t('sched.uninstall')}</button>`;
  return `<div class="scheduled-actions">${toggle}${remove}</div>`;
}

export function renderScheduledTasks(data) {
  const refresh = `<button id="scheduled-task-refresh" class="btn secondary scheduled-refresh" type="button">${t('sched.refresh')}</button>`;
  if (!data?.available) {
    const message = data?.message || t('sched.unavailable');
    return `<div class="result-card"><div class="result-head"><h3>⏱ ${t('sched.title')}</h3>${refresh}</div><div class="result-empty">${escapeHTML(message)}</div></div>`;
  }

  const rows = (data.tasks || []).map((task) => {
    const status = scheduledTaskResult(task);
    const lastTimestamp = displayTimestamp(task.exitTimestamp) || displayTimestamp(task.startTimestamp);
    const nextTimestamp = displayTimestamp(task.nextElapseTimestamp);
    const lastLabel = status.kind === 'running' ? t('sched.startedAt') : t('sched.lastRun');
    return `<div class="scheduled-task-row">
      <div class="scheduled-task-title">${escapeHTML(scheduledTaskLabel(task.id, task.label || task.id || t('sched.defaultLabel')))}</div>
      <div class="scheduled-task-details">
        <span class="scheduled-state scheduled-${status.kind}">${escapeHTML(status.label)}</span>
        <span class="scheduled-state scheduled-muted">${escapeHTML(timerState(task))}</span>
        ${lastTimestamp ? `<span>${lastLabel}: <b>${escapeHTML(lastTimestamp)}</b></span>` : ''}
        ${nextTimestamp ? `<span>${t('sched.nextRun')}: <b>${escapeHTML(nextTimestamp)}</b></span>` : ''}
      </div>
      ${task.failureDetail ? `<div class="scheduled-detail">${escapeHTML(task.failureDetail)}</div>` : ''}
      ${taskActions(task)}
    </div>`;
  }).join('');

  return `<div class="result-card scheduled-card">
    <div class="result-head"><h3>⏱ ${t('sched.title')}</h3><span class="when">${t('sched.when')}</span>${refresh}</div>
    ${rows || `<div class="result-empty">${t('sched.none')}</div>`}
  </div>`;
}
