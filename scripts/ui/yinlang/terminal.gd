extends Control

## 共用的显示层。图元沿两侧布置，中央留给原生控件；所有时钟随可见性一起启停。
const PLATE := preload("res://scripts/ui/yinlang/plate.gdshader")
## 外框辉光的画布余量，不影响窗口的测量尺寸。
const BLEED := 22.0
## 统一的电光青，用于光点、角标和输入反馈。
const CYAN := Color("00f0ff")
## 斜对角次色，用于背景噪点及故障帧。
const VIOLET := Color("b84dff")
## RGB 分离时的暖色通道。
const PINK := Color("ff2e93")
## 左右两边交错的粒子总数，过多会影响表单边缘的阅读。
const PIXEL_COUNT := 24
## 上浮速度上下界，单位为逻辑像素每秒。
const DRIFT := Vector2(12.0, 28.0)
## 两次扫过面板的随机间隔和单次时长，单位为秒。
const SCAN_INTERVAL := Vector2(3.5, 4.5)
## 光带完全穿过面板的时间。
const SCAN_SECONDS := 1.4
## 像素图标漂浮振幅及周期，单位为像素和秒。
const FLOAT_HEIGHT := 2.5
## 浮动与边框采用不同周期，避免机械同步。
const FLOAT_PERIOD := 2.6
## 顶部短促故障的随机间隔和持续时间，不参与对局随机数。
const GLITCH_INTERVAL := Vector2(4.0, 6.0)
## 图标分色最长时间，以秒计。
const GLITCH_SECONDS := 0.08
## 装饰图案以等宽格编码，# 为发光像素，+ 为辅助色。
const PAD := [
	"    ##           ##    ",
	"      #         #      ",
	"   #################   ",
	"  ##               ##  ",
	"  #   ##        +   #  ",
	" ##   ##       +++  ## ",
	" #  ######    + + +  # ",
	" #    ##       +++   # ",
	"##    ##        +    ##",
	"#       #######       #",
	"#      ##     ##      #",
	"#     ##       ##     #",
	"##   ##         ##   ##",
	" ####             #### "]
## 注入手柄的左右翼使用同一纹样镜像绘制。
const WING := [
	"#####       ",
	"##   ###    ",
	" ##     ##  ",
	"  ####    # ",
	"  #        #",
	"   ###      ",
	"    #       ",
	"     ###   #",
	"        ### "]
## 以太标题左侧的像素骷髅。
const SKULL := [
	"    #######    ",
	"  ##       ##  ",
	" #           # ",
	"#             #",
	"#             #",
	"#  #       #  #",
	"#  ###   ###  #",
	"#  ###   ###  #",
	" #     +     # ",
	"  ###     ###  ",
	"    # # # #    ",
	"    #######    "]
## 两边的数据列只从固定短码抽取，避免产生额外说明文案。
const CODES := ["01", "FF", "00", "A7", "10", "20", "11", "8C"]
## 面板着色器实例，按窗口独立保存时钟与展开进度。
var plate := ShaderMaterial.new()
## 造牌和注入共享边框，图标位置及分隔线由当前视图决定。
var mint := false
## 面板当前可见秒数，首次展开及重开都从零起算。
var _time := 0.0
## 数据列、粒子和图标的淡入系数，展开之前隐藏。
var opacity := 0.0
## 下次扫光起点，负值时着色器把光带留在框外。
var _scan_at := 0.0
## 下次标题错位的起始时刻。
var _glitch_at := 0.0
## 视觉专用随机源，独立于玩法的种子。
var _rng := RandomNumberGenerator.new()
## 每个粒子的横向偏移、速度、半径参数与峰值透明度，单次创建后复用。
var _pixels: Array[Vector4] = []


func _init() -> void:
	mouse_filter = MOUSE_FILTER_IGNORE
	plate.shader = PLATE
	plate.set_shader_parameter("margin", BLEED)
	# 底板额外向四周扩展，保证发光不被裁切。
	var base := ColorRect.new()
	base.mouse_filter = MOUSE_FILTER_IGNORE
	base.material = plate
	base.show_behind_parent = true
	add_child(base)
	base.set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	base.grow_horizontal = GROW_DIRECTION_BOTH
	base.grow_vertical = GROW_DIRECTION_BOTH
	base.offset_left = -BLEED
	base.offset_top = -BLEED
	base.offset_right = BLEED
	base.offset_bottom = BLEED
	resized.connect(func() -> void: plate.set_shader_parameter("extent", size + Vector2.ONE * BLEED * 2.0))
	for index: int in PIXEL_COUNT:
		_pixels.append(Vector4(_rng.randf_range(-19.0, 14.0), _rng.randf_range(DRIFT.x, DRIFT.y), _rng.randi_range(2, 5), _rng.randf_range(0.35, 0.65)))
	set_process(false)
	visibility_changed.connect(func() -> void: set_process(is_visible_in_tree()))


## 每个请求独立起算，切换或恢复视图不延续上次的扫光。
func restart(is_mint: bool) -> void:
	mint = is_mint
	_time = 0.0
	_scan_at = _rng.randf_range(SCAN_INTERVAL.x, SCAN_INTERVAL.y)
	_glitch_at = _rng.randf_range(GLITCH_INTERVAL.x, GLITCH_INTERVAL.y)
	plate.set_shader_parameter("scan", -100.0)
	set_process(is_visible_in_tree())


func _process(delta: float) -> void:
	_time += delta
	if _time > _scan_at + SCAN_SECONDS:
		_scan_at += _rng.randf_range(SCAN_INTERVAL.x, SCAN_INTERVAL.y)
	if _time > _glitch_at + GLITCH_SECONDS:
		_glitch_at += _rng.randf_range(GLITCH_INTERVAL.x, GLITCH_INTERVAL.y)
	plate.set_shader_parameter("elapsed", _time)
	plate.set_shader_parameter("scan", lerpf(-48.0, size.y + 48.0, (_time - _scan_at) / SCAN_SECONDS))
	queue_redraw()


func _draw() -> void:
	if opacity <= 0.0 or size.y < 100.0:
		return
	_draw_data()
	_draw_corners()
	# 两种弹窗共用同一条浮动曲线，取整保证像素边缘清晰。
	var bob := roundf(sin(_time * TAU / FLOAT_PERIOD) * FLOAT_HEIGHT)
	if mint:
		_draw_sprite(SKULL, Vector2(size.x * 0.5 - 230.0, 56.0 + bob), 2.5, -0.19)
		_draw_sprite(PAD, Vector2(size.x * 0.5 + 230.0, 56.0 - bob), 2.0, 0.21)
	else:
		# 截断图标下方的横向装饰线，使手柄轮廓和十字键保持清晰。
		draw_rect(Rect2(size.x * 0.5 - 69.0, -2.0, 138, 14), Color("101d3e", opacity * 0.93))
		_draw_sprite(PAD, Vector2(size.x * 0.5, 8.0 + bob), 3.0, 0.0)
		for side: int in [-1, 1]:
			_draw_sprite(WING, Vector2(size.x * 0.5 + side * 52.0, 3.0 + bob), 3.0, 0.0, -side)
		for y: float in [92.0, size.y - 142.0]:
			draw_line(Vector2(43, y), Vector2(size.x - 43.0, y), Color("467398", opacity * 0.84), 1.0)
			for x: float in [43.0, size.x - 43.0]:
				draw_rect(Rect2(x - 2, y - 2, 4, 4), Color("74c2e6", opacity * 0.76))


## 边缘粒子沿局部轨迹上升，回绕时透明度为零。竖向短码只在内框净区内绘制。
func _draw_data() -> void:
	for i: int in _pixels.size():
		# 属性由随机源预分配，各粒子初始相位错开避免成团。
		var spec := _pixels[i]
		# 生命周期按高度换算，确保两种窗口的实际速度一致。
		var phase := fposmod(float(i) / PIXEL_COUNT + spec.y * _time / size.y, 1.0)
		# 轨迹在边线两侧轻微横摆，中央阅读区保持清洁。
		var point := Vector2((size.x if i % 2 else 0.0) + spec.x + 5.0 * sin(i + _time), size.y * (1.0 - phase)).round()
		# 峰值随生命周期平滑衰减。
		var tint := Color(VIOLET if i % 5 < 2 else CYAN, opacity * spec.w * sin(phase * PI))
		if i % 3 == 0:
			draw_line(point - Vector2(spec.z * 0.5, 0), point + Vector2(spec.z * 0.5, 0), tint)
			draw_line(point - Vector2(0, spec.z * 0.5), point + Vector2(0, spec.z * 0.5), tint)
		else:
			draw_rect(Rect2(point, Vector2.ONE * spec.z), tint, i % 3 == 1)
	for col: int in 4:
		for row: int in 13:
			# 左下和右上各两列，滚出边缘即回绕。
			var y := fposmod(row * 12.0 + _time * (5.0 + col), 156.0)
			# 低频刷新与漂移分离，文字保持低对比度。
			var code: String = CODES[(row * 5 + col * 3 + int(_time * 1.5)) % CODES.size()]
			draw_string(Typography.MEDIUM, Vector2(16 + col * 13 if col < 2 else size.x - 27 - (col - 2) * 13, roundf(y + (size.y - 180 if col < 2 else 32))), code, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color("85deff", 0.085 * opacity))


## 斜切护角、断线及微型电路。镜像变换使四角在窗口高度改变时仍对齐。
func _draw_corners() -> void:
	for i: int in 4:
		# 局部原点设在对应角上，所有折线使用同一组内向坐标。
		var origin := Vector2(size.x if i & 1 else 0.0, size.y if i & 2 else 0.0)
		draw_set_transform(origin, 0, Vector2(-1 if i & 1 else 1, -1 if i & 2 else 1))
		# 左上与右下使用亮青大护角，另一对角使用紫色细轨。
		var major := i == 0 or i == 3
		# 角条颜色只在入场和退场与装饰层一起淡入淡出。
		var tint := Color(CYAN if major else VIOLET, opacity * 0.94)
		# 外侧短斜切线，比内轨略突出。
		var edge := PackedVector2Array([Vector2(-2, 61), Vector2(-2, 15), Vector2(15, -2), Vector2(63, -2)])
		draw_polyline(edge, Color(tint, opacity * 0.14), 12.0, true)
		draw_polyline(edge, tint, 5.0 if major else 2.0, true)
		for j: int in 4:
			draw_line(Vector2(68 + j * 9, -4), Vector2(73 + j * 9, 1), tint, 3.0, true)
		if major:
			draw_polyline(PackedVector2Array([Vector2(14, 90), Vector2(14, 46), Vector2(42, 18), Vector2(160, 18), Vector2(170, 8)]), Color(tint, opacity * 0.44), 1.0, true)
			for j: int in 3:
				# 信号轨道接点逐级错开，避开标题与操作区。
				var pin := Vector2(66 + j * 11, 29 + j * 6)
				draw_polyline(PackedVector2Array([Vector2(16, pin.y + 13), Vector2(29, pin.y), pin]), Color(tint, opacity * 0.27), 1.0, true)
				draw_circle(pin, 1.6, Color(tint, opacity * 0.44))
	draw_set_transform(Vector2.ZERO)


## 按行合并相邻像素。同一个图案两侧分色偏移，偶发故障时增加错位量。
func _draw_sprite(rows: Array, center: Vector2, pitch: float, angle: float, mirror: int = 1) -> void:
	draw_set_transform(center.round(), angle, Vector2(mirror, 1))
	# 图案按自身像素边界居中，不受字体或本地化影响。
	var origin := -Vector2(rows[0].length(), rows.size()) * pitch * 0.5
	# 常态仅一像素色边，故障窗口内扩大色差并水平跳动。
	var shift := (5.0 if sin(_time * 140.0) > 0 else -4.0) if _time >= _glitch_at else 1.0
	for row: int in rows.size():
		# 当前像素行，空格表示透明。
		var line: String = rows[row]
		# 行游标跳过已合并的同色像素段。
		var x := 0
		while x < line.length():
			# 连续像素段起点。
			var start := x
			x += 1
			while x < line.length() and line[x] == line[start]:
				x += 1
			if line[start] == " ":
				continue
			# 让发光延伸到轮廓外围，实体像素保持硬边。
			var rect := Rect2(origin + Vector2(start, row) * pitch, Vector2(x - start, 1) * pitch)
			draw_rect(rect.grow(3), Color(CYAN, 0.048 * opacity))
			draw_rect(Rect2(rect.position + Vector2(shift, 0), rect.size), Color(PINK, 0.88 * opacity))
			draw_rect(Rect2(rect.position - Vector2(shift, 0), rect.size), Color(CYAN, 0.95 * opacity))
			draw_rect(rect, Color("ff94ee" if line[start] == "+" else "d8ffff", opacity))
	draw_set_transform(Vector2.ZERO)
