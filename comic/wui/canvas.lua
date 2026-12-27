-- 按绝对像素坐标画界面的组件：页面先算出一串绘制项（文字、图片、矩形、线），这里按顺序画，
-- 可以整体加一个纵向偏移（列表滚动）。这样能按参照截图里的坐标逐个摆放，不受布局容器的间距影响。
--
-- 所有绘制项的坐标、尺寸、字号都按所在层的设计像素写：
--   * 默认页面层用 Layout（Legado 基准 1072×1448，见 comic/wui/layout.lua），乘 Layout.s 换算到实际屏幕像素；
--   * 传入 space（如 Layout.WX：微读状态栏/下拉面板/选网弹层，1264×1680 基准）时改按该层的 s / VW / OX 换算。
--
-- 绘制项：
--   { "text", x, ink_top, text, face, color?, max_width?, align? }  ink_top 是墨迹顶部；align 为 "center" / "right" 时 x 是中心 / 右边界
--   { "image", x, y, file, w, h, stretch? }  默认等比缩放到 w×h 以内、居中；stretch=true 时直接拉伸铺满
--   { "rect", x, y, w, h, color }
--   { "frame", x, y, w, h, border, color, radius? }  只画边框
--   { "invert", x, y, w, h }          反色（选中的文字）
--   { "darken", x, y, w, h, k }       把底下的像素压暗 k（0~1），用来标出自己的划线
--   { "shade", x, y, w, h, border, intensity }  边框处把底下的像素按比例压暗（官方封面描边：白底上是 187）
--   { "hline", x, y, w, thickness, color }
--   { "vline", x, y, h, thickness, color }
--   { "widget", x, y, widget }        任意 KOReader 组件（内部已按实际像素建好）
local Blitbuffer = require("ffi/blitbuffer")
local ImageWidget = require("ui/widget/imagewidget")
local RenderText = require("ui/rendertext")
local TextWidget = require("ui/widget/textwidget")
local Widget = require("ui/widget/widget")

local Layout = require("comic/wui/layout")
local Theme = require("comic/wui/theme")

local Canvas = Widget:extend{
    ops = nil,       -- 绘制项
    space = nil,     -- 绘制空间（nil = 默认 Legado 页面层 Layout；Layout.WX = 微读状态栏/面板层）
    offset_y = 0,    -- 向上滚动的像素（设计像素）
    clip_top = nil,  -- 只画这个纵向范围内的项（滚动区域，设计像素）；部分越界的项照常画，由上层盖住
    clip_bottom = nil,
}

function Canvas:init()
    self.ops = self.ops or {}
    self.cache = {}
end

function Canvas:setOps(ops)
    self.ops = ops
    self.cache = {}
end

-- 设计像素 → 实际像素
local function rx(v, s) return math.floor(v * s + 0.5) end
local function rs(v, s) return math.max(1, math.floor(v * s + 0.5)) end

-- 超宽时截断，末尾画省略号。官方（安卓）的省略号是 Roboto 的“…”：贴着基线的三个小点，总宽约 17px，
-- 比汉字字体里的“...”（24px）窄，能多放一个字。这里截断后另外画三个点（见 paintOp），返回截断后的文字
-- 注意：宽度都在设计像素下比较（传进来的 max_width 是设计像素）。
local ELLIPSIS_W = 17
local function truncate(text, face, max_width, s)
    local function width(t) return RenderText:sizeUtf8Text(0, math.huge, face, t, true, false).x / s end
    if width(text) <= max_width then return text, false end
    local chars = {}
    for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do chars[#chars + 1] = ch end
    local lo, hi = 0, #chars
    while lo < hi do
        local mid = math.floor((lo + hi + 1) / 2)
        if width(table.concat(chars, "", 1, mid)) + ELLIPSIS_W <= max_width then lo = mid else hi = mid - 1 end
    end
    return table.concat(chars, "", 1, lo), true
end

-- 文字和图片组件建一次，翻页时复用
local function textWidget(op, s)
    local text = op[4]
    if op[7] then text, op.dots = truncate(op[4], op[5], op[7], s) end
    -- 粗体直接用 tfont 对应的粗体字形文件，不再额外传 bold（避免对已加粗的 UI 字体二次合成加粗）
    local w = TextWidget:new{
        text = text,
        face = op[5],
        fgcolor = op[6] or Blitbuffer.COLOR_BLACK,
        padding = 0,
    }
    -- 墨迹顶部 → 文字框顶部（按实际像素字号算）
    op.box_dy = w:getBaseline() - math.floor(Theme.INK_ASCENT * rx(op.px or 40, s) + 0.5)
    return w
end

function Canvas:widgetFor(i, op)
    local w = self.cache[i]
    if w then return w end
    local s = (self.space or Layout).s
    local kind = op[1]
    if kind == "text" then
        w = textWidget(op, s)
    elseif kind == "image" then
        local path = op[4] or ""
        -- res 下的 svg / tab / paging / reading 图标是“黑图标透明白底”，夜间模式硬件反色后要显示成白图标，
        -- 所以标记成 is_icon（ImageWidget 不会再把它们预先反色，否则会变成白底黑图标块）
        local is_icon = path:find("/res/", 1, true) ~= nil and path:find("%.svg$") ~= nil
            or path:find("/res/tab_", 1, true) ~= nil
            or path:find("/res/paging_", 1, true) ~= nil
            or path:find("/res/reading_back", 1, true) ~= nil
            or path:find("/res/icon_reader_access_", 1, true) ~= nil
        local scale_factor = 0
        if op.stretch then scale_factor = nil end
        w = ImageWidget:new{ file = op[4], width = rs(op[5], s), height = rs(op[6], s),
            scale_factor = scale_factor, alpha = true, is_icon = is_icon }
    elseif kind == "widget" then
        w = op[4]
    end
    self.cache[i] = w
    return w
end

-- 返回设计像素下的顶部和高度
local function opBounds(op, s)
    local kind = op[1]
    if kind == "text" then return op[3], op.px or 40 end
    if kind == "image" then return op[3], op[6] end
    if kind == "rect" or kind == "rrect" or kind == "frame" or kind == "shade" or kind == "invert" or kind == "darken" then return op[3], op[5] end
    if kind == "hline" then return op[3], op[5] end
    if kind == "vline" then return op[3], op[4] end
    if kind == "widget" then return op[3], op[4]:getSize().h / (s or Layout.s) end
    if kind == "lighten" then return op[3], op[5] end
    if kind == "circle_mask" or kind == "ring" or kind == "disc" then return op[3] - op[4] - (kind == "disc" and 0 or op[5]), 2 * (op[4] + (kind == "disc" and 0 or op[5])) end
    return 0, 0
end

function Canvas:paintTo(bb, x, y)
    local s = (self.space or Layout).s
    local dy = -self.offset_y
    for i, op in ipairs(self.ops) do
        local top, h = opBounds(op, s)
        local vis_top = top + dy
        if (not self.clip_top or vis_top + h > self.clip_top) and (not self.clip_bottom or vis_top < self.clip_bottom) then
            self:paintOp(bb, x, y + rx(dy, s), i, op)
        end
    end
end

function Canvas:paintOp(bb, x, y, i, op)
    local kind = op[1]
    local sp = self.space or Layout
    local s = sp.s
    local ox = sp.OX or 0
    local full_w = sp.full_w or sp.VW
    local function Y(v) return math.floor(v * s + 0.5) end
    local function X(v) return math.floor((v + ox) * s + 0.5) end
    -- 整屏宽的背景/分隔线（x=0 且宽度占满设计宽）横屏时铺满实际屏幕，不跟着界面居中列留白
    local function fullW(v, w) return v <= 0.5 and w >= sp.VW - 0.5 end
    if kind == "rect" then
        if fullW(op[2], op[4]) then
            bb:paintRect(x, y + Y(op[3]), rs(full_w, s), rs(op[5], s), op[6])
        else
            bb:paintRect(x + X(op[2]), y + Y(op[3]), rs(op[4], s), rs(op[5], s), op[6])
        end
    elseif kind == "lighten" then
        bb:lightenRect(x + X(op[2]), y + Y(op[3]), rs(op[4], s), rs(op[5], s), op[6])
    elseif kind == "circle_mask" then
        -- 把 (cx, cy) 为圆心、半径 r 以外到外接正方形的部分涂成 color（头像裁圆）
        bb:paintCircle(x + X(op[2]), y + Y(op[3]), rs(op[4] + op[5], s), op[6], rs(op[5], s))
    elseif kind == "ring" then
        bb:paintCircle(x + X(op[2]), y + Y(op[3]), rs(op[4], s), op[6], rs(op[5], s))
    elseif kind == "disc" then
        -- 实心圆：{ "disc", cx, cy, r, color }
        bb:paintCircle(x + X(op[2]), y + Y(op[3]), rs(op[4], s), op[5], rs(op[4], s))
    elseif kind == "rrect" then
        bb:paintRoundedRect(x + X(op[2]), y + Y(op[3]), rs(op[4], s), rs(op[5], s), op[6], rs(op[7] or 0, s))
    elseif kind == "frame" then
        local bw, color, radius = rs(op[6], s), op[7], op[8]
        if radius and radius > 0 then
            bb:paintBorder(x + X(op[2]), y + Y(op[3]), rs(op[4], s), rs(op[5], s), bw, color, rs(radius, s))
        else
            bb:paintBorder(x + X(op[2]), y + Y(op[3]), rs(op[4], s), rs(op[5], s), bw, color)
        end
    elseif kind == "darken" then
        bb:darkenRect(x + X(op[2]), y + Y(op[3]), rs(op[4], s), rs(op[5], s), op[6])
    elseif kind == "invert" then
        bb:invertRect(x + X(op[2]), y + Y(op[3]), rs(op[4], s), rs(op[5], s))
    elseif kind == "shade" then
        local bx, by, bw, bh, t, k = x + X(op[2]), y + Y(op[3]), rs(op[4], s), rs(op[5], s), rs(op[6], s), op[7]
        bb:darkenRect(bx, by, bw, t, k)
        bb:darkenRect(bx, by + bh - t, bw, t, k)
        bb:darkenRect(bx, by + t, t, bh - 2 * t, k)
        bb:darkenRect(bx + bw - t, by + t, t, bh - 2 * t, k)
    elseif kind == "hline" then
        if fullW(op[2], op[4]) then
            bb:paintRect(x, y + Y(op[3]), rs(full_w, s), rs(op[5], s), op[6])
        else
            bb:paintRect(x + X(op[2]), y + Y(op[3]), rs(op[4], s), rs(op[5], s), op[6])
        end
    elseif kind == "vline" then
        bb:paintRect(x + X(op[2]), y + Y(op[3]), rs(op[5], s), rs(op[4], s), op[6])
    elseif kind == "text" then
        local w = self:widgetFor(i, op)
        local tx = X(op[2])
        if op[8] == "center" then tx = tx - math.floor(w:getSize().w / 2)
        elseif op[8] == "right" then tx = tx - w:getSize().w end
        w:paintTo(bb, x + tx, y + Y(op[3]) - op.box_dy)
        if op.dots then
            -- 三个 3×3 的点，间距 5.5px，底边落在基线上（官方截图实测）
            local dx = x + tx + w:getSize().w + 2
            local bottom = y + Y(op[3]) + math.floor(0.84 * rx(op.px or 40, s) + 0.5)
            for k = 0, 2 do
                bb:paintRect(dx + math.floor(k * 5.5 * s), bottom - rs(3, s), rs(3, s), rs(3, s), op[6] or Blitbuffer.COLOR_BLACK)
            end
        end
    elseif kind == "image" or kind == "widget" then
        -- 图片文件损坏/格式不支持时不让整个页面崩溃，跳过这一张即可
        local ok = pcall(function() self:widgetFor(i, op):paintTo(bb, x + X(op[2]), y + Y(op[3])) end)
        if not ok then
            local logger = require("logger")
            logger.warn("legado comic canvas: image load failed", op[4])
        end
    end
end

-- 文字宽度（设计像素）；space 非空时按该层（如微读 1264 基准 Layout.WX）计
function Canvas.textWidth(text, weight, px, space)
    local s = space and space.s or Layout.s
    return RenderText:sizeUtf8Text(0, math.huge, Theme.face(weight, px, space), text, true, false).x / s
end

-- 文字绘制项的构造函数：记下字号（设计像素），供墨迹对齐用。
-- 规范 §0：页面层文字先取 max(28, 设计字号)，所以这里把小于 28 的字号夹到 28，保证排版框和实际字形一致；
-- 微读层（传了 space）保持规范原字号，不夹。
function Canvas.text(x, ink_top, text, weight, px, color, max_width, align, space)
    px = tonumber(px) or 28
    if not space then px = math.max(28, px) end
    return { "text", x, ink_top, text, Theme.face(weight, px, space), color, max_width, align, px = px }
end

-- 多行文字（简介等），自动换行，最多 max_lines 行
-- 注意：返回两个值，table.insert(ops, Canvas.textBox(...)) 会把行数当成插入位置而崩溃，要写成 table.insert(ops, (Canvas.textBox(...)))
-- 多行文字。line_height 是行距（占字号的比例，默认 0.6 即行高 1.6 倍字号）。
-- 第二个返回值是实际行数（超过 max_lines 时按 max_lines 算，末行带省略号）
function Canvas.textBox(x, y, width, text, weight, px, color, max_lines, line_height)
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local s = Layout.s
    local face = Theme.face(weight, px)
    line_height = line_height or 0.6
    local real_px = rx(px, s)
    -- 实际行高按 face 的字号算（包含界面字号缩放，比设计 px 略大），多留几个像素免得最后一行被挤掉；
    -- 只按 rx(px) 算会忽略界面字体缩放，导致设定 max_lines 时显示的行数变少/截字
    local face_px = face.size or real_px
    local w = TextBoxWidget:new{
        text = text, face = face, width = rs(width, s), fgcolor = color,
        height = max_lines and math.ceil(face_px * (1 + line_height) * max_lines) + 4 or nil,
        height_overflow_show_ellipsis = max_lines ~= nil, line_height = line_height,
    }
    local lines = #(w.vertical_string_list or {})
    if max_lines then lines = math.min(lines, max_lines) end
    -- 这个 widget 内部已是实际像素，paintOp 里按设计坐标定位（widget 自身尺寸不参与缩放）
    w._weread_real = true
    return { "widget", x, y, w }, math.max(lines, 1)
end

return Canvas
