#!/usr/bin/env python3
"""Menu setting DVR SPPG dari terminal Mini PC.

Merek yang didukung:
- Hikvision / HiLook: cek + matikan Stream Encryption, ubah codec H.264.
- Dahua: cek codec/SmartEncode, ubah codec H.264 + SmartEncode mati.
  Security A/V Dahua tetap dicek dari menu DVR/web.
- Tiandy: panduan menu manual saja.

Keselamatan:
- Login manual DVR harus sudah terbukti sebelum script ini dijalankan.
- Auth hanya dites sekali; HTTP 401 = berhenti total (risiko lockout).
- Config dibackup dulu (izin file 600, nilai rahasia disamarkan).
- Setting selalu mulai 1 channel tes, dibaca ulang, baru boleh semua.
- Password DVR hanya di memori, tidak ditulis ke file/log.
"""
import getpass
import os
import re
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request
import xml.etree.ElementTree as ET
from datetime import datetime


def samarkan(teks):
    """Samarkan nilai rahasia sebelum config disimpan sebagai backup."""
    teks = re.sub(
        r"(<[^>]*(?:verificationCode|password|passwd)[^>]*>)[^<]*(</[^>]+>)",
        r"\1***\2", teks, flags=re.I)
    teks = re.sub(
        r"(?im)^([^=\n]*(?:password|passwd)[^=\n]*=).*$", r"\1***", teks)
    return teks


def ganti_elemen_xml(xml, nama, nilai):
    pola = re.compile(r"(<" + re.escape(nama) + r"(?:\s[^>]*)?>)[^<]*(</"
                      + re.escape(nama) + r">)", re.I)
    baru, jumlah = pola.subn(r"\g<1>" + nilai + r"\g<2>", xml, count=1)
    return baru, jumlah


def matikan_smart_codec_xml(xml):
    """Matikan <smartCodec><enabled> bila elemennya ada."""
    pola = re.compile(
        r"(<smartCodec(?:\s[^>]*)?>.*?<enabled(?:\s[^>]*)?>)[^<]*"
        r"(</enabled>.*?</smartCodec>)", re.I | re.S)
    baru, jumlah = pola.subn(r"\g<1>false\g<2>", xml, count=1)
    return baru, jumlah


def teks_elemen(elem, nama):
    for anak in elem.iter():
        if anak.tag.rsplit("}", 1)[-1].lower() == nama.lower():
            return (anak.text or "").strip()
    return ""


class KlienDVR:
    def __init__(self, host, port, user, passwd):
        self.base = f"http://{host}:{port}"
        mgr = urllib.request.HTTPPasswordMgrWithDefaultRealm()
        mgr.add_password(None, self.base + "/", user, passwd)
        self.opener = urllib.request.build_opener(
            urllib.request.HTTPDigestAuthHandler(mgr))

    def minta(self, path, method="GET", data=None):
        req = urllib.request.Request(
            self.base + path, data=data, method=method,
            headers={"User-Agent": "setting-dvr-budi",
                     "Content-Type": "application/xml"})
        with self.opener.open(req, timeout=15) as resp:
            return resp.status, resp.read().decode("utf-8", "replace")


class MenuSetting:
    def __init__(self):
        self.merek = ""
        self.klien = None
        self.folder_backup = ""
        self.jumlah_channel = 0
        self.tes_lolos = False
        self.hasil_terakhir = {}

    # ---------- util ----------
    def backup(self, nama, isi):
        if not self.folder_backup:
            cap = datetime.now().strftime("%Y%m%d-%H%M%S")
            self.folder_backup = os.path.expanduser(
                f"~/backup-dvr-{cap}")
            os.makedirs(self.folder_backup, mode=0o700, exist_ok=True)
        path = os.path.join(self.folder_backup, nama)
        with open(path, "w") as f:
            f.write(samarkan(isi))
        os.chmod(path, 0o600)
        return path

    def tanya_ya(self, pertanyaan):
        return input(pertanyaan + " [y/n]: ").strip().lower() == "y"

    # ---------- Hikvision / HiLook ----------
    def hik_cek(self, tampil=True):
        hasil = {"encryption": None, "channels": {}}
        try:
            _, ezviz = self.klien.minta("/ISAPI/System/Network/EZVIZ")
            self.backup("hikvision-ezviz.xml", ezviz)
            m = re.search(r"<streamEncrypteEnabled>\s*([^<]+)\s*</",
                          ezviz, re.I)
            if m:
                hasil["encryption"] = m.group(1).strip().lower() == "true"
        except Exception as e:
            if tampil:
                print(f"Encryption: tidak terbaca dari terminal ({e}). "
                      "Cek menu Network > Advanced Settings.")
        _, daftar = self.klien.minta("/ISAPI/Streaming/channels")
        self.backup("hikvision-streaming-channels.xml", daftar)
        akar = ET.fromstring(daftar)
        for ch in akar.iter():
            if ch.tag.rsplit("}", 1)[-1] != "StreamingChannel":
                continue
            cid = teks_elemen(ch, "id")
            if not cid.isdigit():
                continue
            hasil["channels"][int(cid)] = {
                "codec": teks_elemen(ch, "videoCodecType"),
                "smart": teks_elemen(ch, "enabled"),
            }
        if hasil["channels"]:
            self.jumlah_channel = max(
                self.jumlah_channel,
                max(cid // 100 for cid in hasil["channels"]))
        try:
            _, net = self.klien.minta("/ISAPI/System/Network/interfaces")
            self.backup("hikvision-network.xml", net)
            m = re.search(r"<dhcpMode>\s*([^<]+)\s*</", net, re.I)
            if not m:
                m = re.search(r"<enabled>\s*(true|false)\s*</enabled>\s*<ipAddress>", net, re.I)
            hasil["dhcp"] = (m.group(1).strip().lower() in ("true","dynamic","auto")) if m else None
        except Exception:
            hasil["dhcp"] = None
        self.hasil_terakhir = hasil
        if tampil:
            enc = hasil["encryption"]
            print("Stream Encryption:",
                  "MENYALA (harus dimatikan)" if enc else
                  "mati" if enc is False else "tidak terbaca")
            for cid in sorted(hasil["channels"]):
                d = hasil["channels"][cid]
                jenis = "main" if cid % 100 == 1 else "sub"
                print(f"  channel {cid // 100} {jenis}: "
                      f"codec={d['codec'] or '?'}")
        return hasil

    def hik_setting_channel(self, channel):
        # Encryption dulu, sekali saja.
        try:
            _, ezviz = self.klien.minta("/ISAPI/System/Network/EZVIZ")
            self.backup("hikvision-ezviz-sebelum-setting.xml", ezviz)
            baru, jumlah = ganti_elemen_xml(
                ezviz, "streamEncrypteEnabled", "false")
            if jumlah and baru != ezviz:
                self.klien.minta("/ISAPI/System/Network/EZVIZ",
                                 method="PUT", data=baru.encode())
                print("Stream Encryption dimatikan.")
            elif jumlah:
                print("Stream Encryption sudah mati.")
            else:
                print("Elemen encryption tidak ketemu; cek menu manual.")
        except Exception as e:
            print(f"Encryption gagal diubah dari terminal: {e}")
            print("Matikan dari menu DVR/web dulu, baru ulangi.")
            return False
        for akhir in (1, 2):
            cid = channel * 100 + akhir
            try:
                _, xml = self.klien.minta(f"/ISAPI/Streaming/channels/{cid}")
            except Exception as e:
                print(f"Channel {channel} {'main' if akhir == 1 else 'sub'}"
                      f" tidak terbaca: {e}")
                return False
            self.backup(f"hikvision-channel-{cid}-sebelum.xml", xml)
            baru, jumlah = ganti_elemen_xml(xml, "videoCodecType", "H.264")
            if not jumlah:
                print(f"Channel {cid}: elemen codec tidak ketemu, berhenti.")
                return False
            baru, _ = matikan_smart_codec_xml(baru)
            if baru != xml:
                self.klien.minta(f"/ISAPI/Streaming/channels/{cid}",
                                 method="PUT", data=baru.encode())
            _, ulang = self.klien.minta(f"/ISAPI/Streaming/channels/{cid}")
            codec = ""
            try:
                codec = teks_elemen(ET.fromstring(ulang), "videoCodecType")
            except ET.ParseError:
                pass
            print(f"  channel {channel} "
                  f"{'main' if akhir == 1 else 'sub'}: codec={codec or '?'}")
            if codec.upper() != "H.264":
                print("Baca ulang BELUM H.264, berhenti.")
                return False
        return True

    # ---------- Dahua ----------
    def dahua_ambil(self, nama):
        _, isi = self.klien.minta(
            f"/cgi-bin/configManager.cgi?action=getConfig&name={nama}")
        self.backup(f"dahua-{nama}.txt", isi)
        return isi

    @staticmethod
    def dahua_parse_codec(enc):
        pola = re.compile(
            r"Encode\[(\d+)\]\.(MainFormat|ExtraFormat)\[(\d+)\]"
            r"\.Video\.Compression=(.+)")
        hasil = {}
        for ch, kind, idx, val in pola.findall(enc):
            hasil.setdefault(int(ch) + 1, []).append(
                (kind, int(idx), val.strip()))
        return hasil

    def dahua_cek(self, tampil=True):
        enc = self.dahua_ambil("Encode")
        smart = self.dahua_ambil("SmartEncode")
        network = self.dahua_ambil("Network")
        self.dahua_ambil("RTSP")
        codec = self.dahua_parse_codec(enc)
        if codec:
            self.jumlah_channel = max(self.jumlah_channel, max(codec))
        smart_on = sorted({int(x) + 1 for x in re.findall(
            r"SmartEncode\[(\d+)\]\.Enable=true", smart)})
        if tampil:
            print("Security A/V Dahua: cek menu SECURITY > A/V Encryption, "
                  "Private Protocol + RTSP over TLS harus mati.")
            print("SmartEncode menyala di channel:",
                  ", ".join(map(str, smart_on)) if smart_on else "tidak ada")
            for ch in sorted(codec):
                ringkas = ", ".join(
                    f"{k}[{i}]={v}" for k, i, v in codec[ch]
                    if k == "MainFormat" and i == 0 or
                    k == "ExtraFormat" and i == 0)
                print(f"  channel {ch}: {ringkas}")
        m = re.search(r"DhcpEnable=(true|false)", network, re.I)
        hasil = {"codec": codec, "smart_on": smart_on,
                 "dhcp": (m.group(1).lower() == "true") if m else None}
        self.hasil_terakhir = hasil
        return hasil

    def dahua_set(self, key, nilai):
        q = urllib.parse.quote(key, safe="[]")
        _, body = self.klien.minta(
            f"/cgi-bin/configManager.cgi?action=setConfig&{q}={nilai}")
        return "OK" in body.upper(), body.strip()[:160]

    def dahua_setting_channel(self, channel):
        idx = channel - 1
        ok, body = self.dahua_set(f"SmartEncode[{idx}].Enable", "false")
        if not ok:
            print(f"SmartEncode channel {channel} gagal dimatikan: {body}")
            print("Set strategi General/Smart mati dari menu DVR dulu.")
            return False
        keys = [f"Encode[{idx}].MainFormat[{i}].Video.Compression"
                for i in range(3)]
        keys.append(f"Encode[{idx}].ExtraFormat[0].Video.Compression")
        for key in keys:
            ok, body = self.dahua_set(key, "H.264")
            if not ok:
                print(f"GAGAL {key}: {body}")
                return False
        hasil = self.dahua_cek(tampil=False)
        buruk = [f"{k}[{i}]={v}" for k, i, v in
                 hasil["codec"].get(channel, [])
                 if v.upper() != "H.264" and
                 (k == "ExtraFormat" and i == 0 or k == "MainFormat")]
        if buruk or channel in hasil["smart_on"]:
            print(f"Baca ulang channel {channel} belum beres: "
                  + ", ".join(buruk or ["SmartEncode masih menyala"]))
            return False
        print(f"  channel {channel}: H.264 main+sub, SmartEncode mati "
              "(terverifikasi baca ulang).")
        return True

    # ---------- umum ----------
    def cek(self):
        if self.merek == "hikvision":
            return self.hik_cek()
        return self.dahua_cek()

    def setting_channel(self, channel):
        if self.merek == "hikvision":
            return self.hik_setting_channel(channel)
        return self.dahua_setting_channel(channel)

    def tampil_hasil(self):
        """Ringkasan satu baris per item: sudah/belum/tidak_terbaca."""
        h = self.hasil_terakhir or {}
        if self.merek == "hikvision":
            chans = h.get("channels", {})
            codec_ok = bool(chans) and all(
                (d.get("codec") or "").upper() == "H.264"
                for d in chans.values())
            enc = h.get("encryption")
            enc_txt = "sudah" if enc is False else "belum" if enc else "tidak_terbaca"
        else:
            codec = h.get("codec", {})
            vals = [v for lst in codec.values() for k, i, v in lst
                    if k == "MainFormat" or (k == "ExtraFormat" and i == 0)]
            codec_ok = bool(vals) and all(v.upper() == "H.264" for v in vals) \
                and not h.get("smart_on")
            enc_txt = "cek_manual"
        dhcp = h.get("dhcp")
        dhcp_txt = "belum" if dhcp else "sudah" if dhcp is False else "tidak_terbaca"
        print("=== RESULT ===")
        print(f"codec={'sudah' if codec_ok else 'belum'}")
        print(f"encryption={enc_txt}")
        print(f"dhcp={dhcp_txt}")
        print("==============")

    def cek_agen(self):
        for svc in ("onvif-agent", "tailscaled"):
            try:
                out = subprocess.run(
                    ["systemctl", "is-active", svc],
                    capture_output=True, text=True, timeout=10)
                print(f"{svc}: {out.stdout.strip() or 'tidak diketahui'}")
            except Exception as e:
                print(f"{svc}: gagal dicek ({e})")
        try:
            out = subprocess.run(
                ["sudo", "-n", "journalctl", "-u", "onvif-agent",
                 "-n", "80", "--no-pager"],
                capture_output=True, text=True, timeout=15)
            baris = [b for b in out.stdout.splitlines()
                     if any(k in b for k in
                            ("stored", "cached", "429", "auth_failed",
                             "error", "Error"))]
            print("Log agen (baris penting terakhir):")
            for b in baris[-15:]:
                print(" ", b[-180:])
            if not baris:
                print("  (belum ada stored/cached/error di 80 baris terakhir)")
        except Exception as e:
            print(f"Log agen gagal dibaca: {e}")

    def mulai(self):
        print("=== MENU SETTING DVR ===")
        print("1. Hikvision / HiLook")
        print("2. Dahua")
        print("3. Tiandy (panduan manual)")
        pilih = input("Pilih merek [1/2/3]: ").strip()
        if pilih == "3":
            print("\nTiandy setting dari monitor/web DVR:")
            print("Channel > Stream Setting > Video Encoding main+sub "
                  "H.264, S+ mati, Copy to All, Copy, Apply.")
            print("Alamat portal: /1/1, /2/1, /3/1, dan seterusnya.")
            return 0
        if pilih not in ("1", "2"):
            print("Pilihan tidak dikenal, berhenti.")
            return 2
        self.merek = "hikvision" if pilih == "1" else "dahua"
        if not self.tanya_ya("Login manual DVR sudah terbukti masuk?"):
            print("Login manual dulu sampai terbukti, baru jalankan lagi. "
                  "Password jangan ditebak.")
            return 2
        host = input("IP DVR/NVR: ").strip()
        if not re.fullmatch(r"[A-Za-z0-9.\-]+", host):
            print("IP tidak valid, berhenti.")
            return 2
        port = input("Port web DVR [80]: ").strip() or "80"
        if not port.isdigit():
            print("Port tidak valid, berhenti.")
            return 2
        user = input("Username DVR [admin]: ").strip() or "admin"
        passwd = getpass.getpass("Password DVR (tidak tampil): ")
        if not passwd:
            print("Password kosong, berhenti.")
            return 2
        self.klien = KlienDVR(host, port, user, passwd)
        tes = ("/ISAPI/System/deviceInfo" if self.merek == "hikvision"
               else "/cgi-bin/magicBox.cgi?action=getSoftwareVersion")
        try:
            status, body = self.klien.minta(tes)
        except urllib.error.HTTPError as e:
            print(f"TES AUTH GAGAL: HTTP {e.code}. BERHENTI, jangan coba "
                  "lagi (risiko lockout). Cek login manual dulu.")
            return 1
        except Exception as e:
            print(f"DVR tidak terjangkau di {host}:{port}: {e}")
            return 1
        print(f"Auth OK (HTTP {status}).")
        self.backup("info-perangkat.txt", body)
        self.cek()
        self.tampil_hasil()
        print(f"Backup tersimpan di {self.folder_backup} "
              "(jangan dikirim ke siapa pun).")
        while True:
            print("\n--- Menu ---")
            print("1. Cek security + codec saja")
            print("2. Setting 1 channel tes")
            print("3. Setting semua channel")
            print("4. Cek agen BGN + log")
            print("0. Keluar")
            menu = input("Pilih menu: ").strip()
            if menu == "0":
                print("Selesai. Jangan lupa verifikasi gambar di portal.")
                return 0
            if menu == "1":
                self.cek()
                self.tampil_hasil()
            elif menu == "2":
                ch = input("Channel tes [1]: ").strip() or "1"
                if not ch.isdigit() or int(ch) < 1:
                    print("Channel tidak valid.")
                    continue
                if input("Ketik SETTING untuk lanjut: ").strip() != "SETTING":
                    print("Dibatalkan.")
                    continue
                self.tes_lolos = self.setting_channel(int(ch))
                self.cek()
                self.tampil_hasil()
                if self.tes_lolos:
                    print("Channel tes beres. Cek gambarnya di portal dulu "
                          "sebelum setting semua channel.")
            elif menu == "3":
                if not self.tes_lolos:
                    print("Setting 1 channel tes dulu sampai lolos.")
                    continue
                if not self.tanya_ya("Gambar channel tes sudah masuk portal?"):
                    print("Tunggu gambar tes masuk dulu.")
                    continue
                jumlah = input(
                    f"Jumlah channel [{self.jumlah_channel or 10}]: "
                ).strip()
                total = int(jumlah) if jumlah.isdigit() else \
                    (self.jumlah_channel or 10)
                if input(f"Ketik SEMUA untuk setting {total} channel: "
                         ).strip() != "SEMUA":
                    print("Dibatalkan.")
                    continue
                for ch in range(1, total + 1):
                    print(f"Channel {ch}/{total}...")
                    if not self.setting_channel(ch):
                        print(f"Berhenti di channel {ch}. "
                              "Channel berikutnya tidak diubah.")
                        break
                else:
                    print("Semua channel selesai. Cek portal + label "
                          "10 ruangan, lalu log agen harus stored.")
                    self.cek()
                    self.tampil_hasil()
            elif menu == "4":
                self.cek_agen()
            else:
                print("Menu tidak dikenal.")


if __name__ == "__main__":
    try:
        sys.exit(MenuSetting().mulai())
    except KeyboardInterrupt:
        print("\nDihentikan.")
        sys.exit(130)
