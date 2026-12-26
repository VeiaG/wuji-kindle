-- Віконце налаштувань: у читанні текст і світло, на решті екранів лише світло й тема
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local OverlapGroup = require("ui/widget/overlapgroup")
local Store = require("wuji_store")
local UI = require("wuji_ui")
local UIManager = require("ui/uimanager")
local Screen = Device.screen
local u = UI.u

-- ui: ReaderUI під час читання або nil; at: "top" чи "bottom", відступ від краю
local Panel = InputContainer:extend{ name = "wuji_panel", ui = nil, at = "top", offset = 0 }

Panel.MARGINS = { { "1", 6 }, { "2", 18 }, { "3", 32 }, { "4", 48 }, { "5", 66 }, { "6", 86 }, { "7", 108 }, { "8", 130 } }
Panel.FONTS = { [true] = "Noto Serif", [false] = "Noto Sans" }
local MARGINS, FONTS = Panel.MARGINS, Panel.FONTS

function Panel:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = UI.W, h = UI.H }
    self.ges_events = { Outside = { GestureRange:new{ ges = "tap", range = self.dimen } } }
    self:build()
end

function Panel:build()
    local label_w, control_w = u(80), u(300)
    local items = {}
    local function row(label, control)
        if #items > 0 then table.insert(items, UI.gap(14)) end
        table.insert(items, UI.row{ UI.split(UI.text(label, "bold", 15, label_w), UI.space(1), label_w, u(46)), control })
    end
    local function stepper(value, change)
        local function step(sign, delta)
            return UI.tap(UI.frame(UI.text(sign, "bold", 20), { w = u(56), h = u(46), radius = 12, border = 2 }), function() change(delta) end)
        end
        return UI.row{ step("−", -1), UI.center(UI.text(tostring(value), "bold", 16), control_w - 2 * u(56), u(46)), step("+", 1) }
    end
    local function choice(str, on, callback)
        return UI.tap(UI.frame(UI.text(str, "bold", 13, nil, on and Blitbuffer.COLOR_WHITE or nil), { w = math.floor(control_w / 2), h = u(46), radius = 12, border = 2, black = on }), callback)
    end
    -- steps: скільки поділок має саме залізо, кнопки ходять по одній
    local function slider(label, part, steps, change)
        local bar_w = control_w - 2 * u(56) - 2 * u(12)
        local function set(at)
            change(math.max(0, math.min(1, at)))
            self:refresh()
        end
        local function step(sign, delta)
            return UI.tap(UI.frame(UI.text(sign, "bold", 20), { w = u(56), h = u(46), radius = 12, border = 2 }), function()
                set((math.floor(part * steps + 0.5) + delta) / steps)
            end)
        end
        row(label, UI.row{ step("−", -1), UI.space(12), UI.tap(UI.center(UI.progress(bar_w, part, 14), bar_w, u(46)), set, true), UI.space(12), step("+", 1) })
    end

    if self.ui then
        local set = Store.reader()
        local doc, conf = self.ui.document, self.ui.document.configurable
        row("Розмір", stepper(set.size, function(delta)
            set.size = math.max(14, math.min(44, set.size + delta))
            conf.font_size = set.size
            doc:setFontSize(Screen:scaleBySize(set.size))
            self:apply(Event:new("UpdatePos"))
        end))
        row("Поля", stepper(MARGINS[set.margin][1], function(delta)
            set.margin = math.max(1, math.min(#MARGINS, set.margin + delta))
            local margin = MARGINS[set.margin][2]
            conf.h_page_margins = { margin, margin }
            self:apply(Event:new("SetPageHorizMargins", { margin, margin }))
        end))
        row("Шрифт", UI.row{
            choice("Із засічками", set.serif, function() set.serif = true self:apply(Event:new("SetFont", FONTS[true])) end),
            choice("Без", not set.serif, function() set.serif = false self:apply(Event:new("SetFont", FONTS[false])) end),
        })
    end
    local night = G_reader_settings:isTrue("night_mode")
    local function theme(on)
        UIManager:broadcastEvent(Event:new("SetNightMode", on))
        self:refresh("full")
    end
    row("Тема", UI.row{ choice("Світла", not night, function() theme(false) end), choice("Темна", night, function() theme(true) end) })
    local power = Device:getPowerDevice()
    if Device:hasFrontlight() then
        local low, high = power.fl_min, power.fl_max
        slider("Світло", (power:frontlightIntensity() - low) / (high - low), high - low, function(at) power:setIntensity(math.floor(low + at * (high - low) + 0.5)) end)
    end
    if Device:hasNaturalLight() then
        slider("Тепло", power:frontlightWarmth() / 100, power.fl_warmth_max, function(at) power:setWarmth(math.floor(at * 100 + 0.5)) end)
    end

    local list = UI.column(items)
    local size = list:getSize()
    local box = UI.frame(list, { w = size.w + u(36), h = size.h + u(36), radius = 18, border = 2 })
    local w, h = box:getSize().w, box:getSize().h
    self.box_area = Geom:new{ x = UI.W - w - u(16), y = self.at == "top" and self.offset or UI.H - h - self.offset, w = w, h = h }
    box.overlap_offset = { self.box_area.x, self.box_area.y }
    if self[1] then self[1]:free() end
    self[1] = OverlapGroup:new{ dimen = self.dimen:copy(), box }
end

function Panel:refresh(mode)
    self:build()
    UIManager:setDirty("all", mode or "ui")
end

function Panel:apply(event)
    self.ui:handleEvent(event)
    Store.settings:flush()
    self:refresh()
end

function Panel:onOutside(_, ges)
    if not ges.pos:intersectWith(self.box_area) then
        UIManager:close(self)
        UIManager:setDirty("all", "ui")
    end
    return true
end

return Panel
