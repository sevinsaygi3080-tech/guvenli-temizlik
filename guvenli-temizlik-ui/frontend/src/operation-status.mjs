const BUSY_ERROR_MARKERS = [
  'başka bir guvenli-temizlik süreci çalışıyor',
  'başka bir betik işlemi sürüyor',
];

export function isBusyError(error) {
  const message = String(error).toLocaleLowerCase('tr-TR');
  return BUSY_ERROR_MARKERS.some((marker) => message.includes(marker));
}
