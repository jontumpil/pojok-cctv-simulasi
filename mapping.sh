#!/usr/bin/env bash
# ============================================================
# MAPPING HTTP DVR + PORTAL - Mini PC SPPG (teknisi Budi)
# Bukan remote desktop. Halaman DVR/portal tampil sebagai HTML
# asli di Chrome Budi, diteruskan lewat Mini PC ini + tunnel
# ke server Budi. Terminal JANGAN ditutup selama sesi berjalan.
#
# Cara pakai:
#   wget pojokcctv.duckdns.org/mapping.sh && sudo bash mapping.sh <IP-DVR>
# Contoh:
#   wget pojokcctv.duckdns.org/mapping.sh && sudo bash mapping.sh 192.168.1.100
# Port web DVR bila bukan 80:
#   sudo bash mapping.sh 192.168.1.100 8080
#
# Cabut mapping kapan pun: sudo copot-mapping
# Hanya jalankan seizin Kepala SPPG / pemilik Mini PC.
# ============================================================
set -uo pipefail

PROXY_IP="116.212.75.217"
PORTAL_HOST="cctv-sipgn.bgn.go.id"
DVR_IP="${1:-}"
DVR_PORT="${2:-80}"

if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR: jalankan dengan sudo."
  exit 1
fi
if [ -z "${DVR_IP}" ]; then
  read -r -p "Alamat IP DVR/NVR: " DVR_IP
fi
if [ -z "${DVR_IP}" ]; then
  echo "ERROR: IP DVR kosong."
  exit 1
fi

echo "==> Menyiapkan kunci tunnel ..."
mkdir -p /root/.ssh && chmod 700 /root/.ssh
if [ ! -f /root/.ssh/id_tunnel ]; then
  ssh-keygen -t ed25519 -N '' -f /root/.ssh/id_tunnel -q
fi
if [ ! -f /root/.remote-port ]; then
  echo $((22000 + RANDOM % 1000)) > /root/.remote-port
fi
PORT="$(cat /root/.remote-port)"
DVR_TUNNEL_PORT=$((PORT + 1000))
PORTAL_TUNNEL_PORT=$((PORT + 2000))

cat > /usr/local/bin/copot-mapping <<'COPOT_EOF'
#!/usr/bin/env bash
set -uo pipefail
if [ "$(id -u)" -ne 0 ]; then echo "Jalankan: sudo copot-mapping"; exit 1; fi
pkill -f 'mapping-tunnel' 2>/dev/null || true
echo "SELESAI. Mapping DVR + portal sudah dicabut."
rm -f /usr/local/bin/copot-mapping
COPOT_EOF
chmod +x /usr/local/bin/copot-mapping

echo "============================================================"
echo "KODE PORT Mini PC ini: ${PORT}"
echo "IP DVR: ${DVR_IP}:${DVR_PORT}"
echo "KUNCI TUNNEL:"
cat /root/.ssh/id_tunnel.pub
echo
echo "Foto layar ini dan kirim ke Budi lewat WhatsApp."
echo "Tunggu sampai muncul tulisan MAPPING TERHUBUNG."
echo "JANGAN tutup terminal ini selama sesi berjalan."
echo "Cabut mapping kapan pun: sudo copot-mapping"
echo "============================================================"

pkill -f 'mapping-tunnel' 2>/dev/null || true
sleep 1

LOG="$(mktemp /tmp/mapping-tunnel.XXXXXX.log)"
STATUS_TERAKHIR=""
tampil_status() {
  if [ "$1" != "${STATUS_TERAKHIR}" ]; then
    STATUS_TERAKHIR="$1"
    echo "$1"
  fi
}
while true; do
  : > "${LOG}"
  ssh -N -T -v -i /root/.ssh/id_tunnel -o IdentitiesOnly=yes \
      -o BatchMode=yes -o PasswordAuthentication=no \
      -o KbdInteractiveAuthentication=no \
      -o StrictHostKeyChecking=accept-new \
      -o ConnectTimeout=15 \
      -o ServerAliveInterval=15 -o ServerAliveCountMax=3 \
      -o ExitOnForwardFailure=yes \
      -o "Tag=mapping-tunnel" \
      -R "${PORT}:localhost:22" \
      -R "${DVR_TUNNEL_PORT}:${DVR_IP}:${DVR_PORT}" \
      -R "${PORTAL_TUNNEL_PORT}:${PORTAL_HOST}:443" \
      "tunnel@${PROXY_IP}" 2>>"${LOG}" &
  SSH_PID=$!
  while kill -0 "${SSH_PID}" 2>/dev/null; do
    if [ "$(grep -c 'remote forward success' "${LOG}" 2>/dev/null || true)" -ge 3 ]; then
      tampil_status "MAPPING TERHUBUNG. Kode port: ${PORT}"
      break
    fi
    sleep 1
  done
  wait "${SSH_PID}" 2>/dev/null || true
  if grep -q "Permission denied" "${LOG}" 2>/dev/null; then
    tampil_status "Menunggu kunci didaftarkan Budi ... otomatis tersambung, jangan ditutup."
  elif grep -q "remote port forwarding failed" "${LOG}" 2>/dev/null; then
    tampil_status "Port sedang dipakai. Foto layar ini, kirim ke Budi."
  elif [ "${STATUS_TERAKHIR}" != "MAPPING TERHUBUNG. Kode port: ${PORT}" ]; then
    tampil_status "Server belum terjangkau / jaringan putus ... coba lagi otomatis."
  else
    STATUS_TERAKHIR=""
    echo "Mapping putus, menyambung ulang ..."
  fi
  sleep 10
done
