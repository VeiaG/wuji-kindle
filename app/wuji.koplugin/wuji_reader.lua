-- Читання: дрібний рядок унизу й віконце «Aa». Меню KOReader вимкнені
local Blitbuffer = require("ffi/blitbuffer")
local Panel = require("wuji_panel")
local Store = require("wuji_store")
local UI = require("wuji_ui")
local UIManager = require("ui/uimanager")
local u = UI.u

local BAR_H = u(46)
local function nothing() end

local Reader = {}

-- До ReadSettings: однаковий вигляд у всіх розділах, хоч кожен і окремий файл
function Reader.prepare(ui)
    local set = Store.reader()
    local margin = Panel.MARGINS[set.margin]
    for key, value in pairs{ copt_font_size = set.size, copt_h_page_margins = { margin, margin }, copt_t_page_margin = 14, copt_b_page_margin = 6, font_face = Panel.FONTS[set.font],
        copt_line_spacing = Panel.LINES[set.line], copt_font_base_weight = Panel.WEIGHTS[set.weight] } do
        ui.doc_settings:saveSetting(key, value)
    end
    local css = ui.styletweak.getCssText
    ui.styletweak.getCssText = function(this)
        local left = Store.reader().align == "left" and "h1, h2, h3, body, p, li, blockquote" or "h1, h2, h3"
        return (css(this) or "") .. "\n" .. left .. " { text-align: left !important; }"
    end
    local footer = ui.view.footer
    footer.getHeight = function() return BAR_H end
    footer.paintTo = function(_, bb, x, y) Reader.paintBar(ui, bb, x, y) end
    local apply = footer.applyFooterMode
    footer.applyFooterMode = function(this, mode)
        apply(this, mode)
        ui.view.footer_visible = true
    end
    ui.view.footer_visible = true
end

function Reader.paintBar(ui, bb, x, y)
    local page, pages = ui:getCurrentPage() or 1, ui.document:getPageCount()
    local left = UI.row{ UI.space(18), UI.icon("back", 22), UI.space(22), UI.icon("chapters", 20) }
    local middle = UI.column({ UI.text(page .. " / " .. pages, "regular", 13, nil, UI.GRAY), UI.gap(4), UI.progress(u(96), page / pages, 4) }, "center")
    -- Час оновлюється разом із гортанням, щоб екран зайвий раз не блимав
    local clock = Store.reader().clock and os.date("%H:%M") or ""
    local right = UI.row{ UI.text(clock, "regular", 13, nil, UI.GRAY), UI.space(16), UI.text("Aa", "display", 14, nil, UI.GRAY), UI.space(20) }
    local top = y + UI.H - BAR_H
    bb:paintRect(x, top, UI.W, BAR_H, Blitbuffer.COLOR_WHITE)
    for _, part in ipairs{ { left, 0 }, { middle, 0.5 }, { right, 1 } } do
        local size = part[1]:getSize()
        part[1]:paintTo(bb, x + math.floor((UI.W - size.w) * part[2]), top + math.floor((BAR_H - size.h) / 2))
        part[1]:free()
    end
end

function Reader.ready(ui, actions)
    for _, method in ipairs{ "onTapShowMenu", "onSwipeShowMenu", "onShowMenu", "onPressMenu" } do ui.menu[method] = nothing end
    for _, method in ipairs{ "onTapShowConfigMenu", "onSwipeShowConfigMenu", "onShowConfigMenu" } do ui.config[method] = nothing end
    ui.highlight.onHold = nothing
    local zone_h = u(54) / UI.H
    ui:registerTouchZones{ {
        id = "wuji_bar", ges = "tap",
        screen_zone = { ratio_x = 0, ratio_y = 1 - zone_h, ratio_w = 1, ratio_h = zone_h },
        overrides = { "tap_forward", "tap_backward", "readermenu_tap", "readermenu_ext_tap", "readerconfigmenu_tap", "readerconfigmenu_ext_tap", "readerfooter_tap", "readerhighlight_tap" },
        handler = function(ges)
            if ges.pos.x < u(52) then actions.book()
            elseif ges.pos.x < u(110) then actions.chapters()
            elseif ges.pos.x > UI.W - u(90) then Reader.showSettings(ui)
            elseif math.abs(ges.pos.x - UI.W / 2) < u(80) then actions.report(BAR_H + u(8)) end
            return true
        end,
    } }
end

function Reader.showSettings(ui) UIManager:show(Panel:new{ ui = ui, at = "bottom", offset = BAR_H + u(8) }) end

return Reader
