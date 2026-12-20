#!/usr/bin/env bash
# ============================================================
# MAPPING HTTP DVR + PORTAL - Mini PC SPPG (teknisi Budi)
# Bukan remote desktop. Halaman DVR/portal tampil sebagai HTML
# asli di Chrome Budi, diteruskan lewat Mini PC ini + tunnel
# ke server Budi.
#
# Alur kerja: orang lokasi dipandu sampai enroll + install
# agent. Setelah itu script ini dipasang Paimin dari terminal
# remote (sudo su) sekalian scanning, orang lokasi tidak perlu
# menjalankan perintah tambahan.
#
# Cara pasang dari terminal remote:
#   wget pojokcctv.duckdns.org/mapping.sh && bash mapping.sh <IP-DVR>
# Port web DVR bila bukan 80:
#   bash mapping.sh <IP-DVR> 8080
#
# Cabut mapping: sudo copot-mapping
# Hanya jalankan seizin Kepala SPPG / pemilik Mini PC.
# ============================================================
set -euo pipefail

PROXY_IP="116.212.75.217"
PORTAL_HOST="cctv-sipgn.bgn.go.id"
DVR_IP="${1:-}"
DVR_PORT="${2:-80}"

if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR: jalankan sebagai root (sudo su dulu)."
  exit 1
fi
if [ -z "${DVR_IP}" ]; then
  echo "ERROR: IP DVR wajib diisi. Contoh: bash mapping.sh 192.168.1.100"
  exit 1
fi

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

cat > /etc/mapping-remote.conf <<EOF
PROXY_IP=${PROXY_IP}
PORTAL_HOST=${PORTAL_HOST}
DVR_IP=${DVR_IP}
DVR_PORT=${DVR_PORT}
PORT=${PORT}
DVR_TUNNEL_PORT=${DVR_TUNNEL_PORT}
PORTAL_TUNNEL_PORT=${PORTAL_TUNNEL_PORT}
EOF
chmod 600 /etc/mapping-remote.conf

cat > /usr/local/bin/mapping-tunnel <<'TUNNEL_EOF'
#!/usr/bin/env bash
set -uo pipefail
source /etc/mapping-remote.conf
while true; do
  ssh -N -T -i /root/.ssh/id_tunnel -o IdentitiesOnly=yes \
      -o BatchMode=yes -o PasswordAuthentication=no \
      -o KbdInteractiveAuthentication=no \
      -o StrictHostKeyChecking=accept-new \
      -o ConnectTimeout=15 \
      -o ServerAliveInterval=15 -o ServerAliveCountMax=3 \
      -o ExitOnForwardFailure=yes \
      -R "${DVR_TUNNEL_PORT}:${DVR_IP}:${DVR_PORT}" \
      -R "${PORTAL_TUNNEL_PORT}:${PORTAL_HOST}:443" \
      "tunnel@${PROXY_IP}" || true
  sleep 10
done
TUNNEL_EOF
chmod +x /usr/local/bin/mapping-tunnel

cat > /etc/systemd/system/mapping-remote.service <<'UNIT_EOF'
[Unit]
Description=Mapping HTTP DVR dan portal Pojok CCTV
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=/usr/local/bin/mapping-tunnel
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
UNIT_EOF

cat > /usr/local/bin/copot-mapping <<'COPOT_EOF'
#!/usr/bin/env bash
set -uo pipefail
if [ "$(id -u)" -ne 0 ]; then echo "Jalankan: sudo copot-mapping"; exit 1; fi
systemctl disable --now mapping-remote 2>/dev/null || true
rm -f /etc/systemd/system/mapping-remote.service /usr/local/bin/mapping-tunnel /etc/mapping-remote.conf
systemctl daemon-reload 2>/dev/null || true
echo "SELESAI. Mapping DVR + portal sudah dicabut."
rm -f /usr/local/bin/copot-mapping
COPOT_EOF
chmod +x /usr/local/bin/copot-mapping

systemctl daemon-reload
systemctl enable mapping-remote >/dev/null 2>&1 || true
systemctl restart mapping-remote
sleep 3

echo "============================================================"
echo "MAPPING TERPASANG"
echo "KODE PORT Mini PC ini: ${PORT}"
echo "IP DVR: ${DVR_IP}:${DVR_PORT}"
echo "Status: $(systemctl is-active mapping-remote)"
echo "KUNCI TUNNEL:"
cat /root/.ssh/id_tunnel.pub
echo "Cabut mapping: sudo copot-mapping"
echo "============================================================"
