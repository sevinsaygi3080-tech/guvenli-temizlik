// Karar alanı daralması göstergesi (Bölüm 11 kalıcı yüzeyi): Go
// DecisionArea() türetiminin sunumu. Sınıflama kayda yazıldığı
// gibidir; kart hüküm kurmaz — durum ve kanal etiketi gösterir.

const STATE_KEYS = {
  kapali: 'area.stateClosed',
  uygulanamadi: 'area.stateUnavailable',
  bilinmiyor: 'area.stateUnknown',
};

const CHANNEL_KEYS = {
  kabul: 'area.channelAcceptance',
  maddi: 'area.channelMaterial',
  bilgisel: 'area.channelInfo',
};

export function channelKey(channel) {
  return CHANNEL_KEYS[channel] || '';
}

// Açık adımda çip basılmaz (olağan durum sessizdir); kapalı /
// uygulanamadı / bilinmiyor adımda durum · kanal çipi görünür.
export function stepAreaChipHTML(area, t, escapeHTML) {
  const stateKey = STATE_KEYS[area?.state];
  if (!stateKey || area.state === 'acik') {
    return '';
  }
  const parts = [t(stateKey)];
  const chKey = channelKey(area.channel);
  if (chKey) {
    parts.push(t(chKey));
  }
  if (area.lastCode) {
    parts.push(area.lastCode);
  }
  return `<span class="step-area-chip area-${escapeHTML(area.channel || 'bilgisel')}">${escapeHTML(parts.join(' · '))}</span>`;
}

// Özet satırı + daralma olayları dökümü (yenisi üstte, Go sırası).
export function areaSummaryHTML(info, t, escapeHTML) {
  if (!info || !Array.isArray(info.steps)) {
    return `<div class="result-empty">${escapeHTML(t('area.loadError'))}</div>`;
  }
  const summary = escapeHTML(t('area.summary', {
    selectable: info.selectable ?? 0,
    total: info.total ?? 0,
    closed: info.closedAcceptance ?? 0,
    material: info.unavailableMaterial ?? 0,
    unknown: info.unknown ?? 0,
  }));
  const events = Array.isArray(info.events) ? info.events : [];
  if (events.length === 0) {
    return `<div class="area-summary">${summary}</div><div class="result-empty">${escapeHTML(t('area.noEvents'))}</div>`;
  }
  const rows = events.map((ev) => `<div class="trial-row area-event">${escapeHTML(t('area.eventLine', {
    when: ev?.when || '',
    step: ev?.stepId || '',
    channel: t(channelKey(ev?.channel) || 'area.channelInfo'),
    code: ev?.code || '',
  }))}</div>`).join('');
  return `<div class="area-summary">${summary}</div><div class="trial-list">${rows}</div>`;
}
