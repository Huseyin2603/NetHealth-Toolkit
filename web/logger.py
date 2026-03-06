"""
NetHealth-Toolkit :: Logging Altyapisi
Tum sistem loglarini logs/system.log dosyasina yazar.
"""

import logging
import os
from logging.handlers import RotatingFileHandler

_logger = None


def get_logger():
    """Singleton logger dondur."""
    global _logger
    if _logger is not None:
        return _logger

    # logs/ dizinini olustur
    log_dir = os.path.join(os.path.dirname(os.path.dirname(__file__)), "logs")
    os.makedirs(log_dir, exist_ok=True)

    log_file = os.path.join(log_dir, "system.log")

    _logger = logging.getLogger("nethealth")
    _logger.setLevel(logging.DEBUG)

    # Dosya handler - max 5MB, 3 yedek
    fh = RotatingFileHandler(log_file, maxBytes=5*1024*1024, backupCount=3, encoding="utf-8")
    fh.setLevel(logging.DEBUG)

    # Konsol handler
    ch = logging.StreamHandler()
    ch.setLevel(logging.INFO)

    fmt = logging.Formatter(
        "[%(asctime)s] %(levelname)-8s %(module)s: %(message)s",
        datefmt="%Y-%m-%d %H:%M:%S"
    )
    fh.setFormatter(fmt)
    ch.setFormatter(fmt)

    _logger.addHandler(fh)
    _logger.addHandler(ch)

    return _logger
