--[[--
Zero-Flash E-Ink Candidate Bar Widget for zhuyin.koplugin (v1.1.0).

Mounted directly above VirtualKeyboard's key grid when layout == "zh_TW":
- Completely hidden/transparent when idle (no explanation/hint bar above the keyboard!)
- Appears cleanly ONLY while composing Zhuyin or showing next-word associations:
  * Left badge: composing Zhuyin buffer (e.g. "ㄊㄞˊ ㄐㄧ") or "聯想"
  * Middle: up to 6 tappable Traditional/Simplified Chinese candidates
  * Right: "‹" / "›" pagination buttons + "✕" clear button
- Uses relative-X hit-testing from painted `self.dimen.x` so dynamic in-place refreshes
  never suffer from stale GestureRange coordinates on Kindle or Android E-Ink!
--]]

local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")

local Screen = Device.screen

local CandidateBar = InputContainer:extend{
    width = nil,
    height = nil,
    engine = nil,
    keyboard = nil,
    on_commit = nil,   -- callback(committed_text)
    on_clear = nil,    -- callback()
}

function CandidateBar:init()
    self.width = self.width or Screen:getWidth()
    self.height = self.height or Screen:scaleBySize(54)
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = self.height }
    self._hit_slots = {}
    self._active = false

    self.ges_events = {
        TapCandidateBar = {
            GestureRange:new{
                ges = "tap",
                range = self.dimen,
            },
        },
    }

    self:rebuildContent()
end

function CandidateBar:isActive()
    return self._active == true
end

function CandidateBar:paintTo(bb, x, y)
    self.dimen.x = x
    self.dimen.y = y
    -- Completely transparent when idle: draw nothing above the keyboard!
    if self._active and self[1] then
        self[1]:paintTo(bb, x, y)
    end
end

function CandidateBar:getSize()
    return Geom:new{ w = self.width, h = self.height }
end

function CandidateBar:rebuildContent()
    local was_active = self._active == true
    if self[1] and self[1].free then
        pcall(self[1].free, self[1])
    end
    self[1] = nil
    self._hit_slots = {}

    local eng = self.engine
    local composing = eng and eng:getComposingText() or ""
    local is_comp = (composing ~= "")
    local slice, cur_page, total_pages = {}, 1, 1
    if eng then
        slice, cur_page, total_pages = eng:getCurrentPage()
    end

    -- Idle state: hide bar completely (no explanation/status strip above the keyboard)
    if (not is_comp) and (#slice == 0) then
        self._active = false
        return was_active, false
    end

    self._active = true
    local w = self.width
    local h = self.height
    local border = Size.border.default
    local inner_w = w - border * 2
    local inner_h = h - border * 2
    local is_assoc = (not is_comp) and (#slice > 0) and slice[1].is_assoc

    -- Right control buttons: [‹] [›] [✕]
    local ctrl_btn_w = Screen:scaleBySize(38)
    local show_nav = (total_pages > 1)
    local show_clear = true
    local right_w = ctrl_btn_w -- always show ✕ when active
    if show_nav then right_w = right_w + ctrl_btn_w * 2 end

    -- Left composing badge
    local badge_txt = is_comp and composing or "聯想"
    local badge_w = is_comp
        and math.min(math.floor(inner_w * 0.28), math.max(Screen:scaleBySize(70), Screen:scaleBySize(18) + #badge_txt * Screen:scaleBySize(6)))
        or Screen:scaleBySize(52)

    local cand_area_w = math.max(Screen:scaleBySize(60), inner_w - badge_w - right_w)
    local row_items = { align = "center", allow_mirroring = false }
    local cur_x = border

    -- 1. Left badge box
    row_items[#row_items + 1] = FrameContainer:new{
        bordersize = 0,
        margin = 0,
        padding = 0,
        background = is_comp and Blitbuffer.COLOR_GRAY_E or Blitbuffer.COLOR_WHITE,
        LeftContainer:new{
            dimen = Geom:new{ w = badge_w, h = inner_h },
            TextWidget:new{
                text = " " .. badge_txt,
                face = Font:getFace("cfont", is_comp and 18 or 16),
                bold = is_comp,
                fgcolor = is_comp and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY,
                max_width = badge_w - Screen:scaleBySize(4),
                padding = 0,
            },
        },
    }
    cur_x = cur_x + badge_w

    -- 2. Candidate buttons (evenly distributed across cand_area_w)
    if #slice == 0 then
        row_items[#row_items + 1] = LeftContainer:new{
            dimen = Geom:new{ w = cand_area_w, h = inner_h },
            TextWidget:new{
                text = " 無候選字",
                face = Font:getFace("cfont", 16),
                fgcolor = Blitbuffer.COLOR_DARK_GRAY,
                max_width = cand_area_w - Screen:scaleBySize(6),
                padding = 0,
            },
        }
        cur_x = cur_x + cand_area_w
    else
        local n_cands = #slice
        local slot_w = math.floor(cand_area_w / n_cands)
        for i = 1, n_cands do
            local c = slice[i]
            local w_cur = (i == n_cands) and (cand_area_w - slot_w * (n_cands - 1)) or slot_w
            local is_primary = (i == 1 and cur_page == 1 and not is_assoc)
            local font_sz = (#c.text >= 9) and 19 or 24 -- >=3 CJK chars (~9 bytes) -> 19, 1-2 chars -> 24
            row_items[#row_items + 1] = FrameContainer:new{
                bordersize = Size.border.thin,
                color = is_primary and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_GRAY_D,
                background = Blitbuffer.COLOR_WHITE,
                margin = 0,
                padding = 0,
                CenterContainer:new{
                    dimen = Geom:new{ w = w_cur - Size.border.thin * 2, h = inner_h - Size.border.thin * 2 },
                    TextWidget:new{
                        text = c.text,
                        face = Font:getFace("cfont", font_sz),
                        bold = is_primary,
                        fgcolor = Blitbuffer.COLOR_BLACK,
                        max_width = w_cur - Screen:scaleBySize(6),
                        padding = 0,
                    },
                },
            }
            self._hit_slots[#self._hit_slots + 1] = {
                x0 = cur_x,
                x1 = cur_x + w_cur,
                action = "select",
                abs_idx = c.abs_idx,
            }
            cur_x = cur_x + w_cur
        end
    end

    -- 3. Right pagination & clear buttons
    local function addCtrlBtn(label, enabled, action_name)
        row_items[#row_items + 1] = FrameContainer:new{
            bordersize = Size.border.thin,
            color = Blitbuffer.COLOR_GRAY_B,
            background = enabled and Blitbuffer.COLOR_WHITE or Blitbuffer.COLOR_GRAY_E,
            margin = 0,
            padding = 0,
            CenterContainer:new{
                dimen = Geom:new{ w = ctrl_btn_w - Size.border.thin * 2, h = inner_h - Size.border.thin * 2 },
                TextWidget:new{
                    text = label,
                    face = Font:getFace("cfont", 20),
                    bold = enabled,
                    fgcolor = enabled and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_GRAY,
                    padding = 0,
                },
            },
        }
        if enabled then
            self._hit_slots[#self._hit_slots + 1] = {
                x0 = cur_x,
                x1 = cur_x + ctrl_btn_w,
                action = action_name,
            }
        end
        cur_x = cur_x + ctrl_btn_w
    end

    if show_nav then
        addCtrlBtn("‹", cur_page > 1, "prev_page")
        addCtrlBtn("›", cur_page < total_pages, "next_page")
    end
    if show_clear then
        addCtrlBtn("✕", true, "clear")
    end

    self[1] = FrameContainer:new{
        dimen = Geom:new{ w = w, h = h },
        bordersize = border,
        color = Blitbuffer.COLOR_BLACK,
        background = Blitbuffer.COLOR_WHITE,
        margin = 0,
        padding = 0,
        allow_mirroring = false,
        HorizontalGroup:new(row_items),
    }
    return was_active, true
end

function CandidateBar:refresh()
    local was_active, now_active = self:rebuildContent()
    if now_active then
        if self.dimen and self.dimen.y and self.dimen.y > 0 and UIManager.widgetRepaint then
            UIManager:widgetRepaint(self, self.dimen.x, self.dimen.y)
            UIManager:setDirty(nil, "ui", self.dimen)
        elseif self.keyboard then
            UIManager:setDirty(self.keyboard, "ui")
        else
            UIManager:setDirty(self, "ui")
        end
    elseif was_active then
        -- Bar just became idle/hidden: ask underlying widgets to repaint ONLY this strip cleanly
        UIManager:setDirty("all", "ui", self.dimen)
    end
end

function CandidateBar:onTapCandidateBar(arg, ges)
    -- Pass taps straight through when bar is hidden/idle
    if not self._active then return false end
    if not ges or not ges.pos then return false end
    local rx = ges.pos.x - (self.dimen.x or 0)
    for _, slot in ipairs(self._hit_slots) do
        if rx >= slot.x0 and rx <= slot.x1 then
            if slot.action == "select" and self.engine then
                local text = self.engine:selectCandidate(slot.abs_idx)
                self:refresh()
                if text and text ~= "" and self.on_commit then
                    self.on_commit(text)
                end
                return true
            elseif slot.action == "prev_page" and self.engine then
                if self.engine:prevPage() then
                    self:refresh()
                end
                return true
            elseif slot.action == "next_page" and self.engine then
                if self.engine:nextPage() then
                    self:refresh()
                end
                return true
            elseif slot.action == "clear" and self.engine then
                self.engine:clear()
                self:refresh()
                if self.on_clear then self.on_clear() end
                return true
            end
        end
    end
    return true -- consume tap inside active candidate bar so it never leaks to underlying dialog
end

return CandidateBar
