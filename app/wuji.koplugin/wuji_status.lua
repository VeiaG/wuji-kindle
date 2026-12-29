-- Рядок стану над усіма екранами: ліворуч час, праворуч Wi-Fi і заряд. Нічого не натискається.
-- Малює поточний стан щоразу, тож для оновлення досить перемалювати
local Device = require("device")
local Geom = require("ui/geometry")
local NetworkMgr = require("ui/network/manager")
local UI = require("wuji_ui")
local Widget = require("ui/widget/widget")
local u = UI.u

local Status = Widget:extend{}

function Status:init() self.dimen = Geom:new{ x = 0, y = 0, w = UI.W, h = u(34) } end
function Status:getSize() return self.dimen end

function Status.read()
    local power = Device:hasBattery() and Device:getPowerDevice()
    return { time = os.date("%H:%M"), wifi = NetworkMgr:isConnected() and true or false,
        battery = power and power:getCapacity(), charging = power and power:isCharging() or false }
end

function Status:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local now = Status.read()
    local right = UI.row{ UI.icon(now.wifi and "wifi" or "wifi_off", 18) }
    if now.battery then
        table.insert(right, UI.space(8))
        if now.charging then table.insert(right, UI.icon("bolt", 13)) table.insert(right, UI.space(2)) end
        table.insert(right, UI.text(now.battery .. "%", "bold", 14))
    end
    local time = UI.text(now.time, "bold", 14)
    for _, part in ipairs{ { time, x + UI.PAD }, { right, x + UI.W - UI.PAD - right:getSize().w } } do
        part[1]:paintTo(bb, part[2], y + u(22) - math.floor(part[1]:getSize().h / 2))
        part[1]:free()
    end
end

return Status
