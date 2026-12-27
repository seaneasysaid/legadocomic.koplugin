-- 绘制层所需的配色 / 字体 / 资源路径：
--   * 页面层严格按 Kindle-Legado 界面排版规范 §4 §5
--   * 顶部状态栏 / 下拉快捷面板 / 选网弹层按《微信读书_状态栏与下拉菜单规范》§0
local Blitbuffer = require("ffi/blitbuffer")
local Font = require("ui/font")
local Layout = require("comic/wui/layout")

local Theme = {}

local function gray(v)
    if Blitbuffer.Color8 then return Blitbuffer.Color8(v) end
    return v
end

Theme.BLACK = Blitbuffer.COLOR_BLACK
Theme.WHITE = Blitbuffer.COLOR_WHITE

-- 微读状态栏 / 下拉面板用的分隔线灰（规范 §0：Blitbuffer.Color8(187)）
Theme.LINE_GRAY = gray(187)
-- 微读阅读统计页分隔线 / 进度条底轨（《微信读书_阅读统计规范》§0：210 / 228）
Theme.STAT_LINE = gray(210)
Theme.STAT_TRACK = gray(228)

-- 灰度色板（Legado 规范 §5）
Theme.G = {
    BG = gray(255),              -- 页面底色
    RECENT_BG = gray(225),       -- 最近阅读卡片背板（与底部导航选中块 TAB_ACTIVE 同色）
    ROW_BG = gray(243),          -- 设置子页普通行卡片
    BTN_BG = gray(240),          -- 工具栏按钮 / 设置首页卡片
    OP_BG = gray(235),           -- 管理模式操作按钮
    EMPTY = gray(234),           -- 文件夹空缩略图位 / 封面占位
    BACK_BG = gray(231),         -- 设置页返回胶囊
    TAB_ACTIVE = gray(225),      -- 底部导航选中块
    LINE = gray(225),            -- 列表行分隔线
    FOLDER_BG = gray(218),       -- 封面占位深一点的浅灰
    DISABLED_BORDER = gray(216), -- 禁用按钮描边
    PAGER_LINE = gray(215),      -- 分页栏顶部分隔线
    NAV_LINE = gray(205),        -- 底部导航顶部分隔线
    SHADOW = gray(190),          -- 封面阴影
    AUTHOR = gray(81),           -- 作者名 / 分页页码 / 次要信息
    SECONDARY = gray(74),        -- 设置值文字
    INTRO = gray(60),            -- 简介 / 提示
    TOOLBAR_TITLE = gray(47),    -- 藏书统计标题
    ACTIVE_DARK = gray(33),      -- 筛选激活按钮底色
    BACK_TEXT = gray(32),        -- 返回文字 / 分页按钮
    DONE_BG = gray(30),          -- 深色“完成”按钮 / 开关打开
    TAG_DARK = gray(28),         -- 状态角标文字
    PILL_BG = gray(27),          -- “继续阅读”胶囊底色
    TILE_LABEL = gray(24),       -- 设置卡片标签
    ROW_TEXT = gray(23),         -- 设置行名称
    BOOK_TITLE = gray(22),       -- 书名主文字
    PAGE_TITLE = gray(17),       -- 设置页标题
    DISABLED_TEXT = gray(152),   -- 禁用项文字
    DISABLED_BTN = gray(190),    -- 禁用按钮文字
}

Theme.REGULAR = "regular"
Theme.SERIF = "serif"
Theme.MEDIUM = "medium"
Theme.BOLD = "bold"
Theme.INK_ASCENT = 0.86

-- 状态栏图标（Wi-Fi / 电池）用 KOReader 自带的 nerdfonts symbols.ttf（微读规范 §0）
Theme.STATUS = "Status"
-- Wi-Fi 开 / 关两个码位（与 KOReader readerfooter 的图标模式一致：U+ECA8 / U+ECA9）
Theme.STATUS_WIFI_ON = string.char(0xEE, 0xB2, 0xA8)
Theme.STATUS_WIFI_OFF = string.char(0xEE, 0xB2, 0xA9)
-- 电池 11 档 + 充电 + 已充满，码位与 KOReader powerd.lua BasePowerD:getBatterySymbol 一致
local BATTERY_GLYPHS = {
    charged = { 0xEE, 0xB6, 0xA3 }, charging = { 0xEE, 0x9E, 0x83 },
    [100] = { 0xEE, 0x9D, 0xB8 }, [90] = { 0xEE, 0x9E, 0x81 }, [80] = { 0xEE, 0x9E, 0x80 },
    [70] = { 0xEE, 0x9D, 0xBF }, [60] = { 0xEE, 0x9D, 0xBE }, [50] = { 0xEE, 0x9D, 0xBD },
    [40] = { 0xEE, 0x9D, 0xBC }, [30] = { 0xEE, 0x9D, 0xBB }, [20] = { 0xEE, 0x9D, 0xBA },
    [10] = { 0xEE, 0x9D, 0xB9 }, [0] = { 0xEE, 0x9E, 0x82 },
}
local function glyph(b) return string.char(b[1], b[2], b[3]) end

function Theme.batteryGlyph(percent, charging, charged)
    if charged then return glyph(BATTERY_GLYPHS.charged) end
    if charging then return glyph(BATTERY_GLYPHS.charging) end
    percent = tonumber(percent) or 0
    local g = BATTERY_GLYPHS[0]
    for _, th in ipairs{ 100, 90, 80, 70, 60, 50, 40, 30, 20, 10 } do
        if percent >= th then g = BATTERY_GLYPHS[th] break end
    end
    return glyph(g)
end

-- 界面字体全部跟随 KOReader 自身的 UI 字体（KOReader 的「UI font」设置 / ui_font_name）：
--   * KOReader 的 2--ui-font.lua 补丁会按 ui_font_name（本机为 FZQiangKeTiJF 方正强克体简）
--     把 Font.fontmap 的 cfont 映射为所选字体 Regular、tfont 映射为 Bold；
--   * 所以所有文字统一走 KOReader 自己的 cfont（常规）/ tfont（粗体）别名即可，
--     不硬编码任何第三方字体文件名，也不跟随阅读正文字体变化。
-- KOReader 的 Font:getFace 内部还会调 Screen:scaleBySize 按 DPI 放大一遍字号，
-- 这里先按同样的比例反算，保证传给它的值就是最终像素字号。
--   * 页面层（space == nil）：Legado 规范 §0：文字先取 max(28, 设计字号) 再按 Layout.s 缩放，夹 12–96 px。
--   * 微读层（传入 space = Layout.WX）：按规范原字号 × 该层缩放（30 号时间、21/24 号滑块数字等保持原值，
--     不夹 min 28 / 12–96）。
local font_scale
local function fontSize(px, space)
    if not font_scale then
        local Screen = require("device").screen
        local ok, v = pcall(Screen.scaleBySize, Screen, 10000)
        font_scale = (ok and tonumber(v) and tonumber(v) > 0) and (tonumber(v) / 10000) or 1
    end
    local n = tonumber(px) or 28
    local target
    if space then
        target = n * (space.s or 1)
    else
        local design = math.max(28, n)
        target = design * (Layout.s or 1)
        target = math.max(12, math.min(96, target))
    end
    return math.max(1, (target - 0.25) / font_scale)
end

local function getFace(font, size)
    local ok, f = pcall(Font.getFace, Font, font, size)
    if ok and f then return f end
    return nil
end

-- 直接按 KOReader 的「UI font」设置（ui_font_name）解析出 Regular / Bold 字体文件：
-- 与 KOReader 自带补丁 2--ui-font.lua 同口径，但不依赖补丁是否已经改过 Font.fontmap，
-- 保证插件在任何启动顺序/预览脚本下都真实使用用户选的 UI 字体（本机为 FZQiangKeTiJF）。
local ui_font_paths
local function resolveUiFontPaths()
    if ui_font_paths ~= nil then return ui_font_paths or nil end
    ui_font_paths = false
    local ok, res = pcall(function()
        if not G_reader_settings then return nil end
        local name = G_reader_settings:readSetting("ui_font_name")
        if type(name) ~= "string" or name == "" then return nil end
        local FontList = require("fontlist")
        local function norm(s) return (tostring(s):lower():gsub("[%s%-_]", "")) end
        local want = norm(name)
        local reg, bold
        for _, p in ipairs(FontList.fontlist or {}) do
            local base = p:match("([^/\\]+)$") or ""
            local stem = base:gsub("%.[Tt][Tt][Ff]$", "")
            local key, typ = stem:match("^(.*)%-([Rr]egular)$")
            if not key then key, typ = stem:match("^(.*)%-([Bb]old)$") end
            if key and norm(key) == want then
                if typ:lower() == "regular" then reg = p elseif typ:lower() == "bold" then bold = p end
            end
        end
        if reg or bold then return { reg = reg, bold = bold } end
        return nil
    end)
    if ok and type(res) == "table" then ui_font_paths = res end
    return ui_font_paths or nil
end

function Theme.face(weight, px, space)
    local size = fontSize(px, space)
    if weight == Theme.STATUS then
        local f = getFace("nerdfonts/symbols.ttf", size)
        if f then return f end
    end
    local ui = resolveUiFontPaths()
    if weight == Theme.BOLD or weight == Theme.MEDIUM then
        -- 粗体优先用 UI 字体对应的 Bold 文件；取不到再回退 KOReader 的 tfont 别名
        if ui and ui.bold then
            local f = getFace(ui.bold, size)
            if f then return f end
        end
        local f = getFace("tfont", size)
        if f then return f end
    else
        -- 常规优先用 UI 字体对应的 Regular 文件；取不到再回退 KOReader 的 cfont 别名
        if ui and ui.reg then
            local f = getFace(ui.reg, size)
            if f then return f end
        end
    end
    return Font:getFace("cfont", size)
end

local ko_dir = os.getenv("KOREADER_DIR") or "."
local RES_DIR = ko_dir .. "/plugins/legadocomic.koplugin/comic/wui/res/"

function Theme.res(name)
    return RES_DIR .. name
end

function Theme.setUiScale(_) end

return Theme