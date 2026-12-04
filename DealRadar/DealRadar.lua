local NAME = "DealRadar"
local M = DealRadarModel
local PAGE = 9
local CACHE_MAX = 2000
local SEARCH_ROWS = 8
local SUGGEST_ROWS = 6
local ICON_SIZE = 40
local ICON_TEXTURE = "/esoui/art/icons/servicemappins/servicepin_guildkiosk.dds"

local app = { page = 1, tab = "deals", toastToken = 0, scanStore = {}, searchText = "", searchGuild = 0, searchPage = 1 }
DealRadar = app

local QUALITY = { [0] = "Any", "White+", "Green+", "Blue+", "Purple+", "Legendary" }

local AUTOSCAN_STEPS = { 0, 5, 15, 30, 60, 180, 360, 1440 }
local DISCOUNT_STEPS = { 0, 10, 20, 30, 50 }
local PRICE_STEPS = { 0, 100, 500, 1000, 5000, 10000, 50000, 100000 }
local DEFAULTS = {
    enabled = true, sound = true, chat = true, announce = true, toast = true, showIcon = true,
    autoScan = true, autoScanMinutes = 30, lastFullScan = 0, tooltips = true, autoPrice = true,
    cooldownHours = 6, rules = {}, deals = {}, alerted = {}, traders = {}, ignoredSellers = {}, cache = {},
}

local function say(text) d("|c5EC8E6[Deal Radar]|r " .. text) end
local debugOn = false
local function dbg(text) if debugOn then d("|c888888[DR debug]|r " .. text) end end

local function control(parent, name, kind, x, y, w, h)
    local c = WINDOW_MANAGER:CreateControl(NAME .. name, parent, kind)
    c:SetAnchor(TOPLEFT, parent, TOPLEFT, x, y)
    c:SetDimensions(w, h)
    return c
end

local function label(parent, name, x, y, w, h, font, text)
    local c = control(parent, name, CT_LABEL, x, y, w, h)
    c:SetFont(font or "ZoFontGameSmall")
    c:SetText(text or "")
    return c
end

local function button(parent, name, x, y, w, h, text, callback)
    local c = CreateControlFromVirtual(NAME .. name, parent, "ZO_DefaultButton")
    c:SetAnchor(TOPLEFT, parent, TOPLEFT, x, y)
    c:SetDimensions(w, h)
    c:SetText(text)
    c:SetHandler("OnClicked", callback)
    return c
end

-- Uses ZO's own edit-box templates so the box gets focus and accepts typing.
local function editBox(parent, name, x, y, w, h)
    local bg = CreateControlFromVirtual(NAME .. name .. "Bg", parent, "ZO_EditBackdrop")
    bg:SetAnchor(TOPLEFT, parent, TOPLEFT, x, y)
    bg:SetDimensions(w, h)
    local e = CreateControlFromVirtual(NAME .. name, bg, "ZO_DefaultEditForBackdrop")
    e:SetMaxInputChars(60)
    e:SetMouseEnabled(true)
    e:SetEditEnabled(true)
    e:SetHandler("OnEscape", function(c) c:LoseFocus() end)
    e:SetHandler("OnEnter", function(c) c:LoseFocus() end)
    bg:SetMouseEnabled(true)
    bg:SetHandler("OnMouseDown", function() e:TakeFocus() end)
    return e, bg
end

local function raise(window)
    window:SetDrawTier(DT_HIGH)
    window:SetDrawLayer(DL_OVERLAY)
end

local function guildChoices()
    local list = { { id = 0, name = "Any guild" } }
    for i = 1, GetNumGuilds() do
        local id = GetGuildId(i)
        list[#list + 1] = { id = id, name = GetGuildName(id) }
    end
    return list
end

local function guildName(id)
    if not id or id == 0 then return "Any guild" end
    local name = GetGuildName(id)
    return (name and name ~= "") and name or ("Guild " .. id)
end

-- Listing reading ------------------------------------------------------------

local function ttcInfo(link)
    if TamrielTradeCentre ~= nil and TamrielTradeCentrePrice ~= nil then
        local ok, info = pcall(TamrielTradeCentrePrice.GetPriceInfo, TamrielTradeCentrePrice, link)
        if ok then return info end
    end
    return nil
end

-- TTC prices (if installed) plus the market median from all listings seen so far.
local function referencePrices(l, cache, now)
    local info = {}
    local t = ttcInfo(l.link)
    if t then info.Avg, info.Min, info.SuggestedPrice = t.Avg, t.Min, t.SuggestedPrice end
    info.Median = M.MarketMedian(cache, l, now)
    if info.Median == nil and DealRadarPriceData and DealRadarPriceData.items then
        local p = DealRadarPriceData.items[l.itemKey]
        if p and p.n and p.n >= 3 then info.Median = p.m end
    end
    return info
end

local function readListings(guildId, count)
    local listings = {}
    for i = 1, count or 0 do
        local _, name, quality, stack, seller, secondsLeft, price, currency, uniqueId, perUnit =
            GetTradingHouseSearchResultItemInfo(i)
        local link = GetTradingHouseSearchResultItemLink(i)
        local isGold = currency == nil or CURT_MONEY == nil or currency == CURT_MONEY
        local itemKey = M.ItemKey(link)
        if isGold and itemKey and price and stack and stack > 0 then
            listings[#listings + 1] = {
                name = zo_strformat("<<C:1>>", name), link = link, quality = quality, stack = stack,
                seller = seller, secondsLeft = secondsLeft, price = price, uniqueId = uniqueId,
                unitPrice = perUnit and perUnit > 0 and perUnit or price / stack,
                itemKey = itemKey, guildId = guildId, guildName = guildName(guildId),
            }
        end
    end
    return listings
end

-- Trader / wayshrine ---------------------------------------------------------

local function currentMapNodes()
    local nodes = {}
    for i = 1, GetNumFastTravelNodes() do
        local known, name, x, y, _, _, poiType, here, locked = GetFastTravelNodeInfo(i)
        if known and here and poiType == POI_TYPE_WAYSHRINE then
            nodes[#nodes + 1] = { index = i, name = name, x = x, y = y, known = true, wayshrine = true, usable = not locked }
        end
    end
    return nodes
end

function app:LearnTrader(guildId)
    if not guildId or guildId == 0 then return false end
    local x, y = GetMapPlayerPosition("player")
    if not x or (x == 0 and y == 0) then return false end
    local node = M.NearestNode(currentMapNodes(), x, y)
    if not node then return false end
    self.sv.traders[guildId] = {
        node = node.index, nodeName = zo_strformat("<<C:1>>", node.name),
        zone = GetPlayerLocationName and GetPlayerLocationName() or "", time = GetTimeStamp(),
    }
    return true
end

function app:Teleport(deal)
    if not deal then return end
    local trader = self.sv.traders[deal.guildId]
    if not trader then
        say("Trader location for " .. (deal.guildName or "this guild") .. " is unknown. Open that guild's trader once and it will be learned.")
        return
    end
    if IsUnitDead("player") then say("You cannot travel while dead.") return end
    if M.TraderStale(trader, GetTimeStamp()) then
        say("Trader location is over a week old; traders rotate weekly, so this may be wrong.")
    end
    say("Travelling to " .. trader.nodeName .. " (nearest wayshrine to the trader when it was last visited).")
    FastTravelToNode(trader.node)
end

-- Notifications --------------------------------------------------------------

local function dealText(deal)
    local text = string.format("%s x%d for %sg (%sg each) - %s",
        deal.link or deal.name, deal.stack, M.FormatGold(deal.price), M.FormatGold(deal.unitPrice), deal.guildName)
    return text
end

function app:ShowToast(deal, extra)
    local t = self.toast
    if not t then return end
    self.toastDeal = deal
    t.title:SetText("DEAL: " .. deal.name)
    t.body:SetText(string.format("%s x%d for %sg (%sg each)\n%s\nRule: %s\n%s%s", deal.name, deal.stack,
        M.FormatGold(deal.price), M.FormatGold(deal.unitPrice), deal.guildName, deal.rule, deal.reasons,
        extra > 0 and ("\n+" .. extra .. " more in the Deals list") or ""))
    t.window:SetHidden(false)
    self.toastToken = self.toastToken + 1
    local token = self.toastToken
    zo_callLater(function()
        if token == self.toastToken then t.window:SetHidden(true) end
    end, 20000)
end

local CHAT_LIMIT = 3

-- One chat line per deal (capped), one screen alert, one sound and one popup per scan.
function app:Notify(found, quiet)
    local sv = self.sv
    if #found == 0 then return end
    local best = found[1]
    for i, deal in ipairs(found) do
        if (deal.score or 0) > (best.score or 0) then best = deal end
        table.insert(sv.deals, i, deal)
    end
    while #sv.deals > 100 do table.remove(sv.deals) end
    if quiet then
        if self.window and not self.window:IsHidden() then self:Refresh() end
        return
    end
    if sv.chat then
        for i = 1, math.min(#found, CHAT_LIMIT) do
            say(dealText(found[i]) .. " | " .. found[i].rule .. ": " .. found[i].reasons)
        end
        if #found > CHAT_LIMIT then say("+" .. (#found - CHAT_LIMIT) .. " more deals in this scan (see /dealradar).") end
    end
    local text = #found == 1
        and ("Deal: " .. best.name .. " " .. M.FormatGold(best.unitPrice) .. "g each")
        or (#found .. " deals found, best: " .. best.name .. " " .. M.FormatGold(best.unitPrice) .. "g each")
    if sv.announce and ZO_Alert then
        ZO_Alert(UI_ALERT_CATEGORY_ALERT, sv.sound and SOUNDS and SOUNDS.NEW_NOTIFICATION or nil, text)
    elseif sv.sound and PlaySound and SOUNDS then
        PlaySound(SOUNDS.NEW_NOTIFICATION)
    end
    if sv.toast then self:ShowToast(best, #found - 1) end
    if self.window and not self.window:IsHidden() then self:Refresh() end
end

function app:PruneDeals(now)
    local deals = self.sv.deals
    local selected = self.selectedDeal
    local removed = M.PruneDeals(deals, now)
    if selected then
        local still = false
        for _, deal in ipairs(deals) do if deal == selected then still = true break end end
        if not still then self.selectedDeal = nil end
    end
    return removed
end

function app:Process(listings, quiet, store)
    local sv = self.sv
    if not sv.enabled then return 0 end
    store = store or self.scanStore
    for _, l in ipairs(listings) do M.Record(store, l) end
    local now, found = GetTimeStamp(), {}
    M.Prune(sv.alerted, now, 7 * 24 * 3600)
    self:PruneDeals(now)
    for _, l in ipairs(listings) do
        if not (sv.ignoredSellers and sv.ignoredSellers[l.seller]) then
            local ref = referencePrices(l, sv.cache, now)
            local rule, reasons, metrics, score = M.BestRule(sv.rules, l, ref, store)
            if rule and M.ShouldAlert(sv.alerted, rule.name, l, now, sv.cooldownHours * 3600) then
                found[#found + 1] = {
                    name = l.name, link = l.link, stack = l.stack, price = l.price, unitPrice = l.unitPrice,
                    seller = l.seller, guildId = l.guildId, guildName = l.guildName, rule = rule.name,
                    reasons = table.concat(reasons, "; "), ttcAvg = ref.Avg, marketMedian = ref.Median,
                    nextCheapest = metrics.nextCheapest, time = now, score = score,
                    expiresAt = l.secondsLeft and (now + l.secondsLeft) or nil,
                }
            end
        end
    end
    self:Notify(found, quiet)
    return #found
end

-- Evaluates every saved listing against the current rules without visiting stores or alerting.
function app:RescanCache()
    local now = GetTimeStamp()
    M.CachePrune(self.sv.cache, now, CACHE_MAX)
    return self:Process(M.CacheListings(self.sv.cache, now), true, {})
end

-- Optional: pulls in listings that Tamriel Trade Centre recorded itself. Relies on TTC's internal saved data layout.
function app:ImportTtc()
    local data = TamrielTradeCentre ~= nil and TamrielTradeCentre.Data or nil
    if type(data) ~= "table" or type(data.AutoRecordEntries) ~= "table" then
        say("No recorded TTC listings found. TTC must be installed and its \"auto record store entries\" setting on.")
        return 0, 0
    end
    local byName = {}
    for i = 1, GetNumGuilds() do
        local id = GetGuildId(i)
        byName[GetGuildName(id)] = id
    end
    local now = GetTimeStamp()
    local ok, listings = pcall(M.TtcListings, data, byName, self.sv.cache, now, function(link)
        local name = GetItemLinkName and zo_strformat("<<C:1>>", GetItemLinkName(link)) or nil
        return name, GetItemLinkQuality and GetItemLinkQuality(link) or nil
    end)
    if not ok then say("TTC data could not be read (its format may have changed): " .. tostring(listings)) return 0, 0 end
    for _, l in ipairs(listings) do M.CacheAdd(self.sv.cache, l, now) end
    M.CachePrune(self.sv.cache, now, CACHE_MAX)
    return #listings, self:RescanCache()
end

-- Stores what a result page contains; errors are reported in chat instead of failing silently.
function app:HandleResults(guildId, count, page, hasMore)
    dbg(string.format("results: guild=%s items=%s page=%s more=%s scan=%s", tostring(guildId), tostring(count),
        tostring(page), tostring(hasMore), tostring(self.scan and self.scan.state)))
    if not guildId or not count then return end
    if page == 0 then self.scanStore = {} end
    local listings = readListings(guildId, count)
    local now = GetTimeStamp()
    for _, l in ipairs(listings) do M.CacheAdd(self.sv.cache, l, now) end
    M.CachePrune(self.sv.cache, now, CACHE_MAX)
    self.lastScan = { time = now, items = count, kept = #listings, guildId = guildId }
    local scan = self.scan
    local found = self:Process(listings, scan ~= nil)
    if scan then
        scan.deals = scan.deals + found
        self:OnScanResults(guildId, count, page, hasMore)
    end
    if self.window and not self.window:IsHidden() and self.tab == "search" then self:RefreshSearch() end
end

-- Item prices in tooltips and sell price suggestion ---------------------------

local function sharedEntry(key)
    return DealRadarPriceData and DealRadarPriceData.items and DealRadarPriceData.items[key] or nil
end

local function priceLines(link, stack)
    local key = M.ItemKey(link)
    if not key then return {}, nil end
    local stats = M.ItemStats(app.sv.cache, key, GetTimeStamp())
    return M.PriceLines(stats, sharedEntry(key), stack), M.SuggestPrice(stats, sharedEntry(key))
end

-- Wraps tooltip[method] so every item tooltip it shows gets our price lines. linkFor(...) -> link, stack.
local function hookTooltip(tooltip, method, linkFor)
    local original = tooltip and tooltip[method]
    if not original then return end
    tooltip[method] = function(self, ...)
        local result = original(self, ...)
        local ok, err = pcall(function(...)
            if not (app.sv and app.sv.tooltips) then return end
            local link, stack = linkFor(...)
            if not link then return end
            for _, text in ipairs((priceLines(link, stack))) do
                self:AddLine(text, "ZoFontGame", 0.37, 0.78, 0.9)
            end
        end, ...)
        if not ok then dbg("tooltip: " .. tostring(err)) end
        return result
    end
end

local function installTooltipHooks()
    local function stackOf(fn, ...) return fn and select(4, fn(...)) end
    for _, tip in ipairs({ ItemTooltip, PopupTooltip }) do
        hookTooltip(tip, "SetLink", function(link) return link end)
    end
    hookTooltip(ItemTooltip, "SetBagItem", function(bag, slot)
        return GetItemLink(bag, slot), GetSlotStackSize and GetSlotStackSize(bag, slot)
    end)
    hookTooltip(ItemTooltip, "SetTradingHouseItem", function(i)
        return GetTradingHouseSearchResultItemLink(i), stackOf(GetTradingHouseSearchResultItemInfo, i)
    end)
    if GetTradingHouseListingItemLink then
        hookTooltip(ItemTooltip, "SetTradingHouseListing", function(i)
            return GetTradingHouseListingItemLink(i), stackOf(GetTradingHouseListingItemInfo, i)
        end)
    end
    if GetLootItemLink then hookTooltip(ItemTooltip, "SetLootItem", function(id) return GetLootItemLink(id) end) end
    if GetStoreItemLink then hookTooltip(ItemTooltip, "SetStoreItem", function(i) return GetStoreItemLink(i) end) end
    if GetAttachedItemLink then
        hookTooltip(ItemTooltip, "SetAttachedMailItem", function(mail, i) return GetAttachedItemLink(mail, i) end)
    end
end

-- When an item is put up for sale, fills in the sell price from the market median (like TTC's auto recommend).
function app:OnPendingPost(slotId, isPending)
    if not (self.sv.autoPrice and isPending and slotId) then return end
    local link = GetItemLink(BAG_BACKPACK, slotId)
    local key = M.ItemKey(link)
    if not key then return end
    local stats = M.ItemStats(self.sv.cache, key, GetTimeStamp())
    local unit, source = M.SuggestPrice(stats, sharedEntry(key))
    if not unit then
        say("No price data for this item yet, set the price yourself.")
        return
    end
    local stack = GetSlotStackSize and GetSlotStackSize(BAG_BACKPACK, slotId) or 1
    local total = unit * math.max(stack, 1)
    TRADING_HOUSE:SetPendingPostPrice(total)
    zo_callLater(function() TRADING_HOUSE:SetPendingPostPrice(total) end, 50) -- the stock UI resets it once
    say(string.format("Suggested price %s (%s per unit, %s data, %s).", M.FormatGold(total), M.FormatGold(unit), source,
        stats and (stats.n .. " listings") or "server table"))
end

function app:PrintPrice(link)
    local lines, unit = priceLines(link, nil)
    if #lines == 0 then say("No price data for that item yet.") return end
    for _, text in ipairs(lines) do say(text) end
    if unit then say("Suggested unit sell price: " .. M.FormatGold(unit)) end
end

local function installSellHook()
    if TRADING_HOUSE and ZO_PostHook and TRADING_HOUSE.OnPendingPostItemUpdated then
        ZO_PostHook(TRADING_HOUSE, "OnPendingPostItemUpdated", function(_, slotId, isPending)
            local ok, err = pcall(app.OnPendingPost, app, slotId, isPending)
            if not ok then dbg("sell hook: " .. tostring(err)) end
        end)
    end
end

function app:Guarded(fn, ...)
    local ok, err = pcall(fn, self, ...)
    if not ok and err ~= self.lastError then
        self.lastError = err
        say("Error while reading store results: " .. tostring(err))
    end
end

-- Primary event: carries the guild, item count and page directly.
function app:OnSearchResults(guildId, numItems, page, hasMore)
    self:HandleResults(guildId, numItems, page, hasMore)
end

-- Fallback used by the stock UI; duplicates are harmless (same keys, alerts are de-duplicated).
function app:OnSearchResponse(responseType, result)
    dbg("response event: type=" .. tostring(responseType) .. " result=" .. tostring(result))
    if responseType ~= TRADING_HOUSE_RESULT_SEARCH_PENDING or result ~= TRADING_HOUSE_RESULT_SUCCESS then return end
    local count, page, hasMore = GetTradingHouseSearchResultsInfo()
    self:HandleResults(GetSelectedTradingHouseGuildId(), count, page, hasMore)
end

-- Store scanner: loads every result page of one or all guild stores while you stand at a trader.
local SCAN_TICK_MS = 500
local SCAN_PAGE_TIMEOUT = 20
local SCAN_MAX_PAGES = 300

function app:ScanAvailable()
    if not (ExecuteTradingHouseSearch and GetTradingHouseCooldownRemaining and GetInteractionType and INTERACTION_TRADINGHOUSE) then
        say("Store scanning is not available in this game version.")
        return false
    end
    if GetInteractionType() ~= INTERACTION_TRADINGHOUSE then
        say("Stand at a guild trader and open its store first, then start the scan.")
        return false
    end
    return true
end

-- Guilds whose store can actually be opened at a trader (not every guild has one).
local function tradingHouseGuildIds()
    local ids = {}
    if GetNumTradingHouseGuilds and GetTradingHouseGuildDetails then
        for i = 1, GetNumTradingHouseGuilds() do ids[#ids + 1] = (GetTradingHouseGuildDetails(i)) end
    else
        for i = 1, GetNumGuilds() do ids[#ids + 1] = GetGuildId(i) end
    end
    return ids
end

function app:StartScan(all)
    if self.scan then say("A scan is already running. Use Stop scan or /dealradar stop.") return end
    if not self:ScanAvailable() then return end
    local ids = {}
    if all then
        ids = tradingHouseGuildIds()
    else
        ids[1] = GetSelectedTradingHouseGuildId()
    end
    if #ids == 0 or not ids[1] then say("No guild store available to scan.") return end
    self.scan = { ids = ids, gi = 1, page = 0, items = 0, pages = 0, deals = 0, state = "select", selectTries = 0, all = all }
    say("Scanning " .. #ids .. " guild store(s). The store window will flip through pages; this can take a few minutes.")
    self:UpdateScanBar()
    self:ScanTick()
end

-- Button next to the stock store window: scan all stores / show progress / stop.
function app:CreateScanBar()
    local bar = WINDOW_MANAGER:CreateTopLevelWindow(NAME .. "ScanBar")
    self.scanBar = bar
    bar:SetDimensions(420, 30)
    bar:SetHidden(true)
    raise(bar)
    local anchor = ZO_TradingHouse
    bar:SetAnchor(BOTTOMLEFT, anchor or GuiRoot, anchor and TOPLEFT or TOPLEFT, 0, anchor and -4 or 4)
    self.scanBarButton = button(bar, "ScanBarButton", 0, 0, 420, 30, "", function()
        if self.scan then self:FinishScan("stopped") else self:StartScan(true) end
    end)
end

function app:UpdateScanBar()
    if not self.scanBar then return end
    local progress = self:ScanProgress()
    self.scanBarButton:SetText(progress and ("Deal Radar: " .. progress .. "  (click to stop)") or "Deal Radar: scan ALL my guild stores")
end

function app:OnTraderOpened()
    if self.scanBar then
        self.scanBar:SetHidden(false)
        self:UpdateScanBar()
    end
    local sv = self.sv
    if not (sv.autoScan and sv.enabled) or self.scan then return end
    if GetTimeStamp() - (sv.lastFullScan or 0) < (sv.autoScanMinutes or 30) * 60 then
        dbg("auto-scan skipped: all stores were scanned recently")
        return
    end
    zo_callLater(function()
        self:Guarded(function()
            if not self.scan and GetInteractionType() == INTERACTION_TRADINGHOUSE then
                say("Auto-scan: reading all your guild stores (turn off in Settings).")
                self:StartScan(true)
            end
        end)
    end, 2500)
end

function app:OnTraderClosed()
    if self.scanBar then self.scanBar:SetHidden(true) end
end

function app:ScanProgress()
    local s = self.scan
    if not s then return nil end
    return string.format("Scanning %s (store %d of %d), page %d: %d listings so far", guildName(s.ids[s.gi] or s.ids[#s.ids]),
        math.min(s.gi, #s.ids), #s.ids, s.page + 1, s.items)
end

function app:OnStoreError(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    dbg("store error event: " .. table.concat(parts, ", "))
    local s = self.scan
    if s and (s.state == "waiting" or s.state == "request") then
        say("The store reported an error; skipping " .. guildName(s.ids[s.gi]) .. ".")
        self:NextScanGuild()
    end
end

function app:FinishScan(reason)
    local s = self.scan
    if not s then return end
    self.scan = nil
    if not reason and s.all then self.sv.lastFullScan = GetTimeStamp() end
    self:UpdateScanBar()
    say(string.format("Scan %s: %d listings on %d pages (%d saved in total).%s", reason or "finished", s.items, s.pages,
        (self:CacheSummary()), s.deals > 0 and (" " .. s.deals .. " deal(s) found - see the Deals tab.") or ""))
    if s.deals > 0 and self.sv.announce and ZO_Alert then
        ZO_Alert(UI_ALERT_CATEGORY_ALERT, self.sv.sound and SOUNDS and SOUNDS.NEW_NOTIFICATION or nil,
            s.deals .. " deal(s) found while scanning")
    end
    if self.window and not self.window:IsHidden() then self:Refresh() end
end

function app:NextScanGuild()
    local s = self.scan
    s.gi, s.state, s.selectTries, s.page = s.gi + 1, "select", 0, 0
end

function app:OnScanResults(guildId, count, page, hasMore)
    local s = self.scan
    if not s or s.state ~= "waiting" or guildId ~= s.ids[s.gi] or page ~= s.page then return end
    s.items, s.pages = s.items + count, s.pages + 1
    if hasMore and s.page < SCAN_MAX_PAGES then
        s.page, s.state = s.page + 1, "request"
    else
        self:NextScanGuild()
    end
end

-- Single polling chain: waits out the store's search cooldown between pages.
function app:ScanTick()
    local s = self.scan
    if not s then return end
    local function later() self:UpdateScanBar() zo_callLater(function() self:Guarded(self.ScanTick) end, SCAN_TICK_MS) end
    if GetInteractionType() ~= INTERACTION_TRADINGHOUSE then self:FinishScan("stopped (left the trader)") return end
    if s.gi > #s.ids then self:FinishScan() return end
    local id, now = s.ids[s.gi], GetTimeStamp()
    if s.state == "select" then
        if GetSelectedTradingHouseGuildId() == id then
            s.state, s.page = "request", 0
            if s.switched then s.switched = nil later() return end
        else
            if GetTradingHouseCooldownRemaining() > 0 then later() return end
            s.selectTries = s.selectTries + 1
            if s.selectTries > 6 then
                say("Could not open the store of " .. guildName(id) .. "; skipped.")
                self:NextScanGuild()
            else
                dbg("selecting store " .. guildName(id))
                SelectTradingHouseGuildId(id)
                s.switched = true
            end
            later()
            return
        end
    end
    if s.state == "request" then
        if GetTradingHouseCooldownRemaining() > 0 then later() return end
        local sort = TRADING_HOUSE_SORT_SALE_PRICE_PER_UNIT or TRADING_HOUSE_SORT_SALE_PRICE
        local order = ZO_SORT_ORDER_UP
        if order == nil then order = true end
        dbg(string.format("request page %d of %s (sort=%s)", s.page, guildName(id), tostring(sort)))
        local ok, err
        if s.page == 0 then
            ClearAllTradingHouseSearchTerms()
            ok, err = pcall(ExecuteTradingHouseSearch, 0, sort, order, false)
        else
            ok, err = pcall(ExecuteTradingHouseSearch, s.page, sort, order, true)
        end
        if not ok then
            say("Search request failed: " .. tostring(err))
            self:FinishScan("aborted")
            return
        end
        s.state, s.since = "waiting", now
    elseif s.state == "waiting" and now - s.since > SCAN_PAGE_TIMEOUT then
        say("No answer from the store of " .. guildName(id) .. "; skipped.")
        self:NextScanGuild()
    end
    later()
end

function app:CacheSummary()
    local n, guilds = 0, {}
    for _, e in pairs(self.sv.cache) do
        n = n + 1
        guilds[e.guildId or 0] = true
    end
    local g = 0
    for _ in pairs(guilds) do g = g + 1 end
    return n, g
end

function app:StatusText()
    local n, g = self:CacheSummary()
    local progress = self:ScanProgress()
    if progress then return string.format("%s (%d saved from %d guild stores)", progress, n, g) end
    local last = self.lastScan
    local lastText = last and string.format("last page: %d items from %s, %s ago", last.items, guildName(last.guildId),
        M.FormatAge(GetTimeStamp() - last.time)) or "no store page read this session"
    return string.format("%d saved listings from %d guild stores; %s", n, g, lastText)
end

-- UI -------------------------------------------------------------------------

local FIELDS = {
    { "name", "Rule name", "text" },
    { "itemText", "Item name contains", "text" },
    { "maxUnitPrice", "Max price per unit (g)", "number" },
    { "belowPct", "At least % below reference price", "number" },
    { "belowGold", "At least gold below reference price", "number" },
    { "gapPct", "% under next cheapest listing", "number" },
    { "gapGold", "Gold under next cheapest", "number" },
    { "minOthers", "Min other listings to compare", "number" },
    { "minTotalPrice", "Min total price (g)", "number" },
    { "maxTotalPrice", "Max total price (g)", "number" },
    { "minStack", "Min stack size", "number" },
    { "maxHoursLeft", "Max hours left", "number" },
}

local function fieldValue(rule, key)
    if key == "maxHoursLeft" then return (rule.maxSecondsLeft or 0) / 3600 end
    return rule[key]
end

local function setField(rule, key, kind, text)
    if kind == "text" then rule[key] = text return end
    local n = tonumber((text:gsub(",", ""))) or 0
    if n < 0 then n = 0 end
    if key == "maxHoursLeft" then rule.maxSecondsLeft = math.floor(n * 3600) else rule[key] = n end
    M.Sanitize(rule)
end

function app:SelectedRule() return self.sv.rules[self.ruleIndex or 0] end

local RULE_ROWS = 10

function app:RefreshRules()
    local rule = self:SelectedRule()
    local pages = math.max(1, math.ceil(#self.sv.rules / RULE_ROWS))
    self.rulePage = math.min(math.max(1, self.rulePage or 1), pages)
    local offset = (self.rulePage - 1) * RULE_ROWS
    for i, row in ipairs(self.ruleRows) do
        local index = offset + i
        local r = self.sv.rules[index]
        row.index = index
        row.button:SetHidden(not r)
        if r then row.button:SetText((r.enabled and "[on] " or "[off] ") .. r.name .. (index == self.ruleIndex and "  <" or "")) end
    end
    self.rulePageLabel:SetText(string.format("%d rules | page %d/%d", #self.sv.rules, self.rulePage, pages))
    self.fieldBusy = true
    for _, f in ipairs(self.fieldControls) do
        f.edit:SetHidden(not rule)
        f.bg:SetHidden(not rule)
        f.label:SetHidden(not rule)
        if rule then f.edit:SetText(tostring(fieldValue(rule, f.key) or "")) end
    end
    self.fieldBusy = false
    for _, b in ipairs(self.ruleButtons) do b:SetHidden(not rule) end
    if rule then
        self.ruleButtons.toggle:SetText(rule.enabled and "Disable" or "Enable")
        self.ruleButtons.basis:SetText("Compare to: " .. M.BasisLabel(rule.ttcBasis))
        self.ruleButtons.quality:SetText("Quality: " .. QUALITY[rule.minQuality or 0])
        self.ruleButtons.guild:SetText("Guild: " .. guildName(rule.guildId))
        self.ruleButtons.ttc:SetText("Need TTC data: " .. (rule.requireTtc and "yes" or "no"))
        self.ruleWarn:SetText(M.RuleWarning(rule))
    else
        self.ruleWarn:SetText("")
    end
end

function app:RefreshDeals()
    local deals = self.sv.deals
    local pages = math.max(1, math.ceil(#deals / PAGE))
    self.page = math.min(math.max(1, self.page), pages)
    for i, row in ipairs(self.dealRows) do
        local deal = deals[(self.page - 1) * PAGE + i]
        row.data = deal
        row.control:SetHidden(not deal)
        if deal then
            row.name:SetText(string.format("%s x%d", deal.name, deal.stack))
            row.price:SetText(M.FormatGold(deal.unitPrice) .. "g ea")
            row.guild:SetText(deal.guildName or "")
            row.highlight:SetHidden(deal ~= self.selectedDeal)
        end
    end
    self.count:SetText(string.format("%d deals  |  page %d/%d", #deals, self.page, pages))
    local d_ = self.selectedDeal
    if d_ then
        local trader = self.sv.traders[d_.guildId]
        local where = trader and (trader.nodeName .. (M.TraderStale(trader, GetTimeStamp()) and " (location older than a week)" or ""))
            or "unknown - open this guild's trader once"
        self.detailTitle:SetText(d_.name)
        self.detail:SetText(string.format(
            "Stack: %d\nTotal: %sg\nPer unit: %sg\nTTC avg: %s\nMarket median: %s\nNext cheapest seen: %s\nSeller: %s\nGuild: %s\nNearest wayshrine: %s\n\nRule: %s\nWhy: %s",
            d_.stack, M.FormatGold(d_.price), M.FormatGold(d_.unitPrice),
            d_.ttcAvg and (M.FormatGold(d_.ttcAvg) .. "g") or "no TTC data",
            d_.marketMedian and (M.FormatGold(d_.marketMedian) .. "g") or "not enough listings",
            d_.nextCheapest and (M.FormatGold(d_.nextCheapest) .. "g") or "n/a",
            d_.seller or "?", d_.guildName or "?", where, d_.rule, d_.reasons))
    else
        self.detailTitle:SetText(#deals == 0 and "No deals yet" or "")
        local active = 0
        for _, r in ipairs(self.sv.rules) do if r.enabled then active = active + 1 end end
        self.detail:SetText(#deals == 0 and string.format(
            "%d active rules, %d saved listings.\n\nDeals appear when a listing is far below its reference price (TTC or the market median across your guild stores).\n\nBrowse guild stores to collect listings, press \"Rescan saved listings\", or add ready-made filters in the Rules tab (\"Add preset filters\").",
            active, (function() local n = 0 for _ in pairs(self.sv.cache) do n = n + 1 end return n end)())
            or "Select a deal.")
    end
end

function app:RefreshSettings()
    local sv = self.sv
    local function yn(v) return v and "on" or "off" end
    self.settingButtons.enabled:SetText("Monitoring: " .. yn(sv.enabled))
    self.settingButtons.chat:SetText("Chat message: " .. yn(sv.chat))
    self.settingButtons.announce:SetText("Screen alert: " .. yn(sv.announce))
    self.settingButtons.toast:SetText("Popup with teleport: " .. yn(sv.toast))
    self.settingButtons.sound:SetText("Sound: " .. yn(sv.sound))
    self.settingButtons.cooldown:SetText("Re-alert after: " .. sv.cooldownHours .. "h")
    self.settingButtons.icon:SetText("Launcher icon: " .. yn(sv.showIcon))
    self.settingButtons.autoScan:SetText("Auto-scan all stores on opening a trader: " .. yn(sv.autoScan))
    self.settingButtons.autoScanEvery:SetText("Auto-scan at most every: " .. M.FormatMinutes(sv.autoScanMinutes))
    self.settingButtons.tooltips:SetText("Prices in item tooltips: " .. yn(sv.tooltips))
    self.settingButtons.autoPrice:SetText("Suggest sell price when posting: " .. yn(sv.autoPrice))
end

function app:ApplyIcon()
    local icon = self.icon
    if not icon then return end
    icon:ClearAnchors()
    icon:SetAnchor(TOPLEFT, GuiRoot, TOPLEFT, self.sv.iconX or 40, self.sv.iconY or 260)
    icon:SetHidden(not self.sv.showIcon)
end

-- Small draggable launcher button; click opens or closes the window.
function app:CreateIcon()
    local icon = WINDOW_MANAGER:CreateTopLevelWindow(NAME .. "Icon")
    self.icon = icon
    icon:SetDimensions(ICON_SIZE, ICON_SIZE)
    icon:SetMovable(true)
    icon:SetMouseEnabled(true)
    icon:SetClampedToScreen(true)
    raise(icon)
    local bg = control(icon, "IconBg", CT_BACKDROP, 0, 0, ICON_SIZE, ICON_SIZE)
    bg:SetCenterColor(0.03, 0.07, 0.09, 0.9)
    bg:SetEdgeColor(0.37, 0.78, 0.9, 1)
    local tex = control(icon, "IconTex", CT_TEXTURE, 4, 4, ICON_SIZE - 8, ICON_SIZE - 8)
    tex:SetTexture(ICON_TEXTURE)
    local downX, downY
    icon:SetHandler("OnMoveStop", function()
        self.sv.iconX, self.sv.iconY = icon:GetLeft(), icon:GetTop()
    end)
    icon:SetHandler("OnMouseDown", function()
        downX, downY = icon:GetLeft(), icon:GetTop()
    end)
    icon:SetHandler("OnMouseUp", function(_, btn, inside)
        local dragged = icon:GetLeft() ~= downX or icon:GetTop() ~= downY
        if btn == MOUSE_BUTTON_INDEX_LEFT and inside and not dragged then self:Toggle() end
    end)
    icon:SetHandler("OnMouseEnter", function()
        if InitializeTooltip and InformationTooltip then
            InitializeTooltip(InformationTooltip, icon, BOTTOM, 0, -4)
            SetTooltipText(InformationTooltip, "Deal Radar (drag to move)")
        end
    end)
    icon:SetHandler("OnMouseExit", function()
        if ClearTooltip and InformationTooltip then ClearTooltip(InformationTooltip) end
    end)
    self:ApplyIcon()
end

function app:RefreshSuggest()
    local names = {}
    if self.suggestOn and self.tab == "search" then
        names = M.Suggest(self.sv.cache, self.searchText, GetTimeStamp(), SUGGEST_ROWS)
        -- nothing to suggest once the box already holds the only match
        if #names == 1 and names[1]:lower() == (self.searchText or ""):lower() then names = {} end
    end
    self.suggestBg:SetHidden(#names == 0)
    for i, row in ipairs(self.suggestRows) do
        row.name = names[i]
        row.control:SetHidden(not names[i])
        if names[i] then row.control:SetText(names[i]) end
    end
end

function app:TeleportToResult(e)
    if not self.sv.traders[e.guildId] then self:Teleport(e) return end
    self:Teleport(e)
    say("At the trader, open " .. (e.guildName or "the guild") .. "'s store and search \"" .. e.name .. "\" to buy.")
end

function app:RefreshSearch()
    local sort = self.searchSort or "unit"
    local f = self.searchFilters
    f.shared = DealRadarPriceData
    local results = M.CacheSearch(self.sv.cache, self.searchText, self.searchGuild, GetTimeStamp(), sort, self.searchDesc, f)
    local pages = math.max(1, math.ceil(#results / SEARCH_ROWS))
    self.searchPage = math.min(math.max(1, self.searchPage), pages)
    self.searchGuildButton:SetText("Guild: " .. guildName(self.searchGuild))
    self.filterButtons.quality:SetText("Quality: " .. QUALITY[f.minQuality])
    self.filterButtons.discount:SetText(f.minDiscount > 0 and ("Below median: " .. f.minDiscount .. "%+") or "Below median: any")
    self.filterButtons.price:SetText(f.maxUnitPrice > 0 and ("Max price: " .. M.FormatGold(f.maxUnitPrice) .. "g") or "Max price: any")
    local base = { unit = "Unit price", total = "Total", time = "Time left", guild = "Guild", recent = "Newest" }
    for key, b in pairs(self.sortButtons) do
        b:SetText(base[key] .. (key == sort and (self.searchDesc and " v" or " ^") or ""))
    end
    local now = GetTimeStamp()
    local medians = M.MergeShared(M.Medians(self.sv.cache, now), DealRadarPriceData)
    for i, row in ipairs(self.searchRows) do
        local e = results[(self.searchPage - 1) * SEARCH_ROWS + i]
        row.data = e
        row.control:SetHidden(not e)
        if e then
            local pct = M.Discount(e, medians)
            row.name:SetText(string.format("%s x%d", e.name, e.stack))
            row.price:SetText(M.FormatGold(e.unitPrice) .. "g ea" .. (pct and pct >= 10 and string.format(" (-%d%%)", math.floor(pct)) or ""))
            row.total:SetText(M.FormatGold(e.price) .. "g")
            row.guild:SetText(e.guildName or "")
            row.highlight:SetHidden(e ~= self.selectedResult)
        end
    end
    self.searchCount:SetText(string.format("%d results  |  page %d/%d", #results, self.searchPage, pages))
    self.searchHint:SetText(self:StatusText() .. "\n" .. (next(self.sv.cache) == nil
        and "Nothing saved yet: go to a guild trader, open its store and search or browse items. Every result page you load is saved here (real listings only)."
        or "Only listings your client has loaded are searched (kept between sessions, expired ones removed). Open traders and browse to refresh."))
    local e = self.selectedResult
    if e then
        local trader = self.sv.traders[e.guildId]
        local pct = M.Discount(e, medians)
        self.searchDetailTitle:SetText(e.name)
        self.searchDetail:SetText(string.format(
            "Stack: %d\nTotal: %sg\nPer unit: %sg\nVs market median: %s\nSeller: %s\nGuild: %s\nTime left: %s\nNearest wayshrine: %s\nSeen: %s ago",
            e.stack, M.FormatGold(e.price), M.FormatGold(e.unitPrice),
            pct and (pct >= 0 and string.format("%d%% below", math.floor(pct)) or string.format("%d%% above", math.floor(-pct))) or "not enough data",
            e.seller or "?", e.guildName or "?",
            e.expiresAt and M.FormatAge(e.expiresAt - now) or "?",
            trader and trader.nodeName or "unknown - open this guild's trader once",
            M.FormatAge(now - (e.seen or 0))))
    else
        self.searchDetailTitle:SetText("")
        self.searchDetail:SetText("Select a result.")
    end
    self:RefreshSuggest()
end

function app:Refresh()
    local t = self.tab
    for name, group in pairs(self.groups) do
        for _, c in ipairs(group) do c:SetHidden(name ~= t) end
    end
    if t == "deals" then self:RefreshDeals()
    elseif t == "search" then self:RefreshSearch()
    elseif t == "rules" then self:RefreshRules()
    else self:RefreshSettings() end
end

function app:SetTab(tab)
    self.tab = tab
    self:Refresh()
end

function app:CreateToast()
    local w = WINDOW_MANAGER:CreateTopLevelWindow(NAME .. "Toast")
    w:SetDimensions(420, 170)
    w:SetAnchor(TOP, GuiRoot, TOP, 0, 120)
    w:SetMovable(true)
    w:SetMouseEnabled(true)
    w:SetClampedToScreen(true)
    w:SetHidden(true)
    raise(w)
    local bg = control(w, "ToastBg", CT_BACKDROP, 0, 0, 420, 170)
    bg:SetCenterColor(0.03, 0.07, 0.09, 0.96)
    bg:SetEdgeColor(0.37, 0.78, 0.9, 1)
    local t = { window = w }
    t.title = label(w, "ToastTitle", 14, 8, 392, 26, "ZoFontHeader2")
    t.body = label(w, "ToastBody", 14, 40, 392, 90, "ZoFontGameSmall")
    button(w, "ToastTp", 14, 132, 130, 30, "Teleport", function() self:Teleport(self.toastDeal) w:SetHidden(true) end)
    button(w, "ToastOpen", 152, 132, 130, 30, "Open list", function() w:SetHidden(true) self:Open("deals") end)
    button(w, "ToastClose", 290, 132, 116, 30, "Dismiss", function() w:SetHidden(true) end)
    self.toast = t
end

function app:CreateUI()
    local W, H = 960, 640
    local window = WINDOW_MANAGER:CreateTopLevelWindow(NAME .. "Window")
    self.window = window
    window:SetDimensions(W, H)
    window:SetAnchor(CENTER, GuiRoot, CENTER, 0, 0)
    window:SetClampedToScreen(true)
    window:SetMovable(true)
    window:SetMouseEnabled(true)
    window:SetHidden(true)
    raise(window)
    local bg = control(window, "Background", CT_BACKDROP, 0, 0, W, H)
    bg:SetCenterColor(0.03, 0.06, 0.08, 0.97)
    bg:SetEdgeColor(0.37, 0.78, 0.9, 1)
    label(window, "Title", 24, 14, 500, 35, "ZoFontWinH1", "DEAL RADAR")
    self.status = label(window, "Status", 26, 48, 700, 22, "ZoFontGameSmall")
    button(window, "Close", W - 58, 14, 44, 30, "X", function() SCENE_MANAGER:HideTopLevel(window) end)
    button(window, "TabDeals", 25, 80, 140, 30, "Deals", function() self:SetTab("deals") end)
    button(window, "TabSearch", 170, 80, 140, 30, "Search", function() self:SetTab("search") end)
    button(window, "TabRules", 315, 80, 140, 30, "Rules", function() self:SetTab("rules") end)
    button(window, "TabSettings", 460, 80, 140, 30, "Settings", function() self:SetTab("settings") end)

    local groups = { deals = {}, search = {}, rules = {}, settings = {} }
    self.groups = groups
    local function add(group, c) groups[group][#groups[group] + 1] = c return c end

    -- Search tab: searches every listing seen in any guild store so far
    local searchEdit, searchBg = editBox(window, "SearchBox", 25, 125, 420, 30)
    add("search", searchBg)
    add("search", searchEdit)
    searchEdit:SetHandler("OnTextChanged", function(c)
        self.searchText = c:GetText()
        self.searchPage = 1
        self.suggestOn = not self.settingText
        self:RefreshSearch()
    end)
    local function closeSuggest(c)
        self.suggestOn = false
        c:LoseFocus()
        self:RefreshSuggest()
    end
    searchEdit:SetHandler("OnEscape", closeSuggest)
    searchEdit:SetHandler("OnEnter", closeSuggest)
    self.searchEdit = searchEdit
    add("search", label(window, "SearchLabel", 455, 130, 190, 24, "ZoFontGameSmall", "<- type an item name"))
    self.searchGuildButton = add("search", button(window, "SearchGuild", 650, 125, 285, 30, "", function()
        local list, idx = guildChoices(), 1
        for i, g in ipairs(list) do if g.id == self.searchGuild then idx = i end end
        self.searchGuild = list[idx % #list + 1].id
        self.searchPage = 1
        self:RefreshSearch()
    end))
    self.searchRows = {}
    self.sortButtons = {}
    local SORT_LABELS = { unit = "Unit price", total = "Total", time = "Time left", guild = "Guild", recent = "Newest" }
    for i, key in ipairs(M.SEARCH_SORTS) do
        self.sortButtons[key] = add("search", button(window, "Sort" .. key, 25 + (i - 1) * 117, 160, 113, 24, SORT_LABELS[key], function()
            if self.searchSort == key then
                self.searchDesc = not self.searchDesc
            else
                self.searchSort, self.searchDesc = key, key == "recent"
            end
            self.searchPage = 1
            self:RefreshSearch()
        end))
    end
    for i = 1, SEARCH_ROWS do
        local row = {}
        row.control = add("search", control(window, "Search" .. i, CT_CONTROL, 25, 188 + (i - 1) * 36, 575, 34))
        row.control:SetMouseEnabled(true)
        row.highlight = control(row.control, "Search" .. i .. "Hl", CT_BACKDROP, 0, 0, 575, 34)
        row.highlight:SetCenterColor(0.1, 0.3, 0.4, 0.55)
        row.highlight:SetHidden(true)
        row.name = label(row.control, "Search" .. i .. "Name", 8, 7, 200, 24)
        row.price = label(row.control, "Search" .. i .. "Price", 212, 7, 95, 24)
        row.total = label(row.control, "Search" .. i .. "Total", 308, 7, 105, 24)
        row.guild = label(row.control, "Search" .. i .. "Guild", 416, 7, 100, 24)
        row.tp = button(row.control, "Search" .. i .. "Tp", 518, 4, 52, 26, "TP", function()
            if row.data then self:TeleportToResult(row.data) end
        end)
        row.control:SetHandler("OnMouseUp", function(_, btn, inside)
            if btn == MOUSE_BUTTON_INDEX_LEFT and inside and row.data then
                self.selectedResult = row.data
                self.suggestOn = false
                self:RefreshSearch()
            end
        end)
        self.searchRows[i] = row
    end
    self.searchCount = add("search", label(window, "SearchCount", 25, 482, 300, 24))
    add("search", button(window, "SearchPrev", 330, 478, 110, 30, "Previous", function()
        self.searchPage = self.searchPage - 1 self:RefreshSearch()
    end))
    add("search", button(window, "SearchNext", 450, 478, 110, 30, "Next", function()
        self.searchPage = self.searchPage + 1 self:RefreshSearch()
    end))
    self.searchFilters = { minQuality = 0, maxUnitPrice = 0, minDiscount = 0 }
    self.filterButtons = {}
    local function filterButton(key, x, y, w, text, cycle)
        self.filterButtons[key] = add("search", button(window, "Filter" .. key, x, y, w, 26, text, function()
            cycle(self.searchFilters)
            self.searchPage = 1
            self:RefreshSearch()
        end))
    end
    local function nextStep(steps, value)
        for i, v in ipairs(steps) do if v == value then return steps[i % #steps + 1] end end
        return steps[1]
    end
    filterButton("quality", 620, 160, 150, "Quality: Any", function(f) f.minQuality = (f.minQuality + 1) % 6 end)
    filterButton("discount", 780, 160, 155, "Below median: any", function(f) f.minDiscount = nextStep(DISCOUNT_STEPS, f.minDiscount) end)
    filterButton("price", 620, 192, 150, "Max price: any", function(f) f.maxUnitPrice = nextStep(PRICE_STEPS, f.maxUnitPrice) end)
    filterButton("reset", 780, 192, 155, "Reset filters", function(f) f.minQuality, f.maxUnitPrice, f.minDiscount = 0, 0, 0 end)
    self.searchDetailTitle = add("search", label(window, "SearchDetailTitle", 620, 228, 315, 40, "ZoFontHeader2"))
    self.searchDetail = add("search", label(window, "SearchDetail", 620, 272, 315, 200))
    add("search", button(window, "SearchTeleport", 620, 478, 150, 30, "Teleport", function()
        if self.selectedResult then self:TeleportToResult(self.selectedResult) end
    end))
    add("search", button(window, "SearchLink", 780, 478, 155, 30, "Link in chat", function()
        if self.selectedResult then say(dealText(self.selectedResult)) end
    end))
    add("search", button(window, "ScanOne", 25, 512, 200, 30, "Scan this store", function() self:StartScan(false) end))
    add("search", button(window, "ScanAll", 235, 512, 200, 30, "Scan all my guilds", function() self:StartScan(true) end))
    add("search", button(window, "ScanStop", 445, 512, 120, 30, "Stop scan", function()
        if self.scan then self:FinishScan("stopped") else say("No scan is running.") end
    end))
    self.searchHint = add("search", label(window, "SearchHint", 25, 548, 910, 60, "ZoFontGameSmall"))

    -- Autocomplete dropdown; created last so it draws over the results list.
    self.suggestBg = add("search", control(window, "SuggestBg", CT_BACKDROP, 25, 157, 420, SUGGEST_ROWS * 28 + 4))
    self.suggestBg:SetCenterColor(0.02, 0.05, 0.07, 0.98)
    self.suggestBg:SetEdgeColor(0.37, 0.78, 0.9, 1)
    self.suggestRows = {}
    for i = 1, SUGGEST_ROWS do
        local b = add("search", button(window, "Suggest" .. i, 27, 159 + (i - 1) * 28, 416, 26, "", function()
            local name = self.suggestRows[i].name
            if not name then return end
            self.settingText = true
            self.searchEdit:SetText(name)
            self.settingText = false
            self.suggestOn = false
            self:RefreshSearch()
        end))
        self.suggestRows[i] = { control = b }
    end

    -- Deals tab
    self.dealRows = {}
    for i = 1, PAGE do
        local row = {}
        row.control = add("deals", control(window, "Deal" .. i, CT_CONTROL, 25, 125 + (i - 1) * 40, 560, 36))
        row.control:SetMouseEnabled(true)
        row.highlight = control(row.control, "Deal" .. i .. "Hl", CT_BACKDROP, 0, 0, 560, 36)
        row.highlight:SetCenterColor(0.1, 0.3, 0.4, 0.55)
        row.highlight:SetHidden(true)
        row.name = label(row.control, "Deal" .. i .. "Name", 8, 8, 300, 24)
        row.price = label(row.control, "Deal" .. i .. "Price", 312, 8, 110, 24)
        row.guild = label(row.control, "Deal" .. i .. "Guild", 426, 8, 130, 24)
        row.control:SetHandler("OnMouseUp", function(_, btn, inside)
            if btn == MOUSE_BUTTON_INDEX_LEFT and inside and row.data then
                self.selectedDeal = row.data
                self:RefreshDeals()
            end
        end)
        self.dealRows[i] = row
    end
    self.count = add("deals", label(window, "Count", 25, 495, 300, 24))
    add("deals", button(window, "Prev", 330, 490, 110, 30, "Previous", function() self.page = self.page - 1 self:RefreshDeals() end))
    add("deals", button(window, "Next", 450, 490, 110, 30, "Next", function() self.page = self.page + 1 self:RefreshDeals() end))
    self.detailTitle = add("deals", label(window, "DetailTitle", 610, 125, 325, 50, "ZoFontHeader2"))
    self.detail = add("deals", label(window, "Detail", 610, 180, 325, 300))
    add("deals", button(window, "Teleport", 610, 490, 150, 30, "Teleport", function() self:Teleport(self.selectedDeal) end))
    add("deals", button(window, "Link", 770, 490, 165, 30, "Link in chat", function()
        if self.selectedDeal then say(dealText(self.selectedDeal)) end
    end))
    add("deals", button(window, "Ignore", 610, 530, 150, 30, "Ignore seller", function()
        local deal = self.selectedDeal
        if not deal or not deal.seller then return end
        self.sv.ignoredSellers = self.sv.ignoredSellers or {}
        self.sv.ignoredSellers[deal.seller] = true
        say("Ignoring listings from " .. deal.seller .. ".")
    end))
    add("deals", button(window, "Remove", 770, 530, 165, 30, "Remove deal", function()
        for i, deal in ipairs(self.sv.deals) do
            if deal == self.selectedDeal then table.remove(self.sv.deals, i) break end
        end
        self.selectedDeal = nil
        self:RefreshDeals()
    end))
    add("deals", button(window, "ClearAll", 25, 530, 160, 30, "Clear all deals", function()
        self.sv.deals = {}
        self.selectedDeal = nil
        self:RefreshDeals()
    end))
    add("deals", button(window, "Rescan", 195, 530, 200, 30, "Rescan saved listings", function()
        local n = self:RescanCache()
        say(n .. " new deal(s) found in saved listings.")
        self:RefreshDeals()
    end))

    add("deals", button(window, "ImportTtc", 405, 530, 190, 30, "Import TTC listings", function()
        local added, deals = self:ImportTtc()
        if added > 0 or deals > 0 then say(added .. " listing(s) imported from TTC, " .. deals .. " new deal(s).") end
        self:RefreshDeals()
    end))

    -- Rules tab
    self.ruleRows = {}
    for i = 1, RULE_ROWS do
        local row = {}
        row.button = add("rules", button(window, "RuleRow" .. i, 25, 125 + (i - 1) * 34, 260, 30, "", function()
            self.ruleIndex = row.index
            self:RefreshRules()
        end))
        self.ruleRows[i] = row
    end
    self.rulePageLabel = add("rules", label(window, "RulePageLabel", 25, 468, 260, 22))
    add("rules", button(window, "RulePrev", 25, 498, 125, 30, "Previous", function()
        self.rulePage = (self.rulePage or 1) - 1
        self:RefreshRules()
    end))
    add("rules", button(window, "RuleNext", 160, 498, 125, 30, "Next", function()
        self.rulePage = (self.rulePage or 1) + 1
        self:RefreshRules()
    end))
    add("rules", button(window, "RuleNew", 25, 540, 125, 30, "New rule", function()
        local rule = M.NewRule()
        table.insert(self.sv.rules, rule)
        self.ruleIndex = #self.sv.rules
        self.rulePage = math.ceil(#self.sv.rules / RULE_ROWS)
        self:RefreshRules()
    end))
    add("rules", button(window, "RuleDelete", 160, 540, 125, 30, "Delete rule", function()
        if self.ruleIndex and self.sv.rules[self.ruleIndex] then
            table.remove(self.sv.rules, self.ruleIndex)
            self.ruleIndex = nil
            self:RefreshRules()
        end
    end))
    add("rules", button(window, "RulePresets", 25, 580, 260, 30, "Add preset filters", function()
        local added = M.AddPresets(self.sv.rules)
        say(added > 0 and (added .. " preset filter(s) added.") or "All preset filters are already in your list.")
        self:RefreshRules()
    end))
    self.fieldControls = {}
    for i, def in ipairs(FIELDS) do
        local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
        local x, y = 310 + col * 320, 125 + row * 62
        local lab = add("rules", label(window, "FieldLabel" .. i, x, y, 300, 22, "ZoFontGameSmall", def[2]))
        local edit, editBg = editBox(window, "Field" .. i, x, y + 22, 300, 28)
        add("rules", editBg)
        add("rules", edit)
        edit:SetHandler("OnTextChanged", function(c)
            local rule = self:SelectedRule()
            if rule and not self.fieldBusy then
                setField(rule, def[1], def[3], c:GetText())
                self.ruleWarn:SetText(M.RuleWarning(rule))
            end
        end)
        self.fieldControls[i] = { key = def[1], label = lab, edit = edit, bg = editBg }
    end
    local bx = 310
    local function ruleButton(key, x2, y2, w2, callback)
        local b = add("rules", button(window, "RuleBtn" .. key, x2, y2, w2, 30, "", function()
            local rule = self:SelectedRule()
            if rule then callback(rule) self:RefreshRules() end
        end))
        self.ruleButtons[key] = b
        self.ruleButtons[#self.ruleButtons + 1] = b
    end
    self.ruleButtons = {}
    ruleButton("toggle", bx, 505, 150, function(r) r.enabled = not r.enabled end)
    ruleButton("basis", bx + 160, 505, 150, function(r)
        local order = M.TTC_BASES
        for i, v in ipairs(order) do if v == r.ttcBasis then r.ttcBasis = order[i % #order + 1] break end end
    end)
    ruleButton("quality", bx + 320, 505, 150, function(r) r.minQuality = ((r.minQuality or 0) + 1) % 6 end)
    ruleButton("guild", bx + 480, 505, 150, function(r)
        local list, idx = guildChoices(), 1
        for i, g in ipairs(list) do if g.id == (r.guildId or 0) then idx = i end end
        r.guildId = list[idx % #list + 1].id
    end)
    ruleButton("ttc", bx, 545, 220, function(r) r.requireTtc = not r.requireTtc end)
    self.ruleWarn = add("rules", label(window, "RuleWarn", bx + 235, 551, 400, 22))
    add("rules", label(window, "RuleHint", 310, 585, 620, 40, "ZoFontGameSmall",
        "All filled criteria must match. 0 = off. Gap rules compare against other listings you have loaded in the same search."))

    -- Settings tab
    self.settingButtons = {}
    local function setting(key, y, callback, x)
        self.settingButtons[key] = add("settings", button(window, "Set" .. key, x or 25, y, x and 420 or 300, 32, "", function()
            callback(self.sv)
            self:RefreshSettings()
        end))
    end
    setting("enabled", 130, function(sv) sv.enabled = not sv.enabled end)
    setting("chat", 175, function(sv) sv.chat = not sv.chat end)
    setting("announce", 220, function(sv) sv.announce = not sv.announce end)
    setting("toast", 265, function(sv) sv.toast = not sv.toast end)
    setting("sound", 310, function(sv) sv.sound = not sv.sound end)
    setting("cooldown", 355, function(sv)
        local steps = { 1, 6, 24, 72 }
        local nextValue = steps[1]
        for i, v in ipairs(steps) do if v == sv.cooldownHours then nextValue = steps[i % #steps + 1] end end
        sv.cooldownHours = nextValue
    end)
    add("settings", button(window, "ForgetTraders", 25, 410, 300, 32, "Forget learned trader locations", function()
        self.sv.traders = {}
        say("Learned trader locations cleared.")
    end))
    add("settings", button(window, "ForgetSellers", 25, 455, 300, 32, "Clear ignored sellers", function()
        self.sv.ignoredSellers = {}
    end))
    setting("icon", 500, function(sv)
        sv.showIcon = not sv.showIcon
        self:ApplyIcon()
    end)
    setting("autoScan", 500, function(sv) sv.autoScan = not sv.autoScan end, 350)
    setting("autoScanEvery", 545, function(sv)
        local nextValue = AUTOSCAN_STEPS[1]
        for i, v in ipairs(AUTOSCAN_STEPS) do
            if v == sv.autoScanMinutes then nextValue = AUTOSCAN_STEPS[i % #AUTOSCAN_STEPS + 1] end
        end
        sv.autoScanMinutes = nextValue
    end, 350)
    setting("tooltips", 410, function(sv) sv.tooltips = not sv.tooltips end, 350)
    setting("autoPrice", 455, function(sv) sv.autoPrice = not sv.autoPrice end, 350)
    add("settings", button(window, "ResetIcon", 25, 545, 300, 32, "Reset icon position", function()
        self.sv.iconX, self.sv.iconY = nil, nil
        self:ApplyIcon()
    end))
    add("settings", button(window, "ClearCache", 25, 590, 300, 32, "Clear search cache", function()
        self.sv.cache = {}
        self.selectedResult = nil
        say("Search cache cleared.")
    end))
    add("settings", label(window, "SettingsHelp", 350, 130, 570, 270, "ZoFontGameSmall",
        "Deal Radar can only check listings your game client has loaded. Search or browse a guild store and every result page is evaluated against your rules.\n\n" ..
        "Teleport goes to the wayshrine that was nearest to that guild's trader when you last opened it. Traders change weekly, so re-open a trader after rotation.\n\n" ..
        "TTC comparisons need Tamriel Trade Centre installed with price data for the item."))

    self:CreateToast()
    SCENE_MANAGER:RegisterTopLevel(window, false)
end

function app:Open(tab)
    if tab then self.tab = tab end
    self:PruneDeals(GetTimeStamp())
    if self.tab == "deals" then self:RescanCache() end
    self.status:SetText(TamrielTradeCentre ~= nil and "Tamriel Trade Centre detected" or "Tamriel Trade Centre not found: relative-to-TTC rules cannot fire")
    self:Refresh()
    SCENE_MANAGER:ShowTopLevel(self.window)
end

function app:Toggle()
    if self.window:IsHidden() then self:Open() else SCENE_MANAGER:HideTopLevel(self.window) end
end

local function fillDefaults(sv)
    for key, value in pairs(DEFAULTS) do
        if sv[key] == nil then sv[key] = type(value) == "table" and {} or value end
    end
end

local function onLoaded(_, addonName)
    if addonName ~= NAME then return end
    EVENT_MANAGER:UnregisterForEvent(NAME, EVENT_ADD_ON_LOADED)
    app.sv = ZO_SavedVars:NewAccountWide("DealRadarSavedVariables", 1, nil, {})
    fillDefaults(app.sv)
    if not app.sv.presetsSeeded then
        if #app.sv.rules == 0 then M.AddPresets(app.sv.rules, 1, M.DEFAULT_PRESETS) end
        app.sv.presetsSeeded = true
    end
    app:CreateUI()
    app:CreateIcon()
    app:CreateScanBar()
    installTooltipHooks()
    installSellHook()
    EVENT_MANAGER:RegisterForEvent(NAME, EVENT_TRADING_HOUSE_SEARCH_RESULTS_RECEIVED, function(_, guildId, numItems, page, hasMore)
            app:Guarded(app.OnSearchResults, guildId, numItems, page, hasMore)
    end)
    EVENT_MANAGER:RegisterForEvent(NAME, EVENT_TRADING_HOUSE_RESPONSE_RECEIVED, function(_, responseType, result)
        app:Guarded(app.OnSearchResponse, responseType, result)
    end)
    if EVENT_TRADING_HOUSE_ERROR then
        EVENT_MANAGER:RegisterForEvent(NAME, EVENT_TRADING_HOUSE_ERROR, function(_, ...)
            app:Guarded(app.OnStoreError, ...)
        end)
    end
    EVENT_MANAGER:RegisterForEvent(NAME, EVENT_OPEN_TRADING_HOUSE, function()
        app.scanStore = {}
        app:Guarded(app.OnTraderOpened)
        local id = GetSelectedTradingHouseGuildId()
        if app:LearnTrader(id) then
            local t = app.sv.traders[id]
            if t then say("Learned trader for " .. guildName(id) .. ": nearest wayshrine is " .. t.nodeName .. ".") end
        end
    end)
    EVENT_MANAGER:RegisterForEvent(NAME, EVENT_CLOSE_TRADING_HOUSE, function()
        app:Guarded(app.OnTraderClosed)
    end)
    SLASH_COMMANDS["/dealradar"] = function(raw)
        raw = raw or ""
        local arg = raw:lower()
        if arg:sub(1, 5) == "price" then
            local link = raw:match("|H.-|h.-|h")
            if link then app:PrintPrice(link) else say("Usage: /dealradar price [shift-click an item link]") end
        elseif arg == "rules" or arg == "settings" or arg == "deals" or arg == "search" then app:Open(arg)
        elseif arg == "status" then
            local s = app.scan
            say(app:StatusText() .. (s and string.format(" | scanning: %d pages, %d listings", s.pages, s.items) or ""))
        elseif arg == "debug" then
            debugOn = not debugOn
            say("Debug output " .. (debugOn and "ON" or "OFF") .. ". Start a scan and copy the grey lines if something fails.")
        elseif arg == "scan" then app:StartScan(false)
        elseif arg == "scanall" then app:StartScan(true)
        elseif arg == "stop" then if app.scan then app:FinishScan("stopped") end
        elseif arg == "importttc" then
            local added, deals = app:ImportTtc()
            if added > 0 or deals > 0 then say(added .. " listing(s) imported from TTC, " .. deals .. " new deal(s).") end
        elseif arg == "icon" then
            app.sv.showIcon = not app.sv.showIcon
            app:ApplyIcon()
        else app:Toggle() end
    end
end

EVENT_MANAGER:RegisterForEvent(NAME, EVENT_ADD_ON_LOADED, onLoaded)
