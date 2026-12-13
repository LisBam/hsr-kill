extends RefCounted

## 共用排版与表单材质，仅供银狼两种窗口使用。
const WHITE := Color("eaf7ff")
## 标题及分组文字的浅青色，留出与荧光描边的明度差。
const ICE := Color("82edff")
## 非交互附标的辅助色。
const MUTED := Color("7d9ab8")
## 输入聚焦和滚动条的亮青色。
const ACCENT := Color("00f0ff")
## 造牌字段的双行功能标识。
const FIELDS := {"牌名":"NAME", "花色":"SUITS", "点数":"RANK", "效果":"EFFECTS"}
## 分组副标与现有类别逐一对应。
const TYPES := {"basic":"BASIC_CARDS", "trick":"TACTICAL_CARDS", "equipment":"EQUIPMENT"}


## 原标签保留中文，其余元素不参与点击，英文副标与标题宽度独立测量。
static func heading(label: Label, caption: String, pixels: int, group: bool = false) -> HBoxContainer:
	# 标题中轴由排版容器统一计算。
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 8)
	if not group:
		row.add_child(_rail(true, pixels))
	label.add_theme_color_override("font_color", ICE if pixels < 22 else WHITE)
	label.add_theme_font_size_override("font_size", pixels)
	label.add_theme_font_override("font", Typography.BOLD)
	row.add_child(label)
	# 副标使用既有拉丁字体，无需额外字体文件。
	var tag := Label.new()
	tag.name = "Suffix"
	tag.text = "// " + caption
	tag.add_theme_font_override("font", Typography.SEMIBOLD)
	tag.add_theme_color_override("font_color", ICE)
	tag.add_theme_font_size_override("font_size", pixels - 2)
	row.add_child(tag)
	row.add_child(_rail(false, pixels))
	return row


## 细轨靠标题端收束为菱形标记。左右镜像，字体变化后按可用宽度自动调整。
static func _rail(left: bool, pixels: int) -> Control:
	# 装饰轨道伸缩，不挤压标题。
	var rail := Control.new()
	rail.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rail.draw.connect(func() -> void:
		# 限制主标题两侧装饰长度，给浮动图标留白。
		var length := rail.size.x - 6.0 if pixels == 15 else minf(rail.size.x, 47.0 if pixels >= 22 else 85.0)
		# 菱形半径与字号成比例。
		var r := roundf(pixels * 0.28)
		rail.draw_set_transform(Vector2(rail.size.x if left else 0.0, roundf(rail.size.y * 0.5)), 0, Vector2(-1 if left else 1, 1))
		rail.draw_colored_polygon(PackedVector2Array([Vector2(0,0),Vector2(r,r),Vector2(2*r,0),Vector2(r,-r)]), ICE)
		rail.draw_line(Vector2(2*r + 5,0), Vector2(length,0), Color("54bedcb0"), 1.4, true)
		if pixels >= 22:
			rail.draw_line(Vector2(2*r + 5,-4), Vector2(length - 11,-4), Color("60cce684"), 1.6, true)
	)
	return rail


## 双行短标题上下居中，使不同高度的四行保持同一左边线。
static func field(label: Label) -> VBoxContainer:
	# 牌名、花色、点数及效果都使用等宽短栏。
	var column := VBoxContainer.new()
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	column.add_theme_constant_override("separation", -4)
	label.add_theme_color_override("font_color", WHITE)
	label.add_theme_font_override("font", Typography.BOLD)
	column.add_child(label)
	# 英文小标只用于字段识别。
	var tag := Label.new()
	tag.text = "// " + str(FIELDS[label.text])
	tag.add_theme_font_size_override("font_size", 11)
	tag.add_theme_color_override("font_color", MUTED)
	column.add_child(tag)
	return column


## 统一背景与边框，不在原生输入框外覆盖输入区域。
static func box(fill: Color, edge: Color, padding: int) -> StyleBoxFlat:
	# 每次创建独立资源，避免输入框的呼吸阴影影响其它样式。
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = edge
	style.set_border_width_all(1)
	style.set_corner_radius_all(4)
	style.set_content_margin_all(padding)
	return style


## 聚焦描边和闪烁光标保留 LineEdit 原生编辑、粘贴与输入法行为。
static func setup_input(edit: LineEdit) -> void:
	edit.custom_minimum_size.y = 39
	edit.caret_blink = true
	edit.caret_blink_interval = 0.48
	edit.add_theme_color_override("caret_color", ACCENT)
	edit.add_theme_color_override("font_color", WHITE)
	edit.add_theme_color_override("font_placeholder_color", Color("91bcd5"))
	edit.add_theme_color_override("selection_color", Color("176289"))
	# 预留右侧芯片图案，不覆盖文字或输入法选区。
	var normal := box(Color("1b304bea"), Color("5caacc"), 7)
	normal.content_margin_right = 36.0
	normal.content_margin_left = 12.0
	edit.add_theme_stylebox_override("normal", normal)
	edit.draw.connect(func() -> void:
		# 微型处理器线稿跟随焦点变色，不占用额外控件热区。
		var ink := ICE if edit.has_focus() else MUTED
		edit.draw_set_transform(Vector2(edit.size.x - 21, roundf(edit.size.y * 0.5)))
		edit.draw_rect(Rect2(-7, -7, 14, 14), ink, false, 1.0, true)
		edit.draw_rect(Rect2(-4, -4, 8, 8), Color(ink, 0.68))
		for axis: Vector2 in [Vector2.UP, Vector2.RIGHT, Vector2.LEFT, Vector2.DOWN]:
			for pin: int in [-4, 0, 4]:
				edit.draw_line(axis * 8 + axis.orthogonal() * pin, axis * 11 + axis.orthogonal() * pin, ink, 1.0, true)
		edit.draw_set_transform(Vector2.ZERO)
	)
	# 焦点样式为透明覆盖层，只在输入时刷新阴影。
	var focus := box(Color.TRANSPARENT, ACCENT, 0)
	focus.draw_center = false
	focus.shadow_size = 8
	edit.add_theme_stylebox_override("focus", focus)
	edit.focus_entered.connect(func() -> void:
		# 呼吸补间绑定编辑框，失焦、隐藏或释放时停止。
		var beat := edit.create_tween().set_loops().set_trans(Tween.TRANS_SINE)
		beat.tween_property(focus, "shadow_color", Color(ACCENT, 0.38), 0.85).from(Color(ACCENT, 0.12))
		beat.tween_property(focus, "shadow_color", Color(ACCENT, 0.12), 0.85)
		edit.focus_exited.connect(beat.kill, CONNECT_ONE_SHOT)
	)


## 轨道不显示方向按钮，鼠标滚轮与拖动仍由 ScrollContainer 处理。
static func setup_scroll(scroll: ScrollContainer) -> void:
	scroll.add_theme_stylebox_override("panel", box(Color("162944ec"), Color("376686"), 9))
	# 仅更换原生滚动条材质，不修改滚动范围。
	var bar := scroll.get_v_scroll_bar()
	for icon: String in ["increment", "increment_highlight", "increment_pressed", "decrement", "decrement_highlight", "decrement_pressed"]:
		bar.add_theme_icon_override(icon, ImageTexture.new())
	bar.custom_minimum_size.x = 6.0
	for state: String in ["scroll", "scroll_focus"]:
		bar.add_theme_stylebox_override(state, box(Color("0a162e"), Color("142544"), 2))
	for state: String in ["grabber", "grabber_highlight", "grabber_pressed"]:
		# 发光滑块留出细窄的暗轨。
		var thumb := box(Color("52d4ed") if state == "grabber" else ICE, ACCENT, 2)
		thumb.shadow_color = Color(ACCENT, 0.28)
		thumb.shadow_size = 4
		bar.add_theme_stylebox_override(state, thumb)
