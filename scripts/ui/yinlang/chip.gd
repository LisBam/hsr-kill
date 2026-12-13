extends Button

## 保留 Button 原生文字、互斥组、焦点与信号，单独移动显示面，悬停或按压不改变命中矩形。
const SKIN := preload("res://scripts/ui/yinlang/chip.gdshader")
## 候选的分批时间及单批淡入时间，四批在 120ms 内结束。
const STAGGER := 0.025
## 首批开始时间，在展开后留出两帧给标题分色。
const REVEAL_START := 0.12
## 从右侧切入的距离，不修改原生按钮热区。
const SLIDE := 4.0
## 最后一批的显示时长，同时用于轻触按下。
const PRESS_TIME := 0.045
## 高亮、锁定及回弹时间。
const RESPONSE := 0.10
## 单次悬停扫光时间。
const SWEEP_TIME := 0.22
## 轻触时只压缩显示层。
const DOWN_SCALE := 0.97
## 外发光余量。
const BLEED := 10.0
## 时机、效果的文字净宽，短句避免单字掉到第二行；长句缩短行长，保持两行均衡。
const OPTION_TEXT_WIDTH := 280.0
## 确定与取消的共同尺寸。
const ACTION_SIZE := Vector2(190, 40)
## 显示面包含底片、局部纹路和不经屏幕采样的文字层。
var _face := Control.new()
## 每个按钮独立的状态通道，避免互斥按钮串色。
var _skin := ShaderMaterial.new()
## 文字控件单独着色，保持原按钮 text 用于可访问性与规则测试。
var _caption := Label.new()
## 独立动画按通道取消，快速移出再移入不会残留旧补间。
var _tracks: Dictionary = {}
## 样式角色，区分两种候选、花色、点数、效果与操作按钮。
var _kind := ""
## 候选键只用于选取对应图标，不参与提交逻辑。
var _key := ""
## 四个入场批次之一，长列表按行或小组同期显现。
var _batch := 0


## 构造时传入视觉角色、批次与装饰键；候选文案仍由视图提供。
func _init(kind: String, batch: int = 0, key: String = "") -> void:
	_kind = kind
	_key = key
	_batch = clampi(batch, 0, 3)
	_skin.shader = SKIN
	_skin.set_shader_parameter("margin", BLEED)
	_skin.set_shader_parameter("role", 1 if kind == "confirm" else (2 if kind == "cancel" else 0))
	# 原生按钮提供测量和输入，内容由独立面板绘制。
	var empty := StyleBoxEmpty.new()
	empty.content_margin_left = 12 if kind == "card" else 0
	empty.content_margin_right = empty.content_margin_left
	for state: String in ["normal", "hover", "pressed", "hover_pressed", "disabled", "focus"]:
		add_theme_stylebox_override(state, empty)
	self_modulate.a = 0.0
	_face.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(_face)
	# 显示面会做横移，使用左上原点和显式尺寸，防止整棵子树重新挂载时偏移被计入拉伸锚点。
	_face.set_anchors_and_offsets_preset(PRESET_TOP_LEFT)
	# 片元只覆盖本按钮及十像素柔光。
	var backing := ColorRect.new()
	backing.mouse_filter = MOUSE_FILTER_IGNORE
	backing.material = _skin
	backing.show_behind_parent = true
	_face.add_child(backing)
	backing.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	backing.offset_left = -BLEED
	backing.offset_top = -BLEED
	backing.offset_bottom = BLEED
	backing.offset_right = BLEED
	_face.draw.connect(_draw_traces)
	resized.connect(_resize_face)
	draw.connect(_sync_state)
	toggled.connect(func(active: bool) -> void: _animate("selected", float(active), RESPONSE))
	mouse_entered.connect(_enter_hover)
	mouse_exited.connect(func() -> void: _animate("hover", 0.0, RESPONSE))
	button_down.connect(func() -> void: _animate("pressed", 1.0, PRESS_TIME))
	button_up.connect(func() -> void: _animate("pressed", 0.0, RESPONSE))
	visibility_changed.connect(_visibility)
	if kind in ["confirm", "cancel"]:
		custom_minimum_size = ACTION_SIZE
	add_theme_font_size_override("font_size", 16)
	add_theme_font_override("font", Typography.SEMIBOLD)


func _ready() -> void:
	# 操作附标与花色符号分开着色，尽量把可用空间留给正文。
	var split := _kind in ["suit", "confirm", "cancel"]
	# 文案区垂直居中，图标和文字一起做按下反馈。
	var row := HBoxContainer.new()
	row.mouse_filter = MOUSE_FILTER_IGNORE
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 5)
	_face.add_child(row)
	row.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	if _kind == "suit":
		_append_label(row, text.get_slice(" ", 0), 19, Color("ff448e") if _key in ["heart", "diamond"] else Color("a3eaff"))
	# 按标题语义注册，重挂到退场层时也保持相同字重及行距。
	_caption.name = "ChipHeading"
	_caption.text = text.get_slice(" ", 1) if _kind == "suit" else text
	_caption.add_theme_font_size_override("font_size", 18 if _kind == "rank" else 16)
	_caption.add_theme_font_override("font", Typography.SEMIBOLD)
	_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_caption.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if not split:
		_caption.size_flags_horizontal = SIZE_EXPAND_FILL
		if _kind in ["timing", "effect"]:
			row.offset_left = 38
			row.offset_right = -12
			_caption.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			if Typography.SEMIBOLD.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x > OPTION_TEXT_WIDTH:
				if Typography.SEMIBOLD.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x <= OPTION_TEXT_WIDTH:
					_caption.add_theme_font_size_override("font_size", 15)
				else:
					row.offset_left += 26
					row.offset_right -= 26
	row.add_child(_caption)
	if _kind in ["timing", "effect"]:
		_caption.add_theme_font_override("font", Typography.SEMIBOLD)
		_caption.add_theme_constant_override("line_spacing", -2)
	elif _kind == "confirm":
		_append_label(row, "// " + _key, 13, Color("c9faff"))
	elif _kind == "cancel":
		_append_label(row, "// ABORT", 13, Color("cabaff"))
	_resize_face()
	_sync_state()


## 附标只作视觉层次，不改变按钮原文。
func _append_label(row: HBoxContainer, value: String, pixels: int, color: Color) -> void:
	# 标签继承行高，不单独接受指针。
	var label := Label.new()
	label.text = value
	label.add_theme_font_override("font", Typography.SEMIBOLD)
	label.add_theme_font_size_override("font_size", pixels)
	label.add_theme_color_override("font_color", color)
	row.add_child(label)


func _resize_face() -> void:
	_face.size = size
	_face.pivot_offset = size * 0.5
	_skin.set_shader_parameter("extent", size + Vector2.ONE * BLEED * 2.0)
	_face.queue_redraw()


## 原生按钮的 disabled 或无信号互斥状态变化时也会触发重绘。
func _sync_state() -> void:
	_skin.set_shader_parameter("disabled", disabled)
	if not _tracks.has("selected") or not _tracks["selected"].is_valid():
		_skin.set_shader_parameter("selected", float(button_pressed))
	# 确定仅在可用时显示金色文字，点数常态为浅青。
	var tint := Color("92edff") if _kind == "rank" else Color("eaf7ff")
	if button_pressed:
		tint = get_theme_color("font_pressed_color")
	if _kind == "confirm":
		tint = Color("7d9ab8") if disabled else Color("ffea9d")
	_caption.add_theme_color_override("font_color", tint)
	if _kind == "confirm":
		_caption.get_parent().get_child(1).modulate.a = 0.48 if disabled else 1.0


func _visibility() -> void:
	if not is_visible_in_tree():
		for track: Tween in _tracks.values():
			track.kill()
		_tracks.clear()
		return
	_set_channel(0.0, "pressed")
	_set_channel(0.0, "hover")
	_set_channel(float(button_pressed), "selected")
	_set_channel(1.5, "sweep")
	_face.position = Vector2.ZERO
	_face.size = size
	_face.modulate.a = 1.0


## 仅在逻辑窗口打开时执行，退场层接手控件时不重播。
func reveal() -> void:
	_face.modulate.a = 0.0
	_face.position = Vector2(SLIDE, 0)
	# 每个显示面只做一次入场；保留原生按钮，可在动画期间立即选择。
	var intro := create_tween().set_parallel()
	_tracks["intro"] = intro
	intro.tween_property(_face, "modulate:a", 1.0, PRESS_TIME).set_delay(REVEAL_START + _batch * STAGGER)
	intro.tween_property(_face, "position:x", 0.0, PRESS_TIME).set_delay(REVEAL_START + _batch * STAGGER)


func _enter_hover() -> void:
	if disabled:
		return
	_animate("hover", 1.0, RESPONSE)
	_set_channel(-0.3, "sweep")
	_animate("sweep", 1.3, SWEEP_TIME)


func _animate(channel: String, goal: float, duration: float) -> void:
	if not is_visible_in_tree():
		return
	if _tracks.has(channel):
		_tracks[channel].kill()
	# 从当前进度接续，避免短时间跨按钮时突然跳亮。
	var track := create_tween().set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_tracks[channel] = track
	track.tween_method(_set_channel.bind(channel), float(_skin.get_shader_parameter(channel)), goal, duration)


func _set_channel(value: float, channel: String) -> void:
	_skin.set_shader_parameter(channel, value)
	if channel == "pressed":
		_face.scale = Vector2.ONE * lerpf(1.0, DOWN_SCALE, value)


## 电路避开居中文字；紧凑芯片使用着色器内的断角，不叠加额外走线。
func _draw_traces() -> void:
	if _kind not in ["timing", "effect", "suit"]:
		return
	# 动态按文案净空缩短轨迹，长两行候选只留左侧图标。
	var room := (size.x - Typography.SEMIBOLD.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16).x) * 0.5
	for side: int in ([-1, 1] if _kind == "suit" else [-1]):
		if room < 36:
			break
		_face.draw_set_transform(Vector2(size.x - 5 if side < 0 else 5, size.y * 0.5), 0, Vector2(side, 1))
		for j: int in [-1, 0, 1]:
			# 轨道从边缘伸入，末端为独立数据节点。
			var pin := Vector2(minf(room - 23, 52) - abs(j) * 4, j * 10)
			_face.draw_polyline(PackedVector2Array([Vector2(0, j * 5), Vector2(8, j * 5), Vector2(13, j * 10), pin]), Color("70dfff58"), 1, true)
			_face.draw_circle(pin, 1.5, Color("70dfff82"), false, 1, true)
	if _kind != "suit":
		_face.draw_set_transform(Vector2(23, size.y * 0.5))
		_draw_icon()
	_face.draw_set_transform(Vector2.ZERO)


## 用几何图元表示时机、死亡、射程与获取卡牌；其余候选使用所属栏的通用符号。
func _draw_icon() -> void:
	# 线稿亮度低于正文，避免图标抢占阅读焦点。
	var ink := Color("9debff")
	if _key == "character_die":
		_face.draw_circle(Vector2(0, -2), 9, ink, true, -1, true)
		_face.draw_rect(Rect2(-5, 4, 10, 6), ink)
		for side: int in [-1, 1]:
			_face.draw_circle(Vector2(4 * side, -1), 2.6, Color("10375b"), true, -1, true)
			_face.draw_line(Vector2(side * 2, 7), Vector2(side * 2, 10), Color("10375b"))
	elif _kind == "timing":
		_face.draw_polyline(PackedVector2Array([Vector2(0,-11),Vector2(9,-7),Vector2(8,3),Vector2(0,10),Vector2(-8,3),Vector2(-9,-7),Vector2(0,-11)]), ink, 1.7, true)
		_face.draw_line(Vector2(0,-5), Vector2(0,4), ink, 2)
		_face.draw_line(Vector2(-4,0), Vector2(4,0), ink, 2)
	elif _key.contains("range") or _key.contains("distance"):
		_face.draw_arc(Vector2.ZERO, 8, 0, TAU, 32, ink, 1.6, true)
		for axis: Vector2 in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
			_face.draw_line(axis * 5, axis * 12, ink, 1.8)
		_face.draw_circle(Vector2.ZERO, 2.5, ink)
	else:
		_face.draw_set_transform(Vector2(27, size.y * 0.5), 0.24)
		_face.draw_rect(Rect2(-6,-9,12,18), ink, false, 1.5, true)
		_face.draw_set_transform(Vector2(20, size.y * 0.5), -0.22)
		_face.draw_rect(Rect2(-6,-9,12,18), Color("1d4056"))
		_face.draw_rect(Rect2(-6,-9,12,18), ink, false, 1.5, true)
		_face.draw_colored_polygon(PackedVector2Array([Vector2(0,-4),Vector2(3,0),Vector2(0,4),Vector2(-3,0)]), ink)
