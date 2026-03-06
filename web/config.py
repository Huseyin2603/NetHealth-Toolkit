import os

DB_CONFIG = {
    "host": os.environ.get("PG_HOST", "127.0.0.1"),
    "port": int(os.environ.get("PG_PORT", 5432)),
    "dbname": os.environ.get("PG_DB", "nethealth"),
    "user": os.environ.get("PG_USER", "postgres"),
    "password": os.environ.get("PG_PASSWORD", ""),
}

GATEWAY_IP = os.environ.get("GATEWAY_IP", "192.168.1.1")
LATENCY_INTERVAL = int(os.environ.get("LATENCY_INTERVAL", 5))
