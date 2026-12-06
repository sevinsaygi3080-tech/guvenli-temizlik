# Tasarım: Plan adayı hariç tut / yeniden plan

## Amaç
Kullanıcı plan onayında bir dosyayı plandan çıkarsın, sonra yalnızca kalanları güvenle uygulasın. Yanlış silme ve yanlış pozitif riski azalsın.

## Veri modeli
- `plan.tsv` mevcut formatta kalır (geriye uyum).
- UI state: `excludedPaths: Set<string>` (tam yol).
- `PlanInfo.steps[].paths` UI'da görünen yollar; `excluded` backend'e opsiyonel argüman olarak gider.

## Backend
- `CreatePlanFiltered(steps, categories, excluded []string)` -> betik `--plan` çıktısında `excluded` yolları üretimden sonra dosyadan satır bazında düşer.
- `ApplyPlan(excluded []string)` -> betik zaten yeniden doğrular; UI `excluded` yollarını uygulama öncesi plan dosyasından temizler (yedekli: betik `--apply` argümanı almaz, bu yüzden UI planı yeniden yazar).
- Plan dosyası yazımı atomik: temp + rename.

## UI akışı
1. Plan hazır -> her yol yanında checkbox “Uygulamaya dahil et” (varsayılan işaretli).
2. Kullanıcı hariç tutar -> “Planı güncelle” -> backend excluded ile planı yeniden üretir (dosya özetleri taze).
3. Onay penceresi yalnızca dahil edilen yolları listeler; “+N hariç” özeti.
4. Uygula -> backend kalan planı uygular.

## Güvenlik
- Hariç tutma asla HOME dışına işaret edemez (backend doğrular).
- Betik her yol için yeniden doğrular; değişen dosyalar atlanır.
- Plan temp+rename ile atomik; yarıda kalan plan uygulanmaz.

## Testler
- 2 dosya, 1 hariç -> apply yalnızca 1 dosyayı siler (stub).
- Hariç edilen dosya değişmişse apply onu es geçer.
- Boş plan -> uyarı, apply disabled.
