--[[--
繁簡注音輸入法插件 (zhuyin.koplugin v1.1.0) — Universal Traditional & Simplified Chinese Zhuyin IME for KOReader.

Works across ALL KOReader input boxes on BOTH Kindle & Android:
- Registers Taiwan Standard 41-Key Zhuyin layout ("zh_TW") into KOReader's VirtualKeyboard
- One-tap "繁 / 簡" key right on Row 5 toggles Traditional <-> Simplified Chinese output live
- Zero-flash E-Ink CandidateBar appears cleanly above keys ONLY while composing or showing associations (no idle hint bar!)
- Auto-adds "zh_TW" alongside "en" in `keyboard_layouts` so tapping 🌐 toggles 中/英 immediately
- Settings menu: Tools -> More tools -> 繁簡注音輸入法
--]]

local BottomContainer = require("ui/widget/container/bottomcontainer")
local Device = require("device")
local Geom = require("ui/geometry")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local _ = require("gettext")

local CandidateBar = require("candidate_bar")
local ZhuyinEngine = require("zhuyin_engine")
local ZhuyinKeyboard = require("zhuyin_keyboard")
local ZhuyinT2S = require("zhuyin_t2s")

local Screen = Device.screen

local LAYOUT_CODE = "zh_TW"
local LAYOUT_MODULE = "ui/data/keyboardlayouts/zh_TW_keyboard"

-- Global hook state so multiple WidgetContainer instances (FileManager / ReaderUI) share one clean hook
local _hooks_installed = false
local _plugin_enabled = true
local _space_commits_first = false
local _associations_enabled = true
local _simplified_mode = false

local function arrayContains(arr, val)
    if type(arr) ~= "table" then return false end
    for i = 1, #arr do
        if arr[i] == val then return true end
    end
    return false
end

local function isZhuyinKeyboardActive(vk)
    if not _plugin_enabled or not vk then return false end
    local ok, cur = pcall(function()
        return G_reader_settings:readSetting("keyboard_layout")
    end)
    if ok and cur == LAYOUT_CODE then
        return true
    end
    return false
end

local function getOrCreateEngine(vk)
    if not vk._zhuyin_engine then
        vk._zhuyin_engine = ZhuyinEngine:new{
            page_size = 6,
            associations_enabled = _associations_enabled,
            space_commits_first = _space_commits_first,
            simplified = _simplified_mode,
        }
    else
        vk._zhuyin_engine.associations_enabled = _associations_enabled
        vk._zhuyin_engine.space_commits_first = _space_commits_first
        vk._zhuyin_engine:setSimplified(_simplified_mode)
    end
    return vk._zhuyin_engine
end

local function installVirtualKeyboardHooks()
    if _hooks_installed then return end
    local ok_vk, VirtualKeyboard = pcall(require, "ui/widget/virtualkeyboard")
    if not ok_vk or not VirtualKeyboard then
        logger.warn("zhuyin.koplugin: could not load VirtualKeyboard")
        return
    end

    -- 1. Register Taiwan Zhuyin layout into VirtualKeyboard & Lua module cache
    VirtualKeyboard.lang_to_keyboard_layout = VirtualKeyboard.lang_to_keyboard_layout or {}
    VirtualKeyboard.lang_to_keyboard_layout[LAYOUT_CODE] = "zh_TW_keyboard"
    ZhuyinKeyboard.setSimplifiedMode(_simplified_mode)
    package.loaded[LAYOUT_MODULE] = ZhuyinKeyboard

    -- Ensure Language:getLanguageName("zh_TW") returns a clean label in KeyboardLayoutDialog
    local ok_lang, Language = pcall(require, "ui/language")
    if ok_lang and Language and Language.getLanguageName then
        local orig_getLangName = Language.getLanguageName
        Language.getLanguageName = function(self, lang)
            if lang == LAYOUT_CODE then
                return "繁簡注音輸入法"
            end
            return orig_getLangName(self, lang)
        end
    end

    -- 2. Wrap VirtualKeyboard:addKeys to mount CandidateBar right above the key grid when zh_TW is active
    local orig_addKeys = VirtualKeyboard.addKeys
    VirtualKeyboard.addKeys = function(self, ...)
        if isZhuyinKeyboardActive(self) then
            ZhuyinKeyboard.setSimplifiedMode(_simplified_mode)
        end
        orig_addKeys(self, ...)
        if not isZhuyinKeyboardActive(self) then
            self._zhuyin_bar = nil
            return
        end
        local ok_bar, err_bar = pcall(function()
            local eng = getOrCreateEngine(self)
            local orig_frame = self[1] and self[1][1]
            if not orig_frame then return end

            local bar_h = Screen:scaleBySize(54)
            local bar = CandidateBar:new{
                width = self.width or Screen:getWidth(),
                height = bar_h,
                engine = eng,
                keyboard = self,
                on_commit = function(text)
                    if self.inputbox and self.inputbox.addChars then
                        self.inputbox:addChars(text)
                    end
                end,
            }
            self._zhuyin_bar = bar

            local combined = VerticalGroup:new{
                align = "left",
                allow_mirroring = false,
                bar,
                orig_frame,
            }
            self[1] = BottomContainer:new{
                dimen = Screen:getSize(),
                combined,
            }
            local csz = combined:getSize()
            self.dimen = Geom:new{ w = csz.w, h = csz.h }
        end)
        if not ok_bar then
            logger.warn("zhuyin.koplugin: addKeys hook error:", err_bar)
        end
    end

    -- 3. Wrap VirtualKeyboard:addChar to intercept 繁/簡 toggle, Bopomofo symbols, Space, Enter & punctuation
    local orig_addChar = VirtualKeyboard.addChar
    VirtualKeyboard.addChar = function(self, key)
        if not isZhuyinKeyboardActive(self) then
            return orig_addChar(self, key)
        end

        -- 3.0 One-tap Traditional <-> Simplified toggle key (works in every layer)
        if key == ZhuyinKeyboard.TS_TOGGLE_KEY then
            _simplified_mode = not _simplified_mode
            if G_reader_settings then
                G_reader_settings:saveSetting("zhuyin_ime_simplified", _simplified_mode)
            end
            ZhuyinKeyboard.setSimplifiedMode(_simplified_mode)
            local eng = getOrCreateEngine(self)
            eng:setSimplified(_simplified_mode)
            self:addKeys()
            if self._refresh then
                self:_refresh(false)
            else
                UIManager:setDirty(self, "ui")
            end
            return
        end

        if self.symbolmode or self.shiftmode then
            return orig_addChar(self, key)
        end
        local eng = getOrCreateEngine(self)

        -- 3A. Bopomofo symbol (聲母 / 介音 / 韻母 / 聲調)
        if ZhuyinEngine.isZhuyinSymbol(key) then
            if eng:feedSymbol(key) then
                if self._zhuyin_bar then self._zhuyin_bar:refresh() end
                return
            end
            return orig_addChar(self, key)
        end

        -- 3B. Space key: 1st tone / commit candidate #1 when composing
        if key == " " and eng:isComposing() then
            local handled, committed = eng:handleSpace()
            if self._zhuyin_bar then self._zhuyin_bar:refresh() end
            if committed and committed ~= "" then
                orig_addChar(self, committed)
            end
            if handled then return end
        end

        -- 3C. Enter key while composing: commit candidate #1 (or raw buffer) instead of losing text
        if key == "\n" and eng:isComposing() then
            local committed = eng:selectCandidate(1) or eng:getComposingText():gsub(" ", "")
            eng:clear()
            if self._zhuyin_bar then self._zhuyin_bar:refresh() end
            if committed and committed ~= "" then
                orig_addChar(self, committed)
            end
            return
        end

        -- 3D. Punctuation / digits while composing: auto-commit top candidate first, then insert key
        if eng:isComposing() then
            local committed = eng:selectCandidate(1)
            eng:clear()
            if committed and committed ~= "" then
                orig_addChar(self, committed)
            end
        elseif eng:hasCandidates() then
            -- Clear association strip when user types punctuation/space/digits
            eng:clear()
        end
        if self._zhuyin_bar then self._zhuyin_bar:refresh() end
        return orig_addChar(self, key)
    end

    -- 4. Wrap VirtualKeyboard:delChar to backspace composing Zhuyin symbols first
    local orig_delChar = VirtualKeyboard.delChar
    VirtualKeyboard.delChar = function(self)
        if isZhuyinKeyboardActive(self) then
            local eng = getOrCreateEngine(self)
            if eng:backspace() then
                if self._zhuyin_bar then self._zhuyin_bar:refresh() end
                return
            elseif self._zhuyin_bar then
                self._zhuyin_bar:refresh()
            end
        end
        return orig_delChar(self)
    end

    -- 5. Wrap leftChar / rightChar: flip candidate pages when composing with >1 page; otherwise move cursor
    local orig_leftChar = VirtualKeyboard.leftChar
    VirtualKeyboard.leftChar = function(self)
        if isZhuyinKeyboardActive(self) then
            local eng = getOrCreateEngine(self)
            if eng:isComposing() or eng:hasCandidates() then
                if eng:prevPage() then
                    if self._zhuyin_bar then self._zhuyin_bar:refresh() end
                    return
                end
            end
        end
        return orig_leftChar(self)
    end

    local orig_rightChar = VirtualKeyboard.rightChar
    VirtualKeyboard.rightChar = function(self)
        if isZhuyinKeyboardActive(self) then
            local eng = getOrCreateEngine(self)
            if eng:isComposing() or eng:hasCandidates() then
                if eng:nextPage() then
                    if self._zhuyin_bar then self._zhuyin_bar:refresh() end
                    return
                end
            end
        end
        return orig_rightChar(self)
    end

    -- 6. Clean up composing state when switching keyboard layouts or closing keyboard
    local orig_onSwitch = VirtualKeyboard.onSwitchingKeyboardLayout
    VirtualKeyboard.onSwitchingKeyboardLayout = function(self)
        if self._zhuyin_engine then
            self._zhuyin_engine:clear()
        end
        if orig_onSwitch then return orig_onSwitch(self) end
    end

    local orig_onCloseWidget = VirtualKeyboard.onCloseWidget
    VirtualKeyboard.onCloseWidget = function(self)
        if self._zhuyin_engine then
            self._zhuyin_engine:clear()
        end
        if orig_onCloseWidget then return orig_onCloseWidget(self) end
    end

    _hooks_installed = true
end

local ZhuyinPlugin = WidgetContainer:extend{
    name = "zhuyin",
    is_doc_only = false,
}

function ZhuyinPlugin:init()
    self:loadSettings()
    installVirtualKeyboardHooks()
    if _plugin_enabled then
        self:ensureLayoutInKeyboardList(false)
    end
    if self.ui and self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
    end
end

function ZhuyinPlugin:loadSettings()
    if not G_reader_settings then return end
    _plugin_enabled = G_reader_settings:nilOrTrue("zhuyin_ime_enabled")
    _space_commits_first = G_reader_settings:isTrue("zhuyin_ime_space_commits_first")
    _associations_enabled = G_reader_settings:nilOrTrue("zhuyin_ime_associations")
    _simplified_mode = G_reader_settings:isTrue("zhuyin_ime_simplified")
    ZhuyinKeyboard.setSimplifiedMode(_simplified_mode)
end

--- Ensure "zh_TW" (and "en" fallback) is in KOReader's keyboard_layouts so 🌐 switches cleanly.
function ZhuyinPlugin:ensureLayoutInKeyboardList(make_default)
    if not G_reader_settings then return end
    local layouts = G_reader_settings:readSetting("keyboard_layouts")
    local copy = {}
    if type(layouts) == "table" then
        for i = 1, #layouts do copy[i] = layouts[i] end
    end
    local changed = false
    if #copy == 0 then
        copy = { "en", LAYOUT_CODE }
        changed = true
    else
        if not arrayContains(copy, LAYOUT_CODE) then
            copy[#copy + 1] = LAYOUT_CODE
            changed = true
        end
        if #copy == 1 and copy[1] == LAYOUT_CODE then
            table.insert(copy, 1, "en")
            changed = true
        end
    end
    if changed then
        G_reader_settings:saveSetting("keyboard_layouts", copy)
    end
    if make_default then
        G_reader_settings:saveSetting("keyboard_layout", LAYOUT_CODE)
        G_reader_settings:saveSetting("keyboard_layout_default", LAYOUT_CODE)
    end
end

function ZhuyinPlugin:addToMainMenu(menu_items)
    menu_items.zhuyin_ime = {
        text = _("繁簡注音輸入法"),
        sorting_hint = "more_tools",
        sub_item_table = {
            {
                text = _("啟用繁簡注音輸入法"),
                keep_menu_open = true,
                checked_func = function()
                    return _plugin_enabled
                end,
                callback = function()
                    _plugin_enabled = not _plugin_enabled
                    if G_reader_settings then
                        G_reader_settings:saveSetting("zhuyin_ime_enabled", _plugin_enabled)
                    end
                    if _plugin_enabled then
                        self:ensureLayoutInKeyboardList(false)
                    end
                end,
            },
            {
                text = _("簡體中文輸出（鍵盤點 繁／簡 可一鍵切換）"),
                keep_menu_open = true,
                checked_func = function()
                    return _simplified_mode
                end,
                callback = function()
                    _simplified_mode = not _simplified_mode
                    if G_reader_settings then
                        G_reader_settings:saveSetting("zhuyin_ime_simplified", _simplified_mode)
                    end
                    ZhuyinKeyboard.setSimplifiedMode(_simplified_mode)
                end,
            },
            {
                text = _("設為預設鍵盤（開啟輸入框即顯示注音）"),
                keep_menu_open = true,
                checked_func = function()
                    return G_reader_settings
                        and G_reader_settings:readSetting("keyboard_layout_default") == LAYOUT_CODE
                end,
                callback = function()
                    self:ensureLayoutInKeyboardList(true)
                    UIManager:show(InfoMessage:new{
                        text = "已將繁簡注音輸入法設為預設鍵盤。\n點鍵盤左下角 🌐 可切換中／英文，點 繁／簡 可一鍵切換繁體／簡體。",
                        timeout = 3,
                    })
                end,
            },
            {
                text = _("免按聲調：空白鍵直接送出首選字"),
                keep_menu_open = true,
                checked_func = function()
                    return _space_commits_first
                end,
                callback = function()
                    _space_commits_first = not _space_commits_first
                    if G_reader_settings then
                        G_reader_settings:saveSetting("zhuyin_ime_space_commits_first", _space_commits_first)
                    end
                end,
            },
            {
                text = _("送出後顯示聯想詞推薦"),
                keep_menu_open = true,
                checked_func = function()
                    return _associations_enabled
                end,
                callback = function()
                    _associations_enabled = not _associations_enabled
                    if G_reader_settings then
                        G_reader_settings:saveSetting("zhuyin_ime_associations", _associations_enabled)
                    end
                end,
            },
            {
                text = _("關於繁簡注音輸入法與詞庫資訊"),
                keep_menu_open = true,
                callback = function()
                    local st = ZhuyinEngine.getStats()
                    local ts = ZhuyinT2S.getStats()
                    UIManager:show(InfoMessage:new{
                        text = string.format(
                            "繁簡注音輸入法 (zhuyin.koplugin v1.1.0)\n"
                                .. "────────────────────\n"
                                .. "• 台灣標準 41 鍵注音排列（全 KOReader 通用）\n"
                                .. "• 鍵盤內建 繁／簡 一鍵切換（目前：%s）\n"
                                .. "• 收錄 %d 個注音音節（%d 筆單字）\n"
                                .. "• 收錄 %d 筆常用詞彙與聯想詞\n"
                                .. "• 內建 OpenCC 繁轉簡字詞表（%d 字／%d 詞組）\n"
                                .. "• 詞庫來源：McBopomofo (MIT) / OpenCC (Apache-2.0)",
                            _simplified_mode and "簡體" or "繁體",
                            st.syllables, st.chars, st.phrases,
                            ts.chars, ts.phrases
                        ),
                        timeout = 5,
                    })
                end,
            },
        },
    }
end

return ZhuyinPlugin
