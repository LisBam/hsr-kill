extends RefCounted
## 首页装饰只读控件的当前状态，导航、启动与存档仍由 MainMenu 管理。
const ART := preload("res://scripts/ui/menu_art.gd")
## 标题和摘要对齐纸面内框，卡片滚动时给选中光边预留空间。
const CARD_PADDING := 11
## 滚动边缘静态渐隐宽度，最后一张完整显示时关闭。
const FADE_WIDTH := 76
## 右侧露出下一张卡片，悬停时不会改变可点击范围。
const EDGE_EXTENSION := 53

## 一次性装配标题、滚动窗口及摘要星标。传入已完成节点绑定的主菜单。
static func install(menu: Control) -> void:
	# 导航分隔线位于四个栏目之后，右侧保留背景留白。
	var divider: Control = menu.get_node("%TopNavigationDivider")
	divider.get_parent().move_child(divider, 5)
	# 署名徽签独立于副标题，保持可翻译性。
	var badge := ART.caption(menu.get_node("%MainMenuBrandSubtitle"), "　 同人作品", Rect2(52, 0, 60, 15), 10, ART.GOLD)
	ART.ornament(badge, preload("res://assets/ui/menu/spark.svg"), Rect2(2, 1, 13, 13))
	badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	badge.add_theme_stylebox_override("normal", ART.flat(Color("463c31"), Color.TRANSPARENT, 9))
	ART.bold(menu.get_node("%MainMenuTitle"))
	ART.bold(menu.get_node("%MainMenuModeTitle"))
	# 纸面星标随标题长度重排，避免挡住较长的模式名。
	var title: Label = menu.get_node("%MainMenuModeTitle")
	title.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	# 图标始终位于标题右侧，不参与外层 VBox 的最小尺寸计算。
	var spark := ART.ornament(title, preload("res://assets/ui/menu/spark.svg"), Rect2(9, 5, 26, 26))
	spark.set_anchors_preset(Control.PRESET_TOP_RIGHT, true)
	# 分组标题沿用原生标签，英文与金线仅做视觉层级。
	var heading: Label = menu.get_node("%MainMenuModeListTitle")
	ART.bold(heading)
	ART.caption(heading, "MODE SELECTION", Rect2(11, 40, 180, 18), 13, Color("ddc8a2"))
	ART.ornament(heading, ART.RULE, Rect2(108, 20, 196, 14))
	# 让滚动区域延伸至屏幕右缘，摘要保留独立安全边距。
	var scroll: ScrollContainer = menu.get_node("%MainMenuModeScroll")
	# 包装层只负责延展，不裁剪按钮上方及下方的外发光。
	var window := Control.new()
	window.name = "ModeWindow"
	window.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.get_parent().add_child(window)
	scroll.reparent(window, false)
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.offset_right = EDGE_EXTENSION
	scroll.get_h_scroll_bar().self_modulate.a = 0.1
	scroll.offset_top = 10
	# 弱化被裁切的下一张模式卡，仅随滚动值和滚动范围更新。
	var fade := ART.ornament(window, preload("res://assets/ui/menu/fade.svg"), Rect2(EDGE_EXTENSION - FADE_WIDTH, 10, FADE_WIDTH, 0))
	fade.set_anchors_preset(Control.PRESET_RIGHT_WIDE, true)
	# 末端留出整张模式卡，避免虚化当前选中的最后一张。
	var bar := scroll.get_h_scroll_bar()
	bar.value_changed.connect(func(value: float) -> void: fade.visible = value + bar.page < bar.max_value - CARD_PADDING)
	bar.changed.connect(func() -> void: fade.visible = bar.value + bar.page < bar.max_value - CARD_PADDING)
	# 横向内容留白保证第一和最后一张卡的勾选框完整。
	var padding := StyleBoxEmpty.new()
	padding.content_margin_left = CARD_PADDING
	padding.content_margin_right = CARD_PADDING
	scroll.add_theme_stylebox_override("panel", padding)
	for card: Button in menu.get_node("%ModeCardsVBox").get_children():
		card.get_child(1).self_modulate.a = 0.0

## 刷新经典主题的颜色和状态贴图，使用原生按钮管理焦点和键鼠输入。
static func refresh(menu: Control) -> void:
	# 导航保持暗底，图标与中文标题配合浅色描金。
	var bar: PanelContainer = menu.get_node("%MainMenuTopNavigation")
	# 沿用其他主题的面板边距，避免换肤时导航跳动。
	var rail := ART.texture(preload("res://assets/ui/menu/rail.svg"))
	bar.add_theme_stylebox_override("panel", rail)
	rail.content_margin_left = 15
	rail.content_margin_right = 19
	for icon: Button in [menu.get_node("%MenuQuickSettings"), menu.get_node("%MenuQuit")]:
		ART.tint(icon, Color("e5d6b8"))
		icon.add_theme_color_override("icon_hover_color", Color.WHITE)
		icon.add_theme_stylebox_override("hover", ART.flat(Color("ffffff16"), Color.TRANSPARENT))
	(menu.get_node("%MainMenuTitle") as Label).add_theme_color_override("font_color", Color("f0d39c"))
	(menu.get_node("%MainMenuModeList").get_theme_stylebox("panel") as StyleBoxFlat).set_content_margin_all(0)
	menu.get_node("%MainMenuFrame").add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	# 标题底部的英文另行绘制，中文内距同时对齐第一张卡。
	var header: Label = menu.get_node("%MainMenuModeListTitle")
	header.add_theme_color_override("font_color", ART.LIGHT)
	header.add_theme_color_override("font_shadow_color", Color("000000b0"))
	# 标题上边距给车厢背景留出呼吸空间。
	var spacing := StyleBoxEmpty.new()
	spacing.content_margin_top = 11
	spacing.content_margin_left = CARD_PADDING
	header.add_theme_stylebox_override("normal", spacing)
	# 暗色主题使用主题自身的纸面和文字；经典主题使用静态页脚。
	var start: Button = menu.get_node("%StartGameButton")
	# 继续上次游戏的副标题由存档状态驱动。
	menu.get_node("%MainMenuPreviewPanel").add_theme_stylebox_override("panel", ART.texture(ART.PAPER))
	ART.actions(start, menu.get_node("%MainMenuSettingsButton"), "START GAME" if start.text == "开始游戏" else "CONTINUE")
	ART.skin(menu.get_node("%MainMenuLanButton"), preload("res://assets/ui/menu/pill.svg"), ART.INK)
	for button: Button in [menu.get_node("%MainMenuSettingsButton"), menu.get_node("%MainMenuLanButton")]:
		button.icon = preload("res://assets/ui/menu/gear.svg") if button.name == &"MainMenuSettingsButton" else preload("res://assets/ui/menu/network.svg")
		button.icon_alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.add_theme_constant_override("h_separation", 6)
		for state: String in ART.STATES:
			button.get_theme_stylebox(state).content_margin_left = 17
			button.get_theme_stylebox(state).content_margin_right = 17
	menu.get_node("%MainMenuModeSummaryPanel").get_theme_stylebox("panel").set_content_margin_all(0)
	menu.get_node("%MainMenuActionPanel").get_theme_stylebox("panel").set_content_margin_all(0)
