"""
OUI Lookup - MAC adresinden cihaz markasi/uretici tespiti.
IEEE OUI veritabanini indirir ve lokal olarak cache'ler.
"""

import os
import re
import requests

OUI_URL = "https://standards-oui.ieee.org/oui/oui.txt"
OUI_CACHE = os.path.join(os.path.dirname(__file__), ".oui_cache.txt")

_oui_db: dict[str, str] = {}


def _download_oui():
    """IEEE OUI veritabanini indir ve cache'le."""
    print("  [*] OUI veritabani indiriliyor (IEEE)...")
    try:
        resp = requests.get(OUI_URL, timeout=30)
        resp.raise_for_status()
        with open(OUI_CACHE, "w", encoding="utf-8") as f:
            f.write(resp.text)
        print("  [+] OUI veritabani indirildi.")
    except Exception as e:
        print(f"  [!] OUI indirme hatasi: {e}")


def _load_oui():
    """OUI cache dosyasini oku ve dict'e yukle."""
    global _oui_db
    if _oui_db:
        return

    if not os.path.exists(OUI_CACHE):
        _download_oui()

    if not os.path.exists(OUI_CACHE):
        return

    pattern = re.compile(r"^([0-9A-F]{2}-[0-9A-F]{2}-[0-9A-F]{2})\s+\(hex\)\s+(.+)$")
    with open(OUI_CACHE, "r", encoding="utf-8", errors="ignore") as f:
        for line in f:
            m = pattern.match(line.strip())
            if m:
                prefix = m.group(1).replace("-", ":").upper()
                vendor = m.group(2).strip()
                _oui_db[prefix] = vendor


def lookup(mac: str) -> str:
    """MAC adresinden uretici/marka bilgisi dondur."""
    _load_oui()

    if not mac or mac == "-":
        return "-"

    clean = mac.upper().replace("-", ":").replace(".", ":")
    # Ilk 3 oktet (OUI prefix)
    parts = clean.split(":")
    if len(parts) >= 3:
        prefix = ":".join(parts[:3])
        return _oui_db.get(prefix, "Bilinmiyor")

    return "Bilinmiyor"


def refresh():
    """OUI veritabanini yeniden indir."""
    global _oui_db
    _oui_db = {}
    if os.path.exists(OUI_CACHE):
        os.remove(OUI_CACHE)
    _download_oui()
    _load_oui()
