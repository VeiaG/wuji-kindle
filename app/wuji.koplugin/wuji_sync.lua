-- Обмін із сайтом. Мережа працює в окремому процесі, щоб гортання не завмирало;
-- сховище змінює лише головний
local Api = require("wuji_api")
local JSON = require("rapidjson")
local NetworkMgr = require("ui/network/manager")
local Store = require("wuji_store")
local UIManager = require("ui/uimanager")
local ffiUtil = require("ffi/util")
local logger = require("logger")

local Sync = {}
local running, waiting = false, nil

-- work() -> таблиця; done(таблиця або nil)
local function background(work, done)
    local pid, fd = ffiUtil.runInSubProcess(function(_, write_fd)
        local ok, result = pcall(work)
        ffiUtil.writeToFD(write_fd, JSON.encode(ok and result or { crash = tostring(result) }), true)
    end, true)
    if not pid then done(nil) return end
    local waited = 0
    local function reap()
        if not ffiUtil.isSubProcessDone(pid) then UIManager:scheduleIn(1, reap) end
    end
    local function check()
        local size = ffiUtil.getNonBlockingReadSize(fd)
        if size == 0 and waited < 90 and not ffiUtil.isSubProcessDone(pid) then
            waited = waited + 0.3
            UIManager:scheduleIn(0.3, check)
            return
        end
        if waited >= 90 then ffiUtil.terminateSubProcess(pid) end
        local ok, result = pcall(JSON.decode, ffiUtil.readAllFromFD(fd))
        reap()
        if ok and type(result) == "table" and result.crash then logger.err("WuJi:", result.crash) result = nil end
        done(ok and type(result) == "table" and result or nil)
    end
    UIManager:scheduleIn(0.3, check)
end

function Sync.ready()
    local account = Store.account()
    return account ~= nil and not account.expired and NetworkMgr:isConnected()
end

-- opts.pull: забрати й прогрес та закладки із сайту; opts.done(ok, книга_для_переходу)
function Sync.run(opts)
    local done = opts.done or function() end
    if not Sync.ready() then done(false) return end
    if running then
        if opts.pull or not waiting then waiting = opts end
        return
    end
    local account, queue = Store.account(), Store.pending()
    if not opts.pull and #queue == 0 then done(true) return end
    running = true
    background(function()
        local status, server_time, renewed = Api.session(account.token)
        local result = { status = status, time = server_time, account = renewed, pushed = {} }
        if status ~= "ok" then return result end
        local me = renewed or account
        for _, item in ipairs(queue) do
            local saved = Api.pushProgress(me, item.id, item.number)
            if saved then table.insert(result.pushed, { slug = item.slug, number = item.number, updated = saved.updated }) end
        end
        if opts.pull then result.progress, result.bookmarks = Api.progress(me), Api.bookmarks(me) end
        return result
    end, function(result)
        running = false
        local ok, jump = false, nil
        local current = Store.account()
        -- Поки чекали, могли вийти або увійти іншим
        if result and current and current.id == account.id then
            if result.status == "auth" then
                current.expired = true
            elseif result.status == "ok" then
                ok = true
                if result.time then Store.setClock(result.time) end
                if result.account then
                    result.account.pulled, result.account.synced = current.pulled, current.synced
                    current = result.account
                end
                for _, item in ipairs(result.pushed) do Store.pushed(item.slug, item.number, item.updated) end
                if result.progress then
                    jump = Store.merge(result.progress, not current.pulled)
                    current.pulled = os.time()
                end
                if result.bookmarks then
                    local list = {}
                    for i, item in ipairs(result.bookmarks) do list[i] = item.book end
                    Store.setBookmarks(list)
                end
                ok = not opts.pull or result.progress ~= nil
                if ok and #result.pushed == #queue then current.synced = os.time() end
            end
            Store.setAccount(current)
        end
        done(ok, jump)
        if waiting then
            local next_opts = waiting
            waiting = nil
            Sync.run(next_opts)
        end
    end)
end

-- Лише перевіряє пароль. Що робити з уже накопиченим прогресом, вирішує людина, тоді Sync.enter
function Sync.login(email, password, done)
    background(function()
        local account, err = Api.login(email, password)
        return { account = account, err = err }
    end, function(result)
        if not result or not result.account then
            done(nil, result and result.err or "Не вдалося увійти.")
            return
        end
        done(result.account)
    end)
end

-- done(код) або done(nil, причина)
function Sync.deviceStart(done)
    background(function()
        local device, err = Api.deviceStart()
        return { device = device, err = err }
    end, function(result) done(result and result.device, result and result.err or "Не вдалося отримати код.") end)
end

-- done(акаунт) або done(nil, "wait" | "denied" | "expired")
function Sync.deviceCheck(secret, done)
    background(function()
        local account, status = Api.deviceToken(secret)
        return { account = account, status = status }
    end, function(result) done(result and result.account, result and result.status or "wait") end)
end

function Sync.enter(account, done)
    local old = Store.account()
    if old and old.id ~= account.id then Store.logout() end
    Store.setAccount(account)
    Sync.run{ pull = true, done = done }
end

-- Стирає прогрес книги на Kindle, а після входу і на сайті
function Sync.forget(book, done)
    local account = Store.account()
    if not account then Store.forget(book.slug) done(true) return end
    if not Sync.ready() or not book.id then done(false) return end
    -- Відправлення, що вже йде, могло б повернути запис
    if running then UIManager:scheduleIn(1, function() Sync.forget(book, done) end) return end
    running = true
    background(function() return { ok = Api.removeProgress(account, book.id) } end, function(result)
        running = false
        local ok = result ~= nil and result.ok == true
        if ok then Store.forget(book.slug) end
        done(ok)
    end)
end

-- Відправляє скарги з черги; done("ok" | "wait" | "refused")
local complaining = false
function Sync.complaints(done)
    done = done or function() end
    local queue, account = Store.complaints(), Store.account()
    if #queue == 0 then done("ok") return end
    if complaining or not NetworkMgr:isConnected() then done("wait") return end
    complaining = true
    local count = #queue
    background(function()
        local sent, accepted = 0, true
        for i = 1, count do
            local item = queue[i]
            local mine = account and not account.expired and account.id == item.user
            local finished, ok = Api.complain(item, mine and account.token or nil)
            if not finished then break end
            sent, accepted = i, ok
        end
        return { sent = sent, accepted = accepted }
    end, function(result)
        complaining = false
        local sent = result and result.sent or 0
        for _ = 1, sent do table.remove(queue, 1) end -- нові додаються лише в кінець
        if sent > 0 then Store.settings:flush() end
        done(#queue > 0 and "wait" or result.accepted and "ok" or "refused") -- про останню, щойно додану
    end)
end

function Sync.review(book, rating, content, done)
    if not Sync.ready() then done(false) return end
    local account = Store.account()
    background(function() return { ok = Api.saveReview(account, book.id, rating, content) } end,
        function(result) done(result ~= nil and result.ok == true) end)
end

function Sync.bookmark(book, on, done)
    if not Sync.ready() then done(false) return end
    local account = Store.account()
    background(function() return { ok = Api.setBookmark(account, book.id, on) } end, function(result)
        local ok = result ~= nil and result.ok == true
        if ok then
            local list, at = Store.bookmarks(), Store.isBookmarked(book.slug)
            if on and not at then
                table.insert(list, 1, { id = book.id, slug = book.slug, title = book.title, chapters = book.chapters, cover_url = book.cover_url, genres = book.genres })
            elseif not on and at then
                table.remove(list, at)
            end
            Store.setBookmarks(list)
            Store.settings:flush()
        end
        done(ok)
    end)
end

return Sync
