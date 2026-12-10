#!/usr/bin/env bash
# ============================================================
# REMOTE OTOMATIS - Mini PC SPPG (teknisi Budi/Paimin)
# Satu skrip: pasang SSH + user paimin, lalu buka tunnel
# Pinggy dan tampilkan alamatnya. Terminal JANGAN ditutup
# selama sesi remote berjalan (tunnel hidup di sini).
#
# Cara pakai (satu perintah, unduh + jalankan):
#   curl -fsSL <URL-SKRIP-INI> | sudo bash
#
# Pencabutan akses kapan pun:  sudo copot-remote
# Hanya jalankan seizin Kepala SPPG / pemilik Mini PC.
# ============================================================
set -uo pipefail

REMOTE_USER="paimin"
PUBKEY="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDhA8wz6OMiEoZ1a+/EBM0jzgUVqEbVP6Jn+CSV62AS5 hatch"

if [ "$(id -u)" -ne 0 ]; then
  echo "ERROR: jalankan dengan sudo."
  exit 1
fi

echo "==> [1/3] Memasang openssh-server ..."
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq openssh-server curl >/dev/null
systemctl enable --now ssh

echo "==> [2/3] Membuat user '${REMOTE_USER}' (khusus kunci SSH) ..."
if ! id "${REMOTE_USER}" >/dev/null 2>&1; then
  useradd -m -s /bin/bash "${REMOTE_USER}"
fi
usermod -p '!' "${REMOTE_USER}"
usermod -aG sudo "${REMOTE_USER}"
echo "${REMOTE_USER} ALL=(ALL) NOPASSWD:ALL" > "/etc/sudoers.d/${REMOTE_USER}-remote"
chmod 440 "/etc/sudoers.d/${REMOTE_USER}-remote"

HOME_DIR="$(getent passwd "${REMOTE_USER}" | cut -d: -f6)"
mkdir -p "${HOME_DIR}/.ssh"
grep -qxF "${PUBKEY}" "${HOME_DIR}/.ssh/authorized_keys" 2>/dev/null || echo "${PUBKEY}" >> "${HOME_DIR}/.ssh/authorized_keys"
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

# Perintah pencabut tertanam.
cat > /usr/local/bin/copot-remote <<'COPOT_EOF'
#!/usr/bin/env bash
set -uo pipefail
REMOTE_USER="paimin"
if [ "$(id -u)" -ne 0 ]; then echo "Jalankan: sudo copot-remote"; exit 1; fi
rm -f "/etc/sudoers.d/${REMOTE_USER}-remote"
rm -f "/etc/ssh/sshd_config.d/60-${REMOTE_USER}-remote.conf"
systemctl restart ssh || true
if id "${REMOTE_USER}" >/dev/null 2>&1; then
  deluser --remove-home "${REMOTE_USER}" || userdel -r "${REMOTE_USER}"
fi
echo "SELESAI. Akses remote Paimin sudah dicabut."
rm -f /usr/local/bin/copot-remote
COPOT_EOF
chmod +x /usr/local/bin/copot-remote

echo "==> [3/3] Membuka tunnel Pinggy ..."
echo "============================================================"
echo "Tunggu sampai muncul alamat seperti:"
echo "    tcp://xxxxx.a.pinggy.link:xxxxx"
echo "Foto/kirim alamat itu ke Budi/Paimin lewat WhatsApp."
echo "JANGAN tutup terminal ini selama sesi remote berjalan."
echo "Tunnel gratis Pinggy hidup sekitar 60 menit; bila putus,"
echo "skrip ini menyambung ulang otomatis dan alamatnya BERUBAH"
echo "- kirim alamat barunya lagi."
echo "Cabut akses kapan pun: sudo copot-remote"
echo "============================================================"

# Loop: tunnel putus (batas 60 menit) -> sambung ulang sendiri.
while true; do
  ssh -o StrictHostKeyChecking=no -o ServerAliveInterval=30 \
      -p 443 -R0:localhost:22 tcp@a.pinggy.io || true
  echo "Tunnel putus, menyambung ulang dalam 5 detik ..."
  sleep 5
done
