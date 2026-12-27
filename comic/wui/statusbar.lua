-- 顶部状态栏（按参考截图 1072×1448 @1264×1680 设计基准逐项对齐）：
--   白底高 77（无底部分隔线）、左上时间 38 @ (51,17)、
--   右上电量百分比 37 @ y=19 + KOReader 风格电池符号（nerdfonts symbols，与 KOReader 状态栏同款）+ Wi-Fi 图标 36（nerdfonts symbols），
--   中央下拉箭头 ∨（矢量 SVG 68×30 @ y=27；仅收起态显示，展开态由面板底部 ∧ 提示收起）。
-- 全部坐标/字号按微读 1264×1680 设计像素书写（与 Layout.WX 绘制空间配套），不改用 Legado 的 1072 基准。
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local lfs = require("libs/libkoreader-lfs")

local Canvas = require("comic/wui/canvas")
local Layout = require("comic/wui/layout")
local Theme = require("comic/wui/theme")

local StatusBar = {}

StatusBar.HEIGHT = 77          -- 状态栏高度（design 1264 基准，无底部分隔线）
local PAD_X = 51
local TIME_X = 53
local TEXT_TOP = 17
local PCT_TOP = 19
local ICON_TOP = 20
local TEXT_PX = 38
local PCT_PX = 37
local ICON_PX = 38
local BAT_PX = 35               -- KOReader 电池符号字号（略放大，墨迹约 17×29，视觉与 Wi‑Fi 协调）
local BAT_TOP = 21              -- 垂直居中到状态栏右侧图标行
local GAP_PCT_BAT = 4            -- 电池符号右侧留白（含字形留白后视觉间距约 10）
local GAP_BAT_WIFI = 8
local BORDER_GRAY = Blitbuffer.Color8(214)
StatusBar.BAT_PX = BAT_PX

local function T(wx, x, y, text, weight, px, color, max_w, align)
    return Canvas.text(x, y, text, weight or Theme.REGULAR, px, color or Theme.BLACK, max_w, align, wx)
end


-- 电量 / 充电 / 已充满 / Wi-Fi 开关（均 pcall 保护，取不到时退化为 0% / 未连接）
function StatusBar.statusInfo()
    local powerd
    local okp, p = pcall(function() return Device:getPowerDevice() end)
    if okp then powerd = p end
    local percent, charging, charged = nil, false, false
    if powerd then
        local ok, v = pcall(powerd.getCapacity, powerd)
        if ok then percent = v end
        local okc, c = pcall(powerd.isCharging, powerd)
        if okc then charging = c and true or false end
        local okd, d = pcall(powerd.isCharged, powerd)
        if okd then charged = d and true or false end
    end
    local okw, wifi_on = pcall(function() return lfs.attributes("/sys/class/net/wlan0", "mode") ~= nil end)
    if not okw then wifi_on = false end
    return percent, charging, charged, wifi_on
end

-- 顶部中央下拉箭头的点击判定（微读设计坐标：y ∈ [0,77) 且 x ∈ [VW/2-90, VW/2+90] = [542,722]）
function StatusBar.inArrow(pos)
    local cx = math.floor(Layout.WVW / 2)
    return pos ~= nil and pos.y >= 0 and pos.y < StatusBar.HEIGHT
        and pos.x >= cx - 90 and pos.x <= cx + 90
end

-- expanded == true 时不画顶部箭头（展开后由面板底部 ∧ 提示收起）
function StatusBar.ops(expanded)
    local wx = Layout.WX
    local W = Layout.WVW
    local ops = { { "rect", 0, 0, W, StatusBar.HEIGHT, Theme.WHITE } }
    table.insert(ops, T(wx, TIME_X, TEXT_TOP, os.date("%H:%M"), Theme.REGULAR, TEXT_PX, Theme.BLACK))
    local percent, charging, charged, wifi_on = StatusBar.statusInfo()
    local right = W - PAD_X
    local pct = tostring(math.floor(tonumber(percent) or 0)) .. "%"
    local pct_w = Canvas.textWidth(pct, Theme.REGULAR, PCT_PX, wx)
    table.insert(ops, T(wx, right, PCT_TOP, pct, Theme.REGULAR, PCT_PX, Theme.BLACK, nil, "right"))
    -- 电池：直接使用 KOReader 的电池符号（getBatterySymbol 同款：百分比档位 / 充电 / 已充满）
    local bsym = Theme.batteryGlyph(percent, charging, charged)
    local bat_w = Canvas.textWidth(bsym, Theme.STATUS, BAT_PX, wx)
    local bat_right = right - pct_w - GAP_PCT_BAT
    table.insert(ops, T(wx, bat_right, BAT_TOP, bsym, Theme.STATUS, BAT_PX, Theme.BLACK, nil, "right"))
    table.insert(ops, T(wx, bat_right - bat_w - GAP_BAT_WIFI, ICON_TOP,
        wifi_on and Theme.STATUS_WIFI_ON or Theme.STATUS_WIFI_OFF, Theme.STATUS, ICON_PX, Theme.BLACK, nil, "right"))
    if not expanded then
        -- 画框 68×30（viewBox 44:20 缩放 1.5 倍），在 77 高状态栏内视觉居中（盒 y=27）
        table.insert(ops, { "image", math.floor(W / 2) - 34, 27, Theme.res("icon_chevron_down.svg"), 68, 30 })
    end
    return ops
end

StatusBar.TEXT_PX = TEXT_PX
StatusBar.PCT_PX = PCT_PX
StatusBar.ICON_PX = ICON_PX

return StatusBar