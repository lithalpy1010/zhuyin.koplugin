--[[--
Traditional & Simplified Chinese Zhuyin (Bopomofo) Input Method Engine (zhuyin.koplugin v1.1.0).

Pure LuaJIT engine with zero external dependencies:
- Authentic Taiwan Bopomofo syllable composition (聲母 -> 介音 -> 韻母 -> 聲調)
- Smart same-slot correction & automatic multi-syllable splitting (e.g. ㄊㄞˊㄐㄧㄉㄧㄢˋ -> 台積電 / 台积电)
- Supports tone-marked exact lookup, toneless fuzzy lookup, and single-char progressive commit
- Built-in OpenCC Traditional <-> Simplified one-tap output mode with duplicate-free candidates
- Next-word association (聯想詞) & per-session personal frequency boost
--]]

local ZhuyinT2S = require("zhuyin_t2s")

local ZhuyinEngine = {}
ZhuyinEngine.__index = ZhuyinEngine

-- Bopomofo slot classification
local INITIALS = {}
for _, s in ipairs({
    "ㄅ","ㄆ","ㄇ","ㄈ","ㄉ","ㄊ","ㄋ","ㄌ","ㄍ","ㄎ","ㄏ",
    "ㄐ","ㄑ","ㄒ","ㄓ","ㄔ","ㄕ","ㄖ","ㄗ","ㄘ","ㄙ",
}) do INITIALS[s] = true end

local MEDIALS = { ["ㄧ"] = true, ["ㄨ"] = true, ["ㄩ"] = true }

local FINALS = {}
for _, s in ipairs({
    "ㄚ","ㄛ","ㄜ","ㄝ","ㄞ","ㄟ","ㄠ","ㄡ","ㄢ","ㄣ","ㄤ","ㄥ","ㄦ",
}) do FINALS[s] = true end

local TONES = { ["ˊ"] = true, ["ˇ"] = true, ["ˋ"] = true, ["˙"] = true, ["ˉ"] = true }
local ALL_TONE_SUFFIXES = { "", "ˊ", "ˇ", "ˋ", "˙" }

function ZhuyinEngine.isZhuyinSymbol(ch)
    return INITIALS[ch] or MEDIALS[ch] or FINALS[ch] or TONES[ch] or false
end

function ZhuyinEngine.isTone(ch)
    return TONES[ch] == true
end

-- Split UTF-8 string into array of characters
local function utf8Chars(s)
    local out = {}
    local i = 1
    local n = #s
    while i <= n do
        local b = s:byte(i)
        local step = 1
        if b >= 240 then step = 4
        elseif b >= 224 then step = 3
        elseif b >= 192 then step = 2 end
        out[#out + 1] = s:sub(i, i + step - 1)
        i = i + step
    end
    return out
end

-- Lazy-loaded shared dictionary state (shared across all VirtualKeyboard instances)
local _chars_dict = nil
local _phrases_exact = nil     -- "ㄊㄞˊ ㄐㄧ ㄉㄧㄢˋ" -> { "台積電", ... }
local _phrases_toneless = nil  -- "ㄊㄞ ㄐㄧ ㄉㄧㄢ" -> { "台積電", ... }
local _assoc_map = nil         -- "台" -> { "積電", "灣", "北", ... }
local _dict_stats = { syllables = 0, chars = 0, phrases = 0 }

local function stripTones(s)
    local out = s:gsub("ˊ", ""):gsub("ˇ", ""):gsub("ˋ", ""):gsub("˙", ""):gsub("ˉ", "")
    return out
end

function ZhuyinEngine.ensureDictionariesLoaded()
    if _chars_dict then
        return _dict_stats
    end
    _chars_dict = require("zhuyin_dict_chars")
    local syl_cnt, ch_cnt = 0, 0
    for _, str in pairs(_chars_dict) do
        syl_cnt = syl_cnt + 1
        ch_cnt = ch_cnt + #utf8Chars(str)
    end

    _phrases_exact = {}
    _phrases_toneless = {}
    _assoc_map = {}

    local raw_phrases = require("zhuyin_dict_phrases")
    local ph_cnt = 0
    for line in raw_phrases:gmatch("[^\r\n]+") do
        local key, vals = line:match("^([^|]+)|(.+)$")
        if key and vals then
            local list = {}
            for w in vals:gmatch("[^,]+") do
                list[#list + 1] = w
                ph_cnt = ph_cnt + 1
            end
            if #list > 0 then
                _phrases_exact[key] = list
                local tl = stripTones(key)
                local tl_list = _phrases_toneless[tl]
                if not tl_list then
                    tl_list = {}
                    _phrases_toneless[tl] = tl_list
                end
                for _, w in ipairs(list) do
                    if #tl_list < 12 then
                        tl_list[#tl_list + 1] = w
                    end
                end
                -- Build next-word associations keyed by first character (top 12 per char)
                local w0 = list[1]
                local chars = utf8Chars(w0)
                if #chars >= 2 then
                    local head = chars[1]
                    local tail = table.concat(chars, "", 2)
                    local assoc = _assoc_map[head]
                    if not assoc then
                        assoc = {}
                        _assoc_map[head] = assoc
                    end
                    if #assoc < 14 then
                        local dup = false
                        for _, existing in ipairs(assoc) do
                            if existing == tail then dup = true break end
                        end
                        if not dup then
                            assoc[#assoc + 1] = tail
                        end
                    end
                end
            end
        end
    end

    _dict_stats = { syllables = syl_cnt, chars = ch_cnt, phrases = ph_cnt }
    return _dict_stats
end

function ZhuyinEngine.getStats()
    return ZhuyinEngine.ensureDictionariesLoaded()
end

local function newSyllable()
    return { init = nil, med = nil, fin = nil, tone = nil }
end

local function sylToKey(syl, include_tone1_mark)
    local parts = {}
    if syl.init then parts[#parts + 1] = syl.init end
    if syl.med then parts[#parts + 1] = syl.med end
    if syl.fin then parts[#parts + 1] = syl.fin end
    if syl.tone then
        if syl.tone == "ˉ" then
            if include_tone1_mark then parts[#parts + 1] = "ˉ" end
        else
            parts[#parts + 1] = syl.tone
        end
    end
    return table.concat(parts)
end

local function sylHasBody(syl)
    return (syl.init ~= nil) or (syl.med ~= nil) or (syl.fin ~= nil)
end

function ZhuyinEngine:new(opts)
    local o = opts or {}
    setmetatable(o, self)
    o.syllables = {}        -- array of { init, med, fin, tone }
    o.candidates = {}       -- array of { text = "台積電", trad_text = "台積電", consume = 3, is_assoc = false }
    o.page = 1
    o.page_size = o.page_size or 6
    o.associations_enabled = (o.associations_enabled ~= false)
    o.space_commits_first = (o.space_commits_first == true)
    o.simplified = (o.simplified == true)
    o._last_assoc_trad = nil
    o.user_freq = {}        -- session frequency memory: [key .. "|" .. text] = count
    return o
end

function ZhuyinEngine:isSimplified()
    return self.simplified == true
end

function ZhuyinEngine:setSimplified(flag)
    local next_val = (flag == true)
    if self.simplified == next_val then return false end
    self.simplified = next_val
    if #self.syllables > 0 then
        self.page = 1
        self:rebuildCandidates()
    elseif #self.candidates > 0 and self.candidates[1].is_assoc and self._last_assoc_trad then
        self:loadAssociations(self._last_assoc_trad)
    end
    return true
end

function ZhuyinEngine:isComposing()
    return #self.syllables > 0
end

function ZhuyinEngine:hasCandidates()
    return #self.candidates > 0
end

function ZhuyinEngine:getComposingText()
    if #self.syllables == 0 then return "" end
    local out = {}
    for i = 1, #self.syllables do
        out[i] = sylToKey(self.syllables[i], true)
    end
    return table.concat(out, " ")
end

function ZhuyinEngine:clear()
    self.syllables = {}
    self.candidates = {}
    self.page = 1
    self._last_assoc_trad = nil
end

function ZhuyinEngine:recordSelection(key, text)
    if not key or not text then return end
    local k = key .. "|" .. text
    self.user_freq[k] = (self.user_freq[k] or 0) + 1
end

--- Feed one Zhuyin symbol (聲母 / 介音 / 韻母 / 聲調) into the composing buffer.
function ZhuyinEngine:feedSymbol(sym)
    if not ZhuyinEngine.isZhuyinSymbol(sym) then
        return false
    end
    ZhuyinEngine.ensureDictionariesLoaded()

    local cur = self.syllables[#self.syllables]

    if TONES[sym] then
        if not cur or not sylHasBody(cur) then
            return false -- ignore standalone tone mark when no syllable body exists
        end
        if cur.tone == sym then
            -- Tapping same tone twice keeps it cleanly
            self:rebuildCandidates()
            return true
        end
        cur.tone = sym
        self:rebuildCandidates()
        return true
    end

    -- Start a new syllable if none exists, or if the current syllable already has a tone mark
    if (not cur) or (cur.tone ~= nil) then
        if #self.syllables >= 6 then
            return true -- cap composing buffer at 6 syllables for E-Ink readability
        end
        cur = newSyllable()
        self.syllables[#self.syllables + 1] = cur
    end

    if INITIALS[sym] then
        -- If current syllable already has medial/final (e.g. ㄊㄞ then user taps ㄐ), start next syllable!
        if (cur.med ~= nil or cur.fin ~= nil) or (cur.init ~= nil and _chars_dict[cur.init]) then
            if cur.med ~= nil or cur.fin ~= nil then
                if #self.syllables < 6 then
                    cur = newSyllable()
                    self.syllables[#self.syllables + 1] = cur
                end
            end
        end
        cur.init = sym
    elseif MEDIALS[sym] then
        -- If current syllable already has a final (e.g. ㄊㄞ then user taps ㄧ), start next syllable!
        if cur.fin ~= nil then
            if #self.syllables < 6 then
                cur = newSyllable()
                self.syllables[#self.syllables + 1] = cur
            end
        end
        cur.med = sym
    elseif FINALS[sym] then
        -- Replacing final in same syllable (easy typo correction: ㄊㄚ -> ㄊㄞ)
        cur.fin = sym
    end

    self.page = 1
    self:rebuildCandidates()
    return true
end

--- Delete the last Bopomofo symbol from the composing buffer.
-- Returns true if handled (buffer was non-empty), false if buffer was already empty.
function ZhuyinEngine:backspace()
    local n = #self.syllables
    if n == 0 then
        if #self.candidates > 0 then
            -- Clear association bar cleanly without deleting text? Better: clear assoc and return false so user deletes char
            self.candidates = {}
            self.page = 1
        end
        return false
    end
    local cur = self.syllables[n]
    if cur.tone then
        cur.tone = nil
    elseif cur.fin then
        cur.fin = nil
    elseif cur.med then
        cur.med = nil
    elseif cur.init then
        cur.init = nil
    end
    if not sylHasBody(cur) then
        table.remove(self.syllables, n)
    end
    self.page = 1
    self:rebuildCandidates()
    return true
end

--- Handle Space key while composing.
-- Returns (handled_bool, committed_text_or_nil).
function ZhuyinEngine:handleSpace()
    if #self.syllables == 0 then
        return false, nil
    end
    local cur = self.syllables[#self.syllables]
    -- Mode A: user enabled "空白鍵直接送出首選字" OR current syllable already has a tone mark -> commit candidate #1
    if self.space_commits_first or (cur and cur.tone ~= nil) then
        if self.candidates[1] then
            local text = self:selectCandidate(1)
            return true, text
        end
        -- Fallback: commit raw composing text if nothing matched
        local raw = self:getComposingText():gsub(" ", "")
        self:clear()
        return true, raw
    end

    -- Mode B (Taiwan Standard): first Space locks 1st tone ("ˉ") on untoned syllable (e.g. ㄐㄧ -> ㄐㄧˉ -> 積/機/基)
    -- If locking 1st tone produces candidates, narrow to 1st tone; otherwise commit candidate #1 directly!
    local base_key = sylToKey(cur, false)
    if _chars_dict and _chars_dict[base_key] then
        cur.tone = "ˉ"
        self.page = 1
        self:rebuildCandidates()
        -- If multi-syllable exact phrase matched uniquely, commit right away? Wait: letting user see 1st-tone candidates
        -- and tap Space again to commit candidate #1 matches macOS/Windows/Gboard standard Zhuyin!
        return true, nil
    else
        -- No 1st-tone reading exists for this syllable (e.g. ㄏㄨㄚˊ / ㄊㄞˊ): commit candidate #1 directly!
        if self.candidates[1] then
            local text = self:selectCandidate(1)
            return true, text
        end
        cur.tone = "ˉ"
        self:rebuildCandidates()
        return true, nil
    end
end

--- Rebuild ordered candidate list from current composing syllables.
function ZhuyinEngine:rebuildCandidates()
    ZhuyinEngine.ensureDictionariesLoaded()
    self.candidates = {}
    local n = #self.syllables
    if n == 0 then return end

    local seen = {}
    local function pushCand(trad_text, consume, key_tag)
        if not trad_text or trad_text == "" then return end
        local text = self.simplified and ZhuyinT2S.convert(trad_text) or trad_text
        if seen[text] then return end
        seen[text] = true
        local boost = key_tag and math.max(
            self.user_freq[key_tag .. "|" .. text] or 0,
            self.user_freq[key_tag .. "|" .. trad_text] or 0
        ) or 0
        self.candidates[#self.candidates + 1] = {
            text = text,
            trad_text = trad_text,
            consume = consume,
            boost = boost,
            key_tag = key_tag,
            order = #self.candidates + 1,
        }
    end

    -- 1. Multi-syllable phrases (longest match first: n down to 2)
    for len = n, 2, -1 do
        local exact_parts = {}
        local tl_parts = {}
        local all_toned = true
        for i = 1, len do
            local s = self.syllables[i]
            exact_parts[i] = sylToKey(s, false)
            tl_parts[i] = stripTones(exact_parts[i])
            if not s.tone then all_toned = false end
        end
        local exact_key = table.concat(exact_parts, " ")
        local tl_key = table.concat(tl_parts, " ")

        local exact_hits = _phrases_exact[exact_key]
        if exact_hits then
            for _, w in ipairs(exact_hits) do
                pushCand(w, len, exact_key)
            end
        end
        -- Also check toneless phrase dictionary when not all syllables have tones (super ergonomic on E-Ink!)
        if (not all_toned) or (not exact_hits) then
            local tl_hits = _phrases_toneless[tl_key]
            if tl_hits then
                for _, w in ipairs(tl_hits) do
                    pushCand(w, len, tl_key)
                end
            end
        end
    end

    -- 2. Single-character candidates for syllable #1 (allows progressive char-by-char selection!)
    local s1 = self.syllables[1]
    local s1_key = sylToKey(s1, false)
    if s1.tone ~= nil then
        -- Tone explicitly specified (including "ˉ" = 1st tone -> key has no tone mark)
        local str = _chars_dict[s1_key]
        if str then
            for _, ch in ipairs(utf8Chars(str)) do
                pushCand(ch, 1, s1_key)
            end
        end
    else
        -- No tone yet: show 1st tone + 2nd + 3rd + 4th + neutral interleaved by frequency so user can tap immediately!
        local lists = {}
        local max_len = 0
        for _, t_suf in ipairs(ALL_TONE_SUFFIXES) do
            local str = _chars_dict[s1_key .. t_suf]
            if str then
                local arr = utf8Chars(str)
                lists[#lists + 1] = arr
                if #arr > max_len then max_len = #arr end
            end
        end
        -- Interleave top characters across tones (top 3 from each tone first, then rest)
        for rank = 1, math.min(max_len, 24) do
            for _, arr in ipairs(lists) do
                if arr[rank] then
                    pushCand(arr[rank], 1, s1_key)
                end
            end
        end
    end

    -- Apply session frequency boost within same consume length
    table.sort(self.candidates, function(a, b)
        if a.consume ~= b.consume then return a.consume > b.consume end
        if a.boost ~= b.boost then return a.boost > b.boost end
        return a.order < b.order
    end)
end

--- Populate next-word association candidates after committing a character/phrase.
function ZhuyinEngine:loadAssociations(trad_committed_text)
    if not self.associations_enabled or type(trad_committed_text) ~= "string" or trad_committed_text == "" then
        return
    end
    ZhuyinEngine.ensureDictionariesLoaded()
    self._last_assoc_trad = trad_committed_text
    local chars = utf8Chars(trad_committed_text)
    local last_ch = chars[#chars]
    local tails = last_ch and _assoc_map[last_ch]
    if not tails or #tails == 0 then
        return
    end
    self.candidates = {}
    self.page = 1
    local seen = {}
    for _, tail in ipairs(tails) do
        local out_tail = self.simplified and ZhuyinT2S.convert(tail) or tail
        if not seen[out_tail] then
            seen[out_tail] = true
            self.candidates[#self.candidates + 1] = {
                text = out_tail,
                trad_text = tail,
                consume = 0,
                is_assoc = true,
            }
        end
    end
end

--- Select candidate at absolute index `abs_idx` (1-based) and return committed text.
function ZhuyinEngine:selectCandidate(abs_idx)
    local cand = self.candidates[abs_idx]
    if not cand then return nil end

    local text = cand.text
    local trad_text = cand.trad_text or text
    if cand.key_tag then
        self:recordSelection(cand.key_tag, trad_text)
        if text ~= trad_text then
            self:recordSelection(cand.key_tag, text)
        end
    end

    if cand.is_assoc then
        self.candidates = {}
        self.page = 1
        self._last_assoc_trad = nil
        self:loadAssociations(trad_text)
        return text
    end

    local consume = cand.consume or #self.syllables
    if consume >= #self.syllables then
        self.syllables = {}
        self.candidates = {}
        self.page = 1
        self._last_assoc_trad = nil
        self:loadAssociations(trad_text)
    else
        for _ = 1, consume do
            table.remove(self.syllables, 1)
        end
        self.page = 1
        self:rebuildCandidates()
    end
    return text
end

--- Return slice of candidates for the current page, plus pagination info.
function ZhuyinEngine:getCurrentPage()
    local total = #self.candidates
    local ps = self.page_size or 6
    local total_pages = math.max(1, math.ceil(total / ps))
    if self.page < 1 then self.page = 1 end
    if self.page > total_pages then self.page = total_pages end
    local start_i = (self.page - 1) * ps + 1
    local end_i = math.min(total, start_i + ps - 1)
    local slice = {}
    for i = start_i, end_i do
        slice[#slice + 1] = {
            abs_idx = i,
            text = self.candidates[i].text,
            is_assoc = self.candidates[i].is_assoc == true,
        }
    end
    return slice, self.page, total_pages
end

function ZhuyinEngine:nextPage()
    local _, cur, total = self:getCurrentPage()
    if cur < total then
        self.page = cur + 1
        return true
    end
    return false
end

function ZhuyinEngine:prevPage()
    local _, cur = self:getCurrentPage()
    if cur > 1 then
        self.page = cur - 1
        return true
    end
    return false
end

return ZhuyinEngine
