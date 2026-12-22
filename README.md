# Nabız

Mac için menü çubuğu izleyicisi: yorgunluk puanı, sıcaklık geçmişi, Mac'i yoran uygulamalar, RAM / disk / ağ / pil. Yönetici izni gerekmez.

*A macOS menu bar system monitor (fatigue score, temperature history, heavy apps, RAM / disk / network / battery). The interface is in Turkish.*

## Gereksinimler

- macOS 14 veya üstü, Xcode Command Line Tools (Swift 5.9+)
- Apple M3 üzerinde geliştirildi. Diğer çiplerde sensörler için genel SMC / HID okumasına düşer; bu çiplerde denenmedi.

## Kurulum

```bash
git clone https://github.com/Kaganbulbul/nabiz.git
cd nabiz
./make-app.sh
```

`build/Nabız.app` oluşur ve `~/Applications/Nabız.app` üzerine kopyalanır (aynı addaki eski kopyanın yerine geçer).

## Notlar

- Sıcaklık: SMC `Te*` / `Tf*` sensörleri, yoksa `Te*` / `Tp*`, o da yoksa HID `PMU tdie*`. Güç: SMC `PSTR`.
- Yorgunluk puanı = CPU %40 + sıcaklık (40→95°) %40 + güç (5→35 W) %20.
- Ölçümleri macOS araçlarıyla karşılaştırmak için: `swift build -c release && scripts/verify.sh` (güç karşılaştırması için `scripts/verify.sh 130`)
- Panel görüntüsü: `.build/release/Nabiz --snapshot /yol/panel.png`
- Apple'ın belgelenmemiş SMC / HID arayüzlerini kullanır; bir macOS güncellemesi bazı ölçümleri bozabilir.

## Lisans

MIT, bkz. [LICENSE](LICENSE). Sensör anahtar listeleri [Stats](https://github.com/exelban/stats) projesinden alınmıştır, bkz. [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
