local utils = {}

function utils.split(inputstr, sep)
    if not inputstr then
        return {}
    end
    if sep == nil then
        sep = "%s"
    end
    -- Strip carriage returns to handle Windows line endings on Linux
    local s = tostring(inputstr):gsub("\r", "")
    local t = {}
    for str in string.gmatch(s, "([^" .. sep .. "]+)") do
        table.insert(t, str)
    end
    return t
end

function utils.strip_ansi_colors(str)
    if not str then
        return ""
    end
    return tostring(str):gsub("\27%[%d*;*%d*m", "")
end

function utils.sanitize_utf8(str)
    if str == nil then
        return ""
    end
    local s = tostring(str)
    local len = #s
    local i = 1
    local invalid = false

    while i <= len do
        local b = s:byte(i)
        if b < 0x80 then
            i = i + 1
        else
            local seq_len = 0
            local b2, b3, b4 = s:byte(i + 1, i + 3)
            if b >= 0xC2 and b <= 0xDF and b2 and b2 >= 0x80 and b2 <= 0xBF then
                seq_len = 2
            elseif b == 0xE0 and b2 and b3 and b2 >= 0xA0 and b2 <= 0xBF and b3 >= 0x80 and b3 <= 0xBF then
                seq_len = 3
            elseif ((b >= 0xE1 and b <= 0xEC) or (b >= 0xEE and b <= 0xEF)) and b2 and b3
                and b2 >= 0x80 and b2 <= 0xBF and b3 >= 0x80 and b3 <= 0xBF then
                seq_len = 3
            elseif b == 0xED and b2 and b3 and b2 >= 0x80 and b2 <= 0x9F and b3 >= 0x80 and b3 <= 0xBF then
                seq_len = 3
            elseif b == 0xF0 and b2 and b3 and b4 and b2 >= 0x90 and b2 <= 0xBF
                and b3 >= 0x80 and b3 <= 0xBF and b4 >= 0x80 and b4 <= 0xBF then
                seq_len = 4
            elseif b >= 0xF1 and b <= 0xF3 and b2 and b3 and b4 and b2 >= 0x80 and b2 <= 0xBF
                and b3 >= 0x80 and b3 <= 0xBF and b4 >= 0x80 and b4 <= 0xBF then
                seq_len = 4
            elseif b == 0xF4 and b2 and b3 and b4 and b2 >= 0x80 and b2 <= 0x8F
                and b3 >= 0x80 and b3 <= 0xBF and b4 >= 0x80 and b4 <= 0xBF then
                seq_len = 4
            end
            if seq_len == 0 then
                invalid = true
                break
            end
            i = i + seq_len
        end
    end

    if not invalid then
        return s
    end

    local out = {}
    i = 1
    while i <= len do
        local b = s:byte(i)
        if b < 0x80 then
            out[#out + 1] = string.char(b)
            i = i + 1
        else
            local seq_len = 0
            local b2, b3, b4 = s:byte(i + 1, i + 3)
            if b >= 0xC2 and b <= 0xDF and b2 and b2 >= 0x80 and b2 <= 0xBF then
                seq_len = 2
            elseif b == 0xE0 and b2 and b3 and b2 >= 0xA0 and b2 <= 0xBF and b3 >= 0x80 and b3 <= 0xBF then
                seq_len = 3
            elseif ((b >= 0xE1 and b <= 0xEC) or (b >= 0xEE and b <= 0xEF)) and b2 and b3
                and b2 >= 0x80 and b2 <= 0xBF and b3 >= 0x80 and b3 <= 0xBF then
                seq_len = 3
            elseif b == 0xED and b2 and b3 and b2 >= 0x80 and b2 <= 0x9F and b3 >= 0x80 and b3 <= 0xBF then
                seq_len = 3
            elseif b == 0xF0 and b2 and b3 and b4 and b2 >= 0x90 and b2 <= 0xBF
                and b3 >= 0x80 and b3 <= 0xBF and b4 >= 0x80 and b4 <= 0xBF then
                seq_len = 4
            elseif b >= 0xF1 and b <= 0xF3 and b2 and b3 and b4 and b2 >= 0x80 and b2 <= 0xBF
                and b3 >= 0x80 and b3 <= 0xBF and b4 >= 0x80 and b4 <= 0xBF then
                seq_len = 4
            elseif b == 0xF4 and b2 and b3 and b4 and b2 >= 0x80 and b2 <= 0x8F
                and b3 >= 0x80 and b3 <= 0xBF and b4 >= 0x80 and b4 <= 0xBF then
                seq_len = 4
            end
            if seq_len > 0 then
                out[#out + 1] = s:sub(i, i + seq_len - 1)
                i = i + seq_len
            else
                out[#out + 1] = "?"
                i = i + 1
            end
        end
    end
    return table.concat(out)
end

function utils.table_length(t)
    local count = 0
    for _ in pairs(t) do
        count = count + 1
    end
    return count
end

function utils.strip_quotes(str)
    if not str then
        return ""
    end
    return tostring(str):gsub('"', '')
end

function utils.append_quotes(str)
    return '"' .. str .. '"'
end

function utils.get_extension(str)
    return str:match('.+%.(%w+)$')
end

function utils.get_filename(str)
    if not str then
        return nil
    end
    return str:gsub("%.%w+$", "")
end

function utils.match_extension(str, ext)
    return str:match('.+' .. ext .. '$')
end

function utils.get_filename_from_path(str)
    if not str then
        return nil
    end
    return str:match("([^/]+)%.%w+$") or str:match("([^/]+)$") or str
end

function utils.escape_html(input)
    local entities = {
        ["&"] = "&amp;",
        ["<"] = "&lt;",
        [">"] = "&gt;",
        ["\""] = "&quot;",
        ["'"] = "&apos;"
    }

    local escapedString = input:gsub("[&<>'\"]", function(c)
        return entities[c] or c
    end)

    return escapedString
end

function utils.unescape_html(input)
    local entities = {
        ["&amp;"] = "&",
        ["&lt;"] = "<",
        ["&gt;"] = ">",
        ["&quot;"] = "\"",
        ["&apos;"] = "'"
    }

    local unescapedString = input:gsub("(&[%w#]+;)", function(entity)
        return entities[entity] or entity
    end)

    return unescapedString
end

local function parse_hex_color(hex, value)
    if type(hex) ~= "string" then
        return {0, 0, 0, value or 1}
    end
    local cleaned = hex:gsub("^#", "")
    if #cleaned < 6 then
        return {0, 0, 0, value or 1}
    end
    return {(tonumber(string.sub(cleaned, 1, 2), 16) or 0) / 256,
            (tonumber(string.sub(cleaned, 3, 4), 16) or 0) / 256,
            (tonumber(string.sub(cleaned, 5, 6), 16) or 0) / 256, value or 1}
end

-- https://github.com/s-walrus/hex2color/blob/master/hex2color.lua
function utils.hex(hex, value)
    return parse_hex_color(hex, value)
end

-- https://github.com/s-walrus/hex2color/blob/master/hex2color.lua
function utils.hex_v(hex, value)
    return parse_hex_color(hex, value)
end

-- http://lua-users.org/wiki/SortedIteration
--[[
Ordered table iterator, allow to iterate on the natural order of the keys of a
table.
]]

local function __genOrderedIndex(t)
    local orderedIndex = {}
    for key in pairs(t) do
        table.insert(orderedIndex, key)
    end

    local priority = {
        ["main"] = 1,
        ["screenscraper"] = 2,
        ["thegamesdb"] = 3,
        ["igdb"] = 4,
        ["platforms"] = 10,
        ["platformsSelected"] = 11
    }

    table.sort(orderedIndex, function(a, b)
        local pa = priority[a] or 99
        local pb = priority[b] or 99
        if pa ~= pb then
            return pa < pb
        end
        return a:lower() < b:lower()
    end)
    return orderedIndex
end

local function orderedNext(t, state)
    -- Equivalent of the next function, but returns the keys in the alphabetic
    -- order. We use a temporary ordered key table that is stored in the
    -- table being iterated.

    local key = nil
    if state == nil then
        -- the first time, generate the index
        t.__orderedIndex = __genOrderedIndex(t)
        key = t.__orderedIndex[1]
    else
        -- fetch the next value
        for i = 1, #t.__orderedIndex do
            if t.__orderedIndex[i] == state then
                key = t.__orderedIndex[i + 1]
            end
        end
    end

    if key then
        return key, t[key]
    end

    -- no more value to return, cleanup
    t.__orderedIndex = nil
    return
end

function utils.orderedPairs(t)
    -- Equivalent of pairs function on tables to iterate
    -- in order
    return orderedNext, t, nil
end

function utils.tableMerge(...)
    local result = {}
    for _, t in ipairs({...}) do
        for k, v in pairs(t) do
            result[k] = v
        end
    end
    return result
end

function utils.load_image(path)
    local file_data = nativefs.newFileData(path)
    if not file_data then
        return nil
    end

    -- Use pcall to handle any errors that might occur when loading image data
    local success, image_data = pcall(function()
        return love.image.newImageData(file_data)
    end)

    if not success then
        return nil
    end

    return love.graphics.newImage(image_data)
end

-- Normalize internal or umbrella platform keys to peas/Skyscraper keys
function utils.normalize_platform(platform)
    if not platform then
        return platform
    end
    local map = {
        ["pcengine_"] = "pcengine",
        ["coleco_"] = "coleco"
    }
    local normalized = map[platform] or platform
    return (type(normalized) == "string") and normalized:lower() or normalized
end

function utils.get_ip_address()
    local handle = io.popen("ip route get 8.8.8.8 | awk '{print $7}'")
    if not handle then return nil end
    local result = handle:read("*a")
    handle:close()
    if result then
        result = result:gsub("%s+", "") -- strip whitespace
        if result == "" then return nil end
        return result
    end
    return nil
end

function utils.sanitize_filename(name)
    if not name then return "untitled" end
    -- Strip common illegal characters: < > : " / \ | ? *
    local res = name:gsub("[<>:\"/\\|%?%*]", "")
    -- Trim leading/trailing whitespace
    res = res:gsub("^%s+", ""):gsub("%s+$", "")
    return res ~= "" and res or "untitled"
end

return utils
