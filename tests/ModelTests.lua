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
print("Model tests passed")
