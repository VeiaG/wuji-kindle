-- Lexical (JSON з Payload) -> HTML для crengine. Без залежностей від KOReader.
local Lexical = {}

local function esc(s)
    return (tostring(s):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end
Lexical.escape = esc

-- Біти формату тексту Lexical
local FORMATS = {
    { 1, "b" }, { 2, "i" }, { 4, "s" }, { 8, "u" }, { 16, "code" }, { 32, "sub" }, { 64, "sup" },
}
local HEADINGS = { h1 = "h2", h2 = "h2", h3 = "h3", h4 = "h4", h5 = "h5", h6 = "h6" }

local render

local function children(node)
    local out = {}
    if type(node.children) == "table" then
        for _, child in ipairs(node.children) do
            out[#out + 1] = render(child)
        end
    end
    return table.concat(out)
end

local function wrap(tag, node)
    return "<" .. tag .. ">" .. children(node) .. "</" .. tag .. ">\n"
end

render = function(node)
    if type(node) ~= "table" then return "" end
    local t = node.type
    if t == "text" then
        local s = esc(node.text or "")
        local format = tonumber(node.format) or 0
        for _, f in ipairs(FORMATS) do
            if math.floor(format / f[1]) % 2 == 1 then
                s = "<" .. f[2] .. ">" .. s .. "</" .. f[2] .. ">"
            end
        end
        return s
    elseif t == "linebreak" then
        return "<br/>"
    elseif t == "tab" then
        return " "
    elseif t == "paragraph" then
        local inner = children(node)
        return "<p>" .. (inner ~= "" and inner or "&nbsp;") .. "</p>\n"
    elseif t == "heading" then
        return wrap(HEADINGS[node.tag] or "h3", node)
    elseif t == "quote" then
        return wrap("blockquote", node)
    elseif t == "list" then
        return wrap(node.tag == "ol" and "ol" or "ul", node)
    elseif t == "listitem" then
        return wrap("li", node)
    elseif t == "horizontalrule" then
        return "<hr/>\n"
    elseif t == "upload" then
        return "<p><i>[зображення]</i></p>\n"
    end
    return children(node) -- link, root та невідомі вузли: лишаємо текст
end

-- Простий текст для опису книги
function Lexical.toText(content)
    local out = {}
    local function walk(node)
        if type(node) ~= "table" then return end
        if node.type == "text" and type(node.text) == "string" then out[#out + 1] = node.text end
        if node.type == "linebreak" then out[#out + 1] = "\n" end
        for _, child in ipairs(type(node.children) == "table" and node.children or {}) do walk(child) end
        if node.type == "paragraph" or node.type == "heading" or node.type == "listitem" then out[#out + 1] = "\n" end
    end
    walk(type(content) == "table" and content.root or nil)
    return (table.concat(out):gsub("\n+", "\n"):gsub("^%s+", ""):gsub("%s+$", ""))
end

function Lexical.toHtml(title, content)
    local root = type(content) == "table" and content.root or nil
    return table.concat({
        '<?xml version="1.0" encoding="utf-8"?>\n<html xmlns="http://www.w3.org/1999/xhtml" lang="uk"><head><meta charset="utf-8"/><title>',
        esc(title), "</title></head><body>\n<h1>", esc(title), "</h1>\n",
        root and render(root) or "", "</body></html>\n",
    })
end

return Lexical
