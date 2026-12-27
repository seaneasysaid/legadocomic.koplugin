-- 阅读报告数据层：直接读 KOReader statistics.sqlite3（本插件 statbridge 已把时长/页数写进这里）。
-- 周期支持 周 / 月 / 年 / 总，不含「阅读偏好」；供首页「阅读统计」按《微信读书_阅读统计规范》版式渲染。
-- 与微读接口不同，这里没有服务端返回的 readStat / readLongest / compare，全部从本地库现算：
--   * total/days/avg/compare  ← page_stat 的 duration 汇总（compare = 较上一同长周期比例）
--   * stat 三项               ← 读过=去重书数、阅读=去重天数、翻页=page_stat 行数（漫画不需要笔记）
--   * books（排行）           ← 按 id_book 汇总 duration 取前 10
--   * buckets（趋势桶）       ← byDay 汇总后按周期补零：周 7 天 / 当月天数 / 年 12 月 / 总 近 10 年
local DataStorage = require("datastorage")
local logger = require("logger")

local M = {}

local function fmtDur(sec)
    sec = math.floor(tonumber(sec) or 0)
    if sec <= 0 then return "0分钟" end
    if sec < 60 then return "<1分钟" end
    local h = math.floor(sec / 3600)
    local m = math.floor((sec % 3600) / 60)
    if h > 0 then
        return m > 0 and (h .. "小时" .. m .. "分钟") or (h .. "小时")
    end
    return m .. "分钟"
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
M.fmtDuration = fmtDur
M.fmtAxis = fmtAxis

local WEEKDAYS = { "一", "二", "三", "四", "五", "六", "日" }

local function ymd(y, m, d)
    return { year = y, month = m, day = d, hour = 0, min = 0, sec = 0 }
end

local function addMonths(y, m, delta)
    local total = y * 12 + (m - 1) + delta
    return math.floor(total / 12), (total % 12) + 1
end

-- 周期标题词：offset=0/-1 用「本周/上周」「本月/上月」，再往前/往后写明偏移量
local function period_word(offset, now_label, last_label)
    if offset == 0 then return now_label end
    if offset == -1 then return last_label end
    return (offset < 0 and ("前 " .. tostring(-offset) .. " 个周期") or ("后 " .. tostring(offset) .. " 个周期"))
end

-- 返回 t0, t1, 上一个同长周期的 prev_t0, prev_t1, 标题, 对比词
function M.rangeFor(period, offset)
    local now = os.date("*t", os.time())
    offset = tonumber(offset) or 0
    if period == "week" then
        local wday = now.wday -- 周日=1
        local monday_off = (wday - 2) % 7
        local base = os.time(ymd(now.year, now.month, now.day - monday_off))
        local t0 = base + offset * 7 * 86400
        local t1 = t0 + 7 * 86400
        local d = os.date("*t", t0)
        return t0, t1, t0 - 7 * 86400, t1 - 7 * 86400,
            period_word(offset, "本周", "上周") .. string.format(" · %d 年 %d 月 %d 日", d.year, d.month, d.day), "较上周"
    elseif period == "year" then
        local y = now.year + offset
        return os.time(ymd(y, 1, 1)), os.time(ymd(y + 1, 1, 1)),
            os.time(ymd(y - 1, 1, 1)), os.time(ymd(y, 1, 1)),
            string.format("%d 年", y), "较去年"
    elseif period == "all" then
        local t0 = os.time(ymd(1970, 1, 1))
        return t0, t0 + 365 * 86400 * 100, t0, t0, "总计", nil
    end
    -- month(默认)
    local y, m = addMonths(now.year, now.month, offset)
    local ny, nm = addMonths(y, m, 1)
    local py, pm = addMonths(y, m, -1)
    local label = period_word(offset, "本月", "上月") .. string.format(" · %d 年 %d 月", y, m)
    return os.time(ymd(y, m, 1)), os.time(ymd(ny, nm, 1)),
        os.time(ymd(py, pm, 1)), os.time(ymd(y, m, 1)), label, "较上月"
end

-- 头部周期短标签（《微信读书_阅读统计规范》§2）：周 YYYY.MM.DD - MM.DD / 月 YYYY 年 MM 月 / 年 YYYY 年 / 总 全部记录
function M.periodLabel(period, t0)
    if period == "week" then
        return os.date("%Y.%m.%d", t0) .. " - " .. os.date("%m.%d", t0 + 6 * 86400)
    elseif period == "month" then
        return os.date("%Y 年 %m 月", t0)
    elseif period == "year" then
        return os.date("%Y 年", t0)
    end
    return "全部记录"
end

local function queryScalar(db, sql, params)
    local stmt = db:prepare(sql)
    if not stmt then return 0 end
    local args = params or {}
    if #args > 0 then stmt:reset():bind(unpack(args)) end
    local row = stmt:step()
    local v = row and tonumber(row[1]) or 0
    pcall(stmt.close, stmt)
    return v or 0
end

local function queryRows(db, sql, params)
    local out = {}
    local stmt = db:prepare(sql)
    if not stmt then return out end
    local args = params or {}
    if #args > 0 then stmt:reset():bind(unpack(args)) end
    while true do
        local row = stmt:step()
        if not row then break end
        out[#out + 1] = row
    end
    pcall(stmt.close, stmt)
    return out
end

-- 按周期把 byDay 补零成柱图桶
local function makeBuckets(period, t0, byDay, byMonth, byYear)
    local buckets = {}
    if period == "week" then
        local d = os.date("*t", t0)
        for i = 0, 6 do
            local ts = os.time{ year = d.year, month = d.month, day = d.day + i, hour = 12 }
            local key = os.date("%Y-%m-%d", ts)
            buckets[#buckets + 1] = { label = WEEKDAYS[i + 1], value = byDay[key] or 0 }
        end
    elseif period == "month" then
        local d = os.date("*t", t0)
        local n = tonumber(os.date("%d", os.time{ year = d.year, month = d.month + 1, day = 0 })) or 30
        for day = 1, n do
            local ts = os.time{ year = d.year, month = d.month, day = day, hour = 12 }
            local key = os.date("%Y-%m-%d", ts)
            buckets[#buckets + 1] = { label = tostring(day), value = byDay[key] or 0 }
        end
    elseif period == "year" then
        local y = os.date("%Y", t0)
        for m = 1, 12 do
            local key = string.format("%s-%02d", y, m)
            buckets[#buckets + 1] = { label = tostring(m), value = byMonth[key] or 0 }
        end
    else
        local y_max = tonumber(os.date("%Y", os.time())) or 2026
        for y = y_max - 9, y_max do
            buckets[#buckets + 1] = { label = tostring(y), value = byYear[tostring(y)] or 0 }
        end
    end
    return buckets
end

-- 构建完整报告：返回普通 table，供 home.lua 直接画
-- 字段：total/days/avg/compare/stat/books/buckets/label/period_start（微读统计版式所需）
--      + total_str/sub/summary/bars/bars_max_str/ranking（兼容旧字段）
function M.build(period, offset)
    period = period or "month"
    offset = tonumber(offset) or 0
    local t0, t1, pt0, pt1, title, cmp_label = M.rangeFor(period, offset)
    local label = M.periodLabel(period, t0)
    local fallback = {
        empty = true, title = title, label = label, period_start = (period == "all" and 0 or t0),
        total = 0, days = 0, avg = 0, compare = nil,
        stat = { ["读过"] = "0本", ["阅读"] = "0天", ["翻页"] = "0次" },
        stat_order = { "读过", "阅读", "翻页" },
        books = {}, buckets = {}, ranking = {}, bars = {}, total_str = "0分钟", sub = "阅读 0 天 · 日均 0分钟",
    }
    local SQ3 = require("lua-ljsqlite3/init")
    local path = DataStorage:getSettingsDir() .. "/statistics.sqlite3"
    -- 只读打开：不建空库、不拿写锁；KOReader 正写统计时最多短暂 BUSY，等 500ms 后失败也走 fallback 不崩
    local ok, db = pcall(SQ3.open, path, "ro")
    if not ok or not db then
        logger.warn("reading_report: open db failed", path)
        return fallback
    end
    if type(db.set_busy_timeout) == "function" then pcall(db.set_busy_timeout, db, 500) end

    local ok_all, report = pcall(function()
        local total = queryScalar(db,
            "SELECT COALESCE(sum(duration),0) FROM page_stat WHERE start_time >= ? AND start_time < ?;",
            { t0, t1 })
        local prev = 0
        if cmp_label then
            prev = queryScalar(db,
                "SELECT COALESCE(sum(duration),0) FROM page_stat WHERE start_time >= ? AND start_time < ?;",
                { pt0, pt1 })
        end
        local days = queryScalar(db,
            "SELECT COUNT(DISTINCT date(start_time, 'unixepoch', 'localtime')) FROM page_stat WHERE start_time >= ? AND start_time < ?;",
            { t0, t1 })
        local books_n = queryScalar(db,
            "SELECT COUNT(DISTINCT id_book) FROM page_stat WHERE start_time >= ? AND start_time < ?;",
            { t0, t1 })
        local pages = queryScalar(db,
            "SELECT COUNT(*) FROM page_stat WHERE start_time >= ? AND start_time < ?;",
            { t0, t1 })

        local compare = nil
        if cmp_label and prev > 0 then compare = (total - prev) / prev end

        -- 每日阅读秒数（趋势桶 + 旧 bars 共用）
        local byDay, byMonth, byYear = {}, {}, {}
        local drows = queryRows(db,
            "SELECT date(start_time, 'unixepoch', 'localtime'), COALESCE(sum(duration),0) FROM page_stat WHERE start_time >= ? AND start_time < ? GROUP BY 1 ORDER BY 1;",
            { t0, t1 })
        for _, r in ipairs(drows) do
            local key = tostring(r[1] or "")
            local v = tonumber(r[2]) or 0
            if key ~= "" then
                byDay[key] = v
                local mk = key:sub(1, 7)
                local yk = key:sub(1, 4)
                byMonth[mk] = (byMonth[mk] or 0) + v
                byYear[yk] = (byYear[yk] or 0) + v
            end
        end
        local buckets = makeBuckets(period, t0, byDay, byMonth, byYear)
        local max_v = 1
        for _, b in ipairs(buckets) do
            if b.value > max_v then max_v = b.value end
        end

        -- 排行（前 10，仅书名 + 时长；不带作者，与微读统计版式一致）
        local rrows = queryRows(db,
            "SELECT b.title, b.authors, COALESCE(sum(ps.duration),0) AS d FROM page_stat ps JOIN book b ON b.id = ps.id_book WHERE ps.start_time >= ? AND ps.start_time < ? GROUP BY ps.id_book ORDER BY d DESC LIMIT 10;",
            { t0, t1 })
        local ranking, books, top_v = {}, {}, 1
        for _, r in ipairs(rrows) do
            local d = tonumber(r[3]) or 0
            local name = tostring(r[1] or ""):match("^%s*(.-)%s*$")
            if d > 0 and name ~= "" and #books < 10 then
                if d > top_v then top_v = d end
                ranking[#ranking + 1] = {
                    title = name, author = tostring(r[2] or ""),
                    dur_str = fmtDur(d), raw = d, pct = 0, duration = d,
                }
                books[#books + 1] = { title = name, duration = d, dur_str = fmtDur(d) }
            end
        end
        for _, item in ipairs(ranking) do item.pct = item.raw / top_v end

        local avg = days > 0 and math.floor(total / days) or 0
        local avg_str = fmtDur(avg)
        local stat = {
            ["读过"] = string.format("%d本", math.floor(books_n)),
            ["阅读"] = string.format("%d天", math.floor(days)),
            ["翻页"] = string.format("%d次", math.floor(pages)),
        }
        local label_map = { week = "本周阅读", month = "本月阅读", year = "本年阅读", all = "累计阅读" }
        local cmp_str = nil
        if compare then
            local pct = math.floor(math.abs(compare) * 100 + 0.5)
            if pct > 0 then cmp_str = "较上期 " .. (compare > 0 and "↑" or "↓") .. tostring(pct) .. "%" end
        end

        return {
            empty = total <= 0,
            title = title, label = label, period_start = (period == "all" and 0 or t0),
            total = total, days = days, avg = avg, compare = compare,
            stat = stat, stat_order = { "读过", "阅读", "翻页" },
            books = books, buckets = buckets,
            total_str = fmtDur(total), caption = label_map[period] or "本月阅读",
            sub = string.format("阅读 %d 天 · 日均 %s", days, avg_str) .. (cmp_str and (" · " .. cmp_str) or ""),
            summary = string.format("读过 %d 本　阅读 %d 天　翻页 %d 次", books_n, days, pages),
            bars = buckets, bars_max_str = fmtDur(max_v),
            ranking = ranking,
        }
    end)
    pcall(db.close, db)
    if not ok_all or type(report) ~= "table" then
        logger.warn("reading_report: query failed", tostring(report))
        return fallback
    end
    return report
end

return M