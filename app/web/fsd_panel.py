#!/usr/bin/env python
# -*- coding: utf-8 -*-
r"""fsd_panel.py — FSD intercept live dashboard (pure server-side rendering, no JavaScript, default 127.0.0.1:8900)

Design points:
  * Page contains no <script>: old browsers (IE/old Edge) will not show "script errors" dialogs
  * Uses <meta http-equiv="refresh" content="2"> for auto-refresh, once every 2 seconds
  * Read-only logs\\ evidence files, does not modify any config

  python web\fsd_panel.py --port 8900
"""
from __future__ import annotations

import argparse
import hashlib
import html
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import time
from collections import Counter
from datetime import datetime

from flask import Flask, Response, jsonify, request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOGS = os.path.join(ROOT, "logs")
HITS = os.path.join(LOGS, "hits.jsonl")
DNS = os.path.join(LOGS, "dns.jsonl")
ARP = os.path.join(LOGS, "arp_mitm.log")
HSLOG = os.path.join(LOGS, "handshake.log")
CARREC = os.path.join(LOGS, "car_recent.jsonl")   # vehicle request rolling cache (max 999 entries)
CAR_CAP = 999
PAYLOAD = os.path.join(ROOT, "payload.json")
MODE_FILE = os.path.join(ROOT, "mode.json")
CAR_IP = os.environ.get("FSD_CAR_IP", "192.168.199.95")
CAR_MAC = os.environ.get("FSD_CAR_MAC", "4C:FC:AA:00:00:00")
HTTPS_PORT = int(os.environ.get("FSD_HTTPS_PORT", "443"))


def _local_ips() -> set[str]:
    ips = {"127.0.0.1", "::1"}
    ips.update(ip.strip() for ip in os.environ.get("FSD_LOCAL_IPS", "").split(",") if ip.strip())
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sock:
            sock.connect(("223.5.5.5", 53))
            ips.add(sock.getsockname()[0])
    except OSError:
        pass
    return ips


LOCAL_IPS = {"192.168.199.148", "192.168.137.1"} | _local_ips()

app = Flask(__name__)

# Windows: subprocess should not open new console window (otherwise a cmd black box flashes on every refresh)
_NO_WIN = 0x08000000 if os.name == "nt" else 0
_CONN_CACHE = {"ts": 0.0, "rows": []}

CANON_BYTES = 282
CANON_MD5 = "c212a75ca858750ac302093c138991f2"

FORM_CSS = """
body{margin:0;background:#0d1117;color:#e6edf3;font:14px/1.6 "Segoe UI",system-ui,sans-serif}
.wrap{padding:16px 18px;max-width:900px;margin:0 auto}
h1{font-size:16px;margin:0 0 10px}
textarea{width:100%;height:300px;background:#0e1419;color:#a5d6ff;border:1px solid #30363d;
         border-radius:8px;padding:10px;font-family:Consolas,monospace;font-size:12.5px;box-sizing:border-box}
button{padding:8px 16px;border:0;border-radius:7px;background:#1f6feb;color:#fff;font-weight:600;cursor:pointer;margin-right:8px}
a{color:#58a6ff}
.meta{margin:10px 0;color:#8b949e;font-size:13px}
.ok{color:#3fb950}.bad{color:#f85149}
pre{background:#161b22;border:1px solid #30363d;border-radius:8px;padding:10px;font-size:12px;color:#a5d6ff;overflow:auto}
"""


def _compact(obj) -> bytes:
    return json.dumps(obj, separators=(",", ":"), ensure_ascii=False).encode("utf-8")


def _save_payload(data: bytes, source: str = "") -> None:
    """Before writing payload.json, keep a .bak copy and record a config change history entry."""
    prev_md5 = ""
    try:
        with open(PAYLOAD, "rb") as src:
            prev = src.read()
        prev_md5 = hashlib.md5(prev).hexdigest()
        with open(PAYLOAD + ".bak", "wb") as dst:
            dst.write(prev)
    except OSError:
        pass
    with open(PAYLOAD, "wb") as fh:
        fh.write(data)
    try:
        rec = {"ts": datetime.now().strftime("%Y-%m-%dT%H:%M:%S"),
               "source": source or "unknown",
               "bytes": len(data), "md5": hashlib.md5(data).hexdigest(),
               "fields": len(json.loads(data.decode("utf-8"))),
               "prev_md5": prev_md5}
        with open(os.path.join(LOGS, "config_history.jsonl"), "a", encoding="utf-8") as fh:
            fh.write(json.dumps(rec, ensure_ascii=False) + "\n")
    except (OSerrors, Valueerrors):
        pass


def _config_history(n: int = 12) -> list:
    rows = _tail(os.path.join(LOGS, "config_history.jsonl"), 500)
    return rows[-n:]


def log_config_change(md5: str, tag: str) -> None:
    try:
        with open(os.path.join(LOGS, "config_history.jsonl"), "a", encoding="utf-8") as fh:
            fh.write(json.dumps({"ts": datetime.now().strftime("%Y-%m-%dT%H:%M:%S"),
                                 "source": tag, "prev_md5": md5}, ensure_ascii=False) + "\n")
    except OSError:
        pass


FIELD_CSS = """
body{margin:0;background:#0d1117;color:#e6edf3;font:14px/1.6 "Segoe UI",system-ui,sans-serif}
.wrap{padding:16px 18px;max-width:900px;margin:0 auto}
h1{font-size:16px;margin:0 0 4px}
.meta{color:#8b949e;font-size:13px;margin:6px 0 12px}
table{width:100%;border-collapse:collapse;font-size:13px}
th,td{text-align:left;padding:6px 8px;border-bottom:1px solid #30363d}
th{color:#8b949e;font-weight:500}
input[type=text]{width:100%;box-sizing:border-box;background:#0e1419;color:#d7dee3;
  border:1px solid #2f3c48;border-radius:6px;padding:6px 8px;font-family:Consolas,monospace;font-size:12.5px}
button{padding:9px 18px;border:0;border-radius:7px;background:#1f6feb;color:#fff;font-weight:600;cursor:pointer;margin-top:12px}
a{color:#58a6ff}
.ok{color:#3fb950}.bad{color:#f85149}
code{font-family:Consolas,monospace;color:#58a6ff}
"""


def _coerce(v: str):
    s = v.strip()
    low = s.lower()
    if low == "true":
        return True
    if low == "false":
        return False
    if low == "null":
        return None
    return s


@app.route("/config", methods=["GET", "POST"])
def config_page():
    msg = ""
    if request.method == "POST":
        names = request.form.getlist("name")
        values = request.form.getlist("value")
        new_names = request.form.getlist("new_name")
        new_values = request.form.getlist("new_value")
        rev = (request.form.get("_rev") or "").strip()
        obj = {}
        for n, v in zip(names, values):
            n = (n or "").strip()
            if n:
                obj[n] = _coerce(v)
        for n, v in zip(new_names, new_values):
            n = (n or "").strip()
            if n:
                obj[n] = _coerce(v)
        try:
            data = _compact(obj)
            if len(data) > 8192:
                raise Valueerrors("payload too large")
            stale = bool(rev) and rev != _payload_info()["md5"]
            _save_payload(data, source="config")
            msg = "<span class='ok'>Saved and effective</span>：%d bytes / md5 %s" % (len(data), hashlib.md5(data).hexdigest())
            if stale:
                msg += ("<div class='meta'><span class='bad'>⚠ Submitted page expired</span>："
                        "File was modified by another operation after page opened, this save uses page content, old content saved to payload.json.bak</div>")
                log_config_change(rev, "config-stale")
        except Exception as exc:  # noqa: BLE001
            msg = "<span class='bad'>Save failed: %s</span>" % html.escape(str(exc))

    info = _payload_info()
    rows = []
    for k, v in info["json"].items():
        val = "true" if v is True else ("false" if v is False else str(v))
        rows.append("<tr><td><code>%s</code></td><td><input type='text' name='value' value='%s'>"
                    "<input type='hidden' name='name' value='%s'></td></tr>" % (
                        html.escape(k), html.escape(val), html.escape(k)))
    for _ in range(2):
        rows.append("<tr><td><input type='text' name='new_name' placeholder='new field name'></td>"
                    "<td><input type='text' name='new_value' placeholder='true / false / string'></td></tr>")
    match = (info["bytes"] == CANON_BYTES and info["md5"] == CANON_MD5)
    badge = ("<span class='ok'>Matches official 282B</span>" if match
             else "<span class='bad'>Non-official payload (%d bytes / %s）</span>" % (info["bytes"], info["md5"]))
    return Response(
        "<!doctype html><html lang='zh-CN'><head><meta charset='utf-8'>"
        "<meta http-equiv='X-UA-Compatible' content='IE=edge'><title>Edit config</title>"
        "<style>" + FIELD_CSS + "</style></head><body><div class='wrap'>"
        "<h1>Edit delivery config</h1>"
        "<div class='meta'>Current: %d bytes / md5 <code>%s</code> / %d fields -- %s</div>%s"
        "<form method='post'><input type='hidden' name='_rev' value='%s'><table>"
        "<thead><tr><th style='width:42%%'>field name</th><th>value</th></tr></thead>"
        "<tbody>%s</tbody></table>"
        "<button type='submit'>Save and deliver</button></form>"
        "<div class='meta'>Values <code>true</code>/<code>false</code> sent as boolean, others as string;"
        "After save, <code>fsd_mock</code> hot-reloads, vehicle uses new config on next request.</div>"
        "<div class='meta'><a href='/'>← Return to dashboard</a>　<a href='/payload'>JSON raw editing</a></div>"
        "</div></body></html>" % (
            info["bytes"], info["md5"], info["fields"], badge, msg, info["md5"], "".join(rows)),
        mimetype="text/html; charset=utf-8")

@app.route("/payload", methods=["GET", "POST"])
def payload_page():
    msg = ""
    if request.method == "POST":
        raw = request.form.get("json", "")
        try:
            obj = json.loads(raw)
            if not isinstance(obj, dict):
                raise Valueerrors("Top level must be JSON object")
            data = _compact(obj)
            if len(data) > 8192:
                raise Valueerrors("payload too large")
            _save_payload(data, source="payload")
            msg = "<span class='ok'>Saved</span>：%d bytes / md5 %s" % (len(data), hashlib.md5(data).hexdigest())
        except Exception as exc:  # noqa: BLE001
            msg = "<span class='bad'>Save failed: " + html.escape(str(exc)) + "</span>"

    info = _payload_info()
    pretty = json.dumps(info["json"], ensure_ascii=False, indent=2)
    match = (info["bytes"] == CANON_BYTES and info["md5"] == CANON_MD5)
    badge = "<span class='ok'>Matches official 282B payload</span>" if match else \
            "<span class='bad'>Does not match official 282B (%d bytes / %s）</span>" % (info["bytes"], info["md5"])
    return Response(
        "<!doctype html><html lang='zh-CN'><head><meta charset='utf-8'>"
        "<meta http-equiv='X-UA-Compatible' content='IE=edge'>"
        "<title>Delivery fields editing</title><style>" + FORM_CSS + "</style></head><body><div class='wrap'>"
        "<h1>Delivery fields (payload.json)</h1>"
        "<div class='meta'>Current: %d bytes / md5 <code>%s</code> / fields %d -- %s</div>%s"
        "<form method='post'><textarea name='json'>%s</textarea>"
        "<div class='meta'>Auto-compress to single-line compact JSON on save (key order maintained as in text, md5 changes with order)</div>"
        "<button type='submit'>Save and take effect</button>"
        "<a href='/'>Return to dashboard</a></form>"
        "<div class='meta'>Effect method: fsd_mock hot-reloads, vehicle uses new payload on next request; no need to restart any process.</div>"
        "</div></body></html>" % (
            info["bytes"], info["md5"], info["fields"], badge, msg, html.escape(pretty)),
        mimetype="text/html; charset=utf-8")


def _tail(path: str, n: int = 5000) -> list:
    rows = []
    try:
        with open(path, encoding="utf-8", errors="replace") as fh:
            for line in fh:
                line = line.strip()
                if not line:
                    continue
                try:
                    rows.append(json.loads(line))
                except json.JSONDecodeerrors:
                    continue
    except OSError:
        return []
    return rows[-n:]



def _read_mode() -> str:
    "`"`"Read current mode from mode.json"`"`"
    try:
        if os.path.exists(MODE_FILE):
            with open(MODE_FILE, encoding="utf-8") as fh:
                data = json.load(fh)
                mode = str(data.get("mode", "reply")).lower()
                if mode in ("observe", "reply"):
                    return mode
    except (OSError, ValueError, KeyError):
        pass
    return "reply"
def _payload_info() -> dict:
    try:
        with open(PAYLOAD, "rb") as fh:
            raw = fh.read()
        obj = json.loads(raw.decode("utf-8"))
        return {"bytes": len(raw), "md5": hashlib.md5(raw).hexdigest(),
                "fields": len(obj), "json": obj}
    except (OSerrors, Valueerrors):
        return {"bytes": 0, "md5": "-", "fields": 0, "json": {}}


def _tcp_conns() -> list:
    now = time.time()
    if now - _CONN_CACHE["ts"] < 3.0:
        return _CONN_CACHE["rows"]
    out = []
    if os.name == "nt":
        command = ["netstat", "-ano", "-p", "TCP"]
    elif sys.platform.startswith("linux") and shutil.which("ss"):
        command = ["ss", "-nt"]
    elif sys.platform == "darwin":
        command = ["netstat", "-an", "-p", "tcp"]
    else:
        command = ["netstat", "-nt"]
    try:
        raw = subprocess.run(command, capture_output=True, text=True, timeout=5,
                             creationflags=_NO_WIN).stdout
    except Exception:  # noqa: BLE001
        return out
    for line in raw.splitlines():
        parts = line.split()
        if command[0] == "ss":
            if len(parts) < 5:
                continue
            state, local, remote = parts[0], parts[3], parts[4]
        elif os.name == "nt":
            if len(parts) < 5 or parts[0].upper() != "TCP":
                continue
            local, remote, state = parts[1], parts[2], parts[3]
        else:
            if len(parts) < 5 or not parts[0].lower().startswith("tcp"):
                continue
            local, remote, state = parts[3], parts[4], parts[-1]
        if (not local.endswith((f":{HTTPS_PORT}", f".{HTTPS_PORT}"))
                or remote.startswith(("0.0.0.0", "[::", "*"))):
            continue
        endpoint = remote.rsplit(":", 1) if ":" in remote else remote.rsplit(".", 1)
        if len(endpoint) != 2:
            continue
        host, remote_port = endpoint[0].strip("[]"), endpoint[1]
        out.append({"remote": host, "port": remote_port,
                    "state": state, "car": host == CAR_IP})
    _CONN_CACHE["ts"] = now
    _CONN_CACHE["rows"] = out
    return out


def _arp_stats() -> dict:
    stats = {"poison": 0, "dns": 0, "redirect": 0, "fwd_l2": 0, "rst": 0, "errors": 0}
    try:
        with open(ARP, encoding="utf-8", errors="replace") as fh:
            for line in fh:
                if "stats {" not in line:
                    continue
                m = re.search(r"stats (\{.*?\})", line)
                if not m:
                    continue
                try:
                    d = json.loads(m.group(1).replace("'", '"'))
                except json.JSONDecodeerrors:
                    continue
                for k in stats:
                    if isinstance(d.get(k), int):
                        stats[k] = d[k]
    except OSError:
        pass
    return stats


_PING_CACHE = {"ts": 0.0, "ok": False}


def _l2_alive(ip: str) -> bool:
    """Whether vehicle is reachable at layer 2 (ping once, cache 10 seconds; subprocess no window)."""
    now = time.time()
    if now - _PING_CACHE["ts"] < 10:
        return _PING_CACHE["ok"]
    ok = False
    try:
        if os.name == "nt":
            command = ["ping", "-n", "1", "-w", "800", ip]
        elif sys.platform == "darwin":
            command = ["ping", "-c", "1", "-W", "1000", ip]
        else:
            command = ["ping", "-c", "1", "-W", "1", ip]
        r = subprocess.run(command,
                           capture_output=True, text=True, timeout=4,
                           creationflags=_NO_WIN)
        ok = r.returncode == 0
    except Exception:  # noqa: BLE001
        ok = False
    _PING_CACHE["ts"] = now
    _PING_CACHE["ok"] = ok
    return ok

def _maintain_car_recent() -> None:
    """Write vehicle-sourced requests from hits.jsonl to rolling file, keep max 999 entries."""
    try:
        if os.path.exists(CARREC) and os.path.getmtime(HITS) <= os.path.getmtime(CARREC):
            return
        rows = []
        with open(HITS, encoding="utf-8", errors="replace") as fh:
            for line in fh:
                if '"client": "192.168.' in line:
                    rows.append(line if line.endswith("\n") else line + "\n")
        with open(CARREC, "w", encoding="utf-8") as fh:
            fh.writelines(rows[-CAR_CAP:])
    except OSError:
        pass


def _handshake_rows(n: int = 8) -> list:
    rows = _tail(HSLOG, 500)
    out = []
    for r in rows[-n:]:
        ts = (r.get("ts") or "")
        age = None
        try:
            dt = datetime.strptime(ts[:19], "%Y-%m-%dT%H:%M:%S")
            age = int((datetime.now() - dt).total_seconds())
        except Valueerrors:
            pass
        out.append({"ts": ts, "age": age, "event": r.get("event"),
                    "client": r.get("client"), "sni": r.get("sni"),
                    "tls": r.get("tls"), "cipher": r.get("cipher"),
                    "first_request": r.get("first_request"),
                    "errors": r.get("errors")})
    return out

def car_state(hits: list, dns: list) -> dict:
    def last_ts(rows, key):
        best = None
        for r in rows:
            if (r.get(key) or "") in LOCAL_IPS or not r.get(key):
                continue
            s = (r.get("ts") or "")[:19]
            try:
                d = datetime.strptime(s, "%Y-%m-%dT%H:%M:%S")
            except Valueerrors:
                continue
            if best is None or d > best:
                best = d
        return best

    lh = last_ts(hits, "client")
    ld = last_ts(dns, "peer")
    cands = [x for x in (lh, ld) if x]
    last = max(cands) if cands else None
    idle = (datetime.now() - last).total_seconds() if last else None
    online = bool(idle is not None and idle < 180)
    return {
        "online": online,
        "l2": _l2_alive(CAR_IP) if CAR_IP else False,
        "idle": int(idle) if idle is not None else None,
        "last": last.strftime("%H:%M:%S") if last else None,
        "last_http": lh.strftime("%H:%M:%S") if lh else None,
        "last_dns": ld.strftime("%H:%M:%S") if ld else None,
    }

def _hit_age(intercepts: list) -> int | None:
    if not intercepts:
        return None
    try:
        dt = datetime.strptime((intercepts[-1].get("ts") or "")[:19], "%Y-%m-%dT%H:%M:%S")
        return int((datetime.now() - dt).total_seconds())
    except Valueerrors:
        return None


def build_state() -> dict:
    _maintain_car_recent()
    hits = _tail(HITS)
    dns = _tail(DNS, 20000)
    payload = _payload_info()
    car = [r for r in hits if r.get("client") and r["client"] not in LOCAL_IPS]
    intercepts = [r for r in car if r.get("kind") == "HIT" and "feature_configuration" in (r.get("url") or "")]
    vin = None
    for r in reversed(car):
        if r.get("vin"):
            vin = r["vin"]
            break
    if not vin:
        for r in reversed(car):
            m = re.search(r"/vehicles/([A-HJ-NPR-Z0-9]{17})/", r.get("url") or "")
            if m:
                vin = m.group(1)
                break
    paths = Counter()
    for r in car:
        m = re.match(r"https?://[^/]+(/[^?]*)", r.get("url") or "")
        if m:
            p = re.sub(r"/vehicles/[A-HJ-NPR-Z0-9]{17}/", "/vehicles/<VIN>/", m.group(1))
            paths[str(r.get("method") or "?") + " " + p] += 1
    apidns = [d for d in dns if "api-prd" in (d.get("q") or "") and (d.get("peer") or "") not in LOCAL_IPS]
    redirects = [d for d in apidns if str(d.get("action", "")).startswith("REDIRECT")]
    conns = [c for c in _tcp_conns() if c["car"]]
    return {
        "mode": _read_mode(),
        "now": datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
        "ip": CAR_IP, "mac": CAR_MAC, "vin": vin,
        "tls": bool(car),
        "http2": any((r.get("http_version") or "").startswith("HTTP/2") for r in car),
        "live_conn": len(conns),
        "decrypted": len(car),
        "intercepts": intercepts,
        "car_requests": len(car),
        "recent": car[-60:],
        "recent_total": len(car),
        "recent_cap": CAR_CAP,
        "paths": paths.most_common(12),
        "dns_api": len(apidns), "dns_redirect": len(redirects),
        "payload": payload,
        "car_status": car_state(hits, dns),
        "config_history": _config_history(),
        "last_hit_age": _hit_age(intercepts),
        "last_hit_bytes": (intercepts[-1].get("bytes") if intercepts else None),
        "last_hit_md5": (intercepts[-1].get("md5") if intercepts else None),
        "last_hit_ts": (intercepts[-1].get("ts") if intercepts else None),
        "handshakes": _handshake_rows(8),
        "car_conns": [c for c in _tcp_conns() if c["car"]],
        "arp": _arp_stats(),
    }


CSS = """
*{box-sizing:border-box}
body{margin:0;background:#0d1117;color:#e6edf3;font:14px/1.5 "Segoe UI",system-ui,sans-serif}
.badge.observe-mode{background:#238636;color:#fff;font-weight:700;font-size:13px;padding:4px 12px;border-radius:6px;border:2px solid #2ea043}
.badge.reply-mode{background:#da3633;color:#fff;font-weight:700;font-size:13px;padding:4px 12px;border-radius:6px;border:2px solid #f85149}
header{padding:12px 18px;border-bottom:1px solid #30363d;display:flex;gap:14px;align-items:center;flex-wrap:wrap}
h1{font-size:16px;margin:0}
.wrap{padding:16px 18px;max-width:1280px;margin:0 auto}
.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(180px,1fr));gap:10px;margin-bottom:14px}
.card{background:#161b22;border:1px solid #30363d;border-radius:8px;padding:10px 12px}
.k{color:#8b949e;font-size:12px}
.v{font-size:19px;font-weight:600;margin-top:3px;word-break:break-all}
.v.s{font-size:13px;font-weight:500}
section{background:#161b22;border:1px solid #30363d;border-radius:8px;margin-bottom:12px}
h2{font-size:12px;margin:0;padding:9px 12px;border-bottom:1px solid #30363d;color:#8b949e;font-weight:600}
table{width:100%;border-collapse:collapse;font-size:12.5px}
th,td{text-align:left;padding:6px 11px;border-bottom:1px solid #30363d;vertical-align:top}
th{color:#8b949e;font-weight:500;white-space:nowrap}
tr:last-child td{border-bottom:0}
code{font-family:Consolas,monospace;font-size:12px;color:#58a6ff;word-break:break-all}
.k.ok{color:#3fb950;font-weight:700}
.k.warn{color:#d29922;font-weight:700}
.k.bad{color:#f85149;font-weight:700}
.fx{position:fixed;inset:0;pointer-events:none;z-index:99;background:radial-gradient(circle at 50% 62%, rgba(248,81,73,.30), rgba(248,81,73,0) 62%);animation:fxpulse 1.1s ease-in-out infinite}
.fx .banner{position:absolute;top:16%;left:50%;transform:translateX(-50%);font:800 30px/1.2 "Segoe UI",system-ui,sans-serif;color:#ffd33d;text-shadow:0 0 10px #f85149,0 0 26px #ff6a00,0 0 48px #ff3b00;animation:fxzoom 1.1s ease-in-out infinite;white-space:nowrap}
.fx .sub{position:absolute;top:24%;left:50%;transform:translateX(-50%);font:600 14px/1.4 Consolas,monospace;color:#ffb86b}
.fx .f{position:absolute;bottom:-6vh;font-size:34px;animation:frise 2.2s linear infinite}
@keyframes fxpulse{0%,100%{opacity:.55}50%{opacity:1}}
@keyframes fxzoom{0%,100%{transform:translateX(-50%) scale(1)}50%{transform:translateX(-50%) scale(1.1)}}
@keyframes frise{0%{transform:translateY(0) scale(.6);opacity:0}15%{opacity:1}100%{transform:translateY(-70vh) scale(1.35);opacity:0}}
.card.ok{border-color:#238636;box-shadow:0 0 0 1px #238636 inset}
.card.warn{border-color:#d29922;box-shadow:0 0 0 1px #d29922 inset}
.card.bad{border-color:#f85149;box-shadow:0 0 0 1px #f85149 inset}
.badge{display:inline-block;padding:1px 7px;border-radius:10px;font-size:11px;border:1px solid #30363d}
.ok{color:#3fb950}.bad{color:#f85149}.warn{color:#d29922}.dim{color:#8b949e}
pre{margin:0;padding:11px 12px;overflow:auto;font-family:Consolas,monospace;font-size:12px;color:#a5d6ff;white-space:pre-wrap}
"""


def esc(v) -> str:
    return html.escape("" if v is None else str(v))


def render() -> str:
    s = build_state()
    p = s["payload"]
    hs = "Handshake: TLS1.3 + HTTP/2 Established" if s["http2"] else ("Handshake: TLS Established" if s["tls"] else "Handshake: not Established")
    hs_cls = "ok" if s["tls"] else "dim"
    lk = ("Connection: %d Established" % s["live_conn"]) if s["live_conn"] else "Connection: None"
    lk_cls = "ok" if s["live_conn"] else "dim"

    timeline = []
    for r in s["intercepts"]:
        timeline.append((r.get("ts") or "", "hit", r))
    last_md5 = None
    for r in s["config_history"]:
        if not r.get("bytes"):
            continue
        md5 = r.get("md5")
        if md5 and md5 == last_md5:      # Keep only one consecutive save with same content, remove repeat click noise
            continue
        last_md5 = md5
        timeline.append((r.get("ts") or "", "cfg", r))
    timeline.sort(key=lambda x: x[0], reverse=True)

    int_rows = []
    for ts, kind, r in timeline[:20]:
        if kind == "hit":
            int_rows.append(
                "<tr><td>%s</td><td><span class=\"badge b-hit\">vehicle fetch config</span> %s</td>"
                "<td><code>%s</code></td><td><code>%s</code><br>%s B</td>"
                "<td class=\"ok\">%s B / %s</td><td><code>%s</code></td><td>%s</td></tr>" % (
                    esc(ts), esc(r.get("method")), esc(r.get("vin")),
                    esc(r.get("req_head")), esc(r.get("req_bytes")),
                    esc(r.get("bytes")), esc(r.get("mode")),
                    esc((r.get("md5") or "")[:14]) + "...", esc(r.get("http_version"))))
        else:
            int_rows.append(
                "<tr><td>%s</td><td><span class=\"badge b-flow\">config change</span> %s</td>"
                "<td>%s fields</td><td>—</td><td>%s B</td>"
                "<td><code>%s</code></td><td>local save</td></tr>" % (
                    esc(ts), esc(r.get("source")), esc(r.get("fields")),
                    esc(r.get("bytes")), esc((r.get("md5") or "")[:14]) + "..."))
    if not int_rows:
        int_rows = ["<tr><td colspan=\"7\" class=\"dim\">No records yet</td></tr>"]

    # Recent requests: fold consecutive repeats by "method+path (without query string)" into one entry, avoid screen filled with vault_metadata
    collapsed = []
    for r in s["recent"][-40:]:
        url = r.get("url") or ""
        base = re.sub(r"\?.*$", "", re.sub(r"https?://[^/]+", "", url))
        key = "%s %s" % (r.get("method") or "", base)
        if collapsed and collapsed[-1]["key"] == key:
            collapsed[-1]["n"] += 1
            collapsed[-1]["ts"] = (r.get("ts") or "")[11:]
            collapsed[-1]["kind"] = r.get("kind") or collapsed[-1]["kind"]
        else:
            collapsed.append({"key": key, "method": r.get("method") or "", "path": base,
                              "query": ("?…" if "?" in url else ""),
                              "ts": (r.get("ts") or "")[11:], "n": 1,
                              "kind": r.get("kind") or ""})

    rec_rows = []
    for c in reversed(collapsed[-18:]):
        cls = "ok" if c["kind"] == "HIT" else "dim"
        times = ("×%d" % c["n"]) if c["n"] > 1 else ""
        rec_rows.append(
            "<tr><td>%s</td><td>%s</td><td><code>%s%s</code></td>"
            "<td>%s</td><td class=\"%s\">%s</td></tr>" % (
                esc(c["ts"]), esc(c["method"]), esc(c["path"]), esc(c["query"]),
                esc(times), cls, esc(c["kind"])))
    if not rec_rows:
        rec_rows = ["<tr><td colspan=\"5\" class=\"dim\">No vehicle requests yet</td></tr>"]

    path_rows = ["<tr><td><code>%s</code></td><td>%d</td></tr>" % (esc(k), v) for k, v in s["paths"]] or \
                ["<tr><td colspan=\"2\" class=\"dim\">-</td></tr>"]

    cfg_rows = []
    for r in reversed(s["config_history"]):
        cfg_rows.append("<tr><td>%s</td><td>%s</td><td>%s</td><td><code>%s</code></td><td>%s</td></tr>" % (
            esc(r.get("ts")), esc(r.get("source")), esc(r.get("bytes")),
            esc((r.get("md5") or "")[:14]) + "...", esc(r.get("fields"))))
    if not cfg_rows:
        cfg_rows = ["<tr><td colspan=\"5\" class=\"dim\">No config change records yet</td></tr>"]

    a = s["arp"]
    last_int = s["intercepts"][-1]["ts"] if s["intercepts"] else "—"
    cs = s["car_status"]
    cs_card_cls = "ok" if cs["online"] else ("warn" if cs.get("l2") else "bad")
    cs_label = ("vehiclestatus（online）" if cs["online"]
                else ("vehicle status (link reachable)" if cs.get("l2") else "vehicle status (offline)"))
    if cs["online"]:
        cs_html = '<span class="ok">online</span> · %d seconds ago had request' % cs["idle"]
    elif cs.get("l2"):
        cs_html = '<span class="warn">link reachable</span> · no requests, last %s' % (cs["last"] or "no records")
    else:
        cs_html = '<span class="bad">offline</span> · last activity %s' % (cs["last"] or "no records")

    # ---- Vehicle connection & handshake section ----
    hs_list = s["handshakes"]
    car_conns = s["car_conns"]
    last_hs = None
    for h in reversed(hs_list):
        if h["event"] == "handshake_ok":
            last_hs = h
            break
    hs_live = bool(last_hs and last_hs["age"] is not None and last_hs["age"] <= 3)
    hs_age_txt = ("%d seconds ago" % last_hs["age"]) if (last_hs and last_hs["age"] is not None) else "no records"
    hs_time = (last_hs["ts"][11:19] if last_hs and last_hs.get("ts") else "—")
    conn_txt = ("Connected · %d Established" % len(car_conns)) if car_conns else "No active connections"
    conn_cls = "ok" if car_conns else "dim"
    live_txt = ("Yes · %s" % hs_age_txt) if hs_live else "None"
    live_cls = "ok" if hs_live else "dim"

    hs_rows = []
    for h in reversed(hs_list[-8:]):
        ev = h["event"] or ""
        if ev == "handshake_ok":
            badge = "<span class=\"badge b-hit\">handshakesuccess</span>"
            detail = "%s / %s" % (esc(h["tls"] or "-"), esc(h["cipher"] or "-"))
        elif ev == "handshake_failed":
            badge = "<span class=\"badge\" style=\"color:#f85149;border-color:#f85149\">handshakefailed</span>"
            detail = esc(h["errors"] or "-")
        else:
            badge = "<span class=\"badge b-flow\">ClientHello</span>"
            detail = esc(h["sni"] or "-")
        hs_rows.append(
            "<tr><td>%s</td><td>%s</td><td>%s</td><td><code>%s</code></td>"
            "<td><code>%s</code></td><td>%s</td></tr>" % (
                esc((h["ts"] or "")[11:19]), badge, esc((h["client"] or "")[:22]),
                esc(h["sni"] or "-"), esc(h["first_request"] or "-"), detail))
    if not hs_rows:
        hs_rows = ["<tr><td colspan=\"6\" class=\"dim\">No handshake records yet (vehicle has not initiated connection)</td></tr>"]

    hs_html = (
        "<section><h2>Vehicle connection &amp; handshake (page refreshes every 2 seconds, green = handshakes in last 3 seconds)</h2>"
        "<div class=\"grid\" style=\"padding:12px 12px 0\">"
        "<div class=\"card\"><div class=\"k\">connectionstatus</div><div class=\"v s %s\">%s</div></div>"
        "<div class=\"card\"><div class=\"k\">last handshake time</div><div class=\"v s\">%s <span class=\"dim\">（%s）</span></div></div>"
        "<div class=\"card\"><div class=\"k\">handshakes in last 3 seconds</div><div class=\"v s %s\">%s</div></div>"
        "</div>"
        "<table><thead><tr><th>time</th><th>event</th><th>client</th><th>SNI</th><th>first request</th><th>TLS / details</th></tr></thead>"
        "<tbody>%s</tbody></table></section>" % (
            conn_cls, conn_txt, hs_time, hs_age_txt, live_cls, live_txt, "".join(hs_rows)))

    # ---- Last delivery + 20-second fireworks after success ----
    hit_age = s["last_hit_age"]
    if hit_age is None:
        hit_txt = "—"
        hit_cls = "dim"
    elif hit_age < 60:
        hit_txt = "just now (%d seconds ago)" % hit_age
        hit_cls = "ok"
    elif hit_age < 3600:
        hit_txt = "%d minutes ago" % (hit_age // 60)
        hit_cls = "ok"
    else:
        hit_txt = "%d hours ago" % (hit_age // 3600)
        hit_cls = "dim"

    fx_overlay = ""
    if hit_age is not None and 0 <= hit_age <= 20:
        flames = "".join(
            "<span class=\"f\" style=\"left:%d%%;animation-delay:%.1fs\">%s</span>" % (
                left, delay, "🔥")
            for left, delay in ((8, 0.0), (20, .4), (33, .8), (46, 1.2), (58, .2),
                                (70, .9), (82, 1.5), (93, .6)))
        fx_overlay = (
            "<div class=\"fx\">"
            "<div class=\"banner\">🎆 delivery success 🎆</div>"
            "<div class=\"sub\">feature_configuration · %s B · md5 %s…</div>%s</div>" % (
                esc(s["last_hit_bytes"]), esc((s["last_hit_md5"] or "")[:12]), flames))

    out = (
        "<!doctype html><html lang=\"zh-CN\"><head><meta charset=\"utf-8\">"
        "<meta http-equiv=\"X-UA-Compatible\" content=\"IE=edge\">"
        "<meta http-equiv=\"refresh\" content=\"2\">"
        "<title>FSD intercept live</title><style>" + CSS + "</style></head><body>"
        "<header><h1>FSD intercept live</h1>"
        "<a href=\"/config\" style=\"color:#1f6feb;font-weight:600;text-decoration:none;"
        "border:1px solid #1f6feb;padding:3px 10px;border-radius:6px\">Edit config</a>"
        "<span class=\"badge " + hs_cls + "\">" + hs + "</span>"
        "<span class=\"badge " + lk_cls + "\">" + lk + "</span>"
        "<span class=\"dim\">" + esc(s["now"]) + "</span></header>" +
        fx_overlay +
        "<div class=\"wrap\"><div class=\"grid\">"
        "<div class=\"card\"><div class=\"k\">intercept count feature_configuration</div><div class=\"v ok\">%d</div></div>" % len(s["intercepts"]) +
        "<div class=\"card\"><div class=\"k\">last intercept time</div><div class=\"v s\">" + esc(last_int) + "</div></div>"
        "<div class=\"card\"><div class=\"k\">Vehicle VIN</div><div class=\"v s\"><code>" + esc(s["vin"]) + "</code></div></div>"
        "<div class=\"card\"><div class=\"k\">current payload (takes effect next time)</div><div class=\"v s\">%d B / md5 %s...</div></div>" % (p["bytes"], esc(p["md5"][:10])) +
        "<div class=\"card " + cs_card_cls + "\"><div class=\"k " + cs_card_cls + "\">" + cs_label + "</div>"
        "<div class=\"v s\">__CARST__</div></div>"
        "<div class=\"card " + hit_cls + "\"><div class=\"k " + hit_cls + "\">last delivery success</div><div class=\"v s\">" + hit_txt + "</div></div>" +
        "<div class=\"card\"><div class=\"k\">vehicle request total</div><div class=\"v\">%d</div></div>" +
        "<div class=\"card\"><div class=\"k\">api-prd DNS redirect</div><div class=\"v s\">%d / %d queries</div></div>" % (s["dns_redirect"], s["dns_api"]) +
        "</div>" + hs_html +
        "<section><h2>delivery timeline (config change → vehicle fetch config)</h2><table><thead><tr>"
        "<th>time</th><th>type</th><th>VIN / fields</th><th>vehicle upload</th><th>reply packet</th><th>md5</th><th>link</th>"
        "</tr></thead><tbody>" + "".join(int_rows) + "</tbody></table></section>"
        "<section><h2>vehicle recent requests</h2><table><thead><tr><th>time</th><th>method</th><th>path</th><th>repeat</th><th>type</th></tr></thead>"
        "<tbody>" + "".join(rec_rows) + "</tbody></table></section>"
        "<section><h2>interface call distribution</h2><table><thead><tr><th>interface</th><th>count</th></tr></thead><tbody>" +
        "".join(path_rows) + "</tbody></table></section>"
        "<section><h2>config change records (who changed delivery fields when)</h2><table><thead><tr>"
        "<th>time</th><th>source</th><th>bytes</th><th>md5</th><th>fields count</th></tr></thead><tbody>" +
        "".join(cfg_rows) + "</tbody></table></section>"
        "<section><h2>Current reply packet payload · <code>" + esc(p["md5"]) + "</code></h2>" +
        ("<div style='background:#238636;color:#fff;padding:12px;margin:10px 0;border-radius:6px;border:2px solid #2ea043'>"
         "<strong>⚠️ OBSERVE MODE ACTIVE</strong><br>"
         "This payload is NOT being sent to vehicles. All requests pass through transparently to Tesla servers. "
         "Traffic is logged only.</div>" if s["mode"] == "observe" else
         "<div style='background:#da3633;color:#fff;padding:12px;margin:10px 0;border-radius:6px;border:2px solid #f85149'>"
         "<strong>⚠️ REPLY MODE ACTIVE</strong><br>"
         "This payload IS being sent to vehicles. Requests are intercepted and this fake response is delivered.</div>") +
        "<pre>" +
        esc(json.dumps(p["json"], ensure_ascii=False, indent=2)) + "</pre></section>"
        "<section><h2>Link count (ARP redirection)</h2><table><thead><tr><th>poison frames</th><th>DNS requests</th>"
        "<th>DNS redirect</th><th>L2 forward</th><th>RST</th><th>errors</th></tr></thead><tbody><tr>"
        "<td>%d</td><td>%d</td><td>%d</td><td>%d</td><td>%d</td><td class=\"%s\">%d</td>"
        "</tr></tbody></table></section></div></body></html>" % (
            a["poison"], a["dns"], a["redirect"], a["fwd_l2"], a["rst"],
            "bad" if a["errors"] else "ok", a["errors"])
    )
    return out.replace("__CARST__", cs_html)


@app.after_request
def _no_cache(resp):
    # browser never caches, ensures 2-second refresh gets latest rendering
    resp.headers["Cache-Control"] = "no-store, no-cache, must-revalidate, max-age=0"
    resp.headers["Pragma"] = "no-cache"
    resp.headers["Expires"] = "0"
    return resp


@app.route("/")
def index():
    return Response(render(), mimetype="text/html; charset=utf-8")


@app.route("/api/state")
def api_state():
    s = build_state()
    s.pop("payload", None)
    return jsonify(s)


def main() -> int:
    global CAR_IP, CAR_MAC, HTTPS_PORT
    ap = argparse.ArgumentParser()
    ap.add_argument("--host", default="0.0.0.0")
    ap.add_argument("--port", type=int, default=8900)
    ap.add_argument("--https-port", type=int, default=HTTPS_PORT)
    ap.add_argument("--car-ip", default=CAR_IP)
    ap.add_argument("--car-mac", default=CAR_MAC)
    args = ap.parse_args()
    CAR_IP, CAR_MAC, HTTPS_PORT = args.car_ip, args.car_mac, args.https_port
    print("[fsd_panel] http://%s:%d  logs=%s" % (args.host, args.port, LOGS), flush=True)
    if sys.platform == "darwin":
        from socketserver import TCPServer
        from werkzeug.serving import ThreadedWSGIServer

        class MacOSWSGIServer(ThreadedWSGIServer):
            def server_bind(self):
                TCPServer.server_bind(self)
                self.server_name = self.server_address[0]
                self.server_port = self.server_address[1]

        server = MacOSWSGIServer(args.host, args.port, app)
        server.log_startup()
        server.serve_forever()
    else:
        app.run(host=args.host, port=args.port, threaded=True, debug=False, use_reloader=False)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())








