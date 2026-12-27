local WidgetContainer = require("ui/widget/container/widgetcontainer")
local Dispatcher = require("dispatcher")
local UIManager = require("ui/uimanager")
local ReaderUI = require("apps/reader/readerui")
local FileManager = require("apps/filemanager/filemanager")
local _ = require("gettext")

local Shelf = require("comic/shelf")
local settings = require("comic/settings")

-- 手势直达：与「阅读足迹」同款模式，顶层注册 general=true 的系统动作，
-- 事件处理直接挂在 ReaderUI / FileManager 上（UIManager:sendEvent 派发给顶层窗口）。
-- 三个动作对应工具菜单三项，可在手势管理器「通用」区或 bookshelf 快捷卡片里一步直达。
local DISPATCH_ACTIONS = {
    { name = "legadocomic_shelf", event = "ShowLegadoComicShelf", title = _("Legado 漫画: 漫画书架"), tab = "shelf" },
    { name = "legadocomic_stats", event = "ShowLegadoComicStats", title = _("Legado 漫画: 阅读统计"), tab = "stats" },
    { name = "legadocomic_settings", event = "ShowLegadoComicSettings", title = _("Legado 漫画: 设置"), tab = "settings" },
}
local function showLegadoHome(tab)
    UIManager:nextTick(function()
        require("comic/home").show({ tab = tab })
    end)
end
for _, act in ipairs(DISPATCH_ACTIONS) do
    Dispatcher:registerAction(act.name, {
        category = "none",
        event = act.event,
        title = act.title,
        general = true,
    })
    local handler = function() showLegadoHome(act.tab); return true end
    ReaderUI["on" .. act.event] = handler
    FileManager["on" .. act.event] = handler
end

-- 入口位置：挂在「工具」(扳手) 菜单下，排在微信读书、番茄小说之后（第三位）。
-- 两家都没装时锚点找不到 -> 落在该顺序表的第 2 位（紧跟 read_timer）。
--
-- KOReader 的 MenuSorter 只按 ui/elements/{filemanager,reader}_menu_order 的 tools
-- 顺序表定位菜单项；不在表里的项会被追加到该菜单**末尾**（sorting_hint 只决定挂在哪个
-- 菜单下，不决定顺序）。所以这里沿用 weread / fanqie 的做法：直接改写这份顺序表。
--
-- 插件按 path 字母序加载：fanqie → legadocomic → weread。weread 最后加载时会把自己插到
-- 第 1 位，因此模块加载时先摆一次，插件 init 时（三家都已加载完）再校正一次。
local MENU_ID = "legadocomic"
local MENU_ORDER_MODULES = {
    "ui/elements/filemanager_menu_order",
    "ui/elements/reader_menu_order",
}

local function ensure_menu_position()
    for _, module in ipairs(MENU_ORDER_MODULES) do
        local ok, order = pcall(require, module)
        if ok and type(order) == "table" and type(order.tools) == "table" then
            local tools = order.tools
            -- 先摘掉自己（可能被重复插入），再按锚点放回，避免索引互相干扰
            for i = #tools, 1, -1 do
                if tools[i] == MENU_ID then table.remove(tools, i) end
            end
            local anchor
            for i, id in ipairs(tools) do
                if (id == "weread" or id == "fanqie") and (not anchor or i > anchor) then
                    anchor = i
                end
            end
            -- 位置必须夹在 [1, #tools+1] 内: 用户自定义的 *_menu_order.lua 整体覆盖同名 section 时,
            -- order.tools 可能被换成空表, 那时 pos=2 越界会让 table.insert 抛错 —— 而这段不在 pcall 里,
            -- 插件会在加载阶段直接挂掉(整个插件失灵)。夹一下最稳, 空表时落在第 1 位。
            local pos = math.min(math.max((anchor or 1) + 1, 1), #tools + 1)
            table.insert(tools, pos, MENU_ID)

        end
    end
end

ensure_menu_position()

local LegadoComic = WidgetContainer:extend{
    name = "Legado漫画",
}

function LegadoComic:init()
    settings.open() -- 预热默认值
    -- 此时 weread / fanqie 都已加载，重新校正入口位置
    ensure_menu_position()
    if self.ui and self.ui.menu then
        self.ui.menu:registerToMainMenu(self)
    end
end

function LegadoComic:addToMainMenu(menu_items)
    if not (self.ui and menu_items) then return end
    -- 一级只给「Legado 漫画」一项；点开是 KOReader 原生二级菜单
    -- (漫画书架 / 阅读统计 / 设置)，分别直达三栏首页对应 tab，由 KOReader
    -- 自己画 ▸ 和处理返回导航 (用 callback 弹自绘菜单就没有这层箭头)。
    menu_items.legadocomic = {
        text = "Legado 漫画",
        sorting_hint = "tools",
        sub_item_table_func = function()
            local Home = require("comic/home")
            return {
                { text = "漫画书架", callback = function() Home.show({ tab = "shelf" }) end },
                { text = "阅读统计", callback = function() Home.show({ tab = "stats" }) end },
                { text = "设置", callback = function() Home.show({ tab = "settings" }) end },
            }
        end,
    }
end

return LegadoComic
