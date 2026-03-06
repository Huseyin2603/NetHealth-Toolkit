"""
PostgreSQL veritabani islemleri - Python tarafi.
Devices tablosu okuma, latency_logs tablosu yonetimi.
"""

import psycopg2
import psycopg2.extras
from config import DB_CONFIG


def get_conn():
    """Yeni bir PostgreSQL baglantisi dondur."""
    return psycopg2.connect(**DB_CONFIG)


def ensure_tables():
    """Gerekli tablolari olustur (yoksa)."""
    conn = get_conn()
    try:
        with conn.cursor() as cur:
            # Vendor sutununu ekle (yoksa)
            cur.execute("""
                DO $tag$
                BEGIN
                    IF NOT EXISTS (
                        SELECT 1 FROM information_schema.columns
                        WHERE table_name = 'devices' AND column_name = 'vendor'
                    ) THEN
                        ALTER TABLE devices ADD COLUMN vendor VARCHAR(255) DEFAULT '-';
                    END IF;
                END $tag$;
            """)

            # Latency logs tablosu
            cur.execute("""
                CREATE TABLE IF NOT EXISTS latency_logs (
                    id         SERIAL PRIMARY KEY,
                    target_ip  VARCHAR(45)  NOT NULL,
                    latency_ms FLOAT,
                    jitter_ms  FLOAT,
                    packet_loss BOOLEAN DEFAULT FALSE,
                    created_at TIMESTAMP NOT NULL DEFAULT NOW()
                );
                CREATE INDEX IF NOT EXISTS idx_latency_created
                    ON latency_logs(created_at DESC);
            """)
            conn.commit()
    finally:
        conn.close()


# ── Devices ──────────────────────────────────────────────

def get_all_devices():
    """Tum cihazlari dondur."""
    conn = get_conn()
    try:
        with conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
            cur.execute("""
                SELECT id, ip, hostname, mac,
                       COALESCE(vendor, '-') AS vendor,
                       COALESCE(openports, '-') AS openports,
                       COALESCE(status, 'Active') AS status,
                       lastseen
                FROM devices
                ORDER BY
                    CASE WHEN status = 'Active' THEN 0 ELSE 1 END,
                    ip::inet
            """)
            return cur.fetchall()
    finally:
        conn.close()


def get_device_count():
    """Aktif / Pasif / Toplam cihaz sayisi."""
    conn = get_conn()
    try:
        with conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
            cur.execute("""
                SELECT
                    COUNT(*) AS total,
                    COUNT(*) FILTER (WHERE status = 'Active')  AS active,
                    COUNT(*) FILTER (WHERE status = 'Passive') AS passive
                FROM devices
            """)
            return cur.fetchone()
    finally:
        conn.close()


def update_vendor(ip: str, vendor: str):
    """Cihazin vendor bilgisini guncelle."""
    conn = get_conn()
    try:
        with conn.cursor() as cur:
            cur.execute(
                "UPDATE devices SET vendor = %s WHERE ip = %s",
                (vendor, ip)
            )
            conn.commit()
    finally:
        conn.close()


# ── Latency Logs ─────────────────────────────────────────

def save_latency(target_ip: str, latency_ms: float | None,
                 jitter_ms: float | None, packet_loss: bool):
    """Gecikme kaydini veritabanina yaz."""
    conn = get_conn()
    try:
        with conn.cursor() as cur:
            cur.execute(
                """INSERT INTO latency_logs
                   (target_ip, latency_ms, jitter_ms, packet_loss)
                   VALUES (%s, %s, %s, %s)""",
                (target_ip, latency_ms, jitter_ms, packet_loss)
            )
            conn.commit()
    finally:
        conn.close()


def get_latency_history(target_ip: str, limit: int = 100):
    """Son N gecikme kaydini dondur (grafik icin)."""
    conn = get_conn()
    try:
        with conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
            cur.execute(
                """SELECT latency_ms, jitter_ms, packet_loss,
                          TO_CHAR(created_at, 'HH24:MI:SS') AS time
                   FROM latency_logs
                   WHERE target_ip = %s
                   ORDER BY created_at DESC
                   LIMIT %s""",
                (target_ip, limit)
            )
            rows = cur.fetchall()
            rows.reverse()
            return rows
    finally:
        conn.close()


def get_latency_stats(target_ip: str):
    """Son 5 dakikanin istatistiklerini don."""
    conn = get_conn()
    try:
        with conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
            cur.execute(
                """SELECT
                       ROUND(AVG(latency_ms)::numeric, 2)  AS avg_ms,
                       ROUND(MIN(latency_ms)::numeric, 2)  AS min_ms,
                       ROUND(MAX(latency_ms)::numeric, 2)  AS max_ms,
                       ROUND(AVG(jitter_ms)::numeric, 2)   AS avg_jitter,
                       COUNT(*) FILTER (WHERE packet_loss)  AS lost,
                       COUNT(*)                              AS total
                   FROM latency_logs
                   WHERE target_ip = %s
                     AND created_at > NOW() - INTERVAL '5 minutes'""",
                (target_ip,)
            )
            return cur.fetchone()
    finally:
        conn.close()
