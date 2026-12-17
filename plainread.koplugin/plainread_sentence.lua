-- Extract nearby prose at the selected document positions, never by searching
-- the book for the selected word (which may occur more than once).
local M = {}
local abbreviations = {
    mr=true, mrs=true, ms=true, dr=true, prof=true, st=true, sr=true, jr=true,
    vs=true, etc=true, cf=true, fig=true, no=true, vol=true, pp=true,
}
local stop = {["。"]=true, ["！"]=true, ["？"]=true, ["…"]=true}
local close = {['"']=true, ["'"]=true, ["”"]=true, ["’"]=true, ["»"]=true,
    [")"]=true, ["]"]=true, ["」"]=true, ["』"]=true, ["）"]=true, ["】"]=true}
local function char_at(s, i)
    local b = s:byte(i)
    if not b then return "", i end
    local n = b < 128 and 1 or b < 224 and 2 or b < 240 and 3 or 4
    return s:sub(i, i+n-1), i+n
end
local function ends_sentence(s, i, c, after)
    if stop[c] then return true end
    if c ~= "." and c ~= "!" and c ~= "?" then return false end
    local next_c = s:sub(after, after)
    if next_c:match("[%w]") then return false end -- 3.14 / e.g. / domain names
    if c == "." then
        local left = s:sub(1, i-1)
        local word = left:match("(%a+)$")
        if word and (abbreviations[word:lower()] or (word ~= "I" and word:match("^%u$"))) then
            return false
        end
        if left:match("%f[%a]%a%.%a$") then return false end -- e.g., U.S.
    end
    return true
end
local function tidy(s)
    return type(s) == "string" and s:match("^%s*(.-)%s*$") or ""
end

function M.sentence(window, first, last, at_start, at_end)
    local start_at = at_start and 1 or nil
    local i = 1
    while i <= #window do
        local c, after = char_at(window, i)
        if c == "\n" then  -- crengine emits newlines for block boundaries, not line wrapping
            if i < first then start_at = after
            elseif i > last then
                return start_at and tidy(window:sub(start_at, i-1)) or nil
            end
        elseif ends_sentence(window, i, c, after) then
            while true do
                local tail, next_i = char_at(window, after)
                if not (close[tail] or stop[tail] or tail == "." or tail == "?" or tail == "!") then break end
                after = next_i
            end
            if after <= first then start_at = after
            elseif after-1 >= last then
                return start_at and tidy(window:sub(start_at, after-1)) or nil
            end
        end
        i = after
    end
    return at_end and start_at and tidy(window:sub(start_at)) or nil
end

local function walk(doc, pos, by_word, by_char)
    for _ = 1, 48 do
        local new = by_word(doc, pos)
        if not new or new == pos then
            -- At a document edge, include final punctuation/opening quotation marks.
            for _ = 1, 24 do
                local next_pos = by_char(doc, pos)
                if not next_pos then return pos, true end
                if next_pos == pos then break end
                pos = next_pos
            end
            return pos, false
        end
        pos = new
    end
    return pos, false
end

function M.fromSelection(doc, selection, text)
    if not doc or not selection or #text > 6000
        or type(selection.pos0) ~= "string" or type(selection.pos1) ~= "string" then return nil end
    local read = doc.getTextFromXPointers
    if not (read and doc.getPrevVisibleWordStart and doc.getNextVisibleWordEnd
        and doc.getPrevVisibleChar and doc.getNextVisibleChar and doc.compareXPointers) then return nil end
    local a, b = selection.pos0, selection.pos1
    local touched = false
    local restore_a, restore_b = a, b
    local ok, expanded = pcall(function()
        local order = doc:compareXPointers(a, b)
        if order == nil then return nil end
        if order < 0 then a, b = b, a end
        local lo, at_start = walk(doc, a, doc.getPrevVisibleWordStart, doc.getPrevVisibleChar)
        local hi, at_end = walk(doc, b, doc.getNextVisibleWordEnd, doc.getNextVisibleChar)
        touched = true
        local window = read(doc, lo, hi)
        local before = lo == a and "" or read(doc, lo, a)
        local after = hi == b and "" or read(doc, b, hi)
        local exact = read(doc, a, b)
        if type(window) ~= "string" or #window > 32000
            or type(before) ~= "string" or type(after) ~= "string" or type(exact) ~= "string"
            or tidy(exact) ~= text then return nil end
        -- Both halves must align by document position; no matching an arbitrary occurrence.
        before, after = before:gsub("%s+$", ""), after:gsub("^%s+", "")
        local first, last = #before+1, #window-#after
        if window:sub(1,first-1) ~= before or window:sub(last+1) ~= after then return nil end
        local mid = window:sub(first,last)
        local lead, body = mid:match("^(%s*)(.-)%s*$")
        if body ~= text then return nil end
        first = first + #lead
        local sentence = M.sentence(window, first, first+#body-1, at_start, at_end)
        if sentence and sentence ~= text and #sentence <= 6000 and not sentence:find("%z") then return sentence end
    end)
    -- crengine clears the drawn selection while reading a different range.
    if touched then pcall(read, doc, restore_a, restore_b, true) end
    if ok then return expanded end
end

return M
