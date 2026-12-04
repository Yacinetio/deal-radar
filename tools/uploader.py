"""Uploads your saved Deal Radar listings to the shared server and installs its price table.

First run:  python tools/uploader.py --server http://HOST:8080 --key YOUR_KEY
Later runs: python tools/uploader.py
Run after /reloadui or logout (ESO writes SavedVariables only then). Needs: pip install lupa
Options: --sv PATH (SavedVariables file), --addon-dir PATH (the DealRadar add-on folder), --no-download
"""
import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.request

import lupa

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from export_web import find_sv, to_py  # noqa: E402

CONFIG = os.environ.get("DEALRADAR_UPLOADER_CONFIG") or os.path.join(os.path.dirname(os.path.abspath(__file__)), "uploader_config.json")
BATCH = 2000


def load_config():
    if os.path.exists(CONFIG):
        with open(CONFIG, encoding="utf-8") as f:
            return json.load(f)
    return {}


def read_listings(sv_path):
    lua = lupa.LuaRuntime()
    lua.execute(open(sv_path, encoding="utf-8", errors="replace").read())
    g = lua.globals()
    table = g.DealRadarSavedVariables or g.DealRadar
    if table is None:
        sys.exit("No Deal Radar data in that file. Scan a store in game, then /reloadui.")
    now = time.time()
    out = []
    for realm in to_py(table).values():
        for acct in realm.values():
            cache = (acct.get("$AccountWide") or {}).get("cache") or {}
            for e in cache.values():
                if e.get("itemKey") and e.get("unitPrice") and (e.get("expiresAt") or 0) > now:
                    out.append({k: e.get(k) for k in (
                        "itemKey", "name", "stack", "price", "unitPrice", "quality", "guildId", "guildName",
                        "seller", "uniqueId", "expiresAt", "seen")})
    return out


def request(url, key, data=None):
    req = urllib.request.Request(url, data=data, headers={"X-Api-Key": key, "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as resp:
            return resp.read()
    except urllib.error.HTTPError as err:
        sys.exit(f"Server answered {err.code}: {err.read().decode('utf-8', 'replace')[:200]}")
    except urllib.error.URLError as err:
        sys.exit(f"Cannot reach the server: {err.reason}")


def find_addon_dir(sv_path):
    # .../Elder Scrolls Online/<server>/SavedVariables/x.lua -> .../<server>/AddOns/DealRadar
    base = os.path.dirname(os.path.dirname(sv_path))
    path = os.path.join(base, "AddOns", "DealRadar")
    return path if os.path.isdir(path) else None


def save_config(server, key):
    with open(CONFIG, "w", encoding="utf-8") as f:
        json.dump({"server": server, "key": key}, f)


def sync(server, key, sv=None, addon_dir=None, download=True, log=print):
    """Uploads live listings, then installs the server price table. Exits (SystemExit) with a message on failure."""
    server = server.rstrip("/")
    sv = sv or find_sv()
    if not sv or not os.path.exists(sv):
        sys.exit("SavedVariables file not found. Scan a store in game, then /reloadui (or pass --sv).")
    listings = read_listings(sv)
    accepted = rejected = 0
    for i in range(0, len(listings), BATCH):
        body = json.dumps({"listings": listings[i:i + BATCH]}).encode("utf-8")
        result = json.loads(request(server + "/upload", key, body))
        accepted += result["accepted"]
        rejected += result["rejected"]
    log(f"Uploaded {accepted} listings ({rejected} rejected) from {len(listings)} live ones.")
    if not download:
        return
    addon_dir = addon_dir or find_addon_dir(sv)
    if not addon_dir:
        sys.exit("DealRadar add-on folder not found; pass --addon-dir to install the price table.")
    data = request(server + "/prices.lua", key)
    with open(os.path.join(addon_dir, "PriceData.lua"), "wb") as f:
        f.write(data)
    log(f"Installed shared price table ({len(data) // 1024} KB) in {addon_dir}. Use /reloadui in game.")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--server")
    p.add_argument("--key")
    p.add_argument("--sv")
    p.add_argument("--addon-dir")
    p.add_argument("--no-download", action="store_true")
    args = p.parse_args()
    cfg = load_config()
    server = (args.server or cfg.get("server") or "").rstrip("/")
    key = args.key or cfg.get("key")
    if not server or not key:
        sys.exit("First run needs --server http://HOST:PORT and --key YOUR_KEY.")
    if args.server or args.key:
        save_config(server, key)
        print("Saved server and key to", CONFIG)
    sync(server, key, args.sv, args.addon_dir, not args.no_download)


if __name__ == "__main__":
    main()
