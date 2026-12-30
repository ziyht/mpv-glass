--[[ uosc | https://github.com/tomasklaen/uosc ]]
local ui_glass_version = '5.13.0'

mp.commandv('script-message', 'ui_glass-version', ui_glass_version)
-- 维护通道: script-message-to ui_glass dump-state → 打印内部缩放/尺寸状态到日志
mp.register_script_message('dump-ui', function(path)
	state._ui_dump_request = path and path ~= '' and path or '/tmp/ui_glass_ui_ass.txt'
	request_render()
end)
mp.register_script_message('dump-state', function()
	local osd_w, osd_h = mp.get_osd_size()
	msg.info(string.format(
		'UOSC_STATE scale=%.3f menu=%.3f topbar=%.3f controls=%.3f timeline=%.3f volume=%.3f speed=%s fhdr_font=%s radius=%s hidpi=%s fullormaxed=%s osd=%sx%s logic=%sx%s window_factor=%.3f top_title=%s top_icon=%s top_playlist=%s',
		state.scale, state.menu_scale, state.topbar_scale, state.controls_scale, state.timeline_scale, state.volume_scale,
		tostring(state.speed_scale), tostring(state.fhdr_font_size), tostring(state.radius), tostring(state.hidpi_scale),
		tostring(state.fullormaxed), tostring(osd_w), tostring(osd_h),
		tostring(round(osd_w / (state.hidpi_scale or 1))), tostring(round(osd_h / (state.hidpi_scale or 1))),
		math.max(0.75, (osd_h or 0) / 1080),
		tostring(state.topbar_title_scale), tostring(state.topbar_icon_scale), tostring(state.topbar_playlist_scale)
		))
	-- 各元素档位落点：值(pt) + [命中档 | 档间进度 | floor | above]
	local rows = {}
	for _, e in ipairs({
		{'top_bar', options.top_bar_size_tiers}, {'menu', options.menu_font_size_tiers},
		{'controls', options.controls_size_tiers}, {'speed', options.speed_slider_size_tiers},
		{'fhdr', options.fhdr_font_size_tiers}, {'volume', options.volume_size_tiers},
		{'timeline', options.timeline_size_tiers},
		{'tb_title', options.top_bar_title_size_tiers}, {'tb_icon', options.top_bar_icon_size_tiers},
		{'tb_playlist', options.top_bar_playlist_size_tiers},
		}) do
		rows[#rows + 1] = e[1] .. '=' .. tiered.describe(osd_h, e[2]) .. ' (' .. e[2] .. ')'
	end
	msg.info('UOSC_TIERS ' .. table.concat(rows, ' | '))
end)

mp.set_property('osc', 'no')

assdraw = require('mp.assdraw')
opt = require('mp.options')
utils = require('mp.utils')
msg = require('mp.msg')
osd = mp.create_osd_overlay('ass-events')
QUARTER_PI_SIN = math.sin(math.pi / 4)

require('lib/std')
-- 2026-12-11: 分档大小函数 ~~/lua-modules/tiered.lua（与 scripts/tiered_osd.lua 共用同一份）；显式加搜索路径，不依赖 mpv 默认 package.path
do
	local lib_dir = mp.command_native({'expand-path', '~~/lua-modules'})
	if type(lib_dir) == 'string' then package.path = lib_dir .. '/?.lua;' .. package.path end
end
tiered = require('tiered')

--[[ OPTIONS ]]

defaults = {
	timeline_style = 'line',
	timeline_line_width = 2,
	timeline_size = 40,
	progress = 'windowed',
	progress_size = 2,
	progress_line_width = 20,
	timeline_persistency = '',
	timeline_border = 1,
	timeline_step = '5',
	timeline_cache = true,
	timeline_heatmap = 'overlay',
	timeline_mbtn_right = '',

	controls =
	'menu,gap,<video,audio>subtitles,<has_many_audio>audio,<has_many_video>video,<has_many_edition>editions,<stream>stream-quality,gap,space,<video,audio>speed,space,shuffle,loop-playlist,loop-file,gap,prev,items,next,gap,fullscreen',
	controls_size = 32,
	controls_margin = 8,
	controls_spacing = 2,
	controls_persistency = '',

	volume = 'right',
	volume_size = 40,
	volume_persistency = '',
	volume_border = 1,
	volume_step = 1,

	speed_persistency = '',
	speed_step = 0.1,
	speed_step_is_factor = false,

	menu_item_height = 36,
	-- 分档大小（2026-12-11）：每个元素一张档位表 `画面物理高:值`，逗号分隔，档数不限，如 `1080:40, 2160:30, 2820:36`
	-- 值 = 该档的最终大小(pt，按 hidpi=2)；两档之间线性过渡，最低档以下随窗口缩小(0.75 封底)，最高档以上固定。
	-- 留空 = 原规则（基准值 × 窗口线性缩放）。实现见 ~~/lua-modules/tiered.lua
	menu_font_size_tiers = '', -- 列表字号
	controls_size_tiers = '', -- 控件按钮行高
	speed_slider_size_tiers = '', -- 速度 / 补帧速度滑块高度
	fhdr_font_size_tiers = '', -- FHDR 按钮文字
	volume_size_tiers = '', -- 音量条宽度
	timeline_size_tiers = '', -- 时间轴高度
	top_bar_size_tiers = '', -- 标题栏高度
	top_bar_title_size_tiers = '', -- 标题栏标题字号
	top_bar_icon_size_tiers = '', -- 标题栏窗口按钮图标
	top_bar_playlist_size_tiers = '', -- 标题栏播放列表位置标记（2/2）字号
	menu_min_width = 120,
	menu_padding = 4,
	menu_type_to_search = true,

	top_bar = 'no-border',
	top_bar_size = 40,
	top_bar_persistency = '',
	top_bar_controls = 'right',
	top_bar_title = 'yes',
	top_bar_alt_title = '',
	top_bar_alt_title_place = 'below',
	top_bar_flash_on = 'video,audio',

	window_border_size = 1,

	autoload = false,
	shuffle = false,

	scale = 1,
	scale_fullscreen = 1.3,
	font_scale = 1,
	text_border = 1.2,
	border_radius = 4,
	color = '',
	opacity = '',
	animation_duration = 100,
	-- 2026-12-26: 液态玻璃风格（classic = 现有外观；liquid = 边缘折射/色散/高光 + 相邻底板融合）与自动压暗底色
	['glass-style'] = 'classic',
	['glass-auto-dim'] = 'auto', -- 2026-12-26: auto = 默认关（液态风格与参考项目一致不压暗，保证透光率）；yes 才压暗；no = 关
	refine = '',
	flash_duration = 1000,
	proximity_in = 40,
	proximity_out = 120,
	total_time = false, -- deprecated by below
	destination_time = 'playtime-remaining',
	time_precision = 0,
	font_bold = false,
	autohide = false,
	buffered_time_threshold = 60,
	pause_indicator = 'flash',
	stream_quality_options = '4320,2160,1440,1080,720,480,360,240,144',
	video_types =
	'3g2,3gp,asf,avi,f4v,flv,h264,h265,m2ts,m4v,mkv,mov,mp4,mp4v,mpeg,mpg,ogm,ogv,rm,rmvb,ts,vob,webm,wmv,y4m',
	audio_types =
	'aac,ac3,aiff,ape,au,cue,dsf,dts,flac,m4a,mid,midi,mka,mp3,mp4a,oga,ogg,opus,spx,tak,tta,wav,weba,wma,wv',
	image_types = 'apng,avif,bmp,gif,j2k,jp2,jfif,jpeg,jpg,jxl,mj2,png,svg,tga,tif,tiff,webp',
	subtitle_types = 'aqt,ass,gsub,idx,jss,lrc,mks,pgs,pjs,psb,rt,sbv,slt,smi,sub,sup,srt,ssa,ssf,ttxt,txt,usf,vt,vtt',
	playlist_types = 'm3u,m3u8,pls,url,cue',
	load_types = 'video,audio,image',
	default_directory = '~/',
	show_hidden_files = false,
	use_trash = false,
	adjust_osd_margins = true,
	chapter_ranges = 'openings:30abf964,endings:30abf964,ads:c54e4e80',
	chapter_range_patterns = 'openings:オープニング;endings:エンディング',
	languages = 'slang,en',
	subtitles_directory = '~~/subtitles',
	disable_elements = '',
}
options = table_copy(defaults)
function handle_options(changed_options)
	if changed_options.time_precision then
		timestamp_zero_rep_clear_cache()
	end
	update_config()
	update_human_times()
	Manager:disable('user', options.disable_elements)
	Elements:trigger('options')
	Elements:update_proximities()
	request_render()
end
opt.read_options(options, 'ui_glass', handle_options)
-- Normalize values
-- 2026-12-26: 玻璃风格设置（运行态持久化到 script-opts/ui_glass.state，覆盖 conf 默认值；conf 只放默认值）
-- 2026-12-27: 同一文件也保存字幕菜单改过的项（键 = mpv 属性名，只含菜单涉及的属性）
local function normalize_glass_style(v) return v == 'liquid' and 'liquid' or 'classic' end
local function normalize_glass_auto_dim(v)
	return (v == 'yes' or v == 'no') and v or 'auto'
end
options['glass-style'] = normalize_glass_style(options['glass-style'])
options['glass-auto-dim'] = normalize_glass_auto_dim(options['glass-auto-dim'])
local GLASS_STATE_PATH = mp.command_native({'expand-path', '~~/script-opts/ui_glass.state'})
local ui_state = {}
do
	local f = io.open(GLASS_STATE_PATH, 'r')
	if f then
		for line in f:lines() do
			local k, v = line:match('^%s*([%w_%-]+)%s*=%s*(.-)%s*$')
			if k then ui_state[k] = v end
		end
		f:close()
	end
end
local glass_settings = {
	style = normalize_glass_style(ui_state.glass_style or options['glass-style']),
	auto_dim = normalize_glass_auto_dim(ui_state.glass_auto_dim or options['glass-auto-dim']),
}
local SUB_STATE_KEYS = {} -- 字幕菜单持久化的属性名（见下方字幕设置）
local function save_ui_state()
	local f = io.open(GLASS_STATE_PATH, 'w')
	if f then
		local lines = {
			'glass_style=' .. glass_settings.style,
			'glass_auto_dim=' .. glass_settings.auto_dim,
		}
		for _, k in ipairs(SUB_STATE_KEYS) do
			if ui_state[k] then lines[#lines + 1] = k .. '=' .. ui_state[k] end
		end
		f:write(table.concat(lines, '\n') .. '\n')
		f:close()
	end
end
options.proximity_out = math.max(options.proximity_out, options.proximity_in + 1)
if options.chapter_ranges:sub(1, 4) == '^op|' then options.chapter_ranges = defaults.chapter_ranges end
if options.total_time and options.destination_time == 'playtime-remaining' then
	msg.warn('`total_time` is deprecated. Use `destination_time` instead.')
	options.destination_time = 'total'
elseif not itable_index_of({'total', 'playtime-remaining', 'time-remaining'}, options.destination_time) then
	options.destination_time = 'playtime-remaining'
end
if not itable_index_of({'left', 'right'}, options.top_bar_controls) then
	options.top_bar_controls = options.top_bar_controls == 'yes' and 'right' or nil
end

--[[ INTERNATIONALIZATION ]]
local intl = require('lib/intl')
t = intl.t
require('lib/char_conv')
fzy = require('lib/fzy')

--[[ CONFIG ]]
local config_defaults = {
	color = {
		foreground = serialize_rgba('ffffff').color,
		foreground_text = serialize_rgba('000000').color,
		background = serialize_rgba('000000').color,
		background_text = serialize_rgba('ffffff').color,
		window_border = serialize_rgba('000000').color,
		curtain = serialize_rgba('111111').color,
		success = serialize_rgba('a5e075').color,
		error = serialize_rgba('ff616e').color,
		match = serialize_rgba('69c5ff').color,
		heatmap = serialize_rgba('00adee').color,
	},
	opacity = {
		timeline = 0.9,
		position = 1,
		chapters = 0.8,
		slider = 0.9,
		slider_gauge = 1,
		controls = 0,
		speed = 0.6,
		menu = 1,
		submenu = 0.4,
		border = 1,
		title = 1,
		tooltip = 1,
		thumbnail = 1,
		curtain = 0.8,
		idle_indicator = 0.8,
		audio_indicator = 0.5,
		buffering_indicator = 0.3,
		playlist_position = 0.8,
		top_bar_buttons = 0, -- 标题栏窗口按钮未悬停时的底板（0 = 仅悬停时出现，原行为）
		top_bar_border = 0, -- 标题栏各底板的细亮边（0 = 不画，原行为）
		heatmap = 0.4,
	},
}
config = {
	version = ui_glass_version,
	open_subtitles_api_key = 'b0rd16N0bp7DETMpO4pYZwIqmQkZbYQr',
	open_subtitles_agent = 'ui_glass v' .. ui_glass_version,
	-- sets max rendering frequency in case the
	-- native rendering frequency could not be detected
	render_delay = 1 / 60,
	font = mp.get_property('options/osd-font'),
	osd_margin_x = mp.get_property('osd-margin-x'),
	osd_margin_y = mp.get_property('osd-margin-y'),
	osd_alignment_x = mp.get_property('osd-align-x'),
	osd_alignment_y = mp.get_property('osd-align-y'),
	refine = create_set(comma_split(options.refine)),
	types = {
		video = comma_split(options.video_types),
		audio = comma_split(options.audio_types),
		image = comma_split(options.image_types),
		subtitle = comma_split(options.subtitle_types),
		playlist = comma_split(options.playlist_types),
		media = comma_split(options.video_types
			.. ',' .. options.audio_types
			.. ',' .. options.image_types
			.. ',' .. options.playlist_types),
		load = {}, -- populated by update_load_types() below
	},
	stream_quality_options = comma_split(options.stream_quality_options),
	top_bar_flash_on = comma_split(options.top_bar_flash_on),
	chapter_ranges = (function()
		---@type table<string, string[]> Alternative patterns.
		local alt_patterns = {}
		if options.chapter_range_patterns and options.chapter_range_patterns ~= '' then
			for _, definition in ipairs(split(options.chapter_range_patterns, ';+ *')) do
				local name_patterns = split(definition, ' *:')
				local name, patterns = name_patterns[1], name_patterns[2]
				if name and patterns then alt_patterns[name] = split(patterns, ',') end
			end
		end

		---@type table<string, {color: string; opacity: number; patterns?: string[]}>
		local ranges = {}
		if options.chapter_ranges and options.chapter_ranges ~= '' then
			for _, definition in ipairs(split(options.chapter_ranges, ' *,+ *')) do
				local name_color = split(definition, ' *:+ *')
				local name, color = name_color[1], name_color[2]
				if name and color
					and name:match('^[a-zA-Z0-9_]+$') and color:match('^[a-fA-F0-9]+$')
					and (#color == 6 or #color == 8) then
					local range = serialize_rgba(name_color[2])
					range.patterns = alt_patterns[name]
					ranges[name_color[1]] = range
				end
			end
		end
		return ranges
	end)(),
	color = table_copy(config_defaults.color),
	opacity = table_copy(config_defaults.opacity),
	cursor_leave_fadeout_elements = {'timeline', 'volume', 'top_bar', 'controls'},
	timeline_step = 5,
	timeline_step_flag = '',
}

function update_load_types()
	local extensions = {}
	local types = create_set(comma_split(options.load_types:lower()))

	if types.same then
		types.same = nil
		if state and state.type then types[state.type] = true end
	end

	for _, name in ipairs(table_keys(types)) do
		local type_extensions = config.types[name]
		if type(type_extensions) == 'table' then
			itable_append(extensions, type_extensions)
		else
			msg.warn('Unknown load type: ' .. name)
		end
	end

	config.types.load = extensions
end

-- Updates config with values dependent on options
function update_config()
	-- Required environment config
	if options.autoload then
		mp.commandv('set', 'keep-open', 'yes')
		mp.commandv('set', 'keep-open-pause', 'no')
	end

	-- Adds `{element}_persistency` config properties with forced visibility states (e.g.: `{paused = true}`)
	for _, name in ipairs({'timeline', 'controls', 'volume', 'top_bar', 'speed'}) do
		local option_name = name .. '_persistency'
		local value, flags = options[option_name], {}
		if type(value) == 'string' then
			for _, state in ipairs(comma_split(value)) do flags[state] = true end
		end
		config[option_name] = flags
	end

	-- Opacity
	config.opacity = table_assign({}, config_defaults.opacity, serialize_key_value_list(options.opacity,
		function(value, key)
			return clamp(0, tonumber(value) or config.opacity[key], 1)
		end
	))
	-- 2026-12-29: 「界面」菜单里用滑动条调过的透明度（存在 ui_glass.state 的 ui_trans_<项>；0 = 不透明，1 = 完全透明）
	if UI_GLASS then
		local conf_opacity = table_assign({}, config.opacity) -- conf 里的值
		local liquid = package.loaded['lib/glass'].get_style() == 'liquid'
		for _, key in ipairs(UI_OPACITY_ORDER) do
			-- 液态风格下透明度到 UI_GLASS（50%，完整的玻璃）为止，经典风格下最多到 UI_GLASS_MAX
			local t = math.min(tonumber(ui_state['ui_trans_' .. key]) or UI_GLASS, liquid and UI_GLASS or UI_GLASS_MAX)
			if t then
				local ratio = clamp(0, (1 - t) / (1 - UI_GLASS), 1 / (1 - UI_GLASS)) -- 默认透明度时为 1，往不透明调最大到 2
				local follows = {key}
				if key == 'slider' then follows = {key, 'slider_gauge', 'speed'} -- 音量条、音量刻度、速度条
				elseif key == 'menu' then follows = {key, 'top_bar_buttons', 'title', 'playlist_position'} end -- 标题栏跟着菜单走（窗口按钮、标题胶囊、播放列表标记）
				for _, k in ipairs(follows) do
					-- 液态风格的玻璃底板（菜单、标题栏各项）：变不透明由着色器往底板里掺纯色，颜色深浅不变，所以不动填充值；
					--   其它（时间轴、音量与速度，以及经典风格的底板）按比例加深填充
					if not (UI_GLASS_KEYS[k] and liquid) then
						config.opacity[k] = clamp(0, (conf_opacity[k] or 0) * ratio, 1)
					end
				end
			end
		end
	end

	-- Color
	config.color = table_assign({}, config_defaults.color, serialize_key_value_list(options.color, function(value)
		return serialize_rgba(value).color
	end))

	-- Global color shorthands
	fg, bg = config.color.foreground, config.color.background
	fgt, bgt = config.color.foreground_text, config.color.background_text

	-- Timeline step
	do
		local is_exact = options.timeline_step:sub(-1) == '!'
		config.timeline_step = tonumber(is_exact and options.timeline_step:sub(1, -2) or options.timeline_step)
		config.timeline_step_flag = is_exact and 'exact' or ''
	end

	-- Other
	update_load_types()
end
update_config()

-- Default menu items
function create_default_menu_items()
	return {
		{title = t('Subtitles'), items = get_subtitle_menu_items()},
		{title = t('Audio tracks'), value = 'script-binding ui_glass/audio'},
		{title = t('Stream quality'), value = 'script-binding ui_glass/stream-quality'},
		{title = t('Playlist'), value = 'script-binding ui_glass/items'},
		{title = t('Chapters'), value = 'script-binding ui_glass/chapters'},
		{
			title = t('Navigation'),
			items = {
				{
					title = t('Next'),
					hint = t('playlist or file'),
					value =
					'script-binding ui_glass/next',
				},
				{
					title = t('Prev'),
					hint = t('playlist or file'),
					value =
					'script-binding ui_glass/prev',
				},
				{title = t('Delete file & Next'), value = 'script-binding ui_glass/delete-file-next'},
				{title = t('Delete file & Prev'), value = 'script-binding ui_glass/delete-file-prev'},
				{title = t('Delete file & Quit'), value = 'script-binding ui_glass/delete-file-quit'},
				{title = t('Open file'), value = 'script-binding ui_glass/open-file'},
			},
		},
		{
			title = t('Utils'),
			items = {
				{
					title = t('Aspect ratio'),
					items = {
						{title = t('Default'), value = 'set video-aspect-override no'},
						{title = '16:9', value = 'set video-aspect-override "16:9"'},
						{title = '4:3', value = 'set video-aspect-override "4:3"'},
						{title = '2.35:1', value = 'set video-aspect-override "2.35:1"'},
					},
				},
				{title = t('Audio devices'), value = 'script-binding ui_glass/audio-device'},
				{title = t('Editions'), value = 'script-binding ui_glass/editions'},
				{title = t('Screenshot'), value = 'async screenshot'},
				{title = t('Key bindings'), value = 'script-binding ui_glass/keybinds'},
				{title = t('Show in directory'), value = 'script-binding ui_glass/show-in-directory'},
				{title = t('Open config folder'), value = 'script-binding ui_glass/open-config-directory'},
				{title = t('Update ui_glass'), value = 'script-binding ui_glass/update'},
			},
		},
		{title = '玻璃风格', items = get_glass_menu_items()},
		{title = t('Quit'), value = 'quit'},
	}
end

--[[ STATE ]]

display = {ax = 0, ay = 0, bx = 1280, by = 720, width = 1280, height = 720, initialized = false}
cursor = require('lib/cursor')
state = {
	platform = (function()
		local platform = mp.get_property_native('platform')
		if platform then
			if itable_index_of({'windows', 'darwin'}, platform) then return platform end
		else
			if os.getenv('windir') ~= nil then return 'windows' end
			local homedir = os.getenv('HOME')
			if homedir ~= nil and string.sub(homedir, 1, 6) == '/Users' then return 'darwin' end
		end
		return 'linux'
	end)(),
	cwd = mp.get_property('working-directory'),
	path = nil, -- current file path or URL
	history = {}, -- history of last played files stored as full paths
	time = nil, -- current media playback time
	speed = 1,
	---@type number|nil
	duration = nil, -- current media duration
	max_seconds = nil, -- max seconds the time in timeline is expected to reach, accounted for speed
	time_human = nil, -- current playback time in human format
	destination_time_human = nil, -- depends on options.destination_time
	pause = mp.get_property_native('pause'),
	ime_active = mp.get_property_native('input-ime'),
	chapters = {},
	chapter_ranges = {},
	border = mp.get_property_native('border'),
	title_bar = mp.get_property_native('title-bar'),
	fullscreen = mp.get_property_native('fullscreen'),
	maximized = mp.get_property_native('window-maximized'),
	fullormaxed = mp.get_property_native('fullscreen') or mp.get_property_native('window-maximized'),
	render_timer = nil,
	render_last_time = 0,
	volume = mp.get_property_native('volume'),
	volume_max = mp.get_property_native('volume-max'),
	mute = nil,
	type = nil, -- video,image,audio
	is_idle = false,
	is_video = false,
	is_audio = false, -- true if file is audio only (mp3, etc)
	is_image = false,
	is_stream = false,
	has_image = false,
	has_audio = false,
	has_sub = false,
	has_chapter = false,
	has_playlist = false,
	shuffle = options.shuffle,
	---@type nil|{pos: number; paths: string[]}
	shuffle_history = nil,
	on_shuffle = function() state.shuffle_history = nil end,
	mouse_bindings_enabled = false,
	uncached_ranges = nil,
	cache = nil,
	cache_buffering = 100,
	cache_underrun = false,
	cache_duration = nil,
	core_idle = false,
	eof_reached = false,
	render_delay = config.render_delay,
	playlist_count = 0,
	playlist_pos = 0,
	margin_top = 0,
	margin_bottom = 0,
	margin_left = 0,
	margin_right = 0,
	hidpi_scale = 1,
	scale = 1,
	-- 菜单(列表)专用缩放：≤1080p 窗等于 scale，高分辨率按分档字号（见 update_display_dimensions）
	menu_scale = 1,
	-- 2026-12-11: 其余分档元素专用缩放（未配置 *_tiers 时等于 scale）
	controls_scale = 1,
	timeline_scale = 1,
	volume_scale = 1,
	speed_scale = nil, -- 速度 / 补帧速度滑块：相对 controls_size 的倍数；nil = 未分档
	fhdr_font_size = nil, -- FHDR 按钮文字物理像素；nil = 未分档
	-- 标题栏专用缩放
	topbar_scale = 1,
	radius = 0,
}
buttons = require('lib/buttons')
thumbnail = {width = 0, height = 0, disabled = false}
external = {} -- Properties set by external scripts
key_binding_overwrites = {} -- Table of key_binding:mpv_command
Elements = require('elements/Elements')
Menu = require('elements/Menu')

-- State dependent utilities
require('lib/utils')
require('lib/text')
require('lib/ass')
require('lib/menus')

-- 2026-12-26: 玻璃风格（经典 / 液态玻璃）与自动压暗底色——右键菜单「玻璃风格」子菜单、脚本消息、状态持久化
local GlassCfg = require('lib/glass')
function get_glass_menu_items()
	local style, auto_dim = glass_settings.style, glass_settings.auto_dim
	return {
		{title = '风格', items = {
			{title = '经典', value = 'script-message-to ui_glass set-glass-style classic', active = style == 'classic'},
			{title = '液态玻璃', value = 'script-message-to ui_glass set-glass-style liquid', active = style == 'liquid'},
		}},
		{title = '自动压暗底色', items = {
			{title = '跟随风格', value = 'script-message-to ui_glass set-glass-auto-dim auto', active = auto_dim == 'auto'},
			{title = '开', value = 'script-message-to ui_glass set-glass-auto-dim yes', active = auto_dim == 'yes'},
			{title = '关', value = 'script-message-to ui_glass set-glass-auto-dim no', active = auto_dim == 'no'},
		}},
	}
end
local function apply_glass_settings()
	GlassCfg.configure(glass_settings.style, glass_settings.auto_dim)
	mp.set_property('user-data/ui_glass/glass/style', glass_settings.style)
	mp.set_property('user-data/ui_glass/glass/auto_dim', glass_settings.auto_dim)
	request_render()
end
local function set_glass_style(value)
	local v = normalize_glass_style(value)
	if v == glass_settings.style then return end
	glass_settings.style = v
	save_ui_state()
	apply_glass_settings()
	update_config() -- 液态 / 经典下透明度作用在填充上的方式不同（见 update_config 里的说明），切换风格后重算
end
local function set_glass_auto_dim(value)
	local v = normalize_glass_auto_dim(value)
	if v == glass_settings.auto_dim then return end
	glass_settings.auto_dim = v
	save_ui_state()
	apply_glass_settings()
end
mp.register_script_message('set-glass-style', set_glass_style)
mp.register_script_message('set-glass-auto-dim', set_glass_auto_dim)

-- 2026-12-29: 「界面」菜单——UI 大小、各项透明度（滑动条，拖动实时生效），玻璃风格并在其中。
--   改过的值存 ui_glass.state（ui_scale、ui_menu_scale、ui_trans_<项>、ui_effect_<项>）。透明度 t：0 = 不透明，UI_GLASS = 默认的玻璃效果，1 = 完全透明；
--   玻璃效果强度 ui_effect_<项>：0 ~ 1，1 = 完整的玻璃效果
--   （原来的 ui_opacity_<项> 是相反的含义「越大越不透明」，不再读取，下次保存状态时自然去掉）
UI_OPACITY_ORDER = {'menu', 'timeline', 'slider'}
UI_OPACITY_LABELS = {menu = '菜单栏', timeline = '时间轴', slider = '音量与速度'}
UI_GLASS = 0.5
UI_GLASS_MAX = 0.95 -- 透明度 100% 实际按 95% 生效：底板最多变得很淡，不会消失
UI_GLASS_TRANS = 0.01 -- 透明度滑动条 1% 一档
UI_GLASS_KEYS = {menu = true, top_bar_buttons = true, title = true, playlist_position = true} -- 交给玻璃着色器的底板（液态风格下着色器负责变不透明）
-- 2026-12-30: 标题栏不单独设置，跟着菜单走（窗口按钮、标题胶囊、播放列表标记的底板都用菜单的值）
local function ui_menu_key(key)
	if key == 'title' or key == 'playlist_position' or key == 'top_bar_buttons' then return 'menu' end
	return key
end
local function ui_transparency(key)
	key = ui_menu_key(key)
	-- 液态风格下透明度到 50% 为止（50% 就是完整的玻璃）：存着更大的值也按 50% 算
	return math.min(tonumber(ui_state['ui_trans_' .. key]) or UI_GLASS, glass_style_liquid() and UI_GLASS or 1)
end
function glass_style_liquid() return package.loaded['lib/glass'].get_style() == 'liquid' end
-- 「玻璃效果强度」滑动条只给交给着色器的底板（菜单、标题栏）；时间轴、音量与速度没有玻璃效果，只有透明度
UI_EFFECT_ORDER = {'menu'}
local function ui_effect(key)
	key = ui_menu_key(key)
	return clamp(0, tonumber(ui_state['ui_effect_' .. key]) or 1, 1)
end
local set_ui -- 先声明：滑动条的回调要用
local function ui_slider(title, key, value, min, max, step, format)
	return {title = title, hint = format(value), hint_max = format(max), value = 'ignore', keep_open = true,
		slider = {min = min, max = max, step = step, value = value, format = format},
		on_slide = function(v) set_ui(key, string.format('%.2f', v)) end}
end
function get_ui_menu_items()
	local times = function(v) return (string.format('%.2f×', v):gsub('%.?0+×$', '×')) end
	local items = {
		ui_slider('控制栏大小', 'ui_scale', tonumber(ui_state.ui_scale) or 1, 0.7, 1.6, 0.05, times),
		ui_slider('菜单栏大小', 'ui_menu_scale', tonumber(ui_state.ui_menu_scale) or 1, 0.7, 1.6, 0.05, times),
	}
	for _, key in ipairs(UI_OPACITY_ORDER) do
		local hint = function(n) return round(n * 100) .. '%' end
		-- 两个滑动条各管一件事：透明度（默认的玻璃，往下调成纯色不透明）和玻璃效果强度（100% = 默认，模糊、折射、提亮、
		--   高光一起变弱；只有菜单与标题栏有）。透明度滑动条都是 0% ~ 100%：液态风格下 100% 就是完整的玻璃（没有更透明的
		--   那一段，显示的值 / 存的值 = 2）；经典风格下 50% 是完整的玻璃，往上调到底板变得很淡
		local liquid = glass_style_liquid()
		local to_slider, to_store = function(t) return t end, function(p) return p end
		if liquid then
			-- 存的透明度要落在 0.01 的整数倍上（着色器从 lg_Ng 里拆透明度和玻璃效果强度时透明度只认两位小数），
			-- 所以液态风格下滑动条 2% 一档（对应存的值 0.01）
			to_slider = function(t) return t / UI_GLASS end
			to_store = function(p) return round(p * UI_GLASS * 100) / 100 end
		end
		local shown = to_slider(ui_transparency(key))
		items[#items + 1] = ui_slider(UI_OPACITY_LABELS[key] .. '透明度', 'ui_trans_' .. key, shown, 0, 1,
			liquid and UI_GLASS_TRANS * 2 or UI_GLASS_TRANS, hint)
		items[#items].on_slide = function(v) set_ui('ui_trans_' .. key, string.format('%.3f', to_store(v))) end
		if itable_index_of(UI_EFFECT_ORDER, key) then
			items[#items + 1] = ui_slider(UI_OPACITY_LABELS[key] .. '玻璃效果强度', 'ui_effect_' .. key, ui_effect(key), 0, 1, UI_GLASS_TRANS, hint)
		end
	end
	items[#items + 1] = {title = '恢复默认大小与透明度', value = 'script-message-to ui_glass reset-ui', separator = true} -- 点击后菜单关闭，下次打开按默认值显示
	items[#items + 1] = {title = '玻璃风格', items = get_glass_menu_items()}
	return items
end
-- 底板交给着色器时带的透明度设置（Glass.plate 的 trans）：越小越不透明，越大越透明
function glass_trans(key, v) return math.min(v or ui_transparency(key), UI_GLASS_MAX) end
-- 玻璃效果设置（Glass.plate 的 effect）：0 ~ 1，1 = 完整的玻璃效果
function glass_effect(key, v) return v or ui_effect(key) end
function set_ui(key, value)
	local key_part = key:match('^ui_trans_(.+)$') and 'ui_trans_' or (key:match('^ui_effect_(.+)$') and 'ui_effect_')
	if key == 'ui_scale' or key == 'ui_menu_scale' then
		local v = clamp(0.7, tonumber(value) or 1, 1.6)
		ui_state[key] = v ~= 1 and string.format('%.2f', v) or nil
		save_ui_state()
		update_display_dimensions()
	elseif key_part and UI_OPACITY_LABELS[key:sub(#key_part + 1)] then
		local def = key_part == 'ui_trans_' and UI_GLASS or 1 -- 透明度默认 50%，玻璃效果强度默认 100%；等于默认值就不存
		-- 液态风格下透明度滑动条 2% 一档，对应存的值 0.01）；等于默认值就不存
		local v = round(clamp(0, tonumber(value) or def, 1) / 0.002) * 0.002
		ui_state[key] = math.abs(v - def) > 0.001 and (string.format('%.3f', v):gsub('0+$', ''):gsub('%.$', '')) or nil
		save_ui_state()
		update_config()
		request_render()
	end
end
mp.register_script_message('set-ui', set_ui)
mp.register_script_message('reset-ui', function()
	ui_state.ui_scale, ui_state.ui_menu_scale = nil, nil
	for _, key in ipairs(UI_OPACITY_ORDER) do
		ui_state['ui_trans_' .. key], ui_state['ui_opacity_' .. key], ui_state['ui_effect_' .. key] = nil, nil, nil
	end
	save_ui_state()
	update_config()
	update_display_dimensions()
end)
SUB_STATE_KEYS[#SUB_STATE_KEYS + 1] = 'ui_scale'
SUB_STATE_KEYS[#SUB_STATE_KEYS + 1] = 'ui_menu_scale'
for _, key in ipairs(UI_OPACITY_ORDER) do
	SUB_STATE_KEYS[#SUB_STATE_KEYS + 1] = 'ui_trans_' .. key
	SUB_STATE_KEYS[#SUB_STATE_KEYS + 1] = 'ui_effect_' .. key
end
apply_glass_settings()

-- 样式项写 ui_glass.state 并在 file-loaded 后重套。sub-delay 不在其中：延迟是每个文件各自的校正量，只作用于当前文件
--   （与 mpv 方向键调整一致，按文件的记忆交给 watch-later），不保存、文件加载后也不重套
local SUB_PROPS = {'sub-font', 'sub-font-size', 'sub-bold', 'sub-italic', 'sub-color',
	'sub-border-size', 'sub-border-color', 'sub-shadow-offset', 'sub-shadow-color', 'sub-blur', 'sub-pos',
	'sub-scale-with-window', 'sub-ass-scale-with-window'}
for _, p in ipairs(SUB_PROPS) do SUB_STATE_KEYS[#SUB_STATE_KEYS + 1] = p end
SUB_STATE_KEYS[#SUB_STATE_KEYS + 1] = 'ass-apply' -- 对 ASS 字幕生效的设置项，重启和切换文件后恢复
ui_state['sub-ass-override'] = nil -- 旧版「使用字幕自带样式」开关存下的值：忽略，下次保存时不再写入
local function fmt_num(v)
	local s = string.format('%.2f', tonumber(v) or 0):gsub('%.?0+$', '')
	return s == '-0' and '0' or s
end
local function norm_color(v)
	local h = tostring(v or ''):upper():match('^#(%x+)$')
	if not h then return tostring(v or ''):upper() end
	if #h == 6 then return 'FF' .. h end
	if #h == 8 then return h end
	return '#' .. h
end
-- sub-ass-override 取能让 sub-ass-style-overrides 生效、又不强行套用全部 sub-* 选项的值：配置里是 yes 或 scale 时沿用，否则用 yes
local ASS_OVERRIDE = ({yes = 'yes', scale = 'scale'})[mp.get_property('options/sub-ass-override')] or 'yes'
-- ASS 字幕的样式由「ASS 字幕」里勾选的项目决定：sub-ass-style-overrides 按勾选项（ui_state['ass-apply']）和各设置项的当前值现算，
--   不存（mpv.conf 不改写）；勾选的项换成菜单里的值，其余留给字幕自带的样式
-- mpv 没有把当前字幕的画布高度提供给脚本：外挂的 ASS/SSA 文件从文件头读 PlayResY（实测：字号、描边、阴影按文件的画布高度原样套用）；
--   读不到（内嵌字幕、文件里没写）按 libass 的默认值 288 换算
local function ass_playres_y()
	local path = mp.get_property('current-tracks/sub/external-filename')
	if not path or not path:lower():match('%.ass?$') then return 288 end
	local f = io.open(path, 'rb')
	if not f then return 288 end
	local data = f:read(8192) or ''
	f:close()
	return tonumber((data:gsub('\239\187\191', '')):match('PlayResY:%s*([%d%.]+)')) or 288
end
local ASS_GROUPS = {font = '字体', size = '字号', bold = '粗体斜体', color = '文字颜色', outline = '描边', shadow = '阴影'} -- 勾选项
local ASS_ORDER = {'font', 'size', 'bold', 'color', 'outline', 'shadow'} -- 子菜单里的顺序
local ASS_FIELDS = { -- {所属勾选项, ASS 样式字段, 对应的 sub-* 属性, 取值方式：nil 数值（按画布换算）/'color'/'bool'/'font'}
	{'font', 'FontName', 'sub-font', 'font'},
	{'size', 'Fontsize', 'sub-font-size'},
	{'bold', 'Bold', 'sub-bold', 'bool'}, {'bold', 'Italic', 'sub-italic', 'bool'},
	{'color', 'PrimaryColour', 'sub-color', 'color'},
	{'outline', 'Outline', 'sub-border-size'}, {'outline', 'OutlineColour', 'sub-border-color', 'color'},
	{'shadow', 'Shadow', 'sub-shadow-offset'}, {'shadow', 'BackColour', 'sub-shadow-color', 'color'}, {'shadow', 'Blur', 'sub-blur'},
}
local ASS_PROPS = {} -- 对应到 ASS 样式字段的 sub-* 属性
for _, spec in ipairs(ASS_FIELDS) do ASS_PROPS[spec[3]] = true end
-- ASS 颜色是 &HAABBGGRR；sub-* 的颜色是 #AARRGGBB
local function ass_color(v)
	local h = norm_color(v):sub(2)
	return '&H' .. h:sub(1, 4) .. h:sub(7, 8) .. h:sub(5, 6) .. h:sub(3, 4)
end
-- 勾选了的设置项 {勾选项 = true}；没设置过时默认只有「字体」
local function ass_applied()
	local apply = {}
	for group in (ui_state['ass-apply'] or 'font'):gmatch('[^,]+') do apply[group] = true end
	return apply
end
-- values：这次刚改动、写入属性后还没生效的值（{属性名=值}），取不到的读属性
local function ass_style_overrides(values)
	local all = ui_state['ass-apply'] == 'all'
	local apply = ass_applied()
	local fields = {}
	local playres = ass_playres_y() / 720 -- ASS 里的字号、描边、阴影以字幕画布高度为单位，菜单里的值以 720 为基准
	for _, spec in ipairs(ASS_FIELDS) do
		local group, field, prop, kind = spec[1], spec[2], spec[3], spec[4]
		if all or apply[group] then
			local v = values and values[prop]
			if v == nil then v = kind == 'bool' and (mp.get_property_bool(prop) and 'yes' or 'no') or mp.get_property(prop) or '' end
			if kind == 'color' then v = ass_color(v)
			elseif kind == 'bool' then v = (v ~= 'no' and v ~= 'false') and '1' or '0'
			elseif kind ~= 'font' then v = fmt_num((tonumber(v) or 0) * playres) end
			fields[#fields + 1] = field .. '=' .. v
		end
	end
	return table.concat(fields, ',')
end
local function apply_sub_settings()
	for _, p in ipairs(SUB_PROPS) do
		local v = ui_state[p]
		if v then mp.set_property(p, v) end
	end
	mp.set_property('sub-ass-override', ASS_OVERRIDE)
	mp.set_property('sub-ass-style-overrides', ass_style_overrides(ui_state))
end
apply_sub_settings()
local function color_hex(prop)
	local h = norm_color(mp.get_property(prop))
	return h:sub(1, 2) == 'FF' and '#' .. h:sub(3) or '#' .. h
end
local function hex_encode(s)
	return (tostring(s):gsub('.', function(c) return string.format('%02x', c:byte()) end))
end
local function hex_decode(s)
	return (tostring(s or ''):gsub('%x%x', function(h) return string.char(tonumber(h, 16)) end))
end
local function sub_cmd(action, key, value)
	return 'script-message-to ui_glass subtitle-menu ' .. action .. ' ' .. key .. ' ' .. hex_encode(value)
end
-- 候选项（数值档位、颜色、字体、开关）带 preview：鼠标悬停 / 键盘选中即临时套用，移开恢复，点击才正式设置并保存
local function set_item(title, key, value, active, hint)
	return {title = title, hint = hint, value = sub_cmd('set', key, value), preview = sub_cmd('preview', key, value),
		active = active, keep_open = true}
end
local function step_item(title, key, delta, hint)
	return {title = title, hint = hint, value = sub_cmd('step', key, delta), keep_open = true}
end
local SUB_COLORS = {
	{'白色', '#FFFFFF'}, {'黄色', '#FFFF00'}, {'青色', '#00FFFF'}, {'绿色', '#00FF00'},
	{'红色', '#FF0000'}, {'蓝色', '#0000FF'}, {'橙色', '#FFA500'}, {'粉色', '#FFC0CB'},
	{'黑色', '#000000'}, {'透明', '#00000000'},
}
local SUB_NUM = {
	['sub-font-size'] = {tiers = {16, 20, 24, 28, 32, 36, 38, 40, 44, 48, 52, 56, 64, 72, 80, 96}, step = 2, min = 1, max = 9000},
	['sub-border-size'] = {tiers = {0, 1, 2, 3, 4, 5, 6, 8}, step = 1, min = 0, max = 100},
	['sub-shadow-offset'] = {tiers = {0, 1, 2, 3, 4, 5, 6, 8}, step = 1, min = -20, max = 100, note = '柔和晕影取 0'},
	['sub-blur'] = {tiers = {0, 0.5, 1, 1.5, 2, 3, 4, 6, 8, 10}, step = 0.5, min = 0, max = 20},
	['sub-pos'] = {tiers = {100, 95, 90, 85, 80, 75, 70, 60, 50, 25, 0}, step = 2, min = 0, max = 150, suffix = '%', note = '纯文本'},
}
local function num_item(prop, title)
	local spec, cur = SUB_NUM[prop], tonumber(mp.get_property(prop)) or 0
	local items = {}
	for _, v in ipairs(spec.tiers) do
		items[#items + 1] = set_item(fmt_num(v) .. (spec.suffix or ''), prop, fmt_num(v), math.abs(cur - v) < 0.005)
	end
	items[#items].separator = true
	items[#items + 1] = step_item('减小', prop, -spec.step)
	items[#items + 1] = step_item('增大', prop, spec.step)
	local hint = fmt_num(cur) .. (spec.suffix or '')
	if spec.note then hint = hint .. ' · ' .. spec.note end
	return {title = title, hint = hint, items = items}
end
local function color_item(prop, title)
	local cur = norm_color(mp.get_property(prop))
	local found = false
	for _, c in ipairs(SUB_COLORS) do if norm_color(c[2]) == cur then found = true end end
	local items = {}
	if not found then items[1] = set_item('当前颜色', prop, '#' .. cur, true, color_hex(prop)) end
	for _, c in ipairs(SUB_COLORS) do
		items[#items + 1] = set_item(c[1], prop, c[2], norm_color(c[2]) == cur, c[2])
	end
	return {title = title, hint = color_hex(prop), items = items}
end
-- 系统字体家族名。mpv 没有列出字体的属性（osd-fonts 在 0.41 里不存在），只能起子进程：macOS 用系统自带的 /usr/bin/osascript 调
--   CoreText（与 mpv 的 coretext 字体提供程序同一个接口，且不依赖 PATH —— GUI 启动的 mpv 找不到 PATH 里的 fc-list），
--   其它平台用 fc-list。按顺序尝试，取到非空列表为止；都取不到（或字体提供程序设为 none）时菜单里只留「当前字体」
-- macOS：每行输出「家族名」或「家族名 + 制表符 + 中文名」。中文名取自字体文件 name 表里的中文家族名（优先简体，没有再取繁体），
-- 与取家族名用的是同一个系统接口（CoreText）。整个调用实测约 130 毫秒（220 多个字体）
-- 脚本里带 ]]，所以用带等号的长括号
local FONT_JS = [==[
ObjC.import("CoreText");ObjC.import("Foundation");
ObjC.bindFunction("CTFontManagerCopyAvailableFontFamilyNames",["id",[]]);
ObjC.bindFunction("CTFontCreateWithName",["id",["id","double","id"]]);
function b64(s){var o=[],d="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/",buf=0,bits=0;
for(var i=0;i<s.length;i++){var c=d.indexOf(s[i]);if(c<0)continue;buf=(buf<<6)|c;bits+=6;if(bits>=8){bits-=8;o.push((buf>>bits)&255);}}return o;}
function cn(f){var t=null,best=null,rank=9;
try{t=ObjC.castRefToObject($.CTFontCopyTable(f,0x6E616D65,0));}catch(e){return null;}
var b=b64(ObjC.unwrap(t.base64EncodedStringWithOptions(0))),n=b[2]<<8|b[3],base=b[4]<<8|b[5];
for(var i=0;i<n;i++){var r=6+i*12,p=b[r]<<8|b[r+1],e=b[r+2]<<8|b[r+3],l=b[r+4]<<8|b[r+5],id=b[r+6]<<8|b[r+7],len=b[r+8]<<8|b[r+9],off=b[r+10]<<8|b[r+11];
if(!((p==3&&e==1)||p==0))continue;
var k=(l==0x804?0:l==0x404?2:9)+(id==16?0:id==1?1:9);if(k>=rank)continue;
var s="";for(var j=0;j<len;j+=2)s+=String.fromCharCode(b[base+off+j]<<8|b[base+off+j+1]);best=s;rank=k;}
return rank<9?best:null;}
var a=$.CTFontManagerCopyAvailableFontFamilyNames(),o=[];
for(var i=0;i<a.count;i++){var n=ObjC.unwrap(a.objectAtIndex(i)),c=null;try{c=cn($.CTFontCreateWithName($(n),12,$()));}catch(e){}o.push(c?n+"\t"+c:n);}
o.join("\n")]==]
local FONT_CMDS = {
	{'/usr/bin/osascript', '-l', 'JavaScript', '-e', FONT_JS},
	{'fc-list', ':', 'family'},
}
local SUB_FONT_LIST
local SUB_FONT_ZH = {} -- 字体家族名 → 中文名；只用于显示，写入 sub-font 的仍是家族名
-- 缓存只在一次菜单操作期间有效：菜单的打开/关闭（及切换文件）会让菜单类型属性变化，此时丢弃缓存，下次用到再重新取
mp.observe_property('user-data/ui_glass/menu/type', nil, function() SUB_FONT_LIST = nil end)
local function get_font_list()
	if SUB_FONT_LIST then return SUB_FONT_LIST end
	local names = {}
	if mp.get_property('options/sub-font-provider') ~= 'none' then
		for _, args in ipairs(FONT_CMDS) do
			local res = mp.command_native({name = 'subprocess', capture_stdout = true, playback_only = false, args = args})
			if res and res.status == 0 and res.stdout then
				for line in res.stdout:gmatch('[^\n]+') do
					local zh, tab = nil, line:find('\t', 1, true)
					if tab then zh, line = trim(line:sub(tab + 1)), line:sub(1, tab - 1) end -- 「家族名<TAB>中文名」
					for name in line:gmatch('[^,]+') do
						name = trim(name):gsub('\\(.)', '%1')
						if #name > 0 and name:sub(1, 1) ~= '.' then
							names[name] = true
							if zh and #zh > 0 then SUB_FONT_ZH[name] = zh end
						end
					end
				end
			end
			if next(names) then break end
		end
	end
	SUB_FONT_LIST = {}
	for name in pairs(names) do SUB_FONT_LIST[#SUB_FONT_LIST + 1] = name end
	table.sort(SUB_FONT_LIST, function(a, b) return a:lower() < b:lower() end)
	if #SUB_FONT_LIST == 0 then mp.msg.warn('没有取到系统字体列表') end
	return SUB_FONT_LIST
end
-- 字体的中文名；没有的话返回 nil。当前字体可能不是家族名而是家族里的一个字重（如「LXGW WenKai Light」
-- 属于家族「LXGW WenKai」），这时用家族的中文名加上字重部分（多个家族都是它的前缀时取最长的）
local function font_zh(name)
	if SUB_FONT_ZH[name] then return SUB_FONT_ZH[name] end
	local family_match
	for family in pairs(SUB_FONT_ZH) do
		if name:sub(1, #family):lower() == family:lower() and name:sub(#family + 1, #family + 1) == ' '
			and #family > #(family_match or '') then family_match = family end
	end
	return family_match and SUB_FONT_ZH[family_match] .. name:sub(#family_match + 1) or nil
end
local SYMBOL_FONTS = {webdings = 1, ['zapf dingbats'] = 1, wingdings = 1, ['wingdings 2'] = 1, ['wingdings 3'] = 1} -- 键是小写的字体名
-- 列表固定按字母顺序排列，当前字体在它原来的位置上标出，不挪动：选完字体后各项的位置都不变
local function font_item(title)
	local cur = mp.get_property('sub-font') or ''
	local list = get_font_list() -- 先取，中文名表才是全的
	local items, listed = {}, false
	for _, name in ipairs(list) do
		local current = name == cur
		listed = listed or current
		local item = set_item(name, 'sub-font', name, current)
		item.hint_max = '当前 · ' .. name -- 每一行都按「当前 · 名字」的宽度留位：选中哪一项，列宽都不变
		-- 名字用这种字体自己的字体显示（中文名也是，缺的字形由系统回退）；符号字体（字母位置上是图标）除外
		local zh = font_zh(name)
		item.title = zh or name
		if zh then item.hint = name end
		if not SYMBOL_FONTS[name:lower()] then item.font = (name:gsub('[{}\\]', '')) end
		if current then item.hint = item.hint_max end
		items[#items + 1] = item
	end
	if cur ~= '' and not listed then
		-- 系统字体列表里没有的字体（如按字重名设置的「LXGW WenKai Light」）只列这一项，放在最上面
		local item = set_item(font_zh(cur) or cur, 'sub-font', cur, true, '当前 · ' .. cur)
		item.font, item.separator = (cur:gsub('[{}\\]', '')), true
		table.insert(items, 1, item)
	end
	if #items == 0 then
		items[#items + 1] = {title = '未取到系统字体列表', value = 'ignore', muted = true, selectable = false, italic = true}
	end
	-- 「字体」右侧的提示是当前字体的名字（中文名加原字体名），与列表里同一字体的写法一致
	return {title = title, hint = '按名称排列', -- 提示不随当前字体变化：面板宽度按最长的一行算，提示一变长，右边的面板就跟着移动
		footnote = '选中的字体对纯文本字幕都生效，对 ASS 字幕在「ASS 字幕」里勾选了「字体」时生效。悬停或移到某一项上即预览，移开恢复，点击才保存。',
		items = items}
end
local function yes_no(key, cur)
	return {
		set_item('开', key, 'yes', cur == true),
		set_item('关', key, 'no', cur == false),
	}
end
function get_subtitle_menu_items()
	local delay = tonumber(mp.get_property('sub-delay')) or 0
	local blur = tonumber(mp.get_property('sub-blur')) or 0
	local st, sa = mp.get_property_bool('sub-scale-with-window'), mp.get_property_bool('sub-ass-scale-with-window')
	local scale_hint = st and sa and '开' or (not st and not sa and '关')
		or ('文本' .. (st and '开' or '关') .. ' / ASS' .. (sa and '开' or '关'))
	-- ASS 字幕的样式由「ASS 字幕」里勾选的项目决定（纯文本字幕始终按菜单里的设置）；提示文字不随当前字体变化
	local style_footnote = '纯文本字幕（SRT 等）：字体、字号、粗斜体、颜色、描边、阴影设置全部生效。'
		.. 'ASS 字幕：「ASS 字幕」里勾选的项目按这里的设置生效，没勾选的保持字幕自带的样子。'
		.. '悬停或移到候选值上即预览，移开恢复，点击才保存。'
	local font_hint = '纯文本 · ASS 按勾选'
	local soft = { -- 柔和阴影开关（见 sub_pairs）
		title = '柔和阴影', hint = blur > 0 and '开 · 模糊 ' .. fmt_num(blur) or '关 · 硬边', items = {
			set_item('开', 'soft-shadow', 'yes', blur > 0, '模糊 4、距离 0、半透明黑：边缘逐渐淡出，像菜单文字那样'),
			set_item('关', 'soft-shadow', 'no', blur == 0, '不模糊；用「阴影距离」「阴影颜色」调硬边阴影'),
		}}
	-- 「ASS 字幕」：勾选的项目才对 ASS 字幕生效。各项提示等宽，勾选变化不改变面板宽度
	local apply_items, apply_set = {}, ass_applied()
	for _, group in ipairs(ASS_ORDER) do
		local on = ui_state['ass-apply'] == 'all' or apply_set[group] ~= nil
		apply_items[#apply_items + 1] = {title = ASS_GROUPS[group], hint = on and '已生效' or '不生效', active = on,
			value = sub_cmd('toggle', 'ass-apply', group), keep_open = true}
	end
	apply_items[#apply_items].separator = true
	apply_items[#apply_items + 1] = set_item('全部应用', 'ass-apply', 'all', ui_state['ass-apply'] == 'all')
	apply_items[#apply_items + 1] = set_item('只应用字体', 'ass-apply', 'font', ui_state['ass-apply'] == 'font')
	local ass_apply = {title = 'ASS 字幕', hint = '按勾选生效',
		footnote = '点一项即切换：勾选的项目按字幕菜单里的设置生效，没勾选的保持字幕自带的样子，可以多选。', items = apply_items}
	return {
		{title = '字幕延迟', hint = delay == 0 and '0 秒' or ((delay > 0 and '+' or '') .. fmt_num(delay) .. ' 秒'),
			footnote = '字幕时间偏移（sub-delay），步进 0.5 秒；重置为 0。只作用于当前文件，不保存。', items = {
				step_item('−0.5 秒', 'sub-delay', -0.5),
				step_item('+0.5 秒', 'sub-delay', 0.5),
				set_item('重置', 'sub-delay', '0'),
			}},
		{title = '字体', hint = font_hint, footnote = style_footnote, items = {
			font_item('字体'),
			num_item('sub-font-size', '字号'),
			{title = '粗体', hint = mp.get_property_bool('sub-bold') and '开' or '关',
				items = yes_no('sub-bold', mp.get_property_bool('sub-bold'))},
			{title = '斜体', hint = mp.get_property_bool('sub-italic') and '开' or '关',
				items = yes_no('sub-italic', mp.get_property_bool('sub-italic'))},
			color_item('sub-color', '文字颜色'),
		}},
		{title = '描边与阴影', hint = font_hint, footnote = style_footnote, items = {
			soft,
			num_item('sub-border-size', '描边粗细'),
			color_item('sub-border-color', '描边颜色'),
			num_item('sub-shadow-offset', '阴影距离'),
			color_item('sub-shadow-color', '阴影颜色'),
			num_item('sub-blur', '阴影模糊'),
		}},
		{title = '位置与缩放', footnote = '「垂直位置」作用于纯文本字幕（sub-pos），ASS 位置由字幕自身排版决定。'
			.. '「随窗口缩放」同时设置 sub-scale-with-window 与 sub-ass-scale-with-window。'
			.. '悬停或移到候选值上即预览，移开恢复，点击才保存。', items = {
			num_item('sub-pos', '垂直位置'),
			{title = '随窗口缩放', hint = scale_hint, items = {
				set_item('开', 'scale-with-window', 'yes', st and sa, '文本与 ASS 均随窗口缩放'),
				set_item('关', 'scale-with-window', 'no', not st and not sa, '文本与 ASS 按视频分辨率缩放'),
			}},
		}},
		{title = '选择字幕', hint = '轨道 / 外挂 / 在线', icon = 'chevron_right', items = select_subtitle_items()}, -- 内联子菜单，见 lib/menus.lua
		ass_apply,
	}
end
local menu_refresh_pending = false
local function schedule_menu_refresh()
	if menu_refresh_pending then return end
	menu_refresh_pending = true
	mp.add_timeout(0.01, function()
		menu_refresh_pending = false
		local menu = Menu:is_open('menu')
		if menu then menu:update({type = 'menu', items = get_menu_items(), search_submenus = true}) end
	end)
end
-- 柔和阴影开关 = 一组标定好的值：模糊 4、距离 0、半透明黑（关 = 只取消模糊）；阴影模糊的各档位（sub-blur）则保留用户设的距离和颜色，
--   仅在阴影还完全透明时（本配置的默认）附带「距离 0 + 半透明黑」，否则只有模糊、看不到阴影。
--   实测：sub-blur 调大后描边和阴影一起变虚，阴影成为从文字向外逐渐淡出的晕影。
local function sub_pairs(key, value)
	if key == 'scale-with-window' then return {'sub-scale-with-window', value, 'sub-ass-scale-with-window', value} end
	if key == 'soft-shadow' then
		if value == 'no' then return {'sub-blur', '0'} end
		value = '4'
	end
	if (key == 'sub-blur' or key == 'soft-shadow') and tonumber(value) > 0
		and (key == 'soft-shadow' or mp.get_property('sub-shadow-color'):sub(1, 3) == '#00') then
		return {'sub-blur', value, 'sub-shadow-offset', '0', 'sub-shadow-color', '#90000000'}
	end
	return {key, value}
end
local preview_saved, preview_track = {}, nil -- 悬停预览期间记下的原值；preview_track = 临时示例字幕的轨道号
local function sub_preview_restore()
	local track, saved = preview_track, preview_saved
	preview_track, preview_saved = nil, {}
	if track then mp.commandv('sub-remove', track) end
	for p, v in pairs(saved) do mp.set_property_native(p, v) end
end
-- 画面上此刻没有可见字幕时，临时加载一行示例字幕（放在内存里，不落盘），走真实字幕渲染；恢复时移除
local function sub_preview_sample()
	if preview_track or (mp.get_property('sub-text') and mp.get_property_bool('sub-visibility')) then return end
	preview_saved.sid, preview_saved['sub-visibility'] = mp.get_property_native('sid'), mp.get_property_bool('sub-visibility')
	if mp.commandv('sub-add', 'hex://' .. hex_encode('1\n00:00:00,000 --> 99:59:59,000\n字幕预览：春眠不觉晓\n'),
		'select', '字幕预览') then
		preview_track = mp.get_property_number('track-list/' .. (mp.get_property_number('track-list/count') - 1) .. '/id')
		mp.set_property('sub-visibility', 'yes')
	end
end
local function set_sub_prop(key, value, preview)
	if not preview then sub_preview_restore() end -- 点击确认：先撤掉悬停时套上的临时值，再正式设置
	local kv
	if key == 'ass-apply' then -- 勾选项变了：先记下，ASS 字幕的覆盖按新的勾选重算
		ui_state['ass-apply'] = value
		kv = {'sub-ass-style-overrides', ass_style_overrides()}
	else
		kv = sub_pairs(key, value)
		-- 字体、字号、粗斜体、颜色、描边、阴影一变（点击或悬停预览），ASS 字幕的覆盖按新的值重算，马上生效
		local values, touched = {}, false
		for i = 1, #kv, 2 do values[kv[i]], touched = kv[i + 1], touched or ASS_PROPS[kv[i]] or false end
		if touched then kv[#kv + 1], kv[#kv + 2] = 'sub-ass-style-overrides', ass_style_overrides(values) end
	end
	if preview then
		for i = 1, #kv, 2 do preview_saved[kv[i]] = preview_saved[kv[i]] or mp.get_property_native(kv[i]) end
	else
		-- sub-ass-style-overrides 跟着勾选项和各设置项的当前值现算，不存；勾选项（ass-apply）存下来
		for i = 1, #kv, 2 do
			local k = kv[i]
			if k ~= 'sub-ass-style-overrides' then ui_state[k] = kv[i + 1] end
		end
		save_ui_state()
		schedule_menu_refresh()
	end
	for i = 1, #kv, 2 do mp.set_property(kv[i], kv[i + 1]) end
	if preview then sub_preview_sample() end
end
mp.register_script_message('subtitle-menu', function(action, key, value)
	if action == 'restore' then sub_preview_restore()
	elseif action == 'step' then
		local spec = SUB_NUM[key]
		local v = (tonumber(mp.get_property(key)) or 0) + (tonumber(hex_decode(value)) or 0)
		if spec then v = clamp(spec.min or -math.huge, v, spec.max or math.huge) end
		set_sub_prop(key, fmt_num(v))
	elseif action == 'toggle' then -- 切换一个 ASS 勾选项；原来是「全部」时变成除这一项外的全部
		local apply = ass_applied()
		value = hex_decode(value)
		if apply.all then apply = {}; for group in pairs(ASS_GROUPS) do apply[group] = true end end
		apply[value] = not apply[value] or nil
		local names = {}
		for _, group in ipairs(ASS_ORDER) do if apply[group] then names[#names + 1] = group end end
		set_sub_prop('ass-apply', table.concat(names, ','))
	elseif action == 'track' then select_subtitle_track({value = value}); schedule_menu_refresh() -- 内联的「选择字幕」，处理同独立菜单
	elseif key and (action == 'set' or action == 'preview') then
		set_sub_prop(key, hex_decode(value), action == 'preview')
	end
end)
-- 切换字幕轨后按新字幕的画布高度重算（悬停预览期间不动，预览结束恢复时会重算）
mp.observe_property('current-tracks/sub/external-filename', 'string', function()
	if not next(preview_saved) then mp.set_property('sub-ass-style-overrides', ass_style_overrides()) end
end)

-- Determine path to ziggy
do
	local bin = 'ziggy-' .. (state.platform == 'windows' and 'windows.exe' or state.platform)
	config.ziggy_path = os.getenv('MPV_UOSC_ZIGGY') or join_path(mp.get_script_directory(), join_path('bin', bin))
end

--[[ STATE UPDATERS ]]

-- 2026-12-11 patch: 分档大小——每个元素一张档位表，统一经 tiered.size() 取值（~~/lua-modules/tiered.lua）
-- 海涛规格：不同的元素有不同的设置；可按不同的等级设置不同的固定大小；等级之间自动平滑；由一个函数单独处理。
--   · 档位 = 画面物理高(osd-height)：1080 = 1080p 片 1:1 窗，2160 = 4K 片 1:1 窗，2820 = 5K 屏全屏
--   · 档位值 = 该档的最终大小(pt，按 hidpi=2)，各元素各档独立设值，互不共用系数
--   · 命中档位取固定值；两档之间线性过渡；最低档以下随窗口等比缩小(0.75 封底)；最高档以上固定
--   · 未配置 tiers 的元素保持原规则：基准值 × 窗口线性缩放(state.scale)
-- 元素缩放 = 档位值 ÷ 该元素基准值 × hidpi —— 元素代码仍是「基准值 × 缩放」，字号 / 图标等派生量自动跟随
function tiered_scale(osd_h, spec, base)
	local v = tiered.size(osd_h, spec)
	if v then return (state.hidpi_scale or 1) * v / base end
	return state.scale
end
-- 分档后的物理像素（未配置返回 nil，调用方回落到自己的默认算法）
function tiered_px(osd_h, spec)
	local v = tiered.size(osd_h, spec)
	return v and v * (state.hidpi_scale or 1) or nil
end
-- 分档后的缩放；未配置返回 nil（调用方回落到自己的默认算法）。base = 该元素在基准标题栏(40pt)下的大小
function tiered_scale_opt(osd_h, spec, base)
	local v = tiered.size(osd_h, spec)
	return v and (state.hidpi_scale or 1) * v / base or nil
end
-- 圆角 / 文字描边跟随所在元素的缩放（而不是窗口），各元素在任意档位下比例一致
function radius_of(scale) return round(options.border_radius * scale) end
function border_of(scale) return options.text_border * scale end

function update_display_dimensions()
	-- 2026-10-17 patch: 窗口相对UI缩放 v5（海涛规格：以测试视频1080p为UI最小基准，窗口放大等比放大，4K=2倍，5K≈2.5倍）
	-- 2026-11-13 v6: 下限 1080→810（factor 最低 0.75）——常用窗口(≤1080 osd)原全压下限区观感"字号不动",
	--   现小窗最小约 13pt 标准菜单字号,810→∞ 线性,全屏 2.61 不变
	-- factor = max(0.75, osd物理高/1080)，纯线性等比
	--   · osd 高 ≤810（小窗）= UI 最小 0.75 不再缩
	--   · 窗口放大：严格线性等比——窗口拉大 1.5 倍 UI 就大 1.5 倍
	--   · 4K 屏全屏 osd=2160 → 精确 2.0；5K 屏全屏 osd=2820 → 2.61（≥2.5 规格，略超）
	--   · 注：4K(2.0)与5K(2.5)双标称锚点在单幂函数下不可同时精确（p=1 vs 0.954），
	--     取"等比例"原则（海涛原话）用线性；5K 实际 2.61 在放大侧超出规格
	local osd_w, osd_h = mp.get_osd_size()
	local window_factor = math.max(0.75, (osd_h or 0) / 1080)
	state.scale = (state.hidpi_scale or 1) * window_factor
		* (state.fullormaxed and options.scale_fullscreen or options.scale)
	-- 2026-12-11 patch: 各元素专用缩放——配置了 *_tiers 的元素按档位取值，未配置的等于 state.scale（原规则）
	state.controls_scale = tiered_scale(osd_h or 0, options.controls_size_tiers, options.controls_size)
	state.timeline_scale = tiered_scale(osd_h or 0, options.timeline_size_tiers, options.timeline_size)
	state.volume_scale = tiered_scale(osd_h or 0, options.volume_size_tiers, options.volume_size)
	state.menu_scale = tiered_scale(osd_h or 0, options.menu_font_size_tiers, options.menu_item_height * 0.48)
	state.topbar_scale = tiered_scale(osd_h or 0, options.top_bar_size_tiers, options.top_bar_size)
-- 2026-12-13 patch: 标题栏内三项（标题字 / 窗口按钮图标 / 播放列表位置标记）可各自分档；未配置 = nil，TopBar 回落到「由标题栏高度推导」的原规则
state.topbar_title_scale = tiered_scale_opt(osd_h or 0, options.top_bar_title_size_tiers, 20)
state.topbar_icon_scale = tiered_scale_opt(osd_h or 0, options.top_bar_icon_size_tiers, options.top_bar_size * 0.5)
state.topbar_playlist_scale = tiered_scale_opt(osd_h or 0, options.top_bar_playlist_size_tiers, 20)
	-- 速度 / 补帧速度滑块：档位值 = 滑块高度(pt)，换算成相对 controls_size 的倍数
	local speed_size = tiered.size(osd_h or 0, options.speed_slider_size_tiers)
	state.speed_scale = speed_size and (state.hidpi_scale or 1) * speed_size / options.controls_size or nil
	state.fhdr_font_size = tiered_px(osd_h or 0, options.fhdr_font_size_tiers)
	-- 2026-12-29: 「界面」菜单里的字体大小（ui_glass.state 的 ui_scale，1 = 默认）：整体放大 / 缩小菜单、标题栏和控制栏
	local ui_scale = tonumber(ui_state.ui_scale) or 1
	state.menu_scale = state.menu_scale * (tonumber(ui_state.ui_menu_scale) or 1) -- 「界面」菜单里的菜单栏大小
	if ui_scale ~= 1 then
		state.topbar_scale, state.controls_scale = state.topbar_scale * ui_scale, state.controls_scale * ui_scale
		for _, k in ipairs({'topbar_title_scale', 'topbar_icon_scale', 'topbar_playlist_scale'}) do
			if state[k] then state[k] = state[k] * ui_scale end
		end
		state.fhdr_font_size = state.fhdr_font_size and state.fhdr_font_size * ui_scale or nil
	end
	state.radius = round(options.border_radius * state.scale)
	local real_width, real_height = mp.get_osd_size()
	if real_width <= 0 then return end
	display.bx, display.width, display.by, display.height = real_width, real_width, real_height, real_height
	display.initialized = true

	-- Tell elements about this
	Elements:trigger('display')

	-- Some elements probably changed their rectangles as a reaction to `display`
	Elements:update_proximities()
	request_render()
end

function update_fullormaxed()
	state.fullormaxed = state.fullscreen or state.maximized
	update_display_dimensions()
	Elements:trigger('prop_fullormaxed', state.fullormaxed)
	cursor:leave()
end

function update_duration()
	local duration = state._duration and ((state.rebase_start_time == false and state.start_time)
		and (state._duration + state.start_time) or state._duration)
	set_state('duration', duration)
	update_human_times()
end

function update_human_times()
	state.speed = state.speed or 1
	if state.time then
		if state.duration then
			if options.destination_time == 'playtime-remaining' then
				state.destination_time_human = format_time((state.time - state.duration) / state.speed, state.duration)
			elseif options.destination_time == 'total' then
				state.destination_time_human = format_time(state.duration, state.duration)
			else
				state.destination_time_human = format_time(state.time - state.duration, state.duration)
			end
		else
			state.destination_time_human = nil
		end
		state.time_human = format_time(state.time, state.duration or state.time)
	else
		state.time_human, state.destination_time_human = nil, nil
	end
end

-- Notifies other scripts such as console about where the unoccupied parts of the screen are.
function update_margins()
	if display.height == 0 then return end

	local function causes_margin(element)
		return element and element.enabled and (element:is_persistent() or element.min_visibility > 0.5)
	end
	local timeline, top_bar, controls, volume = Elements.timeline, Elements.top_bar, Elements.controls, Elements.volume
	-- margins are normalized to window size
	local left, right, top, bottom = 0, 0, 0, 0

	if causes_margin(controls) then
		bottom = (display.height - controls.ay) / display.height
	elseif causes_margin(timeline) then
		bottom = (display.height - timeline.ay) / display.height
	end

	if causes_margin(top_bar) then top = top_bar.title_by / display.height end

	if causes_margin(volume) then
		if options.volume == 'left' then
			left = volume.bx / display.width
		elseif options.volume == 'right' then
			right = volume.ax / display.width
		end
	end

	if top == state.margin_top and bottom == state.margin_bottom and
		left == state.margin_left and right == state.margin_right then
		return
	end

	state.margin_top = top
	state.margin_bottom = bottom
	state.margin_left = left
	state.margin_right = right

	if utils.shared_script_property_set then
		utils.shared_script_property_set('osc-margins', string.format('%f,%f,%f,%f', 0, 0, top, bottom))
	end
	mp.set_property_native('user-data/osc/margins', {l = left, r = right, t = top, b = bottom})

	if not options.adjust_osd_margins then return end
	local osd_margin_y, osd_margin_x, osd_factor_x = 0, 0, display.width / display.height * 720
	if config.osd_alignment_y == 'bottom' then
		osd_margin_y = round(bottom * 720)
	elseif config.osd_alignment_y == 'top' then
		osd_margin_y = round(top * 720)
	end
	if config.osd_alignment_x == 'left' then
		osd_margin_x = round(left * osd_factor_x)
	elseif config.osd_alignment_x == 'right' then
		osd_margin_x = round(right * osd_factor_x)
	end
	mp.set_property_native('osd-margin-y', osd_margin_y + config.osd_margin_y)
	mp.set_property_native('osd-margin-x', osd_margin_x + config.osd_margin_x)
end
function create_state_setter(name, callback)
	return function(_, value)
		set_state(name, value)
		if callback then callback() end
		request_render()
	end
end

function set_state(name, value)
	state[name] = value
	local state_event = state['on_' .. name]
	if state_event then state_event(value) end
	Elements:trigger('prop_' .. name, value)
end

function handle_file_end()
	local resume = false
	if not state.loop_file then
		if state.has_playlist then
			resume = state.shuffle and navigate_playlist(1)
		else
			resume = options.autoload and navigate_directory(1)
		end
	end
	-- Resume only when navigation happened
	if resume then mp.command('set pause no') end
end
local file_end_timer = mp.add_timeout(1, handle_file_end)
file_end_timer:kill()

function load_file_index_in_current_directory(index)
	if not state.path or is_protocol(state.path) then return end

	local serialized = serialize_path(state.path)
	if serialized and serialized.dirname then
		local files, _dirs, error = read_directory(serialized.dirname, {
			types = config.types.load,
			hidden = options.show_hidden_files,
		})

		if error then
			msg.error(error)
			return
		end

		sort_strings(files)
		if index < 0 then index = #files + index + 1 end

		if files[index] then
			mp.commandv('loadfile', join_path(serialized.dirname, files[index]))
		end
	end
end

function update_render_delay(name, fps)
	if fps then state.render_delay = 1 / fps end
end

function observe_display_fps(name, fps)
	if fps then
		mp.unobserve_property(update_render_delay)
		mp.unobserve_property(observe_display_fps)
		mp.observe_property('display-fps', 'native', update_render_delay)
	end
end

--[[ STATE HOOKS ]]

mp.register_event('file-loaded', function()
	apply_sub_settings() -- profile 应用完后重套字幕菜单里持久化的设置
	SUB_FONT_LIST = nil -- 换文件后重新取系统字体列表
	local path = normalize_path(mp.get_property_native('path'))
	itable_delete_value(state.history, path)
	state.history[#state.history + 1] = path
	set_state('path', path)

	-- Flash top bar on requested file types
	for _, type in ipairs(config.top_bar_flash_on) do
		if state['is_' .. type] then
			Elements:flash({'top_bar'})
			break
		end
	end
end)
mp.register_event('end-file', function(event)
	set_state('path', nil)
	if event.reason == 'eof' then
		file_end_timer:kill()
		handle_file_end()
	end
end)
mp.observe_property('playback-time', 'number', create_state_setter('time', function()
	-- Create a file-end event that triggers right before file ends
	file_end_timer:kill()
	if state.duration and state.time and not state.pause then
		local remaining = (state.duration - state.time) / state.speed
		if remaining < 5 then
			local timeout = remaining - 0.02
			if timeout > 0 then
				file_end_timer.timeout = timeout
				file_end_timer:resume()
			else
				handle_file_end()
			end
		end
	end

	update_human_times()
end))
mp.observe_property('rebase-start-time', 'bool', create_state_setter('rebase_start_time', update_duration))
mp.observe_property('demuxer-start-time', 'number', create_state_setter('start_time', update_duration))
mp.observe_property('duration', 'number', create_state_setter('_duration', update_duration))
mp.observe_property('speed', 'number', create_state_setter('speed', update_human_times))
mp.observe_property('track-list', 'native', function(name, value)
	-- checks the file dispositions
	local types = {sub = 0, image = 0, audio = 0, video = 0}
	for _, track in ipairs(value) do
		if track.type == 'video' then
			if track.image or track.albumart then
				types.image = types.image + 1
			else
				types.video = types.video + 1
			end
		elseif types[track.type] then
			types[track.type] = types[track.type] + 1
		end
	end
	set_state('is_audio', types.video == 0 and types.audio > 0)
	set_state('is_image', types.image > 0 and types.video == 0 and types.audio == 0)
	set_state('has_image', types.image > 0)
	set_state('has_audio', types.audio > 0)
	set_state('has_many_audio', types.audio > 1)
	set_state('has_sub', types.sub > 0)
	set_state('has_many_sub', types.sub > 1)
	set_state('is_video', types.video > 0)
	set_state('has_many_video', types.video > 1)
	set_state('type', state.is_video and 'video' or state.is_audio and 'audio' or state.is_image and 'image' or nil)
	update_load_types()
	Elements:trigger('dispositions')
end)
mp.observe_property('editions', 'number', function(_, editions)
	if editions then set_state('has_many_edition', editions > 1) end
	Elements:trigger('dispositions')
end)
mp.observe_property('chapter-list', 'native', function(_, chapters)
	local chapters, chapter_ranges = serialize_chapters(chapters), {}
	if chapters then chapters, chapter_ranges = serialize_chapter_ranges(chapters) end
	set_state('chapters', chapters)
	set_state('chapter_ranges', chapter_ranges)
	set_state('has_chapter', #chapters > 0)
	Elements:trigger('dispositions')
end)
mp.observe_property('border', 'bool', create_state_setter('border'))
mp.observe_property('title-bar', 'bool', create_state_setter('title_bar'))
mp.observe_property('loop-file', 'native', create_state_setter('loop_file'))
mp.observe_property('ab-loop-a', 'number', create_state_setter('ab_loop_a'))
mp.observe_property('ab-loop-b', 'number', create_state_setter('ab_loop_b'))
mp.observe_property('playlist-pos-1', 'number', create_state_setter('playlist_pos'))
mp.observe_property('playlist-count', 'number', function(_, value)
	set_state('playlist_count', value)
	set_state('has_playlist', value > 1)
	Elements:trigger('dispositions')
end)
mp.observe_property('fullscreen', 'bool', create_state_setter('fullscreen', update_fullormaxed))
mp.observe_property('window-maximized', 'bool', create_state_setter('maximized', update_fullormaxed))
mp.observe_property('idle-active', 'bool', function(_, idle)
	set_state('is_idle', idle)
	Elements:trigger('dispositions')
	mp.commandv('script-message-to', 'thumbfast', 'clear')
end)
mp.observe_property('pause', 'bool', create_state_setter('pause', function() file_end_timer:kill() end))
mp.observe_property('volume', 'number', create_state_setter('volume'))
mp.observe_property('volume-max', 'number', create_state_setter('volume_max'))
mp.observe_property('mute', 'bool', create_state_setter('mute'))
mp.observe_property('osd-dimensions', 'native', function(name, val)
	update_display_dimensions()
	request_render()
end)
mp.observe_property('display-hidpi-scale', 'native', create_state_setter('hidpi_scale', update_display_dimensions))
mp.observe_property('cache', 'string', create_state_setter('cache'))
mp.observe_property('cache-buffering-state', 'number', create_state_setter('cache_buffering'))
mp.observe_property('demuxer-via-network', 'native', create_state_setter('is_stream', function()
	Elements:trigger('dispositions')
end))
mp.observe_property('demuxer-cache-state', 'native', function(prop, cache_state)
	local cached_ranges, bof, eof, uncached_ranges = nil, nil, nil, nil
	if cache_state then
		cached_ranges, bof, eof = cache_state['seekable-ranges'], cache_state['bof-cached'], cache_state['eof-cached']
		set_state('cache_underrun', cache_state['underrun'])
		set_state('cache_duration', not cache_state.eof and cache_state['cache-duration'] or nil)
	else
		cached_ranges = {}
		set_state('cache_underrun', false)
	end

	if not (state.duration and (#cached_ranges > 0 or state.cache == 'yes' or
			(state.cache == 'auto' and state.is_stream))) then
		if state.uncached_ranges then set_state('uncached_ranges', nil) end
		set_state('cache_duration', nil)
		return
	end

	-- Normalize
	local ranges = {}
	for _, range in ipairs(cached_ranges) do
		ranges[#ranges + 1] = {
			math.max(range['start'] or 0, 0),
			math.min(range['end'] or state.duration --[[@as number]], state.duration),
		}
	end
	table.sort(ranges, function(a, b) return a[1] < b[1] end)
	if bof then ranges[1][1] = 0 end
	if eof then ranges[#ranges][2] = state.duration end
	-- Invert cached ranges into uncached ranges, as that's what we're rendering
	local inverted_ranges = {{0, state.duration}}
	for _, cached in pairs(ranges) do
		inverted_ranges[#inverted_ranges][2] = cached[1]
		inverted_ranges[#inverted_ranges + 1] = {cached[2], state.duration}
	end
	uncached_ranges = {}
	local last_range = nil
	for _, range in ipairs(inverted_ranges) do
		if last_range and last_range[2] + 0.5 > range[1] then -- fuse ranges
			last_range[2] = range[2]
		else
			if range[2] - range[1] > 0.5 then -- skip short ranges
				uncached_ranges[#uncached_ranges + 1] = range
				last_range = range
			end
		end
	end

	set_state('uncached_ranges', uncached_ranges)
end)
mp.observe_property('display-fps', 'native', observe_display_fps)
mp.observe_property('estimated-display-fps', 'native', update_render_delay)
mp.observe_property('eof-reached', 'native', create_state_setter('eof_reached'))
mp.observe_property('core-idle', 'native', create_state_setter('core_idle'))

--[[ KEY BINDS ]]

-- Adds a key binding that respects rerouting set by `key_binding_overwrites` table.
---@param name string
---@param callback fun(event: table)
---@param flags nil|string
function bind_command(name, callback, flags)
	mp.add_key_binding(nil, name, function(...)
		if key_binding_overwrites[name] then
			mp.command(key_binding_overwrites[name])
		else
			callback(...)
		end
	end, flags)
end

bind_command('toggle-ui', function() Elements:toggle({'timeline', 'controls', 'volume', 'top_bar'}) end)
bind_command('flash-ui', function() Elements:flash({'timeline', 'controls', 'volume', 'top_bar'}) end)
bind_command('flash-timeline', function() Elements:flash({'timeline'}) end)
bind_command('flash-top-bar', function() Elements:flash({'top_bar'}) end)
bind_command('flash-volume', function() Elements:flash({'volume'}) end)
bind_command('flash-speed', function() Elements:flash({'speed'}) end)
bind_command('flash-pause-indicator', function() Elements:flash({'pause_indicator'}) end)
bind_command('flash-progress', function() Elements:flash({'progress'}) end)
bind_command('toggle-progress', function() Elements:maybe('timeline', 'toggle_progress') end)
bind_command('toggle-title', function() Elements:maybe('top_bar', 'toggle_title') end)
bind_command('decide-pause-indicator', function() Elements:maybe('pause_indicator', 'decide') end)
bind_command('menu', function() toggle_menu_with_items() end)
bind_command('menu-blurred', function() toggle_menu_with_items({mouse_nav = true}) end)
bind_command('keybinds', function()
	if Menu:is_open('keybinds') then
		Menu:close()
	else
		open_command_menu({type = 'keybinds', items = get_keybinds_items(), search_style = 'palette'})
	end
end)
bind_command('download-subtitles', open_subtitle_downloader)
bind_command('load-subtitles', create_track_loader_menu_opener({
	prop = 'sub',
	title = t('Load subtitles'),
	loaded_message = t('Loaded subtitles'),
	allowed_types = itable_join(config.types.video, config.types.subtitle),
}))
bind_command('load-audio', create_track_loader_menu_opener({
	prop = 'audio',
	title = t('Load audio'),
	loaded_message = t('Loaded audio'),
	allowed_types = itable_join(config.types.video, config.types.audio),
}))
bind_command('load-video', create_track_loader_menu_opener({
	prop = 'video',
	title = t('Load video'),
	loaded_message = t('Loaded video'),
	allowed_types = config.types.video,
}))
bind_command('subtitles', create_select_tracklist_type_menu_opener({
	title = t('Subtitles'),
	type = 'sub',
	prop = 'sid',
	enable_prop = 'sub-visibility',
	secondary = {prop = 'secondary-sid', icon = 'vertical_align_top', enable_prop = 'secondary-sub-visibility'},
	load_command = 'script-binding ui_glass/load-subtitles',
	download_command = 'script-binding ui_glass/download-subtitles',
}))
bind_command('audio', create_select_tracklist_type_menu_opener({
	title = t('Audio'), type = 'audio', prop = 'aid', load_command = 'script-binding ui_glass/load-audio',
}))
bind_command('video', create_select_tracklist_type_menu_opener({
	title = t('Video'), type = 'video', prop = 'vid', load_command = 'script-binding ui_glass/load-video',
}))
bind_command('playlist', create_self_updating_menu_opener({
	title = t('Playlist'),
	type = 'playlist',
	list_prop = 'playlist',
	footnote = t('Paste path or url to add.') .. ' ' .. t('%s to reorder.', 'ctrl+up/down/pgup/pgdn/home/end'),
	serializer = function(playlist)
		local items = {}
		local force_filename = mp.get_property_native('osd-playlist-entry') == 'filename'
		for index, item in ipairs(playlist) do
			local title = type(item.title) == 'string' and #item.title > 0 and item.title or false
			items[index] = {
				title = (not force_filename and title) and title
					or (is_protocol(item.filename) and item.filename or serialize_path(item.filename).basename),
				hint = tostring(index),
				active = item.current,
				value = index,
			}
		end
		return items
	end,
	on_activate = function(event) mp.commandv('set', 'playlist-pos-1', tostring(event.value)) end,
	on_paste = function(event) mp.commandv('loadfile', tostring(event.value), 'append') end,
	on_key = function(event)
		if event.id == 'ctrl+c' and event.selected_item then
			local payload = mp.get_property_native('playlist/' .. (event.selected_item.value - 1) .. '/filename')
			set_clipboard(payload)
		end
	end,
	on_move = function(event)
		local from, to = event.from_index, event.to_index
		mp.commandv('playlist-move', tostring(from - 1), tostring(to - (to > from and 0 or 1)))
	end,
	on_remove = function(event) mp.commandv('playlist-remove', tostring(event.value - 1)) end,
}))
bind_command('chapters', create_self_updating_menu_opener({
	title = t('Chapters'),
	type = 'chapters',
	list_prop = 'chapter-list',
	active_prop = 'chapter',
	serializer = function(chapters, current_chapter)
		local items = {}
		chapters = normalize_chapters(chapters)
		for index, chapter in ipairs(chapters) do
			items[index] = {
				title = chapter.title or '',
				hint = format_time(chapter.time, state.duration),
				value = index,
				active = index - 1 == current_chapter,
			}
		end
		return items
	end,
	on_activate = function(event) mp.commandv('set', 'chapter', tostring(event.value - 1)) end,
}))
bind_command('editions', create_self_updating_menu_opener({
	title = t('Editions'),
	type = 'editions',
	list_prop = 'edition-list',
	active_prop = 'current-edition',
	serializer = function(editions, current_id)
		local items = {}
		for _, edition in ipairs(editions or {}) do
			local edition_id_1 = tostring(edition.id + 1)
			items[#items + 1] = {
				title = edition.title or t('Edition %s', edition_id_1),
				hint = edition_id_1,
				value = edition.id,
				active = edition.id == current_id,
			}
		end
		return items
	end,
	on_activate = function(event) mp.commandv('set', 'edition', event.value) end,
}))
bind_command('show-in-directory', function()
	-- Ignore URLs
	if not state.path or is_protocol(state.path) then return end

	if state.platform == 'windows' then
		utils.subprocess_detached({args = {'explorer', '/select,', state.path .. ' '}, cancellable = false})
	elseif state.platform == 'darwin' then
		utils.subprocess_detached({args = {'open', '-R', state.path}, cancellable = false})
	elseif state.platform == 'linux' then
		local result = utils.subprocess({args = {'nautilus', state.path}, cancellable = false})

		-- Fallback opens the folder with xdg-open instead
		if result.status ~= 0 then
			utils.subprocess({args = {'xdg-open', serialize_path(state.path).dirname}, cancellable = false})
		end
	end
end)
bind_command('stream-quality', open_stream_quality_menu)
bind_command('open-file', open_open_file_menu)
bind_command('shuffle', function()
	set_state('shuffle', not state.shuffle)
	mp.osd_message(state.shuffle and t('Shuffle ON') or t('Shuffle OFF'))
end)
bind_command('items', function()
	if state.has_playlist then
		mp.command('script-binding ui_glass/playlist')
	else
		mp.command('script-binding ui_glass/open-file')
	end
end)
bind_command('next', function() navigate_item(1) end)
bind_command('prev', function() navigate_item(-1) end)
bind_command('next-file', function() navigate_directory(1) end)
bind_command('prev-file', function() navigate_directory(-1) end)
bind_command('first', function()
	if state.has_playlist then
		mp.commandv('set', 'playlist-pos-1', '1')
	else
		load_file_index_in_current_directory(1)
	end
end)
bind_command('last', function()
	if state.has_playlist then
		mp.commandv('set', 'playlist-pos-1', tostring(state.playlist_count))
	else
		load_file_index_in_current_directory(-1)
	end
end)
bind_command('first-file', function() load_file_index_in_current_directory(1) end)
bind_command('last-file', function() load_file_index_in_current_directory(-1) end)
bind_command('delete-file-prev', function() delete_file_navigate(-1) end)
bind_command('delete-file-next', function() delete_file_navigate(1) end)
bind_command('delete-file-quit', function()
	mp.command('stop')
	if state.path and not is_protocol(state.path) then delete_file(state.path) end
	mp.command('quit')
end)
bind_command('menu-prev', function() Elements:maybe('menu', 'navigate_by_items', -1) end)
bind_command('menu-next', function() Elements:maybe('menu', 'navigate_by_items', 1) end)
bind_command('menu-prev-page', function() Elements:maybe('menu', 'navigate_by_page', -1) end)
bind_command('menu-next-page', function() Elements:maybe('menu', 'navigate_by_page', 1) end)
bind_command('menu-start', function() Elements:maybe('menu', 'navigate_by_items', -math.huge) end)
bind_command('menu-end', function() Elements:maybe('menu', 'navigate_by_items', math.huge) end)
bind_command('menu-activate', function() Elements:maybe('menu', 'activate_selected_item') end)
bind_command('menu-back', function() Elements:maybe('menu', 'back') end)
bind_command('audio-device', create_self_updating_menu_opener({
	title = t('Audio devices'),
	type = 'audio-device-list',
	list_prop = 'audio-device-list',
	active_prop = 'audio-device',
	serializer = function(audio_device_list, current_device)
		current_device = current_device or 'auto'
		local ao = mp.get_property('current-ao') or ''
		local items = {}
		for _, device in ipairs(audio_device_list) do
			if device.name == 'auto' or string.match(device.name, '^' .. ao) then
				local hint = string.match(device.name, ao .. '/(.+)')
				if not hint then hint = device.name end
				items[#items + 1] = {
					title = device.description:sub(1, 7) == 'Default'
						and t('Default %s', device.description:sub(9))
						or device.description,
					hint = hint,
					active = device.name == current_device,
					value = device.name,
				}
			end
		end
		return items
	end,
	on_activate = function(event) mp.commandv('set', 'audio-device', event.value) end,
}))
bind_command('paste', function()
	local has_playlist = mp.get_property_native('playlist-count') > 1
	mp.commandv('script-binding', 'ui_glass/paste-to-' .. (has_playlist and 'playlist' or 'open'))
end)
bind_command('paste-to-open', function()
	local payload = get_clipboard()
	if payload then mp.commandv('loadfile', payload) end
end)
bind_command('paste-to-playlist', function()
	-- If there's no file loaded, we use `paste-to-open`, which both opens and adds to playlist
	if state.is_idle then
		mp.commandv('script-binding', 'ui_glass/paste-to-open')
	else
		local payload = get_clipboard()
		if payload then
			mp.commandv('loadfile', payload, 'append')
			mp.commandv('show-text', t('Added to playlist') .. ': ' .. payload, 3000)
		end
	end
end)
bind_command('copy-to-clipboard', function()
	if state.path then
		set_clipboard(state.path)
	else
		mp.commandv('show-text', t('Nothing to copy'), 3000)
	end
end)
bind_command('open-config-directory', function()
	local config_path = mp.command_native({'expand-path', '~~/mpv.conf'})
	local config = serialize_path(normalize_path(config_path))

	if config then
		local args

		if state.platform == 'windows' then
			args = {'explorer', '/select,', config.path}
		elseif state.platform == 'darwin' then
			args = {'open', '-R', config.path}
		elseif state.platform == 'linux' then
			args = {'xdg-open', config.dirname}
		end

		utils.subprocess_detached({args = args, cancellable = false})
	else
		msg.error('Couldn\'t serialize config path "' .. config_path .. '".')
	end
end)
bind_command('update', function()
	if not Elements:has('updater') then require('elements/Updater'):new() end
end)

--[[ MESSAGE HANDLERS ]]

mp.register_script_message('show-submenu', function(id) toggle_menu_with_items({submenu = id}) end)
mp.register_script_message('show-submenu-blurred', function(id)
	toggle_menu_with_items({submenu = id, mouse_nav = true})
end)
mp.register_script_message('open-menu', function(json, submenu_id)
	local data = utils.parse_json(json)
	if type(data) ~= 'table' or type(data.items) ~= 'table' then
		msg.error('open-menu: received json didn\'t produce a table with menu configuration')
	else
		open_command_menu(data, {submenu = submenu_id, on_close = data.on_close})
	end
end)
mp.register_script_message('update-menu', function(json)
	local data = utils.parse_json(json)
	if type(data) ~= 'table' or type(data.items) ~= 'table' then
		msg.error('update-menu: received json didn\'t produce a table with menu configuration')
	else
		local menu = data.type and Menu:is_open(data.type)
		if menu then menu:update(data) end
	end
end)
mp.register_script_message('select-menu-item', function(type, item_index, menu_id)
	local menu = Menu:is_open(type)
	local index = tonumber(item_index)
	if menu and index and not menu.mouse_nav then
		index = round(index)
		if index > 0 and index <= #menu.current.items then
			menu:select_index(index, menu_id)
			menu:scroll_to_index(index, menu_id, true)
		end
	end
end)
mp.register_script_message('close-menu', function(type)
	if Menu:is_open(type) then Menu:close() end
end)
mp.register_script_message('menu-action', function(name, ...)
	local menu = Menu:is_open()
	if menu then
		local method = ({
			['search-cancel'] = 'search_cancel',
			['search-query-update'] = 'search_query_update',
		})[name]
		if method then menu[method](menu, ...) end
	end
end)
mp.register_script_message('thumbfast-info', function(json)
	local data = utils.parse_json(json)
	if type(data) ~= 'table' or not data.width or not data.height then
		thumbnail.disabled = true
		msg.error('thumbfast-info: received json didn\'t produce a table with thumbnail information')
	else
		thumbnail = data
		request_render()
	end
end)
mp.register_script_message('set', function(name, value)
	external[name] = value
	Elements:trigger('external_prop_' .. name, value)
end)
mp.register_script_message('toggle-elements', function(elements) Elements:toggle(comma_split(elements)) end)
mp.register_script_message('set-min-visibility', function(visibility, elements)
	local fraction = tonumber(visibility)
	local ids = comma_split(elements and elements ~= '' and elements or 'timeline,controls,volume,top_bar')
	if fraction then Elements:set_min_visibility(clamp(0, fraction, 1), ids) end
end)
mp.register_script_message('flash-elements', function(elements) Elements:flash(comma_split(elements)) end)
mp.register_script_message('overwrite-binding', function(name, command) key_binding_overwrites[name] = command end)
mp.register_script_message('disable-elements', function(id, elements) Manager:disable(id, elements) end)

-- 2026-12-27（分支 stats-display）：统计页由 scripts/stats.lua 采集数据、处理按键，
-- 这里只负责把三列内容交给 elements/Stats 用菜单同款玻璃风格画出来（打开时创建元素、关闭时移除）。
mp.register_script_message('stats-update', function(json)
	local data = utils.parse_json(json)
	if type(data) ~= 'table' or type(data.rows) ~= 'table' then
		msg.error('stats-update: received json didn\'t produce a table with stats rows')
		return
	end
	if not Elements:has('stats') then require('elements/Stats'):new() end
	Elements:maybe('stats', 'update_data', data)
	request_render()
end)
mp.register_script_message('stats-scroll', function(delta)
	local d = tonumber(delta)
	if d and Elements:has('stats') then Elements:maybe('stats', 'scroll_by', d) end
end)
mp.register_script_message('stats-hide', function()
	if Elements:has('stats') then Elements:remove('stats') end
end)

--[[ ELEMENTS ]]

-- Dynamic elements
local constructors = {
	window_border = require('elements/WindowBorder'),
	buffering_indicator = require('elements/BufferingIndicator'),
	pause_indicator = require('elements/PauseIndicator'),
	top_bar = require('elements/TopBar'),
	timeline = require('elements/Timeline'),
	controls = options.controls and options.controls ~= 'never' and require('elements/Controls'),
	volume = itable_index_of({'left', 'right'}, options.volume) and require('elements/Volume'),
}

-- Required elements
require('elements/Curtain'):new()

-- Element manager
-- Handles creating and destroying elements based on disabled_elements user+script config.
Manager = {
	-- Managed disable-able element IDs
	_ids = itable_join(table_keys(constructors), {'idle_indicator', 'audio_indicator'}),
	---@type table<string, string[]> A map of clients and a list of element ids they disable
	_disabled_by = {},
	---@type table<string, boolean>
	disabled = {},
}

-- Set client and which elements it wishes disabled. To undo just pass an empty `element_ids` for the same `client`.
---@param client string
---@param element_ids string|string[]|nil `foo,bar` or `{'foo', 'bar'}`.
function Manager:disable(client, element_ids)
	self._disabled_by[client] = comma_split(element_ids)
	---@diagnostic disable-next-line: deprecated
	self.disabled = create_set(itable_join(unpack(table_values(self._disabled_by))))
	self:_commit()
end

function Manager:_commit()
	-- Create and destroy elements as needed
	for _, id in ipairs(self._ids) do
		local constructor = constructors[id]
		if not self.disabled[id] then
			if not Elements:has(id) and constructor then constructor:new() end
		else
			Elements:maybe(id, 'destroy')
		end
	end

	-- We use `on_display` event to tell elements to update their dimensions
	Elements:trigger('display')
end

-- Initial commit
Manager:disable('user', options.disable_elements)
