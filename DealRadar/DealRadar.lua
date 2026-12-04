local NAME = "DealRadar"
local M = DealRadarModel
local PAGE = 9

local app = { page = 1, tab = "deals", toastToken = 0, scanStore = {} }
DealRadar = app

local QUALITY = { [0] = "Any", "White+", "Green+", "Blue+", "Purple+", "Legendary" }

local DEFAULTS = {
    enabled = true, sound = true, chat = true, announce = true, toast = true,
    cooldownHours = 6, rules = {}, deals = {}, alerted = {}, traders = {},
}

local function say(text) d("|c5EC8E6[Deal Radar]|r " .. text) end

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

local function readListings(guildId)
    local count = GetTradingHouseSearchResultsInfo()
    local listings = {}
    for i = 1, count do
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

function app:ShowToast(deal)
    local t = self.toast
    if not t then return end
    self.toastDeal = deal
    t.title:SetText("DEAL: " .. deal.name)
    t.body:SetText(string.format("%s x%d for %sg (%sg each)\n%s\nRule: %s\n%s", deal.name, deal.stack,
        M.FormatGold(deal.price), M.FormatGold(deal.unitPrice), deal.guildName, deal.rule, deal.reasons))
    t.window:SetHidden(false)
    self.toastToken = self.toastToken + 1
    local token = self.toastToken
    zo_callLater(function()
        if token == self.toastToken then t.window:SetHidden(true) end
    end, 20000)
end

function app:Notify(deal)
    local sv = self.sv
    table.insert(sv.deals, 1, deal)
    while #sv.deals > 100 do table.remove(sv.deals) end
    if sv.chat then say(dealText(deal) .. " | " .. deal.rule .. ": " .. deal.reasons) end
    if sv.announce and ZO_Alert then
        ZO_Alert(UI_ALERT_CATEGORY_ALERT, sv.sound and SOUNDS and SOUNDS.NEW_NOTIFICATION or nil,
            "Deal: " .. deal.name .. " " .. M.FormatGold(deal.unitPrice) .. "g each")
    elseif sv.sound and PlaySound and SOUNDS then
        PlaySound(SOUNDS.NEW_NOTIFICATION)
    end
    if sv.toast then self:ShowToast(deal) end
    if self.window and not self.window:IsHidden() then self:Refresh() end
end

function app:Process(listings)
    local sv = self.sv
    if not sv.enabled then return 0 end
    for _, l in ipairs(listings) do M.Record(self.scanStore, l) end
    local now, alerts = GetTimeStamp(), 0
    M.Prune(sv.alerted, now, 7 * 24 * 3600)
    for _, l in ipairs(listings) do
        if not (sv.ignoredSellers and sv.ignoredSellers[l.seller]) then
            local ttc = ttcInfo(l.link)
            for _, rule in ipairs(sv.rules) do
                local ok, reasons, metrics = M.Evaluate(rule, l, ttc, self.scanStore)
                if ok and M.ShouldAlert(sv.alerted, rule.name, l, now, sv.cooldownHours * 3600) then
                    alerts = alerts + 1
                    self:Notify({
                        name = l.name, link = l.link, stack = l.stack, price = l.price, unitPrice = l.unitPrice,
                        seller = l.seller, guildId = l.guildId, guildName = l.guildName, rule = rule.name,
                        reasons = table.concat(reasons, "; "), ttcAvg = ttc and ttc.Avg or nil,
                        nextCheapest = metrics.nextCheapest, time = now,
                    })
                    break
                end
            end
        end
    end
    return alerts
end

function app:OnSearchResponse(responseType, result)
    if responseType ~= TRADING_HOUSE_RESULT_SEARCH_PENDING or result ~= TRADING_HOUSE_RESULT_SUCCESS then return end
    local _, page = GetTradingHouseSearchResultsInfo()
    if page == 0 then self.scanStore = {} end
    local guildId = GetSelectedTradingHouseGuildId()
    self:Process(readListings(guildId))
end

-- UI -------------------------------------------------------------------------

local FIELDS = {
    { "name", "Rule name", "text" },
    { "itemText", "Item name contains", "text" },
    { "maxUnitPrice", "Max price per unit (g)", "number" },
    { "belowPct", "At least % below TTC", "number" },
    { "belowGold", "At least gold below TTC", "number" },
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
end

function app:SelectedRule() return self.sv.rules[self.ruleIndex or 0] end

function app:RefreshRules()
    local rule = self:SelectedRule()
    for i, row in ipairs(self.ruleRows) do
        local r = self.sv.rules[i]
        row.data = r
        row.button:SetHidden(not r)
        if r then row.button:SetText((r.enabled and "[on] " or "[off] ") .. r.name .. (i == self.ruleIndex and "  <" or "")) end
    end
    self.fieldBusy = true
    for _, f in ipairs(self.fieldControls) do
        f.edit:SetHidden(not rule)
        f.label:SetHidden(not rule)
        if rule then f.edit:SetText(tostring(fieldValue(rule, f.key) or "")) end
    end
    self.fieldBusy = false
    for _, b in ipairs(self.ruleButtons) do b:SetHidden(not rule) end
    if rule then
        self.ruleButtons.toggle:SetText(rule.enabled and "Disable" or "Enable")
        self.ruleButtons.basis:SetText("TTC basis: " .. rule.ttcBasis)
        self.ruleButtons.quality:SetText("Quality: " .. QUALITY[rule.minQuality or 0])
        self.ruleButtons.guild:SetText("Guild: " .. guildName(rule.guildId))
        self.ruleButtons.ttc:SetText("Need TTC data: " .. (rule.requireTtc and "yes" or "no"))
        local warn = M.HasPriceCriterion(rule) and "" or "Set a price criterion or this rule never fires."
        self.ruleWarn:SetText(warn)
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
            "Stack: %d\nTotal: %sg\nPer unit: %sg\nTTC avg: %s\nNext cheapest seen: %s\nSeller: %s\nGuild: %s\nNearest wayshrine: %s\n\nRule: %s\nWhy: %s",
            d_.stack, M.FormatGold(d_.price), M.FormatGold(d_.unitPrice),
            d_.ttcAvg and (M.FormatGold(d_.ttcAvg) .. "g") or "no TTC data",
            d_.nextCheapest and (M.FormatGold(d_.nextCheapest) .. "g") or "n/a",
            d_.seller or "?", d_.guildName or "?", where, d_.rule, d_.reasons))
    else
        self.detailTitle:SetText("")
        self.detail:SetText("Select a deal.")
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
end

function app:Refresh()
    local t = self.tab
    for name, group in pairs(self.groups) do
        for _, c in ipairs(group) do c:SetHidden(name ~= t) end
    end
    if t == "deals" then self:RefreshDeals()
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
    local bg = control(window, "Background", CT_BACKDROP, 0, 0, W, H)
    bg:SetCenterColor(0.03, 0.06, 0.08, 0.97)
    bg:SetEdgeColor(0.37, 0.78, 0.9, 1)
    label(window, "Title", 24, 14, 500, 35, "ZoFontWinH1", "DEAL RADAR")
    self.status = label(window, "Status", 26, 48, 700, 22, "ZoFontGameSmall")
    button(window, "Close", W - 58, 14, 44, 30, "X", function() SCENE_MANAGER:HideTopLevel(window) end)
    button(window, "TabDeals", 25, 80, 140, 30, "Deals", function() self:SetTab("deals") end)
    button(window, "TabRules", 170, 80, 140, 30, "Rules", function() self:SetTab("rules") end)
    button(window, "TabSettings", 315, 80, 140, 30, "Settings", function() self:SetTab("settings") end)

    local groups = { deals = {}, rules = {}, settings = {} }
    self.groups = groups
    local function add(group, c) groups[group][#groups[group] + 1] = c return c end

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

    -- Rules tab
    self.ruleRows = {}
    for i = 1, 12 do
        local row = {}
        row.button = add("rules", button(window, "RuleRow" .. i, 25, 125 + (i - 1) * 34, 260, 30, "", function()
            self.ruleIndex = i
            self:RefreshRules()
        end))
        self.ruleRows[i] = row
    end
    add("rules", button(window, "RuleNew", 25, 540, 125, 30, "New rule", function()
        local rule = M.NewRule()
        table.insert(self.sv.rules, rule)
        self.ruleIndex = #self.sv.rules
        self:RefreshRules()
    end))
    add("rules", button(window, "RuleDelete", 160, 540, 125, 30, "Delete rule", function()
        if self.ruleIndex and self.sv.rules[self.ruleIndex] then
            table.remove(self.sv.rules, self.ruleIndex)
            self.ruleIndex = nil
            self:RefreshRules()
        end
    end))
    self.fieldControls = {}
    for i, def in ipairs(FIELDS) do
        local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
        local x, y = 310 + col * 320, 125 + row * 62
        local lab = add("rules", label(window, "FieldLabel" .. i, x, y, 300, 22, "ZoFontGameSmall", def[2]))
        local edit = add("rules", control(window, "Field" .. i, CT_EDITBOX, x, y + 22, 300, 28))
        edit:SetFont("ZoFontGame")
        edit:SetMaxInputChars(60)
        edit:SetHandler("OnTextChanged", function(c)
            local rule = self:SelectedRule()
            if rule and not self.fieldBusy then setField(rule, def[1], def[3], c:GetText()) end
        end)
        edit:SetHandler("OnEscape", function(c) c:LoseFocus() end)
        self.fieldControls[i] = { key = def[1], label = lab, edit = edit }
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
    local function setting(key, y, callback)
        self.settingButtons[key] = add("settings", button(window, "Set" .. key, 25, y, 300, 32, "", function()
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
    add("settings", label(window, "SettingsHelp", 350, 130, 570, 360, "ZoFontGameSmall",
        "Deal Radar can only check listings your game client has loaded. Search or browse a guild store and every result page is evaluated against your rules.\n\n" ..
        "Teleport goes to the wayshrine that was nearest to that guild's trader when you last opened it. Traders change weekly, so re-open a trader after rotation.\n\n" ..
        "TTC comparisons need Tamriel Trade Centre installed with price data for the item."))

    self:CreateToast()
    SCENE_MANAGER:RegisterTopLevel(window, false)
end

function app:Open(tab)
    if tab then self.tab = tab end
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
    app:CreateUI()
    EVENT_MANAGER:RegisterForEvent(NAME, EVENT_TRADING_HOUSE_RESPONSE_RECEIVED, function(_, responseType, result)
        app:OnSearchResponse(responseType, result)
    end)
    EVENT_MANAGER:RegisterForEvent(NAME, EVENT_OPEN_TRADING_HOUSE, function()
        app.scanStore = {}
        local id = GetSelectedTradingHouseGuildId()
        if app:LearnTrader(id) then
            local t = app.sv.traders[id]
            if t then say("Learned trader for " .. guildName(id) .. ": nearest wayshrine is " .. t.nodeName .. ".") end
        end
    end)
    SLASH_COMMANDS["/dealradar"] = function(arg)
        arg = (arg or ""):lower()
        if arg == "rules" or arg == "settings" or arg == "deals" then app:Open(arg) else app:Toggle() end
    end
end

EVENT_MANAGER:RegisterForEvent(NAME, EVENT_ADD_ON_LOADED, onLoaded)
