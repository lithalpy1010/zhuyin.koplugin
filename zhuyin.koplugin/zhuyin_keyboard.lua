--[[--
Taiwan Standard 41-Key Traditional & Simplified Zhuyin Keyboard Layout for KOReader VirtualKeyboard (zhuyin.koplugin v1.1.0).

Compatible with KOReader's VirtualKeyboard 4-layer format:
- Layer 2 (default): Taiwan standard 41-key Bopomofo layout (ㄅㄉˇˋㄓˊ˙ㄚㄞㄢㄦ / ㄆㄊㄍㄐㄔㄗㄧㄛㄟㄣ / ...)
  * Swipe north on Row 1 keys for digits 1-0 & "-"
  * Swipe on "，" key for fullwidth punctuation (。？！「」：；)
  * One-tap "繁 / 簡" key on Row 5 toggles Traditional <-> Simplified output live
- Layer 1 (Shift): Uppercase English & fullwidth brackets
- Layer 3 (Sym+Shift) & Layer 4 (Sym): Digits 0-9 + fullwidth punctuation + ASCII symbols
All 5 rows sum cleanly to exact width = 11.0 matching VirtualKeyboard's Row 1 base_key_width!
--]]

local TS_TOGGLE_KEY = "__ZHUYIN_TOGGLE_TS__"

local function k(zy, digit, shift_ch, sym_s, sym_n)
    local l2 = zy
    if digit then
        l2 = { zy, north = digit, alt_label = digit }
    end
    return { shift_ch or zy, l2, sym_s or digit or zy, sym_n or digit or zy }
end

local comma_key = {
    "，",
    north = "。",
    alt_label = "。",
    northeast = "！",
    northwest = "？",
    west = "、",
    east = "：",
    south = ",",
    southwest = "「",
    southeast = "」",
}

local period_key = {
    "。",
    north = "：",
    alt_label = "：",
    northeast = "）",
    northwest = "（",
    west = "？",
    east = "！",
    south = ".",
    southwest = "「",
    southeast = "」",
}

local ts_toggle_cell = {
    TS_TOGGLE_KEY,
    label = "繁",
    alt_label = "簡",
}

local ts_toggle_row_key = {
    ts_toggle_cell,
    ts_toggle_cell,
    ts_toggle_cell,
    ts_toggle_cell,
    bold = true,
    width = 1.1,
}

local layout = {
    TS_TOGGLE_KEY = TS_TOGGLE_KEY,
    min_layer = 1,
    max_layer = 4,
    shiftmode_keys = { [""] = true },
    symbolmode_keys = { ["⌥"] = true },
    utf8mode_keys = { ["🌐"] = true },
    keys = {
        -- Row 1: 11 keys (width sum = 11.0)
        { --   L1(Shift)  L2(注音)   L3(Sym+S)  L4(Sym)
            k("ㄅ", "1", "1", "！", "1"),
            k("ㄉ", "2", "2", "？", "2"),
            k("ˇ", "3", "3", "、", "3"),
            k("ˋ", "4", "4", "；", "4"),
            k("ㄓ", "5", "5", "：", "5"),
            k("ˊ", "6", "6", "「", "6"),
            k("˙", "7", "7", "」", "7"),
            k("ㄚ", "8", "8", "（", "8"),
            k("ㄞ", "9", "9", "）", "9"),
            k("ㄢ", "0", "0", "—", "0"),
            k("ㄦ", "-", "-", "…", "-"),
        },
        -- Row 2: 10 keys * 1.1 = 11.0
        {
            width = 1.1,
            k("ㄆ", nil, "Q", "『", "+"),
            k("ㄊ", nil, "W", "』", "-"),
            k("ㄍ", nil, "E", "《", "*"),
            k("ㄐ", nil, "R", "》", "/"),
            k("ㄔ", nil, "T", "【", "="),
            k("ㄗ", nil, "Y", "】", "@"),
            k("ㄧ", nil, "U", "“", "#"),
            k("ㄛ", nil, "I", "”", "$"),
            k("ㄟ", nil, "O", "‘", "%"),
            k("ㄣ", nil, "P", "’", "&"),
        },
        -- Row 3: 10 keys * 1.1 = 11.0
        {
            width = 1.1,
            k("ㄇ", nil, "A", "~", "("),
            k("ㄋ", nil, "S", "`", ")"),
            k("ㄎ", nil, "D", "|", "["),
            k("ㄑ", nil, "F", "\\", "]"),
            k("ㄕ", nil, "G", "^", "{"),
            k("ㄘ", nil, "H", "_", "}"),
            k("ㄨ", nil, "J", "<", ":"),
            k("ㄜ", nil, "K", ">", ";"),
            k("ㄠ", nil, "L", "·", '"'),
            k("ㄤ", nil, "；", "・", "'"),
        },
        -- Row 4: 11 keys * 1.0 = 11.0
        {
            k("ㄈ", nil, "Z", "！", "!"),
            k("ㄌ", nil, "X", "？", "?"),
            k("ㄏ", nil, "C", "，", ","),
            k("ㄒ", nil, "V", "。", "."),
            k("ㄖ", nil, "B", "、", "_"),
            k("ㄙ", nil, "N", "；", "/"),
            k("ㄩ", nil, "M", "：", "\\"),
            k("ㄝ", nil, "，", "（", "~"),
            k("ㄡ", nil, "。", "）", "|"),
            k("ㄥ", nil, "？", "…", "°"),
            { label = "", width = 1.0 }, -- Backspace
        },
        -- Row 5: Control bar (1.2 + 1.1 + 1.1 + 1.1 + 2.9 + 1.1 + 1.1 + 1.4 = 11.0)
        {
            { label = "⌥", width = 1.2, bold = true, alt_label = "123" },
            { label = "🌐", width = 1.1 },
            ts_toggle_row_key,
            { period_key, comma_key, "。", "，", width = 1.1 },
            { label = "空格", " ", " ", " ", " ", width = 2.9 },
            { label = "←", width = 1.1 },
            { label = "→", width = 1.1 },
            { label = "⮠", "\n", "\n", "\n", "\n", width = 1.4 },
        },
    },
}

--- Update the Row 5 toggle key's visible label between Traditional ("繁") and Simplified ("簡").
function layout.setSimplifiedMode(is_simplified)
    if is_simplified then
        ts_toggle_cell.label = "簡"
        ts_toggle_cell.alt_label = "繁"
    else
        ts_toggle_cell.label = "繁"
        ts_toggle_cell.alt_label = "簡"
    end
end

return layout
