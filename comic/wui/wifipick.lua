-- 选择 Wi-Fi 网络弹层（《微信读书_状态栏与下拉菜单规范》§3）：
--   点快捷面板的「网络名称 >」胶囊进入；全屏白底页面（1264×1680 基准，Layout.WX 绘制空间）：
--   标题「选择 Wi-Fi」+ 右上「取消」、网络列表（每页 9 行、行高 112）、底部「重新扫描 / 上一页 / 下一页」。
--   数据源：wpa_cli scan / scan_results + list_networks；已保存网络直接切，新网络弹 KOReader InputDialog 输密码。
--   不自开窗口，由 comic/home.lua 以 self.wp（本模块实例）内嵌到首页最上层绘制与响应触摸。
local lfs = require("libs/libkoreader-lfs")
local UIManager = require("ui/uimanager")

local Canvas = require("comic/wui/canvas")
local Layout = require("comic/wui/layout")
local Theme = require("comic/wui/theme")

local WiFiPick = {}
WiFiPick.__index = WiFiPick

local TOP = 52
local ROW_H = 112
local PER_PAGE = 9
WiFiPick.TOP = TOP
WiFiPick.ROW_H = ROW_H
WiFiPick.PER_PAGE = PER_PAGE

-- 单测钩子（默认走真实实现）
WiFiPick._scan = nil         -- function() return items end
WiFiPick._writeScript = nil  -- function(path, content) return ok end
WiFiPick._exec = nil         -- function(cmd) end

local function split_tabs(line)
    local out, pos = {}, 1
    while true do
        local s = line:find("\t", pos, true)
        if not s then out[#out + 1] = line:sub(pos); break end
        out[#out + 1] = line:sub(pos, s - 1)
        pos = s + 1
    end
    return out
end

-- wpa_cli 输出里非 ASCII 字节是 \xhh 转义，且编码串带前缀字母 m（如 m\xe8\xb1\x86...），还原成 UTF-8
local function unescape_ssid(s)
    if type(s) ~= "string" then return "" end
    if s:sub(1, 2) == "m\\" then s = s:sub(2) end
    return (s:gsub("\\x([0-9a-fA-F][0-9a-fA-F])", function(h) return string.char(tonumber(h, 16)) end))
end

local function wpacli(args)
    if type(io.popen) ~= "function" then return "" end
    local ok, f = pcall(io.popen, "WPA_CTRL_DIR=/var/run/wpa_supplicant wpa_cli -i wlan0 " .. args .. " 2>/dev/null")
    if not ok or not f then return "" end
    local okr, out = pcall(f.read, f, "*a")
    pcall(f.close, f)
    return (okr and out) or ""
end

local function signal_pct(level)
    level = tonumber(level) or -100
    return math.max(0, math.min(100, 2 * (level + 100)))
end

-- 纯函数：合并 scan_results 与 list_networks 两份 wpa_cli 输出
--   * scan_results：bssid freq signal flags ssid...（flags 含 [CURRENT]）
--   * list_networks：id ssid bssid flags...（flags 含 [CURRENT] / [DISABLED]）
--   * 已保存网络标注 saved_id，即便当前没扫到也放列表（按信号排序时已保存 + 当前连接优先）
function WiFiPick._parseScan(raw, saved)
    local list, by_ssid = {}, {}
    for line in (raw or ""):gmatch("[^\n]+") do
        local f = split_tabs(line)
        local ssid = f[5] and table.concat(f, "\t", 5, #f) or nil
        ssid = ssid and unescape_ssid(ssid) or ""
        if ssid ~= "" and not by_ssid[ssid] then
            local flags = f[4] or ""
            local item = {
                ssid = ssid, signal = signal_pct(f[3]), flags = flags,
                need_pass = (flags:find("WPA", 1, true) or flags:find("WEP", 1, true)) and true or false,
                current = flags:find("%[CURRENT%]") ~= nil,
            }
            by_ssid[ssid] = item
            list[#list + 1] = item
        end
    end
    for line in (saved or ""):gmatch("[^\n]+") do
        local f = split_tabs(line)
        local id = tonumber(f[1])
        local ssid = unescape_ssid(f[2] or "")
        if id and ssid ~= "" then
            local flags = table.concat(f, "\t", 4)
            local is_cur = flags:find("%[CURRENT%]") ~= nil
            local it = by_ssid[ssid]
            if it then
                it.saved_id = id
                it.current = it.current or is_cur
            else
                local item = { ssid = ssid, signal = -1, flags = flags, need_pass = true, saved_id = id,
                    current = is_cur }
                by_ssid[ssid] = item
                list[#list + 1] = item
            end
        end
    end
    table.sort(list, function(a, b)
        if (a.current and 10000000 or 0) ~= (b.current and 10000000 or 0) then return a.current end
        local sa = a.saved_id and 100000 or 0
        local sb = b.saved_id and 100000 or 0
        return (sa + a.signal) > (sb + b.signal)
    end)
    return list
end
WiFiPick._unescape_ssid = unescape_ssid

local function scanNetworks()
    wpacli("scan >/dev/null")
    local raw = wpacli("scan_results")
    local saved = wpacli("list_networks")
    return WiFiPick._parseScan(raw, saved)
end

local function sq(s)
    return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function exec(cmd)
    if WiFiPick._exec then return WiFiPick._exec(cmd) end
    if type(os.execute) == "function" then pcall(os.execute, cmd) end
end

local function writeScript(path, content)
    if WiFiPick._writeScript then return WiFiPick._writeScript(path, content) end
    local ok, f = pcall(io.open, path, "w")
    if not ok or not f then return false end
    local okw = pcall(f.write, f, content)
    pcall(f.close, f)
    return okw and true or false
end

-- 把连接动作写进临时脚本后台执行（add/set/select + 2 秒后 obtain-ip.sh）
local function wifiScript(lines)
    local path = "/tmp/weread-wifi-join.sh"
    local body = {
        "#!/bin/sh",
        "export WPA_CTRL_DIR=/var/run/wpa_supplicant",
        "cd " .. sq(os.getenv("KOREADER_DIR") or "/mnt/onboard/.adds/koreader"),
    }
    for _, l in ipairs(lines) do body[#body + 1] = l end
    body[#body + 1] = "sleep 2"
    body[#body + 1] = "[ -f ./obtain-ip.sh ] && ./obtain-ip.sh >/dev/null 2>&1"
    body[#body + 1] = "rm -f " .. path
    if not writeScript(path, table.concat(body, "\n") .. "\n") then return nil end
    exec("sh " .. sq(path) .. " >/tmp/weread-wifi-manual.log 2>&1 &")
    return true
end
WiFiPick._wifiScript = wifiScript

local function connectSaved(id)
    return wifiScript({ string.format("wpa_cli -i wlan0 select_network %d", id) })
end

local function connectNew(item, password)
    local ssid_arg = sq('"' .. item.ssid:gsub('"', '\\"') .. '"')
    local lines = {
        "ID=$(wpa_cli -i wlan0 add_network | tail -n 1)",
        'wpa_cli -i wlan0 set_network "$ID" ssid ' .. ssid_arg,
    }
    if item.need_pass then
        local psk_arg = sq('"' .. password:gsub('"', '\\"') .. '"')
        lines[#lines + 1] = 'wpa_cli -i wlan0 set_network "$ID" psk ' .. psk_arg
    else
        lines[#lines + 1] = 'wpa_cli -i wlan0 set_network "$ID" key_mgmt NONE'
    end
    lines[#lines + 1] = 'wpa_cli -i wlan0 enable_network "$ID"'
    lines[#lines + 1] = 'wpa_cli -i wlan0 select_network "$ID"'
    return wifiScript(lines)
end
WiFiPick._connectSaved = connectSaved
WiFiPick._connectNew = connectNew

local function T(wx, x, y, text, weight, px, color, max_w, align)
    return Canvas.text(x, y, text, weight or Theme.REGULAR, px, color or Theme.BLACK, max_w, align, wx)
end

local function toast(text)
    local ok, InfoMessage = pcall(require, "ui/widget/infomessage")
    if ok and InfoMessage then
        pcall(function() UIManager:show(InfoMessage:new{ text = text, timeout = 2 }) end)
    end
end

local function signalRefreshLater(on_change)
    if type(UIManager.scheduleIn) ~= "function" then return end
    for _, delay in ipairs({ 5, 12 }) do
        pcall(function() UIManager:scheduleIn(delay, function() if on_change then on_change() end end) end)
    end
end

-- 供快捷面板判断 Wi-Fi 开关状态 / SSID 文案复用
local function statusInfo()
    local on = false
    local ok, mode = pcall(function() return lfs.attributes("/sys/class/net/wlan0", "mode") end)
    if ok then on = mode ~= nil end
    local ssid = ""
    if on then
        local out = wpacli("status")
        ssid = out:match("\nssid=([^\n]+)") or out:match("^ssid=([^\n]+)") or ""
        ssid = unescape_ssid(ssid)
    end
    return on, ssid
end
WiFiPick.statusInfo = statusInfo

-- ================= 选网弹层实例 =================
-- opts: on_close()（关闭后由首页移除本弹层并重绘）、on_change()（延迟刷新底层状态栏 Wi-Fi 图标）
function WiFiPick.new(opts)
    opts = opts or {}
    local self = setmetatable(opts, WiFiPick)
    self.page = 1
    self.items = nil
    self.loading = true
    self.rows = {}
    self.closed = false
    self._ops = {}
    self:rebuild()
    return self
end

function WiFiPick:_dirty(mode)
    if self.on_dirty then self.on_dirty(mode or "ui") end
end

function WiFiPick:finishScan()
    if self.closed then return end
    self.loading = false
    self.items = WiFiPick._scan and WiFiPick._scan() or scanNetworks()
    self:rebuild()
    self:_dirty("ui")
end

function WiFiPick:startScan()
    self.loading = true
    self.page = 1
    self:rebuild()
    self:_dirty("ui")
    if type(UIManager.scheduleIn) == "function" then
        pcall(function()
            UIManager:scheduleIn(2.2, function() self:finishScan() end)
        end)
    end
end

function WiFiPick:maxPage()
    local n = #(self.items or {})
    return math.max(1, math.ceil(n / PER_PAGE))
end

function WiFiPick:onPrevPage()
    if self.page > 1 then
        self.page = self.page - 1
        self:rebuild()
        self:_dirty("ui")
    end
    return true
end

function WiFiPick:onNextPage()
    if self.page < self:maxPage() then
        self.page = self.page + 1
        self:rebuild()
        self:_dirty("ui")
    end
    return true
end

function WiFiPick:rebuild()
    local wx = Layout.WX
    local W, VH = Layout.WVW, Layout.WVH
    local ops = { { "rect", 0, 0, W, VH, Theme.WHITE } }
    table.insert(ops, T(wx, 38, TOP + 22, self.title or "选择 Wi-Fi", Theme.BOLD, 42))
    table.insert(ops, { "frame", W - 198, TOP + 14, 160, 76, 2, Theme.BLACK, 14 })
    table.insert(ops, T(wx, W - 118, TOP + 36, "取消", Theme.BOLD, 32, nil, nil, "center"))
    table.insert(ops, { "hline", 38, TOP + 114, W - 76, 2, Theme.LINE_GRAY })

    local list_y = TOP + 134
    self.rows = {}
    if self.loading then
        table.insert(ops, T(wx, W / 2, list_y + 200, "正在扫描 Wi-Fi…", Theme.REGULAR, 34, nil, nil, "center"))
    elseif not self.items or #self.items == 0 then
        table.insert(ops, T(wx, W / 2, list_y + 200, "没有搜索到 Wi-Fi 网络", Theme.REGULAR, 34, nil, nil, "center"))
    else
        local max_page = self:maxPage()
        if self.page > max_page then self.page = max_page end
        local first = (self.page - 1) * PER_PAGE + 1
        for i = first, math.min(#self.items, first + PER_PAGE - 1) do
            local it = self.items[i]
            local y = list_y + (i - first) * ROW_H
            local tag = it.current and "当前连接" or (it.saved_id and "已保存" or (it.need_pass and "加密" or "开放"))
            table.insert(ops, T(wx, 38, y + 38, it.ssid, it.current and Theme.BOLD or Theme.REGULAR, 34, Theme.BLACK, 820))
            table.insert(ops, T(wx, W - 38, y + 42, tag, it.current and Theme.BOLD or Theme.REGULAR, 30, Theme.BLACK, nil, "right"))
            table.insert(ops, { "hline", 38, y + ROW_H - 2, W - 76, 1, Theme.LINE_GRAY })
            self.rows[#self.rows + 1] = { y = y, item = it }
        end
    end

    -- 底部：重新扫描 / 上一页 / 下一页（框高 80），下方「共 N 个网络 · 第 x / y 页」
    local by = TOP + 114 + PER_PAGE * ROW_H + 24
    local bw = 280
    local function btn(x, label)
        table.insert(ops, { "frame", x, by, bw, 80, 2, Theme.BLACK, 14 })
        table.insert(ops, T(wx, x + bw / 2, by + 25, label, Theme.BOLD, 32, nil, nil, "center"))
    end
    btn(38, "重新扫描")
    btn(38 + (W - 76 - 3 * bw) / 2 + bw, "上一页")
    btn(W - 38 - bw, "下一页")
    if self.items then
        table.insert(ops, T(wx, W / 2, by + 104,
            string.format("共 %d 个网络  ·  第 %d / %d 页", #self.items, self.page, self:maxPage()),
            Theme.REGULAR, 28, Theme.BLACK, nil, "center"))
    end
    self.bottom_y = by + 150
    self.btn_y = by
    self._ops = ops
end

function WiFiPick:ops()
    return self._ops
end

function WiFiPick:askPassword(item)
    local ok, InputDialog = pcall(require, "ui/widget/inputdialog")
    if not ok or not InputDialog then return end
    local dialog
    dialog = InputDialog:new{
        title = "连接 " .. item.ssid,
        input = "",
        input_hint = "请输入 Wi-Fi 密码",
        buttons = {{
            { text = "取消", id = "close", callback = function() UIManager:close(dialog) end },
            {
                text = "连接", is_enter_default = true,
                callback = function()
                    local pw = dialog:getInputText() or ""
                    if item.need_pass and pw == "" then
                        toast("密码不能为空")
                        return
                    end
                    UIManager:close(dialog)
                    connectNew(item, pw)
                    toast("正在连接 " .. item.ssid .. "…")
                    signalRefreshLater(self.on_change)
                    self:close()
                end,
            },
        }},
    }
    pcall(function() UIManager:show(dialog) end)
    if type(dialog.onShowKeyboard) == "function" then pcall(dialog.onShowKeyboard, dialog) end
end

function WiFiPick:close()
    if self.closed then return end
    self.closed = true
    if self.on_close then self.on_close() end
end

function WiFiPick:onTap(pos)
    local W = Layout.WVW
    if pos.y < TOP + 114 then
        if pos.x >= W - 220 then self:close() end
        return true
    end
    local by = TOP + 114 + PER_PAGE * ROW_H + 24
    if pos.y >= by and pos.y <= by + 92 then
        local bw, gap = 280, (W - 76 - 3 * 280) / 2
        if pos.x >= 38 and pos.x <= 38 + bw then
            self:startScan()
        elseif pos.x >= 38 + bw + gap and pos.x <= 38 + bw + gap + bw then
            self:onPrevPage()
        elseif pos.x >= W - 38 - bw then
            self:onNextPage()
        end
        return true
    end
    for _, r in ipairs(self.rows or {}) do
        if pos.y >= r.y and pos.y < r.y + ROW_H then
            local it = r.item
            if it.current then return true end
            if it.saved_id then
                connectSaved(it.saved_id)
                toast("正在连接 " .. it.ssid .. "…")
                signalRefreshLater(self.on_change)
                self:close()
            else
                self:askPassword(it)
            end
            return true
        end
    end
    return true
end

function WiFiPick:onSwipe(direction)
    if direction == "north" or direction == "up" then
        self:onPrevPage()
    elseif direction == "south" or direction == "down" then
        self:onNextPage()
    end
    return true
end

return WiFiPick