-- 统计页内容显示（2026-12-27，分支 stats-display）
--
-- scripts/stats.lua 只负责采集 mpv 属性和处理按键，整理成三列（分类 / 项 / 值）的
-- JSON 后经 script-message 发到 ui_glass，由这个元素用菜单同款风格画出来：
--   · 底板走 lib/glass 的 Glass.plate（经典 / 液态玻璃都跟随全局风格）；
--   · 字体 / 字号分档 / 光晕 / 行高取 Menu.lua 的同一套参数；
--   · 三列：分类青色 #5fd8f2（每组只在首行显示），项中文标签白色，值白色；
--     合并行后面的项写成「· 标签 值」（dot 0.6、标签 0.82）；
--     当前刷新率（括号前）用更亮的青色 #a8f1ff 加粗；丢帧等异常值橙色 #ff9f43；
--   · 值过长按宽度换行；面板超高时可上下滚动（整页内容滚动，标题在顶部）。

local Element = require('elements/Element')
local Glass = require('lib/glass')

-- ASS 的颜色是 BGR 顺序（lib/ass.lua 的 \1c&HBBGGRR&）：
--   #5fd8f2 -> f2d85f, #a8f1ff -> fff1a8, #ff9f43 -> 439fff
local COLOR_WHITE = 'ffffff'
local COLOR_CAT = 'f2d85f'
local COLOR_HL = 'fff1a8'
local COLOR_WARN = '439fff'

local OPACITY_ITEM = 0.95
local OPACITY_SUB = 0.82
local OPACITY_DOT = 0.6

local DOT_PAD_EM = 0.12
local COL_GAP_EM = 1.1
local LINE_HEIGHT_EM = 1.62
local GROUP_GAP_EM = 0.75
local BODY_FONT_RATIO = 0.48

---@class Stats : Element
local Stats = class(Element)

function Stats:new() return Class.new(self) --[[@as Stats]] end

function Stats:init()
	-- menu 是 1001，curtain 是 999；统计页在幕布之上、菜单之下，和右键菜单同时打开时两者都清楚可见
	Element.init(self, 'stats', {render_order = 1000})
	self.data = nil
	self.page_id = nil
	self.scroll_y = 0
	self.stable_w = nil
	self.layout = nil
	self.layout_dirty = true
end

function Stats:get_visibility() return self.enabled and 1 or 0 end

function Stats:on_display()
	-- 窗口尺寸 / 档位变了：重新按当前窗口算面板宽度
	self.stable_w = nil
	self.layout = nil
	self.layout_dirty = true
	request_render()
end

---@param data table {page?: string, title?: string, rows: {cat?: string, items: {label?: string, value?: string, warn?: boolean}[]}[]}
function Stats:update_data(data)
	if type(data) ~= 'table' or type(data.rows) ~= 'table' then return end
	local page_id = tostring(data.page or data.title or '') .. '|' .. tostring(data.mode or '')
	if page_id ~= self.page_id then
		self.page_id = page_id
		self.scroll_y = 0
		self.stable_w = nil
	end
	self.data = data
	self.layout_dirty = true
	request_render()
end

function Stats:scroll_by(delta)
	delta = tonumber(delta)
	if not delta or delta == 0 then return end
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

-- 把一段纯文本按空格拆成 token；和 run 结构一起组成可换行的行内片段。
local function add_text_tokens(tokens, text, style, font_size, space_w, gap_before, gap_after, started)
	local first = true
	local had_any = false
	for word in tostring(text):gmatch('%S+') do
		local gap = first and (gap_before or 0) or space_w
		if first and started and started.has_tokens and gap_before == nil then
			-- 同一 run 内连续调用（不会发生），保留兜底
		end
		local width = text_width(word, {size = font_size, bold = style.bold == true})
		tokens[#tokens + 1] = {
			text = word, width = width, color = style.color, opacity = style.opacity,
			bold = style.bold, gap_before = gap, gap_after = 0,
		}
		first = false
		had_any = true
		if started then started.has_tokens = true end
	end
	if had_any then
		-- gap_after 挂在最后一个 token 上，换行时自然丢掉
		tokens[#tokens].gap_after = gap_after or 0
	elseif gap_before or gap_after then
		-- 纯空白 run：保留成占位间距（正常情况下不会出现）
		tokens[#tokens + 1] = {
			text = '', width = 0, color = style.color, opacity = style.opacity, bold = style.bold,
			gap_before = gap_before or 0, gap_after = gap_after or 0, empty = true,
		}
	end
end

local function warn_item(label, value)
	return type(label) == 'string' and label:find('丢帧', 1, true) ~= nil
		and tostring(value) ~= '0'
end

local function build_value_runs(row, font_size, space_w)
	local items = row.items or {}
	local runs = {}
	local first = items[1]
	if not first then return runs end
	local function push(text, color, opacity, bold, gap_before, gap_after)
		if text == nil or text == '' then return end
		runs[#runs + 1] = {
			text = tostring(text), color = color or COLOR_WHITE, opacity = opacity or 1,
			bold = bold, gap_before = gap_before, gap_after = gap_after,
		}
	end
	if first.label == '刷新率' then
		local value = tostring(first.value or '')
		local i = value:find('(', 1, true)
		if i and i > 1 then
			push(value:sub(1, i - 1), COLOR_HL, 1, true)
			push(value:sub(i), COLOR_WHITE, 1)
		else
			push(value, COLOR_HL, 1, true)
		end
	else
		local warn = first.warn == true or first.warn == 1 or warn_item(first.label, first.value)
		push(first.value, warn and COLOR_WARN or COLOR_WHITE, 1)
	end

	local dot_pad = round(font_size * DOT_PAD_EM)
	for i = 2, #items do
		local it = items[i]
		local warn = it.warn == true or it.warn == 1 or warn_item(it.label, it.value)
		push('·', COLOR_WHITE, OPACITY_DOT, nil, dot_pad, dot_pad)
		push(it.label, COLOR_WHITE, OPACITY_SUB, nil, nil, space_w)
		push(it.value, warn and COLOR_WARN or COLOR_WHITE, 1)
	end
	return runs
end

local function runs_to_tokens(runs, font_size, space_w)
	local tokens = {}
	local state = {has_tokens = false}
	for _, run in ipairs(runs) do
		local style = {
			color = run.color or COLOR_WHITE,
			opacity = run.opacity or 1,
			bold = run.bold == true,
		}
		local before = #tokens
		local started = {has_tokens = state.has_tokens}
		add_text_tokens(tokens, run.text, style, font_size, space_w,
			run.gap_before, run.gap_after, started)
		-- add_text_tokens 内第一个词用的是 gap_before；后续词之间自动用 space_w
		state.has_tokens = #tokens > before or state.has_tokens
	end
	return tokens
end

local function natural_token_width(tokens)
	local total = 0
	local prev = nil
	for _, tok in ipairs(tokens) do
		if prev then
			total = total + (prev.gap_after or 0) + (tok.gap_before or 0)
		else
			total = total + (tok.gap_before or 0)
		end
		total = total + tok.width
		prev = tok
	end
	return total
end

-- 按宽度折行；过长的连续串（英文长文件名 / URL、CJK 长串）拆成单字 token。
local function wrap_tokens(tokens, max_w, font_size)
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
	append_token = function(tok)
		if #cur == 0 then
			local gap = tok.gap_before or 0
			if tok.width > max_w + 0.01 and #tok.text > 1 then
				local chars = {}
				for _, char in utf8_iter(tok.text) do
					chars[#chars + 1] = char
				end
				for ci, char in ipairs(chars) do
					local cw = text_width(char, {size = font_size, bold = tok.bold == true})
					local ct = {
						text = char, width = cw, color = tok.color, opacity = tok.opacity, bold = tok.bold,
						gap_before = (ci == 1) and gap or 0, gap_after = 0,
					}
					if #cur > 0 and cur_w + (cur[#cur].gap_after or 0) + (ct.gap_before or 0) + cw > max_w + 0.01 then
						push_line()
						ct.gap_before = 0
					end
					if #cur == 0 then
						cur_w = (ct.gap_before or 0) + cw
					else
						cur_w = cur_w + (cur[#cur].gap_after or 0) + (ct.gap_before or 0) + cw
					end
					cur[#cur + 1] = ct
				end
				if #cur > 0 then cur[#cur].gap_after = tok.gap_after or 0 end
				return
			end
			cur[#cur + 1] = tok
			cur_w = gap + tok.width
			return
		end
		local prev = cur[#cur]
		local gap = (prev.gap_after or 0) + (tok.gap_before or 0)
		if cur_w + gap + tok.width <= max_w + 0.01 then
			cur[#cur + 1] = tok
			cur_w = cur_w + gap + tok.width
		else
			push_line()
			append_token(tok)
		end
	end

	for _, tok in ipairs(tokens) do append_token(tok) end
	push_line()
	if #lines == 0 then lines[1] = {} end
	return lines
end

function Stats:make_space_width(font_size)
	local base = text_width('aa', {size = font_size, bold = false})
	local spaced = text_width('a a', {size = font_size, bold = false})
	local space_w = spaced - base
	if not space_w or space_w <= 0 then space_w = font_size * 0.28 end
	return space_w
end

function Stats:ensure_layout()
	if self.layout and not self.layout_dirty then return self.layout end
	if not self.data or display.width <= 0 or display.height <= 0 then return nil end
	self.layout_dirty = false

	local scale = state.menu_scale or state.scale
	local item_height = round(options.menu_item_height * scale)
	local item_spacing = 1
	local scroll_step = item_height + item_spacing
	local separator_size = round(1 * scale)
	local padding = round(options.menu_padding * scale)
	local font_size = round(item_height * BODY_FONT_RATIO * options.font_scale)
	local item_padding = round((item_height - font_size) * 0.6)
	local pad_x = padding + item_padding
	local col_gap = round(font_size * COL_GAP_EM)
	local line_h = round(font_size * LINE_HEIGHT_EM)
	local group_gap = round(font_size * GROUP_GAP_EM)
	local title_base_h = scroll_step + separator_size + 1
	local text_safety = math.max(2, round(font_size * 0.08))

	local glass = Glass.available()
	local glass_scale = state.topbar_scale or state.scale
	local halo = 1.6 * glass_scale
	local halo_blur = 2.0 * glass_scale
	local glass_radius = round(10 * glass_scale)

	local space_w = self:make_space_width(font_size)

	local area_x, area_y, area_w, area_h = Glass.area()
	local margin = math.max(1, round(0.011 * area_w))
	local max_w = math.max(1, area_w - 2 * margin)
	local max_h = math.max(1, area_h - 2 * margin)

	local rows = self.data.rows or {}
	local title = tostring(self.data.title or '')

	-- 第一遍：tokenize，测量列宽 / 自然面板宽
	local row_specs = {}
	local cat_w, item_w, value_w = 0, 0, 0
	local prev_cat = nil
	for _, row in ipairs(rows) do
		if type(row) == 'table' then
			local items = type(row.items) == 'table' and row.items or {}
			local first = items[1]
			local cat = tostring(row.cat or '')
			if cat ~= '' then
				local cw = text_width(cat, {size = font_size, bold = false})
				if cw > cat_w then cat_w = cw end
			end
			local first_label = first and tostring(first.label or '') or ''
			if first_label ~= '' then
				local lw = text_width(first_label, {size = font_size, bold = false})
				if lw > item_w then item_w = lw end
			end
			local runs = build_value_runs(row, font_size, space_w)
			local tokens = runs_to_tokens(runs, font_size, space_w)
			local natural = natural_token_width(tokens)
			if natural > value_w then value_w = natural end
			row_specs[#row_specs + 1] = {
				cat = cat, show_cat = (cat ~= '' and cat ~= prev_cat), first_label = first_label,
				tokens = tokens,
			}
			prev_cat = cat
		end
	end
	if cat_w > 0 then cat_w = cat_w + text_safety end
	if item_w > 0 then item_w = item_w + text_safety end
	if value_w > 0 then value_w = value_w + text_safety end

	local title_style = {color = COLOR_WHITE, opacity = 1, bold = true}
	local title_tokens = {}
	if title ~= '' then
		local started = {has_tokens = true}
		add_text_tokens(title_tokens, title, title_style, font_size, space_w, nil, nil, started)
	end
	local title_nat_w = natural_token_width(title_tokens) + text_safety

	local natural_inner_w = math.max(
		cat_w + col_gap + item_w + col_gap + value_w,
		title_nat_w
	)
	local natural_outer_w = 2 * pad_x + natural_inner_w

	local panel_w
	if self.stable_w then
		panel_w = math.min(self.stable_w, max_w)
	else
		panel_w = math.min(max_w, natural_outer_w)
		self.stable_w = panel_w
	end
	local inner_w = math.max(1, panel_w - 2 * pad_x)
	local col3_w = math.max(1, inner_w - cat_w - col_gap - item_w - col_gap)

	-- 标题行
	local title_lines = wrap_tokens(title_tokens, inner_w, font_size)
	local title_h = title_base_h + math.max(0, #title_lines - 1) * line_h

	-- 第二遍：按列宽折行并安排纵向位置
	local content_top = padding -- 面板上沿到标题上沿
	local rows_start = content_top + title_h
	local y = rows_start
	local laid_rows = {}
	local last_row_ay = rows_start
	local row_count = 0
	local prev_laid_cat = nil
	for _, spec in ipairs(row_specs) do
		if prev_laid_cat ~= nil then
			if spec.cat ~= prev_laid_cat then
				y = y + group_gap
			else
				y = y + item_spacing
			end
		end
		local lines = wrap_tokens(spec.tokens, col3_w, font_size)
		local nlines = math.max(1, #lines)
		local row_height = item_height + (nlines - 1) * line_h
		local laid = {
			cat = spec.cat,
			show_cat = spec.show_cat,
			first_label = spec.first_label,
			row_ay = y,
			row_height = row_height,
			lines = lines,
		}
		laid_rows[#laid_rows + 1] = laid
		last_row_ay = y + row_height
		y = last_row_ay
		row_count = row_count + 1
		prev_laid_cat = spec.cat
	end
	local content_h = (row_count > 0 and last_row_ay or (padding + title_h)) + padding
	local panel_h = math.min(max_h, content_h)
	local max_scroll = math.max(0, content_h - panel_h)
	if self.scroll_y > max_scroll then self.scroll_y = max_scroll end
	if self.scroll_y < 0 then self.scroll_y = 0 end

	local panel_ax = area_x + margin
	local panel_ay = area_y + margin
	local layout = {
		scale = scale, item_height = item_height, scroll_step = scroll_step,
		font_size = font_size, padding = padding, pad_x = pad_x,
		item_padding = item_padding, col_gap = col_gap, line_h = line_h,
		group_gap = group_gap, space_w = space_w,
		title_base_h = title_base_h, title_h = title_h, title_lines = title_lines,
		cat_w = cat_w, item_w = item_w, col3_w = col3_w,
		panel_w = panel_w, panel_h = panel_h, content_h = content_h, max_scroll = max_scroll,
		panel_ax = panel_ax, panel_ay = panel_ay,
		panel_bx = panel_ax + panel_w, panel_by = panel_ay + panel_h,
		rows_start = rows_start, rows = laid_rows,
		glass = glass, halo = halo, halo_blur = halo_blur, glass_radius = glass_radius,
	}
	self.layout = layout
	return layout
end

function Stats:render()
	if not self.data then return nil end
	local L = self:ensure_layout()
	if not L then return nil end
	local ass = assdraw.ass_new()
	local x1, y1 = round(L.panel_ax), round(L.panel_ay)
	local x2, y2 = round(L.panel_bx), round(L.panel_by)
	local clip = '\\clip(' .. x1 .. ',' .. y1 .. ',' .. x2 .. ',' .. y2 .. ')'

	-- 玻璃底板：与 Menu.lua 完全相同的一套参数
	local glass_opts = {
		material = 'dark',
		radius = L.glass_radius,
		fill = Glass.fill_k(config.opacity.menu),
		scale = state.menu_scale or state.scale,
		edge = math.max(0, math.min(2, config.opacity.top_bar_border / 0.5)),
		owner = self,
	}
	Glass.plate(ass, x1, y1, x2, y2, 1, glass_opts)

	local function with_halo(opts, opacity)
		if not L.glass then
			opts.opacity = opacity
			return opts
		end
		opts.border, opts.border_color, opts.blur = L.halo, '000000', L.halo_blur
		opts.opacity = {main = opacity, border = opacity * 0.6}
		return opts
	end

	local text_x = x1 + L.pad_x
	local text_right_clip = clip
	local scroll_y = self.scroll_y
	local font_size = L.font_size

	local function draw_token(tok, x, center_y)
		if tok.empty or tok.text == '' then return end
		local opts = {
			size = font_size,
			color = tok.color,
			bold = tok.bold == true or nil,
			wrap = 2,
			clip = text_right_clip,
		}
		ass:txt(x, center_y, 4, ass_escape(tok.text), with_halo(opts, tok.opacity or 1))
	end

	local function draw_tokens_line(tokens, x, center_y)
		local cursor = x
		local prev = nil
		for _, tok in ipairs(tokens) do
			local gap
			if prev then
				gap = (prev.gap_after or 0) + (tok.gap_before or 0)
			else
				gap = tok.gap_before or 0
			end
			cursor = cursor + gap
			draw_token(tok, cursor, center_y)
			cursor = cursor + tok.width
			prev = tok
		end
	end

	-- 标题（随整页一起滚动，和网页预览的 .stats 滚动容器一致）
	local content_y0 = y1 - scroll_y
	local title_top = content_y0 + L.padding
	local title_center_first = title_top + L.title_base_h / 2
	for li, line in ipairs(L.title_lines) do
		local center_y = title_center_first + (li - 1) * L.line_h
		if center_y + L.line_h >= y1 and center_y - L.line_h <= y2 then
			draw_tokens_line(line, text_x, center_y)
		end
	end

	-- 三列
	local col1_x = text_x
	local col2_x = col1_x + L.cat_w + L.col_gap
	local col3_x = col2_x + L.item_w + L.col_gap
	for _, row in ipairs(L.rows) do
		local row_top = content_y0 + row.row_ay
		local row_bottom = row_top + row.row_height
		if row_bottom >= y1 and row_top <= y2 then
			local first_center_y = row_top + L.item_height / 2
			if row.show_cat and row.cat ~= '' then
				local opts = {
					size = font_size, color = COLOR_CAT, bold = nil, wrap = 2, clip = clip,
				}
				ass:txt(col1_x, first_center_y, 4, ass_escape(row.cat), with_halo(opts, 1))
			end
			if row.first_label ~= '' then
				local opts = {
					size = font_size, color = COLOR_WHITE, bold = nil, wrap = 2, clip = clip,
				}
				ass:txt(col2_x, first_center_y, 4, ass_escape(row.first_label),
					with_halo(opts, OPACITY_ITEM))
			end
			for li, line in ipairs(row.lines) do
				local center_y = first_center_y + (li - 1) * L.line_h
				draw_tokens_line(line, col3_x, center_y)
			end
		end
	end

	return ass
end

return Stats
