// Proactive system insights shown on the profile card. Pure: takes the
// SystemProfile payload and returns warnings; wording/formatting is the
// caller's job (i18n + formatBytes live in main.js).
export const LOW_DISK_FREE_RATIO = 0.05;
export const LOW_DISK_FREE_BYTES = 1024 * 1024 * 1024; // 1 GiB

export function diskWarnings(profile) {
  const warnings = [];
  for (const d of profile?.disks || []) {
    const total = d?.totalBytes || 0;
    const available = d?.availableBytes || 0;
    if (total <= 0) continue;
    const freeRatio = available / total;
    if (freeRatio < LOW_DISK_FREE_RATIO || available < LOW_DISK_FREE_BYTES) {
      warnings.push({path: d.path, availableBytes: available, totalBytes: total, freeRatio});
    }
  }
  return warnings;
}
