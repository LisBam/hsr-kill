class_name UIStyleRegistry
extends RefCounted

## 共用文字色板，战斗信息栏使用深底主色以保障读数对比度。
const TYPE := preload("res://scripts/autoload/typography.gd")

## UI 风格注册表。该类只维护风格标识、显示名称与配色数据，不读取场景节点、对局状态或玩家设置。

## 配色说明中的旧风格名称仅用于识别历史配置。当前唯一有效项为经典主题，局外纸面和战斗炭灰均直接存入同一张表。
## 黑白太空风格的稳定标识；作为默认风格使用，修改字符串会使旧设置无法继续匹配。
## 当前显示为“崩铁风格”；稳定标识继续沿用 `space_mono`，保证旧设置无需迁移即可自动使用新版视觉。

## 暖木十周年风格的稳定标识；用于保留项目原有深青、木色与暗金配色。
## 设置显示名调整为“暖木家园”，稳定标识继续保留以兼容已有设置数据。

## 高级黑金风格的稳定标识；用于承载参考图的蓝黑框架、石墨灰层级、暗铜细边与灰米文字语义。

## 经典主题稳定标识；沿用纸金主菜单，战斗表面与正文同步使用暖色纸面，运行时由设置菜单选择。
## 战斗当前采用ffddb75a之前版本的炭灰、暖黑与古金色，历史说明保留，实际配色以本主题覆盖为准。
const STYLE_CLASSIC: String = "classic"

## 夜间主题稳定标识；保留纸金的深色战斗配色，并让局外菜单使用同一石墨色系。

## 新安装与未识别设置使用的默认风格；黑白太空风格强调近黑背景、银白边框与星空层次。
## 当前默认视觉提取参考界面的黑色厚框、雾面深灰内容区与低饱和金色装饰；浅色只保留给卡牌和装备信息面，避免大面积亮底抢夺焦点。
## 纸金视觉以米白内容面、炭黑导航和香槟金强调形成层级；旧描述保留作历史语义说明，实际取值以配色表为准。
## 战斗窗口单独使用battle_前缀的深石墨表面与暗金按钮；局外纸面配色独立保留。
## 默认采用经典主题；首次启动、缺失或非法设置均回退经典，已保存的有效主题继续按稳定ID恢复。
const DEFAULT_STYLE_ID: String = STYLE_CLASSIC

## 设置菜单中的固定风格顺序；默认风格置于首项，后续新增风格只需在注册表追加标识与配色。
const STYLE_ORDER: Array[String] = [STYLE_CLASSIC]

## 风格显示名称；仅用于设置菜单与文档展示，不参与配色查询或场景判断。
const STYLE_DISPLAY_NAMES: Dictionary = {
	STYLE_CLASSIC: "经典主题",
}

## 派生主题的基础配色；只允许一层继承，未覆盖语义复用原主题，避免复制身份色、牌面和原画参数。
## 经典主题已包含全部语义值，不再依赖派生关系。

## 全部 UI 风格配色；键名表示长期稳定的视觉语义，组件只能按语义取色，不能依赖具体主题名称。
##
## 【高科技黑蓝配色键】`yinlang_windows`（银狼的组合窗口与造牌窗口）不使用主题的金属/玉石语义，
## 而是读取下面四个专用键，从而在任何主题下都保持「黑底 + 蓝青发光」的科技感：
## - `tech_panel`：窗口主面板底色；近黑的深蓝，承载列表与输入区。
## - `tech_border`：窗口与分组描边色；中饱和蓝，用于框体与分隔线。
## - `tech_accent`：选中、可确认与高亮色；亮青蓝，用于选中项、光标与确定按钮。
## - `tech_grid`：窗口内衬网格与条纹色；低饱和深蓝，只做纹理不抢内容。
## 三个主题各有一份取值以保持整体和谐，但都落在黑蓝色域内，因此窗口观感在切换主题时保持稳定。
## 纸金材质的科技语义采用炭黑与香槟金；其余深色主题继续使用黑蓝色域，深底文字统一通过on_dark读取。
const STYLE_PALETTES: Dictionary = {
	STYLE_CLASSIC: {
		"table_inset": 14.0,
		"rail_width": 6.0,
		"table_corner_radius": 30.0,
		"center_ornament_radius": 150.0,
		"ornament_opacity": 0.16,
		"mode_selected_background_darkening": 0.06,
		"outer_background": Color("252525"),
		"outer_background_secondary": Color("252525"),
		"table_surface": Color("e7e5e1"),
		"table_inner": Color("e7e5e1"),
		# 局内桌面独立于局外纸面；深石墨边缘与略亮中心承担静态纵深，不影响布局或主题ID。
		# 以下颜色只供战斗适配器消费；首页、设置、图鉴继续读取原有无前缀语义。
		"player_identity_background": Color("24292e"),
		"player_identity_unknown": Color("d5cebf"),
		# 原画调色只作用于Artwork节点；0.38边缘遮光不覆盖体力、身份、选中反馈与牌背。
		# 原画保真契约：白色乘算与零暗角保持贴图原始亮度，仅框架及信息底板参与换肤。
		"player_artwork_tint": Color("ffffff"),
		"player_artwork_edge_shade": 0.0,
		"rail": Color("282725"),
		"rail_highlight": Color("bbb09a"),
		"sky": Color("e7e5e1"),
		"star": Color("aa9160"),
		"mountain": Color("e7e5e1"),
		"building": Color("e7e5e1"),
		"ornament": Color("b5a17c"),
		"space_grid": Color("00000000"),
		"backdrop_shade": Color("00000000"),
		"ornament_overlay": Color("b5a17c20"),
		"panel": Color("faf8f3"),
		"metal_panel": Color("f5f2eb"),
		"jade_panel": Color("eeebe4"),
		"border": Color("b9a47d"),
		"accent": TYPE.GOLD,
		"legal_target": Color("8d7043"),
		"danger": Color("ac4545"),
		"identity_leader": Color("ef4f55"),
		"identity_rebel": Color("44ca67"),
		"identity_loyalist": Color("e4c84f"),
		"identity_renegade": Color("5e85ce"),
		"identity_landlord": Color("ef4f55"),
		"identity_peasant": Color("44ca67"),
		"identity_blue": Color("5e85ce"),
		"identity_red": Color("ef4f55"),
		"navigation_button": Color("282725"),
		"mode_list_panel": Color("00000000"),
		"mode_button": Color("fdfbf6"),
		"secondary_button": Color("eee9df"),
		"action_button": Color("e6d4ae"),
		# 主操作使用暗金实底与亮字；强调描边独立，避免大块浅金接近白色。
		"disabled_button": Color("dfdcd5"),
		"disabled_button_border": Color("cbc6bc"),
		"disabled_button_font": Color("878075"),
		"button_font": TYPE.INK,
		"button_hover_font": Color("171613"),
		"button_pressed_font": Color("2a251c"),
		"text_primary": TYPE.INK,
		"text_secondary": TYPE.SECONDARY,
		"text_muted": Color("797267"),
		"text_guide": TYPE.GUIDE,
		"skill_available_background": Color("ead5a8"),
		"skill_idle_background": Color("e6e1d7"),
		"skill_idle_border": Color("b8ab94"),
		"shade": Color("242320ad"),
		"selection_panel": Color("f8f5ee"),
		"selection_section": Color("8b6d38"),
		"end_play_button": Color("eed3c9"),
		"end_play_border": Color("af5547"),
		"suppressed_button": Color("ded9d0"),
		"suppressed_border": Color("a69c8b"),
		"tech_panel": Color("282725"),
		"tech_border": Color("9e8966"),
		"tech_accent": Color("d5b67a"),
		"tech_grid": Color("403a30"),
		"on_dark": TYPE.LIGHT,
		"on_dark_muted": TYPE.MUTED,
		"paper_theme": true,
		"is_monochrome": false,
		"uses_space_grid": false,
		"uses_starfield": false,
		"uses_scenery": false,
		# 菜单保持基础主题；以下战斗覆盖让纸面、暖金按钮与深色正文保持一致。
		# 大面积表面使用低亮度暖灰与米褐，面板略亮于桌面，正文和金色引导同步压深以保持阅读对比。
		# 装备栏属于牌桌表面；有牌和空槽均使用暖色底与深色文字。
		# 战斗覆盖以ffddb75a提交前的a61e4959纸金前身配色为准；主菜单继续继承现有纸金语义。
		# 在历史深色基底上统一炭黑、香槟金和米白文字，与主菜单深色框及品牌强调同色；只调整battle_颜色。
		"battle_outer_background": Color("252525"),
		"battle_outer_background_secondary": Color("252525"),
		"battle_table_surface": Color("282725"),
		"battle_table_inner": Color("34322e"),
		"battle_rail": Color("282725"),
		"battle_rail_highlight": Color("5b5347"),
		"battle_sky": Color("34322e"),
		"battle_star": Color("d5b67a"),
		"battle_mountain": Color("34322e"),
		"battle_building": Color("34322e"),
		"battle_ornament": Color("b9a47d"),
		"battle_space_grid": Color("00000000"),
		"battle_backdrop_shade": Color("00000000"),
		"battle_ornament_overlay": Color("d5b67a1f"),
		"battle_panel": Color("282725f2"),
		"battle_metal_panel": Color("242321f7"),
		"battle_jade_panel": Color("302e29f2"),
		"battle_border": Color("b9a47d"),
		"battle_accent": TYPE.GOLD,
		"battle_legal_target": Color("f0dba9"),
		"battle_danger": Color("ef6268"),
		"battle_identity_leader": Color("ef4f55"),
		"battle_identity_rebel": Color("44ca67"),
		"battle_identity_loyalist": Color("e4c84f"),
		"battle_identity_renegade": Color("5e85ce"),
		"battle_identity_landlord": Color("ef4f55"),
		"battle_identity_peasant": Color("44ca67"),
		"battle_identity_blue": Color("5e85ce"),
		"battle_identity_red": Color("ef4f55"),
		"battle_navigation_button": Color("242321f2"),
		"battle_mode_list_panel": Color("242321f2"),
		"battle_mode_button": Color("403b32"),
		"battle_secondary_button": Color("34312bf2"),
		"battle_action_button": Color("3e372c"),
		"battle_disabled_button": Color("1f1e1b"),
		"battle_disabled_button_border": Color("5b5348"),
		"battle_disabled_button_font": Color("968b79"),
		"battle_button_font": TYPE.LIGHT,
		"battle_button_hover_font": Color("fffaf0"),
		"battle_button_pressed_font": Color("ead8b2"),
		"battle_text_primary": TYPE.LIGHT,
		"battle_text_secondary": TYPE.MUTED,
		"battle_text_muted": Color("a99d8a"),
		"battle_text_guide": TYPE.GOLD,
		"battle_player_background": Color("242321f2"),
		"battle_player_current_background": Color("363127f5"),
		"battle_player_operator_background": Color("493e27f7"),
		"battle_player_disabled_background": Color("201f1d"),
		"battle_player_disabled_border": Color("615b52"),
		"battle_health_full": Color("44ca67"),
		"battle_health_warning": Color("e4c84f"),
		"battle_health_danger": Color("ef4f55"),
		"battle_health_lost": Color("34312d"),
		"battle_health_shield": Color("a7adb7"),
		"battle_health_shadow": Color("0b0b0b"),
		"battle_health_number": Color("f4f1e8"),
		"battle_health_frame_background": Color("1c1b19"),
		"battle_health_frame_border": Color("bfa86c"),
		"battle_faction_neutral": Color("6e7785"),
		"battle_hand_badge_background": Color("2b2926"),
		"battle_hand_badge_border": Color("d4b55f"),
		"battle_equipment_background": Color("eeeae2"),
		"battle_equipment_hover_background": Color("fffaf0"),
		"battle_equipment_empty_background": Color("242321e8"),
		"battle_equipment_border": Color("b49c63"),
		"battle_equipment_empty_border": Color("75694fa6"),
		"battle_equipment_text": Color("292621"),
		"battle_equipment_empty_text": Color("aaa294"),
		"battle_zone_abolished_background": Color("3b2022f2"),
		"battle_zone_abolished_border": Color("ef6268"),
		"battle_zone_abolished_text": Color("ffd2d4"),
		"battle_card_paper": Color("f4f1e9"),
		"battle_card_wooden_ox_paper": Color("e9eee6"),
		"battle_card_disabled_border": Color("726d65"),
		"battle_card_text": Color("302d29"),
		"battle_card_red_suit": Color("b43c42"),
		"battle_card_basic": Color("b65350"),
		"battle_card_trick": Color("4e7fa7"),
		"battle_card_equipment": Color("a98d55"),
		"battle_card_fire": Color("d66a46"),
		"battle_card_thunder": Color("5e85ce"),
		"battle_card_back_background": Color("1d1d1d"),
		"battle_card_back_center": Color("393328"),
		"battle_card_back_title": Color("f4f1e8"),
		"battle_card_back_subtitle": Color("c9ae6b"),
		"battle_skill_available_background": Color("51432f"),
		"battle_skill_idle_background": Color("2d2a25"),
		"battle_skill_idle_border": Color("998568"),
		"battle_shade": Color("000000d1"),
		"battle_selection_panel": Color("282725f2"),
		"battle_selection_section": Color("d5b67a"),
		"battle_taken_label_background": Color("24211de8"),
		"battle_target_line": Color("f1dfaa"),
		"battle_end_play_button": Color("7d3431"),
		"battle_end_play_border": Color("e06a61"),
		"battle_suppressed_button": Color("282725"),
		"battle_suppressed_border": Color("6b6050"),
		"battle_tech_panel": Color("282725f2"),
		"battle_tech_border": Color("554630"),
		"battle_tech_accent": Color("d5b67a"),
		"battle_tech_grid": Color("403a30"),
		"battle_primary_button": Color("4a4030"),
		"battle_table_text": TYPE.LIGHT,
		"battle_table_guide": Color("d5b67a"),
		"battle_seat_text": TYPE.GOLD,
		"battle_ornament_opacity": 0.16,
		"battle_panel_border_opacity": 1.0,
		"battle_button_border_opacity": 1.0,
		# 实体牌、武将框和装备条的材质色供复用牌面组件读取，原画调制和几何仍沿用当前配置。
		"player_background": Color("242321f2"),
		"player_current_background": Color("363127f5"),
		"player_operator_background": Color("493e27f7"),
		"player_disabled_background": Color("201f1d"),
		"player_disabled_border": Color("615b52"),
		"health_full": Color("44ca67"),
		"health_warning": Color("e4c84f"),
		"health_danger": Color("ef4f55"),
		"health_lost": Color("34312d"),
		"health_shield": Color("a7adb7"),
		"health_shadow": Color("0b0b0b"),
		"health_number": Color("f4f1e8"),
		"health_frame_background": Color("1c1b19"),
		"health_frame_border": Color("bfa86c"),
		"faction_neutral": Color("6e7785"),
		"hand_badge_background": Color("2b2926"),
		"hand_badge_border": Color("d4b55f"),
		"equipment_background": Color("eeeae2"),
		"equipment_hover_background": Color("fffaf0"),
		"equipment_empty_background": Color("242321e8"),
		"equipment_border": Color("b49c63"),
		"equipment_empty_border": Color("75694fa6"),
		"equipment_text": Color("292621"),
		"equipment_empty_text": Color("aaa294"),
		"zone_abolished_background": Color("3b2022f2"),
		"zone_abolished_border": Color("ef6268"),
		"zone_abolished_text": Color("ffd2d4"),
		"card_paper": Color("f4f1e9"),
		"card_wooden_ox_paper": Color("e9eee6"),
		"card_disabled_border": Color("726d65"),
		"card_text": Color("302d29"),
		"card_red_suit": Color("b43c42"),
		"card_basic": Color("b65350"),
		"card_trick": Color("4e7fa7"),
		"card_equipment": Color("a98d55"),
		"card_fire": Color("d66a46"),
		"card_thunder": Color("5e85ce"),
		"card_back_background": Color("1d1d1d"),
		"card_back_center": Color("393328"),
		"card_back_title": Color("f4f1e8"),
		"card_back_subtitle": Color("c9ae6b"),
		"taken_label_background": Color("24211de8"),
		"target_line": Color("f1dfaa"),
		"card_placeholder": Color("9b9488"),
		# 战斗配色完整继承基础主题；菜单采用相同的石墨表面、浅灰正文和低饱和暖金。
		# 实体牌仍为浅色纸面；其插画占位文字不能使用深色窗口上的浅灰文字。
	},
}


## 返回设置菜单可展示的全部风格标识副本；调用方不能修改注册表中的固定顺序。
static func get_style_ids() -> Array[String]:
	return STYLE_ORDER.duplicate()


## 返回风格的中文显示名称；未知标识回退到默认风格名称，避免设置界面出现技术字符串。
static func get_display_name(style_id: String) -> String:
	# 已规范化的风格标识；保证显示名称与实际可用配色指向同一套注册项。
	var normalized_style_id: String = normalize_style_id(style_id)
	return str(STYLE_DISPLAY_NAMES.get(normalized_style_id, STYLE_DISPLAY_NAMES[DEFAULT_STYLE_ID]))


## 把外部风格标识限制为已注册值；配置缺失、旧存档或拼写错误统一回退默认风格。
static func normalize_style_id(style_id: String) -> String:
	return style_id if STYLE_PALETTES.has(style_id) else DEFAULT_STYLE_ID


## 返回指定风格的一份只读语义值；颜色与布尔标记都通过该入口查询，缺失键使用调用方回退值。
static func get_value(style_id: String, key: String, fallback: Variant = null) -> Variant:
	# 已规范化的风格标识；后续新增设置来源时也不会让组件访问不存在的字典。
	var normalized_style_id: String = normalize_style_id(style_id)
	# 当前风格配色字典；注册表常量只读，调用方只取得单个值而不持有整个字典引用。
	var palette: Dictionary = STYLE_PALETTES.get(normalized_style_id, {}) as Dictionary
	if palette.has(key):
		return palette[key]
	# 基础配色只读回退；显式false、零和透明色均由上面的has判断保留，不被继承值覆盖。
	return fallback


## 返回指定语义颜色；缺失或类型错误时使用调用方提供的安全颜色。
static func get_color(style_id: String, key: String, fallback: Color = Color.WHITE) -> Color:
	# 当前语义值；显式校验 Color 类型，避免布尔配置或错误键被静默转换为透明色。
	var value: Variant = get_value(style_id, key, fallback)
	return value as Color if value is Color else fallback


## 返回指定风格是否采用单色化装饰；语义色如体力警告和红黑花色仍由各组件保留。
static func is_monochrome(style_id: String) -> bool:
	return bool(get_value(style_id, "is_monochrome", false))
