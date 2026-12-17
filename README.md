# Nabız

Kann'ın Mac'i için menü çubuğu izleyicisi: yorgunluk puanı, sıcaklık geçmişi, Mac'i yoran uygulamalar, RAM / disk / ağ / pil.

- Derle ve paketle: `./make-app.sh` → `build/Nabız.app`
- Test görüntüsü: `.build/release/Nabiz --snapshot /yol/panel.png` (20 sn ölçer, açık + koyu PNG)
- Sıcaklık: SMC `Tp*`/`Tg*` anahtarları, yoksa HID `PMU tdie*`. Güç: SMC `PSTR`. Yönetici izni gerekmez.
- Yorgunluk puanı = CPU %40 + sıcaklık (40→95°) %40 + güç (5→35 W) %20. 0–40 yeşil, 40–70 sarı, 70+ kırmızı.
