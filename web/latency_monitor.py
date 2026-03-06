"""
Latency Monitor - Arka planda gateway'e ping atarak
gecikme (latency) ve titresim (jitter) olcer.
"""

import subprocess
import re
import time
import threading
from config import GATEWAY_IP, LATENCY_INTERVAL
import db


_running = False
_thread: threading.Thread | None = None
_last_latency: float | None = None


def _ping_once(ip: str) -> float | None:
    """Tek bir ping at, ms cinsinden gecikme dondur (veya None)."""
    try:
        result = subprocess.run(
            ["ping", "-n", "1", "-w", "1000", ip],
            capture_output=True, text=True, timeout=5,
            creationflags=subprocess.CREATE_NO_WINDOW
        )
        # "time=3ms" veya "time<1ms" kalibini yakala
        m = re.search(r"time[=<](\d+)ms", result.stdout, re.IGNORECASE)
        if m:
            return float(m.group(1))
        # Turkce Windows: "sure=3ms" veya "sure<1ms"
        m = re.search(r"sure[=<](\d+)ms", result.stdout, re.IGNORECASE)
        if m:
            return float(m.group(1))
        return None
    except Exception:
        return None


def _monitor_loop():
    """Periyodik ping dongusu."""
    global _last_latency, _running
    while _running:
        latency = _ping_once(GATEWAY_IP)
        packet_loss = latency is None

        # Jitter hesapla (onceki olcumle fark)
        jitter = None
        if latency is not None and _last_latency is not None:
            jitter = round(abs(latency - _last_latency), 2)

        _last_latency = latency

        try:
            db.save_latency(
                target_ip=GATEWAY_IP,
                latency_ms=latency,
                jitter_ms=jitter,
                packet_loss=packet_loss
            )
        except Exception as e:
            print(f"  [!] Latency kayit hatasi: {e}")

        time.sleep(LATENCY_INTERVAL)


def start():
    """Arka plan izlemeyi baslat."""
    global _running, _thread
    if _running:
        return
    _running = True
    _thread = threading.Thread(target=_monitor_loop, daemon=True)
    _thread.start()
    print(f"  [+] Latency monitor baslatildi (hedef: {GATEWAY_IP}, "
          f"aralik: {LATENCY_INTERVAL}sn)")


def stop():
    """Arka plan izlemeyi durdur."""
    global _running
    _running = False
