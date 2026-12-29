-- Що читали: на цьому Kindle і, після входу, на сайті
local Api = require("wuji_api")
local DataStorage = require("datastorage")
local LuaSettings = require("luasettings")

local Store = { settings = LuaSettings:open(DataStorage:getSettingsDir() .. "/wuji.lua") }
local settings = Store.settings
-- slug -> { number, opened: останнє читання; pending: чекає відправлення; site, site_seen: номер і час запису на сайті }
local books = settings:readSetting("books", {})

-- Час за годинником сервера: годинник Kindle може відставати
local function now() return os.time() + (settings:readSetting("clock") or 0) end

function Store.get(slug) return books[slug] end

function Store.lastRead() return settings:readSetting("last_read") end

function Store.last()
    local last = Store.lastRead()
    return last and books[last.slug]
end

-- Від останньої відкритої
function Store.list()
    local list = {}
    for _, book in pairs(books) do table.insert(list, book) end
    table.sort(list, function(a, b) return a.opened > b.opened end)
    return list
end

function Store.remember(book)
    local saved = books[book.slug]
    if not saved then
        saved = { slug = book.slug, number = 1, opened = now() }
        books[book.slug] = saved
    end
    saved.id, saved.title, saved.chapters, saved.cover_url, saved.genres = book.id, book.title, book.chapters, book.cover_url, book.genres
    return saved
end

-- resumed: розділ відкрила сама апка на запуску, тож це ще не нове читання
function Store.opened(slug, number, resumed)
    local book = books[slug]
    if book then
        book.number = number
        if not resumed then book.opened = now() end
        if number > math.max(book.site or 0, book.pending or 0) then book.pending = number end
    end
    settings:saveSetting("last_read", { slug = slug, number = number })
    settings:flush()
end

-- Гортання: читають саме зараз. На диск іде пізніше, з FlushSettings
function Store.touch(slug)
    local book = books[slug]
    if book then book.opened = now() end
end

function Store.forget(slug)
    books[slug] = nil
    local last = Store.lastRead()
    if last and last.slug == slug then settings:delSetting("last_read") end
    settings:flush()
end

function Store.forgetAll()
    for slug in pairs(books) do books[slug] = nil end
    settings:delSetting("last_read")
    settings:flush()
end

function Store.pending()
    local list = {}
    for slug, book in pairs(books) do
        if book.pending and book.id then table.insert(list, { slug = slug, id = book.id, number = book.pending }) end
    end
    return list
end

function Store.pushed(slug, number, updated)
    local book = books[slug]
    if not book then return end
    if book.pending and book.pending <= number then book.pending = nil end
    -- Без часу: на сайті вже більше, точний номер прийде зі списком
    if updated then book.site, book.site_seen = number, updated end
end

-- Накладає прогрес із сайту. Повертає книгу, яку на сайті читали пізніше, ніж востаннє читали тут.
-- first: перший раз після входу. Доти Kindle про сайт не знав, тож більший номер важливіший за час
function Store.merge(records, first)
    local last = Store.last()
    local since, newest = last and last.opened or 0, nil
    for _, record in ipairs(records) do
        if record.number then
            local known = books[record.book.slug]
            local at = Api.isoTime(record.updated)
            local fresh = not known or (record.number > known.number and record.updated ~= known.site_seen and (first or at > known.opened))
            local book = Store.remember(record.book)
            book.site, book.site_seen = record.number, record.updated
            if book.pending and book.pending <= record.number then book.pending = nil end
            if fresh then
                book.number, book.opened = record.number, known and math.max(at, known.opened) or at
                if book.opened > since or book == last then
                    if not newest or book.opened > newest.opened then newest = book end
                end
            end
        end
    end
    if newest then settings:saveSetting("last_read", { slug = newest.slug, number = newest.number }) end
    return newest
end

function Store.setClock(server_time) settings:saveSetting("clock", server_time - os.time()) end

function Store.account() return settings:readSetting("account") end
function Store.setAccount(account)
    settings:saveSetting("account", account)
    settings:flush()
end

-- Прочитане на пристрої лишається, але в інший акаунт не піде
function Store.logout()
    for _, book in pairs(books) do book.pending, book.site, book.site_seen = nil, nil, nil end
    settings:delSetting("account")
    settings:delSetting("bookmarks")
    settings:flush()
end

-- Скарги, що чекають на мережу. user: чия, щоб після зміни акаунта не пішла від іншого
function Store.complaints() return settings:readSetting("complaints", {}) end
function Store.addComplaint(item)
    local account = Store.account()
    item.user = account and account.id
    table.insert(Store.complaints(), item)
    settings:flush()
end

function Store.bookmarks() return settings:readSetting("bookmarks") or {} end
function Store.setBookmarks(list) settings:saveSetting("bookmarks", list) end
function Store.isBookmarked(slug)
    for i, book in ipairs(Store.bookmarks()) do if book.slug == slug then return i end end
end

-- margin, line, weight — номери рівнів із wuji_panel
function Store.reader()
    local set = settings:readSetting("reader", {})
    if not set.font then set.font = set.serif == false and "sans" or "serif" end -- до 0.3.0 було лише serif
    set.serif = nil
    for key, value in pairs{ size = 22, margin = 2, line = 3, weight = 1, align = "justify", clock = true } do
        if set[key] == nil then set[key] = value end
    end
    return set
end

return Store
