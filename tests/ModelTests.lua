dofile("DealRadar\\Model.lua")
local M = DealRadarModel

local function listing(over)
    local l = { name = "Potion of Speed", itemKey = "1:1:1", stack = 10, price = 1000, unitPrice = 100,
        quality = 3, seller = "@a", guildId = 1, secondsLeft = 3600, uniqueId = "u1" }
    for k, v in pairs(over or {}) do l[k] = v end
    return l
end
local function rule(over)
    local r = M.NewRule()
    for k, v in pairs(over or {}) do r[k] = v end
    return r
end

assert(M.ItemKey("|H1:item:45524:30:50:0:0:0|h|h") == "45524:30:50")
assert(M.ItemKey("nope") == nil)
assert(M.FormatGold(1234567) == "1,234,567" and M.FormatGold(999) == "999" and M.FormatGold(100000) == "100,000")

-- rule without price criterion never fires
assert(not M.Evaluate(rule(), listing()))
-- absolute
assert(M.Evaluate(rule({ maxUnitPrice = 100 }), listing()))
assert(not M.Evaluate(rule({ maxUnitPrice = 99 }), listing()))
assert(not M.Evaluate(rule({ maxUnitPrice = 100, enabled = false }), listing()))
-- item text and quality
assert(M.Evaluate(rule({ maxUnitPrice = 100, itemText = "speed" }), listing()))
assert(not M.Evaluate(rule({ maxUnitPrice = 100, itemText = "health" }), listing()))
assert(not M.Evaluate(rule({ maxUnitPrice = 100, minQuality = 4 }), listing()))
assert(not M.Evaluate(rule({ maxUnitPrice = 100, guildId = 2 }), listing()))
assert(not M.Evaluate(rule({ maxUnitPrice = 100, minStack = 11 }), listing()))
assert(not M.Evaluate(rule({ maxUnitPrice = 100, maxSecondsLeft = 60 }), listing()))
-- TTC
local ttc = { Avg = 200, Min = 150, SuggestedPrice = 180 }
local ok, reasons = M.Evaluate(rule({ belowPct = 50 }), listing(), ttc)
assert(ok and #reasons == 1)
assert(not M.Evaluate(rule({ belowPct = 51 }), listing(), ttc))
assert(not M.Evaluate(rule({ belowPct = 10 }), listing(), nil), "no TTC data must not match")
assert(M.Evaluate(rule({ belowPct = 30, ttcBasis = "min" }), listing(), ttc))
assert(not M.Evaluate(rule({ belowPct = 40, ttcBasis = "min" }), listing({ unitPrice = 100 }), { Min = 120 }))
assert(M.Evaluate(rule({ belowGold = 100 }), listing(), ttc))
assert(not M.Evaluate(rule({ belowGold = 101 }), listing(), ttc))
-- flip gap: 1M listing, others 2M
local store = {}
local cheap = listing({ price = 1000000, stack = 1, unitPrice = 1000000, uniqueId = "c", itemKey = "9:1:1" })
local o1 = listing({ price = 2000000, stack = 1, unitPrice = 2000000, uniqueId = "o1", itemKey = "9:1:1" })
local o2 = listing({ price = 2100000, stack = 1, unitPrice = 2100000, uniqueId = "o2", itemKey = "9:1:1" })
for _, l in ipairs({ cheap, o1, o2 }) do M.Record(store, l) end
local g = rule({ gapPct = 40, minTotalPrice = 1000000 })
local matched, why, metrics = M.Evaluate(g, cheap, nil, store)
assert(matched and metrics.nextCheapest == 2000000 and metrics.others == 2)
assert(not M.Evaluate(g, o1, nil, store), "a listing is not a deal versus itself")
assert(not M.Evaluate(rule({ gapPct = 60 }), cheap, nil, store))
assert(not M.Evaluate(rule({ gapPct = 40, minOthers = 3 }), cheap, nil, store))
assert(M.Evaluate(rule({ gapGold = 1000000 }), cheap, nil, store))
assert(not M.Evaluate(g, cheap, nil, nil), "gap rule without scan data must not match")
-- nearest node
local nodes = {
    { index = 1, x = 0.1, y = 0.1, known = true, wayshrine = true },
    { index = 2, x = 0.5, y = 0.5, known = true, wayshrine = true },
    { index = 3, x = 0.52, y = 0.5, known = false, wayshrine = true },
    { index = 4, x = 0.51, y = 0.5, known = true, wayshrine = false },
    { index = 5, x = 0.51, y = 0.51, known = true, wayshrine = true, usable = false },
}
assert(M.NearestNode(nodes, 0.52, 0.5).index == 2)
assert(M.NearestNode({}, 0, 0) == nil)
-- dedupe
local alerted = {}
assert(M.ShouldAlert(alerted, "r", cheap, 100, 3600))
assert(not M.ShouldAlert(alerted, "r", cheap, 200, 3600))
assert(M.ShouldAlert(alerted, "r", cheap, 5000, 3600))
assert(M.ShouldAlert(alerted, "other", cheap, 200, 3600))
M.Prune(alerted, 10 ^ 7, 100)
assert(next(alerted) == nil)
assert(M.TraderStale(nil, 0) and M.TraderStale({ time = 0 }, 8 * 24 * 3600) and not M.TraderStale({ time = 0 }, 3600))
-- best rule wins over first rule
local rules = { rule({ name = "loose", maxUnitPrice = 100 }), rule({ name = "tight", belowPct = 50 }) }
local best = M.BestRule(rules, listing(), { Avg = 200 }, nil)
assert(best.name == "tight", "biggest discount wins")
assert(M.BestRule({ rule({ maxUnitPrice = 1 }) }, listing(), nil, nil) == nil)
-- gap store is per guild
local gstore = {}
M.Record(gstore, listing({ uniqueId = "a", unitPrice = 100, guildId = 1 }))
M.Record(gstore, listing({ uniqueId = "b", unitPrice = 500, guildId = 2 }))
assert(select(2, M.CheapestOther(gstore, listing({ uniqueId = "a", guildId = 1 }))) == 0)
-- sanitize and warnings
local s = M.Sanitize(rule({ belowPct = 250, minStack = 2.7, minOthers = 0 }))
assert(s.belowPct == 100 and s.minStack == 2 and s.minOthers == 1)
assert(M.RuleWarning(rule()) ~= "" and M.RuleWarning(rule({ maxUnitPrice = 1 })) == "")
assert(M.RuleWarning(rule({ maxUnitPrice = 1, minTotalPrice = 5, maxTotalPrice = 2 })) ~= "")
-- deal expiry
local deals = { { expiresAt = 100 }, { expiresAt = 500 }, {} }
assert(M.PruneDeals(deals, 200) == 1 and #deals == 2)
-- search cache
local cache = {}
M.CacheAdd(cache, listing({ uniqueId = "x1", name = "Potion of Speed", unitPrice = 90 }), 100)
M.CacheAdd(cache, listing({ uniqueId = "x2", name = "Dreugh Wax", unitPrice = 50, guildId = 2, secondsLeft = 60 }), 100)
assert(#M.CacheSearch(cache, "", 0, 100) == 2)
assert(#M.CacheSearch(cache, "speed potion", 0, 100) == 1)
assert(#M.CacheSearch(cache, "", 2, 100) == 1)
assert(M.CacheSearch(cache, "", 0, 100)[1].unitPrice == 50, "cheapest first")
assert(#M.CacheSearch(cache, "", 0, 200) == 1, "expired hidden")
M.CachePrune(cache, 200, 10)
assert(next(cache) ~= nil and #M.CacheSearch(cache, "", 0, 200) == 1)
M.CacheAdd(cache, listing({ uniqueId = "x3" }), 300)
M.CachePrune(cache, 300, 1)
assert(#M.CacheSearch(cache, "", 0, 300) == 1)
assert(M.FormatAge(30) == "moments" and M.FormatAge(600) == "10 min" and M.FormatAge(7200) == "2 h")
-- autocomplete
local sc = {}
M.CacheAdd(sc, listing({ uniqueId = "s1", name = "Potion of Speed" }), 100)
M.CacheAdd(sc, listing({ uniqueId = "s2", name = "Potion of Speed" }), 100)
M.CacheAdd(sc, listing({ uniqueId = "s3", name = "Dreugh Wax" }), 100)
M.CacheAdd(sc, listing({ uniqueId = "s4", name = "Spell Potion" }), 100)
local sg = M.Suggest(sc, "pot", 100, 6)
assert(#sg == 2 and sg[1] == "Potion of Speed" and sg[2] == "Spell Potion", "prefix first, distinct")
assert(#M.Suggest(sc, "", 100, 6) == 0 and #M.Suggest(sc, "pot", 100, 1) == 1)
assert(#M.Suggest(sc, "wax dreugh", 100, 6) == 1)
-- sorting
local so = {}
M.CacheAdd(so, listing({ uniqueId = "o1", unitPrice = 10, price = 500, guildName = "B", secondsLeft = 900 }), 100)
M.CacheAdd(so, listing({ uniqueId = "o2", unitPrice = 20, price = 100, guildName = "A", secondsLeft = 300 }), 100)
assert(M.CacheSearch(so, "", 0, 100, "unit")[1].unitPrice == 10)
assert(M.CacheSearch(so, "", 0, 100, "unit", true)[1].unitPrice == 20)
assert(M.CacheSearch(so, "", 0, 100, "total")[1].price == 100)
assert(M.CacheSearch(so, "", 0, 100, "time")[1].guildName == "A")
assert(M.CacheSearch(so, "", 0, 100, "guild")[1].guildName == "A")
-- market median, presets, rescan
local mc = {}
for i, p in ipairs({ 100, 110, 120, 130 }) do
    M.CacheAdd(mc, listing({ uniqueId = "m" .. i, unitPrice = p, guildId = i }), 100)
end
local target = listing({ uniqueId = "mt", unitPrice = 50 })
M.CacheAdd(mc, target, 100)
assert(M.MarketMedian(mc, target, 100) == 115, "median excludes the listing itself")
assert(M.MarketMedian({}, target, 100) == nil and M.MarketMedian(mc, target, 100, 10) == nil)
local okm, why = M.Evaluate(rule({ ttcBasis = "median", belowPct = 50 }), target, { Median = 115 })
assert(okm and why[1]:find("market median", 1, true))
local pr = {}
assert(M.AddPresets(pr, 1, 3) == 3 and M.AddPresets(pr) == #M.PRESETS - 3 and M.AddPresets(pr) == 0)
assert(#M.CacheListings(mc, 100) == 5 and #M.CacheListings(mc, 10 ^ 9) == 0)
-- TTC recorded listings import
local ttcData = { AutoRecordEntries = { Guilds = {
    G1 = { PlayerListings = {
        ["@s"] = {
            { ItemLink = "|H1:item:500:1:1:0|h|h", Amount = 4, TotalPrice = 400, ExpireTime = 5000 },
            { ItemLink = "|H1:item:500:1:1:0|h|h", Amount = 1, TotalPrice = 90, ExpireTime = 50 },
            { ItemLink = "bad", Amount = 1, TotalPrice = 90, ExpireTime = 5000 },
        },
    } },
    Unknown = { PlayerListings = { ["@x"] = { { ItemLink = "|H1:item:501:1:1:0|h|h", Amount = 1, TotalPrice = 5, ExpireTime = 5000 } } } },
} } }
local ic = {}
M.CacheAdd(ic, { name = "n", link = "l", stack = 4, price = 400, unitPrice = 100, seller = "@s", guildId = 7, itemKey = "500:1:1", secondsLeft = 100 }, 100)
local imp = M.TtcListings(ttcData, { G1 = 8 }, {}, 100, function() return "Thing", 3 end)
assert(#imp == 1 and imp[1].unitPrice == 100 and imp[1].guildId == 8 and imp[1].secondsLeft == 4900 and imp[1].name == "Thing", "expired, invalid and unknown-guild entries are skipped")
assert(#M.TtcListings(ttcData, { G1 = 7 }, ic, 100, function() end) == 0, "listings already cached are not duplicated")
assert(#M.TtcListings(nil, {}, {}, 100, function() end) == 0 and #M.TtcListings({}, {}, {}, 100, function() end) == 0)
-- search filters: quality, max price, discount vs market median
local fl = {}
for i, p in ipairs({ 100, 100, 100, 100, 40 }) do
    M.CacheAdd(fl, { name = "Wax", itemKey = "w", stack = 1, price = p, unitPrice = p, seller = "@s" .. i, guildId = 1,
        guildName = "A", uniqueId = "f" .. i, quality = i == 5 and 3 or 1, secondsLeft = 1000 }, 0)
end
M.CacheAdd(fl, { name = "Rare", itemKey = "r", stack = 1, price = 5, unitPrice = 5, seller = "@z", guildId = 1,
    guildName = "A", uniqueId = "fr", quality = 1, secondsLeft = 1000 }, 0)
assert(#M.CacheSearch(fl, "", 0, 10, "unit", false, { minQuality = 3 }) == 1, "quality filter")
assert(#M.CacheSearch(fl, "", 0, 10, "unit", false, { maxUnitPrice = 50 }) == 2, "max price filter")
local cheap = M.CacheSearch(fl, "", 0, 10, "unit", false, { minDiscount = 30 })
assert(#cheap == 1 and cheap[1].unitPrice == 40, "discount filter keeps only the real bargain; items without data excluded")
assert(M.Discount(cheap[1], M.Medians(fl, 10)) == 60, "discount percent")
assert(M.Medians(fl, 10).r == nil, "median needs 3 samples")
assert(M.FormatMinutes(0) == "every visit" and M.FormatMinutes(15) == "15 min" and M.FormatMinutes(180) == "3 h")

-- server price table fills in items with too few local listings
local merged = M.MergeShared({ a = 5 }, { items = { a = { m = 9, n = 9 }, b = { m = 7, n = 5 }, c = { m = 1, n = 2 } } })
assert(merged.a == 5 and merged.b == 7 and merged.c == nil, "shared medians only fill gaps and need 3 samples")
local sharedHit = M.CacheSearch(fl, "rare", 0, 10, "unit", false, { minDiscount = 30, shared = { items = { r = { m = 100, n = 9 } } } })
assert(#sharedHit == 1, "search discount uses shared medians")

-- item statistics, tooltip lines and suggested price
local sc = {}
for i, p in ipairs({ 100, 200, 300 }) do
    M.CacheAdd(sc, { itemKey = "i", stack = 1, price = p, unitPrice = p, seller = "@" .. i, guildId = i % 2, uniqueId = "u" .. i, secondsLeft = 100 }, 10)
end
M.CacheAdd(sc, { itemKey = "i", stack = 1, price = 1, unitPrice = 1, seller = "@x", guildId = 1, uniqueId = "ux", secondsLeft = 5 }, 10)
local st = M.ItemStats(sc, "i", 12)
assert(st.n == 4 and st.min == 1 and st.max == 300 and st.median == 150 and st.stores == 2, "stats include everything unexpired")
st = M.ItemStats(sc, "i", 20)
assert(st.n == 3 and st.min == 100 and st.median == 200 and st.avg == 200, "expired excluded")
assert(M.ItemStats(sc, "none", 20) == nil)
local lines = M.PriceLines(st, { n = 5, m = 210, lo = 150 }, 10)
assert(#lines == 3 and lines[1]:find("median 200") and lines[2]:find("Shared data: median 210") and lines[3]:find("Stack of 10 at median: 2,000"))
assert(#M.PriceLines(nil, nil, 5) == 0)
assert(#M.PriceLines(nil, { n = 2, m = 1 }, 1) == 0, "shared needs 3 samples")
local price, src = M.SuggestPrice(st, nil)
assert(price == 200 and src == "local")
price, src = M.SuggestPrice({ n = 2, median = 5 }, { n = 4, m = 99.6 })
assert(price == 100 and src == "shared")
assert(M.SuggestPrice({ n = 2, median = 5 }, nil) == nil and M.SuggestPrice(nil, nil) == nil)

print("Model tests passed")
