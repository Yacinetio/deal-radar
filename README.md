# Deal Radar

Elder Scrolls Online add-on that watches guild store listings you load and alerts you to cheap or mispriced ones. It works alongside Tamriel Trade Centre (TTC) and can travel to the wayshrine nearest the seller's trader.

> Not yet verified in a real ESO client. Tested only with a fake-API harness (`tests/`).

## Install
Copy the `DealRadar` folder to `Documents\Elder Scrolls Online\live\AddOns\`. TTC is optional (needed only for TTC-relative rules). Open with `/dealradar` (`/dealradar search`, `rules`, `settings`, `deals`), or click the small launcher icon (drag it to move it; hide it in Settings or with `/dealradar icon`). The **Search** tab searches every listing from every guild store you have loaded so far (cheapest first, filter by guild). Filter buttons narrow results by minimum quality, maximum unit price, and how far below the market median a listing is (10-50%+); rows show the discount and the detail pane shows the exact figure. The median needs at least 3 listings of the same item.

## Rule options
Every filled criterion must match (0 = off); a rule needs at least one price criterion.

| Criterion | Example |
|---|---|
| Max price per unit | Potion under 150g each |
| % below TTC avg / suggested / min | 40% below the TTC average |
| Gold below TTC | at least 500g under TTC |
| % or gold under the next cheapest listing | listed 1M while the cheapest others are 2M |
| Min other listings to compare | require 3 comparable listings |
| Item name contains | "speed", "Dreugh Wax" |
| Min quality, min/max total price, min stack, max hours left, guild | |
| Need TTC data | skip when TTC has no price |

**Preset filters:** three rules are added on first run (30% below market, 40% under the next cheapest listing, 40% below TTC average); the Rules tab has "Add preset filters" for more. "Market median" compares against the median unit price of the same item across all listings you have loaded in any guild store (needs 3+ other listings), so it works without TTC. "Rescan saved listings" on the Deals tab re-evaluates saved listings against your rules.

Alerts: chat lines (capped per scan), one screen alert, sound and popup per scan summarising the best deal, and a persistent Deals list (teleport, ignore seller, remove). When several rules match a listing, the one with the biggest discount is used. Deals disappear when their listing expires. The same listing is not re-alerted for a configurable time. Gap comparisons only use listings from the same guild store.

## Scanning stores

When you open a guild trader, Deal Radar scans all your guild stores automatically (after a 2.5 s delay) and shows a **Deal Radar: scan ALL my guild stores** button above the store window, which also shows live progress and stops the scan when clicked. In Settings you can turn auto-scan off and choose how often it may run: every visit, 5/15/30/60 min, 3/6/24 h (default 30 min).

You can also scan manually: open the Search tab and press **Scan this store** (or **Scan all my guilds**, which switches through each store). The add-on pages through every result for you, respecting the store's cooldown, and saves them all. Stop with **Stop scan**, `/dealradar stop`, or by leaving the trader. Commands: `/dealradar scan`, `scanall`, `stop`, `status`, `debug` (prints every store event and scan step in grey chat lines, useful for bug reports). You must stay at the trader (ESO gives no remote access), and very large stores may take minutes or come back incomplete.

## Prices in tooltips and when selling

- **Tooltips:** every item tooltip (bag, loot, vendor, guild store, mail, chat links) gets a Deal Radar line with the median, lowest and highest unit price over all listings you have seen, and the stack value. If the shared server table has the item, a "Shared data" line is added too.
- **Sell price suggestion:** when you put an item up for sale, the price is filled in from the market median (local data first, else the shared table; needs 3 listings) and a chat line explains it. You can still edit it.
- **Price check:** `/dealradar price [shift-click an item]` prints the same numbers in chat.
- Both can be switched off in the Settings tab.

## Web view of your listings

`pip install lupa`, then `python tools/export_web.py` after `/reloadui` or logout (ESO writes saved data only then). It reads your SavedVariables and writes `deal_radar_listings.html`: a sortable, searchable table of every listing you have scanned, with guild filter and % vs market median. Optional arguments: the SavedVariables path and the output file. This only contains data from your own scans.

## Using TTC's recorded listings

If TTC is installed with "auto record store entries" on, press **Import TTC listings** on the Deals tab (or `/dealradar importttc`). Unexpired listings TTC recorded for your guilds are added to the saved listings, skipping duplicates, and the rules are re-run on them. This reads TTC's internal saved data, which is not a public API and may break when TTC updates; TTC only keeps listings for about 6 hours. TTC scans only the store you are standing at, like this add-on; its website combines uploads from all players, which an add-on cannot query.

## Shared server (you and your friends)

**Easiest:** double-click `DealRadar Sync.bat`. It checks Python, installs `lupa` the first time, and opens one window with two buttons:
- **Host server here** (only on the machine that hosts): creates your key, starts the server, fills in the fields. Friends use `http://YOUR-IP:8080` and their own key (`python server\server.py addkey NAME`).
- **Sync now**: uploads your scanned listings and installs the pooled `PriceData.lua`. Do `/reloadui` in game before (to save your scans) and after (to load the new prices).

Everyone's scans are pooled so each person sees prices for stores they never visited. Manual route:

1. Host: `python server\server.py addkey alice` (one key per friend), then `python server\server.py serve --host 0.0.0.0 --port 8080`. The site at `http://HOST:8080/` shows all pooled listings. Put it behind HTTPS (e.g. a reverse proxy) if it is reachable from the internet.
2. Each player (needs `pip install lupa`): scan stores in game, `/reloadui`, then `python tools\uploader.py --server http://HOST:8080 --key THEIR_KEY` (saved after the first run, so later just `python tools\uploader.py`).
3. The uploader sends your live listings and installs `PriceData.lua` into the add-on. `/reloadui` again: search discounts and deal alerts now fall back to the pooled median (needs at least 3 samples, outliers beyond 0.2x-5x of the raw median are ignored).

Privacy: seller and guild names are uploaded. Server data is only as good as the people feeding it; keys are the only trust mechanism. Test with `python tests\test_shared.py`.

## Limits (please read)
- **Only listings your client has loaded are seen.** Search or browse a guild store; each result page is evaluated. It cannot watch stores in the background, and TTC's website listings are not available to add-ons.
- TTC exposes aggregated prices (`GetPriceInfo`), not live listings. "Gap" rules compare against other listings in your current search results, so a broad search gives better comparisons.
- Teleport uses the wayshrine nearest the trader **as learned when you last opened that guild's trader**. Traders rotate weekly; stale locations are flagged and unknown ones are not guessed. Normal fast-travel cost and rules apply.
- Not tested: whether every guild's store can be browsed from any trader.
