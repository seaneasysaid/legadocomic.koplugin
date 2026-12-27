-- 顶部下拉快捷面板（按参考截图 1072×1448 @1264×1680 设计基准逐项对齐）：
--   浅灰(#F7F7F7)浮层里放一张白色大圆角卡片，左 40 / 右 40（宽 1184）/ 上 96，行高 232；
--   Wi-Fi 行（线性 Wi-Fi 图标 + “Wi-Fi” + 浅灰无框网络胶囊「246 ›」+ 黑胶囊开关）、
--   亮度行（太阳图标 + “亮度” + 细滑轨（黑填充 + 白圆滑块）+ 浅灰胶囊步进器「−｜数值｜+」）、
--   （支持冷暖光机型）同款色温行；卡片下方浅灰居中细 ∧，浮层底 2px 灰线收口，下方页面不变暗。
-- 全部坐标/字号按微读 1264×1680 设计像素书写（Layout.WX 绘制空间）；以实例形式内嵌首页最上层，
-- 由 comic/home.lua 负责绘制（ops）与触摸转发（onTap / onHold / onHoldPan / onHoldRelease）。
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local UIManager = require("ui/uimanager")

local Canvas = require("comic/wui/canvas")
local Layout = require("comic/wui/layout")
local StatusBar = require("comic/wui/statusbar")
local Theme = require("comic/wui/theme")
local WiFiPick = require("comic/wui/wifipick")

local function gray(v) return Blitbuffer.Color8(v) end

-- 设计基准（1264×1680；参考截图 1072×1448 × 1264/1072 换算，均为整数设计值）
local LAYOUT = {
    CARD_X = 41, CARD_Y = 96, CARD_W = 1181, CARD_R = 24, ROW_H = 232,
    DIV_X = 71, DIV_W = 1121,
    -- Wi-Fi 行
    WIFI_ICON_X = 76, WIFI_ICON_Y_OFF = -18, WIFI_ICON_W = 48, WIFI_ICON_H = 37,
    LABEL_X = 150, LABEL_TOP_OFF = -20, WIFI_LABEL_PX = 38,
    ROW_LABEL_X = 152, ROW_LABEL_TOP_OFF = -16, ROW_LABEL_PX = 35,
    LABEL_PX = 38,
    CAP_H = 72, CAP_R = 14, CAP_RIGHT_GAP = 64, CAP_TEXT_PAD = 34,
    CAP_TEXT_PX = 39, CAP_TEXT_TOP_OFF = -21,
    CAP_ARROW_W = 20, CAP_ARROW_H = 30, CAP_ARROW_RIGHT_PAD = 43, CAP_ARROW_TOP_OFF = -15,
    CAP_MIN_W = 170, CAP_MAX_W = 404, CAP_EXTRA_W = 104,
    SW_X = 1070, SW_W = 122, SW_H = 60, SW_R = 30, SW_TOP_OFF = -31,
    SW_KNOB_R = 22, SW_KNOB_INSET = 8, SW_KNOB_R_OFF = 18,
    -- 滑轨行（亮度 / 色温）
    ICON_X = 76, ICON_W = 50, ICON_H = 50,
    TRACK_X0 = 306, TRACK_X1 = 810, TRACK_H = 10, KNOB_R = 17, KNOB_INNER_R = 14.5,
    STEP_X = 854, STEP_W = 339, STEP_H = 70, STEP_R = 35,
    VAL_X = 967, VAL_W = 112, VAL_H = 59, VAL_R = 12, VAL_TOP_OFF = -29,
    VAL_TEXT_PX = 40, VAL_TEXT_TOP_OFF = -21,
    MINUS_X = 901, MINUS_W = 18, PLUS_CX = 1136, PLUS_LEN = 18, GLYPH_H = 3,
    -- 浮层收口
    SHEET_GAP = 74, SHEET_BORDER_H = 2, GRAB_W = 50, GRAB_H = 16, GRAB_CENTER_OFF = 39,
}
local COLORS = {
    SHEET = gray(247), CARD = Theme.WHITE, DIVIDER = gray(221),
    CAPSULE = gray(238), STEPPER = gray(234), TRACK = gray(211), SHEET_LINE = gray(182),
}

local QuickPanel = {}
QuickPanel.__index = QuickPanel
QuickPanel.LAYOUT = LAYOUT
QuickPanel.COLORS = COLORS

-- 单测钩子（默认走真实 os.execute / os.remove）
QuickPanel._exec = nil    -- function(cmd) end
QuickPanel._remove = nil  -- function(path) end

local function exec(cmd)
    if QuickPanel._exec then return QuickPanel._exec(cmd) end
    if type(os.execute) == "function" then pcall(os.execute, cmd) end
end

local function removeFile(path)
    if QuickPanel._remove then return QuickPanel._remove(path) end
    if type(os.remove) == "function" then pcall(os.remove, path) end
end

local function inside(pos, r)
    return r ~= nil and pos ~= nil and pos.x >= r.x and pos.x <= r.x + r.w and pos.y >= r.y and pos.y <= r.y + r.h
end

local function T(wx, x, y, text, weight, px, color, max_w, align)
    return Canvas.text(x, y, text, weight or Theme.REGULAR, px, color or Theme.BLACK, max_w, align, wx)
end

local function controlPower()
    local ok, powerd = pcall(function() return Device:getPowerDevice() end)
    if not ok or type(powerd) ~= "table" then return false, nil end
    local okf, has = pcall(function() return Device:hasFrontlight() end)
    if not okf or not has then return false, nil end
    if type(powerd.frontlightIntensity) ~= "function" or type(powerd.setIntensity) ~= "function" then
        return false, nil
    end
    return true, powerd
end

local function warmthSupported(powerd)
    if type(powerd) ~= "table" then return false end
    local ok, has = pcall(function() return Device:hasNaturalLight() end)
    if not ok or not has then return false end
    if type(powerd.frontlightWarmth) ~= "function" or type(powerd.setWarmth) ~= "function" then return false end
    return (tonumber(powerd.fl_warmth_max) or 10) > (tonumber(powerd.fl_warmth_min) or 0)
end

-- 开关：120×60 胶囊，白色圆形滑块 r24 在右（开）/ 黑描边胶囊 + 黑圆滑块在左（关）
local function switchOps(ops, x, y, on)
    local w, h, r = LAYOUT.SW_W, LAYOUT.SW_H, LAYOUT.SW_R
    if on then
        table.insert(ops, { "rrect", x, y, w, h, Theme.BLACK, r })
        table.insert(ops, { "disc", x + w - LAYOUT.SW_KNOB_INSET - LAYOUT.SW_KNOB_R, y + h / 2, LAYOUT.SW_KNOB_R, Theme.WHITE })
    else
        table.insert(ops, { "frame", x, y, w, h, 2, Theme.BLACK, r })
        table.insert(ops, { "disc", x + LAYOUT.SW_KNOB_INSET + LAYOUT.SW_KNOB_R_OFF, y + h / 2, LAYOUT.SW_KNOB_R_OFF, Theme.BLACK })
    end
end

-- 滑轨行：图标 + 标题 + 细滑轨 + 胶囊步进器「−｜数值｜+」
local function drawSliderRow(ops, wx, cy, kind, label, icon_file, v, lo, hi)
    table.insert(ops, { "image", LAYOUT.ICON_X, cy - LAYOUT.ICON_H / 2, Theme.res(icon_file), LAYOUT.ICON_W, LAYOUT.ICON_H })
    table.insert(ops, T(wx, LAYOUT.ROW_LABEL_X, cy + LAYOUT.ROW_LABEL_TOP_OFF, label, Theme.BOLD, LAYOUT.ROW_LABEL_PX))

    -- 滑轨：灰底轨 + 黑填充 + 白圆滑块（黑描边）
    local x0, x1 = LAYOUT.TRACK_X0, LAYOUT.TRACK_X1
    local ratio = (hi > lo) and ((v - lo) / (hi - lo)) or 0
    ratio = math.max(0, math.min(1, ratio))
    local knob_cx = x0 + math.floor((x1 - x0) * ratio + 0.5)
    local ty = cy - LAYOUT.TRACK_H / 2
    table.insert(ops, { "rrect", x0, ty, x1 - x0, LAYOUT.TRACK_H, COLORS.TRACK, math.floor(LAYOUT.TRACK_H / 2) })
    if knob_cx > x0 then
        table.insert(ops, { "rrect", x0, ty, knob_cx - x0, LAYOUT.TRACK_H, Theme.BLACK, math.floor(LAYOUT.TRACK_H / 2) })
    end
    table.insert(ops, { "disc", knob_cx, cy, LAYOUT.KNOB_R, Theme.BLACK })
    table.insert(ops, { "disc", knob_cx, cy, LAYOUT.KNOB_INNER_R, Theme.WHITE })

    -- 胶囊步进器：− 白色数值框 +
    local sy = cy - LAYOUT.STEP_H / 2
    table.insert(ops, { "rrect", LAYOUT.STEP_X, sy, LAYOUT.STEP_W, LAYOUT.STEP_H, COLORS.STEPPER, LAYOUT.STEP_R })
    table.insert(ops, { "rrect", LAYOUT.VAL_X, cy + LAYOUT.VAL_TOP_OFF, LAYOUT.VAL_W, LAYOUT.VAL_H, Theme.WHITE, LAYOUT.VAL_R })
    table.insert(ops, { "rect", LAYOUT.MINUS_X, cy - 1, LAYOUT.MINUS_W, LAYOUT.GLYPH_H, Theme.BLACK })
    local len = LAYOUT.PLUS_LEN
    table.insert(ops, { "rect", LAYOUT.PLUS_CX - math.floor(len / 2), cy - 1, len, LAYOUT.GLYPH_H, Theme.BLACK })
    table.insert(ops, { "rect", LAYOUT.PLUS_CX - 1, cy - math.floor(len / 2), LAYOUT.GLYPH_H, len, Theme.BLACK })
    table.insert(ops, T(wx, LAYOUT.VAL_X + LAYOUT.VAL_W / 2, cy + LAYOUT.VAL_TEXT_TOP_OFF,
        tostring(math.floor(v + 0.5)), Theme.REGULAR, LAYOUT.VAL_TEXT_PX, Theme.BLACK, nil, "center"))

    local val_x, val_w = LAYOUT.VAL_X, LAYOUT.VAL_W
    return {
        kind = kind, lo = lo, hi = hi, cy = cy, knob_cx = knob_cx,
        hit_y0 = sy, hit_y1 = sy + LAYOUT.STEP_H,
        x0 = x0, x1 = x1,
        minus_rect = { x = LAYOUT.STEP_X, y = sy, w = val_x - LAYOUT.STEP_X, h = LAYOUT.STEP_H },
        plus_rect = { x = val_x + val_w, y = sy, w = LAYOUT.STEP_X + LAYOUT.STEP_W - (val_x + val_w), h = LAYOUT.STEP_H },
    }
end

-- opts: on_dirty(mode)（首页重绘）；其余字段可选
function QuickPanel.new(opts)
    opts = opts or {}
    local self = setmetatable(opts, QuickPanel)
    self.expanded = false
    self.closed = false
    self._ops = {}
    self.light_row = nil
    self.warm_row = nil
    self.light_preview = nil
    self.warm_preview = nil
    self.drag_row = nil
    local has_light, powerd = controlPower()
    self.has_light = has_light
    self.powerd = powerd
    self.has_warmth = has_light and warmthSupported(powerd) or false
    self.wifi_on, self.ssid = WiFiPick.statusInfo()
    self:rebuild()
    return self
end

function QuickPanel:isOpen()
    return self.expanded == true
end

function QuickPanel:_dirty(mode)
    if self.on_dirty then self.on_dirty(mode or "ui") end
end

function QuickPanel:syncWifi()
    local on, ssid = WiFiPick.statusInfo()
    self.wifi_on = on
    self.ssid = ssid
end

function QuickPanel:show()
    self.expanded = true
    self:syncWifi()
    self:rebuild()
    self:scheduleWifiSync()
    self:_dirty("ui")
end

function QuickPanel:close()
    self.expanded = false
    self.drag_row = nil
    self:_dirty("ui")
end

-- 开启后延迟两次刷新 Wi-Fi 状态（开关刚切换时 wlan0 可能尚未就绪）
function QuickPanel:scheduleWifiSync()
    if type(UIManager.scheduleIn) ~= "function" then return end
    local function sync()
        -- 面板已关闭 / 已销毁就不要再重建和刷首页
        if self.closed or not self.expanded then return end
        self:syncWifi()
        self:rebuild()
        self:_dirty("ui")
    end
    pcall(function() UIManager:scheduleIn(4, sync) end)
    pcall(function() UIManager:scheduleIn(11, sync) end)
end

function QuickPanel:brightness()
    if self.light_preview ~= nil then return self.light_preview end
    if self.has_light then
        local ok, v = pcall(self.powerd.frontlightIntensity, self.powerd)
        if ok and type(v) == "number" then
            return math.max(self.wlo, math.min(self.whi, v))
        end
    end
    return self.wlo or 0
end

function QuickPanel:warmth()
    if self.warm_preview ~= nil then return self.warm_preview end
    if self.has_warmth then
        local ok, v = pcall(self.powerd.frontlightWarmth, self.powerd)
        if ok and type(v) == "number" then
            local native = v
            if type(self.powerd.toNativeWarmth) == "function" then
                local ok2, n = pcall(self.powerd.toNativeWarmth, self.powerd, v)
                if ok2 and type(n) == "number" then native = n end
            else
                native = math.floor(v * self.whi / 100 + 0.5)
            end
            return math.max(self.wlo_w, math.min(self.whi_w, native))
        end
    end
    return self.wlo_w or 0
end

function QuickPanel:setBrightness(v)
    if not self.has_light then return end
    local lo, hi = self.wlo, self.whi
    v = math.max(lo, math.min(hi, math.floor(v + 0.5)))
    self.light_preview = nil
    pcall(self.powerd.setIntensity, self.powerd, v)
end

function QuickPanel:setWarmth(native)
    if not self.has_warmth then return end
    local n = math.max(self.wlo_w, math.min(self.whi_w, math.floor(native + 0.5)))
    local ko = n * 100 / math.max(1, self.whi_w)
    if type(self.powerd.fromNativeWarmth) == "function" then
        local ok, v = pcall(self.powerd.fromNativeWarmth, self.powerd, n)
        if ok and type(v) == "number" then ko = v end
    end
    self.warm_preview = nil
    pcall(self.powerd.setWarmth, self.powerd, ko)
end

local function sliderValueAt(row, x)
    return math.max(0, math.min(1, (x - row.x0) / math.max(1, row.x1 - row.x0)))
end

function QuickPanel:rebuild()
    local wx = Layout.WX
    local top = StatusBar.HEIGHT
    local W = Layout.WVW
    if self.has_light then
        self.wlo = tonumber(self.powerd.fl_min) or 0
        self.whi = tonumber(self.powerd.fl_max) or 24
    end
    if self.has_warmth then
        self.wlo_w = tonumber(self.powerd.fl_warmth_min) or 0
        self.whi_w = tonumber(self.powerd.fl_warmth_max) or 10
    end
    local on = self.wifi_on and true or false
    local ssid = self.ssid or ""

    local nrows = 1 + (self.has_light and 1 or 0) + (self.has_warmth and 1 or 0)
    local card_h = LAYOUT.ROW_H * nrows
    local card_bottom = LAYOUT.CARD_Y + card_h
    local sheet_bottom = card_bottom + LAYOUT.SHEET_GAP
    local total_bottom = sheet_bottom + LAYOUT.SHEET_BORDER_H
    self.panel_bottom = card_bottom          -- 卡片下沿：点击其下（收起条/灰边/页面）均收起
    self.sheet_bottom = sheet_bottom
    self.total_bottom = total_bottom

    local ops = {}
    -- 浅灰浮层（只盖到浮层底线，下方页面保持原样、不再 lighten）+ 2px 收口线
    table.insert(ops, { "rect", 0, top, W, sheet_bottom - top, COLORS.SHEET })
    table.insert(ops, { "hline", 0, sheet_bottom, W, LAYOUT.SHEET_BORDER_H, COLORS.SHEET_LINE })
    -- 白色大圆角卡片
    table.insert(ops, { "rrect", LAYOUT.CARD_X, LAYOUT.CARD_Y, LAYOUT.CARD_W, card_h, COLORS.CARD, LAYOUT.CARD_R })
    for i = 1, nrows - 1 do
        table.insert(ops, { "hline", LAYOUT.DIV_X, LAYOUT.CARD_Y + LAYOUT.ROW_H * i, LAYOUT.DIV_W, 1, COLORS.DIVIDER })
    end

    -- ===== 第 1 行：Wi-Fi =====
    local cy = LAYOUT.CARD_Y + math.floor(LAYOUT.ROW_H / 2)
    table.insert(ops, { "image", LAYOUT.WIFI_ICON_X, cy + LAYOUT.WIFI_ICON_Y_OFF, Theme.res("icon_wifi_line.svg"),
        LAYOUT.WIFI_ICON_W, LAYOUT.WIFI_ICON_H })
    table.insert(ops, T(wx, LAYOUT.LABEL_X, cy + LAYOUT.LABEL_TOP_OFF, "Wi-Fi", Theme.BOLD, LAYOUT.WIFI_LABEL_PX))

    local label_text = (on and ssid ~= "") and ssid or (on and "已连接" or "未连接")
    local tw = Canvas.textWidth(label_text, Theme.REGULAR, LAYOUT.CAP_TEXT_PX, wx)
    local cap_w = math.max(LAYOUT.CAP_MIN_W, math.min(LAYOUT.CAP_MAX_W, math.ceil(tw) + LAYOUT.CAP_EXTRA_W))
    local cap_x = LAYOUT.SW_X - LAYOUT.CAP_RIGHT_GAP - cap_w
    local cap_y = cy - math.floor(LAYOUT.CAP_H / 2) - 1
    table.insert(ops, { "rrect", cap_x, cap_y, cap_w, LAYOUT.CAP_H, COLORS.CAPSULE, LAYOUT.CAP_R })
    table.insert(ops, T(wx, cap_x + LAYOUT.CAP_TEXT_PAD, cy + LAYOUT.CAP_TEXT_TOP_OFF, label_text,
        Theme.REGULAR, LAYOUT.CAP_TEXT_PX, Theme.BLACK, cap_w - LAYOUT.CAP_TEXT_PAD - LAYOUT.CAP_ARROW_RIGHT_PAD - 8))
    table.insert(ops, { "image", cap_x + cap_w - LAYOUT.CAP_ARROW_RIGHT_PAD, cy + LAYOUT.CAP_ARROW_TOP_OFF,
        Theme.res("icon_chevron_right.svg"), LAYOUT.CAP_ARROW_W, LAYOUT.CAP_ARROW_H })
    self.ssid_rect = { x = cap_x - 6, y = cap_y - 6, w = cap_w + 12, h = LAYOUT.CAP_H + 12 }

    local sw_y = cy + LAYOUT.SW_TOP_OFF
    switchOps(ops, LAYOUT.SW_X, sw_y, on)
    self.switch_rect = { x = LAYOUT.SW_X - 12, y = sw_y - 10, w = LAYOUT.SW_W + 24, h = LAYOUT.SW_H + 20 }

    -- ===== 第 2 行：亮度（无前光机型无此行）=====
    local row_idx = 1
    if self.has_light then
        row_idx = row_idx + 1
        local row_cy = LAYOUT.CARD_Y + LAYOUT.ROW_H * (row_idx - 1) + math.floor(LAYOUT.ROW_H / 2)
        local v = self:brightness()
        local row = drawSliderRow(ops, wx, row_cy, "light", "亮度", "icon_sun.svg", v, self.wlo, self.whi)
        row.lo, row.hi = self.wlo, self.whi
        self.light_row = row
    else
        self.light_row = nil
    end
    -- ===== 第 3 行：色温（仅冷暖光机型）=====
    if self.has_warmth then
        row_idx = row_idx + 1
        local row_cy = LAYOUT.CARD_Y + LAYOUT.ROW_H * (row_idx - 1) + math.floor(LAYOUT.ROW_H / 2)
        local wv = self:warmth()
        local row = drawSliderRow(ops, wx, row_cy, "warmth", "色温", "icon_contrast.svg", wv, self.wlo_w, self.whi_w)
        row.lo, row.hi = self.wlo_w, self.whi_w
        self.warm_row = row
    else
        self.warm_row = nil
    end

    -- ===== 底部收起条：浅灰区居中细 ∧ =====
    local grab_cy = card_bottom + LAYOUT.GRAB_CENTER_OFF
    table.insert(ops, { "image", math.floor(W / 2) - LAYOUT.GRAB_W / 2, grab_cy - LAYOUT.GRAB_H / 2,
        Theme.res("icon_chevron_up_wide.svg"), LAYOUT.GRAB_W, LAYOUT.GRAB_H })
    self._ops = ops
end

function QuickPanel:ops()
    return self._ops
end

-- 滑轨命中区：纵向放宽到整行控件带（±8），横向只限细滑轨本身（x0-16..x1+16）
local function onTrack(pos, row)
    return row ~= nil and pos.y >= row.hit_y0 - 8 and pos.y <= row.hit_y1 + 8
        and pos.x >= row.x0 - 16 and pos.x <= row.x1 + 16
end

function QuickPanel:sliderAt(pos)
    for _, row in ipairs({ self.light_row, self.warm_row }) do
        if onTrack(pos, row) then return row end
    end
    return nil
end

local function rowVal(self, row)
    if row.kind == "light" then return self:brightness() end
    return self:warmth()
end

function QuickPanel:setFromX(row, x)
    local ratio = sliderValueAt(row, x)
    local v = math.floor(row.lo + ratio * (row.hi - row.lo) + 0.5)
    if row.kind == "light" then self.light_preview = v else self.warm_preview = v end
    self:rebuild()
    self:_dirty("fast")
end

function QuickPanel:onHold(pos)
    if not self.expanded then return true end
    local row = self:sliderAt(pos)
    if row then
        self.drag_row = row
        self:setFromX(row, pos.x)
    end
    return true
end

function QuickPanel:onHoldPan(pos)
    if self.expanded and self.drag_row then self:setFromX(self.drag_row, pos.x) end
    return true
end

function QuickPanel:onHoldRelease()
    local row = self.drag_row
    if row then
        self.drag_row = nil
        if row.kind == "light" then
            self:setBrightness(self.light_preview or self:brightness())
        else
            self:setWarmth(self.warm_preview or self:warmth())
        end
        self.light_preview, self.warm_preview = nil, nil
        self:rebuild()
        self:_dirty("ui")
    end
    return true
end

function QuickPanel:toggleWifi()
    local target = not self.wifi_on
    local ko_dir = os.getenv("KOREADER_DIR") or "/mnt/onboard/.adds/koreader"
    if Layout.is_kobo then
        if target then
            exec(string.format("cd %q && ./restore-wifi-async.sh >>/tmp/weread-wifi-manual.log 2>&1 &", ko_dir))
        else
            -- 手动关闭时清掉休眠恢复标记，避免随后休眠唤醒（wifirestore）又把 Wi-Fi 打开
            removeFile("/tmp/weread-wifi-was-on")
            exec(string.format("cd %q && ./disable-wifi.sh >>/tmp/weread-wifi-manual.log 2>&1 &", ko_dir))
        end
    else
        exec(string.format("lipc-set-prop -i com.lab126.wifid enable %d >/dev/null 2>&1", target and 1 or 0))
    end
    self.wifi_on = target
    self:rebuild()
    self:_dirty("ui")
    self:scheduleWifiSync()
end

local function stepRow(self, row, delta)
    local v = rowVal(self, row)
    if row.kind == "light" then self:setBrightness(v + delta) else self:setWarmth(v + delta) end
    self:rebuild()
    self:_dirty("ui")
end

-- 返回动作：nil/"none" = 卡片内空白（不收起）；"close" = 收起；"pick" = 打开选网弹层；
-- 其余（开关 / 步进器 / 滑轨）在内部完成并已通过 on_dirty 重绘。
function QuickPanel:onTap(pos)
    if not self.expanded then return "none" end
    -- 点卡片下方（收起条 / 浮层底边 / 页面）、卡片两侧灰边或顶部状态栏：收起
    if pos.y >= self.panel_bottom or pos.y < StatusBar.HEIGHT then return "close" end
    if pos.x < LAYOUT.CARD_X or pos.x > LAYOUT.CARD_X + LAYOUT.CARD_W then return "close" end
    if inside(pos, self.switch_rect) then
        self:toggleWifi()
        return "changed"
    end
    if inside(pos, self.ssid_rect) then
        return "pick"
    end
    for _, row in ipairs({ self.light_row, self.warm_row }) do
        if row then
            if inside(pos, row.minus_rect) then
                stepRow(self, row, -1)
                return "changed"
            elseif inside(pos, row.plus_rect) then
                stepRow(self, row, 1)
                return "changed"
            elseif onTrack(pos, row) then
                local ratio = sliderValueAt(row, pos.x)
                local v = math.floor(row.lo + ratio * (row.hi - row.lo) + 0.5)
                if row.kind == "light" then self:setBrightness(v) else self:setWarmth(v) end
                self:rebuild()
                self:_dirty("ui")
                return "changed"
            end
        end
    end
    return "none"
end

function QuickPanel:destroy()
    self.closed = true
end

return QuickPanel