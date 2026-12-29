-- Публічний API wuji.world і файли на пристрої
local DataStorage = require("datastorage")
local JSON = require("rapidjson")
local Lexical = require("wuji_lexical")
local http = require("socket.http")
local logger = require("logger")
local ltn12 = require("ltn12")
local socket = require("socket")
local md5 = require("ffi/sha2").md5
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local C = require("ffi").C
require("ffi/posix_h")
local socketutil = require("socketutil")
local util = require("util")

local Api = {
    base = "https://wuji.world",
    root = DataStorage:getDataDir() .. "/wuji",
}

local function get(url)
    local sink = {}
    socketutil:set_timeout(socketutil.LARGE_BLOCK_TIMEOUT, socketutil.LARGE_TOTAL_TIMEOUT)
    local code, _, status = socket.skip(1, http.request{
        url = url,
        method = "GET",
        sink = ltn12.sink.table(sink),
    })
    socketutil:reset_timeout()
    if code ~= 200 then
        logger.warn("WuJi: запит не вдався", url, status or code)
        return nil, tostring(status or code)
    end
    return table.concat(sink)
end

-- { {"where[book][equals]", id}, ... } -> рядок запиту
local function query(params)
    local out = {}
    for _, p in ipairs(params) do
        out[#out + 1] = util.urlEncode(p[1]) .. "=" .. util.urlEncode(tostring(p[2]))
    end
    return table.concat(out, "&")
end

local function exists(path)
    local f = io.open(path, "rb")
    if f then f:close() return true end
    return false
end

-- Спершу у тимчасовий файл: обірване завантаження не лишить битого розділу
local function save(path, content)
    util.makePath((path:match("^(.*)/[^/]+$")))
    local tmp = path .. "." .. tonumber(C.getpid()) .. ".tmp" -- той самий розділ можуть качати два процеси
    local f, err = io.open(tmp, "wb")
    if not f then return nil, err end
    f:write(content)
    f:close()
    return os.rename(tmp, path)
end

-- slug та id ідуть у шляхи файлів, тому пускаємо лише прості символи
local function safe(s)
    return type(s) == "string" and s:match("^[%w%-_]+$") ~= nil
end


local function decode(body)
    local ok, data = pcall(JSON.decode, body)
    if ok and type(data) == "table" and type(data.docs) == "table" then return data end
end

-- cached = лише збережене на пристрої. Третє значення true, якщо відповідь така сама, як збережена
local function getJson(path, params, cached, keep)
    local url = Api.base .. path .. "?" .. query(params)
    local file = Api.root .. "/cache/" .. md5(url) .. ".json"
    local old
    local f = keep and io.open(file, "rb")
    if f then old = f:read("*a") f:close() end
    if cached then return old and decode(old) end
    local body, err = get(url)
    if not body then return nil, err end
    local data = decode(body)
    if not data then return nil, "Незрозуміла відповідь сервера" end
    if keep and body ~= old then save(file, body) end
    return data, nil, body == old
end

local function str(value) return type(value) == "string" and value or nil end

-- Секунди від 1970 за UTC; os.time рахує за місцевим часом
local function utc(y, m, d, h, min, s)
    y, m = tonumber(y), tonumber(m)
    if m <= 2 then y = y - 1 end
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local doy = math.floor((153 * (m + (m > 2 and -3 or 9)) + 2) / 5) + tonumber(d) - 1
    local days = era * 146097 + yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy - 719468
    return days * 86400 + h * 3600 + min * 60 + s
end
function Api.isoTime(value)
    local y, m, d, h, min, s = (str(value) or ""):match("^(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)")
    return y and utc(y, m, d, h, min, s) or 0
end
local MONTHS = { Jan = 1, Feb = 2, Mar = 3, Apr = 4, May = 5, Jun = 6, Jul = 7, Aug = 8, Sep = 9, Oct = 10, Nov = 11, Dec = 12 }
local function httpTime(value)
    local d, mon, y, h, min, s = (str(value) or ""):match("(%d+) (%a+) (%d+) (%d+):(%d+):(%d+)")
    return y and MONTHS[mon] and utc(y, MONTHS[mon], d, h, min, s) or nil
end

-- Запит від імені користувача: код (nil без зв'язку), таблиця відповіді, час сервера
local function call(method, path, params, body, token)
    local sink, payload = {}, body and JSON.encode(body)
    local headers = { ["Accept"] = "application/json", ["Accept-Language"] = "uk" }
    if token then headers["Authorization"] = "JWT " .. token end
    if payload then
        headers["Content-Type"] = "application/json"
        headers["Content-Length"] = tostring(#payload)
    elseif method ~= "GET" then
        headers["Content-Length"] = "0"
    end
    socketutil:set_timeout(socketutil.LARGE_BLOCK_TIMEOUT, socketutil.LARGE_TOTAL_TIMEOUT)
    local code, reply = socket.skip(1, http.request{
        url = Api.base .. path .. (params and "?" .. query(params) or ""), method = method, headers = headers,
        source = payload and ltn12.source.string(payload) or nil, sink = ltn12.sink.table(sink),
        redirect = false, -- токен не має піти на іншу адресу
    })
    socketutil:reset_timeout()
    if type(code) ~= "number" then return nil, {}, nil end
    local ok, data = pcall(JSON.decode, table.concat(sink))
    return code, ok and type(data) == "table" and data or {}, httpTime(type(reply) == "table" and reply.date)
end

local function toBook(d)
    if type(d) ~= "table" or not safe(d.slug) or not safe(d.id) then return end
    local genres = {}
    for _, genre in ipairs(type(d.genres) == "table" and d.genres or {}) do
        if type(genre) == "table" and str(genre.title) then genres[#genres + 1] = genre.title end
    end
    return {
        id = d.id, slug = d.slug, title = str(d.title) or d.slug, chapters = tonumber(d.chapterCount) or 0,
        cover_url = type(d.coverImage) == "table" and str(d.coverImage.url) or nil,
        genre_list = genres, genres = table.concat({ genres[1], genres[2] }, " · "),
    }
end

local BOOK_FIELDS = {
    { "depth", 1 }, { "select[title]", "true" }, { "select[slug]", "true" }, { "select[coverImage]", "true" },
    { "select[chapterCount]", "true" }, { "select[genres]", "true" },
}
local function with(params)
    for _, p in ipairs(BOOK_FIELDS) do params[#params + 1] = p end
    return params
end

-- opts: page, limit, sort, query
function Api.books(opts, cached)
    local params = with{ { "limit", opts.limit }, { "page", opts.page }, { "sort", opts.sort }, { "where[origin][not_equals]", "original" } }
    if opts.query then params[#params + 1] = { "where[title][like]", opts.query } end
    local data, err, same = getJson("/api/books", params, cached, true)
    if not data then return nil, err end
    local books = {}
    for _, d in ipairs(data.docs) do books[#books + 1] = toBook(d) end
    return { books = books, pages = tonumber(data.totalPages) or 1 }, nil, same
end

-- Останні оновлені розділи, по одному на книгу. pagination=false: підрахунок усіх розділів дорогий для сервера
function Api.recent(cached)
    local data, err, same = getJson("/api/bookChapters", {
        { "limit", 100 }, { "pagination", "false" }, { "depth", 1 }, { "sort", "-updatedAt" },
        { "where[book][exists]", "true" }, { "where[book.origin][not_equals]", "original" },
        { "select[title]", "true" }, { "select[book]", "true" },
        { "populate[books][title]", "true" }, { "populate[books][slug]", "true" },
    }, cached, true)
    if not data then return nil, err end
    local list, seen = {}, {}
    for _, d in ipairs(data.docs) do
        local book = toBook(d.book)
        if book and not seen[book.slug] then
            seen[book.slug] = true
            list[#list + 1] = { book = book, title = str(d.title) or "" }
        end
    end
    return list, nil, same
end

function Api.book(slug, cached)
    local data, err, same = getJson("/api/books", with{
        { "limit", 1 }, { "where[slug][equals]", slug }, { "select[author]", "true" }, { "select[description]", "true" },
        { "select[volumes]", "true" }, { "select[status]", "true" }, { "select[averageRating]", "true" }, { "select[totalReviews]", "true" },
    }, cached, true)
    if not data then return nil, err end
    local d = data.docs[1]
    local book = toBook(d)
    if not book then return nil, "Книгу не знайдено" end
    book.author = type(d.author) == "table" and str(d.author.name) or nil
    book.completed = d.status == "completed"
    book.rating, book.reviews = tonumber(d.averageRating) or 0, tonumber(d.totalReviews) or 0
    book.about = Lexical.toText(d.description)
    book.volumes = {}
    for _, v in ipairs(type(d.volumes) == "table" and d.volumes or {}) do
        local from, to = tonumber(v.from), tonumber(v.to)
        if from and to and from <= book.chapters then book.volumes[#book.volumes + 1] = { name = str(v.name) or "Том", from = from, to = to } end
    end
    return book, nil, same
end

-- Назви всіх розділів за порядком
local tocs = {}
function Api.toc(slug, cached)
    local data, err, same = getJson("/api/bookChapters", {
        { "where[book.slug][equals]", slug }, { "sort", "_bookChapters_chapters_order" }, { "limit", 10000 },
        { "pagination", "false" }, { "depth", 0 }, { "select[title]", "true" }, { "select[isSpoiler]", "true" }, { "select[updatedAt]", "true" },
    }, cached, true)
    if not data then return nil, err end
    local toc = {}
    for i, d in ipairs(data.docs) do toc[i] = { title = str(d.title) or "Розділ " .. i, spoiler = d.isSpoiler == true, id = d.id, updated = str(d.updatedAt) } end
    tocs[slug] = toc
    return toc, nil, same
end

local function toAccount(data, token)
    local user = type(data.user) == "table" and data.user
    if not user or not safe(user.id) or not str(token) then return end
    return { id = user.id, email = str(user.email) or "", name = str(user.nickname) or str(user.email) or "", token = token, exp = tonumber(data.exp) or 0 }
end

-- Акаунт або nil, причина. Пароль ніде не зберігається
function Api.login(email, password)
    local code, data = call("POST", "/api/users/login", nil, { email = email, password = password })
    if not code then return nil, "Немає зв'язку із сайтом." end
    local account = code == 200 and toAccount(data, data.token)
    if account then return account end
    local first = type(data.errors) == "table" and type(data.errors[1]) == "table" and data.errors[1]
    return nil, first and str(first.message) or "Сайт відповів помилкою " .. code .. "."
end

-- Вхід за кодом: сайт дає короткий код для людини й секрет, за яким пристрій потім забирає токен
function Api.deviceStart()
    local code, data = call("POST", "/api/users/device/start", nil, { client_name = "ВуЧи на Kindle" })
    if not code then return nil, "Немає зв'язку із сайтом." end
    local link, short = str(data.verification_uri_complete), str(data.verification_uri)
    if code ~= 200 or not str(data.device_code) or not str(data.user_code) or not short or not link or not link:match("^https?://") then
        return nil, "Сайт зараз не дає код для входу. Спробуй згодом або увійди паролем."
    end
    return { secret = data.device_code, code = data.user_code, link = link, address = short:gsub("^https?://", ""),
        ttl = tonumber(data.expires_in) or 600, interval = math.max(3, tonumber(data.interval) or 5) }
end

-- Акаунт або nil, "wait" | "denied" | "expired". Збій мережі чи сервера не скасовує очікування
function Api.deviceToken(secret)
    local code, data = call("POST", "/api/users/device/token", nil, { device_code = secret })
    if code == 200 then
        local account = toAccount(data, data.token)
        return account, not account and "expired" or nil
    end
    if data.error == "access_denied" then return nil, "denied" end
    if data.error == "expired_token" or data.error == "invalid_request" then return nil, "expired" end
    return nil, "wait"
end

-- "ok" | "auth" (токен недійсний) | "net"; далі час сервера й новий токен, якщо старий скоро скінчиться
function Api.session(token)
    local code, data, now = call("GET", "/api/users/me", nil, nil, token)
    if code ~= 200 then return (code == 401 or code == 403) and "auth" or "net" end
    if type(data.user) ~= "table" then return "auth" end
    now = now or os.time()
    if (tonumber(data.exp) or 0) - now > 15 * 86400 then return "ok", now end
    local _, fresh = call("POST", "/api/users/refresh-token", nil, nil, token)
    return "ok", now, toAccount(fresh, fresh.refreshedToken)
end

-- Ставить номер розділу, лише якщо він більший за той, що на сайті. Умову перевіряє сервер.
-- Успіх: { updated = час запису } або {}, якщо на сайті вже стільки ж чи більше
function Api.pushProgress(account, book_id, number)
    assert(safe(account.id) and safe(book_id))
    local code, data = call("GET", "/api/readProgress", {
        { "where[and][0][user][equals]", account.id }, { "where[and][1][book][equals]", book_id },
        { "sort", "-chapter" }, { "limit", 1 }, { "depth", 0 },
    }, nil, account.token)
    if code ~= 200 or type(data.docs) ~= "table" then return end
    local own = data.docs[1]
    if not own then
        code, data = call("POST", "/api/readProgress", { { "depth", 0 } }, { user = account.id, book = book_id, chapter = number }, account.token)
        return code == 201 and type(data.doc) == "table" and { updated = str(data.doc.updatedAt) } or nil
    end
    -- Адмінові доступні записи всіх, тож без id свого запису нічого не змінюємо
    if not safe(own.id) or own.user ~= account.id then return end
    code, data = call("PATCH", "/api/readProgress", {
        { "where[and][0][id][equals]", own.id }, { "where[and][1][chapter][less_than]", number }, { "depth", 0 },
    }, { chapter = number }, account.token)
    if code ~= 200 or type(data.docs) ~= "table" or (type(data.errors) == "table" and #data.errors > 0) then return end
    return { updated = data.docs[1] and str(data.docs[1].updatedAt) }
end

-- Видаляє власний запис прогресу, як кошик на сайті. Лише за id свого запису
function Api.removeProgress(account, book_id)
    assert(safe(account.id) and safe(book_id))
    local code, data = call("GET", "/api/readProgress", {
        { "where[and][0][user][equals]", account.id }, { "where[and][1][book][equals]", book_id }, { "limit", 10 }, { "depth", 0 },
    }, nil, account.token)
    if code ~= 200 or type(data.docs) ~= "table" then return false end
    for _, own in ipairs(data.docs) do
        if not safe(own.id) or own.user ~= account.id then return false end
        if call("DELETE", "/api/readProgress/" .. own.id, { { "depth", 0 } }, nil, account.token) ~= 200 then return false end
    end
    return true
end

local function ownList(collection, account, sort)
    local params = { { "where[user][equals]", account.id }, { "sort", sort }, { "limit", 1000 }, { "depth", 2 },
        { "select[book]", "true" }, { "select[chapter]", "true" }, { "select[updatedAt]", "true" } }
    for _, field in ipairs{ "title", "slug", "chapterCount", "coverImage", "genres" } do
        params[#params + 1] = { "populate[books][" .. field .. "]", "true" }
    end
    local code, data = call("GET", "/api/" .. collection, params, nil, account.token)
    if code ~= 200 or type(data.docs) ~= "table" then return end
    local list = {}
    for _, d in ipairs(data.docs) do
        local book = toBook(d.book)
        if book then list[#list + 1] = { book = book, number = tonumber(d.chapter), updated = str(d.updatedAt) } end
    end
    return list
end
function Api.progress(account) return ownList("readProgress", account, "-updatedAt") end
function Api.bookmarks(account) return ownList("bookmarks", account, "-createdAt") end

function Api.setBookmark(account, book_id, on)
    assert(safe(account.id) and safe(book_id))
    local own = { { "where[and][0][user][equals]", account.id }, { "where[and][1][book][equals]", book_id }, { "depth", 0 } }
    if not on then return call("DELETE", "/api/bookmarks", own, nil, account.token) == 200 end
    local code, data = call("GET", "/api/bookmarks", own, nil, account.token)
    if code ~= 200 or type(data.docs) ~= "table" then return false end
    if data.docs[1] then return true end
    return call("POST", "/api/bookmarks", { { "depth", 0 } }, { user = account.id, book = book_id }, account.token) == 201
end

-- Скарга на текст; без входу сайт теж приймає. Перше значення: більше не слати (прийнято або прийняти неможливо), друге: прийнято
function Api.complain(item, token)
    local code = call("POST", "/api/complaints", { { "depth", 0 } },
        { chapter = item.chapter, book = item.book, pageNumber = item.number, selectedText = item.text, description = item.reason }, token)
    return code == 201 or code == 400 or code == 404, code == 201
end

local function toReview(d)
    if type(d) ~= "table" or not safe(d.id) then return end
    return { id = d.id, user = type(d.user) == "table" and d.user.id or d.user, name = type(d.user) == "table" and str(d.user.nickname) or "Читач",
        rating = tonumber(d.rating) or 0, content = str(d.content) or "", at = Api.isoTime(d.createdAt) }
end
local function reviews(params, cached)
    for _, p in ipairs{ { "depth", 1 }, { "sort", "-createdAt" }, { "populate[users][nickname]", "true" } } do params[#params + 1] = p end
    local data, err, same = getJson("/api/reviews", params, cached, true)
    if not data then return nil, err end
    local list = {}
    for _, d in ipairs(data.docs) do list[#list + 1] = toReview(d) end
    return { list = list, pages = tonumber(data.totalPages) or 1 }, nil, same
end
function Api.reviews(book_id, page, limit, cached)
    return reviews({ { "where[book][equals]", book_id }, { "page", page }, { "limit", limit } }, cached)
end
function Api.ownReview(book_id, user_id, cached)
    return reviews({ { "where[and][0][book][equals]", book_id }, { "where[and][1][user][equals]", user_id }, { "limit", 1 } }, cached)
end

-- Публікує свій відгук або змінює наявний: на книгу сайт дозволяє один
function Api.saveReview(account, book_id, rating, content)
    assert(safe(account.id) and safe(book_id))
    local code, data = call("GET", "/api/reviews", {
        { "where[and][0][user][equals]", account.id }, { "where[and][1][book][equals]", book_id }, { "limit", 1 }, { "depth", 0 },
    }, nil, account.token)
    if code ~= 200 or type(data.docs) ~= "table" then return false end
    local own = data.docs[1]
    if own then
        if not safe(own.id) or own.user ~= account.id then return false end
        return call("PATCH", "/api/reviews/" .. own.id, { { "depth", 0 } }, { rating = rating, content = content }, account.token) == 200
    end
    return call("POST", "/api/reviews", { { "depth", 0 } }, { user = account.id, book = book_id, rating = rating, content = content }, account.token) == 201
end

function Api.coverPath(book)
    return Api.root .. "/covers/" .. book.id .. ".img"
end

function Api.hasCover(book)
    return exists(Api.coverPath(book))
end

function Api.fetchCover(book)
    if not book.cover_url then return end
    local url = book.cover_url
    if url:sub(1, 1) == "/" then url = Api.base .. url end
    local body = get(url)
    if body then save(Api.coverPath(book), body) end
end

function Api.chapterPath(slug, number)
    return string.format("%s/books/%s/%05d.html", Api.root, slug, number)
end

-- Шлях відкритого файлу -> slug, номер (nil, якщо це не наш розділ)
function Api.parsePath(path)
    local slug, number = (path or ""):match("/wuji/books/([%w%-_]+)/(%d+)%.html$")
    return slug, tonumber(number)
end

function Api.forgetToc(slug) tocs[slug] = nil end

-- Який розділ і якої версії лежить у файлі
local function fileMark(slug, number)
    local f = io.open(Api.chapterPath(slug, number), "rb")
    if not f then return false end
    f:seek("end", -math.min(120, f:seek("end")))
    local id, updated = f:read("*a"):match("<!%-%- wuji (%w+) (%S*) %-%->")
    f:close()
    return true, id, updated
end

-- nil: немає; "ok"; "old": на сайті текст уже інший; "wrong": номери зсунулись, у файлі інший розділ
function Api.chapterState(slug, number)
    local found, id, updated = fileMark(slug, number)
    if not found then return end
    if tocs[slug] == nil then tocs[slug] = Api.toc(slug, true) or false end
    local item = tocs[slug] and tocs[slug][number]
    if not item then return "ok" end
    if not id then return "old" end
    if id ~= item.id then return "wrong" end
    return updated >= (item.updated or "") and "ok" or "old" -- файл може бути новіший за збережений зміст
end

-- id розділу на сайті, із завантаженого файлу
function Api.chapterId(slug, number)
    local _, id = fileMark(slug, number)
    return id
end

function Api.hasChapter(slug, number)
    local state = Api.chapterState(slug, number)
    return state ~= nil and state ~= "wrong"
end

local function eachChapter(slug, fn)
    local dir = Api.root .. "/books/" .. slug
    if not safe(slug) or lfs.attributes(dir, "mode") ~= "directory" then return end
    for name in lfs.dir(dir) do if name:match("^%d+%.html$") then fn(dir .. "/" .. name) end end
end
function Api.countChapters(slug)
    local n = 0
    eachChapter(slug, function() n = n + 1 end)
    return n
end
function Api.removeChapters(slug)
    local paths = {}
    eachChapter(slug, function(path) paths[#paths + 1] = path end)
    for _, path in ipairs(paths) do os.remove(path) end
end

local function saveChapter(slug, number, doc)
    local mark = safe(doc.id) and "<!-- wuji " .. doc.id .. " " .. (str(doc.updatedAt) or "") .. " -->\n" or ""
    return save(Api.chapterPath(slug, number), Lexical.toHtml(str(doc.title) or "Розділ " .. number, doc.content) .. mark)
end

-- Діапазон розділів, по 10 за запит, лише відсутні й змінені. Працює в окремому процесі. true, якщо є всі
local BATCH = 10
function Api.download(slug, from, to, progress)
    local toc = Api.toc(slug)
    if not toc then return false end
    to = math.min(to, #toc)
    for page = math.floor((from - 1) / BATCH) + 1, math.ceil(to / BATCH) do
        local first = (page - 1) * BATCH
        local need = {}
        for number = math.max(from, first + 1), math.min(to, first + BATCH) do
            if Api.chapterState(slug, number) ~= "ok" then need[number] = true end
        end
        if next(need) then
            local data = getJson("/api/bookChapters", {
                { "where[book.slug][equals]", slug }, { "sort", "_bookChapters_chapters_order" }, { "limit", BATCH }, { "page", page }, { "depth", 0 },
                { "select[title]", "true" }, { "select[content]", "true" }, { "select[updatedAt]", "true" },
            })
            if not data then return false end
            for i, doc in ipairs(data.docs) do
                if need[first + i] and not saveChapter(slug, first + i, doc) then return false end
            end
            ffiUtil.usleep(300 * 1000) -- не навантажуємо сайт
        end
        progress(math.min(to, first + BATCH) - from + 1, to - from + 1)
    end
    return true
end

-- true | nil, текст помилки | nil, nil (такого розділу немає)
function Api.fetchChapter(slug, number)
    local data, err = getJson("/api/bookChapters", {
        { "where[book.slug][equals]", slug }, { "sort", "_bookChapters_chapters_order" },
        { "limit", 1 }, { "page", number }, { "depth", 0 },
        { "select[title]", "true" }, { "select[content]", "true" }, { "select[updatedAt]", "true" },
    })
    if not data then return nil, err end
    local doc = data.docs[1]
    if not doc then return nil end
    local ok, save_err = saveChapter(slug, number, doc)
    if not ok then return nil, tostring(save_err) end
    return true
end

-- Звіряє кілька розділів із сайтом (легкий запит без тексту) і качає лише відсутні та змінені.
-- Працює в окремому процесі
function Api.refresh(slug, from, to)
    local moved = false
    for page = math.floor((from - 1) / BATCH) + 1, math.ceil(to / BATCH) do
        local data = getJson("/api/bookChapters", {
            { "where[book.slug][equals]", slug }, { "sort", "_bookChapters_chapters_order" }, { "limit", BATCH }, { "page", page }, { "depth", 0 },
            { "select[title]", "true" }, { "select[updatedAt]", "true" },
        })
        if not data then return end
        for i, doc in ipairs(data.docs) do
            local number = (page - 1) * BATCH + i
            if number >= from and number <= to then
                local found, id, updated = fileMark(slug, number)
                if not found or id ~= doc.id or updated ~= doc.updatedAt then
                    if not Api.fetchChapter(slug, number) then return end
                end
                local toc = Api.toc(slug, true)
                if toc and (not toc[number] or toc[number].id ~= doc.id) then moved = true end
            end
        end
    end
    if moved then Api.toc(slug) end -- розділи зсунулись: оновлюємо й зміст
end

return Api
