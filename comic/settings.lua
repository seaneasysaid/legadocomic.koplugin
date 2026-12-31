-- 轻量设置: LuaSettings 封装
local LuaSettings = require("luasettings")
local DataStorage = require("datastorage")

local M = {}
local _instance = nil

local DEFAULTS = {
    server = "http://192.168.1.8:1122",
    user = "",
    pwd = "",
    prefetch = 5,       -- 预取张数
    prefetch_whole_chapter = false, -- 整章预下载: 进入某章后后台把本章图片全部下完
    proxy_image = true, -- 走 legado app /image 代理(按屏宽缩放, 省流量)
    sync_progress = true, -- 关闭阅读器时同步进度到 app
    auto_clear_chapter = true, -- 换章后自动删除前两章之前的缓存
    comic_only = true,   -- 书架只显示漫画(默认开, 小说源太多时很有用); 开关在书架列表顶部
    -- 图片缓存上限(MB)。原来只在 cache.lua / shelf.lua 里各自 `tonumber(...) or 300` 兜底,
    -- 配置文件里**永远没有**这个键; 补进 DEFAULTS 后首次启动就落盘, 三处兜底值也才对得上。
    cache_limit = 300,
    -- 裁掉漫画页四周的白边(默认关)。只切纯背景边, 深色画面贴边一律不裁, 长条 webtoon 无影响。
    -- 开这个之后 proxyImageUrl() 会按 1.25 倍屏宽取图, 抵消裁完再放大的模糊。
    trim_margin = false,
    -- 漫画页实时画质增强（默认全关）：自动灰度黑场校正 + 3x3 锐化。
    auto_gray = false,
    auto_gray_strength = 60,
    sharpen = false,
    sharpen_level = 4, -- 1..10 对应 50%..500%，4 = 200%
}

function M.plugin_dir()
    return debug.getinfo(1, "S").source:match("^@(.*)[/\\]comic[/\\]settings%.lua$")
end

function M.open(path)
    if _instance and not path then return _instance end
    local p = path
    if not p then
        p = DataStorage:getDataDir() .. "/settings/legadocomic.lua"
    end
    local s = LuaSettings:open(p)
    for k, v in pairs(DEFAULTS) do
        if s:readSetting(k) == nil then
            s:saveSetting(k, v)
        end
    end
    if not path then _instance = s end
    return s
end

function M.get(key)
    return M.open():readSetting(key)
end

function M.set(key, value)
    M.open():saveSetting(key, value):flush()
end

return M
