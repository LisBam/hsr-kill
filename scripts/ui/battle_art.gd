extends RefCounted

## 仅由战斗装配器调用。静态九切片随控件重绘，不增加输入节点或逐帧处理。
const ART := preload("res://scripts/ui/menu_art.gd")
## 只装饰主窗口，避免给嵌套的牌区、透明布局面板和牌面附加边框。
const PANELS := [&"TopInfoPanel", &"SelectionFrame", &"MenuPanel", &"LogContentPanel", &"MatchChatFrame", &"CharacterDetailsPanel", &"HoverInformationPanel", &"ReplayNamingPanel", &"ConsoleFrame", &"Frame", &"CardChoiceFrame", &"SettlementFrame", &"OpportunityChoiceFrame"]
## 图标与按钮原文字共用原生布局，保留键盘焦点和命中区域。
const ICONS := {
	"MenuButton":preload("res://assets/ui/battle/gear.svg"),
	"MatchChatButton":preload("res://assets/ui/battle/chat.svg"),
	"AutoManageButton":preload("res://assets/ui/battle/auto.svg"),
	"LogToggleButton":preload("res://assets/ui/battle/log.svg"),
}
## 三项常驻信息的左侧标记。
const INFO := {
	"PhaseLabel":preload("res://assets/ui/battle/round.svg"),
	"CenterTurnLabel":preload("res://assets/ui/battle/deck.svg"),
	"CenterPhaseLabel":preload("res://assets/ui/battle/clock.svg"),
}
## 窗口四角保持固定尺寸。
static var frame := ART.texture(preload("res://assets/ui/battle/frame.svg"), 21)
## 深底按钮内线。
static var edge := ART.texture(preload("res://assets/ui/battle/button.svg"), 10)
## 确认及选中态的象牙色内线。
static var pill_line := ART.flat(Color.TRANSPARENT, Color("ffe8ba9c"), 18)
## 普通强调按钮的切角内框。
static var bright := ART.texture(preload("res://assets/ui/battle/accept.svg"), 10)


## 注册一次绘制信号，避免重复刷新面板时叠加装饰。
static func bind(control: Control) -> void:
	if control.has_meta("battle_trim"):
		return
	if control is Button:
		if control is CheckBox:
			control.add_theme_icon_override("checked", preload("res://assets/ui/battle/tick.svg"))
			control.add_theme_icon_override("unchecked", preload("res://assets/ui/battle/untick.svg"))
			control.add_theme_icon_override("checked_disabled", preload("res://assets/ui/battle/tick.svg"))
			control.add_theme_icon_override("unchecked_disabled", preload("res://assets/ui/battle/untick.svg"))
			return
		if control is OptionButton or control.flat or control.text == "×":
			return
		if ICONS.has(control.name):
			control.icon = ICONS[control.name]
			control.add_theme_constant_override("h_separation", 4)
	elif control is Panel or control is PanelContainer:
		if not control.name in PANELS:
			return
	elif control is RichTextLabel and control.name == &"CharacterSelectionTitle":
		control.add_theme_font_override("normal_font", Typography.SEMIBOLD)
	elif control is Label:
		if control.name == &"Seat":
			# 仅在座次中央显示铭牌，不改变原座次标签的测量宽度。
			var plate := ART.texture(preload("res://assets/ui/battle/seat.svg"))
			plate.expand_margin_left = -35
			plate.expand_margin_right = -35
			control.add_theme_stylebox_override("normal", plate)
			control.add_theme_font_override("font", Typography.SEMIBOLD)
			return
		if control.name == &"LeaderCharacterLabel":
			# 皇冠独立占用上部空间。
			# 身份专用底板由选将组件按公开快照绑定，通用装配器不得覆盖。
			return
		if control.name in [&"TitleLabel", &"Title", &"CardChoiceTitle", &"LogTitle", &"CharacterSelectionTitle"]:
			control.add_theme_font_override("font", Typography.SEMIBOLD)
		elif control.name == &"MenuTitle":
			control.custom_minimum_size.y = 46
			control.vertical_alignment = VERTICAL_ALIGNMENT_TOP
			ART.caption(control, "MENU", Rect2(0, 23, 240, 15), 11, Typography.MUTED).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		elif INFO.has(control.name):
			# 固定图标留白与正文一起参与容器测量。
			var pad := StyleBoxEmpty.new()
			pad.content_margin_left = 23
			control.add_theme_stylebox_override("normal", pad)
		else:
			return
	else:
		return
	control.set_meta("battle_trim", true)
	control.draw.connect(_draw_trim.bind(control))
	control.queue_redraw()


## 读取当前控件尺寸和状态，兼容动态生成的技能、换将及身份选择按钮。
static func _draw_trim(host: Control) -> void:
	# 仅在 CanvasItem 收到重绘请求时取局部矩形。
	var box := Rect2(Vector2.ZERO, host.size)
	if host is Button:
		if host.has_meta("selection_skin") or host.size.x < 42 or host.size.y < 24 or host.text.is_empty():
			return
		# 原生按钮保留底色和文字状态，贴图只补足镶边。
		var chosen := host.get_theme_stylebox("normal") as StyleBoxFlat
		if host.get_parent().name == &"ActionRow":
			# 双线胶囊与原按钮共用矩形，不挤占响应控件空间。
			host.draw_style_box(pill_line, box.grow(-4))
		else:
			host.draw_style_box(bright if chosen != null and chosen.bg_color.get_luminance() > 0.58 and not host.disabled else edge, box)
	elif host is RichTextLabel or (host is Label and host.name in [&"TitleLabel", &"Title", &"CardChoiceTitle", &"LogTitle"]):
		# 标题两侧仅在文字之外有足够余量时绘制金线。
		var extent: float = (host as RichTextLabel).get_content_width() if host is RichTextLabel else (host as Label).get_theme_font("font").get_string_size((host as Label).text, HORIZONTAL_ALIGNMENT_LEFT, -1, host.get_theme_font_size("font_size")).x
		var room: float = (host.size.x - extent) * 0.5 - 20.0
		if room > 38:
			for side: int in [-1, 1]:
				# 从标题向外延伸，长标题不覆盖文字。
				var tip := host.size * 0.5 + Vector2(side * (extent * 0.5 + 14), 0)
				if host is RichTextLabel:
					# 空间不足时缩短两侧渐隐金线，不覆盖长标题。
					var length := minf(room, 105.0)
					var marker := Rect2(tip.x - length + 8 if side < 0 else tip.x - 8, tip.y - 8, length, 16)
					if side > 0:
						marker.size.x = -length
					host.draw_texture_rect(preload("res://assets/ui/battle/title_tip.svg"), marker, false)
					continue
				host.draw_texture_rect(preload("res://assets/ui/menu/spark.svg"), Rect2(tip - Vector2.ONE * 7, Vector2.ONE * 14), false)
				host.draw_line(tip + Vector2(9 * side, 0), tip + Vector2(minf(room, 90) * side, 0), Color("d4ba8277"))
	elif host is Label:
		if INFO.has(host.name):
			# 图标跟随居中文字，而非贴紧框线。
			var icon_x := 1.0 if host.name == &"PhaseLabel" else 14.0
			host.draw_texture_rect(INFO[host.name], Rect2(icon_x, (host.size.y - 17) * 0.5, 17, 17), false)
		else:
			host.draw_line(Vector2(6, 42), Vector2(host.size.x - 6, 42), Color("bda47a88"))
			for side: int in [-1, 1]:
				host.draw_texture_rect(preload("res://assets/ui/menu/spark.svg"), Rect2(host.size.x * 0.5 + side * 40 - 7, 6, 14, 14), false)
	elif host.size.x >= 130 and host.size.y >= 70:
		host.draw_style_box(frame, box)
