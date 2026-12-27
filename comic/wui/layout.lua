-- 排版基准对齐 Kindle-Legado 界面排版规范（Kindle-Legado_界面排版规范.md）：
--   * 视觉基准画布 1072 × 1448；所有尺寸按屏宽等比缩放：
--       basis = min(短边, 1072); s = basis / 1072；设计坐标 × s = 实际像素
--     （PW2 758×1024 → s≈0.707、设计画布 1072×1448；Kobo Libra 2 1264×1680 → basis 封顶 1072、
--       s = 1、设计画布变成 1264×1680：界面不放大，只是两侧可用空间变宽）
--   * 因此页面布局一律按 Layout.VW / Layout.VH 动态计算，不写死 1072 宽。
--
-- 顶部状态栏 / 下拉快捷面板 / 选网弹层另按《微信读书_状态栏与下拉菜单规范》的 1264 × 1680 基准：
--   * ws = min(实际宽, 实际高) / 1264；设计宽度恒为 1264（VW），VH = 实际高 / ws
--     （Kobo Libra 2：ws = 1，与 Legado 层坐标一致；Kindle Voyage 1072×1448：ws≈0.848）
--   * 该层使用独立的 Layout.WX 绘制空间（Canvas 的 space 参数），与页面层的 Layout.s 互不影响。
local Device = require("device")
local Screen = Device.screen

local Layout = {}

Layout.DESIGN_W = 1072
Layout.DESIGN_H = 1448
Layout.WX_W = 1264
Layout.WX_H = 1680
-- 平台：Kindle 走 lipc，Kobo 走 fbink/nickel 那套
Layout.is_kindle = (type(Device.model) == "string" and Device.model:match("^Kindle") ~= nil) or false
Layout.is_kobo = (type(Device.model) == "string" and Device.model:match("^Kobo") ~= nil) or false
-- 界面提示文案里用的设备名（如“返回 Kobo”“请确认 Kobo 已联网”）
Layout.device_name = Layout.is_kindle and "Kindle" or (Layout.is_kobo and "Kobo" or "设备")

Layout.WX = Layout.WX or {}

function Layout.refresh()
    local real_w, real_h = Screen:getWidth(), Screen:getHeight()
    -- 某些平台转屏后 getWidth/getHeight 可能仍返回物理宽高，用 framebuffer 兜底校正
    if Screen.bb then
        local bw, bh = Screen.bb:getWidth(), Screen.bb:getHeight()
        if bw and bh and ((bw > bh) ~= (real_w > real_h)) then
            real_w, real_h = bw, bh
        end
    end
    Layout.real_w, Layout.real_h = real_w, real_h
    local short = math.min(real_w, real_h)

    -- Legado 页面层（1072×1448 基准）
    local basis = math.min(short, Layout.DESIGN_W)
    Layout.s = basis / Layout.DESIGN_W
    Layout.VW = real_w / Layout.s
    Layout.VH = real_h / Layout.s
    Layout.full_w = Layout.VW
    Layout.OX = 0

    -- 微读状态栏 / 下拉面板 / 选网弹层（1264×1680 基准，VW 恒为 1264，横屏居中留白）
    Layout.ws = short / Layout.WX_W
    Layout.WVW = Layout.WX_W
    Layout.WVH = real_h / Layout.ws
    Layout.Wfull_w = real_w / Layout.ws
    Layout.WOX = math.floor((Layout.Wfull_w - Layout.WVW) / 2 + 0.5)
    Layout.WX.s = Layout.ws
    Layout.WX.VW = Layout.WVW
    Layout.WX.VH = Layout.WVH
    Layout.WX.OX = Layout.WOX
    Layout.WX.full_w = Layout.Wfull_w
end

Layout.refresh()

return Layout