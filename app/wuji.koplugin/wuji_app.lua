-- Повноекранна оболонка: маршрути, нижня панель, дані з кешу й мережі
local Api = require("wuji_api")
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputDialog = require("ui/widget/inputdialog")
local NetworkMgr = require("ui/network/manager")
local OverlapGroup = require("ui/widget/overlapgroup")
local Pages = require("wuji_pages")
local Panel = require("wuji_panel")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local Download = require("wuji_download")
local InfoMessage = require("ui/widget/infomessage")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local Status = require("wuji_status")
local Store = require("wuji_store")
local Sync = require("wuji_sync")
local TextViewer = require("ui/widget/textviewer")
local UI = require("wuji_ui")
local UIManager = require("ui/uimanager")
local ffiUtil = require("ffi/util")
local logger = require("logger")
local util = require("util")
local u = UI.u

local App = InputContainer:extend{
    name = "wuji_app",
    covers_fullscreen = true,
    route = nil,   -- початковий маршрут
    on_read = nil, -- function(book, number)
    on_resume = nil, -- function(slug, number): назад до читання, звідки відкрили список розділів
    on_exit = nil,
}

function App:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = UI.W, h = UI.H }
    if Device:hasKeys() then self.key_events = { Close = { { Device.input.group.Back } } } end
    self.ges_events = { SwipePage = { GestureRange:new{ ges = "swipe", range = self.dimen } } }
    self.stack = { self.route }
    self.loaded, self.tried_covers, self.drafts = {}, {}, {}
    Download.on_change = function(slug)
        local route = not self.closed and self:current()
        if route and route.name == "book" and route.slug == slug then self:render("ui") end
    end
    self.tick = function()
        if not Device.screen_saver_mode then
            UIManager:setDirty(self, function() return "ui", self.status.dimen end)
        end
        self:scheduleTick()
    end
    self:render()
    self:scheduleTick()
end

-- На початку кожної хвилини перемальовуємо годинник, Wi-Fi і заряд
function App:scheduleTick()
    UIManager:unschedule(self.tick)
    if not self.closed then UIManager:scheduleIn(61 - tonumber(os.date("%S")), self.tick) end
end
function App:onResume() self:scheduleTick() end
function App:onSuspend() UIManager:unschedule(self.tick) end

function App:current() return self.stack[#self.stack] end

function App:go(route, replace)
    if replace then self.stack[#self.stack] = nil end
    table.insert(self.stack, route)
    self:render("full")
end

-- Вкладка нижньої панелі починає шлях наново
function App:tab(name)
    self.stack = {}
    self:go{ name = name, page = 1 }
end

function App:back()
    if #self.stack > 1 then
        table.remove(self.stack)
        self:render("full")
    elseif self:current().reading then
        self.on_resume(self:current().slug, self:current().current)
    elseif self:current().name == "home" then
        self.on_exit()
    else
        self:tab("home")
    end
end

function App:turn(delta)
    local route = self:current()
    local target = (route.page or 1) + delta
    if not route.pages or target < 1 or target > route.pages then return end
    route.page = target
    self:render("ui")
end

function App:nav(active)
    local items = { UI.space(14) }
    local w = math.floor((UI.W - u(28) - 3 * u(8)) / 4)
    for i, item in ipairs{ { "home", "Головна" }, { "catalog", "Каталог" }, { "reading", "Читаю" }, { "profile", "Профіль" } } do
        local on = item[1] == active
        if i > 1 then table.insert(items, UI.space(8)) end
        table.insert(items, UI.tap(UI.frame(UI.column({
            UI.icon(item[1], 24, on), UI.gap(3), UI.text(item[2], "bold", 14, w, on and Blitbuffer.COLOR_WHITE or nil),
        }, "center"), { w = w, h = u(62), radius = 14, black = on }), function() self:tab(item[1]) end))
    end
    local bar = UI.column{ UI.line(UI.W, true), UI.gap(7), UI.row(items) }
    bar.overlap_offset = { 0, UI.H - Pages.NAV_H }
    return bar
end

function App:render(refresh)
    local route = self:current()
    self.queue, self.missing = {}, {}
    local ok, content, tab = xpcall(function() return Pages[route.name](self, route) end, debug.traceback)
    if not ok then
        logger.err("WuJi:", content)
        content, tab = UI.column{ UI.gap(200), UI.box("Не вдалося показати цей екран.", "regular", 18, UI.CW), UI.gap(20),
            UI.button("На головну", UI.CW, u(54), function() self:tab("home") end) }, "none"
    end
    content.overlap_offset = { UI.PAD, Pages.TOP }
    self.status = Status:new{}
    local layers = OverlapGroup:new{ dimen = self.dimen:copy(), content, self.status }
    if tab then table.insert(layers, self:nav(tab)) end
    if self[1] then self[1]:free() end
    self[1] = FrameContainer:new{ width = UI.W, height = UI.H, background = Blitbuffer.COLOR_WHITE, bordersize = 0, padding = 0, margin = 0, layers }
    UIManager:setDirty(self, refresh or "ui")
    if #self.queue > 0 then
        local queue = self.queue
        UIManager:scheduleIn(0.1, function() self:load(route, queue) end)
    end
    self:loadCovers(route)
end

-- Одразу віддає збережене, а свіже довантажує після малювання: fetch(cached) -> значення, помилка, без_змін
function App:data(key, fetch)
    local item = self.loaded[key]
    if not item then
        item = { value = (fetch(true)) }
        self.loaded[key] = item
    end
    if not item.done then
        if NetworkMgr:isConnected() then
            table.insert(self.queue, { item = item, fetch = fetch })
        else
            item.err = "Немає мережі."
        end
    end
    return item.value, item.err
end

function App:load(route, queue)
    if self.closed or route ~= self:current() then return end
    local changed = false
    for _, job in ipairs(queue) do
        if not job.item.done then
            local value, err, same = job.fetch(false)
            job.item.done = true
            if value then
                job.item.value, job.item.err = value, nil
                changed = changed or not same
            else
                job.item.err = "Не вдалося завантажити.\n" .. tostring(err)
                changed = changed or not job.item.value
            end
        end
    end
    if changed then self:render("ui") end
end

function App:retry()
    NetworkMgr:runWhenOnline(function()
        for _, item in pairs(self.loaded) do item.done, item.err = nil, nil end
        self.tried_covers = {}
        self:render("ui")
    end)
end

function App:cover(book, width)
    local has = Api.hasCover(book)
    if not has and book.cover_url and not self.tried_covers[book.id] then table.insert(self.missing, book) end
    return UI.cover(has and Api.coverPath(book) or nil, book.title, width)
end

-- Обкладинки вантажить окремий процес, щоб екран відповідав на дотики
function App:loadCovers(route)
    local missing = self.missing
    if #missing == 0 or not NetworkMgr:isConnected() then return end
    for _, book in ipairs(missing) do self.tried_covers[book.id] = true end
    local pid = ffiUtil.runInSubProcess(function()
        for _, book in ipairs(missing) do Api.fetchCover(book) end
    end)
    if not pid then return end
    local function check()
        if not ffiUtil.isSubProcessDone(pid) then UIManager:scheduleIn(0.5, check) return end
        if not self.closed and route == self:current() then self:render("ui") end
    end
    UIManager:scheduleIn(0.5, check)
end

function App:showPanel()
    UIManager:show(Panel:new{ at = "top", offset = Pages.TOP + u(52) })
end

function App:askSearch()
    local dialog
    dialog = InputDialog:new{
        title = "Пошук ранобе",
        buttons = { {
            { text = "Скасувати", id = "close", callback = function() UIManager:close(dialog) end },
            { text = "Знайти", is_enter_default = true, callback = function()
                local query = dialog:getInputText():match("^%s*(.-)%s*$")
                UIManager:close(dialog)
                if query ~= "" then self:go{ name = "catalog", page = 1, query = query } end
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

local function notice(text, timeout)
    local widget = InfoMessage:new{ text = text, timeout = timeout }
    UIManager:show(widget)
    return widget
end

function App:refresh()
    if not self.closed then self:render("ui") end
end

-- Вхід за кодом: екран із QR, поки людина підтверджує вхід на телефоні
function App:linkDevice()
    NetworkMgr:runWhenOnline(function()
        if self.closed then return end
        local route = { name = "link" }
        self:go(route, self:current().name == "link")
        Sync.deviceStart(function(device, err)
            if self.closed or route ~= self:current() then return end
            route.device, route.err = device, not device and err or nil
            self:render("full")
            if device then
                route.deadline = os.time() + device.ttl
                self:waitLink(route)
            end
        end)
    end)
end

function App:waitLink(route)
    UIManager:scheduleIn(route.device.interval, function()
        if self.closed or route ~= self:current() then return end
        local function fail(text)
            route.device, route.err = nil, text
            self:render("full")
        end
        if os.time() >= route.deadline then fail("Код більше не діє.") return end
        if not NetworkMgr:isConnected() then self:waitLink(route) return end
        Sync.deviceCheck(route.device.secret, function(account, status)
            if self.closed then return end
            -- Токен видається один раз, тож приймаємо його, навіть якщо з екрана вже пішли
            if account then
                if route == self:current() then self:tab("profile") end
                self:entered(account)
                return
            end
            if route ~= self:current() then return end
            if status == "denied" then fail("Вхід відхилено на сайті.")
            elseif status == "expired" then fail("Код більше не діє.")
            else self:waitLink(route) end
        end)
    end)
end

-- email, password: повернулись після помилки, набране лишається
function App:askLogin(email, password)
    -- Пошту й пароль набирають латиницею; потім повертаємо звичну розкладку
    local layout = G_reader_settings:readSetting("keyboard_layout")
    G_reader_settings:saveSetting("keyboard_layout", "en")
    local account = Store.account()
    local dialog
    local function close()
        UIManager:close(dialog)
        if layout then G_reader_settings:saveSetting("keyboard_layout", layout) else G_reader_settings:delSetting("keyboard_layout") end
    end
    dialog = MultiInputDialog:new{
        title = "Вхід у ВуЧи",
        focused_field_idx = email and 2 or 1,
        fields = {
            { description = "Пошта", text = email or account and account.email or "", hint = "name@example.com" },
            { description = "Пароль", text = password or "", text_type = "password" },
        },
        buttons = { {
            { text = "Скасувати", id = "close", callback = close },
            { text = "Увійти", callback = function()
                local fields = dialog:getFields()
                local email, password = fields[1]:match("^%s*(.-)%s*$"), fields[2]
                if email == "" or password == "" then return end
                close()
                NetworkMgr:runWhenOnline(function() self:login(email, password) end)
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function App:login(email, password)
    local wait = notice("Входжу…")
    Sync.login(email, password, function(account, err)
        UIManager:close(wait)
        if not account then
            UIManager:show(InfoMessage:new{ text = err, dismiss_callback = function()
                if not self.closed then self:askLogin(email, password) end
            end })
            return
        end
        self:entered(account)
    end)
end

function App:entered(account)
    local function enter()
        local loading = notice("Завантажую прогрес…")
        Sync.enter(account, function(synced)
            UIManager:close(loading)
            if not synced then notice("Вхід виконано, але прогрес поки не завантажився.") end
            self:refresh()
        end)
    end
    local waiting = Store.pending()
    if Store.account() or #waiting == 0 then enter() return end
    -- Прочитане до входу без дозволу в акаунт не йде
    local lines = {}
    for i = 1, math.min(#waiting, 6) do lines[i] = "• " .. Store.get(waiting[i].slug).title .. ": розділ " .. waiting[i].number end
    if #waiting > 6 then lines[7] = "• та ще " .. #waiting - 6 end
    UIManager:show(ConfirmBox:new{
        text = "На цьому Kindle вже є прогрес:\n\n" .. table.concat(lines, "\n") .. "\n\nДодати його в акаунт чи стерти?",
        dismissable = false,
        ok_text = "Додати", ok_callback = enter,
        cancel_text = "Стерти", cancel_callback = function() Store.forgetAll() enter() end,
    })
end

function App:askForget(book)
    local account = Store.account()
    UIManager:show(ConfirmBox:new{
        text = "Видалити прогрес для «" .. book.title .. "»" .. (account and " на Kindle і на сайті" or "") .. "?\n\nЦю дію не можна скасувати.",
        ok_text = "Видалити", cancel_text = "Лишити",
        ok_callback = function()
            if account and account.expired then self:tab("profile") return end
            local function forget()
                Sync.forget(book, function(ok)
                    if not ok then notice("Не вдалося видалити прогрес.") end
                    self:refresh()
                end)
            end
            if account then NetworkMgr:runWhenOnline(forget) else forget() end
        end,
    })
end

function App:askForgetAll()
    UIManager:show(ConfirmBox:new{
        text = "Стерти весь прогрес на цьому Kindle?\n\nСписок «Читаю» стане порожнім. Завантажені розділи лишаться.",
        ok_text = "Стерти", cancel_text = "Лишити",
        ok_callback = function() Store.forgetAll() self:refresh() end,
    })
end

function App:askDownload(book, from)
    local job = Download.task()
    if job then
        local here = job.slug == book.slug
        UIManager:show(ConfirmBox:new{
            text = here and "Спинити завантаження?\n\nУже завантажені розділи лишаться." or "Зараз завантажується «" .. job.title .. "».\n\nСпинити його?",
            ok_text = "Спинити", cancel_text = "Хай іде",
            ok_callback = function() Download.stop(true) self:refresh() end,
        })
        return
    end
    local dialog
    local rows = {}
    local function row(text, callback)
        table.insert(rows, { { text = text, callback = function() UIManager:close(dialog) callback() end } })
    end
    local function range(to, label)
        row(label .. ": " .. from .. "–" .. to, function()
            NetworkMgr:runWhenOnline(function() Download.start(book, from, to) self:refresh() end)
        end)
    end
    local left = book.chapters - from + 1
    if left > 20 then range(from + 19, "20 розділів") end
    if left > 100 then range(from + 99, "100 розділів") end
    if left > 0 then range(book.chapters, "До кінця книги") end
    local count = Api.countChapters(book.slug)
    if count > 0 then
        row("Видалити завантажені (" .. count .. ")", function()
            UIManager:show(ConfirmBox:new{ text = "Видалити з Kindle завантажені розділи цієї книги?\n\nПрогрес лишиться.", ok_text = "Видалити", cancel_text = "Лишити",
                ok_callback = function() Api.removeChapters(book.slug) self:refresh() end })
        end)
    end
    if #rows == 0 then return end
    dialog = ButtonDialog:new{ title = "Читати без мережі", title_align = "center", buttons = rows }
    UIManager:show(dialog)
end

function App:askLogout()
    local waiting = #Store.pending()
    UIManager:show(ConfirmBox:new{
        text = "Вийти з акаунта?" .. (waiting > 0 and "\n\nПрогрес, який ще не відправлено на сайт (" .. waiting .. "), туди вже не потрапить." or ""),
        ok_text = "Вийти", cancel_text = "Лишитись",
        ok_callback = function() Store.logout() self:refresh() end,
    })
end

function App:syncNow()
    NetworkMgr:runWhenOnline(function()
        local wait = notice("Синхронізую…")
        Sync.run{ pull = true, done = function(ok)
            UIManager:close(wait)
            local account = Store.account()
            if not ok and account and not account.expired then notice("Сайт не відповів. Спробуй трохи згодом.") end
            self:refresh()
        end }
    end)
end

function App:toggleBookmark(book, on)
    if self.marking then return end
    local account = Store.account()
    if account and account.expired then self:tab("profile") return end
    NetworkMgr:runWhenOnline(function()
        self.marking = true
        Sync.bookmark(book, on, function(ok)
            self.marking = false
            if not ok then notice("Не вдалося змінити закладку.") end
            self:refresh()
        end)
    end)
end

local REVIEW_MAX = 1024 -- обмеження сайту
function App:askReviewText(text, done)
    local dialog
    dialog = InputDialog:new{
        title = "Відгук", input = text, input_hint = "Що сподобалось, а що ні?", allow_newline = true, text_height = u(200),
        buttons = { {
            { text = "Скасувати", id = "close", callback = function() UIManager:close(dialog) end },
            { text = "Готово", callback = function()
                local value = dialog:getInputText():match("^%s*(.-)%s*$")
                local length = #util.splitToChars(value)
                if length > REVIEW_MAX then notice("Задовгий відгук: " .. length .. " символів, а можна до " .. REVIEW_MAX .. ".") return end
                UIManager:close(dialog)
                done(value)
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function App:publishReview(book, draft)
    if self.publishing then return end
    if draft.rating < 1 then notice("Постав оцінку: торкнись зірок.", 3) return end
    if draft.content == "" then notice("Напиши хоч кілька слів, без тексту сайт відгук не прийме.", 3) return end
    local route = self:current()
    NetworkMgr:runWhenOnline(function()
        self.publishing = true
        local wait = notice("Публікую…")
        Sync.review(book, draft.rating, draft.content, function(ok)
            self.publishing = false
            UIManager:close(wait)
            if not ok then notice("Не вдалося опублікувати. Текст лишився, спробуй ще раз.") return end
            self.drafts[book.slug] = nil
            for key, item in pairs(self.loaded) do
                if key:find(book.id, 1, true) or key == "book|" .. book.slug then item.done = nil end
            end
            notice("Дякуємо за відгук!", 3)
            if not self.closed and route == self:current() then self:back() end
        end)
    end)
end

function App:showText(title, text)
    UIManager:show(TextViewer:new{ title = title, text = text })
end

function App:onSwipePage(_, ges)
    if ges.direction == "west" then self:turn(1) elseif ges.direction == "east" then self:turn(-1) end
    return true
end

-- Закриваємось разом із FileManager, а не раніше за нього
function App:onShowingReader() UIManager:close(self) end

function App:onClose()
    self:back()
    return true
end

function App:onCloseWidget()
    self.closed = true
    UIManager:unschedule(self.tick)
    if self[1] then self[1]:free() end
end

return App
