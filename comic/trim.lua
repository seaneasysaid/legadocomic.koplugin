-- 漫画白边裁剪: 只裁上下两条边 —— 从上/下往里扫, 找第一条"不是背景"的线, 把外面那圈切掉。
-- 左右一律不裁: 漫画页左右常贴着分镜、对话气泡、出血画面, 横向裁极易误伤内容。
--
-- 只做背景边: 一条线上"墨迹"(明显偏离背景色的像素)占比 < MAX_INK 才算背景线。
-- 关键: 水印无论深浅都是稀疏笔画(浅灰英文字 / 深色中文广告字都只占一行小部分),
-- 墨迹占比低; 真正的漫画网点/人物行是大片深色, 占比高。用密度判别才能同时吃掉
-- 浅灰英文水印和深色中文水印(如 colamanga.com观看,享无广告体验!)。
-- 对话气泡(顶弧/尾巴)、拟声字、分镜框都算内容, 有专门的气泡软带回退保护, 切不到。
-- 长条 webtoon 本来没白边 -> 上下第一次扫描就命中内容 -> 裁 0 -> 原样返回, 零影响。
--
-- 安全闸(见 M.trim 末尾): 上下单边最多裁 MAX_SIDE、内容高度最少留 MIN_KEEP、
-- 检测到"整幅都是背景"或"裁成一条线"时一律放弃、返回原图。宁可少裁, 不能把页面弄没。
local logger = require("logger")

-- ffi 只在真机上有(fengari 测试环境没有), 所以不能无条件 require
local has_ffi, ffi = pcall(require, "ffi")
local BB = require("ffi/blitbuffer")

local M = {}

-- 判"墨迹"用相对背景的差分, 而非绝对灰度: 扫描件的浅灰底(灰度 230~245)同样是背景,
-- 用绝对阈值会把整片浅灰底当成墨 -> 扫描第一步就停 -> 裁不动。背景灰度由每条边最外带
-- 采样估出(见 estimate_bg), 偏离它超过 INK_DELTA 的像素才算墨迹。纯白/浅灰/黑底通吃。
local INK_DELTA = 20
-- 一行墨迹占比 < 它就算背景线。水印(浅灰英文字 / 深色中文广告字)都是稀疏笔画, 覆盖率低;
-- 真正的漫画画面(网点/人物)是大片墨, 覆盖率高。0.32 能吞掉约 25% 覆盖的中文水印,
-- 又不会误判 33%+ 的画面行。
local MAX_INK   = 0.32
local COARSE    = 4     -- 粗扫步长
local BG_BAND   = 4     -- 估背景时取最外侧几行/列
local BG_STEP   = 4     -- 估背景采样步长
local MAX_SIDE    = 0.28  -- 单边最多裁掉 28%, 超过就认定检测跑偏
local MIN_KEEP    = 0.45  -- 裁完内容区至少还得占原尺寸的 45%
local MIN_SIZE    = 32    -- 小于这个尺寸的图不裁(缩略图/图标)

-- 造一个 read(x, y) -> 0..255 灰度值的读取函数, 已处理黑白反色。
-- BB8 走 FFI 直接读字节(比 getPixel 快一个量级); 其它格式退回 getPixel。
local function make_reader(bb)
    local inverse = false
    if bb.getInverse then
        local ok, v = pcall(function() return bb:getInverse() end)
        inverse = ok and v == 1
    end
    if has_ffi and bb.data and bb.stride and bb:getType() == BB.TYPE_BB8 then
        local p = ffi.cast("uint8_t*", bb.data)
        local stride = bb.stride
        if inverse then
            return function(x, y) return 255 - p[y * stride + x] end
        end
        return function(x, y) return p[y * stride + x] end
    end
    return function(x, y)
        local v = bb:getPixel(x, y):getColor8().a
        if inverse then return 255 - v end
        return v
    end
end

-- 一条线的墨迹覆盖率。bg = 该边背景基准, 偏离 INK_DELTA 算墨迹。
local function ink_ratio(read, len, fixed, horizontal, step, bg)
    local ink, total = 0, 0
    local i = 0
    while i < len do
        local v = horizontal and read(i, fixed) or read(fixed, i)
        if v < bg - INK_DELTA or v > bg + INK_DELTA then ink = ink + 1 end
        total = total + 1
        i = i + step
    end
    if total == 0 then return 0 end
    return ink / total
end

-- 覆盖率低于它视为纯背景(容忍几个噪点)。气泡顶弧是极细的线, 单行覆盖率可能只有 2%,
-- 阈值定 0.02 会被弧线中间的稀疏行误判成纯白缝, 导致气泡弧回退提前中断、顶弧被切。
-- 真正的纯白行覆盖率是 0, 0.01 能干净地区分"纯白"和"稀疏弧线"。
local PURE_RATIO = 0.01

-- 该行墨迹像素的平均灰度。气泡弧是浅灰细线(接近背景, 平均灰度高), 文字水印是深色实心
-- (平均灰度低)。回退保护只认浅色墨迹 = 气泡弧, 深色文字水印照裁不误。
local function ink_mean_value(read, len, fixed, horizontal, bg)
    local sum, n = 0, 0
    for i = 0, len - 1 do
        local v = horizontal and read(i, fixed) or read(fixed, i)
        if v < bg - INK_DELTA or v > bg + INK_DELTA then sum = sum + v; n = n + 1 end
    end
    if n == 0 then return 255 end
    return sum / n
end

local FAINT_INK = 150  -- 墨迹平均灰度 > 它 = 浅色(气泡弧), <= 它 = 深色(文字水印)
-- 气泡弧保护用纯结构判据, 绝不看"墨迹平均灰度/浅深同时出现":
-- 真机 KOReader 渲染的灰度/对比度和本地 Pillow 不一致, 任何依赖绝对覆盖率的硬阈值
-- 都会漂移 -> edge 卡在正文/灰底行 -> 整条气泡被切掉。改用两条与绝对灰度无关的结构特征:
--   ① 一路铺到纯白边(hit_white): 纯白是可靠锚点, gamma 怎么变纯白还是纯白;
--      水印带厚过 guard_max 会被截断、正文撞实心行会中断, 都到不了白边。
--   ② 覆盖率梯度(内密外疏): 气泡弧带从白边的稀疏弧(r~0.02)向内的灰底(r~0.3)递增;
--      文字水印是竖笔画, 行行覆盖率恒定。用梯度区分二者, 不看绝对灰度。
-- 不要求"墨迹横向铺开多个桶" —— 左右侧只有单个气泡贴边时弧只占画面一小段, spread 1~2。
local MIN_ARC_RUN = 8     -- 连续软带至少这么多行才算气泡
-- 回退带上界 HIGH_INK 必须高于 MAX_INK: 气泡常画在一层灰底上, 该灰底覆盖率在
-- MAX_INK(0.32)上下波动(本地 0.25~0.31, 真机 gamma 拉伸后可达 0.33+)。若用 MAX_INK
-- 当硬断, 灰底行会一步 break 掉整个回退 -> 气泡被切(真机实测 T=88)。放宽到 0.5,
-- 只让真正的实心正文/黑块 break; 灰底行靠下面的梯度判据与恒定水印区分。
local HIGH_INK     = 0.5
local GRAD_MIN     = 0.05 -- 内密外疏的最小覆盖率差, 低于它视为恒定水印

local function bubble_band_top(read, len, edge, horizontal, bg, outward, limit, guard_max)
    local rs = {}              -- 走过的每行覆盖率: rs[1] 最内(靠正文), rs[#rs] 最外(靠白边)
    local outermost, hit_white = edge, false
    local j = edge + outward
    while j >= 0 and j < limit and #rs < guard_max do
        local r = ink_ratio(read, len, j, horizontal, 1, bg)
        if r < PURE_RATIO then hit_white = true; break end  -- 碰到纯白边, 软带完整
        if r > HIGH_INK then break end          -- 真正实心正文/黑块
        outermost = j
        rs[#rs + 1] = r
        j = j + outward
    end
    if not hit_white or #rs < MIN_ARC_RUN then return edge end
    -- 带里出现 MAX_INK~HIGH_INK 的中等密度行(灰底/水印): 要求内密外疏梯度才认气泡。
    -- 全是稀疏行(<MAX_INK)的走原逻辑(guard_max 已能挡住紧贴正文的薄水印), 不额外设限。
    local has_mid = false
    for i = 1, #rs do
        if rs[i] > MAX_INK then has_mid = true; break end
    end
    if has_mid then
        local n = math.min(3, math.floor(#rs / 2))
        local inner, outer = 0, 0
        for i = 1, n do inner = inner + rs[i] end
        for i = 0, n - 1 do outer = outer + rs[#rs - i] end
        if inner / n <= outer / n + GRAD_MIN then return edge end  -- 恒定覆盖率 = 水印, 照裁
    end
    return outermost  -- 回退到软带最外侧(弧尖外的白边)
end

-- 待裁带里是否存在"成块连片的深色内容"(人物头发、衣角、道具出血)。
-- 判据: 逐行找最长连续"明显深于背景"的像素段; 若带内有多行该段 >= BLEED_RUN 宽,
-- 说明有具体形象压在本该是白边的区域里 -> 该边不裁。
-- 白边/水印/文字都是零散的点或很短的笔画, 连续段远达不到 BLEED_RUN。
-- 真机实测: 出血插画(人物头顶伸进白边)每行连续段 195~349px; 纯白边行是 0。
-- BLEED_RUN 取 40: 小片贴边内容(十几 px 的分镜角)不算出血, 照常裁; 只有大块形象才拦。
local BLEED_RUN      = 40   -- 连续深色段达到这个宽度才算"大块出血内容"
local BLEED_DARK     = 60   -- 比背景暗这么多才算深色(排除浅灰底噪点)
local BLEED_MIN_ROWS = 3    -- 带里至少这么多行有块状内容 -> 判为出血画面
local function has_bleed_content(read, len, band_start, band_len, horizontal, bg)
    if band_len < 1 then return false end
    local hits = 0
    for q = band_start, band_start + band_len - 1 do
        local run, best = 0, 0
        for i = 0, len - 1 do
            local v = horizontal and read(i, q) or read(q, i)
            if v < bg - BLEED_DARK then
                run = run + 1
                if run > best then best = run end
            else
                run = 0
            end
        end
        if best >= BLEED_RUN then
            hits = hits + 1
            if hits >= BLEED_MIN_ROWS then return true end
        end
    end
    return false
end

-- 背景线 = 墨迹覆盖率 < MAX_INK
local function is_bg_line(read, len, fixed, horizontal, step, bg)
    return ink_ratio(read, len, fixed, horizontal, step, bg) < MAX_INK
end

-- "分镜框横线" = 一条/几条横贯整宽的实线, 且往里紧跟着变稀疏(框内是画面/白底)。
-- 判据(全部逐像素 step=1):
--   ① 该行墨迹占比 >= FRAME_INK(0.7) —— 白边/水印/气泡弧远达不到;
--   ② 往里第 FRAME_THIN 行明显变稀(< FRAME_THIN_INK) —— 说明密行只是"一条线",
--      而满版内容块往里会持续密集, 不会被误判。
-- 分镜框线若不保护, 裁到它会把框线和框内画面一起切掉。
local FRAME_INK      = 0.7
local FRAME_THIN     = 5      -- 往里看第几行(分镜框线常 2~4px 粗, 看 5 行才越过它)
local FRAME_THIN_INK = 0.5    -- 那行足够稀疏 -> 密行是框线而非内容块
local function frame_line(read, len, fixed, horizontal, bg, inward, limit)
    if fixed < 0 or fixed >= limit then return false end
    if ink_ratio(read, len, fixed, horizontal, 1, bg) < FRAME_INK then return false end
    local k = fixed + inward * FRAME_THIN
    if k < 0 or k >= limit then return false end
    return ink_ratio(read, len, k, horizontal, 1, bg) < FRAME_THIN_INK
end

-- 逐边估背景灰度: 取该边最外侧 BG_BAND 行/列的采样中位数。
-- 关键: 不能四角统一平均 — 若某角贴着深色内容(如右上角黑底分镜), 会把基准拖偏,
-- 导致另一边的浅灰边被误判为墨。每条边只看自己那一侧的最外带, 中位数抗贴边内容。
-- 背景基准 + 平坦度。返回 (中位数灰度, 中位绝对偏差 MAD)。
-- MAD 用来区分"可裁的空白边"和"贴边的真实画面":
--   纯白/纯黑/纯色边 -> 像素都挤在同一个值 -> MAD≈0 -> 可裁;
--   满版的深灰石头/网点(即使整体偏暗) -> 有明显纹理 -> MAD 大 -> 不可裁。
-- 这正是"深灰满版画面被反复裁成窄条"的根治点: 不能只看灰度接近边缘, 还得够平坦。
local function estimate_bg(read, len, limit, horizontal, from_start)
    local samples = {}
    for band = 0, BG_BAND - 1 do
        local line = from_start and band or (limit - 1 - band)
        if line >= 0 and line < limit then
            local x = 0
            while x < len do
                samples[#samples + 1] = horizontal and read(x, line) or read(line, x)
                x = x + BG_STEP
            end
        end
    end
    if #samples == 0 then return 255, 0, 0 end
    table.sort(samples)
    local med = samples[math.floor(#samples / 2) + 1]
    local devs, bright = {}, 0
    for i = 1, #samples do
        devs[i] = math.abs(samples[i] - med)
        if samples[i] > 200 then bright = bright + 1 end
    end
    table.sort(devs)
    return med, devs[math.floor(#devs / 2) + 1], bright / #samples
end

local EDGE_FLAT_MAD = 5  -- 边缘带 MAD <= 它才算"平坦空白边"; 超过说明贴着真实画面, 不裁
-- 深色边一律不裁: 漫画页的边若是深色(med<80), 几乎总是"满版画面贴到页边"(深灰底、
-- 白描边大字、黑底分镜), 是可裁白边的反面。
-- 特别注意"纯黑边"(med≈0): 看起来像可以裁的黑边, 实际在真机缓存里一张都没有——那些
-- med=3 的顶边全是黑底漫画的画面本身(黑底+白描边文字), 裁掉就把文字上半切了。
-- 所以下界不设, 深色边(med<80)一律判内容。宁可少裁, 不切内容。
local EDGE_DARK_MAX = 80

-- 从 from_start 端往里扫, 返回第一个"非背景"的线号; 整条边都是背景则返回 nil。
-- 先按 COARSE 粗扫定位, 再在 [approx-COARSE, approx] 内用步长 1 精修。
-- bg 由 estimate_bg 逐边估出, 不共用四角平均。
local function find_edge(read, len, limit, horizontal, from_start)
    local bg, edge_mad, edge_bright = estimate_bg(read, len, limit, horizontal, from_start)
    -- 边缘带不平坦(贴着有纹理的真实画面) 或 边缘是深色(满版画面贴边) -> 这条边不裁。
    -- 返回 limit-1... 的哨兵让调用方算出"该边裁量=0"。具体用 from_start 决定:
    -- from_start=true 时返回 0 表示该边第一个像素就是内容; false 时返回 limit-1 同理。
    if edge_mad > EDGE_FLAT_MAD or bg < EDGE_DARK_MAX then
        return from_start and 0 or (limit - 1)
    end
    local i, dir
    if from_start then i, dir = 0, COARSE
    else i, dir = limit - 1, -COARSE end

    -- 孤立水印带跳过: 顶部/底部常有密集深色文字水印(如 www.baozimh.com), 覆盖率超阈值被
    -- 当成"内容边界"。判据不依赖水印行的覆盖率高低(粗体/细体都算), 只看结构性特征:
    --   1) edge 处墨迹是深色(浅灰气泡弧/高光不算) -> 用 ink_mean_value 判定
    --   2) edge 往里是一段薄墨带(含行间小空隙), 总厚 <= BAND_MAX
    --   3) 紧跟着一段长且连续的纯背景间隔(宽白), >= GAP_MIN
    -- 真正正文/分镜框往里是延续内容, 不会出现长纯白间隔 -> 不跳过。气泡弧是浅色 -> 不跳过。
    -- 阈值按边长比例: 1680px 大图上水印带约50px(3%)、间隔约90px(5%)。
    local BAND_MAX  = math.max(6, math.floor(limit * 0.04))  -- 水印带(含行距)最厚 4% 边长
    local GAP_MIN   = math.max(4, math.floor(limit * 0.03))  -- 带后长纯白间隔至少 3% 边长
    -- 带后的"纯背景间隔"必须用严格阈值: 气泡尾巴尖那几行覆盖率 0.2~0.28, 用 MAX_INK(0.32)
    -- 会被当纯背景连成一段, 触发跳过把气泡尾巴切掉。真正水印后的宽白行覆盖率≈0, 0.03 够用。
    local GAP_PURE  = 0.03
    local function isolated_watermark_skip(edge)
        local d = from_start and 1 or -1
        -- 只处理深色墨迹: 浅灰气泡弧(mean>FAINT_INK)不碰, 避免误伤气泡保护
        if ink_mean_value(read, len, edge, horizontal, bg) > FAINT_INK then return 0 end
        -- 找 edge 往里最长的"连续纯背景段"。水印后的宽白间隔是纯白的, 形成长段;
        -- 正文里的分镜白缝很短, 达不到 GAP_MIN。记录该段起点距离 edge 的距离(band厚)。
        local scan_max = BAND_MAX + GAP_MIN * 4 + 20
        local best_len, best_start = 0, nil
        local cur_len, cur_start = 0, nil
        for k = 0, scan_max do
            local j = edge + d * k
            if j < 0 or j >= limit then break end
            if ink_ratio(read, len, j, horizontal, 1, bg) < GAP_PURE then
                if cur_len == 0 then cur_start = k end
                cur_len = cur_len + 1
                if cur_len > best_len then best_len = cur_len; best_start = cur_start end
            else
                cur_len = 0
            end
        end
        -- 命中: 存在长连续纯白段, 且它起点在水印带厚度范围内(即水印是薄带, 不是厚正文)
        if best_len >= GAP_MIN and best_start ~= nil and best_start <= BAND_MAX then
            return best_start + best_len  -- 跳过"带+间隔", 落到间隔之后继续扫描
        end
        return 0
    end

    -- 直接逐行(步长1)扫描找边界。粗扫(步长 COARSE)虽然快, 但会整步跨过只有 1~3px 粗的
    -- 分镜框线: 真机实测 1080px 页上框线仅 2px(y=102), 粗扫从 100 跳到 104 就把线漏掉,
    -- 结果 edge 落到框内画面深处(y=197), 整个框顶被切。680~1900 行的页面逐行读一遍开销很小,
    -- 换来的是"绝不漏掉细框线", 值得。
    local approx = nil
    while i >= 0 and i < limit do
        if not is_bg_line(read, len, i, horizontal, 1, bg) then
            local skip = isolated_watermark_skip(i)
            if skip > 0 then
                i = i + (from_start and 1 or -1) * skip
            else
                approx = i
                break
            end
        else
            i = i + (from_start and 1 or -1)
        end
    end
    if not approx then return nil end
    local edge = approx
    if from_start then
        -- 分镜框横线保护只对上下方向有意义: 分镜框的"顶边"是一条横贯整宽的实线。
        -- 左右方向没有这种横线——画面左右边缘是一条竖线, 用同一判据会把它当成框线,
        -- 导致该边永远不裁(真机实测 12 张 1080x1535 页面出现 L>0 而 R=0 的错误)。
        if horizontal and frame_line(read, len, edge, horizontal, bg, 1, limit) then
            return from_start and 0 or (limit - 1)
        end
        -- 气泡弧保护: edge 之外若有一段连续稀疏软带一路铺到白边(气泡弧), 回退保住整只气泡;
        -- 薄水印带达不到 MIN_ARC_RUN, 中途就撞致密行的也不是气泡, 都照切。判据只看覆盖率
        -- 结构、不看墨迹灰度深浅 —— 真机渲染的灰度和本地 Pillow 不一致也不会失效。
        local guard_max = math.max(8, math.floor(limit * 0.06))
        edge = bubble_band_top(read, len, edge, horizontal, bg, -1, limit, guard_max)
    else
        -- 底部分镜框横线保护: 与顶部对称, 往里(朝上)看是否变稀疏。同样只对上下方向。
        if horizontal and frame_line(read, len, edge, horizontal, bg, -1, limit) then
            return from_start and 0 or (limit - 1)
        end
        -- 气泡尾巴保护: 与顶部完全对称的纯结构判据, 回退保住底部气泡尾巴, 不依赖灰度。
        local guard_max = math.max(8, math.floor(limit * 0.06))
        edge = bubble_band_top(read, len, edge, horizontal, bg, 1, limit, guard_max)
    end
    return edge
end

-- 检测一条待裁带里有没有"贯穿性细结构线"(气泡/分镜的边框)。
-- 三者和纯白边的区别:
--   气泡竖框: 某列贯穿整条带(>=80% 是墨), 且相邻的这种列很少(<4 列) -> 细长线 -> 命中
--   水印:     笔画只占带的一小段(覆盖率 ~60%), 达不到 80% -> 不命中
--   贴角黑块: 贯穿列连成一大片(>=4 列), 是宽块不是细线 -> 不命中
-- vertical=true: 待裁的是上/下带, 查是否有某列贯穿; false: 左/右带, 查某行贯穿。
local STRUCT_RATIO = 0.8   -- 贯穿度: 带内 >=80% 是墨才算结构线
local STRUCT_MAX_W = 4     -- 宽块排除: 连续贯穿列 >=4 视为内容块, 不当细框
local function has_structural_line(read, cross_len, band_start, band_len, vertical)
    if band_len < 6 then return false end  -- 太窄的带不检查, 避免噪声
    -- 带内绝大多数是背景, 用采样中位数估这条带的背景基准
    local samples = {}
    for q = band_start, band_start + band_len - 1 do
        local p = 0
        while p < cross_len do
            samples[#samples + 1] = vertical and read(p, q) or read(q, p)
            p = p + 4
        end
    end
    if #samples == 0 then return false end
    table.sort(samples)
    local bg = samples[math.floor(#samples / 2) + 1]
    local need = band_len * STRUCT_RATIO

    -- 逐列统计贯穿列, 数连续段(run): run 落在 [1, STRUCT_MAX_W-1] 才算细线 -> 命中;
    -- run >= STRUCT_MAX_W 是宽块 -> 不是边框, 忽略; 段结束后重置继续找。
    local function through(p)
        local ink, sum = 0, 0
        for q = band_start, band_start + band_len - 1 do
            local v = vertical and read(p, q) or read(q, p)
            if v < bg - INK_DELTA or v > bg + INK_DELTA then ink = ink + 1; sum = sum + v end
        end
        -- 只有浅色贯穿列(气泡弧/框)才算结构线; 深色实心笔画是文字水印, 不当气泡框保护
        return ink >= need and (sum / math.max(ink, 1)) > FAINT_INK
    end
    local run, found = 0, false
    for p = 0, cross_len do   -- 多跑一次 cross_len 当哨兵, 结尾强制结算最后一段
        if p < cross_len and through(p) then
            run = run + 1
        else
            if run >= 1 and run < STRUCT_MAX_W then found = true end
            run = 0
        end
    end
    return found
end

--- 裁掉四周纯背景的边。
-- 值得裁时返回新 bb(默认同时释放传入的 bb), 否则原样返回传入的 bb。
-- @tparam bb BlitBuffer 已渲染好的图
-- @tparam[opt] opts { free_source = true }
-- @treturn BlitBuffer 结果(可能与入参同一个)
-- @treturn table|nil 裁剪量 { left, top, right, bottom }, 未裁时为 nil
function M.trim(bb, opts)
    if not bb then return bb end
    local w, h = bb:getWidth(), bb:getHeight()
    if w < MIN_SIZE or h < MIN_SIZE then return bb end

    local read = make_reader(bb)

    -- 四条边都扫。左右白边在真机缓存里非常普遍(99 张里 85 张左右都有可裁白边,
    -- 裁量高度规律: 1200x1906 系列 L46/R54、1200x1735 系列 L22/R22、1080x1535 系列 L114/R81),
    -- 不裁会白白浪费屏幕宽度。误切风险由下面的结构线保护 + 深色边保护 + 安全闸兜住。
    local top    = find_edge(read, w, h, true,  true)
    if not top then return bb end                      -- 整幅都是背景, 不裁
    local bottom = find_edge(read, w, h, true,  false)
    if not bottom then return bb end
    local left   = find_edge(read, h, w, false, true)
    if not left then return bb end
    local right  = find_edge(read, h, w, false, false)
    if not right then return bb end

    -- 结构线保护: 待裁带里若有贯穿性边框线(开口气泡/分镜框), 说明那不是纯白边,
    -- 是内容被误判成背景了 -> 这条边不裁。水印/窄缝不会有贯穿线, 不受影响。
    if top > 0 and has_structural_line(read, w, 0, top, true) then top = 0 end
    if bottom < h - 1 and has_structural_line(read, w, bottom + 1, h - 1 - bottom, true) then bottom = h - 1 end
    if left > 0 and has_structural_line(read, h, 0, left, false) then left = 0 end
    if right < w - 1 and has_structural_line(read, h, right + 1, w - 1 - right, false) then right = w - 1 end

    -- 出血画面保护: 待裁带里若有成块连片的深色内容(人物头发/衣角伸进白边区), 该边不裁。
    -- 真机实测: 满版插画人物头发伸到 y=194, 每行连续深色段近 200px, 按覆盖率判却是"稀疏"
    -- (头发只占一行的一部分) -> 被当白边裁掉, 头顶被切。这条专门挡这种形态。
    if top > 0 then
        local bg, _ = estimate_bg(read, w, h, true, true)
        if has_bleed_content(read, w, 0, top, true, bg) then top = 0 end
    end
    if bottom < h - 1 then
        local bg, _ = estimate_bg(read, w, h, true, false)
        if has_bleed_content(read, w, bottom + 1, h - 1 - bottom, true, bg) then bottom = h - 1 end
    end
    if left > 0 then
        local bg, _ = estimate_bg(read, h, w, false, true)
        if has_bleed_content(read, h, 0, left, false, bg) then left = 0 end
    end
    if right < w - 1 then
        local bg, _ = estimate_bg(read, h, w, false, false)
        if has_bleed_content(read, h, right + 1, w - 1 - right, false, bg) then right = w - 1 end
    end

    if bottom <= top or right <= left then return bb end

    local new_w, new_h = right - left + 1, bottom - top + 1
    local cut_l, cut_t = left, top
    local cut_r, cut_b = w - 1 - right, h - 1 - bottom

    -- 安全闸 1: 单边裁得太狠 = 检测跑偏了
    if cut_l > w * MAX_SIDE or cut_r > w * MAX_SIDE then return bb end
    if cut_t > h * MAX_SIDE or cut_b > h * MAX_SIDE then return bb end
    -- 安全闸 2: 内容区不能缩太狠
    if new_w < w * MIN_KEEP or new_h < h * MIN_KEEP then return bb end
    -- 安全闸 3: 什么都没裁就别白拷贝一次
    if cut_l == 0 and cut_t == 0 and cut_r == 0 and cut_b == 0 then return bb end

    local out = BB.new(new_w, new_h, bb:getType())
    if not out then return bb end
    out:blitFrom(bb, 0, 0, left, top, new_w, new_h)
    if not (opts and opts.free_source == false) then
        pcall(function() bb:free() end)
    end
    logger.dbg(string.format("comic trim: %dx%d -> %dx%d (L%d T%d R%d B%d)",
        w, h, new_w, new_h, cut_l, cut_t, cut_r, cut_b))
    return out, { left = cut_l, top = cut_t, right = cut_r, bottom = cut_b }
end

return M
