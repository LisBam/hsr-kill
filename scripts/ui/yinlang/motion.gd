extends Node

## 可中断的终端展开与退出。向权威端发出动作时逻辑层立即隐藏，外观临时借给同层、不可交互的退场节点。
signal returned

## 局部故障材质，只有短暂分色期间需要当前画面拷贝。
const GLITCH := preload("res://scripts/ui/yinlang/glitch.gdshader")
## 展开时间线，单位为秒；入场结束后关闭本节点的逐帧回调。
const ENTER := 0.24
## 中心光束展开的时长。
const EXPAND := 0.10
## 分色起止时间，结束后恢复原生锐利文字。
const RGB := Vector2(0.08, 0.20)
## 确认时青光扫过全屏，剩余时间执行纵向坍缩。
const FLASH := 0.08
## 确认与取消的退场总时长。
const CONFIRM := 0.15
## 取消直接抖动淡出。
const CANCEL := 0.12
## 专属外观节点脚本，用于类型约束。
const TERMINAL := preload("res://scripts/ui/yinlang/terminal.gd")
## 原窗口层，保留请求号、输入和事件连接。
var _host: Control
## 原居中容器，在退场完成或中断时接回面板。
var _center: CenterContainer
## 外框是唯一被借出的子树，避免复制视图与重建输入状态。
var _frame: PanelContainer
## 背景和像素图标层。
var _terminal: TERMINAL
## 正文容器，只改变不透明度，不缩放交互坐标。
var _content: Control
## 取样节点在没有分色时彻底隐藏。
var _copy := BackBufferCopy.new()
## 仅覆盖面板范围，原生内容绘制完成后再分色。
var _overlay := ColorRect.new()
## 材质独立于按钮与背景。
var _rgb := ShaderMaterial.new()
## 退场时非空，完整承载遮罩与临时借出的面板。
var _exit: ColorRect
## 全屏淡青色扫描带，完成后随退场层释放。
var _beam: ColorRect
## 进入退出动画前的遮罩色，只调整少量亮度，避免整张牌桌忽明忽暗。
var _shade: Color
## 记录本次是确认还是取消，决定退场曲线。
var _confirmed := false
## 当前动画的局部时间。
var _time := 0.0
## 切片持续帧数，高帧率下也只错位两帧。
var _slices := 0


func setup(host: Control, center: CenterContainer, frame: PanelContainer, terminal: TERMINAL, content: Control) -> void:
	_host = host
	_center = center
	_frame = frame
	_terminal = terminal
	_content = content
	set_process(false)
	_copy.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
	_copy.hide()
	_frame.add_child(_copy)
	_rgb.shader = GLITCH
	_overlay.material = _rgb
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.hide()
	_frame.add_child(_overlay)


## 不把交互节点缩成一条线，保证展开第一帧的确认、取消与选择命中区域正确。
func open(mint: bool) -> void:
	_time = 0.0
	_slices = 0
	_terminal.restart(mint)
	_enter_frame()
	for button: Button in _content.find_children("*", "Button", true, false):
		if button.has_method("reveal"):
			button.call("reveal")
	set_process(true)


func _enter_frame() -> void:
	# 指数展开只传入底板；内容按独立时间线出现。
	var fraction := minf(_time / EXPAND, 1.0)
	_terminal.plate.set_shader_parameter("unfold", 1.0 if fraction >= 1.0 else 1.0 - 0.95 * pow(2.0, -10.0 * fraction))
	_terminal.plate.set_shader_parameter("laser", 1.0 - fraction)
	# 故障期间只抖动图像通道，文字本身不离开排版网格。
	var progress := clampf(inverse_lerp(RGB.x, RGB.y, _time), 0.0, 1.0)
	_content.modulate.a = smoothstep(0.0, 0.65, progress)
	_terminal.opacity = _content.modulate.a
	_glitch(5.0 * (1.0 - progress) if progress > 0.0 else 0.0)
	if _time >= ENTER:
		set_process(false)


## 取样发生在所有子控件绘制后。关闭时连同 BackBufferCopy 一起停用。
func _glitch(shift: float) -> void:
	_copy.visible = absf(shift) > 0.1
	_overlay.visible = _copy.visible
	if not _copy.visible:
		return
	_rgb.set_shader_parameter("extent", _frame.size)
	_rgb.set_shader_parameter("shift", shift)
	_rgb.set_shader_parameter("slice", _slices < 2)
	_slices += 1


## 由外层在 hide_view 之前调用；不等待动画结束即可发出原有提交信号。
func depart(confirmed: bool, shade: Color) -> void:
	if leaving() or not _host.is_visible_in_tree() or _frame.size.x < 1.0:
		return
	_time = 0.0
	_slices = 0
	_confirmed = confirmed
	_exit = ColorRect.new()
	_exit.name = "YinlangDeparture"
	_shade = shade
	_exit.color = shade
	_exit.z_index = _host.z_index
	_exit.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_exit.mouse_behavior_recursive = Control.MOUSE_BEHAVIOR_DISABLED
	_exit.focus_behavior_recursive = Control.FOCUS_BEHAVIOR_DISABLED
	_host.add_sibling(_exit)
	_exit.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_frame.reparent(_exit)
	_frame.pivot_offset = _frame.size * 0.5
	_terminal.set_process(false)
	_glitch(0.0)
	if confirmed:
		_beam = ColorRect.new()
		_beam.color = Color(TERMINAL.CYAN, 0.12)
		_beam.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_exit.add_child(_beam)
		_beam.size = Vector2(_host.size.x, 42.0)
	set_process(true)


func leaving() -> bool:
	return is_instance_valid(_exit)


func _process(delta: float) -> void:
	_time += delta
	if not leaving():
		_enter_frame()
		return
	if _confirmed:
		# 扫描闪光和坍缩分段，最后一帧只留下中心光线。
		var flash := minf(_time / FLASH, 1.0)
		_beam.position.y = lerpf(-_beam.size.y, _host.size.y, flash)
		_exit.color = _shade.lerp(Color(TERMINAL.CYAN, _shade.a), sin(flash * PI) * 0.09)
		# 二次加速收拢，淡出尾部的光线。
		var collapse := clampf(inverse_lerp(FLASH, CONFIRM, _time), 0.0, 1.0)
		_frame.scale.y = maxf(0.005, 1.0 - pow(collapse * 1.35, 2.0))
		_content.modulate.a = 1.0 - collapse
		_terminal.plate.set_shader_parameter("laser", collapse)
		if collapse > 0.0:
			_beam.size = Vector2(_frame.size.x, 2.0)
			_beam.position = (_host.size - _beam.size) * 0.5
			_beam.color = Color(TERMINAL.CYAN, smoothstep(0.35, 0.7, collapse))
		_exit.modulate.a = 1.0 - smoothstep(0.74, 1.0, collapse)
	else:
		# 横向错位只改变显示，退场控件已禁用输入。
		var fade := minf(_time / CANCEL, 1.0)
		_frame.position.x = roundf((_host.size.x - _frame.size.x) * 0.5 + 4.0 * sin(28.0 * fade) * (1.0 - fade))
		_glitch((1.0 - fade) * 4.0)
		_exit.modulate.a = 1.0 - fade
	if _time >= (CONFIRM if _confirmed else CANCEL):
		finish()


## 重开、切换请求或结束退场时同步归还视图，取消所有临时渲染，避免旧动画误关新窗口。
func finish() -> void:
	set_process(false)
	_glitch(0.0)
	if not leaving():
		return
	_frame.scale = Vector2.ONE
	_frame.reparent(_center, false)
	_exit.hide()
	_exit.queue_free()
	_exit = null
	_beam = null
	returned.emit()


## 牌桌销毁过程中不能把借出的控件再挂回正在退出的树。
func _exit_tree() -> void:
	if leaving():
		_exit.queue_free()
