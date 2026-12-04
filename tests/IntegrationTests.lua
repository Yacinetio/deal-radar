dofile("DealRadar\\Model.lua")
local M = DealRadarModel

local controls = {}
local controlMethods = {}
function controlMethods:SetText(value)
    self.text = value
    if self.handlers.OnTextChanged then self.handlers.OnTextChanged(self) end
end
function controlMethods:GetText() return self.text or "" end
function controlMethods:SetHidden(value) self.hidden = value end
function controlMethods:IsHidden() return self.hidden end
function controlMethods:SetHandler(name, callback) self.handlers[name] = callback end
local controlMeta = {__index = function(_, key) return controlMethods[key] or function() end end}
local function makeControl(name)
    local result = setmetatable({name=name, handlers={}, hidden=false}, controlMeta)
    controls[name] = result
    return result
end

WINDOW_MANAGER = {}
function WINDOW_MANAGER:CreateTopLevelWindow(name) return makeControl(name) end
function WINDOW_MANAGER:CreateControl(name) return makeControl(name) end
function CreateControlFromVirtual(name) return makeControl(name) end
SCENE_MANAGER = {}
function SCENE_MANAGER:RegisterTopLevel() end
function SCENE_MANAGER:ShowTopLevel(c) c:SetHidden(false) end
function SCENE_MANAGER:HideTopLevel(c) c:SetHidden(true) end
GuiRoot = {}
EVENT_ADD_ON_LOADED, EVENT_TRADING_HOUSE_RESPONSE_RECEIVED, EVENT_OPEN_TRADING_HOUSE, MOUSE_BUTTON_INDEX_LEFT = 1, 2, 3, 1
EVENT_TRADING_HOUSE_SEARCH_RESULTS_RECEIVED, EVENT_CLOSE_TRADING_HOUSE, BOTTOMLEFT = 4, 5, 8
TOPLEFT, TOP, CENTER, CT_BACKDROP, CT_LABEL, CT_CONTROL, CT_EDITBOX = 1, 2, 3, 4, 5, 6, 7
TRADING_HOUSE_RESULT_SEARCH_PENDING, TRADING_HOUSE_RESULT_SUCCESS = 10, 11
POI_TYPE_WAYSHRINE = 1
UI_ALERT_CATEGORY_ALERT, SOUNDS = 1, {NEW_NOTIFICATION = "n"}
EVENT_MANAGER = {events={}}
function EVENT_MANAGER:RegisterForEvent(_, event, callback) self.events[event] = callback end
function EVENT_MANAGER:UnregisterForEvent() end
ZO_SavedVars = {}
function ZO_SavedVars:NewAccountWide(_, _, _, defaults) return defaults end
SLASH_COMMANDS = {}
function zo_strformat(_, value) return value end
function zo_callLater() end
function PlaySound() end
local alerts = {}
function ZO_Alert(_, _, text) alerts[#alerts + 1] = text end
local chat = {}
function d(text) chat[#chat + 1] = text end
local now = 1000
function GetTimeStamp() return now end
function IsUnitDead() return false end
local traveled
function FastTravelToNode(i) traveled = i end
function GetNumGuilds() return 1 end
function GetGuildId() return 77 end
function GetGuildName() return "Test Guild" end
function GetSelectedTradingHouseGuildId() return 77 end
function GetMapPlayerPosition() return 0.5, 0.5 end
function GetPlayerLocationName() return "Rivenspire" end
function GetNumFastTravelNodes() return 2 end
function GetFastTravelNodeInfo(i)
    if i == 1 then return true, "Far shrine", 0.1, 0.1, nil, nil, 1, true, false end
    return true, "Near shrine", 0.5, 0.52, nil, nil, 1, true, false
end

local page = {
    {"Potion of Speed", 3, 10, "@a", 3600, 1000, 1, "u1", 100, "|H1:item:100:1:1:0|h|h"},
    {"Potion of Speed", 3, 1, "@b", 3600, 500, 1, "u2", 500, "|H1:item:100:1:1:0|h|h"},
}
function GetTradingHouseSearchResultsInfo() return #page, 0, false end
function GetTradingHouseSearchResultItemInfo(i)
    local p = page[i]
    return "icon", p[1], p[2], p[3], p[4], p[5], p[6], p[7], p[8], p[9]
end
function GetTradingHouseSearchResultItemLink(i) return page[i][10] end
CURT_MONEY = 1

-- tooltip and sell-tab fakes (hooks are installed when the add-on loads)
BAG_BACKPACK = 1
local tipLines = {}
ItemTooltip = {}
function ItemTooltip:SetBagItem() end
function ItemTooltip:SetLink() end
function ItemTooltip:AddLine(text) tipLines[#tipLines + 1] = text end
local postedPrice
TRADING_HOUSE = {}
function TRADING_HOUSE:OnPendingPostItemUpdated() end
function TRADING_HOUSE:SetPendingPostPrice(p) postedPrice = p end
function ZO_PostHook(obj, name, fn)
    local original = obj[name]
    obj[name] = function(...) original(...) fn(...) end
end
function GetItemLink(bag, slot) return "|H1:item:100:1:1:0|h|h" end
function GetSlotStackSize() return 4 end

dofile("DealRadar\\DealRadar.lua")
EVENT_MANAGER.events[EVENT_ADD_ON_LOADED](nil, "DealRadar")
local app = DealRadar
assert(#app.sv.rules == 3 and app.sv.rules[1].ttcBasis == "median", "preset filters seeded on first run")
app.sv.rules = {}

-- learning the trader and travelling
EVENT_MANAGER.events[EVENT_OPEN_TRADING_HOUSE]()
assert(app.sv.traders[77].node == 2, "nearest node learned")

-- create a rule through the UI
SLASH_COMMANDS["/dealradar"]("rules")
controls.DealRadarRuleNew.handlers.OnClicked()
assert(#app.sv.rules == 1 and app.ruleIndex == 1)
controls.DealRadarField2.text = "speed"
controls.DealRadarField2.handlers.OnTextChanged(controls.DealRadarField2)
controls.DealRadarField3:SetText("1,000")
controls.DealRadarField6:SetText("30")
assert(app.sv.rules[1].itemText == "speed" and app.sv.rules[1].maxUnitPrice == 1000 and app.sv.rules[1].gapPct == 30)
controls.DealRadarRuleBtnquality.handlers.OnClicked()
assert(app.sv.rules[1].minQuality == 1)

-- 100g unit vs next cheapest 500g qualifies; the 500g one does not
EVENT_MANAGER.events[EVENT_TRADING_HOUSE_RESPONSE_RECEIVED](nil, TRADING_HOUSE_RESULT_SEARCH_PENDING, TRADING_HOUSE_RESULT_SUCCESS)
assert(#app.sv.deals == 1 and app.sv.deals[1].unitPrice == 100, "one deal expected")
assert(#alerts == 1 and #chat >= 1, "alerts fired")
assert(not controls.DealRadarToast.hidden, "toast shown")

-- the same page again must not alert twice
EVENT_MANAGER.events[EVENT_TRADING_HOUSE_RESPONSE_RECEIVED](nil, TRADING_HOUSE_RESULT_SEARCH_PENDING, TRADING_HOUSE_RESULT_SUCCESS)
assert(#app.sv.deals == 1, "dedupe")

-- failed search is ignored
page[1][9] = 100
EVENT_MANAGER.events[EVENT_TRADING_HOUSE_RESPONSE_RECEIVED](nil, 99, 99)

controls.DealRadarToastTp.handlers.OnClicked()
assert(traveled == 2, "toast teleport uses learned node")

-- deals tab selection and unknown trader
SLASH_COMMANDS["/dealradar"]("deals")
controls.DealRadarDeal1.handlers.OnMouseUp(nil, MOUSE_BUTTON_INDEX_LEFT, true)
assert(controls.DealRadarDetail.text:find("Near shrine", 1, true), "detail shows wayshrine")
app.sv.traders = {}
traveled = nil
controls.DealRadarTeleport.handlers.OnClicked()
assert(traveled == nil, "unknown trader must not teleport")

-- expired deals are pruned, rules beyond one page stay reachable
now = 1000 + 3601
SLASH_COMMANDS["/dealradar"]("deals")
assert(#app.sv.deals == 0 and app.selectedDeal == nil, "expired deal pruned")
now = 1000
for _ = 1, 12 do controls.DealRadarRuleNew.handlers.OnClicked() end
assert(app.rulePage == 2 and #app.sv.rules == 13)
controls.DealRadarRuleRow3.handlers.OnClicked()
assert(app.ruleIndex == 13, "row on page 2 selects rule 13")
for _ = 1, 12 do table.remove(app.sv.rules) end

-- one summary alert per scan with several deals
app.sv.alerted = {}
alerts = {}
page[3] = {"Potion of Speed", 3, 1, "@c", 3600, 400, 1, "u3", 400, "|H1:item:100:1:1:0|h|h"}
page[4] = {"Potion of Speed", 3, 1, "@d", 3600, 450, 1, "u4", 450, "|H1:item:100:1:1:0|h|h"}
app.sv.rules[1].gapPct = 0
app.sv.rules[1].maxUnitPrice = 1000
EVENT_MANAGER.events[EVENT_TRADING_HOUSE_RESPONSE_RECEIVED](nil, TRADING_HOUSE_RESULT_SEARCH_PENDING, TRADING_HOUSE_RESULT_SUCCESS)
assert(#alerts == 1 and alerts[1]:find("4 deals", 1, true), "single summary alert")
page[3], page[4] = nil, nil

-- search tab finds cached listings across guilds
SLASH_COMMANDS["/dealradar"]("search")
controls.DealRadarSearchBox:SetText("speed potion")
assert(app.searchRows[1].data and app.searchRows[1].data.unitPrice == 100, "cheapest result first")
controls.DealRadarSearchBox:SetText("nothing here")
assert(app.searchRows[1].data == nil, "no results")
controls.DealRadarSearchBox:SetText("pot")
assert(app.suggestRows[1].name == "Potion of Speed" and controls.DealRadarSuggest1.hidden == false, "autocomplete shown")
assert(controls.DealRadarSuggest2.hidden == true)
controls.DealRadarSuggest1.handlers.OnClicked()
assert(controls.DealRadarSearchBox.text == "Potion of Speed" and controls.DealRadarSuggest1.hidden == true, "suggestion picked")
assert(app.searchRows[1].data ~= nil, "pick filters results")
controls.DealRadarSearchBox:SetText("zzz")
assert(controls.DealRadarSuggest1.hidden == true)
controls.DealRadarSearchBox:SetText("")
controls.DealRadarSearch1.handlers.OnMouseUp(nil, MOUSE_BUTTON_INDEX_LEFT, true)
assert(app.selectedResult and controls.DealRadarSearchDetail.text:find("Per unit", 1, true))

-- sort buttons and per-row teleport
controls.DealRadarSorttotal.handlers.OnClicked()
assert(app.searchSort == "total" and app.searchDesc == false)
controls.DealRadarSorttotal.handlers.OnClicked()
assert(app.searchDesc == true, "second click reverses")
app.sv.traders = { [77] = { node = 2, nodeName = "Near shrine", time = now } }
traveled = nil
controls.DealRadarSearch1Tp.handlers.OnClicked()
assert(traveled == 2, "row TP travels to the guild's wayshrine")

-- launcher icon can be hidden and repositioned
assert(controls.DealRadarIcon.hidden == false)
SLASH_COMMANDS["/dealradar"]("icon")
assert(app.sv.showIcon == false and controls.DealRadarIcon.hidden == true)
SLASH_COMMANDS["/dealradar"]("icon")
controls.DealRadarIcon.handlers.OnMouseUp(nil, MOUSE_BUTTON_INDEX_LEFT, true)
assert(controls.DealRadarWindow.hidden == true, "icon click toggles the window")

-- the stock search-results event feeds the cache and autocomplete with real page data
app.sv.cache, app.sv.alerted, app.sv.deals = {}, {}, {}
EVENT_MANAGER.events[EVENT_TRADING_HOUSE_SEARCH_RESULTS_RECEIVED](nil, 77, #page, 0, false)
local cached = 0
for _ in pairs(app.sv.cache) do cached = cached + 1 end
assert(cached == #page, "results event stores every listing")
assert(app.lastScan.items == #page and app:StatusText():find(tostring(#page) .. " saved listings", 1, true))
app.suggestOn = true
app.searchText = "spe"
app:RefreshSearch()
assert(app.suggestRows[1].name == "Potion of Speed", "autocomplete uses stored listings")
-- a failing handler reports instead of throwing
local oldRead = GetTradingHouseSearchResultItemInfo
GetTradingHouseSearchResultItemInfo = function() error("boom") end
EVENT_MANAGER.events[EVENT_TRADING_HOUSE_SEARCH_RESULTS_RECEIVED](nil, 77, 1, 0, false)
GetTradingHouseSearchResultItemInfo = oldRead
assert(chat[#chat]:find("boom", 1, true), "error surfaced in chat")

-- rescanning saved listings finds deals against the market median, silently
app.sv.cache, app.sv.deals, app.sv.alerted, app.sv.enabled = {}, {}, {}, true
app.sv.rules = { M.PresetRule(1) }
for i, p in ipairs({ 100, 100, 100, 10 }) do
    M.CacheAdd(app.sv.cache, { name = "Dreugh Wax", itemKey = "7:1:1", stack = 1, price = p, unitPrice = p,
        seller = "@s" .. i, guildId = 77, guildName = "Test Guild", uniqueId = "w" .. i, secondsLeft = 3600 }, now)
end
local alertsBefore = #alerts
assert(app:RescanCache() == 1 and #app.sv.deals == 1 and app.sv.deals[1].unitPrice == 10, "median deal found")
assert(#alerts == alertsBefore, "rescan is silent")
assert(app:RescanCache() == 0, "no duplicates on second rescan")
controls.DealRadarRulePresets.handlers.OnClicked()
assert(#app.sv.rules == #M.PRESETS)

-- store scanner pages through results and stops at the end
local timers, requests = {}, {}
function zo_callLater(fn) timers[#timers + 1] = fn end
INTERACTION_TRADINGHOUSE = 7
local interaction, cooldown = 7, 0
function GetInteractionType() return interaction end
function GetTradingHouseCooldownRemaining() return cooldown end
function ClearAllTradingHouseSearchTerms() end
function SelectTradingHouseGuildId() end
function ExecuteTradingHouseSearch(p, _, _, keep) requests[#requests + 1] = { p, keep } end
app.sv.cache, app.sv.deals, app.sv.alerted, app.sv.enabled, app.sv.rules = {}, {}, {}, true, {}
app:StartScan(false)
assert(app.scan and #requests == 1 and requests[1][1] == 0 and not requests[1][2], "first page requested")
EVENT_MANAGER.events[EVENT_TRADING_HOUSE_SEARCH_RESULTS_RECEIVED](nil, 77, 2, 0, true)
cooldown = 1000
table.remove(timers)()
assert(#requests == 1, "waits for cooldown")
cooldown = 0
table.remove(timers)()
assert(#requests == 2 and requests[2][1] == 1 and requests[2][2], "second page requested")
EVENT_MANAGER.events[EVENT_TRADING_HOUSE_SEARCH_RESULTS_RECEIVED](nil, 77, 2, 1, false)
table.remove(timers)()
assert(app.scan == nil and chat[#chat]:find("finished", 1, true), "scan finished")
app:StartScan(false)
interaction = 0
table.remove(timers)()
assert(app.scan == nil, "scan stops when leaving trader")
interaction = 7
zo_callLater = function() end

-- TTC import through the add-on
local cachedBefore = app:CacheSummary()
TamrielTradeCentre = nil
local none = app:ImportTtc()
assert(none == 0, "no TTC means nothing imported")
function GetItemLinkName() return "Imported thing" end
function GetItemLinkQuality() return 2 end
TamrielTradeCentre = { Data = { AutoRecordEntries = { Guilds = { ["Test Guild"] = { PlayerListings = { ["@seller"] = {
    { ItemLink = "|H1:item:777:1:1:0|h|h", Amount = 2, TotalPrice = 200, ExpireTime = GetTimeStamp() + 5000 },
} } } } } } }
local importedCount = app:ImportTtc()
assert(importedCount == 1 and app:CacheSummary() == cachedBefore + 1, "TTC listing imported")
assert(app:ImportTtc() == 0, "second import adds nothing")
TamrielTradeCentre = nil

-- scan all: switches between the trader's stores, skipping guilds without a store
local selected = 77
function GetSelectedTradingHouseGuildId() return selected end
function SelectTradingHouseGuildId(id) selected = id end
function GetNumTradingHouseGuilds() return 2 end
function GetTradingHouseGuildDetails(i) return ({ 77, 88 })[i], "Guild" .. i, 1 end
requests, timers = {}, {}
function zo_callLater(fn) timers[#timers + 1] = fn end
app:StartScan(true)
assert(app.scan and #app.scan.ids == 2 and app.scan.ids[2] == 88, "store guilds listed")
local function tick() local t = table.remove(timers) assert(t, "timer pending") t() end
tick()
assert(#requests >= 1 and requests[#requests][1] == 0, "first store page 0")
EVENT_MANAGER.events[EVENT_TRADING_HOUSE_SEARCH_RESULTS_RECEIVED](nil, 77, 2, 0, false)
local before = #requests
for _ = 1, 10 do if #requests > before then break end tick() end
assert(selected == 88 and #requests == before + 1, "switched to second store and requested it")
EVENT_MANAGER.events[EVENT_TRADING_HOUSE_SEARCH_RESULTS_RECEIVED](nil, 88, 2, 0, false)
tick()
assert(app.scan == nil, "both stores scanned")
selected = 77
zo_callLater = function() end

-- auto-scan on opening a trader respects the configured interval
function zo_callLater(fn) timers[#timers + 1] = fn end
timers, requests = {}, {}
app.sv.autoScan, app.sv.autoScanMinutes, app.sv.lastFullScan = true, 30, -100000
EVENT_MANAGER.events[EVENT_OPEN_TRADING_HOUSE]()
assert(#timers > 0, "auto-scan scheduled: " .. tostring(chat[#chat]))
tick()
app:FinishScan()
assert(app.sv.lastFullScan == now, "full scan time recorded")
timers = {}
EVENT_MANAGER.events[EVENT_OPEN_TRADING_HOUSE]()
assert(#timers == 0 and not app.scan, "skipped inside the interval")
app.sv.autoScanMinutes = 0
EVENT_MANAGER.events[EVENT_OPEN_TRADING_HOUSE]()
tick()
assert(app.scan, "interval 0 scans on every visit")
app:FinishScan("stopped")
app.sv.autoScan = false
timers = {}
EVENT_MANAGER.events[EVENT_OPEN_TRADING_HOUSE]()
assert(#timers == 0, "auto-scan can be disabled")
controls.DealRadarSetautoScanEvery.handlers.OnClicked()
assert(app.sv.autoScanMinutes == 5, "interval button cycles")
assert(controls.DealRadarSetautoScanEvery.text:find("5 min", 1, true))
zo_callLater = function() end

-- search filters narrow the list from the UI buttons
app.sv.cache = {}
for i, p in ipairs({ 100, 100, 100, 40 }) do
    M.CacheAdd(app.sv.cache, { name = "Filter Item", itemKey = "fi", stack = 1, price = p, unitPrice = p, seller = "@f" .. i,
        guildId = 77, guildName = "Test Guild", uniqueId = "fi" .. i, quality = i == 4 and 4 or 1, secondsLeft = 3600 }, now)
end
SLASH_COMMANDS["/dealradar"]("search")
app.searchText = "filter"
app:RefreshSearch()
assert(controls.DealRadarSearch4.hidden ~= true and controls.DealRadarSearch5.hidden == true, "4 results unfiltered")
controls.DealRadarFilterdiscount.handlers.OnClicked()
controls.DealRadarFilterdiscount.handlers.OnClicked()
controls.DealRadarFilterdiscount.handlers.OnClicked()
assert(app.searchFilters.minDiscount == 30 and controls.DealRadarSearch2.hidden == true and controls.DealRadarSearch1.hidden ~= true, "discount filter applied")
controls.DealRadarFilterreset.handlers.OnClicked()
assert(app.searchFilters.minDiscount == 0 and controls.DealRadarSearch4.hidden ~= true, "reset filters")
controls.DealRadarFilterquality.handlers.OnClicked()
assert(controls.DealRadarFilterquality.text == "Quality: White+")
app.searchFilters.minQuality, app.searchText = 0, ""

-- price info in tooltips, sell price suggestion, /dealradar price
app.sv.cache = {}
for i, p in ipairs({ 100, 200, 300 }) do
    M.CacheAdd(app.sv.cache, { name = "Potion of Speed", itemKey = "100:1:1", stack = 1, price = p, unitPrice = p,
        seller = "@t" .. i, guildId = i, uniqueId = "t" .. i, secondsLeft = 3600 }, now)
end
tipLines = {}
ItemTooltip:SetBagItem(BAG_BACKPACK, 5)
assert(#tipLines == 2 and tipLines[1]:find("median 200") and tipLines[1]:find("3 listings, 3 stores") and tipLines[2]:find("Stack of 4 at median: 800"), tipLines[1])
app.sv.tooltips = false
tipLines = {}
ItemTooltip:SetBagItem(BAG_BACKPACK, 5)
assert(#tipLines == 0, "tooltip setting off")
app.sv.tooltips = true
tipLines = {}
ItemTooltip:SetLink("|H1:item:999:1:1:0|h|h")
assert(#tipLines == 0, "no lines without data")

chat = {}
TRADING_HOUSE:OnPendingPostItemUpdated(5, true)
assert(postedPrice == 800, "stack of 4 at median 200: " .. tostring(postedPrice))
assert(chat[#chat]:find("Suggested price 800"), chat[#chat])
postedPrice = nil
TRADING_HOUSE:OnPendingPostItemUpdated(5, false)
app.sv.autoPrice = false
TRADING_HOUSE:OnPendingPostItemUpdated(5, true)
assert(postedPrice == nil, "no price when cleared or disabled")
app.sv.autoPrice = true

chat = {}
SLASH_COMMANDS["/dealradar"]("price |H1:item:100:1:1:0|h[Potion]|h")
assert(#chat == 2 and chat[1]:find("median 200") and chat[2]:find("Suggested unit sell price: 200"), table.concat(chat, "|"))
app.sv.cache = {}
chat = {}
SLASH_COMMANDS["/dealradar"]("price |H1:item:100:1:1:0|h[Potion]|h")
assert(chat[1]:find("No price data"))

-- disabled monitoring
app.sv.enabled = false
app.sv.alerted = {}
local before = #app.sv.deals
EVENT_MANAGER.events[EVENT_TRADING_HOUSE_RESPONSE_RECEIVED](nil, TRADING_HOUSE_RESULT_SEARCH_PENDING, TRADING_HOUSE_RESULT_SUCCESS)
assert(#app.sv.deals == before)
print("Integration tests passed")
