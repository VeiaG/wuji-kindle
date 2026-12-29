-- «Помилка на сторінці»: дотик до номера сторінки. Причина необов'язкова, друкувати нічого не треба
local Api = require("wuji_api")
local Blitbuffer = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InfoMessage = require("ui/widget/infomessage")
local InputContainer = require("ui/widget/container/inputcontainer")
local OverlapGroup = require("ui/widget/overlapgroup")
local Store = require("wuji_store")
local Sync = require("wuji_sync")
local UI = require("wuji_ui")
local UIManager = require("ui/uimanager")
local util = require("util")
local u = UI.u

local Report = InputContainer:extend{ name = "wuji_report", item = nil, page = 1, offset = 0 }
local REASONS = { "Не українською", "Пропущений текст" }
local EDGE = 120 -- скільки символів з кожного краю сторінки

-- «початок … кінець» того, що зараз на екрані
function Report.pageText(ui)
    local found = ui.document:getTextFromPositions({ x = 0, y = 0 }, { x = UI.W, y = UI.H - u(46) }, true)
    local text = found and found.text and found.text:gsub("%s+", " "):match("^%s*(.-)%s*$") or ""
    local chars = util.splitToChars(text)
    if #chars <= 2 * EDGE then return text end
    return table.concat(chars, "", 1, EDGE) .. " … " .. table.concat(chars, "", #chars - EDGE + 1)
end

function Report.open(ui, slug, number, offset)
    local book, chapter = Store.get(slug), Api.chapterId(slug, number)
    local text = Report.pageText(ui)
    if not book or not book.id or not chapter or text == "" then
        UIManager:show(InfoMessage:new{ text = "Для цієї сторінки скаргу зараз не надіслати. Спробуй, коли буде мережа.", timeout = 4 })
        return
    end
    UIManager:show(Report:new{ item = { chapter = chapter, book = book.id, number = number, text = text }, page = ui:getCurrentPage(), offset = offset })
end

function Report:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = UI.W, h = UI.H }
    self.ges_events = { Outside = { GestureRange:new{ ges = "tap", range = self.dimen } } }
    self:build()
end

function Report:build()
    self.controls = {} -- назва -> віджет, для перевірок
    local inner = UI.W - u(72)
    local half = math.floor((inner - u(8)) / 2)
    local function button(name, str, on, callback)
        local widget = UI.tap(UI.frame(UI.text(str, "bold", 15, half - u(12), on and Blitbuffer.COLOR_WHITE or nil), { w = half, h = u(48), radius = 12, border = 2, black = on }), callback)
        self.controls[name] = widget
        return widget
    end
    local reasons = UI.row{}
    for i, reason in ipairs(REASONS) do
        local on = self.item.reason == reason
        if i > 1 then table.insert(reasons, UI.space(8)) end
        table.insert(reasons, button("reason:" .. i, reason, on, function()
            self.item.reason = not on and reason or nil
            self:build()
            UIManager:setDirty("all", "ui")
        end))
    end
    local list = UI.column{
        UI.text("Помилка на цій сторінці?", "display", 18, inner), UI.gap(8),
        UI.text("Розділ " .. self.item.number .. ", сторінка " .. self.page, "regular", 15, inner, UI.GRAY), UI.gap(18),
        UI.text("Що не так (необов'язково)", "bold", 13, inner, UI.GRAY), UI.gap(6),
        reasons, UI.gap(18),
        UI.row{ button("cancel", "Скасувати", false, function() self:close() end), UI.space(8), button("send", "Надіслати", true, function() self:send() end) },
    }
    local box = UI.frame(list, { w = UI.W - u(32), h = UI.height(list) + u(40), radius = 18, border = 2 })
    local w, h = box:getSize().w, box:getSize().h
    self.box_area = Geom:new{ x = u(16), y = UI.H - h - self.offset, w = w, h = h }
    box.overlap_offset = { self.box_area.x, self.box_area.y }
    if self[1] then self[1]:free() end
    self[1] = OverlapGroup:new{ dimen = self.dimen:copy(), box }
end

function Report:close()
    UIManager:close(self)
    UIManager:setDirty("all", "ui")
end

function Report:send()
    if self.sent then return end
    self.sent = true
    self:close()
    Store.addComplaint(self.item)
    Sync.complaints(function(state)
        UIManager:show(InfoMessage:new{ timeout = 3, text = state == "ok" and "Дякуємо! Скаргу надіслано."
            or state == "wait" and "Дякуємо! Надішлемо, коли буде мережа." or "Сайт не прийняв цю скаргу: можливо, розділ уже змінили." })
    end)
end

function Report:onOutside(_, ges)
    if not ges.pos:intersectWith(self.box_area) then self:close() end
    return true
end

return Report
