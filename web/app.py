"""
NetHealth-Toolkit :: Flask Web Dashboard
Auth, Logging, CSV Export, Latency Monitor
"""

import sys
import os
import io
import csv
import getpass
import functools

sys.path.insert(0, os.path.dirname(__file__))

from flask import (Flask, render_template, jsonify, request,
                   redirect, url_for, session, Response)
import config
from config import GATEWAY_IP
from logger import get_logger
import db
import oui_lookup
import latency_monitor

log = get_logger()

# ── Auth Ayarlari ──────────────────────────────────────────
AUTH_USER = os.environ.get("NH_USER", "admin")
AUTH_PASS = os.environ.get("NH_PASS", "admin")


def verify_db_connection():
    """Baslangicta DB baglantisini test et.
    Basarisizsa kullanicidan sifre iste, tekrar dene."""
    import psycopg2

    max_attempts = 3
    for attempt in range(1, max_attempts + 1):
        try:
            conn = psycopg2.connect(**config.DB_CONFIG)
            conn.close()
            log.info("PostgreSQL baglantisi basarili (%s:%s)",
                     config.DB_CONFIG["host"], config.DB_CONFIG["port"])
            return True
        except psycopg2.OperationalError as e:
            err = str(e).strip()
            log.error("PostgreSQL baglanti hatasi: %s", err)

            if attempt >= max_attempts:
                log.critical("%d deneme basarisiz. Cikiliyor.", max_attempts)
                sys.exit(1)

            print(f"\n  [?] Lutfen PostgreSQL sifresini girin (deneme {attempt}/{max_attempts}):")
            try:
                pw = getpass.getpass("      Sifre: ")
            except (EOFError, KeyboardInterrupt):
                print("\n  [X] Iptal edildi.")
                sys.exit(1)

            config.DB_CONFIG["password"] = pw

    return False


app = Flask(__name__)
app.secret_key = os.environ.get("FLASK_SECRET", os.urandom(24))


# ── Login Gerektiren Dekorator ─────────────────────────────

def login_required(f):
    @functools.wraps(f)
    def wrapper(*args, **kwargs):
        if not session.get("logged_in"):
            return redirect(url_for("login"))
        return f(*args, **kwargs)
    return wrapper


@app.before_request
def _ensure():
    """Her istekte tablolarin hazir oldugundan emin ol."""
    if not getattr(app, "_tables_ready", False):
        try:
            db.ensure_tables()
            app._tables_ready = True
            log.info("Veritabani tablolari hazir.")
        except Exception as e:
            log.error("Tablo olusturma hatasi: %s", e)


# ── Auth Sayfalari ─────────────────────────────────────────

@app.route("/login", methods=["GET", "POST"])
def login():
    """Login sayfasi."""
    if session.get("logged_in"):
        return redirect(url_for("dashboard"))

    error = None
    if request.method == "POST":
        username = request.form.get("username", "").strip()
        password = request.form.get("password", "")

        if username == AUTH_USER and password == AUTH_PASS:
            session["logged_in"] = True
            session["username"] = username
            log.info("Basarili giris: %s [%s]", username, request.remote_addr)
            return redirect(url_for("dashboard"))
        else:
            log.warning("Basarisiz giris denemesi: '%s' [%s]", username, request.remote_addr)
            error = "Kullanici adi veya sifre hatali."

    return render_template("login.html", error=error)


@app.route("/logout")
def logout():
    """Oturumu sonlandir."""
    user = session.get("username", "?")
    session.clear()
    log.info("Cikis yapildi: %s", user)
    return redirect(url_for("login"))


# ── Sayfalar ───────────────────────────────────────────────

@app.route("/")
@login_required
def dashboard():
    """Ana dashboard sayfasi."""
    try:
        devices = db.get_all_devices()
        counts = db.get_device_count()
        stats = db.get_latency_stats(GATEWAY_IP) or {}
    except Exception as e:
        log.error("Dashboard veri hatasi: %s", e)
        devices, counts, stats = [], {"total": 0, "active": 0, "passive": 0}, {}

    return render_template("dashboard.html",
                           devices=devices,
                           counts=counts,
                           stats=stats,
                           gateway=GATEWAY_IP)


@app.route("/topology")
@login_required
def topology():
    """Ag topolojisi sayfasi."""
    try:
        devices = db.get_all_devices()
    except Exception as e:
        log.error("Topoloji veri hatasi: %s", e)
        devices = []

    return render_template("topology.html",
                           devices=devices,
                           gateway=GATEWAY_IP)


# ── API Endpointleri ───────────────────────────────────────

@app.route("/api/devices")
@login_required
def api_devices():
    """Tum cihazlari JSON olarak dondur."""
    try:
        devices = db.get_all_devices()
        result = []
        for d in devices:
            result.append({
                "id": d["id"],
                "ip": d["ip"],
                "hostname": d["hostname"],
                "mac": d["mac"],
                "vendor": d["vendor"],
                "openports": d["openports"],
                "status": d["status"],
                "lastseen": d["lastseen"].strftime("%Y-%m-%d %H:%M:%S") if d["lastseen"] else "-"
            })
        return jsonify(result)
    except Exception as e:
        log.error("API /devices hatasi: %s", e)
        return jsonify([]), 500


@app.route("/api/counts")
@login_required
def api_counts():
    """Cihaz sayilarini dondur."""
    try:
        return jsonify(db.get_device_count())
    except Exception as e:
        log.error("API /counts hatasi: %s", e)
        return jsonify({}), 500


@app.route("/api/latency")
@login_required
def api_latency():
    """Gecikme gecmisini dondur (grafik icin)."""
    try:
        target = request.args.get("target", GATEWAY_IP)
        limit = int(request.args.get("limit", 60))
        history = db.get_latency_history(target, limit)
        result = []
        for row in history:
            result.append({
                "time": row["time"],
                "latency_ms": row["latency_ms"],
                "jitter_ms": row["jitter_ms"],
                "packet_loss": row["packet_loss"]
            })
        return jsonify(result)
    except Exception as e:
        log.error("API /latency hatasi: %s", e)
        return jsonify([]), 500


@app.route("/api/latency/stats")
@login_required
def api_latency_stats():
    """Son 5dk gecikme istatistikleri."""
    try:
        target = request.args.get("target", GATEWAY_IP)
        stats = db.get_latency_stats(target)
        if stats:
            return jsonify(dict(stats))
        return jsonify({})
    except Exception as e:
        log.error("API /latency/stats hatasi: %s", e)
        return jsonify({}), 500


@app.route("/api/oui/<mac>")
@login_required
def api_oui(mac):
    """MAC adresinden marka bilgisi dondur."""
    try:
        vendor = oui_lookup.lookup(mac)
        return jsonify({"mac": mac, "vendor": vendor})
    except Exception as e:
        log.error("API /oui hatasi: %s", e)
        return jsonify({"mac": mac, "vendor": "-"}), 500


@app.route("/api/update-vendors", methods=["POST"])
@login_required
def api_update_vendors():
    """Tum cihazlarin vendor bilgisini guncelle."""
    try:
        devices = db.get_all_devices()
        updated = 0
        for dev in devices:
            mac = dev["mac"]
            if mac and mac != "-":
                vendor = oui_lookup.lookup(mac)
                if vendor != "-":
                    db.update_vendor(dev["ip"], vendor)
                    updated += 1
        log.info("Vendor guncelleme: %d cihaz guncellendi.", updated)
        return jsonify({"updated": updated})
    except Exception as e:
        log.error("API /update-vendors hatasi: %s", e)
        return jsonify({"updated": 0}), 500


# ── CSV Export ─────────────────────────────────────────────

@app.route("/api/export/csv")
@login_required
def export_csv():
    """Cihaz listesi ve port bilgilerini CSV olarak indir."""
    try:
        devices = db.get_all_devices()

        output = io.StringIO()
        # BOM - Excel Turkce karakter destegi
        output.write('\ufeff')

        writer = csv.writer(output)
        writer.writerow(["ID", "IP", "Hostname", "MAC", "Marka", "Acik Portlar", "Durum", "Son Gorulme"])

        for d in devices:
            writer.writerow([
                d["id"],
                d["ip"],
                d["hostname"],
                d["mac"],
                d["vendor"],
                d["openports"],
                d["status"],
                d["lastseen"].strftime("%Y-%m-%d %H:%M:%S") if d["lastseen"] else "-"
            ])

        csv_data = output.getvalue()
        output.close()

        log.info("CSV export: %d cihaz indirildi [%s]", len(devices), request.remote_addr)

        return Response(
            csv_data,
            mimetype="text/csv",
            headers={"Content-Disposition": "attachment; filename=nethealth_devices.csv"}
        )
    except Exception as e:
        log.error("CSV export hatasi: %s", e)
        return "Export hatasi", 500


# ── Baslat ─────────────────────────────────────────────────

if __name__ == "__main__":
    print()
    print("  ╔══════════════════════════════════════════════╗")
    print("  ║    NetHealth-Toolkit :: Web Dashboard        ║")
    print("  ╚══════════════════════════════════════════════╝")
    print()

    # Baglanti testi - basarisizsa sifre sorar
    verify_db_connection()

    db.ensure_tables()
    latency_monitor.start()

    log.info("NetHealth Web Dashboard baslatildi.")
    print()
    print("  [+] Dashboard: http://127.0.0.1:5000")
    print(f"  [+] Giris    : {AUTH_USER} / <gizemli sifre>")
    print()

    app.run(host="0.0.0.0", port=5000, debug=False)
