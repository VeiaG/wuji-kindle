-- Сценарії всередині справжнього KOReader; запускає tests/run_ko.sh
local UIManager = require("ui/uimanager")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Screen = require("device").screen
local time = require("ui/time")
local OUT, PHASE = os.getenv("WUJI_OUT"), os.getenv("WUJI_PHASE")
local W, H = Screen:getWidth(), Screen:getHeight()

local function log(...)
    local f = io.open(OUT .. "/log.txt", "a")
    f:write(PHASE .. ": " .. table.concat({ ... }, " ") .. "\n")
    f:close()
end
local function check(name, ok, info) log(ok and "OK  " or "FAIL", name, tostring(info or "")) end
local function shot(name) UIManager:forceRePaint() Screen:shot(OUT .. "/" .. PHASE .. "-" .. name .. ".png") end
local function reader() return require("apps/reader/readerui").instance end
local function fm() return require("apps/filemanager/filemanager").instance end
local function top() local w = UIManager:getTopmostVisibleWidget() return w and (w.name or w.text or w.title) end
local function doc() local r = reader() return r and r.document.file:match("[^/]+/[^/]+$") or "немає" end
local function page() return reader():getCurrentPage() end
local function tap(x, y)
    UIManager:sendEvent(Event:new("Gesture", { ges = "tap", pos = Geom:new{ x = x, y = y, w = 0, h = 0 }, time = time.now() }))
end
-- Дотик по кнопці віконця «Aa» за назвою
local function press(name)
    UIManager:forceRePaint()
    local d = UIManager:getTopmostVisibleWidget().controls[name].dimen
    tap(d.x + d.w / 2, d.y + d.h / 2)
end
local function finishChapter()
    for _ = 1, reader().document:getPageCount() + 1 do reader():handleEvent(Event:new("GotoViewRel", 1)) end
end

-- Жоден кадр не має показати файловий менеджер
local FileManager = require("apps/filemanager/filemanager")
local paint = FileManager.paintTo
FileManager.paintTo = function(self, ...) log("FAIL", "намальовано файли") return paint(self, ...) end

local function app() return fm() and fm().wuji.app end
local function route() return app() and app():current().name end
local BAR = H - 20
local first_size
local function sleepShot(name)
    local S = require("ui/screensaver")
    S:setup() S:show()
    check("сон: обкладинка", S.screensaver_type == "cover" and S.image ~= nil)
    shot(name)
    S:close()
    check("після сну екран повернувся", top() == "ReaderUI" or top() == "wuji_app", top())
end
local function confirm(ok)
    local box = UIManager:getTopmostVisibleWidget()
    UIManager:close(box)
    if ok then box.ok_callback() else box.cancel_callback() end
end

local phases = {
    first = {
        { 12, function() check("головна", top() == "wuji_app" and route() == "home", top()) shot("01-home-empty") tap(W * 0.38, H - 40) end },
        { 12, function() check("дотик по панелі: каталог", route() == "catalog", route()) shot("02-catalog") app():turn(1) end },
        { 10, function() check("друга сторінка", app():current().page == 2) shot("03-catalog2") app():go{ name = "catalog", page = 1, query = "небеса" } end },
        { 8, function() shot("04-search") tap(W * 0.15, H * 0.25) end },
        { 8, function() check("дотик по картці: книга", route() == "book", route()) shot("05-book-found")
            app():go{ name = "book", slug = "ya-zapechatayu-nebesa" } end },
        { 8, function() shot("06-book") app():go{ name = "chapters", slug = "ya-zapechatayu-nebesa", volume = 2 } end },
        { 8, function() shot("07-chapters") check("розділи тому", app():current().pages == math.ceil(109 / 14) or app():current().pages > 5, app():current().pages)
            app():back() app():back() check("назад", route() == "book", route()) app():back() check("назад до пошуку", route() == "catalog", route())
            app():go{ name = "book", slug = "ya-zapechatayu-nebesa" } end },
        { 4, function() app().on_read(app().loaded["book|ya-zapechatayu-nebesa"].value, 1) end },
        { 12, function() check("розділ 1", doc():match("/00001.html$"), doc()) shot("08-reader") sleepShot("08-sleep") tap(W * 0.5, H * 0.02) end },
        { 3, function() check("меню KOReader не відкривається", top() == "ReaderUI", top()) check("дотик угорі гортає", page() == 2, page()) tap(W * 0.5, BAR) end },
        { 3, function() check("рядок унизу не гортає", page() == 2, page()) first_size = reader().document:getPageCount() tap(W - 30, BAR) end },
        { 3, function() check("Aa", top() == "wuji_panel", top()) shot("09-settings")
            press("size+") end },
        { 3, function() check("більший шрифт", require("wuji_store").reader().size == 23, require("wuji_store").reader().size) shot("10-bigger") tap(W * 0.2, H * 0.2) end },
        { 3, function() check("дотик повз закриває", top() == "ReaderUI", top()) finishChapter() end },
        { 12, function() check("розділ 2 після кінця", doc():match("/00002.html$"), doc())
            check("той самий розмір", reader().document.configurable.font_size == 23, reader().document.configurable.font_size) shot("11-next") tap(W * 0.05, H * 0.5) end },
        { 12, function() check("назад з початку: кінець розділу 1", doc():match("/00001.html$") and page() == reader().document:getPageCount(), doc() .. " " .. page()) tap(W * 0.13, BAR) end },
        { 8, function() check("список розділів", route() == "chapters" and not reader(), route()) shot("12-current") app():back() end },
        { 4, function() check("назад до читання", doc():match("/00001.html$"), doc()) reader():onHome() end },
        { 5, function() check("звідти на головну", route() == "home", route()) shot("13-home") app():tab("reading") end },
        { 5, function() shot("14-reading") check("у «Читаю» одна книга", #require("wuji_store").list() == 1) app():tab("profile") end },
        { 3, function() shot("15-profile") tap(W - 170, 70) end },
        { 3, function() check("світло з будь-якого екрана", top() == "wuji_panel", top()) shot("16-light")
            press("theme:true") end },
        { 3, function() check("темна тема", Screen.night_mode == true and G_reader_settings:isTrue("night_mode")) shot("17-dark-panel") tap(20, H / 2)
            local power = require("device"):getPowerDevice() power:setIntensity(5) check("світло змінюється", power:frontlightIntensity() == 5) end },
        { 2, function() app():tab("home") end },
        { 5, function() shot("18-dark-home") sleepShot("18-dark-sleep") app().on_read(require("wuji_store").last(), 2) end },
        { 8, function() reader():handleEvent(Event:new("GotoViewRel", 1)) end },
        { 2, function() check("тема лишилась у читанні", Screen.night_mode == true) shot("19-dark-reader") tap(W - 30, BAR) end },
        { 3, function() shot("20-dark-aa") tap(W * 0.2, H * 0.1) end },
        { 2, function() check("сторінка 2", page() == 2, page()) reader():onClose() UIManager:quit(0) end },
    },
    resume = {
        { 6, function() check("одразу останній розділ", doc():match("/00002.html$"), doc()) check("та сама сторінка", page() == 2, page()) check("тема після перезапуску", Screen.night_mode == true)
            check("нічого поверх", top() == "ReaderUI", top()) tap(30, BAR) end },
        { 8, function() check("стрілка веде до книги", route() == "book", route()) shot("book") app():tab("home") app():onClose() end },
        { 3, function() shot("exit") check("питає про вихід", top() == "Вийти з ВуЧи?", top()) UIManager:quit(0) end },
    },
    missing = {
        { 0.6, function() check("файл зник: спершу головна", top() == "wuji_app" and not reader(), top()) end },
        { 14, function() check("і сама відкриває останній розділ", doc():match("/00002.html$"), doc()) UIManager:quit(0) end },
    },
    offline = {
        { 5, function() check("без мережі: одразу завантажений розділ", doc():match("/00002.html$"), doc()) reader():onHome() end },
        { 4, function() app():tab("home") end },
        { 3, function() check("без мережі: збережена головна", route() == "home" and app().loaded.fresh.value ~= nil) shot("home") app():go{ name = "catalog", page = 5 } end },
        { 4, function() shot("catalog") check("без мережі: пояснення", route() == "catalog") app():go{ name = "book", slug = "ya-zapechatayu-nebesa" } end },
        { 4, function() shot("book") UIManager:quit(0) end },
    },
}

local function store() return require("wuji_store") end
local function online(on)
    local N = require("ui/network/manager")
    N.isConnected = function() return on end
    N.isOnline = N.isConnected
end
local EMAIL, PASSWORD = os.getenv("WUJI_EMAIL"), os.getenv("WUJI_PASSWORD")
local login_dialog
phases.login = {
    { 6, function() check("головна без входу", route() == "home", route()) app():go{ name = "book", slug = "knyha-a" } end },
    { 4, function() app().on_read(app().loaded["book|knyha-a"].value, 2) end },
    { 8, function() check("розділ 2 без входу", doc() == "knyha-a/00002.html", doc()) check("у черзі", store().get("knyha-a").pending == 2) reader():onHome() end },
    { 5, function() app():tab("profile") end },
    { 3, function() shot("1-profile") G_reader_settings:makeTrue("virtual_keyboard_enabled") app():askLogin()
        for _, w in ipairs(UIManager._window_stack) do if w.widget.input_fields then login_dialog = w.widget end end end },
    { 3, function() shot("2-dialog") check("латиниця для пошти", G_reader_settings:readSetting("keyboard_layout") == "en")
        local d = login_dialog d.input_fields[1]:setText(EMAIL) d.input_fields[2]:setText("хибний") UIManager:forceRePaint() d.buttons[1][2].callback()
        check("розкладку повернуто", G_reader_settings:readSetting("keyboard_layout") ~= "en") end },
    { 6, function() shot("3-wrong") check("хибний пароль: пояснення", store().account() == nil and top() ~= "wuji_app", top()) UIManager:close(UIManager:getTopmostVisibleWidget()) app():login(EMAIL, PASSWORD) end },
    { 6, function() shot("3-ask") check("питає про старий прогрес", store().account() == nil and top():find("Книга А: розділ 2") ~= nil, top()) confirm(true) end },
    { 10, function() local a = store().account() check("вхід", a and a.pulled, a and a.name) shot("4-in")
        check("пароля у файлі немає", not io.open(store().settings.file):read("*a"):find(PASSWORD, 1, true))
        check("із сайту взято більший номер", store().get("knyha-a").number == tonumber(os.getenv("WUJI_SITE")), store().get("knyha-a").number)
        check("черга порожня", #store().pending() == 0) app():go{ name = "book", slug = "knyha-b" } end },
    { 4, function() shot("5-book") app():toggleBookmark(app().loaded["book|knyha-b"].value, true) end },
    { 5, function() check("закладку додано", store().isBookmarked("knyha-b") ~= nil) shot("6-marked") app():tab("reading") end },
    { 3, function() shot("7-reading") app():go({ name = "reading", page = 1, tab = "bookmarks" }, true) end },
    { 3, function() shot("8-bookmarks") UIManager:quit(0) end },
}
phases.launch = {
    { 14, function() check("запуск сам відкрив розділ із сайту", doc() == ("knyha-a/%05d.html"):format(os.getenv("WUJI_SITE")), doc()) finishChapter() end },
    { 10, function() check("наступний розділ", doc() == ("knyha-a/%05d.html"):format(os.getenv("WUJI_SITE") + 1), doc()) check("відправлено", #store().pending() == 0)
        require("wuji_reader") reader().wuji:openChapter("knyha-a", 5) end },
    { 10, function() check("перечитування старого", doc() == "knyha-a/00005.html", doc()) check("старий номер не в черзі", #store().pending() == 0) reader():onClose() UIManager:quit(0) end },
}
phases.jump = {
    { 0.7, function() check("спершу своє", doc() == "knyha-a/00005.html", doc()) end },
    { 10, function() check("перейшла на книгу із сайту", doc() == "knyha-b/00007.html", doc()) shot("1-jumped")
        os.execute('WUJI_BETWEEN=1 python3 -I "$WUJI_TESTS/site_steps.py" read20') UIManager:broadcastEvent(Event:new("Resume")) end },
    { 16, function() check("після сну теж", doc() == "knyha-a/00020.html", doc()) end },
    { 6, function() online(false) finishChapter() end },
    { 8, function() check("офлайн: наступний розділ", doc() == "knyha-a/00021.html", doc()) check("чекає на мережу", store().get("knyha-a").pending == 21) reader():onClose() UIManager:quit(0) end },
}
local was
local D = function() return require("wuji_download") end
local API = function() return require("wuji_api") end
phases.dark = {
    { 9, function() UIManager:broadcastEvent(Event:new("SetNightMode", true)) sleepShot("sleep") UIManager:quit(0) end },
}
-- Лише останні зміни, на справжньому сайті (без входу)
phases.quick = {
    { 9, function() app():go{ name = "book", slug = "ya-zapechatayu-nebesa" } end },
    { 5, function() app().on_read(app().loaded["book|ya-zapechatayu-nebesa"].value, 1) end },
    { 7, function() reader():handleEvent(Event:new("GotoViewRel", 2)) sleepShot("sleep") tap(W - 30, BAR) end },
    { 1, function() was = page() tap(W * 0.13, BAR) end },
    { 4, function() check("список розділів", route() == "chapters") app():back() end },
    { 4, function() check("назад до читання, та сама сторінка", reader() ~= nil and page() == was, doc()) reader():onHome() end },
    { 3, function() API().toc("ya-zapechatayu-nebesa", true) local path = API().chapterPath("ya-zapechatayu-nebesa", 3)
        local f = io.open(path) local body = f:read("*a") f:close() f = io.open(path, "w") f:write((body:gsub("(wuji %w+) %S+", "%1 2020-01-01T00:00:00.000Z"))) f:close()
        app().on_read(store().get("ya-zapechatayu-nebesa"), 1) end },
    { 9, function() local f = io.open(API().chapterPath("ya-zapechatayu-nebesa", 3)) check("змінений наступний розділ перекачано", not f:read("*a"):find("2020-01-01", 1, true)) f:close() reader():onHome() end },
    { 3, function() app():tab("profile") app():askLogin("a@b.test", "помилка") end },
    { 1, function() shot("login") UIManager:quit(0) end },
}
-- Віконце «Aa»: старі налаштування переходять, усе змінюється й лишається в наступному розділі
phases.panel = {
    { 6, function() store().settings:saveSetting("reader", { size = 22, margin = 2, serif = false }) app():go{ name = "book", slug = "ya-zapechatayu-nebesa" } end },
    { 5, function() app().on_read(app().loaded["book|ya-zapechatayu-nebesa"].value, 1) end },
    { 7, function() check("старе «без засічок» лишилось", store().reader().font == "sans" and reader().font.font_face == "Noto Sans", reader().font.font_face) tap(W - 30, BAR) end },
    { 1, function() shot("1-text") press("font:mono") end },
    { 1, function() check("моно", reader().font.font_face == "Droid Sans Mono", reader().font.font_face) press("align:left") for _ = 1, 3 do press("line+") end end },
    { 1, function() check("інтервал", reader().document.configurable.line_spacing == 130, reader().document.configurable.line_spacing) shot("2-mono") press("font:serif") press("align:justify")
        for _ = 1, 9 do press("line-") end press("weight+") press("weight+") for _ = 1, 9 do press("margin+") end end },
    { 1, function() local conf = reader().document.configurable check("межі", conf.line_spacing == 80 and conf.h_page_margins[1] == 130 and conf.font_base_weight == 1, conf.line_spacing .. " " .. conf.h_page_margins[1] .. " " .. conf.font_base_weight)
        shot("3-limits") for _ = 1, 9 do press("margin-") end for _ = 1, 4 do press("line+") end press("align:left") press("tab:light") end },
    { 1, function() shot("4-light") local power = require("device"):getPowerDevice() local before = power:frontlightIntensity() press("light+")
        check("плюс світла", power:frontlightIntensity() == before + 1, power:frontlightIntensity()) press("theme:true") end },
    { 2, function() check("темна", Screen.night_mode == true) press("tab:text") end },
    { 1, function() shot("5-dark") press("tab:light") press("theme:false") tap(W * 0.5, 100) end },
    { 1, function() check("дотик повз закриває", top() == "ReaderUI", top()) finishChapter() end },
    { 8, function() local conf = reader().document.configurable check("у наступному розділі те саме", doc():match("/00002.html$") and conf.line_spacing == 120 and conf.font_base_weight == 1 and reader().font.font_face == "Noto Serif", doc() .. " " .. conf.line_spacing)
        shot("6-next") reader():onHome() end },
    { 3, function() app():showPanel() end },
    { 1, function() shot("7-home") check("поза читанням без тексту", UIManager:getTopmostVisibleWidget().controls["size+"] == nil) UIManager:quit(0) end },
}
-- Годинник, стан угорі, дата читання й синхронізація після сну. Сайт для входу підмінено
phases.status = {
    { 6, function() shot("1-home") check("стан на головній", app().status ~= nil and app().status.dimen.x ~= nil) online(false) app().tick() end },
    { 1, function() shot("2-offline") check("без мережі", require("wuji_status").read().wifi == false) online(true) app():go{ name = "book", slug = "ya-zapechatayu-nebesa" } end },
    { 5, function() shot("3-book") app().on_read(app().loaded["book|ya-zapechatayu-nebesa"].value, 1) end },
    { 8, function() shot("4-clock") local book = store().get("ya-zapechatayu-nebesa") book.opened = 1000 reader():handleEvent(Event:new("GotoViewRel", 1))
        check("гортання оновлює дату читання", book.opened > 1000, book.opened) tap(W - 30, BAR) end },
    { 1, function() shot("5-aa") press("clock:false") end },
    { 1, function() check("годинник вимкнено", store().reader().clock == false) tap(W * 0.5, 100) end },
    { 1, function() shot("6-no-clock")
        local A = API()
        A.session = function() return "ok", os.time() end
        A.pushProgress = function() return { updated = "2026-12-29T00:00:00.000Z" } end
        A.progress = function() return {} end
        A.bookmarks = A.progress
        store().setAccount{ id = "x", token = "x", name = "x", email = "x", pulled = 1000 }
        store().get("ya-zapechatayu-nebesa").pending = 1
        require("wuji_sync").run{} end },
    { 4, function() local a = store().account() check("відправлення оновлює час синхронізації", a.synced ~= nil and a.pulled == 1000, a.synced)
        a.synced = nil store().get("ya-zapechatayu-nebesa").pending = 1 online(false) UIManager:broadcastEvent(Event:new("Resume")) end },
    { 34, function() check("ще чекає", store().account().synced == nil) online(true) end },
    { 20, function() check("пізній Wi-Fi після сну: відправлено", store().account().synced ~= nil and #store().pending() == 0) store().logout() UIManager:quit(0) end },
}
-- Лише глянути, чи все вміщається під рядком стану
phases.look = {
    { 7, function() local S = require("wuji_status") local read = S.read
        local function fake(battery, charging, wifi) S.read = function() local now = read() now.battery, now.charging, now.wifi = battery, charging, wifi return now end app():refresh() end
        fake(100, true, false) shot("charging") fake(84, false, true) shot("home") app().tick() app():go{ name = "catalog", page = 1 } end },
    { 6, function() shot("catalog") app():go{ name = "book", slug = "ya-zapechatayu-nebesa" } end },
    { 4, function() shot("book") app():go{ name = "chapters", slug = "ya-zapechatayu-nebesa", volume = 2 } end },
    { 4, function() shot("chapters") store().remember(app().loaded["book|ya-zapechatayu-nebesa"].value) store().opened("ya-zapechatayu-nebesa", 5) app():tab("home") end },
    { 3, function() shot("home-last") app():tab("reading") end },
    { 1, function() shot("reading") app():showPanel() end },
    { 1, function() shot("panel") UIManager:quit(0) end },
}
-- Скарга на сторінку й відгуки. Нічого не публікує: запис на сайт підмінено
phases.talk = {
    { 6, function() local A = API()
        local function note(name) return function(...) local f = io.open(OUT .. "/" .. name .. ".json", "w") f:write(require("rapidjson").encode({ ... })) f:close() return true, true end end
        A.complain, A.saveReview = note("complaint"), note("review")
        A.session = function() return "net" end
        store().setAccount{ id = "aaaaaaaaaaaaaaaaaaaaaaaa", token = "x", name = "x", email = "x", pulled = 1000 }
        app():go{ name = "book", slug = "ya-zapechatayu-nebesa" } end },
    { 5, function() shot("1-book") app():go{ name = "reviews", slug = "ya-zapechatayu-nebesa", page = 1 } end },
    { 5, function() shot("2-reviews") check("відгуки", route() == "reviews") app():go{ name = "review", slug = "ya-zapechatayu-nebesa" } end },
    { 3, function() shot("3-empty") app():publishReview(app().loaded["book|ya-zapechatayu-nebesa"].value, { rating = 0, content = "" }) check("без оцінки не публікує", top() ~= "wuji_app", top()) UIManager:close(UIManager:getTopmostVisibleWidget())
        G_reader_settings:makeTrue("virtual_keyboard_enabled") app():askReviewText("Гарна книга", function(text) app().drafts["ya-zapechatayu-nebesa"] = { rating = 4, content = text } app():refresh() end) end },
    { 2, function() shot("4-keyboard") for _, w in ipairs(UIManager._window_stack) do if w.widget.getInputText then login_dialog = w.widget end end login_dialog.buttons[1][2].callback() end },
    { 2, function() shot("5-filled") app():publishReview(app().loaded["book|ya-zapechatayu-nebesa"].value, app().drafts["ya-zapechatayu-nebesa"]) end },
    { 4, function() local f = io.open(OUT .. "/review.json") local sent = f and f:read("*a") or "" check("відгук відправлено", sent:find("Гарна книга", 1, true) and sent:find(",4,", 1, true), sent) check("назад до відгуків", route() == "reviews", route())
        app().on_read(app().loaded["book|ya-zapechatayu-nebesa"].value, 1) end },
    { 3, function() shot("6-hint") end },
    { 5, function() end },
    { 6, function() reader():handleEvent(Event:new("GotoViewRel", 1)) tap(W * 0.5, BAR) end },
    { 1, function() check("віконце скарги", top() == "wuji_report", top()) press("reason:1") end },
    { 1, function() shot("7-report") press("send") end },
    { 3, function() shot("8-sent") local f = io.open(OUT .. "/complaint.json") local sent = f and f:read("*a") or "" check("скаргу відправлено", sent:find(" … ", 1, true) and sent:find("Не українською", 1, true), sent) check("черга порожня", #store().complaints() == 0) end },
    { 2, function() online(false) tap(W * 0.5, BAR) end },
    { 1, function() press("send") end },
    { 1, function() shot("9-queued") check("без мережі чекає", #store().complaints() == 1 and store().complaints()[1].reason == nil) online(true) UIManager:broadcastEvent(Event:new("NetworkConnected")) end },
    { 4, function() check("з мережею пішла", #store().complaints() == 0) store().logout() UIManager:quit(0) end },
}
-- Вхід за кодом, сервер tests/fake_device.py
phases.code = {
    { 5, function() app():tab("profile") app():linkDevice() end },
    { 3, function() check("код недоступний: пояснення", route() == "link" and app():current().err ~= nil, app():current().err) shot("1-error") app():linkDevice() end },
    { 3, function() check("код на екрані", app():current().device and app():current().device.code == "0042-0002") check("один екран входу", #app().stack == 2, #app().stack) shot("2-code") end },
    { 11, function() check("відхилено", app():current().err == "Вхід відхилено на сайті.", app():current().err) check("не ввійшла", store().account() == nil) app():linkDevice() end },
    { 5, function() Screen:toggleNightMode() app():render("full") shot("3-dark") Screen:toggleNightMode() end },
    { 12, function() check("увійшла сама", store().account() ~= nil and store().account().token == "token-3") check("профіль", route() == "profile", route()) shot("4-in") UIManager:quit(0) end },
}
phases.wipe = {
    { 6, function() app():go{ name = "book", slug = "knyha-b" } end },
    { 4, function() app().on_read(app().loaded["book|knyha-b"].value, 29) end },
    { 8, function() check("тестове читання", doc() == "knyha-b/00029.html" and store().get("knyha-b").pending == 29) reader():onHome() end },
    { 4, function() app():tab("profile") shot("1-profile") app():login(EMAIL, PASSWORD) end },
    { 8, function() confirm(false) end },
    { 10, function() check("вхід без тестового прогресу", store().account() ~= nil and store().get("knyha-b") == nil and #store().pending() == 0) check("прогрес із сайту є", store().get("knyha-a") ~= nil) app():tab("reading") end },
    { 3, function() shot("2-reading") app():askForget(store().get("knyha-a")) end },
    { 2, function() shot("3-forget") confirm(true) end },
    { 6, function() check("прогрес книги видалено", store().get("knyha-a") == nil and store().lastRead() == nil) UIManager:quit(0) end },
}
phases.download = {
    { 6, function() app():go{ name = "book", slug = "knyha-b" } end },
    { 4, function() app():askDownload(app().loaded["book|knyha-b"].value, 1) end },
    { 2, function() shot("1-choice") UIManager:close(UIManager:getTopmostVisibleWidget()) D().start(app().loaded["book|knyha-b"].value, 1, 30) D().stop() end },
    { 2, function() local done = D().status("knyha-b") check("перервано, завдання лишилось", done ~= nil and API().countChapters("knyha-b") < 30, done) app():refresh() shot("2-waiting") D().resume() end },
    { 14, function() check("усі 30 завантажено", API().countChapters("knyha-b") == 30, API().countChapters("knyha-b")) check("завдання закрито", D().task() == nil) shot("3-done")
        check("цілі", API().chapterState("knyha-b", 30) == "ok", API().chapterState("knyha-b", 30))
        os.execute('python3 -I "$WUJI_TESTS/site_steps.py" edit') API().toc("knyha-b") check("зміну на сайті видно", API().chapterState("knyha-b", 9) == "old", API().chapterState("knyha-b", 9))
        app().on_read(app().loaded["book|knyha-b"].value, 9) end },
    { 8, function() local f = io.open(API().chapterPath("knyha-b", 9)) check("оновлено перед читанням", f:read("*a"):find("Виправлена назва", 1, true) ~= nil) f:close() reader():onHome() end },
    { 4, function() online(false) app().on_read(store().get("knyha-b"), 25) end },
    { 6, function() check("без мережі відкрив 25", doc() == "knyha-b/00025.html", doc())
        os.rename(API().chapterPath("knyha-b", 3), API().chapterPath("knyha-b", 4)) check("чужий файл під цим номером не відкриється", not API().hasChapter("knyha-b", 4)) reader():onHome() end },
    { 4, function() API().removeChapters("knyha-b") check("видалено", API().countChapters("knyha-b") == 0) check("прогрес лишився", store().get("knyha-b").number == 25) UIManager:quit(0) end },
}
phases.back = {
    { 10, function() check("лишилась на своєму", doc() == "knyha-a/00021.html", doc()) check("черга відправлена", #store().pending() == 0)
        local a = store().account() a.token = "зіпсований" store().setAccount(a) reader():onClose() UIManager:quit(0) end },
}
phases.expired = {
    { 8, function() check("читання триває", doc() == "knyha-a/00021.html", doc()) check("вхід недійсний", store().account().expired == true) check("нічого поверх", top() == "ReaderUI", top()) reader():onHome() end },
    { 4, function() app():tab("profile") end },
    { 3, function() shot("1-again") app():login(EMAIL, PASSWORD) end },
    { 10, function() check("увійшла знову без запитань", not store().account().expired) app():go{ name = "book", slug = "knyha-b" } end },
    { 4, function() app():toggleBookmark(app().loaded["book|knyha-b"].value, false) end },
    { 5, function() check("закладку прибрано", store().isBookmarked("knyha-b") == nil) app():askLogout() end },
    { 2, function() shot("2-logout") store().logout() check("вихід", store().account() == nil and store().get("knyha-a").number == 21) UIManager:quit(0) end },
}
if PHASE == "offline" then
    local N = require("ui/network/manager")
    N.isConnected = function() return false end
    N.isOnline = function() return false end
end
local steps, i = phases[PHASE], 0
local function run()
    i = i + 1
    if not steps[i] then return end
    UIManager:scheduleIn(steps[i][1], function()
        local ok, err = xpcall(steps[i][2], debug.traceback)
        if not ok then log("FAIL", err) UIManager:quit(1) return end
        run()
    end)
end
run()
