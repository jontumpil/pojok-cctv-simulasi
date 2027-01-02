import socket, uuid, re, subprocess, sys, time
IP = sys.argv[1] if len(sys.argv) > 1 else "192.168.1.8"
mac = ""
subprocess.run(["ping", "-c", "1", "-W", "2", IP], capture_output=True)
out = subprocess.run(["ip", "neigh", "show", IP], capture_output=True, text=True).stdout
m = re.search(r"([0-9a-fA-F:]{17})", out)
if m:
    mac = m.group(1)
print("MAC", mac, file=sys.stderr)
bcast = ".".join(IP.split(".")[:3]) + ".255"

def probe(types, wait=6):
    msg = ('<?xml version="1.0" encoding="utf-8"?><Probe><Uuid>%s</Uuid><MAC>%s</MAC><Types>%s</Types></Probe>'
           % (str(uuid.uuid4()).upper(), mac, types)).encode()
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        s.bind(("", 37020))
    except OSError:
        pass
    s.settimeout(1)
    end = time.time() + wait
    for dst in (bcast, "239.255.255.250", IP):
        s.sendto(msg, (dst, 37020))
    while time.time() < end:
        try:
            data, addr = s.recvfrom(65535)
        except socket.timeout:
            s.sendto(msg, (bcast, 37020))
            continue
        if addr[0] == IP and b"ProbeMatch" in data:
            return data.decode("utf-8", "ignore")
    return ""

inq = probe("inquiry")
print("INQUIRY", inq[:800], file=sys.stderr)
enc = probe("getencryptstring")
print("ENCRAW", enc[:800], file=sys.stderr)
code2 = probe("getcode")
print("CODERAW", code2[:800], file=sys.stderr)
sn = re.search(r"<DeviceSN>([^<]+)</DeviceSN>", inq)
code = re.search(r"<Code>([^<]+)</Code>", enc) or re.search(r"(AwAA[A-Za-z0-9+/=]+)", enc)
short = re.search(r"<Code>([^<]+)</Code>", code2)
if sn and code:
    print("XMLDATA <data>" + code.group(1) + "-" + sn.group(1) + "</data>")
if short:
    print("KODEFITUR " + short.group(1))
if not (sn and code) and not short:
    print("GAGAL sn=%s code=%s" % (bool(sn), bool(code)))
