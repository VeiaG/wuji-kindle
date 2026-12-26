-- Завантаження розділів для читання без мережі. Одне за раз, в окремому процесі;
-- незавершене продовжується після сну, обриву чи перезапуску
local Api = require("wuji_api")
local NetworkMgr = require("ui/network/manager")
local Store = require("wuji_store")
local UIManager = require("ui/uimanager")
local ffiUtil = require("ffi/util")

local Download = { on_change = function() end }
local STATE = Api.root .. "/download.txt" -- процес пише сюди "готово усього"
local pid, tries = nil, 0

local function task() return Store.settings:readSetting("download") end
local function setTask(value)
    if value then Store.settings:saveSetting("download", value) else Store.settings:delSetting("download") end
    Store.settings:flush()
end

local function readState()
    local f = io.open(STATE, "r")
    if not f then return 0 end
    local done, total, finish = f:read("*a"):match("^(%d+) (%d+) ?(%a*)")
    f:close()
    return tonumber(done) or 0, tonumber(total), finish == "end"
end

function Download.task() return task() end
-- Стан для сторінки книги: готово, усього, чи триває зараз
function Download.status(slug)
    local job = task()
    if not job or job.slug ~= slug then return end
    local done, total = readState()
    return done, total or job.to - job.from + 1, pid ~= nil
end

local function writeState(text)
    local f = io.open(STATE .. ".tmp", "w")
    if f then f:write(text) f:close() os.rename(STATE .. ".tmp", STATE) end
end

function Download.resume()
    local job = task()
    if not job or pid or not NetworkMgr:isConnected() then return end
    local child = ffiUtil.runInSubProcess(function()
        local done, total = 0, job.to - job.from + 1
        local ok = Api.download(job.slug, job.from, job.to, function(d, t)
            done, total = d, t
            writeState(d .. " " .. t)
        end)
        if ok then writeState(done .. " " .. total .. " end") end
    end)
    if not child then return end
    pid = child
    local shown = -1
    local function check()
        if pid ~= child then return end
        local over = ffiUtil.isSubProcessDone(child)
        local done, _, finished = readState()
        if done ~= shown then tries = 0 end
        if over then
            pid = nil
            Api.forgetToc(job.slug)
            if finished then
                setTask(nil)
            elseif tries < 5 then
                tries = tries + 1
                UIManager:scheduleIn(20, Download.resume)
            end
        end
        if over or done ~= shown then
            shown = done
            Download.on_change(job.slug)
        end
        if not over then UIManager:scheduleIn(4, check) end
    end
    UIManager:scheduleIn(2, check)
end

function Download.start(book, from, to)
    os.remove(STATE)
    tries = 0
    setTask{ slug = book.slug, title = book.title, from = from, to = to }
    Download.resume()
end

-- Зупиняє процес; завдання лишається, якщо не cancel
function Download.stop(cancel)
    local child = pid
    pid = nil
    if child then
        ffiUtil.terminateSubProcess(child)
        local function reap() if not ffiUtil.isSubProcessDone(child) then UIManager:scheduleIn(1, reap) end end
        reap()
    end
    if cancel then
        local job = task()
        setTask(nil)
        if job then Api.forgetToc(job.slug) end
    end
end

return Download
