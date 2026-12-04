"""Builds a self-contained, sortable web page from Deal Radar's saved listings.

Usage: python tools/export_web.py [SavedVariables file] [output.html]
Requires: pip install lupa
Run after /reloadui or logout, since ESO writes SavedVariables only then.
"""
import json
import os
import sys
import time

import lupa

DEFAULT_SV = None

PAGE = """<!doctype html><meta charset="utf-8"><title>Deal Radar listings</title>
<style>
body{font:14px system-ui;background:#10161c;color:#dde;margin:20px}
input,select{background:#1b2530;color:#dde;border:1px solid #345;padding:6px;margin-right:8px}
table{border-collapse:collapse;width:100%;margin-top:12px}
th,td{padding:5px 8px;border-bottom:1px solid #223;text-align:left}
th{cursor:pointer;position:sticky;top:0;background:#16202a}
.n{text-align:right}.cheap{color:#7f7}.muted{color:#889}
</style>
<h2>Deal Radar listings <span class="muted" id="info"></span></h2>
<input id="q" placeholder="Search item..." size="30" autofocus>
<select id="g"><option value="">All guilds</option></select>
<label><input type="checkbox" id="live" checked>hide expired</label>
<table><thead><tr id="head"></tr></thead><tbody id="body"></tbody></table>
<script>
const DATA=__DATA__, GEN=__GEN__;
const $=i=>document.getElementById(i);
const esc=s=>String(s??"").replace(/[&<>"]/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;"}[c]));
const cols=[["name","Item"],["stack","Qty",1],["unitPrice","Unit price",1],["price","Total",1],
["vsMedian","vs median",1],["guildName","Guild"],["seller","Seller"],["expiresAt","Time left",1]];
let sort="unitPrice",asc=true;
const by={},med={};
DATA.forEach(e=>(by[e.itemKey]=by[e.itemKey]||[]).push(e.unitPrice));
for(const k in by){const a=by[k].sort((x,y)=>x-y);med[k]=a.length>=3?a[a.length>>1]:null}
DATA.forEach(e=>{const m=med[e.itemKey];e.vsMedian=m?Math.round((e.unitPrice/m-1)*100):null});
[...new Set(DATA.map(e=>e.guildName))].sort().forEach(g=>$("g").add(new Option(g,g)));
$("head").innerHTML=cols.map(c=>`<th data-k="${c[0]}" class="${c[2]?"n":""}">${c[1]}</th>`).join("");
$("head").onclick=ev=>{const k=ev.target.dataset.k;if(!k)return;asc=sort==k?!asc:true;sort=k;draw()};
["q","g","live"].forEach(i=>$(i).oninput=draw);
const left=s=>{if(!s)return"";const d=s-GEN;if(d<=0)return"expired";return d>86400?Math.floor(d/86400)+"d":Math.floor(d/3600)+"h"+Math.floor(d%3600/60)+"m"};
function draw(){
 const q=$("q").value.toLowerCase(),g=$("g").value,live=$("live").checked;
 const r=DATA.filter(e=>(!q||e.name.toLowerCase().includes(q))&&(!g||e.guildName==g)&&!(live&&e.expiresAt&&e.expiresAt<=GEN));
 r.sort((a,b)=>{const x=a[sort]??1e18,y=b[sort]??1e18;return(x<y?-1:x>y?1:0)*(asc?1:-1)});
 $("info").textContent=r.length+" of "+DATA.length+" listings, data from "+new Date(GEN*1000).toLocaleString();
 $("body").innerHTML=r.slice(0,500).map(e=>`<tr><td>${esc(e.name)}</td><td class="n">${e.stack}</td>
 <td class="n">${e.unitPrice.toLocaleString()}</td><td class="n">${e.price.toLocaleString()}</td>
 <td class="n ${e.vsMedian<=-30?"cheap":""}">${e.vsMedian==null?"":e.vsMedian+"%"}</td>
 <td>${esc(e.guildName)}</td><td>${esc(e.seller)}</td><td class="n">${left(e.expiresAt)}</td></tr>`).join("");
}
draw();
</script>"""


def to_py(v):
    if lupa.lua_type(v) == "table":
        return {k: to_py(x) for k, x in v.items()}
    return v


def find_sv():
    names = ("DealRadarSavedVariables.lua", "DealRadar.lua")
    roots = {os.path.expanduser("~"), os.path.join(os.path.expanduser("~"), "OneDrive")}
    for var in ("OneDrive", "OneDriveConsumer", "OneDriveCommercial"):
        if os.environ.get(var):
            roots.add(os.environ[var])
    for root in roots:
        for server in ("live", "liveeu", "pts"):
            for name in names:
                path = os.path.join(root, "Documents", "Elder Scrolls Online", server, "SavedVariables", name)
                if os.path.exists(path):
                    return path
    return None


def main():
    src = sys.argv[1] if len(sys.argv) > 1 else find_sv()
    if not src or not os.path.exists(src):
        sys.exit("DealRadarSavedVariables.lua not found.\n"
                 "It is created only after you log in with the add-on enabled and then /reloadui or log out.\n"
                 "Look in Documents\\Elder Scrolls Online\\<live|liveeu>\\SavedVariables and pass the full path:\n"
                 "  python tools\\export_web.py \"C:\\path\\to\\DealRadarSavedVariables.lua\"")
    out = sys.argv[2] if len(sys.argv) > 2 else "deal_radar_listings.html"
    lua = lupa.LuaRuntime()
    lua.execute(open(src, encoding="utf-8", errors="replace").read())
    g = lua.globals()
    table = g.DealRadarSavedVariables or g.DealRadar
    if table is None:
        sys.exit("No Deal Radar data in that file. Scan a store in game, then /reloadui.")
    root = to_py(table)
    cache = {}
    for realm in root.values():
        for acct in realm.values():
            cache.update((acct.get("$AccountWide") or {}).get("cache") or {})
    rows = [{
        "name": e.get("name", "?"), "itemKey": e.get("itemKey", ""), "stack": e.get("stack", 1),
        "price": e.get("price", 0), "unitPrice": e.get("unitPrice", 0),
        "guildName": e.get("guildName", ""), "seller": e.get("seller", ""),
        "expiresAt": e.get("expiresAt"),
    } for e in cache.values() if e.get("unitPrice")]
    html = PAGE.replace("__DATA__", json.dumps(rows)).replace("__GEN__", str(int(time.time())))
    with open(out, "w", encoding="utf-8") as f:
        f.write(html)
    print(f"{len(rows)} listings -> {out}")


if __name__ == "__main__":
    main()
