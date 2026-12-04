DealRadarModel = {}
local M = DealRadarModel

M.TTC_BASES = { "avg", "suggested", "min" }
M.TTC_FIELDS = { avg = "Avg", suggested = "SuggestedPrice", min = "Min" }

-- Numeric fields use 0 for "off"; every enabled criterion must pass.
function M.NewRule()
    return {
        name = "New rule", enabled = true, itemText = "", minQuality = 0,
        maxUnitPrice = 0, minTotalPrice = 0, maxTotalPrice = 0, minStack = 0,
        ttcBasis = "avg", belowPct = 0, belowGold = 0,
        gapPct = 0, gapGold = 0, minOthers = 1,
        maxSecondsLeft = 0, guildId = 0, requireTtc = false,
    }
end

function M.HasPriceCriterion(rule)
    return (rule.maxUnitPrice or 0) > 0 or (rule.belowPct or 0) > 0 or (rule.belowGold or 0) > 0
        or (rule.gapPct or 0) > 0 or (rule.gapGold or 0) > 0
end

-- itemId:subType:internalLevel identifies "the same item" across listings.
function M.ItemKey(link)
    if not link then return nil end
    local id, sub, level = tostring(link):match("|H%d:item:(%d+):(%d+):(%d+)")
    if not id then return nil end
    return id .. ":" .. sub .. ":" .. level
end

function M.ListingKey(l)
    if l.uniqueId and tostring(l.uniqueId) ~= "0" then return tostring(l.uniqueId) end
    return table.concat({ tostring(l.itemKey), tostring(l.seller), tostring(l.stack), tostring(l.price) }, "|")
end

function M.FormatGold(n)
    if not n then return "?" end
    n = math.floor(n + 0.5)
    local s = tostring(n)
    local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return (out:gsub("^,", ""))
end

-- store[itemKey][listingKey] = unitPrice for the current scan.
function M.Record(store, listing)
    local bucket = store[listing.itemKey]
    if not bucket then bucket = {} store[listing.itemKey] = bucket end
    bucket[M.ListingKey(listing)] = listing.unitPrice
end

function M.CheapestOther(store, listing)
    local bucket = store[listing.itemKey]
    if not bucket then return nil, 0 end
    local self_, best, count = M.ListingKey(listing), nil, 0
    for key, price in pairs(bucket) do
        if key ~= self_ then
            count = count + 1
            if not best or price < best then best = price end
        end
    end
    return best, count
end

-- Returns matched, reasons, metrics. ttc may be nil; store may be nil.
function M.Evaluate(rule, listing, ttc, store)
    if not rule.enabled or not M.HasPriceCriterion(rule) then return false end
    local text = (rule.itemText or ""):lower()
    if text ~= "" and not (listing.name or ""):lower():find(text, 1, true) then return false end
    if (rule.minQuality or 0) > 0 and (listing.quality or 0) < rule.minQuality then return false end
    if (rule.minStack or 0) > 0 and listing.stack < rule.minStack then return false end
    if (rule.minTotalPrice or 0) > 0 and listing.price < rule.minTotalPrice then return false end
    if (rule.maxTotalPrice or 0) > 0 and listing.price > rule.maxTotalPrice then return false end
    if (rule.guildId or 0) > 0 and listing.guildId ~= rule.guildId then return false end
    if (rule.maxSecondsLeft or 0) > 0 and (listing.secondsLeft or 0) > rule.maxSecondsLeft then return false end

    local reasons, metrics = {}, {}
    local unit = listing.unitPrice
    if (rule.maxUnitPrice or 0) > 0 then
        if unit > rule.maxUnitPrice then return false end
        reasons[#reasons + 1] = "unit price " .. M.FormatGold(unit) .. " <= " .. M.FormatGold(rule.maxUnitPrice)
    end

    local needsTtc = (rule.belowPct or 0) > 0 or (rule.belowGold or 0) > 0
    local basis
    if ttc then basis = ttc[M.TTC_FIELDS[rule.ttcBasis or "avg"]] end
    if basis and basis <= 0 then basis = nil end
    if needsTtc then
        if not basis then return false end
        metrics.ttcBasis = basis
        metrics.belowPct = (basis - unit) / basis * 100
        if (rule.belowPct or 0) > 0 then
            if metrics.belowPct < rule.belowPct then return false end
            reasons[#reasons + 1] = string.format("%.0f%% below TTC %s (%s)", metrics.belowPct, rule.ttcBasis, M.FormatGold(basis))
        end
        if (rule.belowGold or 0) > 0 then
            if basis - unit < rule.belowGold then return false end
            reasons[#reasons + 1] = M.FormatGold(basis - unit) .. "g below TTC " .. rule.ttcBasis
        end
    elseif rule.requireTtc and not basis then
        return false
    end

    if (rule.gapPct or 0) > 0 or (rule.gapGold or 0) > 0 then
        if not store then return false end
        local cheapest, count = M.CheapestOther(store, listing)
        if not cheapest or count < (rule.minOthers or 1) then return false end
        metrics.nextCheapest, metrics.others = cheapest, count
        metrics.gapGold = cheapest - unit
        metrics.gapPct = metrics.gapGold / cheapest * 100
        if (rule.gapPct or 0) > 0 and metrics.gapPct < rule.gapPct then return false end
        if (rule.gapGold or 0) > 0 and metrics.gapGold < rule.gapGold then return false end
        reasons[#reasons + 1] = string.format("next cheapest of %d others is %s (%.0f%% more)",
            count, M.FormatGold(cheapest), metrics.gapPct)
    end
    return true, reasons, metrics
end

-- nodes: { {index=, x=, y=, known=, wayshrine=, usable=} }
function M.NearestNode(nodes, x, y)
    local best, bestDist
    for _, n in ipairs(nodes) do
        if n.known and n.wayshrine and n.usable ~= false then
            local dx, dy = n.x - x, n.y - y
            local dist = dx * dx + dy * dy
            if not bestDist or dist < bestDist then best, bestDist = n, dist end
        end
    end
    return best
end

local WEEK = 7 * 24 * 3600
function M.TraderStale(entry, now)
    return not entry or not entry.time or now - entry.time > WEEK
end

-- Remember alerts so one listing does not notify twice.
function M.ShouldAlert(alerted, ruleName, listing, now, cooldown)
    local key = ruleName .. "#" .. M.ListingKey(listing)
    local last = alerted[key]
    if last and now - last < (cooldown or 3600) then return false end
    alerted[key] = now
    return true
end

function M.Prune(alerted, now, maxAge)
    for key, time in pairs(alerted) do
        if now - time > maxAge then alerted[key] = nil end
    end
end
