# Bu depo için inceleme notları

Ön yüz (`guvenli-temizlik-ui/frontend/src/`): HTML şablonları template
literal + `innerHTML` ile basılır. Kullanıcı/betim verisi taşıyan her
değer `escapeHTML` (scan-format.mjs) üzerinden geçer; yerelleştirme
dizgeleri (`t(...)`) depo içi sabitlerdir. Bu nedenle kaçışlı şablonlara
yönelik `insecure-innerhtml`/`insecure-document-method` bulguları yanlış
pozitiftir (`.sourcery.yaml`); yeni bir interpolasyon eklenirse değeri
`escapeHTML` ile sarmak yeterlidir.
