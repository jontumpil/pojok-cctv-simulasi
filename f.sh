#!/bin/bash
# Perbaikan jembatan WSS: kompatibel websockets lama & baru.
set -e
cat > /usr/local/bin/wss-ssh-server.py <<'PYEOF'
#!/usr/bin/env python3
import asyncio, ssl
import websockets

TOKEN = open('/etc/wss-ssh/token').read().strip()

def headers_of(ws):
    req = getattr(ws, 'request', None)
    if req is not None and getattr(req, 'headers', None) is not None:
        return req.headers
    return getattr(ws, 'request_headers', {})

async def handle(ws, path=None):
    if headers_of(ws).get('X-Token') != TOKEN:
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
chmod +x /usr/local/bin/wss-ssh-server.py
systemctl restart ssh wss-ssh
sleep 1
systemctl is-active ssh wss-ssh
echo PERBAIKAN-SELESAI
