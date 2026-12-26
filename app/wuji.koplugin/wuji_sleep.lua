-- Екран сну: обкладинка книги, яку читають, інакше випадкова із завантажених
local Api = require("wuji_api")
local Blitbuffer = require("ffi/blitbuffer")
local RenderImage = require("ui/renderimage")
local Screen = require("device").screen
local Screensaver = require("ui/screensaver")
local Store = require("wuji_store")
local logger = require("logger")
local lfs = require("libs/libkoreader-lfs")

local function randomCover()
    local dir, list = Api.root .. "/covers", {}
    if lfs.attributes(dir, "mode") ~= "directory" then return end
    for name in lfs.dir(dir) do if name:match("%.img$") then list[#list + 1] = dir .. "/" .. name end end
    if #list == 0 then return end
    math.randomseed(os.time())
    return list[math.random(#list)]
end

-- Ціла обкладинка, а боки заповнює вона ж, розтягнута й розмита (стиснути до крихти й збільшити)
local function fill(cover)
    local W, H = Screen:getWidth(), Screen:getHeight()
    local w, h = cover:getWidth(), cover:getHeight()
    local canvas = Blitbuffer.new(W, H, cover:getType())
    local wide = math.max(W / w, H / h)
    local back = RenderImage:scaleBlitBuffer(cover, 16, math.floor(16 * h / w + 0.5), false)
    for _, part in ipairs{ 0.15, 1 } do -- у два кроки, щоб не було видно клітинок
        back = RenderImage:scaleBlitBuffer(back, math.ceil(w * wide * part), math.ceil(h * wide * part))
    end
    canvas:blitFrom(back, 0, 0, math.floor((back:getWidth() - W) / 2), math.floor((back:getHeight() - H) / 2), W, H)
    back:free()
    local fit = math.min(W / w, H / h)
    local front = RenderImage:scaleBlitBuffer(cover, w * fit, h * fit)
    canvas:blitFrom(front, math.floor((W - front:getWidth()) / 2), math.floor((H - front:getHeight()) / 2), 0, 0, front:getWidth(), front:getHeight())
    front:free()
    return canvas
end

local setup = Screensaver.setup
function Screensaver:setup(event, message)
    setup(self, event, message)
    if event or not self.ui then return end -- вимкнення й перезапуск лишаємо як є
    local slug = self.ui.document and Api.parsePath(self.ui.document.file)
    local book = slug and Store.get(slug)
    local path = book and book.id and Api.hasCover(book) and Api.coverPath(book) or randomCover()
    local ok, image = pcall(function() 
        local cover = path and RenderImage:renderImageFile(path, false)
        return cover and fill(cover)
    end)
    if not ok then logger.warn("WuJi:", image) end
    if not ok or not image then return end
    self.screensaver_type, self.image, self.image_file = "cover", image, nil
    self.show_message, self.overlay_message = false, nil
    self.screensaver_background = "black"
end
