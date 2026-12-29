--[[--
ВуЧи. Екземпляр плагіна живе разом із FileManager (екрани ВуЧи) або ReaderUI (читання).
]]
local Api = require("wuji_api")
local App = require("wuji_app")
local ConfirmBox = require("ui/widget/confirmbox")
local Download = require("wuji_download")
local Event = require("ui/event")
local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local Reader = require("wuji_reader")
local Report = require("wuji_report")
local Store = require("wuji_store")
local Sync = require("wuji_sync")
local Trapper = require("ui/trapper")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local ffiUtil = require("ffi/util")
local logger = require("logger")
require("wuji_sleep")

-- Спільне для екземплярів: екран один, а плагін перестворюється з кожним розділом
local app, next_route, open_at_end, notice
local current         -- екземпляр поточного екрана
local prefetching      -- процес, що готує наступні розділи
local started = false -- чи апка вже показала перший екран

local Wuji = WidgetContainer:extend{ name = "wuji", is_doc_only = false }

function Wuji:init()
    current = self
    if not G_reader_settings:has("keyboard_layouts") then G_reader_settings:saveSetting("keyboard_layouts", { "uk", "en" }) end
    if self.ui.document and Api.parsePath(self.ui.document.file) then Reader.prepare(self.ui) end
end

local function message(text) UIManager:show(InfoMessage:new{ text = text }) end

-- Одна мережева робота за раз; помилка всередині не лишає плагін «зайнятим»
function Wuji:run(work)
    if self.busy then return end
    self.busy = true
    Trapper:wrap(function()
        local ok, err = xpcall(work, debug.traceback)
        Trapper:clear()
        self.busy = false
        if not ok then
            logger.err("WuJi:", err)
            message("Помилка:\n" .. tostring(err):sub(1, 300))
        end
    end)
end

-- Чи ніхто ще нічого не вибрав: відкритий розділ або незаймана головна
local function idle()
    local top = UIManager:getTopmostVisibleWidget()
    if current.ui.document then return top and top.name == "ReaderUI" end
    return app and not app.closed and top == app and #app.stack == 1 and app:current().name == "home"
end

-- На сайті читали далі: переходимо туди самі
local function jumpTo(book, tries)
    local last = Store.lastRead()
    if not last or last.slug ~= book.slug or last.number ~= book.number then return end -- вже відкрили інше
    if not idle() then
        if tries > 0 then UIManager:scheduleIn(3, function() jumpTo(book, tries - 1) end) end
        return
    end
    notice = "Продовжуємо із сайту: розділ " .. book.number
    current:openChapter(book.slug, book.number)
end

-- Запуск, пробудження, поява мережі
local function catchUp(launch, on_fail)
    Download.resume()
    Sync.complaints()
    Sync.run{ pull = true, done = function(ok, jump)
        local account = Store.account()
        if not ok and on_fail and account and not account.expired then on_fail() end
        if jump then
            jumpTo(jump, 5)
        elseif launch and not current.ui.document and idle() then
            -- Останній розділ ще не завантажено, тому запуск показав головну
            local last = Store.lastRead()
            if last and Store.get(last.slug) and NetworkMgr:isConnected() then current:openChapter(last.slug, last.number) return end
            app:refresh()
        elseif app and not app.closed and idle() then
            app:refresh()
        end
    end }
end

-- Після сну Wi-Fi з'являється не одразу, а перший запит може не пройти: пробуємо близько десяти хвилин
local wake = 0 -- новий сон чи пробудження скасовує попередні спроби
local function catchUpSoon()
    wake = wake + 1
    local mine, tries = wake, 0
    local try
    local function again()
        tries = tries + 1
        if mine == wake and tries < 45 then UIManager:scheduleIn(tries < 8 and 4 or 15, try) end
    end
    try = function()
        if mine ~= wake then return end
        if NetworkMgr:isConnected() then catchUp(false, again) else again() end
    end
    UIManager:scheduleIn(4, try)
end

local function start()
    if started then return false end
    started = true
    UIManager:scheduleIn(1, function() catchUp(true) end)
    return true
end

function Wuji:onResume() catchUpSoon() end
function Wuji:onSuspend() wake = wake + 1 end
function Wuji:onFlushSettings() Store.settings:flush() end
function Wuji:onCloseDocument() Store.settings:flush() end
function Wuji:onNetworkConnected() if started then catchUp() end end

-- Викликає FileManager:showFiles (див. build.py), щоб файлів не було видно ні на мить
function Wuji:showHome()
    if app then UIManager:close(app) end
    app = App:new{
        route = next_route or { name = "home" },
        on_read = function(book, number)
            Store.remember(book)
            self:openChapter(book.slug, number)
        end,
        on_resume = function(slug, number) self:openChapter(slug, number) end,
        on_exit = function()
            UIManager:show(ConfirmBox:new{ text = "Вийти з ВуЧи?", ok_text = "Вийти", cancel_text = "Лишитись",
                ok_callback = function() Download.stop() UIManager:quit(0) end })
        end,
    }
    next_route = nil
    self.app = app
    UIManager:show(app, "full")
    start()
end

function Wuji:leaveTo(route)
    next_route = route
    self.ui:onHome()
end

function Wuji:openChapter(slug, number, at_end)
    local has = Api.hasChapter(slug, number)
    -- Текст на сайті змінився: оновлюємо, якщо є мережа
    if has and not (Api.chapterState(slug, number) == "old" and NetworkMgr:isConnected()) then
        self:showChapter(slug, number, at_end)
        return
    end
    NetworkMgr:runWhenOnline(function()
        self:run(function()
            Trapper:info("Завантажую розділ " .. number .. "…")
            local ok, err = Api.fetchChapter(slug, number)
            Trapper:clear()
            if ok or has then
                self:showChapter(slug, number, at_end)
            elseif err then
                message("Не вдалося завантажити розділ:\n" .. err)
            else
                UIManager:show(ConfirmBox:new{ text = "Це був останній розділ.", ok_text = "До книги", cancel_text = "Лишитись",
                    ok_callback = function() self:leaveTo{ name = "book", slug = slug } end })
            end
        end)
    end)
end

function Wuji:showChapter(slug, number, at_end)
    -- Два швидкі дотики не мають відкрити розділ двічі
    if self.opening then return end
    self.opening = true
    UIManager:scheduleIn(2, function() self.opening = false end)
    open_at_end = at_end
    local path = Api.chapterPath(slug, number)
    -- nextTick: відкриття знищує поточний екран, з якого нас викликали
    UIManager:nextTick(function()
        if self.ui.document then
            self.ui:switchDocument(path, true)
        else
            require("apps/reader/readerui"):showReader(path, nil, true)
        end
    end)
end

function Wuji:onReaderReady()
    local slug, number = Api.parsePath(self.ui.document and self.ui.document.file)
    if not slug then return end
    local last = Store.lastRead()
    Store.opened(slug, number, start() and last and last.slug == slug and last.number == number)
    UIManager:scheduleIn(3, function() Sync.run{} Sync.complaints() end)
    if notice then
        UIManager:show(InfoMessage:new{ text = notice, timeout = 3 })
        notice = nil
    elseif not Store.settings:isTrue("report_hint") then
        -- Один раз: інакше про дотик не здогадатися
        Store.settings:makeTrue("report_hint")
        UIManager:show(InfoMessage:new{ text = "Знайдеш помилку в тексті, торкнись номера сторінки внизу.", timeout = 5 })
    end
    Reader.ready(self.ui, {
        book = function() self:leaveTo{ name = "book", slug = slug } end,
        chapters = function() self:leaveTo{ name = "chapters", slug = slug, current = number, reading = true } end,
        report = function(offset) Report.open(self.ui, slug, number, offset) end,
    })
    if open_at_end then
        open_at_end = nil
        self.ui:handleEvent(Event:new("GotoPage", self.ui.document:getPageCount()))
    end

    -- Кінець розділу → наступний, початок → кінець попереднього
    self.ui.status.onEndOfBook = function()
        self:openChapter(slug, number + 1)
        return true
    end
    local rolling = self.ui.rolling
    local turn = rolling.onGotoViewRel
    rolling.onGotoViewRel = function(this, delta)
        Store.touch(slug)
        if delta < 0 and self.ui:getCurrentPage() == 1 then
            if number > 1 then self:openChapter(slug, number - 1, true) end
            return true
        end
        return turn(this, delta)
    end

    -- Читали ще до появи «Читаю»: дізнаємось назву книги
    if not Store.get(slug) and NetworkMgr:isConnected() then
        UIManager:scheduleIn(4, function()
            local book = Api.book(slug)
            if book and not Store.get(slug) then
                Store.remember(book)
                Store.opened(slug, number)
            end
        end)
    end

    -- П'ять наступних розділів і обкладинка наперед, в окремому процесі, щоб не блокувати гортання
    UIManager:scheduleIn(3, function()
        if prefetching and not ffiUtil.isSubProcessDone(prefetching) or not NetworkMgr:isConnected() then return end
        local book = Store.get(slug)
        prefetching = ffiUtil.runInSubProcess(function()
            if book and book.id and not Api.hasCover(book) then Api.fetchCover(book) end
            Api.refresh(slug, number + 1, number + 5)
        end)
        local pid = prefetching
        local function finish()
            if pid ~= prefetching then return end
            if not ffiUtil.isSubProcessDone(pid) then UIManager:scheduleIn(2, finish) return end
            prefetching = nil
            Api.forgetToc(slug) -- зміст міг оновитися
        end
        if pid then UIManager:scheduleIn(2, finish) end
    end)
end

return Wuji
