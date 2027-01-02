import socket, uuid, re, subprocess, sys, time
IP = sys.argv[1]
CODE = sys.argv[2]
PASSWD = sys.argv[3]
subprocess.run(["ping", "-c", "1", "-W", "2", IP], capture_output=True)
out = subprocess.run(["ip", "neigh", "show", IP], capture_output=True, text=True).stdout
m = re.search(r"([0-9a-fA-F:]{17})", out)
mac = m.group(1) if m else ""
print("MAC", mac, file=sys.stderr)
msg = ('<?xml version="1.0" encoding="utf-8"?><Probe><Uuid>%s</Uuid><MAC>%s</MAC>'
       '<Types>reset</Types><Code>%s</Code><Password>%s</Password></Probe>'
       % (str(uuid.uuid4()).upper(), mac, CODE, PASSWD)).encode()
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
try:
    s.bind(("", 37020))
except OSError:
    pass
s.settimeout(1)
bcast = ".".join(IP.split(".")[:3]) + ".255"
end = time.time() + 8
for dst in (bcast, "239.255.255.250", IP):
    s.sendto(msg, (dst, 37020))
while time.time() < end:
    try:
        data, addr = s.recvfrom(65535)
    except socket.timeout:
        s.sendto(msg, (IP, 37020))
        continue
    if addr[0] == IP and b"ProbeMatch" in data:
        print(data.decode("utf-8", "ignore")[:1000])
        break
else:
    print("TIDAK ADA BALASAN")
