-- Цеглинки інтерфейсу. Розміри як у макеті: ширина екрана = 632 одиниці
local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local TopContainer = require("ui/widget/container/topcontainer")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconWidget = require("ui/widget/iconwidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local ProgressWidget = require("ui/widget/progresswidget")
local RenderImage = require("ui/renderimage")
local RightContainer = require("ui/widget/container/rightcontainer")
local Screen = require("device").screen
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Widget = require("ui/widget/widget")

local UI = { W = Screen:getWidth(), H = Screen:getHeight(), GRAY = Blitbuffer.Color8(0x55) }
local WHITE, BLACK = Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_BLACK

function UI.u(n) return math.floor(n * UI.W / 632 + 0.5) end
local u = UI.u
UI.PAD = u(24)
UI.CW = UI.W - 2 * UI.PAD -- ширина вмісту

local FACES = { regular = "Onest-Regular.ttf", bold = "Onest-Bold.ttf", display = "Unbounded-ExtraBold.ttf",
    reader_sans = "noto/NotoSans-Regular.ttf", reader_serif = "noto/NotoSerif-Regular.ttf", reader_mono = "droid/DroidSansMono.ttf" }
function UI.face(kind, size)
    return Font:getFace(FACES[kind], u(size) * 1000 / Screen:scaleBySize(1000))
end

function UI.text(str, kind, size, width, color)
    return TextWidget:new{ text = str, face = UI.face(kind, size), max_width = width, fgcolor = color or BLACK, padding = 0 }
end

function UI.box(str, kind, size, width, lines, opts)
    local face = UI.face(kind, size)
    local box = { text = str, face = face, width = width, line_height = 0.25, alignment = opts and opts.align or "left" }
    if lines then
        box.height = math.ceil(lines * 1.25 * face.size) + 2
        box.height_adjust = true
        box.height_overflow_show_ellipsis = true
    end
    return TextBoxWidget:new(box)
end

function UI.icon(name, size, white)
    return IconWidget:new{ icon = "wuji_" .. name .. (white and "_w" or ""), width = u(size), height = u(size), alpha = true }
end

-- QR із білим полем навколо; у темній темі не інвертується, інакше не всі камери його прочитають
function UI.qr(str, size)
    local ok, grid = require("ffi/qrencode").qrcode(str)
    if not ok then return end
    local cell = math.floor(size / (#grid + 8))
    local side = cell * (#grid + 8)
    local bb = Blitbuffer.new(side, side)
    bb:fill(WHITE)
    for x, column in ipairs(grid) do
        for y, value in ipairs(column) do
            if value > 0 then bb:paintRect((x + 3) * cell, (y + 3) * cell, cell, cell, BLACK) end
        end
    end
    return require("ui/widget/imagewidget"):new{ image = bb, width = side, height = side, original_in_nightmode = true }
end

function UI.gap(n) return VerticalSpan:new{ width = u(n) } end
function UI.space(n) return HorizontalSpan:new{ width = u(n) } end
function UI.line(width, thick) return LineWidget:new{ background = thick and BLACK or Blitbuffer.COLOR_GRAY, dimen = Geom:new{ w = width, h = thick and u(2) or 1 } } end

-- Дотик по будь-якому віджету; callback отримує частку ширини, де торкнулись
local Tap = InputContainer:extend{ callback = nil, slide = false }
function Tap:init()
    local size = self[1]:getSize()
    self.dimen = Geom:new{ w = size.w, h = size.h }
    local range = function() return self.dimen end
    self.ges_events = { Touch = { GestureRange:new{ ges = "tap", range = range } } }
    if self.slide then self.ges_events.Slide = { GestureRange:new{ ges = "pan_release", range = range } } end
end
function Tap:onTouch(_, ges)
    self.callback((ges.pos.x - self.dimen.x) / self.dimen.w)
    return true
end
Tap.onSlide = Tap.onTouch
function UI.tap(widget, callback, slide) return Tap:new{ widget, callback = callback, slide = slide } end

function UI.right(widget, w, h) return RightContainer:new{ dimen = Geom:new{ w = w, h = h }, widget } end
-- w = nil: за шириною вмісту
function UI.center(widget, w, h) w = w or widget:getSize().w return CenterContainer:new{ dimen = Geom:new{ w = w, h = h }, widget } end

-- Рядок: ліве притиснуте ліворуч, праве праворуч
function UI.split(left, right, width, height)
    height = height or math.max(left:getSize().h, right:getSize().h)
    local dimen = Geom:new{ w = width, h = height }
    return OverlapGroup:new{ dimen = dimen,
        LeftContainer:new{ dimen = dimen:copy(), left }, RightContainer:new{ dimen = dimen:copy(), right } }
end

function UI.frame(widget, opts)
    return FrameContainer:new{
        bordersize = opts.border and u(opts.border) or 0, radius = u(opts.radius or 0),
        background = opts.black and BLACK or WHITE, color = BLACK,
        padding = 0, margin = 0,
        CenterContainer:new{ dimen = Geom:new{
            w = opts.w - 2 * (opts.border and u(opts.border) or 0), h = opts.h - 2 * (opts.border and u(opts.border) or 0) }, widget },
    }
end

-- Вміст біля верхнього краю, а не посередині
function UI.top(widget, w, h) return TopContainer:new{ dimen = Geom:new{ w = w, h = h }, widget } end

function UI.button(str, w, h, callback, outline)
    return UI.tap(UI.frame(UI.text(str, "bold", 17, w - u(20), not outline and WHITE or BLACK),
        { w = w, h = h, radius = 13, black = not outline, border = outline and 2 }), callback)
end

function UI.progress(width, part, height)
    return ProgressWidget:new{ width = width, height = u(height or 7), percentage = math.max(0, math.min(1, part)),
        margin_h = 0, margin_v = 0, radius = u(3), bordersize = math.max(1, u(1)), fillcolor = BLACK }
end

function UI.chip(str, max_width)
    local text = UI.text(str, "bold", 14, max_width - u(24))
    return UI.frame(text, { w = text:getSize().w + u(24), h = u(32), radius = 10, border = 1.5 })
end

-- Обкладинка завжди 2:3: зайве обрізається, а не розтягується
local Cover = Widget:extend{ path = nil, title = "", width = 0 }
function Cover:init()
    self.height = math.floor(self.width * 3 / 2)
    self.dimen = Geom:new{ w = self.width, h = self.height }
    local ok, image = pcall(RenderImage.renderImageFile, RenderImage, self.path, false)
    if self.path and ok and image then
        local iw, ih = image:getWidth(), image:getHeight()
        local scale = math.max(self.width / iw, self.height / ih)
        self.image = RenderImage:scaleBlitBuffer(image, math.ceil(iw * scale), math.ceil(ih * scale), true)
    else
        self.fallback = UI.center(UI.box(self.title, "bold", 14, math.floor(self.width * 0.84), 5, { align = "center" }), self.width, self.height)
    end
end
function Cover:getSize() return self.dimen end
function Cover:paintTo(bb, x, y)
    local w, h, r = self.width, self.height, u(9)
    if self.image then
        bb:blitFrom(self.image, x, y, math.floor((self.image:getWidth() - w) / 2), math.floor((self.image:getHeight() - h) / 2), w, h)
        -- Темна тема інвертує весь екран; картинку повертаємо, щоб не була негативом
        if Screen.night_mode then bb:invertRect(x, y, w, h) end
        for i = 0, r - 1 do
            local cut = math.ceil(r - math.sqrt(r * r - (r - i) * (r - i)))
            for _, row in ipairs{ y + i, y + h - 1 - i } do
                bb:paintRect(x, row, cut, 1, WHITE)
                bb:paintRect(x + w - cut, row, cut, 1, WHITE)
            end
        end
    else
        self.fallback:paintTo(bb, x, y)
    end
    bb:paintBorder(x, y, w, h, math.max(1, u(1)), BLACK, r)
end
function Cover:free()
    if self.image then self.image:free() self.image = nil end
    if self.fallback then self.fallback:free() end
end
function UI.cover(path, title, width) return Cover:new{ path = path, title = title, width = width } end

-- Висота ще не заповненої колонки: група кешує розміри, тож скидаємо їх
function UI.height(group)
    local h = group:getSize().h
    group:resetLayout()
    return h
end

function UI.column(items, align)
    items.align = align or "left"
    return VerticalGroup:new(items)
end
function UI.row(items, align)
    items.align = align or "center"
    return HorizontalGroup:new(items)
end

return UI
