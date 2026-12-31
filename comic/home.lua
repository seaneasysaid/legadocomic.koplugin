-- Legado 漫画 · 三栏首页（排版按《Kindle-Legado 界面排版规范》）
-- 菜单内容全部沿用本插件现有菜单，只是按 legado 的版式重画：
--   顶部叠加《微信读书_状态栏与下拉菜单规范》的状态栏（时间 / ∨ / Wi-Fi / 电量，高 52）、
--   下拉快捷面板（Wi-Fi 行 / 亮度 / 色温 / 收起条）与选网弹层——这层按 1264×1680 基准单独画，
--   页面内容本身仍从顶部 64u（系统状态栏/控制条预留）之下开始
--   书架：最近阅读卡片（封面 3:4 + 书名/作者/简介 6 行 + 继续阅读胶囊）
--         + 工具条（漫画书架 · N 本 + 刷新）+ 4 列 17:25 封面网格（8 本/页）+ 分页栏（68u）
--   阅读统计：按《微信读书_阅读统计规范》重画（固定头部：标题 + < / > 周期箭头 + 分割线 + 周/月/年/总 标签；
--         内容：概览卡片 + 阅读时长趋势 + 读书排行 + 空态），数据仍来自本地 KOReader statistics.sqlite3
--         （comic/reading_report.lua），整页在微读层 1264×1680 基准空间绘制、内容区可上下滚动
--   设置：「应用设置」3×4 宫格（服务器/预下载/存储与缓存/画面与显示/进度同步/关于/退出应用），
--         子页沿用原菜单项，按 legado 的圆角浅灰行条绘制
--   底栏 86u：书架 / 阅读统计 / 设置
local InputContainer = require("ui/widget/container/inputcontainer")
local GestureRange = require("ui/gesturerange")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local settings = require("comic/settings")
local UIManager = require("ui/uimanager")

local About = require("comic/about")
local CoverCache = require("comic/cover_cache")
local Progress = require("comic/progress")
local Shelf = require("comic/shelf")
local Layout = require("comic/wui/layout")
local Theme = require("comic/wui/theme")
local Canvas = require("comic/wui/canvas")
local BottomBar = require("comic/wui/bottombar")
local StatusBar = require("comic/wui/statusbar")
local QuickPanel = require("comic/wui/quickpanel")
local WiFiPick = require("comic/wui/wifipick")

local G = Theme.G
local WHITE, BLACK = Theme.WHITE, Theme.BLACK
local REGULAR = Theme.REGULAR
local BOLD = Theme.BOLD

local M = InputContainer:extend{
    -- 首页全屏白底: 让 UIManager 跳过下层 widget 的重绘(从 KOReader 主菜单打开时下层是 FileManager)
    covers_fullscreen = true,
    tab = "shelf",
    sub = nil,               -- 设置子页 { title=, build= }
    page = 1,
    period = "week",
    offset = 0,
    stats_scroll = 0,
    _report = nil,
    _cover_files = {},
    _queue = {},
    _queued = {},
    _failed = {},
    _qp = nil,               -- 下拉快捷面板实例（comic/wui/quickpanel.lua）
    wp = nil,                -- 选网弹层实例（comic/wui/wifipick.lua）；nil = 未打开
    closed = false,
}

local TABS = { "shelf", "stats", "settings" }
local TAB_LABELS = { shelf = "书架", stats = "阅读统计", settings = "设置" }

-- ---------- 规范常量（设计像素，1072 基准） ----------
local TOP_RESERVED = 64        -- 顶部系统状态栏/控制条预留
local SIDE = 48                -- 书架 / 设置左右边距
local COL_GAP = 24             -- 网格列间距
local GRID_COLS = 4
local PAGE_SIZE = 8            -- 2 行 × 4 列

-- 最近阅读卡片（§2.2）
local RECENT_TOP_GAP = 20
local RECENT_RADIUS = 28
local RECENT_PAD_Y = 16
local RECENT_PAD_L = 28
local RECENT_PAD_R = 28
local RECENT_TEXT_GAP = 42
local RECENT_BTN_W, RECENT_BTN_H = 206, 58
local RECENT_BTN_GAP = 16
local RECENT_BTN_RADIUS = 14
local RECENT_COMPACT_H = 248

-- 工具条（§2.3）
local TOOLBAR_H = 64
local TOOLBAR_GAP = 20
local TB_BTN_W, TB_BTN_H = 136, 58
local TB_BTN_RADIUS = 13
local TB_ICON = 40
local TB_ICON_GAP = 10

-- 封面网格（§2.4）
local COVER_RADIUS = 8
local COVER_BORDER = 2
local COVER_RATIO_W, COVER_RATIO_H = 17, 25   -- leko 0.68
local COVER_TITLE_GAP = 7
-- 书架页一级文字（工具条「漫画书架 · N 本」/「刷新」/ 上一页下一页）统一 40u：
-- 比底部导航栏（书架 / 阅读统计 / 设置，44u）小一号；
-- 下方封面网格的书名再小一号：36u（行高 40u）
local SHELF_FONT = 40
local COVER_TITLE_LINE = 40
local COVER_TITLE_PX = 36
local COVER_ROW_TAIL = 8
local COVER_SHRINK = 14
local GRID_TOP_GAP = 10

-- 分页栏（§2.7）
local PAGER_H = 72

-- 设置页（§3）
local TITLE_TOP = TOP_RESERVED + 34   -- 98
local TITLE_LINE = 74
local TITLE_FONT = 46
local SET_GRID_TOP = 222              -- 标题行之后 +8u
-- 设置首页：上下排列的卡片列表（左 LOGO/图标 + 右标题/说明），与继续阅读/统计卡片同款浅灰底 225、无描边
local SET_GRID_GAP = 24
local SET_CARD_H = 168
local SET_RADIUS = 24
local SET_BOTTOM_GAP = 24
local TILE_FONT = 44
local TILE_SUB_FONT = 35
local TILE_ICON = 58
local TILE_ICON_TEXT_GAP = 24
local TILE_PAD_X = 36
local TILE_SUB_GAP = 12
local BACK_W, BACK_H, BACK_RADIUS, BACK_FONT = 156, 76, 38, 38
-- 设置子页：与首页/继续阅读同款上下排列卡片（灰225 圆角24 无描边），右侧箭头或开关
local ROW_RADIUS = 24
-- 二级菜单与一级菜单保持同款卡片：同高 168u、同间距 24u、同字号 44/35u
local ROW_H_BASE = SET_CARD_H
local ROW_GAP = SET_GRID_GAP
local ROW_PAD_X = 36
local ROW_FONT = TILE_FONT
local ROW_SUB_FONT = TILE_SUB_FONT
local ROW_SUB_GAP = TILE_SUB_GAP
local ROW_ARROW_FONT = 54

local PERIOD_LABELS = { week = "周", month = "月", year = "年", all = "总" }
local PERIOD_ORDER = { "week", "month", "year", "all" }
local STATS_TITLES = { week = "本周", month = "本月", year = "本年", all = "累计" }
local STATS_CAPTIONS = { week = "本周阅读", month = "本月阅读", year = "本年阅读", all = "累计阅读" }

-- 阅读统计页（《微信读书_阅读统计规范》，全部为 1264×1680 微读层设计坐标）
-- 状态栏改版后高 77（原 52）：统计页头部/内容整体下移 25，保持相对状态栏的原有间距
local ST_SB_EXTRA = 25
local ST_TAB_H = 64
local ST_TAB_SCREEN_Y = 140 + ST_SB_EXTRA      -- 165
local ST_HEADER_BOTTOM = 204 + ST_SB_EXTRA     -- 229（标题 99 / 箭头 88..150 / 分割线 163 / 标签 165..229）
local ST_TITLE_Y = 74 + ST_SB_EXTRA            -- 99
local ST_DIVIDER_Y = 138 + ST_SB_EXTRA         -- 163
local ST_ARROW_Y = 63 + ST_SB_EXTRA            -- 88
local ST_ARROW_W, ST_ARROW_H = 96, 62
local ST_CARD_X = 40
local ST_CARD_PAD = 30
local ST_GAP = 10
local ST_CONTENT_TOP = 73 + ST_SB_EXTRA        -- 98（内容滚动区上沿）
local ST_OV_Y, ST_OV_H = 142 + ST_CONTENT_TOP, 212   -- 240
local ST_CH_H, ST_CHART_H, ST_CHART_TOP_OFF = 318, 190, 70
local ST_RANK_HEAD_H, ST_ROW_H = 70, 70
local ST_RANK_Y = ST_OV_Y + ST_OV_H + ST_GAP + ST_CH_H + ST_GAP   -- 790

local function T(x, y, text, weight, px, color, max_w, align)
    return Canvas.text(x, y, text, weight or REGULAR, px, color or BLACK, max_w, align)
end

-- 微读层空间文字（不夹 min28 字号，24/26 小字按规范原样绘制）
local function TW(x, y, text, weight, px, color, max_w, align)
    return Canvas.text(x, y, text, weight or REGULAR, px, color or BLACK, max_w, align, Layout.WX)
end

local function TWWidth(text, weight, px)
    return Canvas.textWidth(text, weight, px, Layout.WX)
end

-- 《微信读书_阅读统计规范》§0 时长 / 坐标轴 / 省略截断
local function fmtDuration(sec)
    sec = tonumber(sec) or 0
    if sec <= 0 then return "0分钟" end
    if sec < 60 then return "<1分钟" end
    local h = math.floor(sec / 3600)
    local m = math.floor((sec % 3600) / 60)
    if h > 0 then
        if m > 0 then return string.format("%d小时%d分钟", h, m) end
        return string.format("%d小时", h)
    end
    return string.format("%d分钟", m)
end

local function fmtAxis(sec)
    sec = tonumber(sec) or 0
    if sec >= 3600 then
        local h = sec / 3600
        if h >= 10 then return string.format("%d小时", math.floor(h + 0.5)) end
        return string.format("%.1f小时", h)
    end
    if sec >= 60 then return string.format("%d分钟", math.floor(sec / 60 + 0.5)) end
    if sec > 0 then return "<1分钟" end
    return "0"
end

local function fitText(text, weight, px, maxw)
    text = tostring(text or "")
    if maxw <= 0 then return "" end
    if TWWidth(text, weight, px) <= maxw then return text end
    local chars = {}
    for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do chars[#chars + 1] = ch end
    local ell = "…"
    local ellw = TWWidth(ell, weight, px)
    local lo, hi = 0, #chars
    while lo < hi do
        local mid = math.floor((lo + hi + 1) / 2)
        if TWWidth(table.concat(chars, "", 1, mid), weight, px) + ellw <= maxw then
            lo = mid
        else
            hi = mid - 1
        end
    end
    return table.concat(chars, "", 1, lo) .. ell
end

local function pointIn(pos, x, y, w, h)
    return pos.x >= x and pos.x <= x + w and pos.y >= y and pos.y <= y + h
end

local function utf8Code(ch)
    local b1 = ch:byte(1)
    if b1 < 0x80 then return b1 end
    if b1 < 0xE0 then
        return (b1 - 0xC0) * 0x40 + ((ch:byte(2) or 0x80) - 0x80)
    elseif b1 < 0xF0 then
        return (b1 - 0xE0) * 0x1000 + (((ch:byte(2) or 0x80) - 0x80) * 0x40) + ((ch:byte(3) or 0x80) - 0x80)
    end
    return (b1 - 0xF0) * 0x40000 + (((ch:byte(2) or 0x80) - 0x80) * 0x1000)
        + (((ch:byte(3) or 0x80) - 0x80) * 0x40) + ((ch:byte(4) or 0x80) - 0x80)
end

-- UI 字体（FZQiangKeTiJF 等）能正常显示的文字：ASCII、常用标点、CJK、全角、带圈数字等；
-- 过滤 emoji / 零宽字符 / 私用区字符，避免简介里画出方块、问号或类似乱码的占位符号。
local function isTextChar(cp)
    if cp >= 0x20 and cp <= 0x7E then return true end
    if cp >= 0xA0 and cp <= 0x24F then return true end
    if cp >= 0x2000 and cp <= 0x206F then
        if cp == 0x200B or cp == 0x200C or cp == 0x200D or cp == 0x200E or cp == 0x200F
            or (cp >= 0x202A and cp <= 0x202E) or (cp >= 0x2060 and cp <= 0x206F) then return false end
        return true
    end
    if cp >= 0x2190 and cp <= 0x21FF then return true end
    if cp >= 0x2460 and cp <= 0x24FF then return true end
    if cp >= 0x3000 and cp <= 0x303F then return true end
    if cp >= 0x3400 and cp <= 0x9FFF then return true end
    if cp >= 0xF900 and cp <= 0xFAFF then return true end
    if cp >= 0xFF00 and cp <= 0xFFEF then return true end
    return false
end

local function sanitizeChars(text)
    local out = {}
    local prev_space = true
    for ch in tostring(text or ""):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        local cp = utf8Code(ch)
        if cp == 9 or cp == 10 or cp == 13 or cp == 32 or cp == 0x3000 then
            if not prev_space then out[#out + 1] = " "; prev_space = true end
        elseif isTextChar(cp) then
            out[#out + 1] = ch; prev_space = false
        end
    end
    while #out > 0 and out[#out] == " " do table.remove(out) end
    return out
end

-- 按字符（而非字节）换行，超出行数时最后一行截断为「若干完整字 + …」，
-- 绝不切半个 UTF-8 字符（避免末尾出现问号/乱码），并去掉省略号前的空格与句读标点。
local function wrapLines(text, max_chars, max_lines)
    local chars = sanitizeChars(text)
    max_chars = math.max(1, max_chars or 1)
    local out = {}
    local total = #chars
    local i = 1
    while i <= total and #out < max_lines do
        local is_last = (#out + 1 == max_lines)
        if is_last and total > i + max_chars - 1 then
            local take = math.max(0, max_chars - 1)
            local seg = {}
            for k = i, i + take - 1 do
                if chars[k] then seg[#seg + 1] = chars[k] end
            end
            local line = table.concat(seg):gsub("[%s，。；;：:、,%.!?！？~～—…]+$", "")
            out[#out + 1] = line .. "…"
            break
        end
        local seg = {}
        for k = i, math.min(total, i + max_chars - 1) do seg[#seg + 1] = chars[k] end
        out[#out + 1] = table.concat(seg)
        i = i + max_chars
    end
    return out
end

-- 设置行文案「名称: 值」拆成左右两列；值为空时只显示名称（去掉末尾冒号）
local function splitRow(text)
    local s = tostring(text or "")
    local a, b = s:match("^(.-):%s+(.+)$")
    if a and a ~= "" then return a, b end
    a, b = s:match("^(.-)：%s*(.*)$")
    if a and a ~= "" then return a, (b ~= "" and b or nil) end
    a = s:match("^(.-):%s*$")
    if a and a ~= "" then return a, nil end
    return s, nil
end

-- 设置子页卡片文案拆成「标题 + 副文案」：
--   「名称: 值」→ 标题/值；「名称 (说明)」→ 标题/说明；没有则只有标题
local function splitSubCard(text)
    local s = tostring(text or "")
    local a, b = s:match("^(.-):%s+(.+)$")
    if a and a ~= "" then return a, b end
    a, b = s:match("^(.-)：%s*(.*)$")
    if a and a ~= "" then return a, (b ~= "" and b or nil) end
    -- 去掉末尾冒号（如「用户名 (...):」），再按「名称 (说明)」拆标题与副文案
    -- 注意：不能用字节字符类匹配全角括号（UTF-8 续字节会撞上 0xBC/0x88 导致截断乱码），用明文查找
    s = s:gsub(":%s*$", ""):gsub("：%s*$", "")
    local pos = nil
    local p1 = s:find(" (", 1, true)
    if p1 then pos = p1 + 1 end
    local p2 = s:find("（", 1, true)
    if p2 and (not pos or p2 < pos) then pos = p2 end
    if pos and pos > 1 then
        local name = s:sub(1, pos - 1):gsub("%s+$", "")
        local desc = s:sub(pos)
        local tail = desc:sub(-1)
        local tail3 = desc:sub(-3)
        if desc:sub(1, 1) == "(" and tail == ")" then
            desc = desc:sub(2, -2)
        elseif desc:sub(1, 3) == "（" and tail3 == "）" then
            desc = desc:sub(4, -4)
        end
        if name ~= "" and desc ~= "" then return name, desc end
    end
    return s, nil
end
-- 首页当前是否可见（窗口栈里首页之上没有别的窗口；toast 不算遮挡）。
-- KOReader 的 UIManager:setDirty 即使 widget 被别的窗口盖住，也会无条件把 refreshtype
-- 塞进 _refresh_stack；_repaint 会执行「无 widget 重绘但队列有刷新」的请求。
-- 所以首页留在栈底时若继续定时 repaint("ui")，看漫画就会每 30 秒无端局部闪一下。
-- 判「自己在最上面」比只看 covers_fullscreen 更严：Menu(章节列表/自绘菜单) 不设该字段。
-- 无 _window_stack（单测桩 / 离屏渲染）时按可见处理，不影响既有绘制。
function M:isVisible()
    if self.closed then return false end
    local stack = UIManager._window_stack
    if type(stack) ~= "table" or #stack == 0 then return true end
    for i = #stack, 1, -1 do
        local w = stack[i] and stack[i].widget
        if w == self then return true end
        if w and not w.toast then return false end
    end
    return false
end

function M:init()
    self.dimen = self.dimen or require("device").screen:getSize()
    -- 设置子页里的输入/确认弹窗保存后会调 Shelf._cust_reopen(): 首页接管为自画重绘,
    -- 否则改完服务器/缓存上限等, 当前列表里的文字不会刷新。
    self._reopen_fn = function() self:repaint("ui") end
    Layout.refresh()
    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = self.dimen } },
        Swipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
        -- 下拉面板里的亮度 / 色温滑块：按住拖动实时预览，松手提交
        Hold = { GestureRange:new{ ges = "hold", range = self.dimen } },
        HoldPan = { GestureRange:new{ ges = "hold_pan", range = self.dimen } },
        HoldRelease = { GestureRange:new{ ges = "hold_release", range = self.dimen } },
    }
    self.sub = nil
    self.page = 1
    self.period = self.period or "week"
    self.offset = 0
    self.stats_scroll = 0
    self._report = nil
    self._cover_files = {}
    self._queue = {}
    self._queued = {}
    self._failed = {}
    self.closed = false
    self.wp = nil
    self._qp = QuickPanel.new{
        on_dirty = function(mode) self:repaint(mode or "ui") end,
    }
    self.canvas = Canvas:new{ ops = {} }
    -- 微读状态栏 / 下拉快捷面板 / 选网弹层：1264×1680 基准的独立绘制层
    self.wx_canvas = Canvas:new{ ops = {}, space = Layout.WX }
    -- 阅读统计内容（可滚动）：同样在 1264×1680 基准空间，clip 在头部与 86u 底栏之间
    self.stats_canvas = Canvas:new{ ops = {}, space = Layout.WX }
    -- 分钟级刷新状态栏时间；页面关闭后自动停止，被全屏阅读器覆盖时保持调度但不刷屏
    local function tick()
        if self.closed then return end
        if self:isVisible() then self:repaint("ui") end
        UIManager:scheduleIn(30, tick)
    end
    UIManager:scheduleIn(30, tick)
end

-- opts.tab 可指定打开时停在哪一栏（KOReader 二级菜单 漫画书架 / 阅读统计 / 设置 直达）
function M.show(opts)
    local home = M:new{}
    if type(opts) == "table" and opts.tab then home.tab = opts.tab end
    UIManager:show(home)
end

function M:repaint(mode)
    UIManager:setDirty(self, mode or "full")
end

function M:exit()
    self.closed = true
    if self._qp then self._qp:destroy() end
    if Shelf._cust_reopen == self._reopen_fn then Shelf._cust_reopen = nil end
    UIManager:close(self)
end

function M:onCloseWidget()
    self.closed = true
    if self._qp then self._qp:destroy() end
end

-- ================= 封面异步队列 =================
function M:needCover(url)
    if not url or url == "" or self._cover_files[url] or self._failed[url] or self._queued[url] then return end
    self._queued[url] = true
    self._queue[#self._queue + 1] = url
    UIManager:scheduleIn(0.05, function() self:_pumpCoverQueue() end)
end

function M:_pumpCoverQueue()
    -- 退出应用后队列里剩下的定时任务不能再下载(同步 HTTP 会拖住已退到 Nickel 的进程)
    if self.closed then self._queue = {}; return end
    if #self._queue == 0 then return end
    local url = table.remove(self._queue, 1)
    local ok, p = pcall(CoverCache.fetch, url)
    if ok and type(p) == "string" then
        self._cover_files[url] = p
        if self:isVisible() then UIManager:setDirty(self, "ui") end
    else
        self._failed[url] = true
        logger.warn("home: cover failed", url)
    end
    if #self._queue > 0 then
        UIManager:scheduleIn(0.05, function() self:_pumpCoverQueue() end)
    end
end

-- ================= 布局计算（绘制与点击共用，保证坐标一致） =================

-- 书架纵向结构（§2.1）
function M:_shelfMetrics()
    local books = self:books()
    local target = Shelf:resumeTarget()
    local has_recent = target ~= nil and target.book ~= nil
    local main_h = Layout.VH - TOP_RESERVED - BottomBar.HEIGHT - RECENT_TOP_GAP
    -- 4 列固定 30%，上限 1/3（规范 §2.1）
    local ratio = (GRID_COLS <= 3) and 0.24 or (GRID_COLS == 4 and 0.30 or 0.34)
    local rec_h = math.floor(math.min(main_h * ratio, main_h / 3))
    local rec
    if has_recent then
        rec = { x = SIDE, y = TOP_RESERVED + RECENT_TOP_GAP, w = Layout.VW - 2 * SIDE, h = rec_h }
    end
    local tb_y = has_recent and (rec.y + rec.h + TOOLBAR_GAP) or (TOP_RESERVED + RECENT_TOP_GAP)

    local grid_w = Layout.VW - 2 * SIDE
    local col_w = (grid_w + COL_GAP) / GRID_COLS - COL_GAP
    local cover_w = math.floor(col_w - COVER_SHRINK)
    -- 列间距重新均分，让 4 列的左右外沿分别对齐继续阅读卡片/页面左右边（48..VW-48）
    local grid_gap = (GRID_COLS > 1) and math.floor((grid_w - GRID_COLS * cover_w) / (GRID_COLS - 1)) or 0
    local cover_h = math.floor((cover_w * COVER_RATIO_H + 8) / COVER_RATIO_W)
    local row_pitch = cover_h + COVER_TITLE_GAP + COVER_TITLE_LINE + COVER_ROW_TAIL
    local grid_top = tb_y + TOOLBAR_H + GRID_TOP_GAP
    local pager_y = Layout.VH - BottomBar.HEIGHT - PAGER_H
    local total_pages = math.max(1, math.ceil(#books / PAGE_SIZE))
    if self.page > total_pages then self.page = total_pages end
    if self.page < 1 then self.page = 1 end

    return {
        books = books, target = target, rec = rec, tb_y = tb_y,
        col_w = col_w, grid_gap = grid_gap, cover_w = cover_w, cover_h = cover_h, row_pitch = row_pitch,
        grid_top = grid_top, pager_y = pager_y, total_pages = total_pages,
    }
end

-- 最近阅读卡片文字区 + 「继续阅读 ›」按钮的统一几何（绘制与点击共用，保证坐标一致）。
-- 参考图布局：按钮在简介下方、与简介文字左边对齐；简介行数按「上方标题/作者 + 下方按钮」剩余空间计算。
local function recentNamePx(rec)
    return (rec.h < RECENT_COMPACT_H) and 42 or 48
end
local function recentTextLayout(rec, book)
    book = book or {}
    local compact = rec.h < RECENT_COMPACT_H
    local cov_h = rec.h - 2 * RECENT_PAD_Y
    local cov_w = math.floor(cov_h * COVER_RATIO_W / COVER_RATIO_H + 0.5)
    local tx = rec.x + RECENT_PAD_L + cov_w + RECENT_TEXT_GAP
    local max_w = rec.x + rec.w - RECENT_PAD_R - tx
    local name_px = recentNamePx(rec)
    local author_px = compact and 30 or 36
    local intro_px = compact and 28 or 32
    local name_lh = compact and 46 or 54
    local name_author_gap = compact and 4 or 6
    local author_lh = compact and 36 or 42
    local intro_gap = compact and 6 or 10
    local intro_lh = compact and 34 or 38
    local name_y = rec.y + 20
    local author_y = name_y + name_lh + name_author_gap
    local intro_y = author_y + author_lh + intro_gap
    local btn_gap = compact and 2 or 6
    local card_bottom = rec.y + rec.h - RECENT_PAD_Y
    local intro_bottom = card_bottom - RECENT_BTN_H - btn_gap
    local avail_lines = math.max(0, math.floor((intro_bottom - intro_y) / intro_lh))
    local max_lines = math.min(compact and 5 or 8, avail_lines)
    local lines = {}
    if max_lines > 0 then
        local max_chars = math.max(8, math.floor(max_w / intro_px))
        lines = wrapLines(book.intro, max_chars, max_lines)
    end
    local btn_y = intro_y + #lines * intro_lh + btn_gap
    local max_btn_y = card_bottom - RECENT_BTN_H
    if btn_y > max_btn_y then btn_y = max_btn_y end
    return {
        compact = compact, cov_h = cov_h, cov_w = cov_w, tx = tx, max_w = max_w,
        name_px = name_px, author_px = author_px, intro_px = intro_px,
        name_y = name_y, author_y = author_y, intro_y = intro_y, intro_lh = intro_lh,
        lines = lines,
        btn = { x = tx, y = btn_y, w = RECENT_BTN_W, h = RECENT_BTN_H },
    }
end
function M:_recentButtonRect(rec, book)
    return recentTextLayout(rec, book).btn
end

function M:_refreshButtonRect(m)
    return { x = Layout.VW - SIDE - TB_BTN_W, y = m.tb_y + math.floor((TOOLBAR_H - TB_BTN_H) / 2),
        w = TB_BTN_W, h = TB_BTN_H }
end

-- 阅读统计内容可视区下沿（微读层设计坐标，刚好到 86u 底栏上沿）
function M:_statsClipBottom()
    local ws = Layout.WX.s or Layout.ws or 1
    local bar_top = (Layout.VH - BottomBar.HEIGHT) * Layout.s
    local bottom = bar_top / ws
    return math.floor(bottom + 0.5)
end

-- 阅读统计内容底边（屏幕设计 y，与 _statsContentOps 的排版公式一致）
function M:_statsContentBottom()
    local rep = self:getReport()
    local total = rep and tonumber(rep.total) or 0
    if not rep or total <= 0 then return ST_OV_Y + 104 end
    local n = #(rep.books or {})
    local card_h = ST_RANK_HEAD_H + (n > 0 and n * ST_ROW_H or 56) + 16
    return ST_RANK_Y + card_h
end

function M:_statsMaxScroll()
    return math.max(0, self:_statsContentBottom() + 8 - self:_statsClipBottom())
end

function M:_statsScrollBy(delta)
    local cur = self.stats_scroll or 0
    local v = cur + delta
    v = math.max(0, math.min(self:_statsMaxScroll(), v))
    if v ~= cur then
        self.stats_scroll = v
        self:repaint("ui")
    end
    return true
end

function M:_tileLayout()
    local bottom = Layout.VH - BottomBar.HEIGHT - SET_BOTTOM_GAP
    return {
        x = SIDE, top = SET_GRID_TOP, w = Layout.VW - 2 * SIDE,
        h = SET_CARD_H, gap = SET_GRID_GAP, icon = TILE_ICON, bottom = bottom,
    }
end

-- 设置卡片矩形（单列上下排列）：返回 x, y, w, h
function M:_tileRect(L, i)
    return L.x, L.top + (i - 1) * (L.h + L.gap), L.w, L.h
end

function M:_subRowLayout(n)
    local rows_top = TITLE_TOP + TITLE_LINE + 24
    local rows_bottom = Layout.VH - BottomBar.HEIGHT - 24
    if n <= 0 then return rows_top, ROW_H_BASE, ROW_GAP end
    local gap, row_h = ROW_GAP, ROW_H_BASE
    local avail = rows_bottom - rows_top
    if n * row_h + (n - 1) * gap > avail then
        -- 行多放不下时压缩间距/行高（最小保证文字可读）
        gap = 8
        row_h = math.max(72, math.floor((avail - (n - 1) * gap) / n))
    end
    return rows_top, row_h, gap
end

-- ================= 各页绘制项 =================
function M:buildOps()
    Layout.refresh()
    local ops = { { "rect", 0, 0, Layout.VW, Layout.VH, WHITE } }
    if self.tab == "shelf" then
        self:_addShelfOps(ops)
    elseif self.tab == "stats" then
        -- 阅读统计整页在微读层 1264×1680 空间由 stats_canvas + wx_canvas 绘制（见 paintTo）
    else
        self:_addSettingsOps(ops)
    end
    for _, op in ipairs(BottomBar.ops(self.tab)) do ops[#ops + 1] = op end
    return ops
end

-- 封面（书架网格 / 最近卡片共用）：阴影 3/4u 灰度 190 + 2u 黑框圆角 8u
function M:_addCoverOps(ops, x, y, w, h, book, radius, border)
    border = border or COVER_BORDER
    table.insert(ops, { "rrect", x + 3, y + 4, w, h, G.SHADOW, radius })
    local file = book.coverUrl and self._cover_files[book.coverUrl]
    -- 缓存目录被清空/覆盖或文件损坏时，内存里残留的路径会让 ImageWidget 解码失败画黑白棋盘格；
    -- 绘前校验文件仍在，失效就清掉记录并重新入队下载，退回到「封面」占位。
    if file and lfs.attributes(file, "mode") ~= "file" then
        self._cover_files[book.coverUrl] = nil
        self:needCover(book.coverUrl)
        file = nil
    end
    if file then
        table.insert(ops, { "rrect", x, y, w, h, BLACK, radius })
        table.insert(ops, { "image", x + border, y + border,
            file, w - 2 * border, h - 2 * border, stretch = true })
    else
        table.insert(ops, { "rrect", x, y, w, h, G.ROW_BG, radius })
        table.insert(ops, { "frame", x, y, w, h, border, BLACK, radius })
        table.insert(ops, T(x + w / 2, y + math.floor(h / 2 - 14), "封面", REGULAR, 28, G.INTRO, nil, "center"))
        self:needCover(book.coverUrl)
    end
end

function M:_addRecentOps(ops, rec, target)
    local b = target.book
    table.insert(ops, { "rrect", rec.x, rec.y, rec.w, rec.h, G.RECENT_BG, RECENT_RADIUS })

    -- 封面：距卡片上下 16u、距左 28u；高 = 卡片高 - 32u；宽 = 高 × 17/25（与下方书架封面同一比例）
    local cov_h = rec.h - 2 * RECENT_PAD_Y
    local cov_w = math.floor(cov_h * COVER_RATIO_W / COVER_RATIO_H + 0.5)
    local cov_x = rec.x + RECENT_PAD_L
    local cov_y = rec.y + RECENT_PAD_Y
    self:_addCoverOps(ops, cov_x, cov_y, cov_w, cov_h, b, 12, 1)

    -- 话数角标：legado「读完」同款白底黑框小方章，固定在封面右上角（距上、右各 5u）
    if target.ch then
        local label = "第" .. tostring(target.ch) .. "话"
        local tw = Canvas.textWidth(label, REGULAR, 28)
        local badge_h = 32
        local badge_w = math.max(56, math.floor(tw + 14))
        local bx = cov_x + cov_w - 5 - badge_w
        local by = cov_y + 5
        table.insert(ops, { "rect", bx, by, badge_w, badge_h, WHITE })
        table.insert(ops, { "frame", bx, by, badge_w, badge_h, 2, BLACK })
        table.insert(ops, T(bx + badge_w / 2, by + math.floor((badge_h - 28 * Theme.INK_ASCENT) / 2),
            label, REGULAR, 28, BLACK, nil, "center"))
    end

    -- 文字区（封面右侧，间距 42u）
    local box = recentTextLayout(rec, b)
    local tx, max_w = box.tx, box.max_w
    local name_px, author_px, intro_px = box.name_px, box.author_px, box.intro_px
    local intro_lh = box.intro_lh

    -- 书名占满整行（按钮已移到简介下方）
    table.insert(ops, T(tx, box.name_y, b.name or "", REGULAR, name_px, G.BOOK_TITLE, max_w))
    table.insert(ops, T(tx, box.author_y, b.author or "", REGULAR, author_px, BLACK, max_w))

    -- 简介：与作者留行距，纯黑字；行数在「上方标题/作者 + 下方按钮」剩余空间内自动排满
    for i, ln in ipairs(box.lines) do
        table.insert(ops, T(tx, box.intro_y + (i - 1) * intro_lh, ln, REGULAR, intro_px, BLACK, max_w))
    end

    -- “继续阅读 ›”深灰胶囊：206×58u，圆角 = 高度一半，填充灰度 27，白字 = 与作者同字号（36/紧凑30），
    -- 位置在简介下方，左边与简介文字列（tx）严格左对齐；整张浅灰底（246）的是外层继续阅读卡片
    local btn = box.btn
    table.insert(ops, { "rrect", btn.x, btn.y, btn.w, btn.h, G.PILL_BG, math.floor(btn.h / 2) })
    local label = "继续阅读 ›"
    local btn_px = author_px
    local lw = Canvas.textWidth(label, REGULAR, btn_px)
    table.insert(ops, T(btn.x + math.floor((btn.w - lw) / 2),
        btn.y + math.floor((btn.h - btn_px * Theme.INK_ASCENT) / 2) - 3, label, REGULAR, btn_px, WHITE))
end
function M:_addShelfOps(ops)
    local m = self:_shelfMetrics()
    if m.rec and m.target then
        self:_addRecentOps(ops, m.rec, m.target)
    end

    -- 工具条：左侧「漫画书架 · N 本」40u 灰度 47（与书名/刷新/分页同字号）；右侧「刷新」按钮 136×58u 灰底 240 圆角 13u
    local books = m.books
    table.insert(ops, T(SIDE, m.tb_y + math.floor((TOOLBAR_H - SHELF_FONT * Theme.INK_ASCENT) / 2),
        string.format("漫画书架  ·  %d 本", #books), REGULAR, SHELF_FONT, G.TOOLBAR_TITLE, Layout.VW - 2 * SIDE - TB_BTN_W - 24))

    local rb = self:_refreshButtonRect(m)
    table.insert(ops, { "rrect", rb.x, rb.y, rb.w, rb.h, G.BTN_BG, TB_BTN_RADIUS })
    local rlabel = "刷新"
    local tw = Canvas.textWidth(rlabel, REGULAR, SHELF_FONT)
    local total = TB_ICON + TB_ICON_GAP + tw
    local sx = rb.x + math.floor((rb.w - total) / 2)
    table.insert(ops, { "image", sx, rb.y + math.floor((rb.h - TB_ICON) / 2) + 3,
        Theme.res("icon_refresh.svg"), TB_ICON, TB_ICON })
    table.insert(ops, T(sx + TB_ICON + TB_ICON_GAP, rb.y + math.floor((rb.h - SHELF_FONT * Theme.INK_ASCENT) / 2),
        rlabel, REGULAR, SHELF_FONT, BLACK))

    if #books == 0 then
        table.insert(ops, T(SIDE, m.grid_top + 40, "书架为空，点右上角「刷新」", REGULAR, 32, G.INTRO))
        return
    end

    local page = self.page
    for slot = 1, PAGE_SIZE do
        local book = books[(page - 1) * PAGE_SIZE + slot]
        if book then
            local r, c = math.floor((slot - 1) / GRID_COLS), (slot - 1) % GRID_COLS
            local x = SIDE + c * (m.cover_w + m.grid_gap)
            local y = m.grid_top + r * m.row_pitch
            self:_addCoverOps(ops, x, y, m.cover_w, m.cover_h, book, COVER_RADIUS)
            -- 书名：比「漫画书架」小一号 36u 灰度 22 单行省略，左对齐到封面左边缘；封面下方 7u → 书名行高 40u
            table.insert(ops, T(x, y + m.cover_h + COVER_TITLE_GAP, book.name or "", REGULAR, COVER_TITLE_PX,
                G.BOOK_TITLE, m.cover_w))
        end
    end

    -- 分页栏：仅多页时出现，72u；箭头改用细线条 SVG 图标（高 64u 撑满栏高、线宽 3.2u），中间文案仍 40u
    if m.total_pages > 1 then
        local py = m.pager_y
        table.insert(ops, { "hline", SIDE, py, Layout.VW - 2 * SIDE, 1, G.PAGER_LINE })
        local can_prev = page > 1
        local can_next = page < m.total_pages
        local icon_h = 64
        local icon_y = py + math.floor((PAGER_H - icon_h) / 2) + 3
        local text_ty = py + math.floor((PAGER_H - SHELF_FONT * Theme.INK_ASCENT) / 2)
        local function pagerIcon(cx, name, w, enabled)
            local path = Theme.res(name .. (enabled and ".svg" or "_off.svg"))
            table.insert(ops, { "image", math.floor(cx - w / 2 + 0.5), icon_y, path, w, icon_h })
        end
        pagerIcon(Layout.VW * 0.16, "pager_first", 64, can_prev)
        pagerIcon(Layout.VW * 0.285, "pager_prev", 34, can_prev)
        table.insert(ops, T(Layout.VW / 2, text_ty, string.format("第 %d 页，共 %d 页", page, m.total_pages),
            REGULAR, SHELF_FONT, G.BACK_TEXT, nil, "center"))
        pagerIcon(Layout.VW * 0.715, "pager_next", 34, can_next)
        pagerIcon(Layout.VW * 0.84, "pager_last", 64, can_next)
    end
end

function M:books()
    if self.tab ~= "shelf" then return {} end
    return Shelf:shelfBooks(Shelf:cachedBooks())
end

function M:getReport()
    if not self._report then
        local ok, rep = pcall(function()
            return require("comic/reading_report").build(self.period, self.offset)
        end)
        self._report = (ok and type(rep) == "table") and rep
            or { title = "阅读统计", total = 0, stat = {}, books = {}, buckets = {}, ranking = {}, bars = {}, empty = true }
    end
    return self._report
end

-- 固定头部（微读层屏幕设计坐标）：白底 + 标题 + < / > 周期箭头 + 分割线 + 周/月/年/总 标签
function M:_statsHeaderOps()
    local VW = Layout.WX.VW or Layout.WVW
    local rep = self:getReport()
    local ops = {}
    local title = STATS_TITLES[self.period] or "本周"
    if rep and rep.label then title = title .. "·" .. rep.label end
    table.insert(ops, { "rect", 0, 0, VW, ST_HEADER_BOTTOM, WHITE })
    table.insert(ops, TW(VW / 2, ST_TITLE_Y, title, BOLD, 48, BLACK, 880, "center"))

    -- 周期箭头：总览无上下周期；下一周期不可用（已在最近一期）时框/字变 LINE_GRAY
    if self.period ~= "all" and rep then
        local next_ok = (self.offset or 0) < 0
        local function arrowBtn(x, glyph, enabled)
            local color = enabled and BLACK or Theme.LINE_GRAY
            table.insert(ops, { "frame", x, ST_ARROW_Y, ST_ARROW_W, ST_ARROW_H, 2, color, 14 })
            table.insert(ops, TW(x + math.floor(ST_ARROW_W / 2),
                ST_ARROW_Y + math.floor((ST_ARROW_H - 36) / 2), glyph, BOLD, 36, color, nil, "center"))
        end
        arrowBtn(40, "<", true)
        arrowBtn(VW - 40 - ST_ARROW_W, ">", next_ok)
    end
    table.insert(ops, { "hline", 0, ST_DIVIDER_Y, VW, 2, BLACK })

    -- 周/月/年/总：与底栏导航同款选中态——选中项为浅灰圆角块（TAB_ACTIVE 225），黑字，无外框线
    local tab_w = math.floor(VW / #PERIOD_ORDER)
    local tab_text_y = ST_TAB_SCREEN_Y + math.floor((ST_TAB_H - 32) / 2)
    for i, key in ipairs(PERIOD_ORDER) do
        local x = (i - 1) * tab_w
        local active = key == self.period
        if active then
            table.insert(ops, { "rrect", x + 16, ST_TAB_SCREEN_Y + 4, tab_w - 32, ST_TAB_H - 8,
                Theme.G.TAB_ACTIVE, 16 })
        end
        table.insert(ops, TW(x + math.floor(tab_w / 2), tab_text_y, PERIOD_LABELS[key], BOLD, 32, BLACK, nil, "center"))
    end
    return ops
end

-- 趋势柱图（规范 §3.2）：纯黑柱 + 基线 + 稀疏 X 标签
function M:_statsDrawChart(ops, buckets, maxv, x, w, top)
    local n = #buckets
    if n == 0 then return end
    local gap
    if n > 16 then gap = 3
    elseif n <= 12 then gap = 10
    else gap = 6 end
    local bar_w = math.floor((w - (n - 1) * gap) / n)
    if bar_w < 2 then bar_w, gap = 2, 0 end
    local base_y = top + ST_CHART_H
    for i, b in ipairs(buckets) do
        local v = tonumber(b.value) or 0
        local bx = x + (i - 1) * (bar_w + gap)
        local bh = math.floor(v / maxv * ST_CHART_H + 0.5)
        if bh == 0 and v > 0 then bh = 1 end
        if bh > 0 then
            -- 往下多画 2 像素压到底线，避免缩放取整后柱子和底线之间露白缝
            table.insert(ops, { "rect", bx, base_y - bh, bar_w, bh + 2, BLACK })
        end
    end
    local bars_w = n * bar_w + (n - 1) * gap
    table.insert(ops, { "hline", x, base_y, bars_w, 2, BLACK })
    local step = (n <= 12) and 1 or math.max(1, math.ceil(n / 8))
    for i, b in ipairs(buckets) do
        if (i - 1) % step == 0 then
            local cx = x + (i - 1) * (bar_w + gap) + math.floor(bar_w / 2)
            table.insert(ops, TW(cx, base_y + 8, tostring(b.label), REGULAR, 26, BLACK, nil, "center"))
        end
    end
end

-- 内容区（canvas 坐标 = 屏幕设计 y；滚动由 stats_canvas.offset_y 施加）
function M:_statsContentOps()
    local VW = Layout.WX.VW or Layout.WVW
    local card_x = ST_CARD_X
    local card_w = VW - 2 * ST_CARD_X          -- 1184
    local ix = card_x + ST_CARD_PAD            -- 70
    local iw = card_w - ST_CARD_PAD * 2        -- 1124
    local LINE = Theme.STAT_LINE or Theme.LINE_GRAY
    local TRACK = Theme.G.NAV_LINE or Theme.LINE_GRAY  -- 卡片底 225 上底轨需深一档才看得见（原 228 在白底用）
    local rep = self:getReport()
    local total = rep and tonumber(rep.total) or 0
    local ops = {}

    -- 空态（规范 §3.4）：104 高圆角卡片 + 文案
    if not rep or total <= 0 then
        table.insert(ops, { "rrect", card_x, ST_OV_Y, card_w, 104, G.RECENT_BG, 22 })
        table.insert(ops, TW(ix, ST_OV_Y + 36, "本周期还没有阅读记录。", REGULAR, 32, BLACK))
        return ops
    end

    -- 概览卡片（规范 §3.1）
    local y = ST_OV_Y
    table.insert(ops, { "rrect", card_x, y, card_w, ST_OV_H, G.RECENT_BG, 22 })
    local big = fmtDuration(total)
    table.insert(ops, TW(ix, y + 22, big, BOLD, 60, BLACK))
    local bw = TWWidth(big, BOLD, 60)
    table.insert(ops, TW(ix + bw + 18, y + 46, STATS_CAPTIONS[self.period] or "本周阅读", REGULAR, 30, BLACK))
    local days = tonumber(rep.days) or 0
    local avg = tonumber(rep.avg) or (days > 0 and math.floor(total / days) or 0)
    local parts = { string.format("阅读 %d 天", days) }
    if days > 0 then parts[#parts + 1] = "日均 " .. fmtDuration(avg) end
    local compare = tonumber(rep.compare)
    if compare then
        local pct = math.floor(math.abs(compare) * 100 + 0.5)
        if pct > 0 then
            parts[#parts + 1] = "较上期 " .. (compare > 0 and "↑" or "↓") .. pct .. "%"
        end
    end
    table.insert(ops, TW(ix, y + 92, table.concat(parts, "  ·  "), REGULAR, 32, BLACK, iw))
    table.insert(ops, { "hline", ix, y + 136, iw, 2, LINE })
    -- 三项统计：本插件数据源是 KOReader 本地库（无「读完」概念），漫画不需要笔记：
    -- 读过 N本 / 阅读 N天 / 翻页 N次（按实际项数等分）
    local stat = rep.stat or {}
    local order = {}
    for _, name in ipairs(rep.stat_order or { "读过", "阅读", "翻页" }) do
        if name ~= "笔记" then order[#order + 1] = name end
    end
    if #order == 0 then order = { "读过", "阅读", "翻页" } end
    local n_stat = #order
    for i, name in ipairs(order) do
        local val = stat[name] or "0"
        local cx = ix + iw * (i - 0.5) / n_stat
        table.insert(ops, TW(cx, y + 155, name .. " " .. val, REGULAR, 32, BLACK, nil, "center"))
    end


    -- 阅读时长趋势卡片（规范 §3.2）
    y = y + ST_OV_H + ST_GAP
    local buckets = rep.buckets or {}
    local maxv = 1
    for _, b in ipairs(buckets) do
        local v = tonumber(b.value) or 0
        if v > maxv then maxv = v end
    end
    table.insert(ops, { "rrect", card_x, y, card_w, ST_CH_H, G.RECENT_BG, 22 })
    table.insert(ops, TW(ix, y + 16, "阅读时长趋势", BOLD, 34, BLACK))
    local title_w = TWWidth("阅读时长趋势", BOLD, 34)
    table.insert(ops, TW(ix + title_w + 16, y + 22, "峰值" .. fmtAxis(maxv), REGULAR, 28, BLACK))
    table.insert(ops, { "hline", ix, y + 56, iw, 2, LINE })
    local chart_top = y + ST_CHART_TOP_OFF
    table.insert(ops, { "rect", ix, chart_top, iw, ST_CHART_H, G.RECENT_BG })
    self:_statsDrawChart(ops, buckets, maxv, ix, iw, chart_top)


    -- 读书排行卡片（规范 §3.3，最多 10 本，不显示作者）
    y = y + ST_CH_H + ST_GAP
    local books = rep.books or {}
    local n = #books
    local card_h = ST_RANK_HEAD_H + (n > 0 and n * ST_ROW_H or 56) + 16
    table.insert(ops, { "rrect", card_x, y, card_w, card_h, G.RECENT_BG, 22 })
    table.insert(ops, TW(ix, y + 16, "读书排行", BOLD, 34, BLACK))
    table.insert(ops, { "hline", ix, y + 56, iw, 2, LINE })
    local rows_start = y + ST_RANK_HEAD_H
    if n == 0 then
        table.insert(ops, TW(ix, rows_start + 16, "本周期暂无阅读排行", REGULAR, 32, BLACK))
    else
        local maxd = 1
        for i = 1, n do
            local d = tonumber(books[i].duration) or 0
            if d > maxd then maxd = d end
        end
        for i = 1, n do
            local it = books[i]
            local ry = rows_start + (i - 1) * ST_ROW_H
            local dur_text = fmtDuration(it.duration)
            local dw = TWWidth(dur_text, REGULAR, 32)
            local avail = iw - dw - 24
            local title_text = fitText(string.format("%d. %s", i, tostring(it.title or "")), REGULAR, 34, avail)
            table.insert(ops, TW(ix, ry, title_text, REGULAR, 34, BLACK))
            table.insert(ops, TW(ix + iw, ry + 1, dur_text, REGULAR, 32, BLACK, nil, "right"))
            local by = ry + 45
            table.insert(ops, { "rect", ix, by, iw, 10, TRACK })
            local fw = math.max(2, math.floor(iw * (tonumber(it.duration) or 0) / maxd + 0.5))
            table.insert(ops, { "rect", ix, by, fw, 10, BLACK })
        end
    end

    return ops
end

function M:getTiles()
    local srv = settings.get("server") or ""
    local host = srv:gsub("^https?://", ""):gsub("[:/].*$", "")
    local sync_on = settings.get("sync_progress") ~= false
    local srv_sub = (host ~= "" and host or "未配置")
        .. " · " .. (sync_on and "同步已开" or "同步已关")
    local display_sub = (settings.get("trim_margin") and "裁白边" or "原图显示")
        .. (settings.get("auto_gray") == true and " · 灰度" or "")
        .. (settings.get("sharpen") == true and " · 锐化" or "")
    local dl_sub = "预取 " .. tostring(settings.get("prefetch") or 5) .. " 张 · 上限 "
        .. tostring(tonumber(settings.get("cache_limit")) or 300) .. "MB"
    return {
        { key = "server", title = "服务器", sub = srv_sub, icon = "icon_server" },
        { key = "download", title = "下载与缓存", sub = dl_sub, icon = "icon_download" },
        { key = "display", title = "阅读设置", sub = display_sub, icon = "icon_display" },
        { key = "about", title = "关于", sub = "v" .. tostring(About.version or ""), icon = "icon_info" },
        { key = "quit", title = "退出应用", sub = "返回主界面", icon = "icon_exit" },
    }
end

function M:_backButtonRect()
    return {
        x = Layout.VW - SIDE - BACK_W,
        y = TITLE_TOP + math.floor((TITLE_LINE - BACK_H) / 2),
        w = BACK_W, h = BACK_H,
    }
end

function M:_addSettingsMainOps(ops)
    table.insert(ops, T(Layout.VW / 2, TITLE_TOP, "应用设置", REGULAR, TITLE_FONT, G.PAGE_TITLE, nil, "center"))
    local L = self:_tileLayout()
    local tiles = self:getTiles()
    local arrow = "›"
    local arrow_px = 54
    local arrow_w = math.ceil(Canvas.textWidth(arrow, REGULAR, arrow_px))
    for i, tile in ipairs(tiles) do
        local x, y, w, h = self:_tileRect(L, i)
        -- 一级菜单卡片：整行浅灰圆角卡片（与继续阅读/统计卡片同款 225 底、无描边）
        table.insert(ops, { "rrect", x, y, w, h, G.RECENT_BG, SET_RADIUS })
        -- 左 LOGO/图标，垂直居中
        local icon = L.icon
        local icon_x = x + TILE_PAD_X
        local icon_y = y + math.floor((h - icon) / 2)
        table.insert(ops, { "image", icon_x, icon_y, Theme.res(tile.icon .. ".svg"), icon, icon })
        -- 右侧标题 + 说明，整体在卡片内垂直居中；右侧留给「›」箭头（整张卡片可点，箭头也在热区内）
        local text_x = icon_x + icon + TILE_ICON_TEXT_GAP
        local text_w = x + w - TILE_PAD_X - text_x - arrow_w - 16
        local title_h = math.ceil(TILE_FONT * Theme.INK_ASCENT)
        local has_sub = tile.sub ~= nil and tile.sub ~= ""
        local sub_h = has_sub and math.ceil(TILE_SUB_FONT * Theme.INK_ASCENT) or 0
        local block_h = title_h + (has_sub and (TILE_SUB_GAP + sub_h) or 0)
        local ty = y + math.floor((h - block_h) / 2)
        table.insert(ops, T(text_x, ty, tile.title, REGULAR, TILE_FONT, G.TILE_LABEL, text_w))
        if has_sub then
            table.insert(ops, T(text_x, ty + title_h + TILE_SUB_GAP, tile.sub, REGULAR, TILE_SUB_FONT, G.AUTHOR, text_w))
        end
        table.insert(ops, T(x + w - TILE_PAD_X, y + math.floor((h - arrow_px * Theme.INK_ASCENT) / 2) - 2,
            arrow, REGULAR, arrow_px, G.AUTHOR, nil, "right"))
    end
end

-- 「关于」整页：与设置子页同款浅灰圆角卡片，把 About.build_sections() 全部内容写在一屏内。
-- 按可用高度自动选择一档能放下的字号/行距（优先大字号），不滚动、不弹窗。
-- 按字宽（全角 1，半角 0.55）把一段文字拆成多行，按完整 UTF-8 字符切分，避免乱码
local function wrapAboutLines(text, max_units)
    local chars = sanitizeChars(text)
    local lines, cur, units = {}, {}, 0
    max_units = math.max(4, max_units or 40)
    for _, ch in ipairs(chars) do
        local cp = utf8Code(ch)
        local u = (cp < 0x2E80) and 0.55 or 1.0
        if units + u > max_units and #cur > 0 then
            lines[#lines + 1] = table.concat(cur):gsub("%s+$", "")
            cur, units = {}, 0
            if ch == " " then
                ch = nil
            end
        end
        if ch then
            cur[#cur + 1] = ch
            units = units + u
        end
    end
    if #cur > 0 then lines[#lines + 1] = table.concat(cur):gsub("%s+$", "") end
    if #lines == 0 then lines[1] = "" end
    return lines
end

function M:_addAboutBodyOps(ops)
    local secs = nil
    if type(About.build_sections) == "function" then
        local ok, r = pcall(About.build_sections)
        if ok and type(r) == "table" and #r > 0 then secs = r end
    end
    if not secs then
        local txt = (type(About.build_text) == "function" and About.build_text()) or ""
        secs = { { tagline = "只专注看漫画的 KOReader 插件", intro = txt } }
    end
    local card_x = SIDE
    local card_w = Layout.VW - 2 * SIDE
    local top = TITLE_TOP + TITLE_LINE + 16
    local max_y = Layout.VH - BottomBar.HEIGHT - 16
    -- 字号从大到小试，选一档能放进一屏的最大字号；剩余高度均分给各卡片，让卡片铺满整页
    local configs = {
        { body = 36, lh = 0.44, title = 40, gap = 18, pad_x = 36, pad_y = 22 },
        { body = 34, lh = 0.42, title = 38, gap = 16, pad_x = 34, pad_y = 20 },
        { body = 32, lh = 0.40, title = 36, gap = 14, pad_x = 32, pad_y = 18 },
        { body = 30, lh = 0.38, title = 34, gap = 12, pad_x = 30, pad_y = 16 },
        { body = 28, lh = 0.36, title = 32, gap = 10, pad_x = 28, pad_y = 14 },
        { body = 26, lh = 0.34, title = 30, gap = 8, pad_x = 26, pad_y = 12 },
        { body = 24, lh = 0.32, title = 28, gap = 6, pad_x = 24, pad_y = 10 },
    }
    local chosen = nil
    for _, cfg in ipairs(configs) do
        local inner_w = card_w - 2 * cfg.pad_x
        local max_units = inner_w / cfg.body * 0.96
        local line_h = math.ceil(cfg.body * (1 + cfg.lh))
        local y = top
        local cards = {}
        for si, sec in ipairs(secs) do
            local items = {}
            local pad_x = card_x + cfg.pad_x
            local cy = y + cfg.pad_y
            if si == 1 and sec.tagline then
                local title_px = cfg.title + 8
                local sub_px = math.max(24, cfg.body - 4)
                local title_h = math.ceil(title_px * Theme.INK_ASCENT)
                table.insert(items, T(pad_x, cy, "Legado 漫画", BOLD, title_px, G.PAGE_TITLE))
                local vtxt = "v" .. tostring(About.version or "")
                table.insert(items, T(card_x + card_w - cfg.pad_x, cy + math.floor((title_h - sub_px * Theme.INK_ASCENT) / 2),
                    vtxt, REGULAR, sub_px, G.AUTHOR, nil, "right"))
                cy = cy + title_h + 6
                local tag_h = math.ceil(sub_px * Theme.INK_ASCENT)
                table.insert(items, T(pad_x, cy, sec.tagline, REGULAR, sub_px, G.AUTHOR))
                cy = cy + tag_h + 10
                for _, ln in ipairs(wrapAboutLines(sec.intro or "", max_units)) do
                    table.insert(items, T(pad_x, cy, ln, REGULAR, cfg.body, G.ROW_TEXT))
                    cy = cy + line_h
                end
            else
                local th = math.ceil(cfg.title * Theme.INK_ASCENT)
                table.insert(items, T(pad_x, cy, sec.title or "", BOLD, cfg.title, G.PAGE_TITLE))
                cy = cy + th + 8
                for _, ln in ipairs(sec.lines or {}) do
                    local text = (sec.bullets and "· " or "") .. ln
                    for _, wl in ipairs(wrapAboutLines(text, max_units)) do
                        table.insert(items, T(pad_x, cy, wl, REGULAR, cfg.body, G.ROW_TEXT))
                        cy = cy + line_h + 1
                    end
                end
            end
            local h = cy + cfg.pad_y - y
            cards[#cards + 1] = { y = y, h = h, items = items }
            y = y + h + cfg.gap
        end
        chosen = { cfg = cfg, cards = cards, bottom = y - cfg.gap }
        if chosen.bottom <= max_y then break end
    end
    -- 把剩余高度均分加到每张卡片上，并把文字在卡片内垂直居中，整体铺满到页面底部
    local n = #chosen.cards
    local extra = max_y - chosen.bottom
    if n > 0 and extra > 0 then
        local per = math.floor(extra / n)
        local rem = extra - per * n
        local shift = 0
        for i, card in ipairs(chosen.cards) do
            local add = per + (i <= rem and 1 or 0)
            local move = math.floor(add / 2)
            card.y = card.y + shift
            card.h = card.h + add
            for _, it in ipairs(card.items) do
                if type(it) == "table" then it[3] = it[3] + shift + move end
            end
            shift = shift + add
        end
    end
    for _, card in ipairs(chosen.cards) do
        table.insert(ops, { "rrect", card_x, card.y, card_w, card.h, G.RECENT_BG, 24 })
        for _, it in ipairs(card.items) do
            table.insert(ops, it)
        end
    end
end
function M:_addSettingsSubOps(ops)
    table.insert(ops, T(Layout.VW / 2, TITLE_TOP, self.sub.title or "", REGULAR, TITLE_FONT, G.PAGE_TITLE, nil, "center"))
    -- 右上「返回」胶囊 156×76u，圆角 = 高度一半，灰 231，文字 38u 灰度 32；文字在胶囊内水平/垂直居中
    local bk = self:_backButtonRect()
    table.insert(ops, { "rrect", bk.x, bk.y, bk.w, bk.h, G.BACK_BG, BACK_RADIUS })
    table.insert(ops, T(bk.x + math.floor(bk.w / 2), bk.y + math.floor((bk.h - BACK_FONT * Theme.INK_ASCENT) / 2),
        "返回", REGULAR, BACK_FONT, G.BACK_TEXT, nil, "center"))

    if self.sub.kind == "about" then
        self:_addAboutBodyOps(ops)
        return
    end
    local items = self.sub.build() or {}
    local n = #items
    if n == 0 then
        table.insert(ops, T(SIDE, TITLE_TOP + TITLE_LINE + 40, "（暂无设置项）", REGULAR, ROW_FONT, G.INTRO))
        return
    end
    local rows_top, row_h, gap = self:_subRowLayout(n)
    local row_w = Layout.VW - 2 * SIDE
    for i, it in ipairs(items) do
        local ry = rows_top + (i - 1) * (row_h + gap)
        -- 子页卡片：与设置首页/继续阅读同款整行浅灰圆角卡片（225 底、圆角 24u、无描边）
        table.insert(ops, { "rrect", SIDE, ry, row_w, row_h, G.RECENT_BG, ROW_RADIUS })
        local text = it.text_func and it.text_func() or (it.text or "")
        local enabled = it.enabled ~= false
        local content_x = SIDE + ROW_PAD_X
        local content_w = row_w - 2 * ROW_PAD_X
        local has_switch = it.checked_func ~= nil
        local has_arrow = (not has_switch)
            and (it.callback ~= nil or it.sub_item_table_func ~= nil or it.sub_item_table ~= nil)
        local reserve = 0
        if has_switch then reserve = 92 + 24 elseif has_arrow then reserve = ROW_ARROW_FONT + 24 end
        local text_w = math.max(80, content_w - reserve)
        local name, sub_text = splitSubCard(text)
        local has_sub = sub_text ~= nil and sub_text ~= ""
        local title_h = math.ceil(ROW_FONT * Theme.INK_ASCENT)
        local sub_h = has_sub and math.ceil(ROW_SUB_FONT * Theme.INK_ASCENT) or 0
        local block_h = title_h + (has_sub and (ROW_SUB_GAP + sub_h) or 0)
        local ty = ry + math.floor((row_h - block_h) / 2)
        local title_color = enabled and G.ROW_TEXT or G.DISABLED_TEXT
        local sub_color = enabled and G.AUTHOR or G.DISABLED_TEXT
        table.insert(ops, T(content_x, ty, name, REGULAR, ROW_FONT, title_color, text_w))
        if has_sub then
            table.insert(ops, T(content_x, ty + title_h + ROW_SUB_GAP, sub_text, REGULAR, ROW_SUB_FONT, sub_color, text_w))
        end
        if has_switch then
            -- 开关项：右侧开关（开=深灰 30，关=浅灰 216）
            local sw_w, sw_h = 92, 48
            local sw_x = Layout.VW - SIDE - ROW_PAD_X - sw_w
            local sw_y = ry + math.floor((row_h - sw_h) / 2)
            local on = it.checked_func() and true or false
            table.insert(ops, { "rrect", sw_x, sw_y, sw_w, sw_h, on and G.DONE_BG or G.DISABLED_BORDER, sw_h / 2 })
            local knob = sw_h - 10
            local kx = on and (sw_x + sw_w - knob - 5) or (sw_x + 5)
            table.insert(ops, { "rrect", kx, sw_y + 5, knob, knob, WHITE, knob / 2 })
        elseif has_arrow then
            -- 可进入/可调整的项：右侧「›」箭头
            local ax = Layout.VW - SIDE - ROW_PAD_X
            local ay = ry + math.floor((row_h - ROW_ARROW_FONT * Theme.INK_ASCENT) / 2) - 2
            table.insert(ops, T(ax, ay, "›", REGULAR, ROW_ARROW_FONT, sub_color, nil, "right"))
        end
    end
end
function M:_addSettingsOps(ops)
    if self.sub then
        self:_addSettingsSubOps(ops)
    else
        self:_addSettingsMainOps(ops)
    end
end

-- 微读层（1264×1680 基准）绘制项：选网弹层 > 下拉快捷面板 + 状态栏
function M:_wxOps()
    if self.wp then return self.wp:ops() end
    local qp = self._qp
    local open = qp ~= nil and qp:isOpen()
    local ops = {}
    -- 阅读统计固定头部先画（白底盖住滚动内容），随后状态栏压在最上方、面板再压头部
    if self.tab == "stats" then
        for _, op in ipairs(self:_statsHeaderOps()) do ops[#ops + 1] = op end
    end
    for _, op in ipairs(StatusBar.ops(open)) do ops[#ops + 1] = op end
    if open then
        for _, op in ipairs(qp:ops()) do ops[#ops + 1] = op end
    end
    return ops
end

function M:paintTo(bb, x, y)
    self.canvas:setOps(self:buildOps())
    self.canvas:paintTo(bb, x, y)
    -- 阅读统计内容层：微读层空间，在头部（204）与底栏上沿之间裁剪、可上下滚动
    if self.tab == "stats" then
        self.stats_canvas.space = Layout.WX
        self.stats_canvas.clip_top = ST_CONTENT_TOP
        self.stats_canvas.clip_bottom = self:_statsClipBottom()
        self.stats_canvas.offset_y = self.stats_scroll or 0
        self.stats_canvas:setOps(self:_statsContentOps())
        self.stats_canvas:paintTo(bb, x, y)
    end
    -- 状态栏 / 统计固定头部 / 下拉面板 / 选网弹层最后画，盖在页面内容之上
    self.wx_canvas.space = Layout.WX
    self.wx_canvas:setOps(self:_wxOps())
    self.wx_canvas:paintTo(bb, x, y)
end

function M:toDesign(pos)
    return {
        x = (pos.x - (self.dimen.x or 0)) / Layout.s - Layout.OX,
        y = (pos.y - (self.dimen.y or 0)) / Layout.s,
    }
end

-- Legado 页面设计坐标 → 微读层（1264×1680 基准）设计坐标
function M:toWx(pos)
    local wx = Layout.WX
    local ws = wx.s or 1
    return {
        x = pos.x * Layout.s / ws - (wx.OX or 0),
        y = pos.y * Layout.s / ws,
    }
end

-- 点快捷面板「网络名称 >」：先收起面板，再打开全屏选网弹层（规范 §3）
function M:_openWiFiPick()
    local qp = self._qp
    if qp and qp:isOpen() then qp:close() end
    local wp
    wp = WiFiPick.new{
        on_dirty = function(mode) self:repaint(mode or "ui") end,
        on_change = function() self:repaint("ui") end,
        on_close = function()
            if self.wp == wp then self.wp = nil end
            self:repaint("ui")
        end,
    }
    self.wp = wp
    wp:startScan()
    self:repaint("ui")
end

local function swipeUp(dir) return dir == "up" or dir == "north" end
local function swipeDown(dir) return dir == "down" or dir == "south" end

function M:switchTab(tab)
    self.tab = tab
    self.sub = nil
    if tab == "stats" then
        self._report = nil
        self.stats_scroll = 0
    end
    if tab == "settings" then Shelf._cust_reopen = self._reopen_fn end
    self:repaint("full")
end

-- ================= 交互 =================
function M:onTap(_, ges)
    local pos = self:toDesign(ges.pos)

    -- 选网弹层打开时独占触摸（微读层坐标）
    if self.wp then
        self.wp:onTap(self:toWx(pos))
        return true
    end
    local wpos = self:toWx(pos)
    local qp = self._qp
    -- 下拉快捷面板展开时：点收起条 / 面板外 / 顶部状态栏收起；点面板内空白不收起
    if qp and qp:isOpen() then
        local act = qp:onTap(wpos)
        if act == "close" then
            qp:close()
        elseif act == "pick" then
            self:_openWiFiPick()
        end
        return true
    end
    -- 收起态：点状态栏中央 ∨ 展开下拉面板；状态栏其余区域点击不穿透到页面
    if StatusBar.inArrow(wpos) then
        if qp then qp:show() end
        return true
    end
    if wpos.y < StatusBar.HEIGHT then return true end
    -- 顶部 64u 是留给状态栏的区域（微读状态栏 77 design 高与 Legado TOP_RESERVED 64 对齐），应用不响应
    if pos.y < TOP_RESERVED then return true end

    if pos.y >= BottomBar.top() then
        local hit = BottomBar.hit(pos)
        if hit and (hit == "shelf" or hit == "stats" or hit == "settings") then
            if self.tab == hit then self:repaint("ui") else self:switchTab(hit) end
        end
        return true
    end

    if self.tab == "shelf" then
        return self:_tapShelf(pos)
    elseif self.tab == "stats" then
        return self:_tapStats(pos)
    end
    return self:_tapSettings(pos)
end

function M:_tapShelf(pos)
    local m = self:_shelfMetrics()

    local rb = self:_refreshButtonRect(m)
    if pointIn(pos, rb.x, rb.y, rb.w, rb.h) then
        Shelf:refreshShelf(nil, function()
            self.page = 1
            self:repaint("ui")
        end)
        return true
    end

    if m.rec and m.target then
        local btn = self:_recentButtonRect(m.rec, m.target.book)
        if pointIn(pos, btn.x, btn.y, btn.w, btn.h) then
            local target = m.target
            if target and target.book then
                Shelf:openReader(target.book, target.ch, target.img, target.total)
            end
            return true
        end
    end

    if m.total_pages > 1 and pos.y >= m.pager_y and pos.y < m.pager_y + PAGER_H then
        -- 分页栏热区：« 首页 | ‹ 上一页 | 中间页码（无操作）| › 下一页 | » 末页
        -- 边界取相邻图标的中点：0.2225 / 0.3925 / 0.6075 / 0.7775
        local rx = pos.x / Layout.VW
        local target = self.page
        if rx < 0.2225 then
            target = 1
        elseif rx < 0.3925 then
            target = self.page - 1
        elseif rx < 0.6075 then
            target = self.page
        elseif rx < 0.7775 then
            target = self.page + 1
        else
            target = m.total_pages
        end
        if target < 1 then target = 1 end
        if target > m.total_pages then target = m.total_pages end
        if target ~= self.page then
            self.page = target
            self:repaint("full")
        end
        return true
    end

    if pos.y >= m.grid_top then
        for slot = 1, PAGE_SIZE do
            local r, c = math.floor((slot - 1) / GRID_COLS), (slot - 1) % GRID_COLS
            local x = SIDE + c * (m.cover_w + m.grid_gap)
            local y = m.grid_top + r * m.row_pitch
            if pointIn(pos, x, y, m.cover_w, m.cover_h) then
                local book = m.books[(self.page - 1) * PAGE_SIZE + slot]
                if book then Shelf:openChapterDialog(book) end
                return true
            end
        end
    end
    return true
end

-- 阅读统计点击（按《微信读书_阅读统计规范》§4）：
--   头部 y < 204：y >= 140 点周/月/年/总切周期；否则 x < 180 上一周期 / x > VW-180 下一周期（禁未来；总无箭头）
function M:_tapStats(pos)
    local wpos = self:toWx(pos)
    local VW = Layout.WX.VW or Layout.WVW
    if wpos.y < ST_HEADER_BOTTOM then
        if wpos.y >= ST_TAB_SCREEN_Y then
            local tab_w = math.floor(VW / #PERIOD_ORDER)
            local idx = math.floor(wpos.x / tab_w) + 1
            local key = PERIOD_ORDER[idx]
            if key and self.period ~= key then
                self.period = key
                self.offset = 0
                self.stats_scroll = 0
                self._report = nil
                self:repaint("full")
            end
        elseif self.period ~= "all" and self:getReport() then
            if wpos.x < 180 then
                self.offset = self.offset - 1
                self.stats_scroll = 0
                self._report = nil
                self:repaint("ui")
            elseif wpos.x > VW - 180 and self.offset < 0 then
                self.offset = self.offset + 1
                self.stats_scroll = 0
                self._report = nil
                self:repaint("ui")
            end
        end
        return true
    end
    -- 内容区点击不响应（上下滑动走 onSwipe）
    return true
end

function M:_activateTile(tile)
    if tile.key == "quit" then
        self:exit()
    elseif tile.key == "about" then
        -- 不再弹窗：点进「关于」整页，里面用卡片写完所有关于内容
        self.sub = { title = "关于", kind = "about" }
        self:repaint("full")
    else
        local builders = {
            server = function() return Shelf:serverItems() end,
            download = function()
                -- 预下载与存储缓存合并为「下载与缓存」：预取/整章预下载 + 缓存上限/自动清理/清空缓存
                local items = {}
                for _, it in ipairs(Shelf:prefetchItems()) do items[#items + 1] = it end
                for _, it in ipairs(Shelf:storageItems()) do items[#items + 1] = it end
                return items
            end,
            display = function() return Shelf:displayItems() end,
        }
        if builders[tile.key] then
            self.sub = { title = tile.title, build = builders[tile.key] }
            Shelf._cust_reopen = self._reopen_fn
            self:repaint("full")
        end
    end
end

function M:_activateSubItem(it)
    local title = it.text_func and it.text_func() or (it.text or "")
    if it.sub_item_table_func or it.sub_item_table then
        local sb = it.sub_item_table_func or function() return it.sub_item_table end
        self.sub = { title = title, build = sb }
        Shelf._cust_reopen = self._reopen_fn
    elseif it.callback then
        pcall(it.callback, nil)
    end
    self:repaint("ui")
end

function M:_tapSettings(pos)
    if self.sub then
        local bk = self:_backButtonRect()
        if pointIn(pos, bk.x, bk.y, bk.w, bk.h) or pos.y < TITLE_TOP + TITLE_LINE then
            self.sub = nil
            self:repaint("full")
            return true
        end
        if self.sub.kind == "about" then return true end
        local items = self.sub.build() or {}
        local rows_top, row_h, gap = self:_subRowLayout(#items)
        for i, it in ipairs(items) do
            local ry = rows_top + (i - 1) * (row_h + gap)
            if pos.y >= ry and pos.y < ry + row_h then
                if it.enabled ~= false then self:_activateSubItem(it) end
                return true
            end
        end
        return true
    end

    local L = self:_tileLayout()
    local tiles = self:getTiles()
    for i, tile in ipairs(tiles) do
        local x, y, w, h = self:_tileRect(L, i)
        if pointIn(pos, x, y, w, h) then
            self:_activateTile(tile)
            return true
        end
    end
    return true
end

function M:onSwipe(_, ges)
    local dir = (ges and ges.direction) or ""
    local up, down = swipeUp(dir), swipeDown(dir)

    -- 选网弹层：上滑上一页 / 下滑下一页（规范 §3 与微读 wifipick 一致）
    if self.wp then
        self.wp:onSwipe(dir)
        return true
    end
    local qp = self._qp
    -- 下拉面板展开时：面板内上滑收起；其余滑动不穿透到下面页面
    if qp and qp:isOpen() then
        if up then qp:close() end
        return true
    end
    -- 顶边下滑（起点在最上方 120 设计像素内）展开下拉快捷面板（规范 §2.1）
    if down and ges and ges.pos then
        local wpos = self:toWx(self:toDesign(ges.pos))
        if wpos.y < 120 then
            if qp then qp:show() end
            return true
        end
    end

    -- 阅读统计：内容区上下滑动滚动（上滑看后面，下滑回前面）
    if self.tab == "stats" then
        if up then
            self:_statsScrollBy(180)
        elseif down then
            self:_statsScrollBy(-180)
        end
        return true
    end

    if self.tab == "shelf" then
        local total_pages = math.max(1, math.ceil(#self:books() / PAGE_SIZE))
        if up and self.page < total_pages then
            self.page = self.page + 1
            self:repaint("ui")
            return true
        elseif down and self.page > 1 then
            self.page = self.page - 1
            self:repaint("ui")
            return true
        end
    end
    return false
end

-- 下拉面板滑块拖动（按住 / 拖动 / 松手提交）
function M:onHold(_, ges)
    if self.wp or not (self._qp and self._qp:isOpen()) then return false end
    self._qp:onHold(self:toWx(self:toDesign(ges.pos)))
    return true
end

function M:onHoldPan(_, ges)
    if self.wp or not (self._qp and self._qp:isOpen()) then return false end
    self._qp:onHoldPan(self:toWx(self:toDesign(ges.pos)))
    return true
end

function M:onHoldRelease()
    if self.wp or not (self._qp and self._qp:isOpen()) then return false end
    self._qp:onHoldRelease()
    return true
end

-- 真实事件流: Event:new("KeyPress", keyObj) 只有 1 个实参 -> handleEvent 调 onKeyPress(self, keyObj)，
-- 传入的是 Key 对象 ({key="Back", modifiers=...}) 而非字符串；单测直接调 onKeyPress(nil, "Back") 时
-- 参数落在第二位。两种写法都接受，否则硬件返回键在首页永远不生效。
function M:onKeyPress(key, alt)
    local k = alt or key
    local name = type(k) == "table" and k.key or k
    if name == "Back" then
        if self.wp then
            self.wp:close()
        elseif self._qp and self._qp:isOpen() then
            self._qp:close()
        elseif self.sub then
            self.sub = nil
            self:repaint("full")
        else
            self:exit()
        end
        return true
    end
    return false
end

M._tabs = TABS
M._labels = TAB_LABELS

return M