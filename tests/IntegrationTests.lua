dofile("DealRadar\\Model.lua")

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

dofile("DealRadar\\DealRadar.lua")
EVENT_MANAGER.events[EVENT_ADD_ON_LOADED](nil, "DealRadar")
local app = DealRadar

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

-- disabled monitoring
app.sv.enabled = false
app.sv.alerted = {}
EVENT_MANAGER.events[EVENT_TRADING_HOUSE_RESPONSE_RECEIVED](nil, TRADING_HOUSE_RESULT_SEARCH_PENDING, TRADING_HOUSE_RESULT_SUCCESS)
assert(#app.sv.deals == 1)
print("Integration tests passed")
