-- 底部导航栏（Kindle-Legado 规范 §1）：固定三栏「书架 / 阅读统计 / 设置」，等宽平分屏宽。
-- 高 104u；背景白、顶部 1px 分隔线灰度 205；选中项为 18u 圆角浅灰块（灰度 225）；
-- 图标 40u + 间距 12u + 文字 44u，整体水平居中；三栏尺寸一致，不因选中放大。
local Layout = require("comic/wui/layout")
local Theme = require("comic/wui/theme")
local Canvas = require("comic/wui/canvas")

local BottomBar = {}
BottomBar.HEIGHT = 104

local TABS = { "shelf", "stats", "settings" }
local LABELS = { shelf = "书架", stats = "阅读统计", settings = "设置" }
local ICONS = { shelf = "tab_books", stats = "tab_stats", settings = "tab_gear" }

local INSET_X, INSET_Y = 16, 14
local RADIUS = 18
local ICON = 40
-- 中文字形的实际墨迹比 Canvas.text 的 ink_top 估算低约 4u；图标同步下移才与文字视觉齐平
local ICON_DY = 4
local GAP = 12
local FONT = 44
local LINE_H = FONT * Theme.INK_ASCENT

function BottomBar.top(height)
    return Layout.VH - (height or BottomBar.HEIGHT)
end

function BottomBar.ops(tab, height)
    local h = height or BottomBar.HEIGHT
    local y0 = BottomBar.top(h)
    local w = Layout.VW
    local tab_w = w / #TABS
    local ops = {
        { "rect", 0, y0, w, h, Theme.WHITE },
        { "hline", 0, y0, w, 1, Theme.G.NAV_LINE },
    }
    for i, name in ipairs(TABS) do
        local active = (name == tab)
        local x0 = (i - 1) * tab_w
        if active then
            table.insert(ops, { "rrect", x0 + INSET_X, y0 + INSET_Y, tab_w - 2 * INSET_X, h - 2 * INSET_Y,
                Theme.G.TAB_ACTIVE, RADIUS })
        end
        local text_w = Canvas.textWidth(LABELS[name], Theme.REGULAR, FONT)
        local total = ICON + GAP + text_w
        local sx = x0 + math.floor((tab_w - total) / 2)
        table.insert(ops, { "image", sx, y0 + math.floor((h - ICON) / 2) + ICON_DY,
            Theme.res(ICONS[name] .. ".svg"), ICON, ICON })
        table.insert(ops, Canvas.text(sx + ICON + GAP, y0 + math.floor((h - LINE_H) / 2), LABELS[name],
            Theme.REGULAR, FONT, Theme.BLACK))
    end
    return ops
end

function BottomBar.hit(pos, height)
    local y0 = BottomBar.top(height)
    if not pos or pos.y < y0 then return nil end
    local tab_w = Layout.VW / #TABS
    local idx = math.floor(pos.x / tab_w) + 1
    return TABS[idx] or "bar"
end

BottomBar.tabs = TABS
BottomBar.labels = LABELS

return BottomBar