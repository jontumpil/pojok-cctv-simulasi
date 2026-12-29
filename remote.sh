#!/usr/bin/env bash
# ============================================================
# REMOTE OTOMATIS - Mini PC SPPG (teknisi Budi)
# Satu skrip: pasang SSH + user remote, lalu buka tunnel
# keluar ke server proxy Budi dan tampilkan KODE PORT-nya.
# Terminal JANGAN ditutup selama sesi remote berjalan.
#
# Cara pakai (satu perintah, unduh + jalankan):
#   wget pojokcctv.duckdns.org/remote.sh && sudo bash remote.sh
#
# Pencabutan akses kapan pun:  sudo copot-remote
# Hanya jalankan seizin Kepala SPPG / pemilik Mini PC.
# ============================================================
set -uo pipefail

REMOTE_USER="paimin"
PUBKEY="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDhA8wz6OMiEoZ1a+/EBM0jzgUVqEbVP6Jn+CSV62AS5 hatch"
# Kunci Claude (pendamping Budi di VPS), ditanam 23 Des 2026 atas izin Budi.
PUBKEY_CLAUDE="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILJEmqwrzcygMSkp20nM79y8hBq6l+gLH194IBTS2WFG claude-sppg-remote"
# Kunci HP Budi sendiri (Termux), ditanam 24 Des 2026 atas izin Budi.
PUBKEY_BUDI="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFtBAkBWSdshNe9fnBmo+WqJnK5c47F1d6E/l8a8vbMi budi-termux"
# Kunci laptop Mas Aris (pendamping Budi), ditanam permanen 28 Des 2026 atas izin Budi.
PUBKEY_ARIS="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIForgXpHjYB0sCcAo+hYz2Z3EHdHEYaMr68syRIFjJFu aris-laptop"
PROXY_IP="116.212.75.217"
# Auto-daftar key tunnel (29 Des 2026): Mini PC mendaftarkan key-nya
# sendiri ke VPS, orang lokasi cukup kirim KODE PORT ke Budi.
DAFTAR_URL="https://116.212.75.217.sslip.io:8543/daftar-remote"
DAFTAR_TOKEN="360ea9c3f37a4b4a65831873f77da8b6ab2727fc56ce8e99"

if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR: jalankan dengan sudo."
  exit 1
fi

echo "==> [1/3] Menyiapkan openssh-server ..."
if dpkg -s openssh-server >/dev/null 2>&1 && command -v curl >/dev/null 2>&1; then
  echo "openssh-server dan curl sudah terpasang, lewati apt."
else
  apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq openssh-server curl >/dev/null
fi
systemctl enable --now ssh

echo "==> [2/3] Membuat user remote (khusus kunci SSH) ..."
if ! id "${REMOTE_USER}" >/dev/null 2>&1; then
  useradd -m -s /bin/bash "${REMOTE_USER}"
fi
usermod -p '*' "${REMOTE_USER}"
usermod -aG sudo "${REMOTE_USER}"
echo "${REMOTE_USER} ALL=(ALL) NOPASSWD:ALL" > "/etc/sudoers.d/${REMOTE_USER}-remote"
chmod 440 "/etc/sudoers.d/${REMOTE_USER}-remote"

HOME_DIR="$(getent passwd "${REMOTE_USER}" | cut -d: -f6)"
mkdir -p "${HOME_DIR}/.ssh"
grep -qxF "${PUBKEY}" "${HOME_DIR}/.ssh/authorized_keys" 2>/dev/null || echo "${PUBKEY}" >> "${HOME_DIR}/.ssh/authorized_keys"
grep -qxF "${PUBKEY_CLAUDE}" "${HOME_DIR}/.ssh/authorized_keys" 2>/dev/null || echo "${PUBKEY_CLAUDE}" >> "${HOME_DIR}/.ssh/authorized_keys"
grep -qxF "${PUBKEY_BUDI}" "${HOME_DIR}/.ssh/authorized_keys" 2>/dev/null || echo "${PUBKEY_BUDI}" >> "${HOME_DIR}/.ssh/authorized_keys"
grep -qxF "${PUBKEY_ARIS}" "${HOME_DIR}/.ssh/authorized_keys" 2>/dev/null || echo "${PUBKEY_ARIS}" >> "${HOME_DIR}/.ssh/authorized_keys"
chmod 700 "${HOME_DIR}/.ssh"
chmod 600 "${HOME_DIR}/.ssh/authorized_keys"
chown -R "${REMOTE_USER}:${REMOTE_USER}" "${HOME_DIR}/.ssh"

mkdir -p /etc/ssh/sshd_config.d
cat > "/etc/ssh/sshd_config.d/60-${REMOTE_USER}-remote.conf" <<EOF
Match User ${REMOTE_USER}
    PubkeyAuthentication yes
    AuthenticationMethods publickey
EOF
systemctl restart ssh

# Kunci tunnel Mini PC ini (dibuat sekali, dipakai ulang).
mkdir -p /root/.ssh && chmod 700 /root/.ssh
if [ ! -f /root/.ssh/id_tunnel ]; then
  ssh-keygen -t ed25519 -N '' -f /root/.ssh/id_tunnel -q
fi
# Kode port tetap per Mini PC (22000-22999).
if [ ! -f /root/.remote-port ]; then
  echo $((22000 + RANDOM % 1000)) > /root/.remote-port
fi
PORT="$(cat /root/.remote-port)"

# Perintah pencabut tertanam.
cat > /usr/local/bin/copot-remote <<'COPOT_EOF'
#!/usr/bin/env bash
set -uo pipefail
REMOTE_USER="paimin"
if [ "$(id -u)" -ne 0 ]; then echo "Jalankan: sudo copot-remote"; exit 1; fi
pkill -f 'id_tunnel' 2>/dev/null || true
rm -f "/etc/sudoers.d/${REMOTE_USER}-remote"
rm -f "/etc/ssh/sshd_config.d/60-${REMOTE_USER}-remote.conf"
systemctl restart ssh || true
if id "${REMOTE_USER}" >/dev/null 2>&1; then
  deluser --remove-home "${REMOTE_USER}" || userdel -r "${REMOTE_USER}"
fi
echo "SELESAI. Akses remote sudah dicabut."
rm -f /usr/local/bin/copot-remote
COPOT_EOF
chmod +x /usr/local/bin/copot-remote

echo "==> [3/3] Mendaftarkan kunci tunnel + membuka tunnel ..."
# Auto-daftar: kirim port + kunci publik ke VPS (retry; bila port
# bentrok dengan Mini PC lain, ganti kode port lalu daftar ulang).
DAFTAR_OK=0
for putaran in 1 2 3 4 5; do
  for coba in 1 2 3; do
    HTTP="$(curl -sS --max-time 15 -o /tmp/daftar-remote.out -w '%{http_code}' \
      -H "X-Daftar-Token: ${DAFTAR_TOKEN}" \
      --data-urlencode "port=${PORT}" \
      --data-urlencode "key=$(cat /root/.ssh/id_tunnel.pub)" \
      "${DAFTAR_URL}" 2>/dev/null || echo 000)"
    [ "${HTTP}" = "200" ] && { DAFTAR_OK=1; break; }
    [ "${HTTP}" = "409" ] && break
    sleep 3
  done
  [ "${DAFTAR_OK}" = "1" ] && break
  if [ "${HTTP}" = "409" ]; then
    PORT=$((22000 + RANDOM % 1000))
    echo "${PORT}" > /root/.remote-port
    echo "Kode port bentrok, ganti ke ${PORT} ..."
    continue
  fi
  break
done

echo "============================================================"
echo
echo "        KODE PORT:  ${PORT}"
echo
if [ "${DAFTAR_OK}" = "1" ]; then
  echo "Kirim KODE PORT di atas ke Budi lewat WhatsApp."
else
  echo "Auto-daftar gagal. Foto layar ini dan kirim ke Budi,"
  echo "termasuk KUNCI TUNNEL di bawah ini:"
  cat /root/.ssh/id_tunnel.pub
  echo
fi
echo "Tunggu sampai muncul tulisan TUNNEL TERHUBUNG."
echo "JANGAN tutup terminal ini selama sesi remote berjalan."
echo "Cabut akses kapan pun: sudo copot-remote"
echo "============================================================"

# Matikan tunnel lama bila script dijalankan ulang (port tidak dobel).
pkill -f 'id_tunnel' 2>/dev/null || true
sleep 1

# SSH lokal wajib dengar di port 22 (pelajaran Radja: port 2274 = tunnel nyasar).
if ! (exec 3<>/dev/tcp/127.0.0.1/22) 2>/dev/null; then
  echo "PERINGATAN: SSH Mini PC ini tidak dengar di port 22."
  echo "Foto layar ini dan kirim ke Budi."
fi

# Loop: sambung ulang otomatis bila putus / kunci belum didaftarkan.
# BatchMode + tanpa password: TIDAK PERNAH nyangkut minta password
# (pelajaran Zack 17 Des: setting VPS kunci+password membuat tunnel
# menggantung di prompt). Status TERHUBUNG hanya tampil setelah server
# benar-benar menerima forward ("remote forward success"), bukan
# sekadar proses ssh masih hidup.
LOG="$(mktemp /tmp/tunnel-remote.XXXXXX.log)"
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
      -R "127.0.0.1:${PORT}:localhost:22" "tunnel@${PROXY_IP}" 2>>"${LOG}" &
  SSH_PID=$!
  while kill -0 "${SSH_PID}" 2>/dev/null; do
    if grep -q "remote forward success" "${LOG}" 2>/dev/null; then
      tampil_status "TUNNEL TERHUBUNG. Kode port: ${PORT}"
      break
    fi
    sleep 1
  done
  wait "${SSH_PID}" 2>/dev/null || true
  if grep -q "Permission denied" "${LOG}" 2>/dev/null; then
    tampil_status "Kunci belum terdaftar / ditolak server ... coba lagi otomatis, jangan ditutup. Bila lama, foto layar kirim ke Budi."
  elif grep -q "remote port forwarding failed" "${LOG}" 2>/dev/null; then
    tampil_status "Port ${PORT} sedang dipakai. Foto layar ini, kirim ke Budi."
  elif [ "${STATUS_TERAKHIR}" != "TUNNEL TERHUBUNG. Kode port: ${PORT}" ]; then
    tampil_status "Server belum terjangkau / jaringan putus ... coba lagi otomatis."
  else
    STATUS_TERAKHIR=""
    echo "Tunnel putus, menyambung ulang ..."
  fi
  sleep 10
done
