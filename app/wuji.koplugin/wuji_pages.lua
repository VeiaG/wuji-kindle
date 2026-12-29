-- Екрани: кожна функція отримує App і маршрут та повертає вміст без нижньої панелі
local UI = require("wuji_ui")
local Api = require("wuji_api")
local Download = require("wuji_download")
local Store = require("wuji_store")
local Blitbuffer = require("ffi/blitbuffer")
local u, CW = UI.u, UI.CW

local Pages = {}
local NAV_H = u(78)
Pages.NAV_H = NAV_H
local TOP = u(38) -- вміст починається під рядком стану
Pages.TOP = TOP
local GRID_W = u(154) -- два ряди обкладинок і номер сторінки вміщаються над нижньою панеллю
local SORTS = { { "Нові", "-createdAt" }, { "За рейтингом", "-averageRating" }, { "За назвою", "title" } }

local function header(app)
    return UI.split(UI.text("вучи", "display", 24), UI.row{
        UI.tap(UI.right(UI.icon("light", 26), u(56), u(46)), function() app:showPanel() end),
        UI.tap(UI.right(UI.icon("search", 26), u(56), u(46)), function() app:askSearch() end),
    }, CW, u(46))
end

local function heading(str, right)
    return UI.split(UI.text(str, "display", 20), right or UI.space(1), CW, u(40))
end

local function card(app, book, width)
    return UI.tap(UI.column{
        app:cover(book, width), UI.gap(6),
        UI.text(book.title, "bold", 15, width), UI.gap(2),
        UI.text(book.genres ~= "" and book.genres or " ", "regular", 13, width, UI.GRAY),
    }, function() app:go{ name = "book", slug = book.slug } end)
end

local function grid(app, books, cols, width)
    local rows = UI.column{}
    local gap = math.floor((CW - cols * width) / (cols - 1))
    for i = 1, #books, cols do
        local row = UI.row({}, "top")
        for j = i, math.min(i + cols - 1, #books) do
            if j > i then table.insert(row, UI.row{ require("ui/widget/horizontalspan"):new{ width = gap } }) end
            table.insert(row, card(app, books[j], width))
        end
        if i > 1 then table.insert(rows, UI.gap(12)) end
        table.insert(rows, row)
    end
    return rows
end

local function pager(app, route, pages)
    route.pages = pages
    local function arrow(icon, delta)
        local target = route.page + delta
        if target < 1 or target > pages then return UI.center(UI.space(1), u(90), u(46)) end
        return UI.tap(UI.center(UI.icon(icon, 24), u(90), u(46)), function() app:turn(delta) end)
    end
    return UI.center(UI.row{ arrow("back", -1), UI.center(UI.text(route.page .. " / " .. pages, "bold", 16), u(110), u(46)), arrow("next", 1) }, CW, u(46))
end

-- Немає даних: пояснення замість порожнечі
local function empty(app, err, height)
    local items = { UI.box(err or "Завантажую…", "regular", 17, math.floor(CW * 0.8), nil, { align = "center" }) }
    if err then
        table.insert(items, UI.gap(16))
        table.insert(items, UI.button("Спробувати ще", u(220), u(52), function() app:retry() end, true))
    end
    return UI.center(UI.column(items, "center"), CW, height or math.floor(UI.H / 2))
end

local function clampPage(route, pages)
    route.page = math.max(1, math.min(route.page or 1, pages))
end

function Pages.home(app)
    local last = Store.last()
    local col = UI.column{ header(app), UI.gap(6) }
    if last then
        local cover_w, inner = u(132), CW - u(132) - u(52)
        local percent = last.number / math.max(1, last.chapters)
        local function open() app.on_read(last, last.number) end
        table.insert(col, UI.tap(UI.frame(UI.row{
            app:cover(last, cover_w), UI.space(20),
            UI.column{
                UI.text("ПРОДОВЖИТИ", "bold", 13), UI.gap(8),
                UI.box(last.title, "display", 22, inner, 2), UI.gap(8),
                UI.text(string.format("Розділ %d з %d · %d%%", last.number, last.chapters, math.floor(percent * 100)), "regular", 15, inner, UI.GRAY), UI.gap(10),
                UI.progress(inner, percent), UI.gap(14),
                UI.button("Читати далі", inner, u(48), open),
            },
        }, { w = CW, h = u(232), radius = 18, border = 2 }), open))
        table.insert(col, UI.gap(8))
    end
    local limit = last and 4 or 8
    local fresh, err = app:data("fresh", function(cached) return Api.books({ page = 1, limit = limit, sort = "-createdAt" }, cached) end)
    local recent = app:data("recent", Api.recent)
    if not fresh then table.insert(col, empty(app, err)) return col, "home" end
    table.insert(col, heading("Свіжі книги", UI.tap(UI.right(UI.text("Усі →", "bold", 16), u(90), u(40)), function() app:go{ name = "catalog", page = 1 } end)))
    table.insert(col, UI.gap(4))
    -- Список міг завантажитись ще до появи «Продовжити»
    local books = {}
    for i = 1, math.min(limit, #fresh.books) do books[i] = fresh.books[i] end
    table.insert(col, grid(app, books, 4, math.floor((CW - 3 * u(16)) / 4)))
    if recent and #recent > 0 then
        table.insert(col, UI.gap(8))
        table.insert(col, heading("Останні розділи"))
        local room = UI.H - NAV_H - TOP - UI.height(col)
        for i = 1, math.min(#recent, math.floor(room / u(45))) do
            local item = recent[i]
            table.insert(col, UI.tap(UI.column{
                UI.split(UI.text(item.book.title, "bold", 16, math.floor(CW * 0.45)), UI.text(item.title, "regular", 15, math.floor(CW * 0.5), UI.GRAY), CW, u(43)),
                UI.line(CW),
            }, function() app:go{ name = "book", slug = item.book.slug } end))
        end
    end
    return col, "home"
end

function Pages.catalog(app, route)
    route.sort = route.sort or 1
    route.page = route.page or 1
    local sort = SORTS[route.sort]
    local col = UI.column{ header(app),
        UI.split(UI.text(route.query and "«" .. route.query .. "»" or "Усі ранобе", "display", 24, math.floor(CW * 0.7)),
            UI.tap(UI.chip(sort[1] .. " ▾", u(200)), function() app:go({ name = "catalog", page = 1, query = route.query, sort = route.sort % #SORTS + 1 }, true) end), CW, u(48)),
        UI.gap(6) }
    local key = table.concat({ "catalog", sort[2], route.page, route.query or "" }, "|")
    local data, err = app:data(key, function(cached) return Api.books({ page = route.page, limit = 6, sort = sort[2], query = route.query }, cached) end)
    if not data then table.insert(col, empty(app, err)) return col, "catalog" end
    if #data.books == 0 then table.insert(col, UI.center(UI.text("Нічого не знайшлося", "regular", 17), CW, u(300))) return col, "catalog" end
    table.insert(col, grid(app, data.books, 3, GRID_W))
    route.pages = data.pages
    if data.pages > 1 then
        local room = UI.H - NAV_H - TOP - UI.height(col) - u(46)
        table.insert(col, require("ui/widget/verticalspan"):new{ width = math.max(0, room - u(6)) })
        table.insert(col, pager(app, route, data.pages))
    end
    return col, "catalog"
end

function Pages.reading(app, route)
    local tabs
    if Store.account() then
        local function tab(str, on, name)
            return UI.tap(UI.frame(UI.text(str, "bold", 15, nil, on and Blitbuffer.COLOR_WHITE or nil), { w = u(130), h = u(44), radius = 12, border = 2, black = on }),
                function() app:go({ name = "reading", page = 1, tab = name }, true) end)
        end
        tabs = UI.row{ tab("Читаю", route.tab ~= "bookmarks"), UI.space(8), tab("Закладки", route.tab == "bookmarks", "bookmarks") }
    end
    if tabs and route.tab == "bookmarks" then
        local list, shown = Store.bookmarks(), {}
        local count = math.max(1, math.ceil(#list / 6))
        clampPage(route, count)
        for i = (route.page - 1) * 6 + 1, math.min(route.page * 6, #list) do table.insert(shown, list[i]) end
        local col = UI.column{ header(app), tabs, UI.gap(12) }
        if #list == 0 then
            table.insert(col, UI.center(UI.box("Закладок ще немає. Додати книгу можна на її сторінці.", "regular", 17, math.floor(CW * 0.8), nil, { align = "center" }), CW, u(400)))
        else
            table.insert(col, grid(app, shown, 3, GRID_W))
        end
        if count > 1 then table.insert(col, pager(app, route, count)) end
        return col, "reading"
    end
    local books = Store.list()
    local per = math.max(1, math.floor((UI.H - NAV_H - TOP - u(152)) / u(139)))
    local pages = math.max(1, math.ceil(#books / per))
    clampPage(route, pages)
    local col = UI.column{ header(app), tabs or UI.text("Читаю", "display", 24), UI.gap(8) }
    if #books == 0 then
        table.insert(col, UI.center(UI.box(tabs and "Тут будуть книги, які ти читаєш." or "Тут будуть книги, які ти читаєш на цьому Kindle.", "regular", 17, math.floor(CW * 0.8), nil, { align = "center" }), CW, u(400)))
    end
    for i = (route.page - 1) * per + 1, math.min(route.page * per, #books) do
        local book = books[i]
        local inner = CW - u(76) - u(16) - u(66) - u(54)
        table.insert(col, UI.gap(12))
        table.insert(col, UI.row{
            UI.tap(UI.row{ app:cover(book, u(76)), UI.space(16), UI.column{
                UI.text(book.title, "bold", 18, inner), UI.gap(8),
                UI.text("Розділ " .. book.number .. " з " .. book.chapters .. " · " .. os.date("%d.%m", book.opened), "regular", 15, inner, UI.GRAY), UI.gap(10),
                UI.progress(inner, book.number / math.max(1, book.chapters)),
            } }, function() app:go{ name = "book", slug = book.slug } end),
            UI.space(8),
            UI.tap(UI.center(UI.icon("trash", 22), u(50), u(60)), function() app:askForget(book) end), UI.space(12),
            UI.tap(UI.frame(UI.icon("next", 22, true), { w = u(50), h = u(46), radius = 12, black = true }), function() app.on_read(book, book.number) end),
        })
        table.insert(col, UI.gap(12))
        table.insert(col, UI.line(CW))
    end
    if pages > 1 then table.insert(col, pager(app, route, pages)) end
    return col, "reading"
end

function Pages.profile(app)
    local account = Store.account()
    local col = UI.column{ header(app), UI.text("Профіль", "display", 24), UI.gap(20) }
    local function add(widget, gap) table.insert(col, widget) table.insert(col, UI.gap(gap)) end
    if not account then
        add(UI.box("Увійди, щоб розділ, на якому ти зупинився, і закладки були спільні із сайтом. Без входу читати теж можна.", "regular", 17, CW), 24)
        add(UI.button("Увійти", CW, u(54), function() app:linkDevice() end), 12)
        if #Store.list() > 0 then add(UI.button("Стерти прогрес на цьому Kindle", CW, u(54), function() app:askForgetAll() end, true), 12) end
    else
        add(UI.text(account.name, "bold", 20, CW), 6)
        add(UI.text(account.email, "regular", 16, CW, UI.GRAY), 16)
        local waiting = #Store.pending()
        local state
        if account.expired then
            state = "Вхід більше не дійсний. Увійди знову, щоб прогрес синхронізувався."
        else
            local at = account.synced or account.pulled
            state = at and "Синхронізовано " .. os.date("%d.%m о %H:%M", at) .. "." or "Ще не синхронізовано."
            if waiting > 0 then state = state .. " Чекають на відправлення: " .. waiting .. "." end
        end
        add(UI.box(state, "regular", 17, CW), 24)
        if account.expired then
            add(UI.button("Увійти знову", CW, u(54), function() app:linkDevice() end), 12)
        else
            add(UI.button("Синхронізувати зараз", CW, u(54), function() app:syncNow() end), 12)
        end
        add(UI.button("Вийти з акаунта", CW, u(54), function() app:askLogout() end, true), 12)
    end
    add(UI.button("Закрити ВуЧи", CW, u(54), app.on_exit, true), 0)
    return col, "profile"
end

local function topBar(app, title)
    return UI.split(UI.row{ UI.tap(UI.center(UI.icon("back", 28), u(44), u(46)), function() app:back() end), UI.space(8), UI.text(title or "", "bold", 17, CW - u(120)) },
        UI.tap(UI.right(UI.icon("light", 26), u(56), u(46)), function() app:showPanel() end), CW, u(46))
end

function Pages.link(app, route)
    local col = UI.column{ topBar(app), UI.gap(4), UI.text("Вхід у ВуЧи", "display", 24), UI.gap(14) }
    local function add(widget, gap) table.insert(col, widget) table.insert(col, UI.gap(gap)) end
    local device = route.device
    if device then
        add(UI.box("Наведи камеру телефона на QR-код або відкрий " .. device.address .. " і введи код:", "regular", 17, CW), 18)
        add(UI.center(UI.text(device.code, "display", 40), CW, u(56)), 14)
        local qr = UI.qr(device.link, u(300))
        if qr then add(UI.center(qr, CW, u(300)), 18) end
        add(UI.box("Після підтвердження Kindle увійде сам за кілька секунд.", "regular", 15, CW, nil, { align = "center" }), 24)
    else
        add(UI.box(route.err or "Отримую код…", "regular", 17, CW), 24)
        if route.err then add(UI.button("Отримати новий код", CW, u(54), function() app:linkDevice() end), 12) end
    end
    add(UI.button("Увійти паролем", CW, u(54), function() app:tab("profile") app:askLogin() end, true), 0)
    return col
end

-- Томи книги; без томів уся книга одним списком
local function volumes(book)
    if #book.volumes > 0 then return book.volumes end
    return { { name = "Усі розділи", from = 1, to = book.chapters } }
end

local function plural(n, one, few, many)
    local a, b = n % 10, n % 100
    if a == 1 and b ~= 11 then return one end
    return a >= 2 and a <= 4 and (b < 12 or b > 14) and few or many
end

local function stars(rating, size, gap)
    local row = UI.row{}
    for i = 1, 5 do
        if i > 1 then table.insert(row, UI.space(gap)) end
        table.insert(row, UI.icon(i <= rating and "star_on" or "star", size))
    end
    return row
end

-- На сайті відгуки в markdown; тут простий текст
local function plain(str)
    return (("\n" .. str):gsub("\n#+%s*", "\n"):gsub("%*%*", ""):gsub("__", ""):gsub("\n%s*\n+", "\n"):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function ownReview(app, book)
    local account = Store.account()
    if not account then return end
    local own = app:data("ownreview|" .. book.id .. account.id, function(cached) return Api.ownReview(book.id, account.id, cached) end)
    return own and own.list[1]
end

local REVIEWS = 4 -- на сторінку, щоб улізли й довгі
function Pages.reviews(app, route)
    local col = UI.column{ topBar(app, ""), UI.gap(4) }
    local book, err = app:data("book|" .. route.slug, function(cached) return Api.book(route.slug, cached) end)
    if not book then table.insert(col, empty(app, err)) return col end
    table.insert(col, UI.split(UI.text("Відгуки", "display", 24), UI.text(book.title, "regular", 15, math.floor(CW * 0.5), UI.GRAY), CW, u(48)))
    local data, list_err = app:data("reviews|" .. book.id .. "|" .. route.page, function(cached) return Api.reviews(book.id, route.page, REVIEWS, cached) end)
    if not data then table.insert(col, empty(app, list_err)) return col end
    if #data.list == 0 then table.insert(col, UI.center(UI.text("Відгуків ще немає. Твій буде перший!", "regular", 17), CW, u(160))) end
    for _, review in ipairs(data.list) do
        local text = plain(review.content)
        table.insert(col, UI.tap(UI.column{
            UI.gap(12),
            UI.split(UI.row{ UI.text(review.name, "bold", 16, math.floor(CW * 0.5)), UI.space(12), stars(review.rating, 15, 2) },
                UI.text(os.date("%d.%m.%Y", review.at), "regular", 14, nil, UI.GRAY), CW), UI.gap(6),
            UI.box(text, "regular", 16, CW, 3), UI.gap(12), UI.line(CW),
        }, function() app:showText(review.name, text) end))
    end
    table.insert(col, UI.gap(16))
    local account = Store.account()
    if account and not account.expired then
        table.insert(col, UI.button(ownReview(app, book) and "Змінити свій відгук" or "Залишити відгук", CW, u(54), function() app:go{ name = "review", slug = book.slug } end, true))
    else
        table.insert(col, UI.button("Увійти, щоб залишити відгук", CW, u(54), function() app:tab("profile") end, true))
    end
    route.pages = data.pages
    if data.pages > 1 then table.insert(col, UI.gap(4)) table.insert(col, pager(app, route, data.pages)) end
    return col
end

function Pages.review(app, route)
    local col = UI.column{ topBar(app, ""), UI.gap(4), UI.text("Твій відгук", "display", 24), UI.gap(8) }
    local book, err = app:data("book|" .. route.slug, function(cached) return Api.book(route.slug, cached) end)
    if not book then table.insert(col, empty(app, err)) return col end
    local own = ownReview(app, book)
    -- Незбережене лишається, якщо вийти й повернутись
    local draft = app.drafts[book.slug] or { rating = own and own.rating or 0, content = own and own.content or "" }
    local function change(key, value)
        draft[key] = value
        app.drafts[book.slug] = draft
        app:refresh()
    end
    table.insert(col, UI.text(book.title, "regular", 16, CW, UI.GRAY))
    table.insert(col, UI.gap(18))
    table.insert(col, UI.tap(stars(draft.rating, 52, 14), function(at) change("rating", math.max(1, math.min(5, math.ceil(at * 5)))) end))
    table.insert(col, UI.gap(20))
    local has = draft.content ~= ""
    table.insert(col, UI.tap(UI.frame(UI.top(UI.box(has and draft.content or "Торкнись, щоб написати…", "regular", 17, CW - u(40), 10), CW - u(40), u(238)), { w = CW, h = u(270), radius = 14, border = 2 }),
        function() app:askReviewText(draft.content, function(text) change("content", text) end) end))
    table.insert(col, UI.gap(16))
    table.insert(col, UI.button(own and "Зберегти" or "Опублікувати", CW, u(54), function() app:publishReview(book, draft) end))
    table.insert(col, UI.gap(12))
    table.insert(col, UI.box("Відгук побачать усі на сайті.", "regular", 14, CW, nil, { align = "center" }))
    return col
end

function Pages.book(app, route)
    local col = UI.column{ topBar(app), UI.gap(4) }
    local book, err = app:data("book|" .. route.slug, function(cached) return Api.book(route.slug, cached) end)
    if not book then table.insert(col, empty(app, err)) return col end
    local saved = Store.get(book.slug)
    local side = CW - u(165) - u(20)
    local info = UI.column{ UI.box(book.title, "display", 24, side, 3), UI.gap(8) }
    if book.author then table.insert(info, UI.text("автор " .. book.author, "regular", 15, side, UI.GRAY)) table.insert(info, UI.gap(10)) end
    local line, used, lines = UI.row{}, 0, 1
    for _, genre in ipairs(book.genre_list) do
        local chip = UI.chip(genre, side)
        local w = chip:getSize().w + u(7)
        if used + w > side + u(7) then
            if lines == 2 then break end
            table.insert(info, line) table.insert(info, UI.gap(7))
            line, used, lines = UI.row{}, 0, lines + 1
        end
        table.insert(line, chip) table.insert(line, UI.space(7))
        used = used + w
    end
    table.insert(info, line) table.insert(info, UI.gap(10))
    table.insert(info, UI.text(book.chapters .. " розділів" .. (book.completed and " · Завершено" or ""), "regular", 15, side, UI.GRAY))
    local done, total, active = Download.status(book.slug)
    local offline = Api.countChapters(book.slug)
    if done or offline > 0 then
        table.insert(info, UI.gap(6))
        table.insert(info, UI.text(done and (active and "Завантажую: " or "Чекає на мережу: ") .. done .. " з " .. total or "Завантажено розділів: " .. offline, "bold", 15, side))
    end
    if book.reviews then
        local label = book.reviews > 0 and string.format("%.1f", book.rating):gsub("%.", ",") .. " · " .. book.reviews .. " " .. plural(book.reviews, "відгук", "відгуки", "відгуків") .. " →" or "Залишити відгук →"
        table.insert(info, UI.tap(UI.center(UI.row{ UI.icon("star_on", 17), UI.space(6), UI.text(label, "bold", 16, side - u(24)) }, nil, u(40)),
            function() app:go{ name = "reviews", slug = book.slug, page = 1 } end))
    end
    table.insert(col, UI.row({ app:cover(book, u(165)), UI.space(20), info }, "top"))
    if book.about ~= "" then
        table.insert(col, UI.gap(12))
        table.insert(col, UI.tap(UI.box(book.about, "regular", 16, CW, 3), function() app:showText(book.title, book.about) end))
    end
    table.insert(col, UI.gap(12))
    local function read() app.on_read(book, saved and saved.number or 1) end
    local label = saved and "Продовжити · розділ " .. saved.number or "Почати читати"
    local function square(icon, callback)
        return UI.tap(UI.frame(UI.icon(icon, 26), { w = u(54), h = u(54), radius = 14, border = 2 }), callback)
    end
    local account = Store.account()
    local buttons = UI.row{ UI.button(label, CW - u(account and 128 or 64), u(54), read), UI.space(10),
        square("download", function() app:askDownload(book, saved and saved.number or 1) end) }
    if account then
        local on = Store.isBookmarked(book.slug) ~= nil
        table.insert(buttons, UI.space(10))
        table.insert(buttons, square(on and "bookmark_on" or "bookmark", function() app:toggleBookmark(book, not on) end))
    end
    table.insert(col, buttons)
    table.insert(col, UI.gap(8))
    table.insert(col, heading("Розділи", saved and UI.tap(UI.right(UI.text("до " .. saved.number .. "-го →", "bold", 15), u(140), u(40)), function() app:go{ name = "chapters", slug = book.slug, current = saved.number } end)))
    local vols = volumes(book)
    local row_h = u(46)
    local room = UI.H - TOP - UI.height(col) - u(12)
    local per = math.max(1, math.floor(room / row_h))
    if #vols > per then per = math.max(1, math.floor((room - u(46)) / row_h)) end
    local pages = math.ceil(#vols / per)
    clampPage(route, pages)
    for i = (route.page - 1) * per + 1, math.min(route.page * per, #vols) do
        local vol = vols[i]
        table.insert(col, UI.tap(UI.column{
            UI.split(UI.text(vol.name, "bold", 16, CW - u(120)), UI.text((math.min(vol.to, book.chapters) - vol.from + 1) .. " розд.", "regular", 15, u(110), UI.GRAY), CW, row_h - u(2)),
            UI.line(CW, true),
        }, function() app:go{ name = "chapters", slug = book.slug, volume = i } end))
    end
    if pages > 1 then table.insert(col, pager(app, route, pages)) end
    return col
end

function Pages.chapters(app, route)
    local book = app:data("book|" .. route.slug, function(cached) return Api.book(route.slug, cached) end)
    local toc, err = app:data("toc|" .. route.slug, function(cached) return Api.toc(route.slug, cached) end)
    if not book or not toc then return UI.column{ topBar(app), empty(app, err) } end
    local vols = volumes(book)
    local saved = Store.get(book.slug)
    local current = route.current or (saved and saved.number)
    if not route.volume then
        route.volume = 1
        for i, vol in ipairs(vols) do if current >= vol.from and current <= vol.to then route.volume = i end end
    end
    local vol = vols[route.volume]
    local from, to = vol.from, math.min(vol.to, #toc)
    local row_h = u(52)
    local per = math.floor((UI.H - TOP - u(46) - u(8) - u(46) - u(10)) / row_h)
    local pages = math.max(1, math.ceil((to - from + 1) / per))
    if not route.page and current and current >= from and current <= to then route.page = math.floor((current - from) / per) + 1 end
    clampPage(route, pages)
    local col = UI.column{ topBar(app, #vols > 1 and vol.name or book.title), UI.gap(8) }
    for number = from + (route.page - 1) * per, math.min(from + route.page * per - 1, to) do
        local chapter = toc[number]
        local here = number == current
        local title = (chapter.spoiler and not (current and number <= current)) and "Назва зі спойлером" or chapter.title
        table.insert(col, UI.tap(UI.column{
            UI.split(UI.row{ UI.center(UI.text(tostring(number), here and "bold" or "regular", 15, u(56), not here and UI.GRAY or nil), u(60), row_h - 1),
                UI.text(title, here and "bold" or "regular", 16, CW - u(170)) },
                UI.text(here and "ти тут" or Api.hasChapter(book.slug, number) and "завантажено" or " ", "regular", 13, u(105), UI.GRAY), CW, row_h - 1),
            UI.line(CW),
        }, function() app.on_read(book, number) end))
    end
    if pages > 1 then
        table.insert(col, require("ui/widget/verticalspan"):new{ width = math.max(0, UI.H - TOP - u(56) - UI.height(col)) })
        table.insert(col, pager(app, route, pages))
    end
    return col
end

return Pages
