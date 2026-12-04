DealRadarModel = {}
local M = DealRadarModel

M.TTC_BASES = { "avg", "suggested", "min", "median" }
M.TTC_FIELDS = { avg = "Avg", suggested = "SuggestedPrice", min = "Min", median = "Median" }

-- "median" is the market median computed from listings seen in all guild stores, so it works without TTC.
function M.BasisLabel(basis)
    if basis == "median" then return "market median" end
    return "TTC " .. tostring(basis)
end

-- Ready-made rules; the first three are added automatically on first run.
M.PRESETS = {
    { name = "Good deal: 30% below market", ttcBasis = "median", belowPct = 30 },
    { name = "Steal: 50% below market", ttcBasis = "median", belowPct = 50 },
    { name = "Big gap: 40% under next cheapest", gapPct = 40, minOthers = 2 },
    { name = "TTC bargain: 40% below TTC avg", ttcBasis = "avg", belowPct = 40, requireTtc = true },
    { name = "Save 1,000g+ vs market", ttcBasis = "median", belowGold = 1000 },
}
M.DEFAULT_PRESETS = 3

function M.PresetRule(index)
    local rule = M.NewRule()
    for k, v in pairs(M.PRESETS[index]) do rule[k] = v end
    return rule
end

-- Adds presets whose name is not already present; returns how many were added.
function M.AddPresets(rules, first, last)
    local have, added = {}, 0
    for _, r in ipairs(rules) do have[r.name] = true end
    for i = first or 1, last or #M.PRESETS do
        if not have[M.PRESETS[i].name] then
            rules[#rules + 1] = M.PresetRule(i)
            added = added + 1
        end
    end
    return added
end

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

-- Listings are only comparable within the same guild store.
local function bucketKey(listing)
    return tostring(listing.guildId or 0) .. "|" .. tostring(listing.itemKey)
end

-- store[guild|itemKey][listingKey] = unitPrice for the current scan.
function M.Record(store, listing)
    local key = bucketKey(listing)
    local bucket = store[key]
    if not bucket then bucket = {} store[key] = bucket end
    bucket[M.ListingKey(listing)] = listing.unitPrice
end

function M.CheapestOther(store, listing)
    local bucket = store[bucketKey(listing)]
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
            reasons[#reasons + 1] = string.format("%.0f%% below %s (%s)", metrics.belowPct, M.BasisLabel(rule.ttcBasis), M.FormatGold(basis))
        end
        if (rule.belowGold or 0) > 0 then
            if basis - unit < rule.belowGold then return false end
            reasons[#reasons + 1] = M.FormatGold(basis - unit) .. "g below " .. M.BasisLabel(rule.ttcBasis)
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

-- How good a match is: the larger discount wins.
function M.Score(metrics)
    return math.max(metrics and metrics.belowPct or 0, metrics and metrics.gapPct or 0)
end

-- First rule wins ties; otherwise the rule with the biggest discount.
function M.BestRule(rules, listing, ttc, store)
    local bestRule, bestReasons, bestMetrics, bestScore
    for _, rule in ipairs(rules) do
        local ok, reasons, metrics = M.Evaluate(rule, listing, ttc, store)
        if ok then
            local score = M.Score(metrics)
            if not bestScore or score > bestScore then
                bestRule, bestReasons, bestMetrics, bestScore = rule, reasons, metrics, score
            end
        end
    end
    return bestRule, bestReasons, bestMetrics, bestScore
end

-- Keeps typed values within sane bounds.
function M.Sanitize(rule)
    for _, key in ipairs({ "belowPct", "gapPct" }) do
        rule[key] = math.min(math.max(rule[key] or 0, 0), 100)
    end
    rule.minStack = math.floor(math.max(rule.minStack or 0, 0))
    rule.minOthers = math.max(math.floor(rule.minOthers or 1), 1)
    return rule
end

function M.RuleWarning(rule)
    if not M.HasPriceCriterion(rule) then return "Set a price criterion or this rule never fires." end
    if (rule.minTotalPrice or 0) > 0 and (rule.maxTotalPrice or 0) > 0 and rule.minTotalPrice > rule.maxTotalPrice then
        return "Min total price is above max total price."
    end
    return ""
end

-- Removes deals whose listing has expired; returns how many were removed.
function M.PruneDeals(deals, now)
    local removed = 0
    for i = #deals, 1, -1 do
        local expires = deals[i].expiresAt
        if expires and now >= expires then
            table.remove(deals, i)
            removed = removed + 1
        end
    end
    return removed
end

function M.FormatMinutes(minutes)
    minutes = minutes or 0
    if minutes <= 0 then return "every visit" end
    if minutes < 60 then return minutes .. " min" end
    if minutes % 60 == 0 then return math.floor(minutes / 60) .. " h" end
    return string.format("%.1f h", minutes / 60)
end

function M.FormatAge(seconds)
    seconds = math.max(0, seconds or 0)
    if seconds < 90 then return "moments" end
    if seconds < 5400 then return math.floor(seconds / 60 + 0.5) .. " min" end
    if seconds < 129600 then return math.floor(seconds / 3600 + 0.5) .. " h" end
    return math.floor(seconds / 86400 + 0.5) .. " d"
end

-- Persistent cache of every listing seen, so it can be searched across all guild stores.
local function cacheKey(l) return tostring(l.guildId or 0) .. "|" .. M.ListingKey(l) end

function M.CacheAdd(cache, l, now, maxEntries)
    cache[cacheKey(l)] = {
        name = l.name, link = l.link, stack = l.stack, price = l.price, unitPrice = l.unitPrice,
        seller = l.seller, guildId = l.guildId, guildName = l.guildName, quality = l.quality,
        itemKey = l.itemKey, uniqueId = l.uniqueId, seen = now, expiresAt = l.secondsLeft and (now + l.secondsLeft) or nil,
    }
end

-- Median unit price of the same item across all cached guild listings, excluding the listing itself.
function M.MarketMedian(cache, l, now, minSamples)
    local own, prices = cacheKey(l), {}
    for key, e in pairs(cache) do
        if key ~= own and e.itemKey == l.itemKey and e.unitPrice and not (e.expiresAt and now >= e.expiresAt) then
            prices[#prices + 1] = e.unitPrice
        end
    end
    if #prices < (minSamples or 3) then return nil end
    table.sort(prices)
    local mid = math.floor(#prices / 2)
    if #prices % 2 == 1 then return prices[mid + 1] end
    return (prices[mid] + prices[mid + 1]) / 2
end

-- Rebuilds listings from cache entries (for evaluating saved listings without visiting stores).
function M.CacheListings(cache, now)
    local out = {}
    for _, e in pairs(cache) do
        if e.itemKey and not (e.expiresAt and now >= e.expiresAt) then
            out[#out + 1] = {
                name = e.name, link = e.link, stack = e.stack, price = e.price, unitPrice = e.unitPrice,
                seller = e.seller, guildId = e.guildId, guildName = e.guildName, quality = e.quality,
                itemKey = e.itemKey, secondsLeft = e.expiresAt and (e.expiresAt - now) or nil, uniqueId = e.uniqueId,
            }
        end
    end
    table.sort(out, function(a, b) return M.ListingKey(a) < M.ListingKey(b) end)
    return out
end

-- Reads listings TTC recorded (TamrielTradeCentre.Data.AutoRecordEntries): Guilds[guildName].PlayerListings[seller] = { {ItemLink, Amount, TotalPrice, ExpireTime}, ... }.
-- Returns unexpired listings that are not already in the cache. describe(link) -> name, quality.
function M.TtcListings(data, guildIdByName, cache, now, describe)
    local out = {}
    local recorded = data and data.AutoRecordEntries and data.AutoRecordEntries.Guilds
    if type(recorded) ~= "table" then return out end
    local known = {}
    for _, e in pairs(cache) do
        known[table.concat({ tostring(e.guildId), tostring(e.seller), tostring(e.itemKey), tostring(e.stack), tostring(e.price) }, "|")] = true
    end
    for guildName, guildData in pairs(recorded) do
        local guildId = guildIdByName[guildName]
        if guildId and type(guildData) == "table" and type(guildData.PlayerListings) == "table" then
            for seller, entries in pairs(guildData.PlayerListings) do
                for _, e in pairs(entries) do
                    local itemKey = M.ItemKey(e.ItemLink)
                    local amount, total, expire = tonumber(e.Amount), tonumber(e.TotalPrice), tonumber(e.ExpireTime)
                    if itemKey and amount and amount > 0 and total and expire and expire > now then
                        local sig = table.concat({ tostring(guildId), seller, itemKey, tostring(amount), tostring(total) }, "|")
                        if not known[sig] then
                            known[sig] = true
                            local name, quality = describe(e.ItemLink)
                            out[#out + 1] = {
                                name = name or e.ItemLink, link = e.ItemLink, quality = quality, stack = amount,
                                price = total, unitPrice = total / amount, seller = seller, guildId = guildId,
                                guildName = guildName, itemKey = itemKey, secondsLeft = expire - now,
                            }
                        end
                    end
                end
            end
        end
    end
    table.sort(out, function(a, b) return M.ListingKey(a) < M.ListingKey(b) end)
    return out
end

-- Drops expired entries, then the oldest ones beyond maxEntries.
function M.CachePrune(cache, now, maxEntries)
    local count, all = 0, {}
    for key, e in pairs(cache) do
        if e.expiresAt and now >= e.expiresAt then
            cache[key] = nil
        else
            count = count + 1
            all[#all + 1] = { key = key, seen = e.seen or 0 }
        end
    end
    if count > maxEntries then
        table.sort(all, function(a, b) return a.seen < b.seen end)
        for i = 1, count - maxEntries do cache[all[i].key] = nil end
    end
end

M.SEARCH_SORTS = { "unit", "total", "time", "guild", "recent" }

local SORT_VALUE = {
    unit = function(e) return e.unitPrice or 0 end,
    total = function(e) return e.price or 0 end,
    time = function(e) return e.expiresAt or math.huge end,
    guild = function(e) return (e.guildName or ""):lower() end,
    recent = function(e) return e.seen or 0 end,
}

-- Median unit price per item key over all unexpired cached listings (items with fewer than minSamples are omitted).
function M.Medians(cache, now, minSamples)
    local groups, out = {}, {}
    for _, e in pairs(cache) do
        if e.itemKey and e.unitPrice and not (e.expiresAt and now >= e.expiresAt) then
            local g = groups[e.itemKey]
            if not g then g = {} groups[e.itemKey] = g end
            g[#g + 1] = e.unitPrice
        end
    end
    for key, prices in pairs(groups) do
        if #prices >= (minSamples or 3) then
            table.sort(prices)
            local mid = math.floor(#prices / 2)
            out[key] = #prices % 2 == 1 and prices[mid + 1] or (prices[mid] + prices[mid + 1]) / 2
        end
    end
    return out
end

-- Fills in medians for items with too few local listings from the server-generated price table.
function M.MergeShared(medians, shared)
    if not (shared and shared.items) then return medians end
    for key, p in pairs(shared.items) do
        if medians[key] == nil and p.n and p.n >= 3 and p.m then medians[key] = p.m end
    end
    return medians
end

-- Percent below the market median (negative when above it); nil without enough data.
function M.Discount(e, medians)
    local m = e.itemKey and medians[e.itemKey]
    if not m or m <= 0 or not e.unitPrice then return nil end
    return (1 - e.unitPrice / m) * 100
end

-- Per-unit price statistics for one item over all unexpired cached listings; nil when there are none.
function M.ItemStats(cache, itemKey, now)
    local prices, stores, storeCount, sum = {}, {}, 0, 0
    for _, e in pairs(cache) do
        if e.itemKey == itemKey and e.unitPrice and not (e.expiresAt and now >= e.expiresAt) then
            prices[#prices + 1] = e.unitPrice
            sum = sum + e.unitPrice
            local g = e.guildId or 0
            if not stores[g] then stores[g] = true storeCount = storeCount + 1 end
        end
    end
    local n = #prices
    if n == 0 then return nil end
    table.sort(prices)
    local mid = math.floor(n / 2)
    local median = n % 2 == 1 and prices[mid + 1] or (prices[mid] + prices[mid + 1]) / 2
    return { n = n, min = prices[1], max = prices[n], avg = sum / n, median = median, stores = storeCount }
end

-- Tooltip lines from local stats and/or the server price entry (shared = { m, lo, n }); stack is optional.
function M.PriceLines(stats, shared, stack)
    local lines = {}
    if stats then
        lines[#lines + 1] = string.format("Deal Radar: median %s | low %s | high %s (%d listing%s, %d store%s)",
            M.FormatGold(stats.median), M.FormatGold(stats.min), M.FormatGold(stats.max),
            stats.n, stats.n == 1 and "" or "s", stats.stores, stats.stores == 1 and "" or "s")
    end
    if shared and shared.n and shared.n >= 3 and shared.m then
        lines[#lines + 1] = string.format("Shared data: median %s | low %s (%d listings)",
            M.FormatGold(shared.m), M.FormatGold(shared.lo), shared.n)
    end
    local unit = (stats and stats.n >= 3 and stats.median) or (shared and shared.n and shared.n >= 3 and shared.m) or nil
    if unit and stack and stack > 1 then
        lines[#lines + 1] = string.format("Stack of %d at median: %s", stack, M.FormatGold(unit * stack))
    end
    return lines
end

-- Suggested unit sell price: the local median, else the shared median; both need 3 samples. Returns price, source.
function M.SuggestPrice(stats, shared)
    if stats and stats.n >= 3 then return math.floor(stats.median + 0.5), "local" end
    if shared and shared.n and shared.n >= 3 and shared.m then return math.floor(shared.m + 0.5), "shared" end
    return nil
end

-- filters (all optional): minQuality, maxUnitPrice, minDiscount (percent below market median).
-- Every word of the query must appear in the item name. sort: one of M.SEARCH_SORTS (default unit price).
function M.CacheSearch(cache, query, guildId, now, sort, descending, filters)
    filters = filters or {}
    local words = {}
    for w in (query or ""):lower():gmatch("%S+") do words[#words + 1] = w end
    local medians = (filters.minDiscount or 0) > 0 and M.MergeShared(M.Medians(cache, now), filters.shared) or nil
    local out = {}
    for _, e in pairs(cache) do
        local ok = not (e.expiresAt and now >= e.expiresAt)
        if ok and (guildId or 0) > 0 and e.guildId ~= guildId then ok = false end
        if ok and (filters.minQuality or 0) > 0 and (e.quality or 0) < filters.minQuality then ok = false end
        if ok and (filters.maxUnitPrice or 0) > 0 and (e.unitPrice or 0) > filters.maxUnitPrice then ok = false end
        if ok and medians then
            local pct = M.Discount(e, medians)
            if not pct or pct < filters.minDiscount then ok = false end
        end
        if ok then
            local name = (e.name or ""):lower()
            for _, w in ipairs(words) do
                if not name:find(w, 1, true) then ok = false break end
            end
        end
        if ok then out[#out + 1] = e end
    end
    local value = SORT_VALUE[sort or "unit"] or SORT_VALUE.unit
    table.sort(out, function(a, b)
        local va, vb = value(a), value(b)
        if va ~= vb then
            if descending then return va > vb end
            return va < vb
        end
        if a.unitPrice ~= b.unitPrice then return a.unitPrice < b.unitPrice end
        return (a.link or "") .. (a.seller or "") < (b.link or "") .. (b.seller or "")
    end)
    return out
end

-- Item names from the cache matching what is being typed: prefix matches first.
function M.Suggest(cache, text, now, limit)
    local words = {}
    for w in (text or ""):lower():gmatch("%S+") do words[#words + 1] = w end
    if #words == 0 then return {} end
    local full = table.concat(words, " ")
    local seen, prefix, other = {}, {}, {}
    for _, e in pairs(cache) do
        local name = e.name or ""
        if not seen[name] and not (e.expiresAt and now >= e.expiresAt) then
            local lower, ok = name:lower(), true
            for _, w in ipairs(words) do
                if not lower:find(w, 1, true) then ok = false break end
            end
            if ok then
                seen[name] = true
                local list = lower:sub(1, #full) == full and prefix or other
                list[#list + 1] = name
            end
        end
    end
    table.sort(prefix)
    table.sort(other)
    local out = {}
    for _, list in ipairs({ prefix, other }) do
        for _, name in ipairs(list) do
            if #out >= (limit or 6) then return out end
            out[#out + 1] = name
        end
    end
    return out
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
