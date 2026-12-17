#!/usr/bin/env bash
# CEK LOKASI SPPG - satu perintah untuk orang lokasi.
# Hanya membaca: tidak mengubah setting apa pun.
# Hasil ringkas tampil di layar untuk difoto, lengkapnya di ~/hasil-cek.txt
set -u
OUT="$HOME/hasil-cek.txt"
exec > >(tee "$OUT") 2>&1

echo "=============================================="
echo "HASIL CEK LOKASI - foto layar ini kirim ke Budi"
echo "=============================================="
echo "Waktu    : $(date '+%d-%m-%Y %H:%M:%S')"
echo "Hostname : $(hostname)"

LAN_IP="$(ip -4 -o addr show scope global 2>/dev/null | awk '{print $4}' | head -1)"
echo "IP MiniPC: ${LAN_IP:-tidak ada}"
GW="$(ip route show default 2>/dev/null | awk '{print $3}' | head -1)"
echo "Gateway  : ${GW:-tidak ada}"

if ping -c1 -W2 8.8.8.8 >/dev/null 2>&1; then echo "Internet : OK"; else echo "Internet : TIDAK ADA"; fi

if command -v tailscale >/dev/null 2>&1; then
  TS_IP="$(tailscale ip -4 2>/dev/null | head -1)"
  echo "VPN BGN  : ${TS_IP:-belum terhubung}"
else
  echo "VPN BGN  : tailscale belum terpasang"
fi

for svc in onvif-agent cctv-agent; do
  if systemctl list-unit-files "$svc.service" >/dev/null 2>&1; then
    echo "Agent    : $svc $(systemctl is-active "$svc" 2>/dev/null)"
  fi
done

if [ -r /var/lib/onvif-agent/config.json ]; then
  CAMS="$(python3 -c 'import json,sys; d=json.load(open("/var/lib/onvif-agent/config.json")); c=d.get("cameras") or d.get("channels") or []; print(len(c))' 2>/dev/null || echo '?')"
  echo "Kamera di agent: $CAMS"
fi
if [ -r /var/lib/onvif-agent/recorder-scans.json ]; then
  echo "Scan recorder agent: ADA"
else
  echo "Scan recorder agent: belum ada"
fi

BASE="$(echo "${LAN_IP:-}" | cut -d. -f1-3)"
if [ -z "$BASE" ]; then echo "Jaringan LAN tidak ketemu, berhenti."; exit 0; fi

echo
echo "Scan jaringan $BASE.0/24, tunggu sekitar 1 menit..."
for i in $(seq 1 254); do ping -c1 -W1 "$BASE.$i" >/dev/null 2>&1 & done
wait

check_port() { timeout 1 bash -c "echo > /dev/tcp/$1/$2" 2>/dev/null; }

echo
echo "--- Perangkat yang ketemu ---"
FOUND=0
for ip in $(ip neigh show 2>/dev/null | awk '$NF ~ /REACHABLE|STALE|DELAY/ {print $1}' | grep "^$BASE\." | sort -t. -k4 -n -u); do
  [ "$ip" = "$(echo "$LAN_IP" | cut -d/ -f1)" ] && continue
  [ "$ip" = "$GW" ] && continue
  PORTS=""
  for p in 80 443 554 8000 8899 37777 34567; do
    check_port "$ip" "$p" && PORTS="$PORTS $p"
  done
  [ -z "$PORTS" ] && continue
  FOUND=$((FOUND+1))
  JENIS="perangkat lain"
  case " $PORTS " in *" 37777 "*) JENIS="DVR Dahua";; esac
  case " $PORTS " in *" 34567 "*) JENIS="kamera/DVR XMeye";; esac
  case " $PORTS " in *" 8000 "*) [ "$JENIS" = "perangkat lain" ] && JENIS="DVR/kamera Hikvision";; esac
  case " $PORTS " in *" 554 "*) [ "$JENIS" = "perangkat lain" ] && JENIS="kamera RTSP";; esac
  echo "$ip  port:$PORTS  -> $JENIS"
done
[ "$FOUND" -eq 0 ] && echo "Tidak ada DVR/kamera ketemu. Cek kabel LAN DVR dan kameranya."

echo
echo "=============================================="
echo "SELESAI. Foto layar ini, kirim ke Budi."
echo "Hasil lengkap tersimpan di: $OUT"
echo "=============================================="
