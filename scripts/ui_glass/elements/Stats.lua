-- 统计页内容显示（2026-12-27，分支 stats-display）
--
-- 外观按定稿预览 stats-preview-3col-a7.html / 参考图严格实现：
--   · 只有一个统计页（i / Shift+i）：全量信息、短项合并、无标题行（面板顶部直接从第一行开始）；
--     内容溢出时整页滚动：UP/DOWN 每次 1 行；鼠标在面板内时滚轮滚动（每格约 3 行，
--     触控板连续密集事件缩小步进并按帧率限频平滑滚动），内容完整显示或鼠标在面板外时滚轮照旧；
--   · 字号 f = script-opts/stats.conf 的 font_size_tiers（CSS px；默认 1080 档 30px、2160/2820 档 32px），
--     行高 1.62f，组间额外 0.75f；内容超高时滚动，不再微缩字号；
--   · 列间距 1.1f；上/左边距 0.56f；内边距左右 1.24f、上下 0.76f；
--   · 圆角 0.58f；底板贴合内容宽度，最大 97.8% 宽、最大 100%-2×0.56f 高；
--   · 字体 PingFang SC：正文/标签/分类 Medium(500)，当前刷新率 Semibold(600)；标签不透明度 0.98、正文 1；
--   · 光晕为两层柔和深色阴影（0 0 0.22f 黑 50% + 0 0 0.5f 黑 32%，只做模糊字形剪影、无描边），
--     边缘渐淡、不贴边不窄深；
--   · 颜色：文字白，分类按 ICC 校准为 ASS b9a546（sRGB 核心≈#5fd8f2，raw≈参考图），当前刷新率 #a8f1ff，
--     异常 #ff9f43（ASS 颜色为 BGR 顺序）；
--   · 底板走 lib/glass 的 Glass.plate：经典风格在模糊底板上叠深色暗罩（ui_glass 经典着色器会提亮/增艳
--     背景，这里用 0.55 的 OSD 暗罩，最终亮度约为背景的 0.62 倍，与预览 rgba(22,24,30,.42) 的观感一致）；
--     液态风格不叠暗色填充，保留着色器折射 / 亮边 / 透明白色高光；统计页底板另按
--     script-opts/stats.conf 的 stats_panel_* 参数走独立材质（轻模糊≈0.09f + saturate 1.2 +
--     白色竖向渐变 .16→.04@45%→.12），只作用于统计页 rect，其它底板参数不变；
--   · 面板内容超高时整页滚动（预览 .stats 的 overflow:auto 行为）；值过长按宽度换行；
--     滚轮只在“内容溢出且指针在实际底板矩形（含边距）内”时登记 cursor zone 接管，不穿透到
--     音量/快进等原有 WHEEL 绑定或其它 ui_glass 滚轮元素；菜单（render_order 1001）后登记，菜单内滚动优先。
--
-- scripts/stats.lua 只负责采集 mpv 属性与按键并把 rows 发过来；本文件只负责显示。

local Element = require('elements/Element')
local Glass = require('lib/glass')

-- ASS 的颜色是 BGR 顺序（\1c&HBBGGRR&）。
-- 目标色：分类 #5fd8f2、高亮 #a8f1ff、异常 #ff9f43。macOS 截图管线会把 ASS 的 sRGB 值映射到
-- 屏幕 ICC（raw 像素偏亮），这里分类色按实测反推为 ASS RGB(70,165,185)=b9a546，使截图
-- 色彩管理到 sRGB 后核心约为 (93,215,242)，与目标 #5fd8f2 每通道差 ≤3（raw 约 (142,212,239)，
-- 与参考图 raw (128,213,239) 接近）。
local COLOR_WHITE = 'ffffff'
local COLOR_CAT = 'b9a546'
local COLOR_HL = 'fff1a8'
local COLOR_WARN = '439fff'

local OPACITY_LABEL = 0.98
local OPACITY_ITEM = 1
local OPACITY_SUB = 0.82
local OPACITY_DOT = 0.6

-- 预览 CSS 数值（单位 em = f）
local DOT_PAD_EM = 0.12
local COL_GAP_EM = 1.1
local LINE_HEIGHT_EM = 1.62
local GROUP_GAP_EM = 0.75
local PAD_Y_EM = 1.5 / 1.98
local PAD_X_EM = 1.24
local MARGIN_EM = 1.1 / 1.98
local RADIUS_EM = 1.15 / 1.98
local MAX_WIDTH_RATIO = 0.978

-- 鼠标滚轮：慢速/孤立一格按 3 行；触控板连续密集事件（间隔 < 60ms）每事件缩到 0.25 行，
-- 并以 60fps 定时器限频、把目标位置缓动到当前 scroll_y（每帧最多 1.5 行），避免一次跳到底。
local WHEEL_NOTCH_LINES = 3
local WHEEL_FINE_LINES = 0.25
local WHEEL_FINE_INTERVAL = 0.06
local WHEEL_FRAME_INTERVAL = 1 / 60
local WHEEL_EASE = 0.35
local WHEEL_MAX_STEP_LINES = 1.5

-- libass 的 \fs 是字体行高式的字号，同样 \fs 下 PingFang SC 的字形宽度约为 CSS px 的 0.717 倍。
-- 53 / 38 ≈ 1.3947：f=38(CSS px) → \fs53 时实测中文字宽 38px、整行宽度与浏览器 CSS 结果一致；
-- 布局用 CSS px 单位 f，绘制/测量统一用 ass_size = f × 53/38。
local ASS_FONT_SCALE = 53.0 / 38.0

-- PingFang SC 对应字重（libass / CoreText 能解析的族名）
local FONT_REGULAR = 'PingFangSC-Regular'
local FONT_MEDIUM = 'PingFangSC-Medium'
local FONT_SEMIBOLD = 'PingFangSC-Semibold'

-- 参考柔和投影：0 0 0.22f rgba(0,0,0,.5) + 0 0 0.5f rgba(0,0,0,.32)
-- ASS 的 \blur 会按渲染倍率（约 1.75×）放大，这里先除以倍率，屏幕上的实际过渡宽度才是 0.22f / 0.5f。
local HALO_BLUR1_EM = 0.22 / 1.75
local HALO_BLUR2_EM = 0.5 / 1.75
local HALO_ALPHA1 = 0.5
local HALO_ALPHA2 = 0.32
-- 不描边：两层只画模糊的黑色字形剪影（bord0 + blur），外面自然渐淡，再叠清晰正文。
local HALO_BORDER1_EM = 0
local HALO_BORDER2_EM = 0

local STYLE_BODY = { color = COLOR_WHITE, opacity = OPACITY_ITEM, font = FONT_MEDIUM, bold = false }
local STYLE_CAT = { color = COLOR_CAT, opacity = 1, font = FONT_MEDIUM, bold = false }
local STYLE_HL = { color = COLOR_HL, opacity = 1, font = FONT_SEMIBOLD, bold = false }
local STYLE_SUB = { color = COLOR_WHITE, opacity = OPACITY_SUB, font = FONT_MEDIUM, bold = false }
local STYLE_DOT = { color = COLOR_WHITE, opacity = OPACITY_DOT, font = FONT_MEDIUM, bold = false }
local STYLE_WARN = { color = COLOR_WARN, opacity = 1, font = FONT_MEDIUM, bold = false }

---@class Stats : Element
local Stats = class(Element)

-- 用 mpv 的隐藏 OSD overlay 算文字宽度（和最终绘制用同一套 libass/PingFang SC 字体度量）。
local measure_overlay
local raw_width_cache = {}
local char_adv_cache = {}

local function ensure_measure_overlay()
	if measure_overlay then return measure_overlay end
	measure_overlay = mp.create_osd_overlay('ass-events')
	measure_overlay.compute_bounds = true
	measure_overlay.hidden = true
	return measure_overlay
end

local function measure_raw(text, font, size)
	ensure_measure_overlay()
	local key = font .. '|' .. tostring(size) .. '|' .. text
	local cached = raw_width_cache[key]
	if cached then return cached end
	local w, h = mp.get_osd_size()
	local ass = assdraw.ass_new()
	ass:txt(0, 200, 7, text, { size = size, font = font, bold = false, wrap = 2 })
	measure_overlay.res_x = (w and w > 0) and w or 1920
	measure_overlay.res_y = (h and h > 0) and h or 1080
	measure_overlay.data = ass.text
	local res = measure_overlay:update()
	local width = (res and res.x0 and res.x1) and math.max(0, res.x1 - res.x0) or 0
	raw_width_cache[key] = width
	return width
end

local function measure_char_advance(char, font, size)
	local key = font .. '|' .. tostring(size) .. '|' .. char
	local cached = char_adv_cache[key]
	if cached then return cached end
	-- 用 '|' 包住测整串宽度再减 '||'，得到字符步进宽度（去掉两侧字形外伸）
	local base = measure_raw('||', font, size)
	local with = measure_raw('|' .. char .. '|', font, size)
	local adv = math.max(0, with - base)
	char_adv_cache[key] = adv
	return adv
end

local token_adv_cache = {}

local function measure_text(text, style, ass_size)
	local font = style.font or FONT_REGULAR
	local key = font .. '|' .. tostring(ass_size) .. '|' .. text
	local cached = token_adv_cache[key]
	if cached then return cached end
	-- 整串用 '|' 包住测宽再减 '||'：和 libass 实际排版（含字距/字形外伸）一致
	local base = measure_raw('||', font, ass_size)
	local with = measure_raw('|' .. text .. '|', font, ass_size)
	local total = math.max(0, with - base)
	token_adv_cache[key] = total
	return total
end

local function natural_tokens_width(tokens)
	local total = 0
	for i, tok in ipairs(tokens) do
		if i == 1 then
			total = total + (tok.gap_before or 0) + tok.width
		else
			total = total + (tok.gap_before or 0) + tok.width
		end
	end
	return total
end

local function warn_item(label, value)
	return type(label) == 'string' and label:find('丢帧', 1, true) ~= nil
		and tostring(value) ~= '0'
end

local function add_words(tokens, text, style, gap_before_first, space_w)
	local first = true
	for word in tostring(text):gmatch('%S+') do
		local gap = first and (gap_before_first or 0) or space_w
		tokens[#tokens + 1] = {
			text = word,
			width = measure_text(word, style, style.ass_size),
			style = style,
			ass_size = style.ass_size,
			gap_before = gap,
		}
		first = false
	end
end

local function add_atom(tokens, text, style, gap_before, ass_size)
	tokens[#tokens + 1] = {
		text = text,
		width = measure_text(text, style, ass_size),
		style = style,
		ass_size = ass_size,
		gap_before = gap_before or 0,
	}
end

local function build_value_tokens(row, f, ass_size, space_w)
	local items = row.items or {}
	local tokens = {}
	local first = items[1]
	if not first then return tokens end
	local dot_pad = f * DOT_PAD_EM

	if first.label == '刷新率' then
		local value = tostring(first.value or '')
		local i = value:find('(', 1, true)
		local now, rest = value, ''
		if i and i > 1 then
			now, rest = value:sub(1, i - 1), value:sub(i)
		end
		local hl = { color = STYLE_HL.color, opacity = 1, font = FONT_SEMIBOLD, bold = false, ass_size = ass_size }
		add_words(tokens, now, hl, 0, space_w)
		if rest ~= '' then
			local body = { color = STYLE_BODY.color, opacity = 1, font = FONT_MEDIUM, bold = false, ass_size = ass_size }
			add_words(tokens, rest, body, 0, space_w)
		end
	else
		local style = (first.warn == true or first.warn == 1 or warn_item(first.label, first.value))
			and STYLE_WARN or STYLE_BODY
		local body = { color = style.color, opacity = 1, font = FONT_MEDIUM, bold = false, ass_size = ass_size }
		add_words(tokens, first.value, body, 0, space_w)
	end

	for i = 2, #items do
		local it = items[i]
		local warn = it.warn == true or it.warn == 1 or warn_item(it.label, it.value)
		local dot_style = { color = STYLE_DOT.color, opacity = OPACITY_DOT, font = FONT_MEDIUM, bold = false, ass_size = ass_size }
		add_atom(tokens, '·', dot_style, dot_pad, ass_size)
		local sub_style = { color = STYLE_SUB.color, opacity = OPACITY_SUB, font = FONT_MEDIUM, bold = false, ass_size = ass_size }
		add_words(tokens, it.label, sub_style, dot_pad, space_w)
		local val_style = warn and STYLE_WARN or STYLE_BODY
		local val = { color = val_style.color, opacity = 1, font = FONT_MEDIUM, bold = false, ass_size = ass_size }
		add_words(tokens, it.value, val, space_w, space_w)
	end
	return tokens
end

-- 按宽度折行；过长的连续串（英文长文件名 / URL、CJK 长串）拆成单字 token。
local function wrap_tokens(tokens, max_w)
	local lines = {}
	local cur = {}
	local cur_w = 0

	local function push_line()
		if #cur > 0 then
			lines[#lines + 1] = cur
			cur = {}
			cur_w = 0
		end
	end

	local append_token
	append_token = function(tok, gap_override)
		local gap = gap_override
		if gap == nil then
			gap = (#cur == 0) and 0 or (tok.gap_before or 0)
		end
		if #cur == 0 then
			if tok.width > max_w + 0.01 and utf8_length(tok.text) > 1 then
				local first_char = true
				for _, char in utf8_iter(tok.text) do
					local cw = measure_char_advance(char, tok.style.font or FONT_REGULAR, tok.ass_size)
					local ct = {
						text = char, width = cw, style = tok.style, ass_size = tok.ass_size,
						gap_before = first_char and gap or 0,
					}
					if #cur > 0 and cur_w + (ct.gap_before or 0) + cw > max_w + 0.01 then
						push_line()
						ct.gap_before = 0
					end
					cur_w = cur_w + (ct.gap_before or 0) + cw
					cur[#cur + 1] = ct
					first_char = false
				end
				return
			end
			cur[#cur + 1] = { text = tok.text, width = tok.width, style = tok.style, ass_size = tok.ass_size, gap_before = gap }
			cur_w = gap + tok.width
			return
		end
		if cur_w + gap + tok.width <= max_w + 0.01 then
			cur[#cur + 1] = { text = tok.text, width = tok.width, style = tok.style, ass_size = tok.ass_size, gap_before = gap }
			cur_w = cur_w + gap + tok.width
			return
		end
		push_line()
		if tok.width > max_w + 0.01 and utf8_length(tok.text) > 1 then
			append_token(tok, 0)
		else
			cur[#cur + 1] = { text = tok.text, width = tok.width, style = tok.style, ass_size = tok.ass_size, gap_before = 0 }
			cur_w = tok.width
		end
	end

	for _, tok in ipairs(tokens) do append_token(tok, nil) end
	push_line()
	if #lines == 0 then lines[1] = {} end
	return lines
end

function Stats:new() return Class.new(self) --[[@as Stats]] end

function Stats:init()
	-- menu 是 1001，curtain 是 999；统计页在幕布之上、菜单之下，和右键菜单同时打开时两者都清楚可见
	Element.init(self, 'stats', { render_order = 1000 })
	self.data = nil
	self.page_id = nil
	self.scroll_y = 0
	self.layout = nil
	self.layout_dirty = true
	self._wheel_target = nil
	self._wheel_last_time = nil
	self._wheel_timer = mp.add_timeout(WHEEL_FRAME_INTERVAL, function() self:_wheel_tick() end)
	self._wheel_timer:kill()
	self:register_disposer(function()
		if self._wheel_timer then self._wheel_timer:kill() end
	end)
end

function Stats:get_visibility() return self.enabled and 1 or 0 end

function Stats:on_display()
	self:_cancel_wheel()
	self.layout = nil
	self.layout_dirty = true
	request_render()
end

function Stats:_cancel_wheel()
	if self._wheel_timer then self._wheel_timer:kill() end
	self._wheel_target = nil
	self._wheel_last_time = nil
end

-- 滚轮目标是 scroll_y 的最终落点；定时器每帧靠近一次并 request_render（60fps 限频）。
function Stats:_wheel_tick()
	local L = self:ensure_layout()
	local target = self._wheel_target
	if not L or target == nil then
		if self._wheel_timer then self._wheel_timer:kill() end
		self._wheel_target = nil
		return
	end
	local max_scroll = L.max_scroll or 0
	if max_scroll <= 0 then
		self:_cancel_wheel()
		if self.scroll_y ~= 0 then
			self.scroll_y = 0
			request_render()
		end
		return
	end
	target = clamp(0, target, max_scroll)
	self._wheel_target = target
	local diff = target - self.scroll_y
	if math.abs(diff) < 0.5 then
		if self.scroll_y ~= target then
			self.scroll_y = target
			request_render()
		end
		if self._wheel_timer then self._wheel_timer:kill() end
		self._wheel_target = nil
		return
	end
	local step = diff * WHEEL_EASE
	local max_step = WHEEL_MAX_STEP_LINES * L.line_h
	if step > max_step then step = max_step
	elseif step < -max_step then step = -max_step end
	if math.abs(step) > math.abs(diff) then step = diff end
	self.scroll_y = clamp(0, self.scroll_y + step, max_scroll)
	request_render()
	if self._wheel_timer then
		self._wheel_timer.timeout = WHEEL_FRAME_INTERVAL
		self._wheel_timer:resume()
	end
end

-- direction: +1 向下滚（内容上移，scroll_y 增大），-1 向上滚。
function Stats:wheel_scroll(direction)
	if self.destroyed or not self.enabled then return end
	direction = tonumber(direction)
	if not direction or direction == 0 then return end
	local L = self:ensure_layout()
	if not L then return end
	local max_scroll = L.max_scroll or 0
	if max_scroll <= 0 then return end
	local now = mp.get_time()
	local dt = self._wheel_last_time and (now - self._wheel_last_time) or math.huge
	local lines = (dt < WHEEL_FINE_INTERVAL) and WHEEL_FINE_LINES or WHEEL_NOTCH_LINES
	local base = self._wheel_target or self.scroll_y
	self._wheel_target = clamp(0, base + direction * lines * L.line_h, max_scroll)
	self._wheel_last_time = now
	-- 定时器在跑时只更新目标值，由 60fps tick 统一推进/刷新；空闲时立即开始缓动。
	if not (self._wheel_timer and self._wheel_timer:is_enabled()) then
		self:_wheel_tick()
	end
end

---@param data table {page?: string, rows: {cat?: string, items: {label?: string, value?: string, warn?: boolean}[]}[]}
function Stats:update_data(data)
	if type(data) ~= 'table' or type(data.rows) ~= 'table' then return end
	local page_id = tostring(data.page or '') .. '|' .. tostring(data.mode or '')
	if page_id ~= self.page_id then
		self.page_id = page_id
		self.scroll_y = 0
		self:_cancel_wheel()
	end
	self.data = data
	self.layout_dirty = true
	request_render()
end

function Stats:scroll_by(delta)
	delta = tonumber(delta)
	if not delta or delta == 0 then return end
	self:_cancel_wheel()
	local L = self:ensure_layout()
	if not L then return end
	local max_scroll = L.max_scroll or 0
	if max_scroll <= 0 then return end
	local target = clamp(0, self.scroll_y + delta * (L.scroll_step or 1), max_scroll)
	if target ~= self.scroll_y then
		self.scroll_y = target
		request_render()
	end
end

function Stats:ensure_layout()
	if self.layout and not self.layout_dirty then return self.layout end
	if not self.data or display.width <= 0 or display.height <= 0 then return nil end
	self.layout_dirty = false

	-- f = 统计页字号（CSS px），来自 script-opts/stats.conf 的 font_size_tiers（默认 1080:30, 2160:32, 2820:32），
	-- 作为全部 em 间距的基准；没传该字段时回落到统计页默认档位。
	local tier_spec = self.data.font_size_tiers
	if type(tier_spec) ~= 'string' or tier_spec == '' then
		tier_spec = '1080:30, 2160:32, 2820:32'
	end
	local f = tiered.size(display.height or 1080, tier_spec)
	if not f or f <= 0 then f = 30 end
	if f < 8 then f = 8 end
	local ass_size = f * ASS_FONT_SCALE
	local line_h = LINE_HEIGHT_EM * f
	local col_gap = COL_GAP_EM * f
	local group_gap = GROUP_GAP_EM * f
	local pad_x = PAD_X_EM * f
	local pad_y = PAD_Y_EM * f
	local margin = MARGIN_EM * f
	local radius = RADIUS_EM * f
	local scroll_step = math.max(1, round(line_h))

	local space_w = measure_text(' ', { font = FONT_MEDIUM }, ass_size)
	if not space_w or space_w <= 0 then space_w = f * 0.25 end

	local glass = Glass.available()
	local glass_scale = state.topbar_scale or state.scale
	local halo_blur1 = HALO_BLUR1_EM * f
	local halo_blur2 = HALO_BLUR2_EM * f
	local halo_border1 = HALO_BORDER1_EM * f
	local halo_border2 = HALO_BORDER2_EM * f

	local area_x, area_y, area_w, area_h = Glass.area()
	local max_w = math.max(1, area_w * MAX_WIDTH_RATIO)
	local max_h = math.max(1, area_h - 2 * margin)

	local rows = self.data.rows or {}

	-- 第一遍：tokenize，测量三列内容宽度
	local row_specs = {}
	local cat_w, item_w, value_w = 0, 0, 0
	local prev_cat = nil
	local cat_style = { color = COLOR_CAT, opacity = 1, font = FONT_MEDIUM, bold = false, ass_size = ass_size }
	local label_style = { color = COLOR_WHITE, opacity = OPACITY_LABEL, font = FONT_MEDIUM, bold = false, ass_size = ass_size }
	for _, row in ipairs(rows) do
		if type(row) == 'table' then
			local items = type(row.items) == 'table' and row.items or {}
			local first = items[1]
			local cat = tostring(row.cat or '')
			if cat ~= '' then
				local cw = measure_text(cat, cat_style, ass_size)
				if cw > cat_w then cat_w = cw end
			end
			local first_label = first and tostring(first.label or '') or ''
			if first_label ~= '' then
				local lw = measure_text(first_label, label_style, ass_size)
				if lw > item_w then item_w = lw end
			end
			local tokens = build_value_tokens(row, f, ass_size, space_w)
			local natural = natural_tokens_width(tokens)
			if natural > value_w then value_w = natural end
			row_specs[#row_specs + 1] = {
				cat = cat, show_cat = (cat ~= '' and cat ~= prev_cat), first_label = first_label,
				tokens = tokens,
			}
			prev_cat = cat
		end
	end

	local grid_nat = cat_w + col_gap + item_w + col_gap + value_w
	local natural_inner = grid_nat
	local natural_outer = 2 * pad_x + natural_inner
	local panel_w = math.min(max_w, natural_outer)
	local inner_w = math.max(1, panel_w - 2 * pad_x)
	local col3_w = math.max(1, inner_w - cat_w - col_gap - item_w - col_gap)

	-- 第二遍：按列宽折行并安排纵向位置（无标题行，面板顶部直接从第一行开始）
	local panel_x = area_x + margin
	local panel_y = area_y + margin
	local content_top = panel_y + pad_y
	local rows_start = content_top
	local y = rows_start
	local laid_rows = {}
	local prev_laid_cat = nil
	local row_count = 0
	for _, spec in ipairs(row_specs) do
		if prev_laid_cat ~= nil and spec.cat ~= prev_laid_cat then
			y = y + group_gap
		end
		local lines = wrap_tokens(spec.tokens, col3_w)
		local nlines = math.max(1, #lines)
		local row_height = nlines * line_h
		laid_rows[#laid_rows + 1] = {
			cat = spec.cat,
			show_cat = spec.show_cat,
			first_label = spec.first_label,
			-- 相对面板顶部的坐标（render 再叠加 panel_y - scroll_y，避免把 panel_y 算两次）
			row_top = y - panel_y,
			row_height = row_height,
			lines = lines,
		}
		y = y + row_height
		row_count = row_count + 1
		prev_laid_cat = spec.cat
	end

	local content_h
	if row_count > 0 then
		content_h = (y - panel_y) + pad_y
	else
		content_h = pad_y + pad_y
	end
	local panel_h = math.min(max_h, content_h)
	local max_scroll = math.max(0, content_h - panel_h)
	if self.scroll_y > max_scroll then self.scroll_y = max_scroll end
	if self.scroll_y < 0 then self.scroll_y = 0 end
	if self._wheel_target then
		self._wheel_target = clamp(0, self._wheel_target, max_scroll)
	end

	local col1_x = panel_x + pad_x
	local col2_x = col1_x + cat_w + col_gap
	local col3_x = col2_x + item_w + col_gap

	local layout = {
		f = f, ass_size = ass_size, line_h = line_h, col_gap = col_gap, group_gap = group_gap,
		pad_x = pad_x, pad_y = pad_y, margin = margin, radius = radius,
		cat_w = cat_w, item_w = item_w, value_w = value_w, col3_w = col3_w, inner_w = inner_w,
		space_w = space_w, scroll_step = scroll_step,
		panel_x = panel_x, panel_y = panel_y,
		panel_w = panel_w, panel_h = panel_h, content_h = content_h, max_scroll = max_scroll,
		panel_bx = panel_x + panel_w, panel_by = panel_y + panel_h,
		rows_start = rows_start, rows = laid_rows,
		col1_x = col1_x, col2_x = col2_x, col3_x = col3_x,
		col1_clip_x = col2_x - col_gap * 0.25, col2_clip_x = col3_x - col_gap * 0.25,
		glass = glass, glass_scale = glass_scale,
		halo_blur1 = halo_blur1, halo_blur2 = halo_blur2,
		halo_border1 = halo_border1, halo_border2 = halo_border2,
	}
	self.layout = layout
	return layout
end

function Stats:render()
	if not self.data then return nil end
	local L = self:ensure_layout()
	if not L then return nil end
	local ass = assdraw.ass_new()

	local px1, py1 = L.panel_x, L.panel_y
	local x1, y1 = round(px1), round(py1)
	local x2, y2 = round(px1 + L.panel_w), round(py1 + L.panel_h)
	if x2 <= x1 or y2 <= y1 then return nil end

	-- 仅当内容可滚动时，在实际底板矩形（含面板边距）内登记滚轮 zone；
	-- 位置在顶/底仍保持登记以占用滚轮、不穿透到音量/快进。
	if (L.max_scroll or 0) > 0 then
		local hitbox = { ax = x1, ay = y1, bx = x2, by = y2 }
		cursor:zone('wheel_down', hitbox, function() self:wheel_scroll(1) end)
		cursor:zone('wheel_up', hitbox, function() self:wheel_scroll(-1) end)
	end

	-- 玻璃底板：与 Menu.lua 相同的 Glass.plate 调用；经典风格在真模糊底板上再叠一层接近
	-- 预览 rgba(22,24,30,.42) 的暗罩；液态玻璃不叠暗罩，保留着色器折射/亮边。
	local glass_style = (Glass.get_style and Glass.get_style()) or 'classic'
	local glass_opts = {
		material = 'dark',
		radius = L.radius,
		fill = Glass.fill_k(config.opacity.menu),
		scale = state.menu_scale or state.scale,
		edge = math.max(0, math.min(2, config.opacity.top_bar_border / 0.5)),
		owner = self,
	}
	if glass_style ~= 'liquid' then
		-- 经典着色器本身会把背景提亮/增艳，0.55 暗罩叠加后整体亮度约为背景的 0.62 倍，
		-- 与预览 .stats.classic 的 rgba(22,24,30,.42) + backdrop-filter 观感一致。
		glass_opts.veil_alpha = 0.55
	else
		-- 2026-12-27: 仅统计页（液态风格）启用的独立底板参数，来自 script-opts/stats.conf
		-- （经 scripts/stats.lua 随 payload 传入）；stats_panel_effects=no 时不传，回到普通菜单面板。
		local sp = self.data and self.data.stats_panel
		if type(sp) == 'table' and sp.enabled ~= false then
			glass_opts.stats_panel = {
				blur_px = math.max(0, tonumber(sp.blur_em) or 0.09) * L.f,
				saturate = tonumber(sp.saturate) or 1.2,
				top = tonumber(sp.white_top) or 0.16,
				mid = tonumber(sp.white_mid) or 0.04,
				bottom = tonumber(sp.white_bottom) or 0.12,
				mid_pos = tonumber(sp.white_mid_pos) or 0.45,
			}
		end
	end
	Glass.plate(ass, x1, y1, x2, y2, 1, glass_opts)

	local clip = '\\clip(' .. x1 .. ',' .. y1 .. ',' .. x2 .. ',' .. y2 .. ')'
	local content_y0 = y1 - self.scroll_y

	local function draw_text(x, center_y, text, style, opacity)
		if text == nil or text == '' then return end
		local escaped = ass_escape(text)
		local base = {
			size = L.ass_size, font = style.font or FONT_MEDIUM,
			bold = style.bold == true, wrap = 2, clip = clip,
		}
		-- 第一层柔光（0.22f / 50%，无描边）
		local s1 = {
			size = base.size, font = base.font, bold = base.bold, wrap = base.wrap, clip = clip,
			color = '000000', border = L.halo_border1, border_color = '000000',
			blur = L.halo_blur1, opacity = { main = HALO_ALPHA1, border = HALO_ALPHA1 },
		}
		ass:txt(x, center_y, 4, escaped, s1)
		-- 第二层柔光（0.5f / 32%，无描边）
		local s2 = {
			size = base.size, font = base.font, bold = base.bold, wrap = base.wrap, clip = clip,
			color = '000000', border = L.halo_border2, border_color = '000000',
			blur = L.halo_blur2, opacity = { main = HALO_ALPHA2, border = HALO_ALPHA2 },
		}
		ass:txt(x, center_y, 4, escaped, s2)
		-- 正文
		local main = {
			size = base.size, font = base.font, bold = base.bold, wrap = base.wrap, clip = clip,
			color = style.color, opacity = opacity or style.opacity or 1,
		}
		ass:txt(x, center_y, 4, escaped, main)
	end

	local function draw_tokens_line(tokens, x, center_y)
		local cursor = x
		for _, tok in ipairs(tokens) do
			cursor = cursor + (tok.gap_before or 0)
			draw_text(cursor, center_y, tok.text, tok.style, tok.style.opacity)
			cursor = cursor + tok.width
		end
	end

	-- 三列（内容随 scroll_y 上移，clip 到面板矩形）
	for _, row in ipairs(L.rows) do
		local row_top = content_y0 + row.row_top
		local row_bottom = row_top + row.row_height
		if row_bottom >= y1 and row_top <= y2 then
			-- CSS grid 行内文字基线按行盒居中：每个行盒中心
			local first_center_y = row_top + L.line_h / 2
			if row.show_cat and row.cat ~= '' then
				draw_text(L.col1_x, first_center_y, row.cat, STYLE_CAT, 1)
			end
			if row.first_label ~= '' then
				draw_text(L.col2_x, first_center_y, row.first_label, STYLE_BODY, OPACITY_LABEL)
			end
			for li, line in ipairs(row.lines) do
				local center_y = first_center_y + (li - 1) * L.line_h
				draw_tokens_line(line, L.col3_x, center_y)
			end
		end
	end

	return ass
end

return Stats
