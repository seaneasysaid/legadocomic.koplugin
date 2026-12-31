-- 漫画页画质增强: 实时自动灰度(黑场校正) + 3x3 十字锐化，默认全关。
-- 思路参考 comicassistant.koplugin（AGPL-3.0）的算法描述，本文件为独立实现（MIT）。
-- 只处理 8bit 灰度 BB；原图始终在自己手里，处理失败一律退回原图。
local logger = require("logger")
local bit = require("bit")
local has_ffi, ffi = pcall(require, "ffi")
local BB = require("ffi/blitbuffer")

local M = {}

local SHARPEN_LEVELS = { 50, 100, 150, 200, 250, 300, 350, 400, 450, 500 }
local DEFAULT_AG = 60
local DEFAULT_SHARPEN_LEVEL = 4 -- 200%

local CLAMP = {}
for i = 0, 5119 do
    local v = i - 2048
    if v < 0 then v = 0 elseif v > 255 then v = 255 end
    CLAMP[i] = v
end

local native_lib = nil
local native_tried = false
local function get_native()
    if native_tried then return native_lib end
    native_tried = true
    if not has_ffi then return nil end
    local ok_def = pcall(ffi.cdef, [[
        int ca_auto_gray(uint8_t *data, int stride, int x0, int y0, int w, int h, int strength, int inverse);
        void ca_sharpen(uint8_t *data, int stride, int x0, int y0, int w, int h, int strength);
    ]])
    if not ok_def then return nil end
    local candidates = { "armv7_hardfp", "armv7_softfp", "x86_64" }
    for _, arch in ipairs(candidates) do
        local path = M.plugin_dir and (M.plugin_dir .. "/lib/" .. arch .. "/libcomicassist.so")
        if path then
            local ok, lib = pcall(ffi.load, path)
            if ok and lib then
                native_lib = lib
                logger.info("comic enhance: native lib loaded", arch)
                return lib
            end
        end
    end
    return nil
end

local function physical_region(bb, x, y, w, h)
    if not bb or not bb.data or not bb.stride or not bb.getType or bb:getType() ~= BB.TYPE_BB8 then
        return nil
    end
    local lw, lh = bb:getWidth(), bb:getHeight()
    local x0, y0 = math.max(0, math.floor(x)), math.max(0, math.floor(y))
    local x1, y1 = math.min(lw, math.floor(x + w)), math.min(lh, math.floor(y + h))
    if x1 <= x0 or y1 <= y0 then return nil end
    local px, py, pw, ph = x0, y0, x1 - x0, y1 - y0
    if bb.getPhysicalRect then
        px, py, pw, ph = bb:getPhysicalRect(px, py, pw, ph)
    end
    local bw, bh = bb.w or lw, bb.h or lh
    local bx0, by0 = math.max(0, px), math.max(0, py)
    local bx1, by1 = math.min(bw, px + pw), math.min(bh, py + ph)
    if bx1 <= bx0 or by1 <= by0 then return nil end
    local stride0 = tonumber(bb.stride)
    return ffi.cast("uint8_t*", bb.data), stride0, bx0, by0, bx1 - bx0, by1 - by0
end

local function inverse_of(bb)
    if bb.getInverse then
        local ok, v = pcall(function() return bb:getInverse() end)
        if ok and v == 1 then return true end
    end
    return false
end

local function build_gray_lut(data, stride, bx0, by0, rw, rh, strength, inverse)
    local hist = {}
    for i = 0, 255 do hist[i] = 0 end
    for j = by0, by0 + rh - 1, 2 do
        local row = data + stride * j
        for i = bx0, bx0 + rw - 1, 2 do
            local v = row[i]
            if inverse then v = 255 - v end
            hist[v] = hist[v] + 1
        end
    end
    local lo, hi = 0, 255
    while lo < 255 and hist[lo] == 0 do lo = lo + 1 end
    while hi > 0 and hist[hi] == 0 do hi = hi - 1 end
    if hi - lo < 159 then return nil end
    local bp, best = 0, -1
    for i = 0, 63 do
        if hist[i] > best then best = hist[i]; bp = i end
    end
    local total, cum = 0, 0
    for i = 0, 255 do total = total + hist[i] end
    local target = total * 0.08
    local bp_tail = 255
    for i = 0, 255 do
        cum = cum + hist[i]
        if cum >= target then bp_tail = i; break end
    end
    if bp_tail > bp then bp = bp_tail end
    if hi <= bp then return nil end
    local s = strength / 100
    local denom = hi - bp
    local lut = {}
    for r = 0, 255 do
        local d = inverse and (255 - r) or r
        local t
        if d <= bp then
            t = 0
        else
            t = math.floor((d - bp) * 255 / denom + 0.5)
            if t > 255 then t = 255 end
        end
        local v = math.floor(d + (t - d) * s + 0.5)
        if v < 0 then v = 0 elseif v > 255 then v = 255 end
        lut[r] = inverse and (255 - v) or v
    end
    return lut
end

local function apply_gray_lua(data, stride, bx0, by0, rw, rh, strength, inverse)
    local lut = build_gray_lut(data, stride, bx0, by0, rw, rh, strength, inverse)
    if not lut then return false end
    for j = by0, by0 + rh - 1 do
        local row = data + stride * j
        for i = bx0, bx0 + rw - 1 do
            row[i] = lut[row[i]]
        end
    end
    return true
end

local function sharpen_lua(data, stride, bx0, by0, rw, rh, strength)
    if rw < 3 or rh < 3 then return end
    local need = rw * rh
    local out = M._sharpen_buf
    if not out or M._sharpen_cap < need then
        out = ffi.new("uint8_t[?]", need)
        M._sharpen_buf = out
        M._sharpen_cap = need
    end
    for r = 1, rh - 2 do
        local row = data + stride * (by0 + r) + bx0
        local up = row - stride
        local dn = row + stride
        local orow = out + rw * r
        for c = 1, rw - 2 do
            local cc = row[c]
            local d = 4 * cc - row[c - 1] - row[c + 1] - up[c] - dn[c]
            orow[c] = CLAMP[cc + bit.arshift(d * strength + 128, 8) + 2048]
        end
    end
    for r = 1, rh - 2 do
        ffi.copy(data + stride * (by0 + r) + bx0 + 1, out + rw * r + 1, rw - 2)
    end
end

-- 对已有 BB 就地做画质增强（调用前已裁白边）。
-- ag_strength: 0..100；sharpen_strength: 0 或 SHARPEN_LEVELS 里的一挡。
-- 返回 true 表示至少执行了一项增强。
function M.enhance(bb, ag_strength, sharpen_strength)
    ag_strength = tonumber(ag_strength) or 0
    sharpen_strength = tonumber(sharpen_strength) or 0
    if ag_strength <= 0 and sharpen_strength <= 0 then return false end
    if ag_strength > 100 then ag_strength = 100 end
    if sharpen_strength > 500 then sharpen_strength = 500 end
    local ok, result = pcall(function()
        if not has_ffi then return false end
        local data, stride, bx0, by0, rw, rh = physical_region(bb, 0, 0, bb:getWidth(), bb:getHeight())
        if not data then return false end
        local inverse = inverse_of(bb)
        local lib = get_native()
        local applied = false
        if ag_strength > 0 then
            if lib then
                applied = lib.ca_auto_gray(data, stride, bx0, by0, rw, rh, ag_strength, inverse and 1 or 0) ~= 0
            else
                applied = apply_gray_lua(data, stride, bx0, by0, rw, rh, ag_strength, inverse)
            end
        end
        if sharpen_strength > 0 then
            if lib then
                lib.ca_sharpen(data, stride, bx0, by0, rw, rh, sharpen_strength)
            else
                sharpen_lua(data, stride, bx0, by0, rw, rh, sharpen_strength)
            end
            applied = true
        end
        return applied
    end)
    if not ok then
        logger.warn("comic enhance failed, use original:", result)
        return false
    end
    return result == true
end

function M.autoGrayStrength(v)
    local n = tonumber(v)
    if n == nil then return DEFAULT_AG end
    return math.max(0, math.min(100, math.floor(n + 0.5)))
end

function M.sharpenLevel(v)
    local n = tonumber(v)
    if n == nil then return DEFAULT_SHARPEN_LEVEL end
    return math.max(1, math.min(#SHARPEN_LEVELS, math.floor(n + 0.5)))
end

function M.sharpenStrength(level)
    return SHARPEN_LEVELS[M.sharpenLevel(level)]
end

M.SHARPEN_LEVELS = SHARPEN_LEVELS
M.DEFAULT_AG = DEFAULT_AG
M.DEFAULT_SHARPEN_LEVEL = DEFAULT_SHARPEN_LEVEL

return M
