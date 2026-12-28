-- 封面磁盘缓存: 必须带真实图片扩展名(.jpg/.png)。
-- KOReader 的 ImageWidget:_loadfile() 按扩展名分发解码器, 存成 .img 会直接报
-- "Image file type not supported." —— 这就是第一版封面全是灰块的原因。
local lfs = require("libs/libkoreader-lfs")
local DataStorage = require("datastorage")
local util = require("util")
local logger = require("logger")

local Api = require("comic/api")

local M = {}

local dir = DataStorage:getDataDir() .. "/cache/legadocomic/covers"
local MAX_FILES = 60

local function md5hex(str)
    local sha = require("ffi/sha2")
    local ok, digest = pcall(sha.md5, str)
    if ok and type(digest) == "string" and #digest > 0 then
        if #digest == 32 then return digest end
        if #digest == 16 then
            return (digest:gsub(".", function(c) return string.format("%02x", c:byte()) end))
        end
    end
    return tostring(#str) .. "_" .. tostring(string.byte(str, 1) or 0)
end

local function path_ext(url, ext)
    return dir .. "/" .. md5hex(url) .. ext
end

-- 校验 JPEG / PNG 文件头 + 结尾：CDN 出错或下载超时可能回 HTML 错误页或半截图片，
-- 只验文件头会让截断 JPEG 被当成好缓存，ImageWidget 解码失败画成黑白棋盘格。
local function image_ext(data)
    if type(data) ~= "string" or #data < 16 then return nil end
    if data:sub(1, 8) == "\137PNG\r\n\26\n" then
        return data:sub(-8) == "IEND\174B\96\130" and ".png" or nil
    end
    if data:byte(1) == 0xFF and data:byte(2) == 0xD8 then
        return data:sub(-2) == "\255\217" and ".jpg" or nil
    end
    return nil
end

function M.has(url)
    if type(url) ~= "string" or url == "" then return nil end
    for _, ext in ipairs({ ".jpg", ".png" }) do
        local p = path_ext(url, ext)
        if util.pathExists(p) then
            local f = io.open(p, "rb")
            local data = f and f:read("*a") or ""
            if f then f:close() end
            if image_ext(data) then return p end
            -- 坏文件(0 字节 / HTML / 截断 JPEG / 截断 PNG): 删掉让下次 fetch 重下
            pcall(os.remove, p)
        end
    end
    return nil
end

local function prune()
    local entries = {}
    -- lfs.dir 返回 (迭代器, 目录状态对象) 两个值, 必须一起传给 for, 否则设备上会报
    -- "directory metatable expected, got nil" (pcall 只能接住前两个返回值, 所以单独接第三个)
    local ok, iter, dir_obj = pcall(lfs.dir, dir)
    if not ok or not iter then return end
    for name in iter, dir_obj do
        if name:match("%.jpe?g$") or name:match("%.png$") then
            local p = dir .. "/" .. name
            local attr = lfs.attributes(p)
            if attr then entries[#entries + 1] = { p = p, t = attr.access or attr.modification or 0 } end
        end
    end
    if #entries <= MAX_FILES then return end
    table.sort(entries, function(a, b) return a.t < b.t end)
    for i = 1, #entries - MAX_FILES do os.remove(entries[i].p) end
end

-- 返回封面图片文件路径(带扩展名), 命中本地直接返回; 未命中则直连下载并写盘。
-- 注意: 下载是同步 HTTP, 调用方应放在 UIManager:scheduleIn 里, 不要在一次循环里批量阻塞。
function M.fetch(url)
    local existing = M.has(url)
    if existing then
        pcall(function() lfs.touch(existing, os.time()) end)
        return existing
    end
    if type(url) ~= "string" or url == "" then return nil end
    local data = Api.downloadCover(url)
    local ext = image_ext(data)
    if not ext then
        if type(data) == "string" and #data > 0 then
            logger.warn("cover_cache: not an image, drop it", url, #data)
        end
        return nil
    end
    local p = path_ext(url, ext)
    util.makePath(dir)
    local tmp = p .. ".tmp"
    if not util.writeToFile(data, tmp, false) then return nil end
    if not os.rename(tmp, p) then
        os.remove(tmp)
        logger.warn("cover_cache: rename failed", p)
        return nil
    end
    prune()
    return p
end

return M
