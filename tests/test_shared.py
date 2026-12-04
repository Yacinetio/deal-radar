"""End-to-end check of the shared server and uploader.  Run: python tests/test_shared.py"""
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.request

import lupa

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PORT = 18765


def run(*args, **kw):
    return subprocess.run([sys.executable, *args], capture_output=True, text=True, **kw)


def main():
    tmp = tempfile.mkdtemp()
    env = dict(os.environ, DEALRADAR_DB=os.path.join(tmp, "t.db"), DEALRADAR_UPLOADER_CONFIG=os.path.join(tmp, "cfg.json"))
    key = run(os.path.join(ROOT, "server", "server.py"), "addkey", "tester", env=env).stdout.split(": ")[1].strip()

    soon = int(time.time()) + 3600
    cache = {}
    for i, p in enumerate([100, 110, 90, 100, 5, 100000]):  # 5 and 100000 are outliers (>5x the median)
        cache[f"k{i}"] = dict(itemKey="1:1:1", name="Dreugh Wax", stack=1, price=p, unitPrice=p, guildId=7,
                              guildName="G", seller=f"@s{i}", uniqueId=f"u{i}", expiresAt=soon, seen=int(time.time()))
    cache["old"] = dict(itemKey="2:1:1", name="Old", stack=1, price=5, unitPrice=5, guildId=7, guildName="G",
                        seller="@x", uniqueId="old", expiresAt=int(time.time()) - 10, seen=1)
    cache["bad"] = dict(itemKey="3:1:1", name="Bad", stack=1, price=-5, unitPrice=-5, guildId=7, expiresAt=soon)
    lua_cache = "{" + ",".join(
        "[%s]={%s}" % (json.dumps(k), ",".join(f"{a}={json.dumps(b)}" for a, b in v.items())) for k, v in cache.items()) + "}"
    sv = os.path.join(tmp, "SavedVariables", "DealRadarSavedVariables.lua")
    os.makedirs(os.path.dirname(sv))
    addon = os.path.join(tmp, "AddOns", "DealRadar")
    os.makedirs(addon)
    with open(sv, "w") as f:
        f.write('DealRadarSavedVariables={["Default"]={["@a"]={["$AccountWide"]={cache=%s}}}}' % lua_cache)

    server = subprocess.Popen([sys.executable, os.path.join(ROOT, "server", "server.py"), "serve", "--port", str(PORT)],
                              env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        for _ in range(50):
            try:
                urllib.request.urlopen(f"http://127.0.0.1:{PORT}/", timeout=1)
                break
            except OSError:
                time.sleep(0.1)
        base = f"http://127.0.0.1:{PORT}"
        out = run(os.path.join(ROOT, "tools", "uploader.py"), "--server", base, "--key", key, "--sv", sv,
                  "--addon-dir", addon, env=env, cwd=tmp)
        assert out.returncode == 0, out.stdout + out.stderr
        assert "Uploaded 6 listings (1 rejected) from 7 live ones" in out.stdout, out.stdout  # expired one filtered locally, bad one by the server
        data = open(os.path.join(addon, "PriceData.lua")).read()
        lua = lupa.LuaRuntime()
        lua.execute(data)
        items = lua.globals().DealRadarPriceData["items"]
        item = items["1:1:1"]
        assert item.n == 4 and item.m == 100 and item.lo == 90, (item.n, item.m, item.lo)
        assert items["2:1:1"] is None, "expired listing excluded"
        rows = json.load(urllib.request.urlopen(base + "/api/listings"))
        assert len(rows) == 6 and rows[0]["unitPrice"] == 5, rows
        bad = subprocess.run([sys.executable, os.path.join(ROOT, "tools", "uploader.py"), "--server", base, "--key", "nope",
                              "--sv", sv, "--no-download"], capture_output=True, text=True, env=env, cwd=tmp)
        assert bad.returncode != 0 and "401" in bad.stderr + bad.stdout, "invalid key rejected"
        print("Shared server tests passed")
    finally:
        server.terminate()


if __name__ == "__main__":
    main()
