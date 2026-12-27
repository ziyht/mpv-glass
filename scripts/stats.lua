-- Display some stats.
--
-- 来源与许可证：
--   本文件改写自 mpv v0.41.0 自带的 player/lua/stats.lua
--   （https://github.com/mpv-player/mpv/blob/v0.41.0/player/lua/stats.lua，
--    最早来自 https://github.com/Argon-/mpv-stats），按 LGPL-2.1-or-later / GPL-2.0-or-later 分发；
--   原始 mpv-stats 项目为 LGPL-2.1，mpv 新增贡献为 LGPL-2.1+。
--   本修改保留原许可证；许可证全文见 mpv 源码仓库的 LICENSE.LGPL / LICENSE.GPL。
--
-- 本项目的改动（2026-12-27，分支 stats-display）：
--   1. 统计文字改用独立的 ASS OSD 叠加层：左上角定位，文字下面画半透明深色圆角底板
--      （只盖住文字区域，无外阴影；液态玻璃 lib/glass.lua 走 ui_glass 的 Lua 状态和
--       着色器槽位，独立脚本无法共用，故这里用纯 ASS 面板）。
--   2. 标签 / 数值按两列对齐，值用等宽字体；过长的值自动换行，不出屏。
--   3. 字号 / 行距 / 内边距按窗口高度分档（复用 ~~/lua-modules/tiered.lua，与菜单同一套档位逻辑）。
--   4. 行标签、组标题改为简体中文；数值、单位、专业缩写保持原样。
--   5. 克制配色：组标题金色、普通/显示白色、视频与帧耗时蓝色、音频绿色、异常橙色。
--   6. 本机路径只显示文件名；保留原有按键、翻页、自动刷新节奏与各页内容顺序。
--   7. 默认页按「方案一」收紧为约 9 行：左侧固定金色组名，右侧同组项用「·」合并；
--      组首行第一项直接显示内容，长文件名单独一行并换行不省略，合并行放不下时自动拆行。
--      次要项（色彩矩阵 / 原色 / 输出电平 / 采样位置 / 滤波等）完整保留在详细页（Shift+i），
--      详细页一项一行、可滚动、不省略。「MaxCLL」标签改为「最大亮度」。
--   8. 文字渲染对齐 ui_glass 菜单：标签用 mpv osd-font（菜单同款 sans-serif → Helvetica / PingFang SC），
--      数值改用 Menlo；字号档位与菜单同档（1080:19, 2160:20, 2820:20）；
--      去掉 1px 硬描边，改用与菜单 with_halo 相同的柔和黑色光晕（见指标区注释）。
--
-- 原有说明：
-- Please consult the readme for information about usage and configuration:
-- https://github.com/Argon-/mpv-stats
--
-- Please note: not every property is always available and therefore not always
-- visible.

local mp = require 'mp'
local utils = require 'mp.utils'
local input = require 'mp.input'

-- 分档函数与 ui_glass / tiered_osd 共用同一份（~~/lua-modules/tiered.lua）
do
    local lib_dir = mp.command_native({'expand-path', '~~/lua-modules'})
    if type(lib_dir) == 'string' then package.path = lib_dir .. '/?.lua;' .. package.path end
end
local tiered = require 'tiered'

-- Options
local o = {
    -- Default key bindings
    key_page_1 = "1",
    key_page_2 = "2",
    key_page_3 = "3",
    key_page_4 = "4",
    key_page_5 = "5",
    key_page_0 = "0",
    -- For pages which support scrolling
    key_scroll_up = "UP",
    key_scroll_down = "DOWN",
    key_search = "/",
    key_exit = "ESC",
    scroll_lines = 1,

    duration = 4,
    redraw_delay = 1,                -- acts as duration in the toggling case
    ass_formatting = true,
    persistent_overlay = false,      -- whether the stats can be overwritten by other output
    filter_params_max_length = 100,  -- show one filter per line if list exceeds this length
    file_tag_max_length = 128,       -- only show file tags shorter than this length in bytes
    file_tag_max_count = 16,         -- only show the first x file tags
    show_frame_info = false,         -- whether to show the current frame info
    term_clip = true,
    debug = false,

    -- Graph options and style
    plot_perfdata = false,
    plot_vsync_ratio = false,
    plot_vsync_jitter = false,
    plot_cache = true,
    plot_tonemapping_lut = false,
    skip_frames = 5,
    global_max = true,
    flush_graph_data = true,         -- clear data buffers when toggling
    plot_bg_border_color = "0000FF",
    plot_bg_color = "262626",
    plot_color = "FFFFFF",
    plot_bg_border_width = 1.25,

    -- Text style
    font = "",
    font_mono = "Menlo",   -- 数值等宽字体（macOS 系统字体；见下方文字渲染说明）
    font_size = 20,
    font_color = "",
    border_size = 1.65,
    border_color = "",
    shadow_x_offset = math.huge,
    shadow_y_offset = math.huge,
    shadow_color = "",
    alpha = "11",
    vidscale = "auto",

    -- Custom header for ASS tags to style the text output.
    -- Specifying this will ignore the text style values above and just
    -- use this string instead.
    custom_header = "",

    -- Text formatting
    -- With ASS
    ass_nl = "\\N",
    ass_indent = "\\h\\h\\h\\h\\h",
    ass_prefix_sep = "\\h\\h",
    ass_b1 = "{\\b1}",
    ass_b0 = "{\\b0}",
    ass_it1 = "{\\i1}",
    ass_it0 = "{\\i0}",
    -- Without ASS
    no_ass_nl = "\n",
    no_ass_indent = "    ",
    no_ass_prefix_sep = " ",
    no_ass_b1 = "\027[1m",
    no_ass_b0 = "\027[0m",
    no_ass_it1 = "\027[3m",
    no_ass_it0 = "\027[0m",

    bindlist = "no",  -- print page 4 to the terminal on startup and quit mpv

    -- ── 本项目新增：统计页显示设置 ──────────────────────────────────────────────
    -- 字号档位表（与 ui_glass.conf 的 *_tiers 同格式：画面物理高:字号 pt，hidpi=2 口径）。
    -- 1080 = 1080p 片 1:1 窗；2160 = 4K 片 1:1 窗；2820 = 5K 屏全屏。
    font_size_tiers = "1080:19, 2160:20, 2820:20",
    panel_color = "0B0E14",     -- 底板颜色 RRGGBB
    panel_opacity = 0.85,       -- 底板不透明度（0..1）
    panel_border_opacity = 0.16,-- 底板上细描边的不透明度（0 = 不画）
    label_column_max_ratio = 0.32, -- 标签列最多占可用宽度的比例
}

local update_scale
require "mp.options".read_options(o, nil, function ()
    if update_scale then update_scale() end
end)

local format = string.format
local max = math.max
local min = math.min

-- Scaled metrics
local font_size = o.font_size
local border_size = o.border_size
local shadow_x_offset = o.shadow_x_offset
local shadow_y_offset = o.shadow_y_offset
local plot_bg_border_width = o.plot_bg_border_width
-- Function used to record performance data
local recorder = nil
-- Timer used for redrawing (toggling) and clearing the screen (oneshot)
local display_timer = nil
-- Timer used to update cache stats.
local cache_recorder_timer
-- Current page and <page key>:<page function> mappings
local curr_page = o.key_page_1
local pages = {}
local scroll_bound = false
local searched_text
local tm_viz_prev = nil
-- Save these sequences locally as we'll need them a lot
local ass_start = mp.get_property_osd("osd-ass-cc/0")
local ass_stop = mp.get_property_osd("osd-ass-cc/1")
-- Ring buffers for the values used to construct a graph.
-- .pos denotes the current position, .len the buffer length
-- .max is the max value in the corresponding buffer
local vsratio_buf, vsjitter_buf
local function init_buffers()
    vsratio_buf = {0, pos = 1, len = 50, max = 0}
    vsjitter_buf = {0, pos = 1, len = 50, max = 0}
end
local cache_ahead_buf, cache_speed_buf
local perf_buffers = {}
local process_key_binding

local property_cache = {}

local function get_property_cached(name, def)
    if property_cache[name] ~= nil then
        return property_cache[name]
    end
    return def
end

local function graph_add_value(graph, value)
    graph.pos = (graph.pos % graph.len) + 1
    graph[graph.pos] = value
    graph.max = max(graph.max, value)
end

local function has_vo_window()
    return mp.get_property_native("vo-configured") and mp.get_property_native("video-osd")
end

-- ── 布局 / 配色 / 文本工具 ───────────────────────────────────────────────────

-- 克制配色（整页 5 种）：组标题金、普通/显示白、视频与帧耗时蓝、音频绿、异常橙。
local COLORS = {
    normal = "F2F5FA",
    header = "FFD166",
    video  = "7FC8FF",
    audio  = "8BE28B",
    warn   = "FF9F43",
}

local function palette(name)
    return COLORS[name] or COLORS.normal
end

-- RRGGBB -> ASS 的 BBGGRR
local function bgr(rgb)
    return rgb:sub(5, 6) .. rgb:sub(3, 4) .. rgb:sub(1, 2)
end

-- 不透明度 0..1 -> ASS alpha 十六进制（00 不透明，FF 全透明）
local function alpha_hex(opacity)
    local a = 1 - max(0, min(1, opacity))
    return format("%02X", math.floor(a * 255 + 0.5))
end

-- 逐 UTF-8 码点切分（Lua 5.1 / LuaJIT 无 utf8 库）
local function utf8_codepoints(s)
    local out = {}
    local i, n = 1, #s
    while i <= n do
        local b = s:byte(i)
        local cp, len
        if b < 0x80 then
            cp, len = b, 1
        elseif b < 0xE0 then
            cp, len = b - 0xC0, 2
        elseif b < 0xF0 then
            cp, len = b - 0xE0, 3
        else
            cp, len = b - 0xF0, 4
        end
        for k = 1, len - 1 do
            cp = cp * 64 + ((s:byte(i + k) or 0x80) - 0x80)
        end
        out[#out + 1] = { cp = cp, s = s:sub(i, i + len - 1) }
        i = i + len
    end
    return out
end

-- 等宽字体下每个码点的宽度（单位 em）：ASCII/拉丁/希腊约 0.62em，汉字/全角/符号 1em
local function cp_width_em(cp)
    if cp >= 0x1100 and (
        cp <= 0x115F or
        (cp >= 0x2E80 and cp <= 0xA4CF) or
        (cp >= 0xAC00 and cp <= 0xD7A3) or
        (cp >= 0xF900 and cp <= 0xFAFF) or
        (cp >= 0xFE30 and cp <= 0xFE4F) or
        (cp >= 0xFF00 and cp <= 0xFF60) or
        (cp >= 0xFFE0 and cp <= 0xFFE6) or
        (cp >= 0x20000 and cp <= 0x3FFFD) or
        (cp >= 0x1F300 and cp <= 0x1FAFF)
    ) then
        return 1.0
    end
    if cp >= 0x2000 then return 1.0 end -- 箭头、符号等回退字形偏宽，按全角估算更安全
    return 0.62
end

local function measure_px(s, font_px)
    if not s or s == "" then return 0 end
    local w = 0
    for _, c in ipairs(utf8_codepoints(s)) do
        w = w + cp_width_em(c.cp) * font_px
    end
    return w
end

local function split(str, pat, plain)
    local init = 1
    local r, i, find, sub = {}, 1, string.find, string.sub
    repeat
        local f0, f1 = find(str, pat, init, plain)
        r[i], i = sub(str, init, f0 and f0 - 1), i + 1
        init = f0 and f1 + 1
    until f0 == nil
    return r
end

-- 按像素宽度折行：优先在空格 / 斜杠 / 逗号处断，过长的连续串按字符断；保留所有字符。
local function wrap_text(text, max_w, font_px)
    if text == nil then return {} end
    text = tostring(text)
    if text == "" then return {""} end
    local lines = {}
    local function is_break_char(c)
        return c == " " or c == "\t" or c == "/" or c == "," or c == "，" or c == ";" or c == "："
    end
    for _, explicit in ipairs(split(text, "\n", true)) do
        if explicit == "" then
            lines[#lines + 1] = ""
        elseif max_w <= 0 then
            lines[#lines + 1] = explicit
        else
            local cps = utf8_codepoints(explicit)
            local cur, cur_w, last_break = {}, 0, nil
            local function flush(upto)
                local t = {}
                for i = 1, upto do t[#t + 1] = cur[i].s end
                local s = table.concat(t)
                s = s:gsub("[ \t]+$", "")
                lines[#lines + 1] = s
            end
            for idx = 1, #cps do
                local c = cps[idx]
                local w = cp_width_em(c.cp) * font_px
                if #cur > 0 and cur_w + w > max_w + 0.01 then
                    if last_break and last_break > 1 then
                        flush(last_break)
                        local carry = {}
                        for i = last_break + 1, #cur do carry[#carry + 1] = cur[i] end
                        cur, cur_w, last_break = carry, 0, nil
                        for i = 1, #cur do
                            cur_w = cur_w + cp_width_em(cur[i].cp) * font_px
                            if is_break_char(cur[i].s) then last_break = i end
                        end
                    else
                        flush(#cur)
                        cur, cur_w, last_break = {}, 0, nil
                    end
                    if #cur > 0 and cur_w + w > max_w + 0.01 then
                        flush(#cur)
                        cur, cur_w, last_break = {}, 0, nil
                    end
                end
                cur[#cur + 1] = c
                cur_w = cur_w + w
                if is_break_char(c.s) then last_break = #cur end
            end
            if #cur > 0 then flush(#cur) end
        end
    end
    if #lines == 0 then lines[1] = "" end
    return lines
end

-- 本机路径只保留文件名（隐私 + 行短）
local function basename_of(p)
    if type(p) ~= "string" then return p end
    p = p:gsub("[/\\]+$", "")
    local b = p:match("([^/\\]+)$")
    return b or p
end

local function looks_like_path(s)
    return s:sub(1, 1) == "/" or s:match("^~[/\\]") ~= nil or s:match("^%a:[/\\]") ~= nil
end

local function shorten_token(tok)
    local k, v = tok:match("^(.-=)(.*)$")
    if k then
        local trail = v:match('([%)\\]",;%}]*)$') or ""
        local core = v:sub(1, #v - #trail)
        if looks_like_path(core) and not core:find("://", 1, true) then
            return k .. basename_of(core) .. trail
        end
        return tok
    end
    local lead = tok:match('^([%("]*)$') and "" or (tok:match('^([%("]*)') or "")
    local rest = tok:sub(#lead + 1)
    local trail = rest:match('([%)\\]",;%}]*)$') or ""
    local core = rest:sub(1, #rest - #trail)
    if looks_like_path(core) and not core:find("://", 1, true) then
        return lead .. basename_of(core) .. trail
    end
    return tok
end

local function shorten_paths(s)
    if type(s) ~= "string" then return s end
    if looks_like_path(s) and not s:find("%s") then return basename_of(s) end
    return (s:gsub("%S+", shorten_token))
end

local function ass_escape(s)
    if not s then return "" end
    return (tostring(s):gsub("([{}])", "\\%1"))
end

-- 圆角矩形路径（ASS 绘图坐标）
local function rounded_rect_path(x, y, w, h, r)
    r = max(0, min(r, w / 2, h / 2))
    local k = 0.5522847498 * r
    local x2, y2 = x + w, y + h
    return format(
        "m %.2f %.2f l %.2f %.2f b %.2f %.2f %.2f %.2f %.2f %.2f l %.2f %.2f " ..
        "b %.2f %.2f %.2f %.2f %.2f %.2f l %.2f %.2f b %.2f %.2f %.2f %.2f %.2f %.2f " ..
        "l %.2f %.2f b %.2f %.2f %.2f %.2f %.2f %.2f",
        x + r, y, x2 - r, y,
        x2 - r + k, y, x2, y + r - k, x2, y + r,
        x2, y2 - r,
        x2, y2 - r + k, x2 - r + k, y2, x2 - r, y2,
        x + r, y2,
        x + r - k, y2, x, y2 - r + k, x, y2 - r,
        x, y + r,
        x, y + r - k, x + r - k, y, x + r, y)
end

-- ── 行模型 ──────────────────────────────────────────────────────────────────
-- 页面由 header（固定）和 content（可滚动）两组行组成；每行是 group 或 row。
local function add_group(list, label, color)
    list[#list + 1] = {kind = "group", label = tostring(label or ""), color = color or "header"}
end

local function add_row(list, label, value, color, opts)
    if value == nil then return false end
    value = tostring(value)
    if value == "" then return false end
    opts = opts or {}
    list[#list + 1] = {
        kind = "row",
        label = tostring(label or ""),
        value = value,
        color = color or "normal",
        label_color = opts.label_color,
        value_color = opts.value_color,
        plot = opts.plot,
        cached = opts.cached,
    }
    return true
end

local function header_row(title, hint)
    return {kind = "row", label = title, value = hint or "", color = "normal",
            label_color = "header", value_color = "normal"}
end

local function scroll_hint(search)
    local hint = format("（%s/%s 滚动", o.key_scroll_up, o.key_scroll_down)
    if search then hint = hint .. "，" .. o.key_search .. " 搜索" end
    return hint .. "）"
end

local function sorted_keys(t, comp_fn)
    local keys = {}
    for k, _ in pairs(t) do
        keys[#keys + 1] = k
    end
    table.sort(keys, comp_fn)
    return keys
end

-- ── 文字渲染参数（与 ui_glass 菜单同源） ────────────────────────────────────
-- 两个脚本运行环境不同，不能直接 require ui_glass；以下参数照搬自：
--   · 标签字体：scripts/ui_glass/main.lua 的 `config.font = mp.get_property('options/osd-font')`
--     （本机 mpv.conf osd-font="sans-serif"，CoreText 下为 Helvetica / PingFang SC）。
--   · 数值等宽字体：Menlo（macOS 系统字体）；旧的 "monospace" 在 CoreText 下实际被解析成
--     Courier / Courier-Bold（细、旧式），小字号下观感发虚、与菜单字体不搭，已弃用。
--   · 柔和黑光晕：scripts/ui_glass/elements/Menu.lua 的 with_halo：
--       border = 1.6 * glass_scale，blur = 2.0 * glass_scale，border_color = 黑色，
--       border 不透明度 = 文字不透明度 * 0.6（lib/utils.lua opacity_to_alpha：alpha 0x66）；
--       glass_scale = topbar_scale = hidpi * tiered(top_bar_size_tiers) / 40
--       （ui_glass/main.lua tiered_scale；script-opts/ui_glass.conf: 1080:40, 2160:60, 2820:60；
--        只随标题栏档位/DPI变化，不随字号放大）。
--   · 字号档位：与 ui_glass.conf menu_font_size_tiers 完全同档：1080:19, 2160:20, 2820:20
--       （hidpi=2 下物理 38 / 40 / 40px，与菜单同档位同字号）。
local GLASS_TOPBAR_TIERS = "1080:40, 2160:60, 2820:60"
local GLASS_TOPBAR_BASE = 40
local HALO_BORDER_FACTOR = 1.6
local HALO_BLUR_FACTOR = 2.0
local HALO_BORDER_OPACITY = 0.6

local function label_font_name()
    local f = mp.get_property("options/osd-font")
    if not f or f == "" then f = (o.font and o.font ~= "") and o.font or "sans-serif" end
    return f
end

local function value_font_name()
    if o.font_mono and o.font_mono ~= "" then return o.font_mono end
    return "Menlo"
end

-- ── 指标（随窗口高度分档） ──────────────────────────────────────────────────
local function get_metrics(scale)
    local W, H = mp.get_osd_size()
    if not W or W <= 0 or not H or H <= 0 then
        W = mp.get_property_number("osd-width", 1280) or 1280
        H = mp.get_property_number("osd-height", 720) or 720
    end
    local hidpi = mp.get_property_number("display-hidpi-scale", 1) or 1
    if hidpi <= 0 then hidpi = 1 end
    local pt = tiered.size(H, o.font_size_tiers)
    local font_px
    if pt then
        font_px = pt * hidpi
    else
        -- 未配置档位表时的回退：与原 font_size 的视觉大小接近（原 8 -> 1080 下约 12px）
        font_px = o.font_size * H / 720
    end
    font_px = font_px * (scale or 1)
    font_px = max(9, math.floor(font_px + 0.5))

    local line_h = max(font_px + 4, math.floor(font_px * 1.36 + 0.5))
    local header_font_px = max(font_px + 1, math.floor(font_px * 1.12 + 0.5))
    local header_line_h = math.floor(header_font_px * 1.36 + 0.5)
    local pad_x = math.floor(font_px * 0.6 + 0.5)
    local pad_y = math.floor(font_px * 0.55 + 0.5)
    local margin = math.floor(font_px * 0.45 + 0.5)
    local col_gap = math.floor(font_px * 0.8 + 0.5)
    local header_gap = math.floor(line_h * 0.65 + 0.5)
    local border_px = max(1, math.floor(font_px * 0.05 + 0.5))
    -- 光晕按 ui_glass 菜单的 glass_scale 计算（与字号分档无关，照搬 with_halo 公式）
    local topbar_val = tiered.size(H, GLASS_TOPBAR_TIERS) or GLASS_TOPBAR_BASE
    local glass_scale = hidpi * topbar_val / GLASS_TOPBAR_BASE
    local halo_border = HALO_BORDER_FACTOR * glass_scale
    local halo_blur = HALO_BLUR_FACTOR * glass_scale
    local halo_alpha = alpha_hex(HALO_BORDER_OPACITY)
    local radius = max(4, math.floor(font_px * 0.55 + 0.5))
    return {
        W = W, H = H, hidpi = hidpi,
        font_px = font_px, line_h = line_h,
        header_font_px = header_font_px, header_line_h = header_line_h,
        pad_x = pad_x, pad_y = pad_y, margin = margin,
        col_gap = col_gap, header_gap = header_gap,
        border_px = border_px, text_border = halo_border,
        halo_border = halo_border, halo_blur = halo_blur, halo_alpha = halo_alpha,
        radius = radius,
    }
end

-- opts: { font = 字体名, center = true 用 \an4 垂直居中, nobold = true 不用粗体 }
local function text_event(x, y, text, font_px, bold, rgb, m, opts)
    opts = opts or {}
    local font = opts.font or value_font_name()
    local align = opts.center and "\\an4" or "\\an7"
    local weight = (bold and not opts.nobold) and 1 or 0
    return format(
        "{\\rDefault%s\\pos(%.1f,%.1f)\\blur%.2f\\fn%s\\fs%d\\q2\\b%d\\shad0\\bord%.2f" ..
        "\\3c&H000000&\\3a&H%s&\\1c&H%s&\\1a&H00&}%s",
        align, x, y, m.halo_blur, font, font_px, weight, m.halo_border, m.halo_alpha,
        bgr(rgb), ass_escape(text))
end

-- 迷你折线图几何：从旧到新画填充面积图，宽度不超过可用列宽
local function make_plot_geom(plot, m, max_w)
    if not plot or not plot.values then return nil end
    local values = plot.values
    local len = plot.len or 50
    local count = min(plot.count or plot.pos or 0, len)
    if count < 1 then return nil end
    local pos = plot.pos or 0
    local samples = {}
    for k = count - 1, 0, -1 do
        local idx = ((pos - 1 - k) % len) + 1
        local v = values[idx]
        if v ~= nil then samples[#samples + 1] = v end
    end
    if #samples < 1 then return nil end
    local vmax = plot.vmax or 0
    if vmax <= 0 then
        for _, v in ipairs(samples) do if v > vmax then vmax = v end end
    end
    local h = max(6, math.floor(m.font_px * 0.75 + 0.5))
    local x_tics = plot.x_tics or 1
    local step = x_tics * m.font_px
    local w = step * (#samples - 1)
    local cap = max(1, min(max_w, math.floor(m.font_px * 16)))
    if w > cap and #samples > 1 then
        w = cap
        step = w / (#samples - 1)
    end
    if w < 1 then w = 1 end
    local function y_of(v)
        if vmax <= 0 then return h end
        local ratio = max(0, min(1, v / vmax))
        return h - ratio * (h - 1)
    end
    local path = format("m 0 %.2f", h)
    for i = 1, #samples do
        path = path .. format(" l %.2f %.2f", (i - 1) * step, y_of(samples[i]))
    end
    if #samples == 1 then
        path = path .. format(" l %.2f %.2f", w, y_of(samples[1]))
    else
        path = path .. format(" l %.2f %.2f", w, y_of(samples[#samples]))
    end
    path = path .. format(" l %.2f %.2f l 0 %.2f", w, h, h)
    local bg = format("m 0 0 l %.2f 0 l %.2f %.2f l 0 %.2f", w, w, h, h)
    return {w = math.ceil(w), h = h, bg = bg, path = path}
end

local function add_plot_events(events, p, px, py, rgb, m)
    events[#events + 1] = format(
        "{\\rDefault\\an7\\pos(%.1f,%.1f)\\p1\\bord0\\shad0\\1c&H%s&\\1a&H%s&}%s{\\p0}",
        px, py, bgr(o.panel_color), alpha_hex(0.70), p.bg)
    events[#events + 1] = format(
        "{\\rDefault\\an7\\pos(%.1f,%.1f)\\p1\\bord0\\shad0\\1c&H%s&\\1a&H%s&}%s{\\p0}",
        px, py, bgr(rgb), alpha_hex(0.85), p.path)
end

-- 构建一帧的 ASS 事件列表；返回 layout 表
local function build_layout(rows, m)
    local W, H = m.W, m.H
    local content_cap = max(m.font_px * 8, W - 2 * m.margin)
    local inner_cap = max(m.font_px * 6, content_cap - 2 * m.pad_x)

    local max_label_w = 0
    for _, row in ipairs(rows) do
        if row.kind ~= "group" and row.label and row.label ~= "" then
            local lw = measure_px(row.label, m.font_px)
            if lw > max_label_w then max_label_w = lw end
        end
    end
    local label_cap = math.floor(inner_cap * max(0.1, min(0.6, o.label_column_max_ratio or 0.32)))
    local label_col_w = math.min(max_label_w, label_cap)
    if label_col_w < m.font_px then label_col_w = min(max_label_w, label_cap) end
    local col_gap = label_col_w > 0 and m.col_gap or 0
    local value_x_rel = m.pad_x + label_col_w + col_gap
    local value_max_w = max(m.font_px * 4, W - 2 * m.margin - m.pad_x - value_x_rel)

    local items = {}
    local content_w = 0
    local total_h = 0
    for idx, row in ipairs(rows) do
        local item = {row = row, kind = row.kind or "row"}
        if item.kind == "group" then
            local hlines = wrap_text(row.label or "", inner_cap, m.header_font_px)
            local w = 0
            for _, l in ipairs(hlines) do w = max(w, measure_px(l, m.header_font_px)) end
            local space = idx > 1 and m.header_gap or 0
            item.hlines = hlines
            item.space = space
            item.height = space + #hlines * m.header_line_h
            content_w = max(content_w, w)
        else
            local label = row.label or ""
            local value = row.value or ""
            local llines = {}
            if label ~= "" then
                llines = wrap_text(label, label_col_w > 0 and label_col_w or inner_cap, m.font_px)
            end
            local vlines = wrap_text(value, value_max_w, m.font_px)
            item.llines, item.vlines = llines, vlines
            local nlines = max(#llines, #vlines, 1)
            item.height = nlines * m.line_h

            local vw = 0
            for _, l in ipairs(vlines) do vw = max(vw, measure_px(l, m.font_px)) end
            local lw = 0
            for _, l in ipairs(llines) do lw = max(lw, measure_px(l, m.font_px)) end
            local row_w = max(label_col_w, lw) + (label_col_w > 0 and col_gap or 0) + vw

            if row.plot then
                local single = (#vlines <= 1)
                local gap = m.font_px * 0.6
                local inline_cap = value_max_w - vw - gap
                local p, inline
                if single and inline_cap >= m.font_px * 2 then
                    -- 优先和文本同一行：按剩余宽度压缩迷你图，避免被迫换到下一行
                    p = make_plot_geom(row.plot, m, inline_cap)
                    inline = p ~= nil
                else
                    p = make_plot_geom(row.plot, m, min(value_max_w, math.floor(m.font_px * 16)))
                    inline = false
                end
                if p then
                    item.plot = p
                    if inline then
                        item.plot_inline = true
                        row_w = max(row_w, label_col_w + (label_col_w > 0 and col_gap or 0) + vw + gap + p.w)
                        item.plot_x_offset = vw + gap
                    else
                        item.plot_inline = false
                        local top_gap = math.floor(m.font_px * 0.25 + 0.5)
                        local bottom_gap = math.floor(m.font_px * 0.25 + 0.5)
                        item.plot_y_offset = #vlines * m.line_h + top_gap
                        item.height = item.height + top_gap + p.h + bottom_gap
                        row_w = max(row_w, label_col_w + (label_col_w > 0 and col_gap or 0) + max(vw, p.w))
                    end
                end
            end
            content_w = max(content_w, row_w)
        end
        total_h = total_h + item.height
        items[#items + 1] = item
    end

    local panel_w = min(content_cap, math.floor(content_w + 0.5) + 2 * m.pad_x)
    local panel_h = math.floor(total_h + 0.5) + 2 * m.pad_y
    local x0, y0 = m.margin, m.margin

    local events = {}
    local radius = m.radius
    events[#events + 1] = format(
        "{\\rDefault\\an7\\pos(0,0)\\p1\\bord%d\\shad0\\1c&H%s&\\1a&H%s&\\3c&HFFFFFF&\\3a&H%s&}%s{\\p0}",
        m.border_px, bgr(o.panel_color), alpha_hex(o.panel_opacity),
        alpha_hex(o.panel_border_opacity),
        rounded_rect_path(x0, y0, panel_w, panel_h, radius))

    local text_x = x0 + m.pad_x
    local value_x = text_x + label_col_w + col_gap
    local y = y0 + m.pad_y
    for _, item in ipairs(items) do
        local row = item.row
        if item.kind == "group" then
            y = y + item.space
            events[#events + 1] = text_event(text_x, y, table.concat(item.hlines, "\\N"),
                m.header_font_px, false, palette(row.color or "header"), m,
                {font = label_font_name(), nobold = true})
            y = y + #item.hlines * m.header_line_h
        else
            if item.llines and #item.llines > 0 then
                events[#events + 1] = text_event(text_x, y, table.concat(item.llines, "\\N"),
                    m.font_px, false, palette(row.label_color or "normal"), m,
                    {font = label_font_name(), nobold = true})
            end
            if item.vlines and #item.vlines > 0 then
                events[#events + 1] = text_event(value_x, y, table.concat(item.vlines, "\\N"),
                    m.font_px, false, palette(row.value_color or row.color), m,
                    {font = value_font_name(), nobold = true})
            end
            if item.plot then
                local rgb = palette(row.color)
                if item.plot_inline then
                    local py = y + math.floor((m.line_h - item.plot.h) / 2)
                    add_plot_events(events, item.plot, value_x + item.plot_x_offset, py, rgb, m)
                else
                    local py = y + (item.plot_y_offset or (#item.vlines * m.line_h))
                    add_plot_events(events, item.plot, value_x, py, rgb, m)
                end
            end
            y = y + item.height
        end
    end

    return {
        W = W, H = H,
        ass = table.concat(events, "\n"),
        panel = {x = x0, y = y0, w = panel_w, h = panel_h},
        height = panel_h + 2 * m.margin,
        font_px = m.font_px,
    }
end

-- 页面的物理排版：默认页放不下时按比例缩小字号；滚动页放不下时裁掉末尾（可继续翻页）
local function render_layout(rows, header_count, fit_mode)
    local work = {}
    for i, r in ipairs(rows) do work[i] = r end
    local scale = 1
    local last_layout, last_m
    for _ = 1, 16 do
        local m = get_metrics(scale)
        local layout = build_layout(work, m)
        last_layout, last_m = layout, m
        local avail = m.H - 2 * m.margin
        if layout.height <= avail then
            if fit_mode == "trim" and #work > header_count + 1 and work[#work].kind == "group" then
                -- 不在底部留下没有内容的组标题
                work[#work] = nil
                last_layout = build_layout(work, m)
                return last_layout, m
            end
            return layout, m
        end
        if fit_mode == "trim" then
            if #work <= header_count + 1 then return layout, m end
            work[#work] = nil
            if #work > header_count + 1 and work[#work].kind == "group" then
                work[#work] = nil
            end
        else
            if m.font_px <= 9 then return layout, m end
            local ratio = max(0.75, min(0.97, avail / layout.height))
            local next_scale = scale * ratio
            if math.floor(get_metrics(next_scale).font_px + 0.5) >= m.font_px then
                next_scale = scale * 0.94
            end
            scale = next_scale
        end
    end
    return last_layout, last_m
end

-- ── 方案一：默认摘要页布局 ──────────────────────────────────────────────────
-- groups: { {name, name_color, value_color, lines = { {text=...} | {items={ {label?, value, value_color?} }} }}}
-- 左侧固定列显示金色组名；组首行首项等按示例省略自明标签；项间统一用「 · 」；
-- 合并行放不下时按项拆到下一行；单项过长（文件名等）按内容宽度换行，不省略。
local function render_summary(groups, fit_mode)
    local function build(m)
        local W, H = m.W, m.H
        local content_cap = max(m.font_px * 6, W - 2 * m.margin)
        local inner_cap = max(m.font_px * 4, content_cap - 2 * m.pad_x)
        local label_font = label_font_name()
        local value_font = value_font_name()

        local vis = {}
        for _, g in ipairs(groups or {}) do
            local lines = {}
            for _, line in ipairs(g.lines or {}) do
                if line.text and line.text ~= "" then
                    lines[#lines + 1] = line
                elseif line.items then
                    local items = {}
                    for _, it in ipairs(line.items) do
                        if it and it.value ~= nil and tostring(it.value) ~= "" then
                            items[#items + 1] = it
                        end
                    end
                    if #items > 0 then lines[#lines + 1] = {items = items} end
                end
            end
            if #lines > 0 then
                vis[#vis + 1] = {
                    name = g.name,
                    name_color = g.name_color or "header",
                    value_color = g.value_color or "normal",
                    lines = lines,
                }
            end
        end

        local group_col_w = 0
        for _, g in ipairs(vis) do
            group_col_w = max(group_col_w, measure_px(g.name or "", m.font_px))
        end
        local col_gap = group_col_w > 0 and m.col_gap or 0
        local content_w = max(m.font_px * 3, inner_cap - group_col_w - col_gap)
        local sep_text = " · "
        local sep_w = measure_px(sep_text, m.font_px)
        local label_gap = max(1, math.floor(m.font_px * 0.35 + 0.5))

        local phys = {}
        local function push_line(segments, g, first)
            if #segments == 0 then return end
            local line_w = 0
            for _, s in ipairs(segments) do
                local w = measure_px(s.text, m.font_px)
                s.w = w
                if s.x_rel + w > line_w then line_w = s.x_rel + w end
            end
            phys[#phys + 1] = {
                segments = segments,
                group_name = first and g.name or nil,
                group_name_color = g.name_color,
                group_first = first and true or false,
                line_w = line_w,
            }
        end

        for _, g in ipairs(vis) do
            local first_of_group = true
            for _, line in ipairs(g.lines) do
                if line.text then
                    local chunks = wrap_text(line.text, content_w, m.font_px)
                    for _, chunk in ipairs(chunks) do
                        if chunk ~= "" then
                            push_line({{x_rel = 0, text = chunk, font = value_font,
                                        color = line.color or g.value_color}}, g, first_of_group)
                            first_of_group = false
                        end
                    end
                else
                    local cur = {segments = {}, x = 0}
                    local function flush_cur()
                        if #cur.segments > 0 then
                            push_line(cur.segments, g, first_of_group)
                            first_of_group = false
                        end
                        cur = {segments = {}, x = 0}
                    end
                    for _, it in ipairs(line.items) do
                        local label = it.label
                        local has_label = label ~= nil and label ~= ""
                        local value = tostring(it.value)
                        local value_color = it.value_color or it.color or g.value_color
                        local label_w = has_label and measure_px(label, m.font_px) or 0
                        local gap = has_label and label_gap or 0
                        local value_w = measure_px(value, m.font_px)
                        local item_w = label_w + gap + value_w
                        if #cur.segments > 0 and cur.x + sep_w + item_w > content_w + 0.01 then
                            flush_cur()
                        end
                        if item_w <= content_w + 0.01 then
                            if #cur.segments > 0 then
                                cur.segments[#cur.segments + 1] = {
                                    x_rel = cur.x, text = sep_text, font = value_font, color = "normal"}
                                cur.x = cur.x + sep_w
                            end
                            if has_label then
                                cur.segments[#cur.segments + 1] = {
                                    x_rel = cur.x, text = label, font = label_font, color = "normal"}
                                cur.x = cur.x + label_w + gap
                            end
                            cur.segments[#cur.segments + 1] = {
                                x_rel = cur.x, text = value, font = value_font, color = value_color}
                            cur.x = cur.x + value_w
                        else
                            -- 单项本身过宽：换行显示全部内容，后续项另起一行
                            if #cur.segments > 0 then flush_cur() end
                            if has_label then
                                local avail = max(m.font_px * 2, content_w - label_w - gap)
                                local chunks = wrap_text(value, avail, m.font_px)
                                for ci, chunk in ipairs(chunks) do
                                    local segs, x = {}, 0
                                    if ci == 1 then
                                        segs[#segs + 1] = {
                                            x_rel = 0, text = label, font = label_font, color = "normal"}
                                        x = label_w + gap
                                    end
                                    segs[#segs + 1] = {
                                        x_rel = x, text = chunk, font = value_font, color = value_color}
                                    cur.segments = segs
                                    cur.x = x + measure_px(chunk, m.font_px)
                                    flush_cur()
                                end
                            else
                                local chunks = wrap_text(value, content_w, m.font_px)
                                for _, chunk in ipairs(chunks) do
                                    cur.segments = {
                                        {x_rel = 0, text = chunk, font = value_font, color = value_color}}
                                    cur.x = measure_px(chunk, m.font_px)
                                    flush_cur()
                                end
                            end
                        end
                    end
                    flush_cur()
                end
            end
        end

        if #phys == 0 then return nil, m end

        local group_gap = max(4, math.floor(m.font_px * 0.55 + 0.5))
        local total_h, max_extent = 0, 0
        for i, p in ipairs(phys) do
            p.space = (i > 1 and p.group_first) and group_gap or 0
            total_h = total_h + p.space + m.line_h
            local extent = p.line_w
            if p.group_first then
                extent = max(group_col_w + col_gap + p.line_w, group_col_w)
            end
            if extent > max_extent then max_extent = extent end
        end
        local panel_w = min(content_cap, math.floor(max_extent + 0.5) + 2 * m.pad_x)
        local panel_h = math.floor(total_h + 0.5) + 2 * m.pad_y
        local x0, y0 = m.margin, m.margin

        local events = {}
        events[#events + 1] = format(
            "{\\rDefault\\an7\\pos(0,0)\\p1\\bord%d\\shad0\\1c&H%s&\\1a&H%s&\\3c&HFFFFFF&\\3a&H%s&}%s{\\p0}",
            m.border_px, bgr(o.panel_color), alpha_hex(o.panel_opacity),
            alpha_hex(o.panel_border_opacity),
            rounded_rect_path(x0, y0, panel_w, panel_h, m.radius))

        local text_x = x0 + m.pad_x
        local content_x = text_x + group_col_w + col_gap
        local y = y0 + m.pad_y
        for _, p in ipairs(phys) do
            y = y + p.space
            local cy = y + m.line_h / 2
            if p.group_first and p.group_name and p.group_name ~= "" then
                events[#events + 1] = text_event(text_x, cy, p.group_name, m.font_px, false,
                    palette(p.group_name_color or "header"), m,
                    {font = label_font, center = true, nobold = true})
            end
            for _, s in ipairs(p.segments) do
                events[#events + 1] = text_event(content_x + s.x_rel, cy, s.text, m.font_px, false,
                    palette(s.color), m, {font = s.font, center = true, nobold = true})
            end
            y = y + m.line_h
        end

        return {
            W = W, H = H,
            ass = table.concat(events, "\n"),
            panel = {x = x0, y = y0, w = panel_w, h = panel_h},
            height = panel_h + 2 * m.margin,
            font_px = m.font_px,
        }, m
    end

    local scale = 1
    local last_layout, last_m
    for _ = 1, 16 do
        local m = get_metrics(scale)
        local layout
        layout, m = build(m)
        last_layout, last_m = layout, m
        if not layout then return nil, m end
        local avail = m.H - 2 * m.margin
        if layout.height <= avail then return layout, m end
        if m.font_px <= 9 then return layout, m end
        local ratio = max(0.75, min(0.97, avail / layout.height))
        local next_scale = scale * ratio
        if math.floor(get_metrics(next_scale).font_px + 0.5) >= m.font_px then
            next_scale = scale * 0.94
        end
        scale = next_scale
    end
    return last_layout, last_m
end

-- ── 属性 / 数据行构建 ────────────────────────────────────────────────────────

local function add_prop_row(R, label, prop, color, opts)
    opts = opts or {}
    local v = opts.cached and get_property_cached(prop) or mp.get_property_osd(prop)
    if not v or v == "" then return false end
    if opts.excluded and opts.excluded[v] then return false end
    v = tostring(v)
    if opts.transform then v = opts.transform(v) end
    if opts.prefix then v = opts.prefix .. v end
    if opts.suffix then v = v .. opts.suffix end
    return add_row(R, label, v, opts.color or color, opts)
end

local function fps_text(prop, eprop, unit)
    local fps = mp.get_property_osd(prop) or ""
    local efps = ""
    if eprop and eprop ~= "" then efps = mp.get_property_osd(eprop) or "" end
    if fps ~= "" and efps ~= "" and fps ~= efps then
        return fps .. " / " .. efps .. unit
    elseif fps ~= "" then
        return fps .. unit
    elseif efps ~= "" then
        return efps .. unit
    end
    return nil
end

local function add_fps_rows(R, label, prop, eprop, color)
    local unit = prop == "display-fps" and " Hz" or " fps"
    local s = fps_text(prop, eprop, unit)
    if s then add_row(R, label, s, color) end
end

local function codec_text(track)
    if not track or not track["codec-desc"] then return nil end
    local codec = tostring(track["codec-desc"])
    local extra = {}
    if track["codec-profile"] then extra[#extra + 1] = track["codec-profile"] end
    if track["codec"] ~= track["decoder"] and track["decoder"] then
        extra[#extra + 1] = track["decoder"]
    end
    if #extra > 0 then codec = codec .. " [" .. table.concat(extra, "] [") .. "]" end
    return codec
end

local function merge_audio(r, ro, prop)
    local a = r[prop] or ro[prop]
    local b = ro[prop] or r[prop]
    if a == nil then return b end
    if a == b then return a end
    return tostring(a) .. " → " .. tostring(b)
end

local function compact_res_text(r, w_prop, h_prop)
    if not r then return nil end
    w_prop = w_prop or "w"
    h_prop = h_prop or "h"
    local w = r[w_prop]
    if w == nil then return nil end
    return tostring(w) .. " x " .. tostring(r[h_prop])
end

-- 输出色彩简写（示例：bt.2020 / pq）
local function output_color_text(r)
    if not r then return nil end
    local parts = {}
    if r["primaries"] and r["primaries"] ~= "" then parts[#parts + 1] = tostring(r["primaries"]) end
    if r["gamma"] and r["gamma"] ~= "" then parts[#parts + 1] = tostring(r["gamma"]) end
    if #parts == 0 and r["colormatrix"] and r["colormatrix"] ~= "" then
        parts[#parts + 1] = tostring(r["colormatrix"])
    end
    return #parts > 0 and table.concat(parts, " / ") or nil
end

-- 视频源色彩简写（示例：bt.709）
local function video_color_text(r)
    if not r then return nil end
    local v = r["primaries"] or r["colormatrix"] or r["gamma"]
    if v and v ~= "" then return tostring(v) end
    return nil
end

local function prim_text(rr)
    if not rr then return nil end
    if rr["prim-red-x"] or rr["prim-red-y"] or rr["prim-green-x"] or rr["prim-green-y"] or
       rr["prim-blue-x"] or rr["prim-blue-y"] or rr["prim-white-x"] or rr["prim-white-y"] then
        local prim = format("[%.3f %.3f, %.3f %.3f, %.3f %.3f, %.3f %.3f]",
            rr["prim-red-x"] or 0, rr["prim-red-y"] or 0,
            rr["prim-green-x"] or 0, rr["prim-green-y"] or 0,
            rr["prim-blue-x"] or 0, rr["prim-blue-y"] or 0,
            rr["prim-white-x"] or 0, rr["prim-white-y"] or 0)
        if rr["primaries"] then prim = prim .. " in " .. rr["primaries"] end
        return prim
    elseif rr["primaries"] then
        return tostring(rr["primaries"])
    end
    return nil
end

local function crop_noop(w, h, r)
    return (r["crop-x"] or 0) == 0 and (r["crop-y"] or 0) == 0 and
           r["crop-w"] == w and r["crop-h"] == h
end

local function crop_equal(r, ro)
    return (r["crop-x"] or 0) == (ro["crop-x"] or 0) and
           (r["crop-y"] or 0) == (ro["crop-y"] or 0) and
           r["crop-w"] == ro["crop-w"] and r["crop-h"] == ro["crop-h"]
end

local function resolution_text(r, w_prop, h_prop, video_res)
    if not r then return nil end
    w_prop = w_prop or "w"
    h_prop = h_prop or "h"
    local w = r[w_prop]
    if w == nil then return nil end
    local parts = { tostring(w) .. " x " .. tostring(r[h_prop]) }
    if r["aspect"] ~= nil and not video_res then
        local a = format("%.2f:1", r["aspect"])
        if r["aspect-name"] then a = a .. " (" .. r["aspect-name"] .. ")" end
        parts[#parts + 1] = a
    end
    if r["sar"] ~= nil and video_res then
        local a = format("%.2f:1", r["sar"])
        if r["sar-name"] then a = a .. " (" .. r["sar-name"] .. ")" end
        parts[#parts + 1] = a
    end
    if r["s"] then parts[#parts + 1] = format("(%.2fx)", r["s"]) end
    if r["crop-w"] and (not video_res or not crop_noop(r[w_prop], r[h_prop], r)) then
        parts[#parts + 1] = format("[x: %d, y: %d, w: %d, h: %d]",
            r["crop-x"] or 0, r["crop-y"] or 0, r["crop-w"], r["crop-h"] or 0)
    end
    return table.concat(parts, "  ")
end

local function add_img_params_rows(R, r, ro, color, split)
    if not r then return end
    local res = resolution_text(r, "w", "h", true)
    if res then add_row(R, "分辨率", res, color) end
    if ro and (r["w"] ~= ro["dw"] or r["h"] ~= ro["dh"]) then
        local r2 = {}
        for k, v in pairs(ro) do r2[k] = v end
        if ro["crop-w"] and (crop_noop(r["w"], r["h"], ro) or crop_equal(r, ro)) then
            r2["crop-w"] = nil
        end
        local outres = resolution_text(r2, "dw", "dh", false)
        if outres then add_row(R, "输出分辨率", outres, color) end
    end

    local rr = ro or r
    if split then
        -- 详细页：一项一行，色彩矩阵 / 原色 / 采样位置 / 输出电平均单独成行
        local fmt = rr["hw-pixelformat"] or rr["pixelformat"]
        if fmt and fmt ~= "" then add_row(R, "像素格式", tostring(fmt), color) end
        if rr["colorlevels"] then add_row(R, "输出电平", tostring(rr["colorlevels"]), color) end
        if rr["chroma-location"] and rr["chroma-location"] ~= "unknown" then
            add_row(R, "采样位置", tostring(rr["chroma-location"]), color)
        end
        if rr["colormatrix"] then add_row(R, "色彩矩阵", tostring(rr["colormatrix"]), color) end
        local prim = prim_text(rr)
        if prim then add_row(R, "原色", prim, color) end
        if rr["gamma"] then add_row(R, "传输", tostring(rr["gamma"]), color) end
        return
    end

    local fmt = rr["hw-pixelformat"] or rr["pixelformat"]
    local fmt_parts = {}
    if fmt and fmt ~= "" then fmt_parts[#fmt_parts + 1] = tostring(fmt) end
    if rr["colorlevels"] then fmt_parts[#fmt_parts + 1] = "电平 " .. rr["colorlevels"] end
    if rr["chroma-location"] and rr["chroma-location"] ~= "unknown" then
        fmt_parts[#fmt_parts + 1] = "色度位置 " .. rr["chroma-location"]
    end
    if #fmt_parts > 0 then add_row(R, "格式", table.concat(fmt_parts, "  "), color) end

    local color_parts = {}
    if rr["colormatrix"] then color_parts[#color_parts + 1] = "矩阵 " .. rr["colormatrix"] end
    local prim = prim_text(rr)
    if prim then color_parts[#color_parts + 1] = "原色 " .. prim end
    if rr["gamma"] then color_parts[#color_parts + 1] = "传输 " .. rr["gamma"] end
    if #color_parts > 0 then add_row(R, "色彩", table.concat(color_parts, "  "), color) end
end

local function pq_eotf(x)
    if not x then return x end
    local PQ_M1 = 2610.0 / 4096 * 1.0 / 4
    local PQ_M2 = 2523.0 / 4096 * 128
    local PQ_C1 = 3424.0 / 4096
    local PQ_C2 = 2413.0 / 4096 * 32
    local PQ_C3 = 2392.0 / 4096 * 32
    x = x ^ (1.0 / PQ_M2)
    x = max(x - PQ_C1, 0.0) / (PQ_C2 - PQ_C3 * x)
    x = x ^ (1.0 / PQ_M1)
    x = x * 10000.0
    return x
end

local function add_hdr_rows(R, hdr, video_out, color)
    if not hdr then return end
    local function has(val, target)
        return val and math.abs(val - target) > 1e-4
    end
    local has_dml = has(hdr["min-luma"], 0.203) or has(hdr["max-luma"], 203)
    local has_cll = hdr["max-cll"] and hdr["max-cll"] > 0
    local has_fall = hdr["max-fall"] and hdr["max-fall"] > 0
    if has_dml or has_cll or has_fall then
        if has_dml then
            local minl = hdr["min-luma"]
            if minl and minl <= 1e-6 then minl = 0 end
            add_row(R, video_out and "显示亮度" or "HDR10 母版亮度",
                format("%.2g / %.0f", minl or 0, hdr["max-luma"] or 0) .. " cd/m²", color)
        end
        if has_cll then
            add_row(R, "最大亮度", format("%.0f", hdr["max-cll"]) .. " cd/m²", color)
        end
        if has_fall then
            add_row(R, "MaxFALL", tostring(hdr["max-fall"]) .. " cd/m²", color)
        end
    end
    if hdr["scene-max-r"] or hdr["scene-max-g"] or hdr["scene-max-b"] or hdr["scene-avg"] then
        add_row(R, "HDR10+ 最大", format("MaxRGB %.1f / %.1f / %.1f cd/m²",
            hdr["scene-max-r"] or 0, hdr["scene-max-g"] or 0, hdr["scene-max-b"] or 0), color)
        add_row(R, "HDR10+ 平均", format("%.1f cd/m²", hdr["scene-avg"] or 0), color)
    end
    if hdr["max-pq-y"] and hdr["avg-pq-y"] then
        add_row(R, "PQ(Y) 最大", format("%.2f cd/m² (%.2f%% PQ)",
            pq_eotf(hdr["max-pq-y"]), hdr["max-pq-y"] * 100), color)
        add_row(R, "PQ(Y) 平均", format("%.2f cd/m² (%.2f%% PQ)",
            pq_eotf(hdr["avg-pq-y"]), hdr["avg-pq-y"] * 100), color)
    end
end

local function add_filters_rows(R, prop, label, color)
    local length = 0
    local filters = {}
    for _, f in ipairs(mp.get_property_native(prop, {}) or {}) do
        local n = tostring(f.name or "")
        if f.enabled ~= nil and not f.enabled then
            n = n .. " (已禁用)"
        end
        if f.label ~= nil then
            n = "@" .. f.label .. ": " .. n
        end
        local params = {}
        if f.params then
            for _, key in ipairs(sorted_keys(f.params)) do
                params[#params + 1] = key .. "=" .. shorten_paths(tostring(f.params[key]))
            end
        end
        local p = #params > 0 and (" [" .. table.concat(params, " ") .. "]") or ""
        length = length + n:len() + p:len()
        filters[#filters + 1] = n .. p
    end
    if #filters > 0 then
        local sep = length < o.filter_params_max_length and ", " or "\n"
        add_row(R, label, table.concat(filters, sep), color)
    end
end

local function add_file_rows(R, color, print_cache, print_tags)
    local fn = mp.get_property_osd("filename")
    if fn and fn ~= "" then
        add_row(R, "文件", shorten_paths(fn), color)
    end
    local title = mp.get_property_osd("media-title")
    if title and title ~= "" and title ~= fn then
        add_row(R, "标题", shorten_paths(title), color)
    end

    if print_tags then
        local tags = mp.get_property_native("display-tags") or {}
        local tags_displayed = 0
        for _, tag in ipairs(tags) do
            local value = mp.get_property("metadata/by-key/" .. tag)
            if tag ~= "Title" and tags_displayed < o.file_tag_max_count
               and value and value:len() < o.file_tag_max_length then
                add_row(R, string.gsub(tag, "_", " ") .. ":", shorten_paths(value), color)
                tags_displayed = tags_displayed + 1
            end
        end
    end

    local editions = mp.get_property_number("editions")
    local edition = mp.get_property_number("current-edition")
    if edition and editions and editions > 1 then
        local t = mp.get_property_osd("edition-list/" .. tostring(edition) .. "/title")
        local cnt = mp.get_property_osd("edition-list/count")
        add_row(R, "版本", (t or "") .. (cnt and (" (" .. (edition + 1) .. "/" .. cnt .. ")") or ""), color)
    end

    local ch_index = mp.get_property_number("chapter")
    if ch_index and ch_index >= 0 then
        local t = mp.get_property_osd("chapter-list/" .. tostring(ch_index) .. "/title")
        local cnt = mp.get_property_osd("chapter-list/count")
        add_row(R, "章节", (t or "") .. (cnt and (" (" .. (ch_index + 1) .. " / " .. cnt .. ")") or ""), color)
    end

    add_prop_row(R, "大小", "file-size", color)
    add_prop_row(R, "格式/协议", "file-format", color)

    if not print_cache then return end
    local demuxer_cache = mp.get_property_native("demuxer-cache-state", {})
    if demuxer_cache and demuxer_cache["fw-bytes"] then
        demuxer_cache = demuxer_cache["fw-bytes"]
    else
        demuxer_cache = 0
    end
    local demuxer_secs = mp.get_property_number("demuxer-cache-duration", 0) or 0
    if demuxer_cache + demuxer_secs > 0 then
        add_row(R, "缓存总量", utils.format_bytes_humanized(demuxer_cache) ..
            format(" (%.1f s)", demuxer_secs), color)
    end
end

local function add_display_sync_rows(R)
    if not mp.get_property_bool("display-sync-active", false) then return end
    local vspeed = mp.get_property_osd("video-speed-correction")
    local aspeed = mp.get_property_osd("audio-speed-correction")
    if vspeed and vspeed ~= "" then
        add_row(R, "同步校正", vspeed .. " / " .. ((aspeed and aspeed ~= "") and aspeed or "-"), "normal")
    elseif aspeed and aspeed ~= "" then
        add_row(R, "同步校正", "- / " .. aspeed, "normal")
    end
    local mistimed = mp.get_property_osd("mistimed-frame-count")
    if mistimed and mistimed ~= "" then
        local warn = (tonumber(mistimed) or 0) > 0
        add_row(R, "失步帧", mistimed, "normal", {value_color = warn and "warn" or nil})
    end
    local delayed = mp.get_property_osd("vo-delayed-frame-count")
    if delayed and delayed ~= "" then
        local warn = (tonumber(delayed) or 0) > 0
        add_row(R, "延迟帧", delayed, "normal", {value_color = warn and "warn" or nil})
    end
    local ratio = mp.get_property_osd("vsync-ratio")
    local jitter = mp.get_property_osd("vsync-jitter")
    local plotting = display_timer and not display_timer.oneshot and o.use_ass
    if plotting and (o.plot_vsync_ratio or o.plot_vsync_jitter) then
        if o.plot_vsync_ratio and ratio and ratio ~= "" and vsratio_buf then
            add_row(R, "垂直同步比", ratio, "normal",
                {plot = {values = vsratio_buf, pos = vsratio_buf.pos, len = vsratio_buf.len,
                         count = vsratio_buf.len, vmax = vsratio_buf.max, x_tics = 1}})
        end
        if o.plot_vsync_jitter and jitter and jitter ~= "" and vsjitter_buf then
            add_row(R, "垂直同步抖动", jitter, "normal",
                {plot = {values = vsjitter_buf, pos = vsjitter_buf.pos, len = vsjitter_buf.len,
                         count = vsjitter_buf.len, vmax = vsjitter_buf.max, x_tics = 1}})
        end
    else
        if ratio and ratio ~= "" then add_row(R, "垂直同步比", ratio, "normal") end
        if jitter and jitter ~= "" then add_row(R, "垂直同步抖动", jitter, "normal") end
    end
end

local FRAME_NAMES = { fresh = "新帧", redraw = "重绘" }

local function add_perfdata_rows(R, dedicated, split)
    local vo_p = mp.get_property_native("vo-passes")
    if not vo_p then return end
    local last_s, avg_s, peak_s = {}, {}, {}
    for frame, data in pairs(vo_p) do
        last_s[frame], avg_s[frame], peak_s[frame] = 0, 0, 0
        for _, pass in ipairs(data) do
            last_s[frame] = last_s[frame] + pass["last"]
            avg_s[frame] = avg_s[frame] + pass["avg"]
            peak_s[frame] = peak_s[frame] + pass["peak"]
        end
    end
    local function pp(i) return format("%5d", (i or 0) / 1000) end
    local function pct(n, m)
        local ratio = m > 0 and ((tonumber(n) or 0) / m) or 0
        return format("%3d%%", ratio * 100)
    end

    if not dedicated then
        if split then
            for _, frame in ipairs(sorted_keys(vo_p)) do
                local name = FRAME_NAMES[frame] or (frame:gsub("^%l", string.upper))
                add_row(R, "帧耗时（" .. name .. "）",
                    format("%s / %s / %s μs（最后/平均/峰值）",
                        pp(last_s[frame]), pp(avg_s[frame]), pp(peak_s[frame])), "video")
            end
            return
        end
        add_row(R, "帧耗时", "(最后/平均/峰值 μs)", "video")
        for _, frame in ipairs(sorted_keys(vo_p)) do
            local name = FRAME_NAMES[frame] or (frame:gsub("^%l", string.upper))
            add_row(R, "", format("%s / %s / %s   %s",
                pp(last_s[frame]), pp(avg_s[frame]), pp(peak_s[frame]), name), "video")
        end
        return
    end

    for _, frame in ipairs(sorted_keys(vo_p)) do
        local data = vo_p[frame]
        add_group(R, FRAME_NAMES[frame] or (frame:gsub("^%l", string.upper)), "video")
        for _, pass in ipairs(data) do
            local value = format("%s / %s / %s  %s  %s",
                pp(pass["last"]), pp(pass["avg"]), pp(pass["peak"]),
                pct(pass["last"], last_s[frame]), pass["desc"] or "")
            local plot = nil
            if o.plot_perfdata and o.use_ass and pass["samples"] then
                local count = pass["count"] or 0
                plot = {values = pass["samples"], pos = count, len = count, count = count,
                        vmax = pass["peak"], x_tics = 0.25}
            end
            add_row(R, "", value, "video", {plot = plot})
        end
        add_row(R, "合计", format("%s / %s / %s",
            pp(last_s[frame]), pp(avg_s[frame]), pp(peak_s[frame])), "video")
    end
end

local function get_video_target_params()
    local scale = nil
    if not mp.get_property_native("fullscreen") then
        scale = get_property_cached("current-window-scale")
    end
    local od = mp.get_property_native("osd-dimensions") or {}
    local rt = mp.get_property_native("video-target-params")
    local r = {}
    for k, val in pairs(rt or {}) do r[k] = val end
    r["s"] = scale
    r["crop-x"] = od["ml"]
    r["crop-y"] = od["mt"]
    r["crop-w"] = (od["w"] or 0) - (od["ml"] or 0) - (od["mr"] or 0)
    r["crop-h"] = (od["h"] or 0) - (od["mt"] or 0) - (od["mb"] or 0)
    if not rt then
        r["w"] = r["crop-w"]
        r["h"] = r["crop-h"]
    end
    return r, rt, od
end

local function add_video_out_rows(R, detail)
    local vo = mp.get_property_native("current-vo")
    if not vo then return end
    add_group(R, "显示", "header")
    local names = get_property_cached("display-names")
    local v = tostring(vo)
    if names and names ~= "" then v = v .. " @ " .. names end
    add_row(R, "输出", v, "normal")

    local ctx = mp.get_property_native("current-gpu-context")
    if ctx and ctx ~= "" then add_row(R, "上下文", tostring(ctx), "normal") end
    add_prop_row(R, "音画同步", "avsync", "normal")
    add_fps_rows(R, "刷新率", "display-fps", "estimated-display-fps", "normal")

    local dec = mp.get_property_osd("decoder-frame-drop-count")
    local out = mp.get_property_osd("frame-drop-count")
    if detail then
        if dec and dec ~= "" then
            add_row(R, "解码丢帧", dec, "normal",
                {value_color = ((tonumber(dec) or 0) > 0) and "warn" or nil})
        end
        if out and out ~= "" then
            add_row(R, "输出丢帧", out, "normal",
                {value_color = ((tonumber(out) or 0) > 0) and "warn" or nil})
        end
    elseif (dec and dec ~= "") or (out and out ~= "") then
        local parts = {}
        if dec and dec ~= "" then parts[#parts + 1] = dec .. " (解码)" end
        if out and out ~= "" then parts[#parts + 1] = out .. " (输出)" end
        local warn = (tonumber(dec) or 0) > 0 or (tonumber(out) or 0) > 0
        add_row(R, "丢帧", table.concat(parts, "  "), "normal",
            {value_color = warn and "warn" or nil})
    end

    add_display_sync_rows(R)
    add_perfdata_rows(R, false, detail)

    if mp.get_property_native("deinterlace-active") then
        add_prop_row(R, "去隔行", "deinterlace", "normal")
    end

    local r, rt = get_video_target_params()
    if not rt then
        local res = resolution_text(r, "w", "h", true)
        if res then add_row(R, "分辨率", res, "normal") end
        return
    end
    add_img_params_rows(R, r, nil, "normal", detail)
    add_hdr_rows(R, r, true, "normal")
end

local function add_video_rows(R, detail)
    local r = mp.get_property_native("video-params")
    local ro = mp.get_property_native("video-out-params")
    if not r then r = ro end
    if not r then return end
    add_group(R, "视频", "header")
    local track = mp.get_property_native("current-tracks/video")
    local codec = codec_text(track)
    local hw = get_property_cached("hwdec-current")
    if hw and hw ~= "" and hw == "no" then hw = nil end
    if detail then
        if codec then add_row(R, "编码", codec, "video") end
        if hw then add_row(R, "硬解", hw, "video") end
    elseif track and track["codec-desc"] then
        local parts = {codec}
        if hw then parts[#parts + 1] = "硬解 " .. hw end
        add_row(R, "编码", table.concat(parts, "  "), "video")
    end

    if o.show_frame_info then
        local fn = mp.get_property_osd("estimated-frame-number")
        local fc = mp.get_property_osd("estimated-frame-count")
        if fn and fn ~= "" then
            add_row(R, "帧号", fn .. ((fc and fc ~= "") and (" / " .. fc) or ""), "video")
        end
        local fi = mp.get_property_native("video-frame-info")
        if fi and fi["picture-type"] then
            add_row(R, "图像类型", fi["picture-type"] .. (fi["interlaced"] and " 隔行" or ""), "video")
        end
        if fi then
            local timecodes = {
                ["gop-timecode"] = "GOP 时间码",
                ["smpte-timecode"] = "SMPTE 时间码",
                ["estimated-smpte-timecode"] = "估算 SMPTE 时间码",
            }
            for prop, name in pairs(timecodes) do
                if fi[prop] then
                    add_row(R, name, fi[prop], "video")
                    break
                end
            end
        end
    end

    if mp.get_property_native("current-tracks/video/image") == false then
        add_fps_rows(R, "帧率", "container-fps", "estimated-vf-fps", "video")
    end
    add_img_params_rows(R, r, ro, "video", detail)
    add_hdr_rows(R, ro, false, "video")
    add_prop_row(R, "码率", "video-bitrate", "video")
    add_filters_rows(R, "vf", "滤镜", "video")
end

local function add_audio_rows(R, detail)
    local r = mp.get_property_native("audio-params")
    local ro = mp.get_property_native("audio-out-params") or r
    r = r or ro
    if not r then return end
    add_group(R, "音频", "header")

    local track = mp.get_property_native("current-tracks/audio")
    local codec = codec_text(track)
    if codec then add_row(R, "编码", codec, "audio") end
    add_prop_row(R, "音频输出", "current-ao", "audio")

    local dev = mp.get_property_osd("audio-device")
    local vol = mp.get_property_osd("ao-volume")
    local muted = mp.get_property_native("ao-mute") and " (静音)" or ""
    if detail then
        if dev and dev ~= "" then add_row(R, "设备", dev, "audio") end
        if vol and vol ~= "" then add_row(R, "音量", vol .. "%" .. muted, "audio") end
    else
        local dev_parts = {}
        if dev and dev ~= "" then dev_parts[#dev_parts + 1] = dev end
        if vol and vol ~= "" then dev_parts[#dev_parts + 1] = "音量 " .. vol .. "%" .. muted end
        if #dev_parts > 0 then add_row(R, "设备", table.concat(dev_parts, "  "), "audio") end
    end

    if math.abs(mp.get_property_native("audio-delay") or 0) > 1e-6 then
        add_prop_row(R, "音画延迟", "audio-delay", "audio")
    end

    local channels = merge_audio(r, ro, "channel-count")
    local fmt = merge_audio(r, ro, "format")
    if detail then
        if channels ~= nil then add_row(R, "声道", tostring(channels), "audio") end
        if fmt ~= nil then add_row(R, "格式", tostring(fmt), "audio") end
    elseif channels ~= nil or fmt ~= nil then
        local parts = {}
        if channels ~= nil then parts[#parts + 1] = tostring(channels) end
        if fmt ~= nil then
            if channels ~= nil then parts[#parts + 1] = "格式 " .. tostring(fmt)
            else parts[#parts + 1] = tostring(fmt) end
        end
        add_row(R, channels ~= nil and "声道" or "格式", table.concat(parts, "  "), "audio")
    end
    local sr = merge_audio(r, ro, "samplerate")
    if sr ~= nil then add_row(R, "采样率", tostring(sr) .. " Hz", "audio") end
    add_prop_row(R, "码率", "audio-bitrate", "audio")
    add_filters_rows(R, "af", "滤镜", "audio")
end

-- ── 页面构建 ────────────────────────────────────────────────────────────────

local function eval_ass_formatting()
    o.use_ass = o.ass_formatting and has_vo_window()
    if o.use_ass then
        o.nl = o.ass_nl
        o.indent = o.ass_indent
        o.prefix_sep = o.ass_prefix_sep
        o.b1 = o.ass_b1
        o.b0 = o.ass_b0
        o.it1 = o.ass_it1
        o.it0 = o.ass_it0
    else
        o.nl = o.no_ass_nl
        o.indent = o.no_ass_indent
        o.prefix_sep = o.no_ass_prefix_sep
        o.b1 = o.no_ass_b1
        o.b0 = o.no_ass_b0
        o.it1 = o.no_ass_it1
        o.it0 = o.no_ass_it0
    end
end

local function max_content_rows(header_count)
    local m = get_metrics(1)
    local avail = m.H - 2 * m.margin - 2 * m.pad_y - header_count * m.line_h - m.line_h
    local n = math.floor(avail / (m.line_h * 1.1))
    return max(1, n)
end

-- Composes the output with header and scrollable content
local function finalize_page(header, content, apply_scroll)
    local from, to = 1, #content
    if apply_scroll then
        local max_rows = max_content_rows(#header)
        local max_offset = max(#content, 1)
        from = max(1, min(pages[curr_page].offset or 1, max_offset))
        to = min(#content, from + max_rows - 1)
        pages[curr_page].offset = from
    end
    local visible = {}
    for i = from, to do visible[#visible + 1] = content[i] end
    return {header = header or {}, rows = visible}
end

local DETAIL_PAGE = "__detail"

local function add_summary_items(g, items)
    local out = {}
    for _, it in ipairs(items or {}) do
        if it and it.value ~= nil and tostring(it.value) ~= "" then
            out[#out + 1] = it
        end
    end
    if #out > 0 then
        g.lines[#g.lines + 1] = {items = out}
        return true
    end
    return false
end

local function perf_summary_text()
    local vo_p = mp.get_property_native("vo-passes")
    if not vo_p then return nil end
    local parts = {}
    for _, frame in ipairs(sorted_keys(vo_p)) do
        local last, avg, peak = 0, 0, 0
        for _, pass in ipairs(vo_p[frame]) do
            last = last + (pass["last"] or 0)
            avg = avg + (pass["avg"] or 0)
            peak = peak + (pass["peak"] or 0)
        end
        local name = FRAME_NAMES[frame] or (frame:gsub("^%l", string.upper))
        parts[#parts + 1] = format("%s %d / %d / %d μs", name, last / 1000, avg / 1000, peak / 1000)
    end
    return #parts > 0 and table.concat(parts, " · ") or nil
end

-- 方案一：默认页摘要（约 9 行；空组/空项直接省略；完整信息在详细页）
local function build_summary_groups()
    local groups = {}

    -- 文件：长文件名单独一行（右侧内容列，窄窗换行不省略）；其后 大小 · 缓存 · 容器格式
    local fg = {name = "文件", name_color = "header", value_color = "normal", lines = {}}
    local fn = mp.get_property_osd("filename")
    if fn and fn ~= "" then
        fg.lines[#fg.lines + 1] = {text = shorten_paths(fn), color = "normal"}
    end
    local fitems = {}
    local fsize = mp.get_property_osd("file-size")
    if fsize and fsize ~= "" then
        fitems[#fitems + 1] = {label = "大小", value = fsize, value_color = "normal"}
    end
    local dc = mp.get_property_native("demuxer-cache-state", {})
    local fw = 0
    if dc and dc["fw-bytes"] then fw = dc["fw-bytes"] end
    local secs = mp.get_property_number("demuxer-cache-duration", 0) or 0
    if fw + secs > 0 then
        fitems[#fitems + 1] = {
            label = "缓存",
            value = utils.format_bytes_humanized(fw) .. format(" (%.1f s)", secs),
            value_color = "normal",
        }
    end
    local filefmt = mp.get_property_osd("file-format")
    if filefmt and filefmt ~= "" then
        fitems[#fitems + 1] = {value = filefmt, value_color = "normal"}
    end
    add_summary_items(fg, fitems)
    if #fg.lines > 0 then groups[#groups + 1] = fg end

    -- 显示：输出/上下文、分辨率/刷新率/输出色彩、丢帧/最大亮度、帧耗时（单独一行）
    local vo = mp.get_property_native("current-vo")
    if vo then
        local dg = {name = "显示", name_color = "header", value_color = "normal", lines = {}}
        local v = tostring(vo)
        local names = get_property_cached("display-names")
        if names and names ~= "" then v = v .. " (" .. names .. ")" end
        local line1 = {{value = v, value_color = "normal"}}
        local ctx = mp.get_property_native("current-gpu-context")
        if ctx and ctx ~= "" then
            line1[#line1 + 1] = {value = tostring(ctx), value_color = "normal"}
        end
        add_summary_items(dg, line1)

        local r, rt, od = get_video_target_params()
        local line2 = {}
        local res = compact_res_text(r, "w", "h")
        if res then line2[#line2 + 1] = {value = res, value_color = "normal"} end
        local fps = fps_text("display-fps", "estimated-display-fps", " Hz")
        if fps then line2[#line2 + 1] = {label = "刷新率", value = fps, value_color = "normal"} end
        local col = output_color_text(r)
        if col then line2[#line2 + 1] = {value = col, value_color = "normal"} end
        add_summary_items(dg, line2)

        local line3 = {}
        local dec = mp.get_property_osd("decoder-frame-drop-count")
        local out = mp.get_property_osd("frame-drop-count")
        if (dec and dec ~= "") or (out and out ~= "") then
            local parts = {}
            if dec and dec ~= "" then parts[#parts + 1] = dec .. " (解码)" end
            if out and out ~= "" then parts[#parts + 1] = out .. " (输出)" end
            local warn = (tonumber(dec) or 0) > 0 or (tonumber(out) or 0) > 0
            line3[#line3 + 1] = {
                label = "丢帧",
                value = table.concat(parts, " · "),
                value_color = warn and "warn" or "normal",
            }
        end
        local ro = mp.get_property_native("video-out-params")
        local cll = (r and r["max-cll"]) or (ro and ro["max-cll"])
        if cll and cll > 0 then
            line3[#line3 + 1] = {
                label = "最大亮度",
                value = format("%.0f", cll) .. " cd/m²",
                value_color = "normal",
            }
        end
        add_summary_items(dg, line3)

        local perf = perf_summary_text()
        if perf then
            add_summary_items(dg, {{label = "帧耗时", value = perf, value_color = "video"}})
        end
        if #dg.lines > 0 then groups[#groups + 1] = dg end
    end

    -- 视频：编码/硬解、分辨率/帧率/码率/色彩
    local vr = mp.get_property_native("video-params")
    local vro = mp.get_property_native("video-out-params")
    if not vr then vr = vro end
    if vr then
        local vg = {name = "视频", name_color = "header", value_color = "video", lines = {}}
        local track = mp.get_property_native("current-tracks/video")
        local codec = codec_text(track)
        local hw = get_property_cached("hwdec-current")
        if hw and (hw == "" or hw == "no") then hw = nil end
        local line1 = {}
        if codec then line1[#line1 + 1] = {value = codec, value_color = "video"} end
        if hw then line1[#line1 + 1] = {label = "硬解", value = hw, value_color = "video"} end
        add_summary_items(vg, line1)

        local line2 = {}
        local res = compact_res_text(vr, "w", "h")
        if res then line2[#line2 + 1] = {value = res, value_color = "video"} end
        if mp.get_property_native("current-tracks/video/image") == false then
            local fps = fps_text("container-fps", "estimated-vf-fps", " fps")
            if fps then line2[#line2 + 1] = {value = fps, value_color = "video"} end
        end
        local br = mp.get_property_osd("video-bitrate")
        if br and br ~= "" then line2[#line2 + 1] = {label = "码率", value = br, value_color = "video"} end
        local col = video_color_text(vr)
        if col then line2[#line2 + 1] = {value = col, value_color = "video"} end
        add_summary_items(vg, line2)
        if #vg.lines > 0 then groups[#groups + 1] = vg end
    end

    -- 音频：编码；声道/采样率/码率/音量
    local ar = mp.get_property_native("audio-params")
    local aro = mp.get_property_native("audio-out-params") or ar
    ar = ar or aro
    if ar then
        local ag = {name = "音频", name_color = "header", value_color = "audio", lines = {}}
        local track = mp.get_property_native("current-tracks/audio")
        local codec = codec_text(track)
        if codec then
            add_summary_items(ag, {{value = codec, value_color = "audio"}})
        end
        local line = {}
        local channels = merge_audio(ar, aro, "channel-count")
        if channels ~= nil then
            line[#line + 1] = {value = tostring(channels) .. " 声道", value_color = "audio"}
        end
        local sr = merge_audio(ar, aro, "samplerate")
        if sr ~= nil then
            line[#line + 1] = {value = tostring(sr) .. " Hz", value_color = "audio"}
        end
        local br = mp.get_property_osd("audio-bitrate")
        if br and br ~= "" then line[#line + 1] = {label = "码率", value = br, value_color = "audio"} end
        local vol = mp.get_property_osd("ao-volume")
        if vol and vol ~= "" then
            local muted = mp.get_property_native("ao-mute") and " (静音)" or ""
            line[#line + 1] = {label = "音量", value = vol .. "%" .. muted, value_color = "audio"}
        end
        add_summary_items(ag, line)
        if #ag.lines > 0 then groups[#groups + 1] = ag end
    end

    return groups
end

local function default_stats()
    eval_ass_formatting()
    return {header = {}, rows = {}, summary = build_summary_groups()}
end

local function detail_stats()
    local R = {}
    eval_ass_formatting()
    local hdr = {header_row("详细信息", scroll_hint())}
    add_file_rows(R, "normal", true, false)
    add_video_out_rows(R, true)
    add_video_rows(R, true)
    add_audio_rows(R, true)
    return finalize_page(hdr, R, true)
end

local function vo_stats()
    local R = {}
    eval_ass_formatting()
    local hdr = {header_row("扩展帧耗时", "(最后/平均/峰值 μs)  " .. scroll_hint())}
    add_perfdata_rows(R, true)
    return finalize_page(hdr, R, true)
end

-- command prefix tokens to strip - includes generic property commands
local cmd_prefixes = {
    osd_auto=1, no_osd=1, osd_bar=1, osd_msg=1, osd_msg_bar=1, raw=1, sync=1,
    async=1, expand_properties=1, repeatable=1, nonrepeatable=1, nonscalable=1,
    set=1, add=1, multiply=1, toggle=1, cycle=1, cycle_values=1, ["!reverse"]=1,
    change_list=1,
}
-- commands/writable-properties prefix sub-words (followed by -) to strip
local name_prefixes = {
    define=1, delete=1, enable=1, disable=1, dump=1, write=1, drop=1, revert=1,
    ab=1, hr=1, secondary=1, current=1,
}
-- 快捷键页的组标题（mpv 命令分类）中文名；未列出的脚本/命令保留原名
local SUBJECT_ZH = {
    audio = "音频", brightness = "亮度", chapter = "章节", contrast = "对比度",
    deband = "去色带", deinterlace = "去隔行", edition = "版本", frame = "帧",
    fullscreen = "全屏", gamma = "伽马", loadfile = "打开文件", loop = "循环",
    osd = "OSD", panscan = "画面平移缩放", playlist = "播放列表", quit = "退出",
    screenshot = "截图", seek = "跳转", speed = "速度", sub = "字幕",
    video = "视频", window = "窗口", ignore = "忽略", set = "设置",
    script_message = "脚本消息", script_message_to = "脚本消息",
    script_binding = "脚本绑定", define = "定义", delete = "删除",
}

-- extract a command "subject" from a command string
local function cmd_subject(cmd)
    cmd = cmd:gsub(";.*", ""):gsub("%-", "_")
    local TOKEN = '^%s*["\']?([%w_!]*)'
    local tok, sname, subw
    repeat tok, cmd = cmd:match(TOKEN .. '["\']?(.*)')
    until not cmd_prefixes[tok]
    sname = tok == "script_message_to" and cmd:match(TOKEN)
         or tok == "script_binding" and cmd:match(TOKEN .. "/")
    if sname and sname ~= "" then
        return "script: " .. sname
    end
    repeat subw, tok = tok:match("([^_]*)_?(.*)")
    until tok == "" or not name_prefixes[subw]
    return subw:len() > 1 and subw or "[unknown]"
end

local kbinfo_rows = nil
local function get_kbinfo_rows()
    local bindings = mp.get_property_native("input-bindings", {})
    local active = {}
    for _, bind in pairs(bindings) do
        if bind.priority >= 0 and (
               not active[bind.key] or
               (active[bind.key].is_weak and not bind.is_weak) or
               (bind.is_weak == active[bind.key].is_weak and
                bind.priority > active[bind.key].priority)
           ) and not bind.cmd:find("script-binding stats/__forced_", 1, true)
           and bind.section ~= "input_forced_console"
           and (
               searched_text == nil or
               (bind.key .. bind.cmd .. (bind.comment or "")):lower():find(searched_text, 1, true)
           )
        then
            active[bind.key] = bind
        end
    end

    local ordered = {}
    for _, bind in pairs(active) do
        bind.subject = cmd_subject(bind.cmd)
        if bind.subject ~= "ignore" then
            ordered[#ordered + 1] = bind
            _, _, bind.mods = bind.key:find("(.*)%+.")
            _, bind.mods_count = bind.key:gsub("%+.", "")
        end
    end

    table.sort(ordered, function(a, b)
        if a.subject ~= b.subject then
            return a.subject < b.subject
        elseif a.mods_count ~= b.mods_count then
            return a.mods_count < b.mods_count
        elseif a.mods ~= b.mods then
            return a.mods < b.mods
        elseif a.key:len() ~= b.key:len() then
            return a.key:len() < b.key:len()
        elseif a.key:lower() ~= b.key:lower() then
            return a.key:lower() < b.key:lower()
        else
            return a.key > b.key
        end
    end)

    local rows = {}
    local subject = nil
    for _, bind in ipairs(ordered) do
        if bind.subject ~= subject then
            subject = bind.subject
            add_group(rows, SUBJECT_ZH[subject] or subject, "header")
        end
        local cmd = bind.cmd
        if bind.comment then
            cmd = cmd .. "  # " .. bind.comment
        end
        add_row(rows, bind.key, cmd, "normal")
    end
    return rows
end

local function keybinding_info(after_scroll, bindlist)
    eval_ass_formatting()
    if not kbinfo_rows or not after_scroll then
        kbinfo_rows = get_kbinfo_rows()
    end
    local hint = bindlist and "" or scroll_hint(true)
    local hdr = {header_row("快捷键", hint)}
    return finalize_page(hdr, kbinfo_rows, not bindlist)
end

local function float2rational(x)
    local max_den = 100000
    local m00, m01, m10, m11 = 1, 0, 0, 1
    local a = math.floor(x)
    local frac = x - a
    while m10 * a + m11 <= max_den do
        local temp = m00 * a + m01
        m01 = m00
        m00 = temp
        temp = m10 * a + m11
        m11 = m10
        m10 = temp
        if frac == 0 then break end
        x = 1 / frac
        a = math.floor(x)
        frac = x - a
    end
    return m00, m10
end

local TRACK_TYPES = { video = "视频", audio = "音频", subtitle = "字幕", image = "图像" }

local function add_track_rows(R, t, i)
    if not t then return end
    local typ = t.image and "image" or t["type"]
    local color = typ == "video" and "video" or typ == "audio" and "audio" or "normal"
    add_group(R, TRACK_TYPES[typ] or tostring(typ), "header")
    if t["title"] and t["title"] ~= "" then add_row(R, "标题", t["title"], color) end
    if t["id"] ~= nil then add_row(R, "ID", tostring(t["id"]), color) end
    if t["src-id"] ~= nil then add_row(R, "解复用 ID", tostring(t["src-id"]), color) end
    if t["program-id"] ~= nil then add_row(R, "节目 ID", tostring(t["program-id"]), color) end
    if t["ff-index"] ~= nil then add_row(R, "FFmpeg 索引", tostring(t["ff-index"]), color) end
    if t["external-filename"] then
        add_row(R, "文件", shorten_paths(t["external-filename"]), color)
    end
    local flags = {"default", "forced", "dependent", "visual-impaired",
                   "hearing-impaired", "image", "albumart", "external"}
    local flag_names = {}
    for _, flag in ipairs(flags) do
        if t[flag] then flag_names[#flag_names + 1] = flag end
    end
    if #flag_names > 0 then add_row(R, "标记", table.concat(flag_names, ", "), color) end
    if t["codec-desc"] then
        local codec = tostring(t["codec-desc"])
        local extra = {}
        if t["codec-profile"] then extra[#extra + 1] = t["codec-profile"] end
        if t["codec"] ~= t["decoder"] and t["decoder"] then extra[#extra + 1] = t["decoder"] end
        if #extra > 0 then codec = codec .. " [" .. table.concat(extra, "] [") .. "]" end
        add_row(R, "格式", codec, color)
    end
    if t["lang"] then add_row(R, "语言", t["lang"], color) end
    if t["demux-channel-count"] then add_row(R, "声道", tostring(t["demux-channel-count"]), color) end
    if t["demux-channels"] then add_row(R, "声道布局", t["demux-channels"], color) end
    if t["demux-samplerate"] then add_row(R, "采样率", tostring(t["demux-samplerate"]) .. " Hz", color) end
    local function B(b) return b and format("%.2f", b / 1024) end
    local br = B(t["demux-bitrate"])
    if br then add_row(R, "码率", br .. " kbps", color) end
    local hls = B(t["hls-bitrate"])
    if hls then add_row(R, "HLS 码率", hls .. " kbps", color) end
    local rr = {
        w = t["demux-w"], h = t["demux-h"],
        ["crop-x"] = t["demux-crop-x"] or 0,
        ["crop-y"] = t["demux-crop-y"] or 0,
        ["crop-w"] = t["demux-crop-w"],
        ["crop-h"] = t["demux-crop-h"],
    }
    local res = resolution_text(rr, "w", "h", false)
    if res then add_row(R, "分辨率", res, color) end
    if not t["image"] and t["demux-fps"] then
        add_fps_rows(R, "帧率", "track-list/" .. i .. "/demux-fps", "", color)
    end
    if t["demux-rotation"] ~= nil then add_row(R, "旋转", tostring(t["demux-rotation"]), color) end
    if t["demux-par"] then
        local num, den = float2rational(t["demux-par"])
        add_row(R, "像素宽高比", format("%d:%d", num, den), color)
    end
    local track_rg = t["replaygain-track-peak"] ~= nil or t["replaygain-track-gain"] ~= nil
    local album_rg = t["replaygain-album-peak"] ~= nil or t["replaygain-album-gain"] ~= nil
    if track_rg then
        if t["replaygain-track-gain"] ~= nil then
            add_row(R, "轨道增益", tostring(t["replaygain-track-gain"]) .. " dB", color)
        end
        if t["replaygain-track-peak"] ~= nil then
            add_row(R, "轨道峰值", tostring(t["replaygain-track-peak"]) .. " dB", color)
        end
    end
    if album_rg then
        if t["replaygain-album-gain"] ~= nil then
            add_row(R, "专辑增益", tostring(t["replaygain-album-gain"]) .. " dB", color)
        end
        if t["replaygain-album-peak"] ~= nil then
            add_row(R, "专辑峰值", tostring(t["replaygain-album-peak"]) .. " dB", color)
        end
    end
    if t["dolby-vision-profile"] or t["dolby-vision-level"] then
        if t["dolby-vision-profile"] then
            add_row(R, "Dolby Vision 配置", tostring(t["dolby-vision-profile"]), color)
        end
        if t["dolby-vision-level"] then
            add_row(R, "Dolby Vision 级别", tostring(t["dolby-vision-level"]), color)
        end
    end
end

local function track_info()
    local R = {}
    eval_ass_formatting()
    local hdr = {header_row("轨道信息", scroll_hint())}
    add_file_rows(R, "normal", false, true)
    for i, track in ipairs(mp.get_property_native("track-list") or {}) do
        if track["selected"] then
            add_track_rows(R, track, i - 1)
        end
    end
    return finalize_page(hdr, R, true)
end

local function perf_stats()
    local R = {}
    eval_ass_formatting()
    local hdr = {header_row("内部性能", scroll_hint())}
    for i, data in ipairs(mp.get_property_native("perf-info") or {}) do
        local value = data.text or data.value
        if value ~= nil then
            local plot = nil
            if o.plot_perfdata and o.use_ass and data.value then
                local buf = perf_buffers[data.name]
                if not buf then
                    buf = {0, pos = 1, len = 50, max = 0}
                    perf_buffers[data.name] = buf
                end
                graph_add_value(buf, data.value)
                plot = {values = buf, pos = buf.pos, len = buf.len, count = buf.len,
                        vmax = buf.max, x_tics = 1}
            end
            add_row(R, format("[%d] %s", i, tostring(data.name)), shorten_paths(tostring(value)),
                "normal", {plot = plot})
        end
    end
    return finalize_page(hdr, R, true)
end

local function opt_time(t)
    if type(t) == type(1.1) then
        return mp.format_time(t)
    end
    return "?"
end

local function cache_stats()
    local R = {}
    eval_ass_formatting()
    add_group(R, "缓存信息", "header")
    local info = mp.get_property_native("demuxer-cache-state")
    if info == nil then
        add_row(R, "", "不可用。", "normal")
        return finalize_page({}, R, false)
    end

    local a = info["reader-pts"]
    local b = info["cache-end"]
    add_row(R, "数据包队列", opt_time(a) .. " - " .. opt_time(b), "normal")
    local r = (a ~= nil and b ~= nil) and (b - a) or nil
    local r_plot = nil
    if not display_timer.oneshot and o.use_ass and o.plot_cache and cache_ahead_buf then
        r_plot = {values = cache_ahead_buf, pos = cache_ahead_buf.pos, len = cache_ahead_buf.len,
                  count = cache_ahead_buf.len, vmax = cache_ahead_buf.max, x_tics = 1}
    end
    add_row(R, "预读", opt_time(r), "normal",
        {plot = r_plot, value_color = (r ~= nil and r < 1.0) and "warn" or nil})

    local state = "读取中"
    local warn = false
    local seek_ts = info["debug-seeking"]
    if seek_ts ~= nil then
        state = "寻址中 (" .. mp.format_time(seek_ts) .. ")"
    elseif info["eof"] == true then
        state = "结束"
    elseif info["underrun"] then
        state = "缓冲不足"
        warn = true
    elseif info["idle"] == true then
        state = "空闲"
    end
    add_row(R, "状态", state, "normal", {value_color = warn and "warn" or nil})

    local speed = info["raw-input-rate"] or 0
    local speed_plot = nil
    if not display_timer.oneshot and o.use_ass and o.plot_cache and cache_speed_buf then
        speed_plot = {values = cache_speed_buf, pos = cache_speed_buf.pos, len = cache_speed_buf.len,
                      count = cache_speed_buf.len, vmax = cache_speed_buf.max, x_tics = 1}
    end
    add_row(R, "速度", utils.format_bytes_humanized(speed) .. "/s", "normal",
        {plot = speed_plot, value_color = speed == 0 and "warn" or nil})
    add_row(R, "总内存", utils.format_bytes_humanized(info["total-bytes"] or 0), "normal")
    add_row(R, "前向内存", utils.format_bytes_humanized(info["fw-bytes"] or 0), "normal")
    local fc = info["file-cache-bytes"]
    fc = fc ~= nil and utils.format_bytes_humanized(fc) or "(未启用)"
    add_row(R, "磁盘缓存", fc, "normal")
    add_row(R, "媒体寻址", tostring(info["debug-low-level-seeks"] or 0), "normal")
    add_row(R, "流寻址", tostring(info["debug-byte-level-seeks"] or 0), "normal")

    add_group(R, "缓存范围", "header")
    add_row(R, "起始已缓存", info["bof-cached"] and "是" or "否", "normal")
    add_row(R, "末尾已缓存", info["eof-cached"] and "是" or "否", "normal")
    local ranges = info["seekable-ranges"] or {}
    for n, range in ipairs(ranges) do
        add_row(R, format("范围 %d", n),
            mp.format_time(range["start"]) .. " - " .. mp.format_time(range["end"]), "normal")
    end
    return finalize_page({}, R, false)
end

-- Record 1 sample of cache statistics.
local function record_cache_stats()
    local info = mp.get_property_native("demuxer-cache-state")
    if info == nil then return end
    local a = info["reader-pts"]
    local b = info["cache-end"]
    if a ~= nil and b ~= nil then
        graph_add_value(cache_ahead_buf, b - a)
    end
    graph_add_value(cache_speed_buf, info["raw-input-rate"] or 0)
end

cache_recorder_timer = mp.add_periodic_timer(0.25, record_cache_stats)
cache_recorder_timer:kill()

-- Current page and <page key>:<page function> mapping
curr_page = o.key_page_1
pages = {
    [o.key_page_1] = { idx = 1, f = default_stats, desc = "默认" },
    [o.key_page_2] = { idx = 2, f = vo_stats, desc = "扩展帧耗时", scroll = true },
    [o.key_page_3] = { idx = 3, f = cache_stats, desc = "缓存统计" },
    [o.key_page_4] = { idx = 4, f = keybinding_info, desc = "快捷键", scroll = true },
    [o.key_page_5] = { idx = 5, f = track_info, desc = "轨道信息", scroll = true },
    [o.key_page_0] = { idx = 0, f = perf_stats, desc = "内部性能", scroll = true },
    -- 详细页：Shift+i（stats/display-stats-toggle）打开；不占用数字页键，可滚动、一项一行
    [DETAIL_PAGE] = { f = detail_stats, desc = "详细信息", scroll = true, hidden = true },
}

-- Returns a function to record vsratio/jitter with the specified `skip` value
local function record_data(skip)
    init_buffers()
    skip = max(skip, 0)
    local i = skip
    return function()
        if i < skip then
            i = i + 1
            return
        else
            i = 0
        end
        if o.plot_vsync_jitter then
            local r = mp.get_property_number("vsync-jitter")
            if r then
                vsjitter_buf.pos = (vsjitter_buf.pos % vsjitter_buf.len) + 1
                vsjitter_buf[vsjitter_buf.pos] = r
                vsjitter_buf.max = max(vsjitter_buf.max, r)
            end
        end
        if o.plot_vsync_ratio then
            local r = mp.get_property_number("vsync-ratio")
            if r then
                vsratio_buf.pos = (vsratio_buf.pos % vsratio_buf.len) + 1
                vsratio_buf[vsratio_buf.pos] = r
                vsratio_buf.max = max(vsratio_buf.max, r)
            end
        end
    end
end

-- ── 输出 ────────────────────────────────────────────────────────────────────

local stats_osd = mp.create_osd_overlay("ass-events")
local last_submit_key = nil

local function submit_ass(ass_text, W, H)
    local key = W .. "x" .. H .. "|" .. ass_text
    if key == last_submit_key then return end
    last_submit_key = key
    stats_osd.res_x = W
    stats_osd.res_y = H
    stats_osd.z = 1000
    stats_osd.data = ass_text
    stats_osd:update()
end

local function clear_ass()
    if last_submit_key ~= nil then
        last_submit_key = nil
        stats_osd.data = ""
        stats_osd:update()
    end
end

local function page_to_plain(page)
    if page.summary then
        local out = {}
        for _, g in ipairs(page.summary) do
            out[#out + 1] = ""
            out[#out + 1] = g.name or ""
            for _, line in ipairs(g.lines or {}) do
                if line.text then
                    out[#out + 1] = "  " .. line.text
                elseif line.items then
                    local parts = {}
                    for _, it in ipairs(line.items) do
                        parts[#parts + 1] = it.label and (it.label .. " " .. tostring(it.value))
                            or tostring(it.value)
                    end
                    out[#out + 1] = "  " .. table.concat(parts, " · ")
                end
            end
        end
        return table.concat(out, "\n")
    end
    local out = {}
    local max_key = 0
    for _, r in ipairs(page.rows or {}) do
        if r.kind ~= "group" and r.label and #r.label > max_key then max_key = #r.label end
    end
    local function emit(r)
        if r.kind == "group" then
            out[#out + 1] = ""
            out[#out + 1] = r.label
        else
            local label = r.label or ""
            local value = r.value or ""
            if label ~= "" then
                out[#out + 1] = string.rep(" ", max_key - #label) .. label .. "   " .. value
            else
                out[#out + 1] = string.rep(" ", max_key + 3) .. value
            end
        end
    end
    for _, r in ipairs(page.header or {}) do emit(r) end
    for _, r in ipairs(page.rows or {}) do emit(r) end
    return table.concat(out, "\n")
end

-- Call the function for `page` and print it to OSD
local function print_page(page, after_scroll)
    local p = pages[page].f(after_scroll)
    if o.use_ass then
        if p.summary ~= nil then
            local layout = render_summary(p.summary, "shrink")
            if layout then
                submit_ass(layout.ass, layout.W, layout.H)
            else
                clear_ass()
            end
            return
        end
        local rows = {}
        local header_count = 0
        for _, r in ipairs(p.header or {}) do rows[#rows + 1] = r; header_count = header_count + 1 end
        for _, r in ipairs(p.rows or {}) do rows[#rows + 1] = r end
        if #rows == 0 then clear_ass(); return end
        local fit_mode = pages[page].scroll and "trim" or "shrink"
        local layout = render_layout(rows, header_count, fit_mode)
        if layout then submit_ass(layout.ass, layout.W, layout.H) end
    else
        mp.osd_message(page_to_plain(p),
            display_timer.oneshot and o.duration or o.redraw_delay + 1)
    end
end

update_scale = function()
    -- 新布局在每次 print_page 时按当前窗口重新取分档字号，这里只需触发一次重绘
    local scale
    if o.vidscale == "auto" then
        scale = mp.get_property_native("osd-scale-by-window")
    else
        scale = o.vidscale == "yes"
    end
    local osd_height = mp.get_property_native("osd-height")
    if osd_height and osd_height > 0 then
        local s = 288 / osd_height
        font_size = o.font_size * s
        border_size = o.border_size * s
        shadow_x_offset = o.shadow_x_offset * s
        shadow_y_offset = o.shadow_y_offset * s
        plot_bg_border_width = o.plot_bg_border_width * s
    end
    if display_timer and display_timer:is_enabled() then
        print_page(curr_page)
    end
end

local function clear_screen()
    if o.use_ass then
        clear_ass()
    elseif o.persistent_overlay then
        mp.set_osd_ass(0, 0, "")
    else
        mp.osd_message("", 0)
    end
end

local function scroll_delta(d)
    if display_timer.oneshot then display_timer:kill(); display_timer:resume() end
    pages[curr_page].offset = (pages[curr_page].offset or 1) + d
    print_page(curr_page, true)
end
local function scroll_up() scroll_delta(-o.scroll_lines) end
local function scroll_down() scroll_delta(o.scroll_lines) end

local function reset_scroll_offsets()
    for _, page in pairs(pages) do
        page.offset = nil
    end
end
local function bind_scroll()
    if not scroll_bound then
        mp.add_forced_key_binding(o.key_scroll_up, "__forced_" .. o.key_scroll_up,
                                  scroll_up, {repeatable=true})
        mp.add_forced_key_binding(o.key_scroll_down, "__forced_" .. o.key_scroll_down,
                                  scroll_down, {repeatable=true})
        scroll_bound = true
    end
end
local function unbind_scroll()
    if scroll_bound then
        mp.remove_key_binding("__forced_" .. o.key_scroll_up)
        mp.remove_key_binding("__forced_" .. o.key_scroll_down)
        scroll_bound = false
    end
end

local function filter_bindings()
    input.get({
        prompt = "筛选快捷键:",
        opened = function ()
            searched_text = ""
        end,
        edited = function (text)
            reset_scroll_offsets()
            searched_text = text:lower()
            print_page(curr_page)
            if display_timer.oneshot then
                display_timer:kill()
                display_timer:resume()
            end
        end,
        closed = function ()
            searched_text = nil
            if display_timer:is_enabled() then
                print_page(curr_page)
                if display_timer.oneshot then
                    display_timer:kill()
                    display_timer:resume()
                end
            end
        end,
        dont_bind_up_down = true,
    })
end

local function bind_search()
    mp.add_forced_key_binding(o.key_search, "__forced_" .. o.key_search, filter_bindings)
end

local function unbind_search()
    mp.remove_key_binding("__forced_" .. o.key_search)
end

local function bind_exit()
    if not display_timer.oneshot then
        mp.add_forced_key_binding(o.key_exit, "__forced_" .. o.key_exit, function ()
            process_key_binding(false)
        end)
    end
end

local function unbind_exit()
    mp.remove_key_binding("__forced_" .. o.key_exit)
end

local function update_scroll_bindings(k)
    if pages[k].scroll then
        bind_scroll()
    else
        unbind_scroll()
    end
    if k == o.key_page_4 then
        bind_search()
    else
        unbind_search()
    end
end

local function add_page_bindings()
    local function a(k)
        return function()
            reset_scroll_offsets()
            update_scroll_bindings(k)
            curr_page = k
            print_page(k)
            if display_timer.oneshot then display_timer:kill(); display_timer:resume() end
        end
    end
    for k, page in pairs(pages) do
        if not page.hidden then
            mp.add_forced_key_binding(k, "__forced_" .. k, a(k), {repeatable=true})
        end
    end
    update_scroll_bindings(curr_page)
    bind_exit()
end

local function remove_page_bindings()
    for k, page in pairs(pages) do
        if not page.hidden then
            mp.remove_key_binding("__forced_" .. k)
        end
    end
    unbind_scroll()
    unbind_search()
    unbind_exit()
end

process_key_binding = function(oneshot)
    reset_scroll_offsets()
    if display_timer:is_enabled() then
        if display_timer.oneshot and oneshot then
            display_timer:kill()
            print_page(curr_page)
            display_timer:resume()
        elseif not display_timer.oneshot and not oneshot then
            display_timer:kill()
            cache_recorder_timer:stop()
            if tm_viz_prev ~= nil then
                mp.set_property_native("tone-mapping-visualize", tm_viz_prev)
                tm_viz_prev = nil
            end
            clear_screen()
            remove_page_bindings()
            if recorder then
                mp.unobserve_property(recorder)
                recorder = nil
            end
        end
    else
        if not oneshot and (o.plot_vsync_jitter or o.plot_vsync_ratio) then
            recorder = record_data(o.skip_frames)
            mp.observe_property("vsync-jitter", "none", recorder)
        end
        if not oneshot and o.plot_tonemapping_lut then
            tm_viz_prev = mp.get_property_native("tone-mapping-visualize")
            mp.set_property_native("tone-mapping-visualize", true)
        end
        if not oneshot then
            cache_ahead_buf = {0, pos = 1, len = 50, max = 0}
            cache_speed_buf = {0, pos = 1, len = 50, max = 0}
            cache_recorder_timer:resume()
        end
        display_timer:kill()
        display_timer.oneshot = oneshot
        display_timer.timeout = oneshot and o.duration or o.redraw_delay
        add_page_bindings()
        print_page(curr_page)
        display_timer:resume()
    end
end

-- Create the timer used for redrawing (toggling) or clearing the screen (oneshot)
display_timer = mp.add_periodic_timer(o.duration,
    function()
        if display_timer.oneshot then
            display_timer:kill(); clear_screen(); remove_page_bindings()
            if searched_text then
                input.terminate()
            end
        else
            print_page(curr_page)
        end
    end)
display_timer:kill()

-- Single invocation key binding（i：默认摘要页，一次性显示）
mp.add_key_binding(nil, "display-stats", function()
    if not display_timer:is_enabled() then curr_page = o.key_page_1 end
    process_key_binding(true)
end, {repeatable=true})

-- Toggling key binding（Shift+i：打开/关闭常驻详细页）
mp.add_key_binding(nil, "display-stats-toggle", function()
    if display_timer:is_enabled() then
        if display_timer.oneshot then
            -- 当前是一次性摘要：关掉它并切到常驻详细页
            display_timer:kill()
            clear_screen()
            remove_page_bindings()
            if searched_text then input.terminate() end
            curr_page = DETAIL_PAGE
            process_key_binding(false)
        else
            process_key_binding(false)
        end
    else
        curr_page = DETAIL_PAGE
        process_key_binding(false)
    end
end, {repeatable=false})

for k, page in pairs(pages) do
    if not page.hidden and page.idx ~= nil then
        mp.add_key_binding(nil, "display-page-" .. page.idx, function()
            curr_page = k
            process_key_binding(true)
        end, {repeatable=true})

        mp.add_key_binding(nil, "display-page-" .. page.idx .. "-toggle", function()
            curr_page = k
            process_key_binding(false)
        end, {repeatable=false})
    end
end

mp.register_event("video-reconfig",
    function()
        if display_timer:is_enabled() and not display_timer.oneshot then
            print_page(curr_page)
        end
    end)

if o.bindlist ~= "no" then
    mp.set_property("msg-level", "all=no,statusline=status")
    mp.set_property("term-osd", "force")
    mp.set_property_bool("msg-module", false)
    mp.set_property_bool("msg-time", false)
    mp.add_timeout(0, function()
        if o.bindlist:sub(1, 1) == "-" then
            o.no_ass_b0 = ""
            o.no_ass_b1 = ""
        end
        o.ass_formatting = false
        o.no_ass_indent = " "
        local p = pages[o.key_page_4].f(false, true)
        mp.osd_message(page_to_plain(p))
        mp.add_timeout(0, function()
            mp.command("flush-status-line no")
            mp.command("quit")
        end)
    end)
end

mp.observe_property("osd-height", "native", function() if update_scale then update_scale() end end)
mp.observe_property("osd-width", "native", function() if update_scale then update_scale() end end)
mp.observe_property("display-hidpi-scale", "native", function() if update_scale then update_scale() end end)
mp.observe_property("osd-scale-by-window", "native", function() if update_scale then update_scale() end end)

local function update_property_cache(name, value)
    property_cache[name] = value
end

mp.observe_property('current-window-scale', 'native', update_property_cache)
mp.observe_property('display-names', 'string', update_property_cache)
mp.observe_property('hwdec-current', 'string', update_property_cache)
