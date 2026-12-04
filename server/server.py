"""Deal Radar shared server (standard library only).

Usage:
    python server/server.py addkey NAME        create an upload key for a player
    python server/server.py serve [--host 0.0.0.0] [--port 8080]

Players upload listings with tools/uploader.py. The server merges them, drops
expired ones, builds a price table (PriceData.lua) and serves a search page.
"""
import argparse
import json
import os
import secrets
import sqlite3
import statistics
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse

DB_PATH = os.environ.get("DEALRADAR_DB", os.path.join(os.path.dirname(os.path.abspath(__file__)), "dealradar.db"))
MAX_BATCH = 5000
MAX_UNIT_PRICE = 1_000_000_000
MIN_SAMPLES = 3
LOCK = threading.Lock()

SCHEMA = """
CREATE TABLE IF NOT EXISTS keys (key TEXT PRIMARY KEY, name TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS listings (
    id TEXT PRIMARY KEY, item_key TEXT NOT NULL, name TEXT, stack INTEGER, price INTEGER, unit_price REAL,
    quality INTEGER, guild_id INTEGER, guild_name TEXT, seller TEXT, expires_at INTEGER, seen INTEGER, uploader TEXT);
CREATE INDEX IF NOT EXISTS listings_item ON listings (item_key);
CREATE INDEX IF NOT EXISTS listings_expiry ON listings (expires_at);
"""


def connect():
    db = sqlite3.connect(DB_PATH)
    db.row_factory = sqlite3.Row
    db.executescript(SCHEMA)
    return db


def num(value, low=0, high=None):
    """Returns value if it is a number within bounds, else None."""
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    if value < low or (high is not None and value > high):
        return None
    return value


def clean(raw, uploader, now):
    """Validates one uploaded listing; returns a row tuple or None."""
    if not isinstance(raw, dict):
        return None
    item_key = raw.get("itemKey")
    unit = num(raw.get("unitPrice"), 0.01, MAX_UNIT_PRICE)
    price = num(raw.get("price"), 1, MAX_UNIT_PRICE * 100)
    stack = num(raw.get("stack"), 1, 10000)
    expires = num(raw.get("expiresAt"), now)
    guild_id = num(raw.get("guildId"), 0)
    if not isinstance(item_key, str) or not item_key or len(item_key) > 40 or None in (unit, price, stack, expires, guild_id):
        return None
    uid = str(raw.get("uniqueId") or "")
    seller = str(raw.get("seller") or "")[:40]
    ident = f"{int(guild_id)}|{uid}" if uid else f"{int(guild_id)}|{item_key}|{seller}|{int(price)}|{int(stack)}"
    return (ident, item_key, str(raw.get("name") or "")[:80], int(stack), int(price), float(unit),
            int(num(raw.get("quality"), 0, 5) or 0), int(guild_id), str(raw.get("guildName") or "")[:60],
            seller, int(expires), int(num(raw.get("seen"), 0, now + 60) or now), uploader)


def upload(db, uploader, listings):
    now = int(time.time())
    rows = [r for r in (clean(x, uploader, now) for x in listings[:MAX_BATCH]) if r]
    with LOCK, db:
        db.executemany(
            "INSERT INTO listings VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET "
            "unit_price=excluded.unit_price, price=excluded.price, expires_at=excluded.expires_at, seen=excluded.seen",
            rows)
        db.execute("DELETE FROM listings WHERE expires_at <= ?", (now,))
    return len(rows), len(listings) - len(rows)


def price_table(db):
    """Median per item over live listings, ignoring prices far from the raw median."""
    now = int(time.time())
    groups = {}
    for r in db.execute("SELECT item_key, unit_price FROM listings WHERE expires_at > ?", (now,)):
        groups.setdefault(r["item_key"], []).append(r["unit_price"])
    table = {}
    for key, prices in groups.items():
        if len(prices) < MIN_SAMPLES:
            continue
        raw = statistics.median(prices)
        kept = [p for p in prices if raw / 5 <= p <= raw * 5]
        if len(kept) >= MIN_SAMPLES:
            table[key] = {"m": round(statistics.median(kept)), "lo": round(min(kept)), "n": len(kept)}
    return table


def lua_price_data(table):
    lines = [f"DealRadarPriceData = {{ generated = {int(time.time())}, items = {{"]
    for key, p in sorted(table.items()):
        lines.append('["%s"]={m=%d,lo=%d,n=%d},' % (key.replace('"', ""), p["m"], p["lo"], p["n"]))
    lines.append("} }")
    return "\n".join(lines) + "\n"


def listings_json(db):
    now = int(time.time())
    rows = db.execute(
        "SELECT item_key AS itemKey, name, stack, price, unit_price AS unitPrice, quality, guild_name AS guildName, "
        "seller, expires_at AS expiresAt FROM listings WHERE expires_at > ? ORDER BY unit_price LIMIT 20000", (now,))
    return [dict(r) for r in rows]


PAGE = """<!doctype html><meta charset="utf-8"><title>Deal Radar shared listings</title>
<style>
body{font:14px system-ui;background:#10161c;color:#dde;margin:20px}
input,select{background:#1b2530;color:#dde;border:1px solid #345;padding:6px;margin-right:8px}
table{border-collapse:collapse;width:100%;margin-top:12px}
th,td{padding:5px 8px;border-bottom:1px solid #223;text-align:left}
th{cursor:pointer;position:sticky;top:0;background:#16202a}
.n{text-align:right}.cheap{color:#7f7}.muted{color:#889}
</style>
<h2>Deal Radar shared listings <span class="muted" id="info"></span></h2>
<input id="q" placeholder="Search item..." size="30" autofocus>
<select id="g"><option value="">All guilds</option></select>
<select id="d"><option value="0">Any discount</option><option value="20">20%+ below median</option>
<option value="30">30%+</option><option value="50">50%+</option></select>
<table><thead><tr id="head"></tr></thead><tbody id="body"></tbody></table>
<script>
const $=i=>document.getElementById(i);
const esc=s=>String(s??"").replace(/[&<>"]/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;"}[c]));
const cols=[["name","Item"],["stack","Qty",1],["unitPrice","Unit price",1],["price","Total",1],
["vsMedian","vs median",1],["guildName","Guild"],["seller","Seller"],["expiresAt","Time left",1]];
let DATA=[],sort="unitPrice",asc=true;
$("head").innerHTML=cols.map(c=>`<th data-k="${c[0]}" class="${c[2]?"n":""}">${c[1]}</th>`).join("");
$("head").onclick=ev=>{const k=ev.target.dataset.k;if(!k)return;asc=sort==k?!asc:true;sort=k;draw()};
["q","g","d"].forEach(i=>$(i).oninput=draw);
const left=s=>{const d=s-Date.now()/1000;if(d<=0)return"expired";return d>86400?Math.floor(d/86400)+"d":Math.floor(d/3600)+"h"+Math.floor(d%3600/60)+"m"};
function prep(){
 const by={},med={};
 DATA.forEach(e=>(by[e.itemKey]=by[e.itemKey]||[]).push(e.unitPrice));
 for(const k in by){const a=by[k].sort((x,y)=>x-y);med[k]=a.length>=3?a[a.length>>1]:null}
 DATA.forEach(e=>{const m=med[e.itemKey];e.vsMedian=m?Math.round((e.unitPrice/m-1)*100):null});
 [...new Set(DATA.map(e=>e.guildName))].sort().forEach(g=>$("g").add(new Option(g,g)));
}
function draw(){
 const q=$("q").value.toLowerCase(),g=$("g").value,d=+$("d").value;
 const r=DATA.filter(e=>(!q||e.name.toLowerCase().includes(q))&&(!g||e.guildName==g)&&(!d||(e.vsMedian!=null&&e.vsMedian<=-d)));
 r.sort((a,b)=>{const x=a[sort]??1e18,y=b[sort]??1e18;return(x<y?-1:x>y?1:0)*(asc?1:-1)});
 $("info").textContent=r.length+" of "+DATA.length+" live listings";
 $("body").innerHTML=r.slice(0,500).map(e=>`<tr><td>${esc(e.name)}</td><td class="n">${e.stack}</td>
 <td class="n">${Math.round(e.unitPrice).toLocaleString()}</td><td class="n">${e.price.toLocaleString()}</td>
 <td class="n ${e.vsMedian<=-30?"cheap":""}">${e.vsMedian==null?"":e.vsMedian+"%"}</td>
 <td>${esc(e.guildName)}</td><td>${esc(e.seller)}</td><td class="n">${left(e.expiresAt)}</td></tr>`).join("");
}
fetch("/api/listings").then(r=>r.json()).then(d=>{DATA=d;prep();draw()});
</script>"""


class Handler(BaseHTTPRequestHandler):
    def _send(self, code, body, kind="application/json"):
        data = body.encode("utf-8") if isinstance(body, str) else body
        self.send_response(code)
        self.send_header("Content-Type", kind + "; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def _uploader(self, db):
        row = db.execute("SELECT name FROM keys WHERE key = ?", (self.headers.get("X-Api-Key", ""),)).fetchone()
        return row["name"] if row else None

    def do_GET(self):
        path = urlparse(self.path).path
        db = connect()
        try:
            if path == "/":
                self._send(200, PAGE, "text/html")
            elif path == "/api/listings":
                self._send(200, json.dumps(listings_json(db)))
            elif path == "/prices.lua":
                if not self._uploader(db):
                    return self._send(401, '{"error":"invalid api key"}')
                self._send(200, lua_price_data(price_table(db)), "text/plain")
            else:
                self._send(404, '{"error":"not found"}')
        finally:
            db.close()

    def do_POST(self):
        if urlparse(self.path).path != "/upload":
            return self._send(404, '{"error":"not found"}')
        db = connect()
        try:
            who = self._uploader(db)
            if not who:
                return self._send(401, '{"error":"invalid api key"}')
            length = int(self.headers.get("Content-Length") or 0)
            if length <= 0 or length > 20_000_000:
                return self._send(413, '{"error":"bad size"}')
            try:
                listings = json.loads(self.rfile.read(length)).get("listings")
            except (ValueError, AttributeError):
                return self._send(400, '{"error":"bad json"}')
            if not isinstance(listings, list):
                return self._send(400, '{"error":"listings must be a list"}')
            accepted, rejected = upload(db, who, listings)
            self._send(200, json.dumps({"accepted": accepted, "rejected": rejected}))
        finally:
            db.close()

    def log_message(self, fmt, *args):
        print(self.address_string(), fmt % args)


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="cmd", required=True)
    add = sub.add_parser("addkey")
    add.add_argument("name")
    serve = sub.add_parser("serve")
    serve.add_argument("--host", default="127.0.0.1")
    serve.add_argument("--port", type=int, default=8080)
    args = parser.parse_args()
    if args.cmd == "addkey":
        key = secrets.token_urlsafe(24)
        db = connect()
        with db:
            db.execute("INSERT INTO keys VALUES (?, ?)", (key, args.name))
        print(f"API key for {args.name}: {key}")
    else:
        connect().close()
        print(f"Serving on http://{args.host}:{args.port}")
        ThreadingHTTPServer((args.host, args.port), Handler).serve_forever()


if __name__ == "__main__":
    main()
