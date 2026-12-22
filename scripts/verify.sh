#!/bin/bash
# Nabız'ın ölçümlerini macOS'un kendi araçlarıyla aynı zaman penceresinde karşılaştırır.
# Kullanım: scripts/verify.sh [saniye]   (varsayılan 15; güç karşılaştırması için 130)
set -u
S=${1:-15}
BIN="$(dirname "$0")/../.build/release/Nabiz"
T=$(mktemp -d)
# Nabız gibi tüm en* arayüzlerinin toplamı.
net() { netstat -ibn | awk '$1~/^en[0-9]/ && $3~/^<Link/ {i+=$7;o+=$10} END{printf "%.0f %.0f\n",i,o}'; }
now() { python3 -c 'import time;print(time.time())'; }
read IN0 OUT0 < <(net)
D0=$(now)
"$BIN" --verify "$S" > "$T/nabiz.txt" 2>/dev/null &
NP=$!
top -l $((S/3+1)) -s 3 -n 0 > "$T/top.txt" 2>/dev/null &
iostat -d -K -c $((S/3+1)) -w 3 disk0 > "$T/iostat.txt" 2>/dev/null &
# Güç referansı: SystemLoad 60 sn'de bir yenilenen tek anlık okumadır, ortalamayla karşılaştırılamaz.
# İki yenileme arasındaki birikimli sayaç farkı (mW toplamı / örnek sayısı) gerçek ortalamayı verir.
# Ekran kartı saniyeler içinde %0-99 oynar: pencere boyunca saniyede bir okunur.
while kill -0 $NP 2>/dev/null; do
  ioreg -rn AppleSmartBattery | awk '
    function f(k){ return match($0,"\"" k "\"=[0-9]+") ? substr($0,RSTART+length(k)+3,RLENGTH-length(k)-3) : 0 }
    /^ *"UpdateTime" = /{u=$NF} /"PowerTelemetryData"/{a=f("AccumulatedSystemLoad");c=f("SystemLoadAccumulatorCount");l=f("SystemLoad")}
    END{print u,a,c,l}' >> "$T/batw.txt"
  ioreg -r -c IOAccelerator | grep -o '"Device Utilization %"=[0-9]*' | head -1 | cut -d= -f2 >> "$T/gpu.txt"
  sysctl -n kern.memorystatus_vm_pressure_level >> "$T/press.txt"
  sleep 0.9
done
wait $NP
read IN1 OUT1 < <(net)
D1=$(now)
wait
N() { awk -F'\t' -v k="$1" '$1==k{print $2}' "$T/nabiz.txt"; }
row() { printf "%-26s | %-22s | %-30s\n" "$1" "$2" "$3"; }
DT=$(python3 -c "print(max(1,$D1-$D0))" 2>/dev/null || echo $S)
row "ÖLÇÜM" "NABIZ" "REFERANS (macOS aracı)"
row "--------------------------" "----------------------" "------------------------------"
row "İşlemci %" "$(N cpu)" "$(grep 'CPU usage' $T/top.txt | tail -n +2 | awk '{u+=$3;s+=$5;n++} END{printf "%.1f (top)", (u+s)/n}')"
row "Yük ortalaması (1 dk)" "$(N load1)" "$(sysctl -n vm.loadavg | awk '{print $2" (sysctl)"}')"
PS=$(pagesize)
row "RAM kullanılan GB" "$(N ram_used_gb)" "$(vm_stat | awk -v p=$PS '/Anonymous/{a=$3}/purgeable/{if($0~/Pages purgeable/)pu=$3}/wired down/{w=$4}/occupied by compressor/{c=$5} END{printf "%.2f (AM formülü, vm_stat)", (a-pu+w+c)*p/1073741824}')"
row "  · top PhysMem used" "" "$(top -l 1 -n 0 | awk '/PhysMem/{print $2" (wired "$4" compr "$6")"}')"
row "Takas (swap) GB" "$(N swap_gb)" "$(sysctl -n vm.swapusage | awk '{print $6" used"}')"
row "Bellek baskısı (1/2/4)" "$(N pressure)" "$(sort -u $T/press.txt | tr '\n' ' ')(sysctl, pencere içinde)"
row "Disk okuma+yazma MB/s" "$(python3 -c "print(round($(N disk_r_MBs)+$(N disk_w_MBs),2))")" "$(awk 'NR>3{s+=$3;n++} END{printf "%.2f (iostat disk0)", n?s*1.048576/n:0}' $T/iostat.txt)"
row "Ağ indirme kB/s" "$(N net_in_kBs)" "$(python3 -c "print(round(($IN1-$IN0)/$DT/1000,1), '(netstat en*)')")"
row "Ağ yükleme kB/s" "$(N net_out_kBs)" "$(python3 -c "print(round(($OUT1-$OUT0)/$DT/1000,1), '(netstat en*)')")"
row "Ekran kartı %" "$(N gpu)" "$(awk '{s+=$1;n++} END{printf "%.1f (ioreg, %d ölçüm ort.)", s/n, n}' $T/gpu.txt)"
python3 - "$T/batw.txt" "$(N power_series)" "$(N power)" > "$T/power.txt" <<'PY'
import sys, time
rows = [list(map(int, l.split())) for l in open(sys.argv[1]) if len(l.split()) == 4]
ups = [r for i, r in enumerate(rows) if i == 0 or r[0] != rows[i-1][0]]
ser = [tuple(map(float, p.split(":"))) for p in sys.argv[2].split()]
if len(ups) >= 3:  # ilk satır pencere başlamadan önceki okuma; iki yenileme arası karşılaştırılır
    a, b = ups[1], ups[-1]
    mine = [v for t, v in ser if a[0] < t <= b[0]]
    if mine and b[2] > a[2]:
        print(f"{sum(mine)/len(mine):.2f}|{(b[1]-a[1])/(b[2]-a[2])/1000:.2f} (birikimli sayaç, aynı {b[0]-a[0]} sn)"); sys.exit()
last = rows[-1] if rows else None
print(f"{sys.argv[3]}|" + (f"karşılaştırılamaz: tek okuma {last[3]/1000:.1f}, {time.time()-last[0]:.0f} sn önce (130 sn ile çalıştır)" if last else "okunamadı"))
PY
row "Güç W (sistem)" "$(cut -d'|' -f1 "$T/power.txt")" "$(cut -d'|' -f2 "$T/power.txt")"
row "Pil %" "$(N bat_pct)" "$(pmset -g batt | grep -o '[0-9]*%' | head -1) (pmset)"
row "Pil kalan/dolma dk" "$(N bat_minutes)" "$(pmset -g batt | grep -o '[0-9]*:[0-9]* remaining' | head -1) (pmset)"
row "Pil döngü" "$(N bat_cycles)" "$(ioreg -rn AppleSmartBattery | awk -F' = ' '/^ *"CycleCount"/{print $2" (ioreg)"}')"
row "Pil sağlığı %" "$(N bat_health) $(N bat_cond)" "$(system_profiler SPPowerDataType 2>/dev/null | awk -F': ' '/Maximum Capacity/{m=$2}/Condition/{c=$2} END{print m" "c" (Sistem Bilgisi)"}')"
row "Pil sıcaklığı °C" "$(N bat_temp)" "$(ioreg -rn AppleSmartBattery | awk -F' = ' '/"Temperature"/{printf "%.1f (ioreg)", $2/100}')"
row "Fan devir" "$(N fans)" "(yalnız SMC; Stats da aynı F0Ac)"
row "İşlemci °C" "$(N cpu_temp)" "Stats yöntemi: $(N cpu_keys)"
row "  · en sıcak nokta °C" "$(N hottest)" "aynı sensörlerin en yükseği (Stats Hottest CPU)"
row "Ekran kartı °C" "$(N gpu_temp)" "$(N gpu_keys | tr ',' '\n' | wc -l | tr -d ' ') Tg sensörü"
VOL=$(N vol | head -1)
row "Disk boş (Finder)" "$(echo "$VOL" | grep -o 'free=[0-9.]*GB')" "$(df -k / | awk 'NR==2{printf "df: %.1fGB (temizlenebilir hariç)", $4*1024/1e9}')"
row "Bluetooth pilleri" "$(N bt)" "$(ioreg -r -c AppleDeviceManagementHIDEventService 2>/dev/null | grep -c BatteryPercent) cihaz (ioreg)"
echo
echo "Kim yoruyor (Nabız, top akışı): $(N top_cpu)"
echo "Kim yoruyor (top, ayrı ölçüm):  $(top -l 2 -s 2 -n 5 -o cpu -stats command,cpu | tail -5 | awk '{c=$NF; $NF=""; printf "%s=%s;", $0, c}')"
echo "Bellek (Nabız):                 $(N top_mem)"
echo "Disk (Nabız):                   $(N top_disk)"
echo "Ağ (Nabız):                     $(N top_net)"
echo "Örnek sayısı: $(N samples), pencere ${DT%.*} sn"
rm -rf "$T"
