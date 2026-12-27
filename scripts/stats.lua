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
--   1. 统计脚本只采集数据、处理按键 / 定时刷新，不再自己画 ASS：
--      把整理好的三列（分类 / 项 / 值）分组通过 script-message 发给 ui_glass，
--      由 scripts/ui_glass/elements/Stats.lua 用菜单同款玻璃底板、字体、
--      stats.conf 的 font_size_tiers 字号分档、光晕和行高画出来（经典 / 液态玻璃都跟随全局风格）。关闭时通知 ui_glass 移除元素。
--   2. 默认页（i，MERGED.default，19 行）与详细页（Shift+i，33 项）共用同一套合并规则：
--      同一分类里的相邻短项合并成一行（「值 · 标签 值」），合并后会在 1920 宽窗口下换行的长项单独成行。
--      默认页保持定稿预览的 19 行结构；详细页保留全部 33 项并合并短项、可上下滚动不省略。
--      数值全部实时读 mpv 属性。
--   3. 中文标签；分类青色、文字白色带光晕；刷新率写作「120.042fps(23.976fps)」，
--      当前刷新率（括号前）更亮青色并加粗；丢帧不为 0 等异常值橙色。
--   4. 本机路径只显示文件名；滤镜只显示名字，不显示本机路径 / 参数。
--   5. 原有按键（i / Shift+i / ESC / 上下滚动 / 数字分页）、一次性显示 4 秒自动消失、
--      常驻详细页每秒刷新、快捷键筛选等保留。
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

local format = string.format
local floor = math.floor

-- Options（保留原有选项名，兼容 script-opts.conf / stats.conf；新布局的字号 / 光晕 / 底板由 ui_glass 决定）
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
    print_perfdata_passes = false,
    skip_frames = 5,
    global_max = true,
    flush_graph_data = true,         -- clear data buffers when toggling
    plot_bg_border_color = "0000FF",
    plot_bg_color = "262626",
    plot_color = "FFFFFF",
    plot_bg_border_width = 1.25,

    -- Text style
    font = "",
    font_mono = "Menlo",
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

    -- ── 本项目样式选项 ──
    -- 统计页字号（CSS px；按 OSD 物理高度分档，低于 1080 档按 tiered 规则缩小、0.75 封底）。
    -- 1080 档画面（1920×1080）默认 30px；4K / 5K 档 32px。间距 / 底板均按该字号成倍缩放。
    font_size_tiers = "1080:30, 2160:32, 2820:32",
    -- 以下旧版自绘样式选项仅保留读取以免旧配置文件报未知选项（现由 ui_glass 统一渲染）
    panel_color = "0B0E14",
    panel_opacity = 0.85,
    panel_border_opacity = 0.16,
    label_column_max_ratio = 0.32,
}

require "mp.options".read_options(o)

local function trim(s)
    return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

-- ── 基础工具 ────────────────────────────────────────────────────────────────

local function sorted_keys(t, comp_fn)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys, comp_fn)
    return keys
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
    local lead = tok:match('^([%("]*)') or ""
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

local function osd(prop)
    local v = mp.get_property_osd(prop)
    if v == nil then return nil end
    v = tostring(v)
    if v == "" then return nil end
    return v
end

local function num(prop)
    local v = mp.get_property_number(prop)
    return v
end

local function join_nonempty(sep, ...)
    local parts = {}
    for i = 1, select("#", ...) do
        local v = select(i, ...)
        if v ~= nil and tostring(v) ~= "" then
            parts[#parts + 1] = tostring(v)
        end
    end
    if #parts == 0 then return nil end
    return table.concat(parts, sep)
end

-- ── 数据行模型：{cat, items = {{label, value, warn?}}} ───────────────────────

local function add_item(items, label, value, warn)
    if value == nil then return end
    value = tostring(value)
    if value == "" then return end
    items[#items + 1] = {
        label = tostring(label or ""),
        value = value,
        warn = (warn and true or nil),
    }
end

local function add_row(rows, cat, items)
    if items and #items > 0 then
        rows[#rows + 1] = {cat = cat or "", items = items}
    end
end

local function single_items(label, value, warn)
    local items = {}
    add_item(items, label, value, warn)
    return items
end

local function add_single(rows, cat, label, value, warn)
    add_row(rows, cat, single_items(label, value, warn))
end

-- 默认页 / 详细页共用的合并规则：同一分类里的相邻短项合并到一行（「· 标签 值」）；
-- 只有合并后在 1920×1080 窗口下会超出值列宽度的长项才拆回单独成行。
-- 估算按 em 计（CJK 1em，ASCII 约 0.55em）；1920 宽值列上限约 48em，留一点余量取 44em。
local MERGE_MAX_EM = 44
local function text_em_width(s)
    s = tostring(s or "")
    local em = 0
    for i = 1, #s do
        local b = s:byte(i)
        if b < 0x80 then
            em = em + 0.55
        elseif b >= 0xC0 then
            em = em + 1
        end
    end
    return em
end

local function items_merge_em(items)
    local em = 0
    for i, it in ipairs(items) do
        if i > 1 then em = em + 0.9 + text_em_width(it.label) end
        em = em + text_em_width(it.value)
    end
    return em
end

local function add_group(rows, cat, specs)
    local items = {}
    for _, spec in ipairs(specs) do
        add_item(items, spec[1], spec[2], spec[3])
    end
    if #items == 0 then return end
    if #items == 1 or items_merge_em(items) <= MERGE_MAX_EM then
        add_row(rows, cat, items)
    else
        for _, it in ipairs(items) do
            add_single(rows, cat, it.label, it.value, it.warn)
        end
    end
end

local function drop_warn(value)
    return value ~= nil and tostring(value) ~= "0"
end

-- ── 属性文本 ────────────────────────────────────────────────────────────────

local function codec_short_text(track)
    if not track then return nil end
    local desc = track["codec-desc"]
    if desc and desc ~= "" then
        local short = tostring(desc):gsub("%s*%b()", "")
        short = trim(short)
        if short ~= "" then return short end
        return tostring(desc)
    end
    local name = track["codec"] or track["decoder"]
    if name and name ~= "" then return tostring(name) end
    return nil
end

local function codec_text(track)
    if not track then return nil end
    local desc = track["codec-desc"]
    if not desc or desc == "" then return codec_short_text(track) end
    local codec = tostring(desc)
    local extra = {}
    if track["codec-profile"] then extra[#extra + 1] = track["codec-profile"] end
    if track["codec"] ~= track["decoder"] and track["decoder"] then
        extra[#extra + 1] = track["decoder"]
    end
    if #extra > 0 then codec = codec .. " [" .. table.concat(extra, "] [") .. "]" end
    return codec
end

local function merge_audio(r, ro, prop)
    local a = r and r[prop] or ro and ro[prop]
    local b = ro and ro[prop] or r and r[prop]
    if a == nil then return b end
    if a == b then return a end
    return tostring(a) .. " → " .. tostring(b)
end

local function display_output_text()
    local vo = osd("current-vo")
    if not vo then return nil end
    local names = mp.get_property_native("display-names")
    local list = {}
    local function push_name(n)
        n = tostring(n or ""):gsub("%s*%(%d+%)%s*$", "")
        n = trim(n)
        if n ~= "" then list[#list + 1] = n end
    end
    if type(names) == "table" then
        for _, n in ipairs(names) do push_name(n) end
    elseif type(names) == "string" and names ~= "" then
        push_name(names)
    end
    if #list > 0 then return vo .. " (" .. table.concat(list, ", ") .. ")" end
    return vo
end

-- 120.042fps(23.976fps)：当前刷新率（display-fps）+ 视频原始帧率（container-fps，不是补帧后的）
local function refresh_rate_text()
    local now = num("display-fps")
    if not now or now <= 0 then now = num("estimated-display-fps") end
    if not now or now <= 0 then return nil end
    local orig = num("container-fps")
    if not orig or orig <= 0 then orig = num("estimated-vf-fps") end
    local s = format("%.3ffps", now)
    if orig and orig > 0 then s = s .. "(" .. format("%.3ffps", orig) .. ")" end
    return s
end

local function frame_rate_text()
    local fps = osd("container-fps")
    if not fps or fps == "" then fps = osd("estimated-vf-fps") end
    if not fps or fps == "" then return nil end
    return fps .. " fps"
end

-- 码率：优先 mpv 的 video-bitrate / audio-bitrate；某些文件这两个属性为空时，
-- 回退到 mpv 轨道属性里的 demux-bitrate 或 Matroska 的 BPS tag（仍全部来自 mpv 实时属性）。
local function bitrate_text(prop, track_path)
    local v = osd(prop)
    if v then return v end
    local n = num(track_path .. "/demux-bitrate")
    if not n or n <= 0 then
        local meta = mp.get_property_native(track_path .. "/metadata")
        if type(meta) == "table" then
            for k, val in pairs(meta) do
                if type(k) == "string" and k:upper():match("^BPS") then
                    local x = tonumber(val)
                    if x and x > 0 then n = x; break end
                end
            end
        end
    end
    if not n or n <= 0 then return nil end
    if n >= 1e6 then return format("%.3f Mbps", n / 1e6) end
    if n >= 1e3 then return format("%.0f kbps", n / 1e3) end
    return format("%.0f bps", n)
end

local function output_color_text(r)
    if not r then return nil end
    local parts = {}
    if r["primaries"] and r["primaries"] ~= "" then parts[#parts + 1] = tostring(r["primaries"]) end
    if r["gamma"] and r["gamma"] ~= "" then parts[#parts + 1] = tostring(r["gamma"]) end
    if #parts == 0 and r["colormatrix"] and r["colormatrix"] ~= "" then
        parts[#parts + 1] = tostring(r["colormatrix"])
    end
    if #parts == 0 then return nil end
    return table.concat(parts, " / ")
end

local function crop_noop(w, h, r)
    return (r["crop-x"] or 0) == 0 and (r["crop-y"] or 0) == 0
        and r["crop-w"] == w and r["crop-h"] == h
end

local function get_target_params()
    local native = mp.get_property_native("video-target-params")
    local rt = native
    if not rt then rt = mp.get_property_native("video-out-params") end
    local r = {}
    for k, v in pairs(rt or {}) do r[k] = v end
    local od = mp.get_property_native("osd-dimensions") or {}
    local fullscreen = mp.get_property_native("fullscreen")
    local s = nil
    if not fullscreen then
        s = num("current-window-scale")
    end
    r["s"] = s
    r["crop-x"] = od["ml"] or 0
    r["crop-y"] = od["mt"] or 0
    r["crop-w"] = (od["w"] or 0) - (od["ml"] or 0) - (od["mr"] or 0)
    r["crop-h"] = (od["h"] or 0) - (od["mt"] or 0) - (od["mb"] or 0)
    return r, native
end

local function screen_text(r, detail)
    if not r or r["w"] == nil or r["h"] == nil then return nil end
    local base = tostring(r["w"]) .. " x " .. tostring(r["h"])
    if not detail then
        local c = output_color_text(r)
        if c then return base .. " · " .. c end
        return base
    end
    local extra = {}
    local ratio = r["sar"]
    if ratio == nil then ratio = r["aspect"] end
    if ratio ~= nil then
        local a = format("%.2f:1", ratio)
        local name = r["sar-name"] or r["aspect-name"]
        if name then a = a .. " (" .. tostring(name) .. ")" end
        extra[#extra + 1] = a
    end
    if r["s"] then extra[#extra + 1] = format("(%.2fx)", r["s"]) end
    local out = base
    if #extra > 0 then out = out .. " · " .. table.concat(extra, " ") end
    if r["crop-w"] and not crop_noop(r["w"], r["h"], r) then
        out = out .. format(" [x: %d, y: %d, w: %d, h: %d]",
            r["crop-x"] or 0, r["crop-y"] or 0, r["crop-w"], r["crop-h"] or 0)
    end
    return out
end

local function brightness_values(r)
    if not r then return nil, nil end
    local minl, maxl = r["min-luma"], r["max-luma"]
    local has_dml = (minl ~= nil and math.abs(minl - 0.203) > 1e-4)
        or (maxl ~= nil and math.abs(maxl - 203) > 1e-4)
    local display
    if has_dml then
        local min_show = minl
        if min_show and min_show <= 1e-6 then min_show = 0 end
        display = format("%.2g / %.0f cd/m²", min_show or 0, maxl or 0)
    end
    local cll = r["max-cll"]
    local max_content
    if cll and cll > 0 then
        max_content = format("%.0f cd/m²", cll)
    end
    return display, max_content
end

local function frame_time_rows()
    local vo_p = mp.get_property_native("vo-passes")
    if not vo_p then return {} end
    local FRAME_NAMES = {fresh = "新帧", redraw = "重绘"}
    local list = {}
    for _, frame in ipairs(sorted_keys(vo_p)) do
        local data = vo_p[frame] or {}
        local last_s, avg_s, peak_s = 0, 0, 0
        for _, pass in ipairs(data) do
            last_s = last_s + (pass["last"] or 0)
            avg_s = avg_s + (pass["avg"] or 0)
            peak_s = peak_s + (pass["peak"] or 0)
        end
        local name = FRAME_NAMES[frame] or (frame:gsub("^%l", string.upper))
        list[#list + 1] = {
            label = "帧耗时（" .. name .. "）",
            value = format("%d / %d / %d μs",
                floor(last_s / 1000), floor(avg_s / 1000), floor(peak_s / 1000)),
        }
    end
    return list
end

-- 滤镜只取名字，不显示参数 / 本机路径
local function filter_names(prop)
    local names = {}
    for _, f in ipairs(mp.get_property_native(prop, {}) or {}) do
        local name = f["name"] and tostring(f["name"]) or ""
        if name ~= "" then names[#names + 1] = name end
    end
    if #names == 0 then return nil end
    return table.concat(names, ", ")
end

local function cache_text()
    local dc = mp.get_property_native("demuxer-cache-state") or {}
    local fw = dc["fw-bytes"] or 0
    local secs = num("demuxer-cache-duration") or 0
    if fw + secs > 0 then
        return utils.format_bytes_humanized(fw) .. format(" (%.1f s)", secs)
    end
    return nil
end

-- ── 数据采集 ────────────────────────────────────────────────────────────────

local function collect_file()
    local fn = osd("filename")
    local chapter
    local ch = num("chapter")
    if ch and ch >= 0 then
        local title = osd("chapter-list/" .. tostring(ch) .. "/title") or ""
        local cnt = num("chapter-list/count")
        if cnt then
            local suffix = format("(%d / %d)", ch + 1, cnt)
            chapter = title ~= "" and (title .. " " .. suffix) or suffix
        elseif title ~= "" then
            chapter = title
        else
            chapter = format("(%d)", ch + 1)
        end
    end
    return {
        filename = fn and shorten_paths(fn) or nil,
        chapter = chapter,
        size = osd("file-size"),
        format = osd("file-format"),
        cache = cache_text(),
    }
end

local function collect_display()
    local d = {
        output = display_output_text(),
        context = osd("current-gpu-context"),
        avsync = osd("avsync"),
        refresh = refresh_rate_text(),
        dec_drops = osd("decoder-frame-drop-count"),
        out_drops = osd("frame-drop-count"),
        frames = frame_time_rows(),
    }
    local target = get_target_params()
    if target then
        d.screen_default = screen_text(target, false)
        d.screen_detail = screen_text(target, true)
        d.target_pixel = target["pixelformat"]
        d.target_color = join_nonempty(" · ", target["colormatrix"], target["primaries"], target["gamma"])
        d.brightness_display, d.brightness_max = brightness_values(target)
    end
    return d
end

local function collect_video()
    local r = mp.get_property_native("video-params")
    local ro = mp.get_property_native("video-out-params")
    if not r and not ro then return nil end
    r = r or ro
    ro = ro or r
    local track = mp.get_property_native("current-tracks/video")
    local v = {
        codec_short = codec_short_text(track),
        codec_long = codec_text(track),
        fps = frame_rate_text(),
        pixel = ro["hw-pixelformat"] or ro["pixelformat"] or r["hw-pixelformat"] or r["pixelformat"],
        color_short = r["primaries"] or r["colormatrix"] or r["gamma"],
        color_long = join_nonempty(" · ", ro["colormatrix"], ro["primaries"], ro["gamma"]),
        bitrate = bitrate_text("video-bitrate", "current-tracks/video"),
        filters = filter_names("vf"),
    }
    local hw = osd("hwdec-current")
    if hw == "no" then hw = nil end
    v.hwdec = hw
    if r["w"] ~= nil and r["h"] ~= nil then
        v.res = tostring(r["w"]) .. " x " .. tostring(r["h"])
    end
    if v.color_short then v.color_short = tostring(v.color_short) end
    if v.pixel then v.pixel = tostring(v.pixel) end
    return v
end

local function collect_audio()
    local r = mp.get_property_native("audio-params")
    local ro = mp.get_property_native("audio-out-params")
    if not r and not ro then return nil end
    r = r or ro
    ro = ro or r
    local track = mp.get_property_native("current-tracks/audio")
    local a = {
        codec_short = codec_short_text(track),
        codec_long = codec_text(track),
        ao = osd("current-ao"),
        device = osd("audio-device"),
        bitrate = bitrate_text("audio-bitrate", "current-tracks/audio"),
    }
    local ch = merge_audio(r, ro, "channel-count")
    if ch ~= nil then a.channels = tostring(ch) end
    local fmt = merge_audio(r, ro, "format")
    if fmt ~= nil then a.format = tostring(fmt) end
    local sr = merge_audio(r, ro, "samplerate")
    if sr ~= nil then a.samplerate = tostring(sr) .. " Hz" end
    return a
end

-- ── 默认页 / 详细页（合并短项；默认页结构照搬定稿预览的 MERGED.default） ─────

-- 以下分组函数由默认页和详细页共用，避免两套合并规则。

local function add_file_common_rows(rows, f)
    add_single(rows, "文件", "文件名", f.filename)
    add_single(rows, "文件", "章节", f.chapter)
    add_group(rows, "文件", {
        {"大小", f.size},
        {"缓存", f.cache},
        {"格式", f.format},
    })
end

local function add_display_common_rows(rows, d)
    add_group(rows, "显示", {
        {"输出", d.output},
        {"上下文", d.context},
    })
    add_single(rows, "显示", "音画同步", d.avsync)
    add_single(rows, "显示", "刷新率", d.refresh)
    add_group(rows, "显示", {
        {"解码丢帧", d.dec_drops, drop_warn(d.dec_drops)},
        {"输出丢帧", d.out_drops, drop_warn(d.out_drops)},
    })
end

local function add_brightness_row(rows, d, max_label)
    add_group(rows, "显示", {
        {"显示亮度", d.brightness_display},
        {max_label, d.brightness_max},
    })
end

local function add_video_rows(rows, v, detail)
    local codec = detail and v.codec_long or v.codec_short
    local pixel_label = detail and "像素格式" or "格式"
    local color = detail and v.color_long or v.color_short
    add_group(rows, "视频", {
        {"编码", codec},
        {"硬解", v.hwdec},
    })
    add_group(rows, "视频", {
        {"分辨率", v.res},
        {"帧率", v.fps},
    })
    add_group(rows, "视频", {
        {pixel_label, v.pixel},
        {"色彩", color},
    })
    if detail then
        add_group(rows, "视频", {
            {"码率", v.bitrate},
            {"滤镜", v.filters},
        })
    else
        add_single(rows, "视频", "码率", v.bitrate)
        add_single(rows, "视频", "滤镜", v.filters)
    end
end

local function add_audio_rows(rows, a, detail)
    if detail then
        add_group(rows, "音频", {
            {"编码", a.codec_long},
            {"输出", a.ao},
        })
        add_group(rows, "音频", {
            {"设备", a.device},
            {"声道", a.channels},
            {"格式", a.format},
        })
    else
        add_single(rows, "音频", "编码", a.codec_short)
        add_group(rows, "音频", {
            {"设备", a.device},
            {"声道", a.channels},
        })
    end
    add_group(rows, "音频", {
        {"采样率", a.samplerate},
        {"码率", a.bitrate},
    })
end

local function build_default_glass()
    local rows = {}

    -- 文件
    add_file_common_rows(rows, collect_file())

    -- 显示
    local d = collect_display()
    add_display_common_rows(rows, d)
    for _, ft in ipairs(d.frames) do
        add_single(rows, "显示", ft.label, ft.value)
    end
    add_single(rows, "显示", "画面", d.screen_default)
    add_brightness_row(rows, d, "最大内容亮度")

    -- 视频
    local v = collect_video()
    if v then add_video_rows(rows, v, false) end

    -- 音频
    local a = collect_audio()
    if a then add_audio_rows(rows, a, false) end

    return {page = "__default", mode = "merged", title = "统计信息", rows = rows}
end

local function build_detail_glass()
    local rows = {}

    -- 文件
    add_file_common_rows(rows, collect_file())

    -- 显示
    local d = collect_display()
    add_display_common_rows(rows, d)
    local frame_specs = {}
    for _, ft in ipairs(d.frames) do
        frame_specs[#frame_specs + 1] = {ft.label, ft.value}
    end
    add_group(rows, "显示", frame_specs)
    add_single(rows, "显示", "画面", d.screen_detail)
    add_group(rows, "显示", {
        {"像素格式", d.target_pixel},
        {"色彩", d.target_color},
    })
    add_brightness_row(rows, d, "最大亮度")

    -- 视频
    local v = collect_video()
    if v then add_video_rows(rows, v, true) end

    -- 音频
    local a = collect_audio()
    if a then add_audio_rows(rows, a, true) end

    return {page = "__detail", mode = "detail", title = "详细信息 (UP/DOWN 滚动)", rows = rows}
end

-- ── 其余分页（保留原有按键 / 内容顺序，也同样交给 ui_glass 画） ─────────────

local FRAME_NAMES = {fresh = "新帧", redraw = "重绘"}

local function page_vo_stats()
    local rows = {}
    local vo_p = mp.get_property_native("vo-passes")
    if vo_p then
        local function pp(v) return format("%d", floor((v or 0) / 1000)) end
        local function pct(n, m)
            local ratio = m > 0 and ((tonumber(n) or 0) / m) or 0
            return format("%d%%", floor(ratio * 100 + 0.5))
        end
        for _, frame in ipairs(sorted_keys(vo_p)) do
            local data = vo_p[frame] or {}
            local last_s, avg_s, peak_s = 0, 0, 0
            for _, pass in ipairs(data) do
                last_s = last_s + (pass["last"] or 0)
                avg_s = avg_s + (pass["avg"] or 0)
                peak_s = peak_s + (pass["peak"] or 0)
            end
            local cat = FRAME_NAMES[frame] or (frame:gsub("^%l", string.upper))
            for _, pass in ipairs(data) do
                local value = format("%s / %s / %s μs  (%s)",
                    pp(pass["last"]), pp(pass["avg"]), pp(pass["peak"]), pct(pass["last"], last_s))
                add_single(rows, cat, tostring(pass["desc"] or ""), value)
            end
            add_single(rows, cat, "合计", format("%s / %s / %s μs", pp(last_s), pp(avg_s), pp(peak_s)))
        end
    end
    return {page = "2", mode = "page", title = "扩展帧耗时", rows = rows}
end

local function page_cache_stats()
    local rows = {}
    local info = mp.get_property_native("demuxer-cache-state")
    if info == nil then
        add_single(rows, "缓存信息", "", "不可用。")
        return {page = "3", mode = "page", title = "缓存统计", rows = rows}
    end
    local function opt_time(t)
        if type(t) == type(1.1) then return mp.format_time(t) end
        return "?"
    end
    local a, b = info["reader-pts"], info["cache-end"]
    add_single(rows, "缓存信息", "数据包队列", opt_time(a) .. " - " .. opt_time(b))
    local ahead = (a ~= nil and b ~= nil) and (b - a) or nil
    add_single(rows, "缓存信息", "预读", opt_time(ahead), ahead ~= nil and ahead < 1.0)
    local state, warn = "读取中", false
    local seek_ts = info["debug-seeking"]
    if seek_ts ~= nil then
        state = "寻址中 (" .. mp.format_time(seek_ts) .. ")"
    elseif info["eof"] == true then
        state = "结束"
    elseif info["underrun"] then
        state = "缓冲不足"; warn = true
    elseif info["idle"] == true then
        state = "空闲"
    end
    add_single(rows, "缓存信息", "状态", state, warn)
    local speed = info["raw-input-rate"] or 0
    add_single(rows, "缓存信息", "速度", utils.format_bytes_humanized(speed) .. "/s", speed == 0)
    add_single(rows, "缓存信息", "总内存", utils.format_bytes_humanized(info["total-bytes"] or 0))
    add_single(rows, "缓存信息", "前向内存", utils.format_bytes_humanized(info["fw-bytes"] or 0))
    local fc = info["file-cache-bytes"]
    add_single(rows, "缓存信息", "磁盘缓存", fc ~= nil and utils.format_bytes_humanized(fc) or "(未启用)")
    add_single(rows, "缓存信息", "媒体寻址", tostring(info["debug-low-level-seeks"] or 0))
    add_single(rows, "缓存信息", "流寻址", tostring(info["debug-byte-level-seeks"] or 0))
    add_single(rows, "缓存范围", "起始已缓存", info["bof-cached"] and "是" or "否")
    add_single(rows, "缓存范围", "末尾已缓存", info["eof-cached"] and "是" or "否")
    for n, range in ipairs(info["seekable-ranges"] or {}) do
        add_single(rows, "缓存范围", format("范围 %d", n),
            mp.format_time(range["start"]) .. " - " .. mp.format_time(range["end"]))
    end
    return {page = "3", mode = "page", title = "缓存统计", rows = rows}
end

local searched_text
local cmd_prefixes = {
    osd_auto = 1, no_osd = 1, osd_bar = 1, osd_msg = 1, osd_msg_bar = 1, raw = 1, sync = 1,
    async = 1, expand_properties = 1, repeatable = 1, nonrepeatable = 1, nonscalable = 1,
    set = 1, add = 1, multiply = 1, toggle = 1, cycle = 1, cycle_values = 1, ["!reverse"] = 1,
    change_list = 1,
}
local name_prefixes = {
    define = 1, delete = 1, enable = 1, disable = 1, dump = 1, write = 1, drop = 1, revert = 1,
    ab = 1, hr = 1, secondary = 1, current = 1,
}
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

local function cmd_subject(cmd)
    cmd = cmd:gsub(";.*", ""):gsub("%-", "_")
    local TOKEN = '^%s*["\']?([%w_!]*)'
    local tok, sname, subw
    repeat tok, cmd = cmd:match(TOKEN .. '["\']?(.*)') until not cmd_prefixes[tok]
    sname = tok == "script_message_to" and cmd:match(TOKEN)
        or tok == "script_binding" and cmd:match(TOKEN .. "/")
    if sname and sname ~= "" then return "script: " .. sname end
    repeat subw, tok = tok:match("([^_]*)_?(.*)") until tok == "" or not name_prefixes[subw]
    return subw:len() > 1 and subw or "[unknown]"
end

local function page_keybinding_info()
    local rows = {}
    local bindings = mp.get_property_native("input-bindings", {}) or {}
    local active = {}
    for _, bind in ipairs(bindings) do
        if bind.priority >= 0 and (
               not active[bind.key] or
               (active[bind.key].is_weak and not bind.is_weak) or
               (bind.is_weak == active[bind.key].is_weak and bind.priority > active[bind.key].priority)
           ) and not tostring(bind.cmd):find("script-binding stats/__forced_", 1, true)
           and bind.section ~= "input_forced_console"
           and (
               searched_text == nil or
               (bind.key .. bind.cmd .. (bind.comment or "")):lower():find(searched_text, 1, true)
           ) then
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
        if a.subject ~= b.subject then return a.subject < b.subject end
        if a.mods_count ~= b.mods_count then return a.mods_count < b.mods_count end
        if a.mods ~= b.mods then return a.mods < b.mods end
        if a.key:len() ~= b.key:len() then return a.key:len() < b.key:len() end
        if a.key:lower() ~= b.key:lower() then return a.key:lower() < b.key:lower() end
        return a.key > b.key
    end)
    for _, bind in ipairs(ordered) do
        local cmd = bind.cmd
        if bind.comment then cmd = cmd .. "  # " .. bind.comment end
        add_single(rows, SUBJECT_ZH[bind.subject] or bind.subject, bind.key, cmd)
    end
    return {page = "4", mode = "page", title = "快捷键", rows = rows}
end

local TRACK_TYPES = {video = "视频", audio = "音频", subtitle = "字幕", image = "图像"}

local function add_track_rows(rows, t)
    local typ = t.image and "image" or t["type"]
    local cat = TRACK_TYPES[typ] or tostring(typ)
    if t["title"] and t["title"] ~= "" then add_single(rows, cat, "标题", t["title"]) end
    if t["id"] ~= nil then add_single(rows, cat, "ID", tostring(t["id"])) end
    if t["src-id"] ~= nil then add_single(rows, cat, "解复用 ID", tostring(t["src-id"])) end
    if t["ff-index"] ~= nil then add_single(rows, cat, "FFmpeg 索引", tostring(t["ff-index"])) end
    if t["external-filename"] then
        add_single(rows, cat, "文件", shorten_paths(t["external-filename"]))
    end
    local flag_names = {}
    for _, flag in ipairs({"default", "forced", "dependent", "visual-impaired",
                           "hearing-impaired", "image", "albumart", "external"}) do
        if t[flag] then flag_names[#flag_names + 1] = flag end
    end
    if #flag_names > 0 then add_single(rows, cat, "标记", table.concat(flag_names, ", ")) end
    local codec = codec_text(t)
    if codec then add_single(rows, cat, "格式", codec) end
    if t["lang"] then add_single(rows, cat, "语言", t["lang"]) end
    if t["demux-channel-count"] then add_single(rows, cat, "声道", tostring(t["demux-channel-count"])) end
    if t["demux-channels"] then add_single(rows, cat, "声道布局", t["demux-channels"]) end
    if t["demux-samplerate"] then add_single(rows, cat, "采样率", tostring(t["demux-samplerate"]) .. " Hz") end
    if t["demux-bitrate"] then
        add_single(rows, cat, "码率", format("%.2f kbps", t["demux-bitrate"] / 1024))
    end
    if t["demux-w"] and t["demux-h"] then
        add_single(rows, cat, "分辨率", tostring(t["demux-w"]) .. " x " .. tostring(t["demux-h"]))
    end
    if not t["image"] and t["demux-fps"] then
        local fps = osd("track-list/" .. tostring(t["id"] or "") .. "/demux-fps")
        if fps then add_single(rows, cat, "帧率", fps .. " fps") end
    end
    if t["demux-rotation"] ~= nil then add_single(rows, cat, "旋转", tostring(t["demux-rotation"])) end
    if t["dolby-vision-profile"] then
        add_single(rows, cat, "Dolby Vision 配置", tostring(t["dolby-vision-profile"]))
    end
    if t["dolby-vision-level"] then
        add_single(rows, cat, "Dolby Vision 级别", tostring(t["dolby-vision-level"]))
    end
end

local function page_track_info()
    local rows = {}
    local fn = osd("filename")
    if fn and fn ~= "" then add_single(rows, "文件", "文件名", shorten_paths(fn)) end
    local title = osd("media-title")
    if title and title ~= "" and title ~= fn then add_single(rows, "文件", "标题", shorten_paths(title)) end
    for _, track in ipairs(mp.get_property_native("track-list") or {}) do
        if track["selected"] then add_track_rows(rows, track) end
    end
    return {page = "5", mode = "page", title = "轨道信息", rows = rows}
end

local function page_perf_stats()
    local rows = {}
    for i, data in ipairs(mp.get_property_native("perf-info") or {}) do
        local value = data.text or data.value
        if value ~= nil then
            add_single(rows, "内部性能", format("[%d] %s", i, tostring(data.name)),
                shorten_paths(tostring(value)))
        end
    end
    return {page = "0", mode = "page", title = "内部性能", rows = rows}
end

local function page_to_plain(payload)
    local out = {}
    if payload.title and payload.title ~= "" then out[#out + 1] = payload.title end
    for _, row in ipairs(payload.rows or {}) do
        local parts = {}
        for i, it in ipairs(row.items or {}) do
            if i == 1 then
                if it.label ~= "" then
                    parts[#parts + 1] = it.label .. "  " .. tostring(it.value)
                else
                    parts[#parts + 1] = tostring(it.value)
                end
            else
                parts[#parts + 1] = "· " .. tostring(it.label) .. " " .. tostring(it.value)
            end
        end
        local line = table.concat(parts, "  ")
        if row.cat and row.cat ~= "" then line = row.cat .. "  " .. line end
        out[#out + 1] = line
    end
    return table.concat(out, "\n")
end

-- ── 页面表 / 状态 ────────────────────────────────────────────────────────────

local DETAIL_PAGE = "__detail"
local curr_page = o.key_page_1
local pages = {
    [o.key_page_1] = {idx = 1, f = build_default_glass, desc = "默认", scroll = true},
    [o.key_page_2] = {idx = 2, f = page_vo_stats, desc = "扩展帧耗时", scroll = true},
    [o.key_page_3] = {idx = 3, f = page_cache_stats, desc = "缓存统计", scroll = true},
    [o.key_page_4] = {idx = 4, f = page_keybinding_info, desc = "快捷键", scroll = true},
    [o.key_page_5] = {idx = 5, f = page_track_info, desc = "轨道信息", scroll = true},
    [o.key_page_0] = {idx = 0, f = page_perf_stats, desc = "内部性能", scroll = true},
    [DETAIL_PAGE] = {f = build_detail_glass, desc = "详细信息", scroll = true, hidden = true},
}

-- ── 与 ui_glass 的通信 ───────────────────────────────────────────────────────

local last_sent_json = nil
local stats_shown = false

local function send_stats_update(payload)
    if type(payload) == "table" and payload.font_size_tiers == nil then
        payload.font_size_tiers = o.font_size_tiers
    end
    local json = utils.format_json(payload)
    if not json then return end
    if stats_shown and json == last_sent_json then return end
    last_sent_json = json
    stats_shown = true
    mp.commandv("script-message-to", "ui_glass", "stats-update", json)
end

local function send_stats_hide()
    if stats_shown then
        stats_shown = false
        last_sent_json = nil
        mp.commandv("script-message-to", "ui_glass", "stats-hide")
    end
end

local function print_page(page)
    local spec = pages[page]
    if not spec then return end
    local payload = spec.f()
    if payload then send_stats_update(payload) end
end

local function clear_screen()
    send_stats_hide()
end

-- ── 按键 / 定时器 ────────────────────────────────────────────────────────────

local display_timer
local scroll_bound = false

local function reset_scroll_offsets()
    for _, page in pairs(pages) do page.offset = nil end
end

local function scroll_delta(d)
    if display_timer:is_enabled() and display_timer.oneshot then
        display_timer:kill()
        display_timer:resume()
    end
    mp.commandv("script-message-to", "ui_glass", "stats-scroll", tostring(d))
end

local function scroll_up() scroll_delta(-o.scroll_lines) end
local function scroll_down() scroll_delta(o.scroll_lines) end

local function bind_scroll()
    if not scroll_bound then
        mp.add_forced_key_binding(o.key_scroll_up, "__forced_" .. o.key_scroll_up,
            scroll_up, {repeatable = true})
        mp.add_forced_key_binding(o.key_scroll_down, "__forced_" .. o.key_scroll_down,
            scroll_down, {repeatable = true})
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
        opened = function()
            searched_text = ""
        end,
        edited = function(text)
            searched_text = text:lower()
            print_page(curr_page)
            if display_timer:is_enabled() and display_timer.oneshot then
                display_timer:kill()
                display_timer:resume()
            end
        end,
        closed = function()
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

local add_page_bindings, remove_page_bindings

local function close_stats()
    display_timer:kill()
    clear_screen()
    remove_page_bindings()
    if searched_text then input.terminate() end
    searched_text = nil
end

local function bind_exit()
    mp.add_forced_key_binding(o.key_exit, "__forced_" .. o.key_exit, function()
        close_stats()
    end)
end

local function unbind_exit()
    mp.remove_key_binding("__forced_" .. o.key_exit)
end

local function open_page(k, oneshot)
    if not pages[k] then return end
    local was_active = display_timer:is_enabled()
    display_timer:kill()
    if was_active then remove_page_bindings() end
    if searched_text then input.terminate() end
    searched_text = nil
    reset_scroll_offsets()
    curr_page = k
    display_timer.oneshot = oneshot
    display_timer.timeout = oneshot and o.duration or o.redraw_delay
    add_page_bindings()
    print_page(k)
    display_timer:resume()
end

function add_page_bindings()
    local function switch_to(k)
        return function()
            open_page(k, display_timer.oneshot)
            if display_timer:is_enabled() and display_timer.oneshot then
                display_timer:kill()
                display_timer:resume()
            end
        end
    end
    for k, page in pairs(pages) do
        if not page.hidden then
            mp.add_forced_key_binding(k, "__forced_" .. k, switch_to(k), {repeatable = true})
        end
    end
    bind_scroll()
    bind_exit()
    if curr_page == o.key_page_4 then bind_search() else unbind_search() end
end

function remove_page_bindings()
    for k, page in pairs(pages) do
        if not page.hidden then
            mp.remove_key_binding("__forced_" .. k)
        end
    end
    unbind_scroll()
    unbind_search()
    unbind_exit()
end

display_timer = mp.add_periodic_timer(o.duration, function()
    if display_timer.oneshot then
        close_stats()
    else
        print_page(curr_page)
    end
end)
display_timer:kill()

-- i：默认页（一次性 4 秒，自动消失；再按 i 重新计时）
mp.add_key_binding(nil, "display-stats", function()
    if display_timer:is_enabled() and display_timer.oneshot and curr_page == o.key_page_1 then
        display_timer:kill()
        print_page(curr_page)
        display_timer:resume()
    else
        open_page(o.key_page_1, true)
    end
end, {repeatable = true})

-- Shift+i：详细页（常驻、每秒刷新、UP/DOWN 滚动，再按关闭）
mp.add_key_binding(nil, "display-stats-toggle", function()
    if display_timer:is_enabled() and not display_timer.oneshot and curr_page == DETAIL_PAGE then
        close_stats()
    else
        open_page(DETAIL_PAGE, false)
    end
end, {repeatable = false})

for k, page in pairs(pages) do
    if not page.hidden and page.idx ~= nil then
        mp.add_key_binding(nil, "display-page-" .. page.idx, function()
            open_page(k, true)
        end, {repeatable = true})
        mp.add_key_binding(nil, "display-page-" .. page.idx .. "-toggle", function()
            if display_timer:is_enabled() and not display_timer.oneshot and curr_page == k then
                close_stats()
            else
                open_page(k, false)
            end
        end, {repeatable = false})
    end
end

mp.register_event("video-reconfig", function()
    if display_timer:is_enabled() then print_page(curr_page) end
end)

if o.bindlist ~= "no" then
    mp.set_property("msg-level", "all=no,statusline=status")
    mp.set_property("term-osd", "force")
    mp.set_property_bool("msg-module", false)
    mp.set_property_bool("msg-time", false)
    mp.add_timeout(0, function()
        local payload = page_keybinding_info()
        mp.osd_message(page_to_plain(payload))
        mp.add_timeout(0, function()
            mp.command("flush-status-line no")
            mp.command("quit")
        end)
    end)
end
