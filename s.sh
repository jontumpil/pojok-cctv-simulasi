#!/usr/bin/env bash
# Setup VPS proxy remote Pojok CCTV (DomaiNesia Lite 1GB, Ubuntu 24.04).
# Jalankan sebagai root di konsol VPS:  bash setup-vps.sh
# Hasil akhir mencetak TOKEN jembatan WSS. User tunnel tanpa password, hanya kunci.
set -euo pipefail
PUBKEY="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDhA8wz6OMiEoZ1a+/EBM0jzgUVqEbVP6Jn+CSV62AS5 hatch"

echo "==> Install paket..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq python3-websockets openssl ufw fail2ban >/dev/null

echo "==> Kunci SSH root..."
mkdir -p /root/.ssh && chmod 700 /root/.ssh
grep -qxF "$PUBKEY" /root/.ssh/authorized_keys 2>/dev/null || echo "$PUBKEY" >> /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys

echo "==> User tunnel (khusus reverse forwarding)..."
id tunnel >/dev/null 2>&1 || useradd -m -s /usr/sbin/nologin tunnel
# Tanpa password sama sekali: tunnel hanya kunci SSH per Mini PC.
usermod -p '*' tunnel

mkdir -p /etc/ssh/sshd_config.d
cat > /etc/ssh/sshd_config.d/70-proxy.conf <<'EOF'
# Dikelola setup-vps.sh - jangan edit manual, ubah di repo lalu jalankan ulang.
PasswordAuthentication no
PermitRootLogin prohibit-password
Match User tunnel
    PasswordAuthentication no
    AuthenticationMethods publickey
    AllowTcpForwarding remote
    PermitListen 22000-22999
    PermitTTY no
    X11Forwarding no
    AllowAgentForwarding no
EOF
sshd -t
# Verifikasi config EFEKTIF user tunnel, gagal keras bila melenceng
# (pelajaran 17-18 Des 2026: config drift membuat tunnel nyangkut password).
sshd -T -C user=tunnel,host=x,addr=1.2.3.4 | grep -qx 'passwordauthentication no' || { echo 'GAGAL: passwordauthentication tunnel bukan no'; exit 1; }
sshd -T -C user=tunnel,host=x,addr=1.2.3.4 | grep -qx 'authenticationmethods publickey' || { echo 'GAGAL: authenticationmethods tunnel bukan publickey'; exit 1; }
systemctl restart ssh

echo "==> Jembatan WSS 443 -> SSH..."
mkdir -p /etc/wss-ssh
[ -f /etc/wss-ssh/token ] || openssl rand -hex 24 > /etc/wss-ssh/token
chmod 600 /etc/wss-ssh/token
if [ ! -f /etc/wss-ssh/cert.pem ]; then
  openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout /etc/wss-ssh/key.pem -out /etc/wss-ssh/cert.pem \
    -subj "/CN=proxy-pojok" >/dev/null 2>&1
  chmod 600 /etc/wss-ssh/key.pem
fi
cat > /usr/local/bin/wss-ssh-server.py <<'PYEOF'
#!/usr/bin/env python3
import asyncio, ssl
import websockets
TOKEN = open('/etc/wss-ssh/token').read().strip()
async def handle(ws):
    if ws.request.headers.get('X-Token') != TOKEN:
        await ws.close(code=4401)
        return
    reader, writer = await asyncio.open_connection('127.0.0.1', 22)
    async def ws_to_tcp():
        try:
            async for msg in ws:
                writer.write(msg if isinstance(msg, bytes) else msg.encode())
                await writer.drain()
        except Exception:
            pass
        finally:
            writer.close()
    async def tcp_to_ws():
        try:
            while True:
                data = await reader.read(65536)
                if not data:
                    break
                await ws.send(data)
        except Exception:
            pass
        finally:
            await ws.close()
    await asyncio.gather(ws_to_tcp(), tcp_to_ws())
async def main():
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain('/etc/wss-ssh/cert.pem', '/etc/wss-ssh/key.pem')
    async with websockets.serve(handle, '0.0.0.0', 443, ssl=ctx, max_size=None):
        await asyncio.Future()
asyncio.run(main())
PYEOF
cat > /etc/systemd/system/wss-ssh.service <<'EOF'
[Unit]
Description=Jembatan WSS ke SSH (Paimin)
After=network-online.target ssh.service
[Service]
ExecStart=/usr/bin/python3 /usr/local/bin/wss-ssh-server.py
Restart=always
RestartSec=5
[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable --now wss-ssh fail2ban

echo "==> Firewall..."
ufw allow 22/tcp >/dev/null
ufw allow 443/tcp >/dev/null
ufw --force enable >/dev/null

echo
echo "============================================================"
echo "SETUP SELESAI. Foto/kirim baris ini ke Paimin:"
echo "TOKEN-WSS: $(cat /etc/wss-ssh/token)"
echo "============================================================"
