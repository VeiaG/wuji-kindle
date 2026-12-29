-- Віконце налаштувань на всю ширину. У читанні дві вкладки, «Текст» і «Світло», на решті екранів лише світло й тема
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
local Panel = InputContainer:extend{ name = "wuji_panel", ui = nil, at = "top", offset = 0, tab = "text" }

Panel.MARGINS = { 6, 18, 32, 48, 66, 86, 108, 130 }
Panel.LINES = { 80, 90, 100, 110, 120, 130, 145, 160, 180 } -- відсотки від звичайного інтервалу
Panel.WEIGHTS = { 0, 0.5, 1, 1.5, 2, 3 }
Panel.FONTS = { sans = "Noto Sans", serif = "Noto Serif", mono = "Droid Sans Mono" }

function Panel:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = UI.W, h = UI.H }
    self.ges_events = { Outside = { GestureRange:new{ ges = "tap", range = self.dimen } } }
    self:build()
end

local INNER = UI.W - u(32) - u(40)
local HALF = math.floor((INNER - u(20)) / 2)
local CONTROL_H = u(48)

function Panel:build()
    self.controls = {} -- назва -> віджет, для перевірок
    local items = {}
    local function add(widget)
        if #items > 0 then table.insert(items, UI.gap(16)) end
        table.insert(items, widget)
    end
    local function labeled(label, control)
        return UI.column{ UI.text(label, "bold", 13, nil, UI.GRAY), UI.gap(6), control }
    end
    local function button(name, content, w, on, callback)
        local widget = UI.tap(UI.frame(content, { w = w, h = CONTROL_H, radius = 12, border = 2, black = on }), callback)
        self.controls[name] = widget
        return widget
    end
    local function sign(name, str, callback) return button(name, UI.text(str, "bold", 22), u(62), false, callback) end
    local function stepper(name, label, value, change)
        return labeled(label, UI.row{ sign(name .. "-", "−", function() change(-1) end),
            UI.center(UI.text(tostring(value), "bold", 17), HALF - 2 * u(62), CONTROL_H), sign(name .. "+", "+", function() change(1) end) })
    end
    local function choices(name, label, list, current, pick)
        local gap = u(8)
        local w = math.floor((INNER - (#list - 1) * gap) / #list)
        local row = UI.row{}
        for i, item in ipairs(list) do
            if i > 1 then table.insert(row, UI.space(8)) end
            local on = item[1] == current
            table.insert(row, button(name .. ":" .. tostring(item[1]), UI.text(item[2], item[3] or "bold", 15, w - u(12), on and Blitbuffer.COLOR_WHITE or nil), w, on,
                function() if not on then pick(item[1]) end end))
        end
        return labeled(label, row)
    end
    -- steps: скільки поділок має саме залізо, кнопки ходять по одній
    local function slider(name, label, part, steps, change)
        local bar_w = INNER - 2 * u(62) - 2 * u(14)
        local function set(at)
            change(math.max(0, math.min(1, at)))
            self:refresh()
        end
        local function step(delta) return function() set((math.floor(part * steps + 0.5) + delta) / steps) end end
        return labeled(label, UI.row{ sign(name .. "-", "−", step(-1)), UI.space(14),
            UI.tap(UI.center(UI.progress(bar_w, part, 14), bar_w, CONTROL_H), set, true), UI.space(14), sign(name .. "+", "+", step(1)) })
    end

    if self.ui then
        local tabs = UI.row{}
        for i, item in ipairs{ { "text", "Текст" }, { "light", "Світло" } } do
            if i > 1 then table.insert(tabs, UI.space(20)) end
            local on = self.tab == item[1]
            local widget = UI.tap(UI.column{ UI.center(UI.text(item[2], "bold", 17, nil, not on and UI.GRAY or nil), HALF, u(38)),
                on and UI.line(HALF, true) or UI.gap(2) }, function()
                if on then return end
                self.tab = item[1]
                self:refresh()
            end)
            self.controls["tab:" .. item[1]] = widget
            table.insert(tabs, widget)
        end
        add(tabs)
    end

    if self.ui and self.tab == "text" then
        local set = Store.reader()
        local doc, conf = self.ui.document, self.ui.document.configurable
        local function level(key, list, delta) set[key] = math.max(1, math.min(#list, set[key] + delta)) return list[set[key]] end
        add(choices("font", "Шрифт", { { "sans", "Без засічок", "reader_sans" }, { "serif", "Із засічками", "reader_serif" }, { "mono", "Моно", "reader_mono" } }, set.font,
            function(font) set.font = font self:apply(Event:new("SetFont", Panel.FONTS[font])) end))
        add(UI.row{
            stepper("size", "Розмір", set.size, function(delta)
                set.size = math.max(14, math.min(44, set.size + delta))
                conf.font_size = set.size
                doc:setFontSize(Screen:scaleBySize(set.size))
                self:apply(Event:new("UpdatePos"))
            end), UI.space(20),
            stepper("line", "Міжрядковий інтервал", Panel.LINES[set.line] .. "%", function(delta)
                conf.line_spacing = level("line", Panel.LINES, delta)
                doc:setInterlineSpacePercent(conf.line_spacing)
                self:apply(Event:new("UpdatePos"))
            end) })
        add(UI.row{
            stepper("margin", "Поля", set.margin, function(delta)
                local margin = level("margin", Panel.MARGINS, delta)
                conf.h_page_margins = { margin, margin }
                self:apply(Event:new("SetPageHorizMargins", { margin, margin }))
            end), UI.space(20),
            stepper("weight", "Насиченість", set.weight, function(delta)
                conf.font_base_weight = level("weight", Panel.WEIGHTS, delta)
                doc:setFontBaseWeight(conf.font_base_weight)
                self:apply(Event:new("UpdatePos"))
            end) })
        add(choices("align", "Вирівнювання", { { "justify", "По ширині" }, { "left", "Ліворуч" } }, set.align,
            function(align) set.align = align self:apply(Event:new("ApplyStyleSheet")) end))
        add(choices("clock", "Годинник унизу", { { true, "Показувати" }, { false, "Сховати" } }, set.clock, function(on)
            set.clock = on
            Store.settings:flush()
            self:refresh()
        end))
    else
        add(choices("theme", "Тема", { { false, "Світла" }, { true, "Темна" } }, G_reader_settings:isTrue("night_mode"), function(on)
            UIManager:broadcastEvent(Event:new("SetNightMode", on))
            self:refresh("full")
        end))
        local power = Device:getPowerDevice()
        if Device:hasFrontlight() then
            local low, high = power.fl_min, power.fl_max
            add(slider("light", "Світло", (power:frontlightIntensity() - low) / (high - low), high - low, function(at) power:setIntensity(math.floor(low + at * (high - low) + 0.5)) end))
        end
        if Device:hasNaturalLight() then
            add(slider("warmth", "Тепло", power:frontlightWarmth() / 100, power.fl_warmth_max, function(at) power:setWarmth(math.floor(at * 100 + 0.5)) end))
        end
    end

    local list = UI.column(items)
    local box = UI.frame(list, { w = UI.W - u(32), h = UI.height(list) + u(36), radius = 18, border = 2 })
    local w, h = box:getSize().w, box:getSize().h
    self.box_area = Geom:new{ x = u(16), y = self.at == "top" and self.offset or UI.H - h - self.offset, w = w, h = h }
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
