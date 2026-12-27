-- 「关于」弹窗/整页: 插件简介 + 版本号 + 上手步骤 + 开源信息
--
-- 版本号唯一来源就在这里: _meta.lua 通过 pcall(require, "comic/about") 读取,
-- 插件菜单里的关于弹窗也读这里 —— 避免两处版本号各写各的, 升级时漏改一处。
--
-- 文案里刻意不用 emoji: KOReader 自带字体没有 emoji 字形, 会显示成空白/豆腐块,
-- 只用「·」「──」这类几何字符(与插件菜单里的几何符号同源)。段落也不要手动折行,
-- 交给 TextBoxWidget 按屏宽自己排(手动折行在不同字号/分辨率下会参差不齐)。

local M = {}

-- 插件版本号 (唯一来源: _meta.lua 也从这里读)
M.version = "1.1.0"

-- 插件描述 (_meta.lua 的 description 字段使用)
M.description = "仅阅读安卓开源阅读(legado)书库中的漫画, 流式加载+磁盘缓存"

M.repo = "github.com/seaneasysaid/legadocomic.koplugin"
M.upstream = "github.com/pengcw/legado.koplugin"

-- 组装「关于」页面的结构化内容（设置 → 关于 整页卡片展示；build_text 也由此生成）。
function M.build_sections()
    return {
        {
            tagline = "只专注看漫画的 KOReader 插件",
            intro = "连接安卓「开源阅读」(Legado) 的 Web 服务，把书架里的漫画按张流式加载到电纸书上阅读。",
        },
        {
            title = "能做什么",
            bullets = true,
            lines = {
                "流式翻页：按张加载，触屏与实体键均可翻页",
                "磁盘缓存：图片去重落盘，超出上限自动清理",
                "智能预取：提前下载后续图片，翻页几乎零等待",
                "省流量：默认经 APP 代理按屏宽缩放",
                "进度同步：本机与 APP 进度自动取较新一份",
                "只看漫画：自动隐藏小说，可一键显示全部",
            },
        },
        {
            title = "怎么开始",
            lines = {
                "1. 手机「开源阅读」→ 我的 → Web 服务 → 启动",
                "2. 设置 → 服务器，填入手机显示的地址（同一局域网）",
                "3. 漫画书架 → 刷新书架，点书名即可阅读",
            },
        },
        {
            title = "关于项目",
            lines = {
                "基于 github.com/pengcw/legado.koplugin 重构",
                "项目主页：" .. M.repo,
                "MIT License · 仅供学习交流，请支持正版漫画",
                "不存储、不分发任何漫画内容",
            },
        },
    }
end
-- 组装关于文案（原生菜单「关于」弹窗与测试仍使用纯文本版本）。
function M.build_text()
    local lines = { "Legado 漫画  v" .. M.version }
    for i, sec in ipairs(M.build_sections()) do
        if sec.tagline then
            lines[#lines + 1] = sec.tagline
            lines[#lines + 1] = ""
            lines[#lines + 1] = sec.intro
            lines[#lines + 1] = ""
        else
            lines[#lines + 1] = "── " .. sec.title .. " ──"
            for _, ln in ipairs(sec.lines) do
                lines[#lines + 1] = (sec.bullets and "· " or "") .. ln
            end
            if i < #M.build_sections() then lines[#lines + 1] = "" end
        end
    end
    return table.concat(lines, "\n")
end
-- 弹出「关于」窗口。
-- 用 KOReader 原生的 InfoMessage(不设 timeout): 与菜单栏「帮助 → 关于」同款观感,
-- 点一下/按任意键即关。给了 height 才会变成可滚动区(不给则会自动缩小字号硬塞)。
-- 文案比一屏长, 所以这里按屏高给个上限, 让普通字号滚动显示, 而不是把字压小。
function M.show()
    local ok_ui, UIManager = pcall(require, "ui/uimanager")
    local ok_msg, InfoMessage = pcall(require, "ui/widget/infomessage")
    local ok_dev, Device = pcall(require, "device")
    if not (ok_ui and ok_msg and ok_dev) then return false end

    local text = M.build_text()
    UIManager:show(InfoMessage:new{
        text = text,
        icon = "notice-info",
        -- 0.7 屏高: 再高会被 FrameContainer 的边距顶出屏幕; 留白也让「下方还有内容」看得出来
        height = math.floor(Device.screen:getHeight() * 0.7),
        dismissable = true,
    })
    return true
end

return M