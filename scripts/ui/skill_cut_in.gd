extends CanvasLayer

## 监听公开表现，按顺序播放立绘。没有图时不创建可见遮罩、不申请暂停。
## 录屏 30 FPS 下从剪影到标题消失共约 20 帧。秒数支持运行时调整，正值越大动作越慢。
@export_range(0.1, 5.0, 0.01) var duration_seconds: float = 20.0 / 30.0
## 立绘在标准画幅中的宽度比例，默认保留两侧光晕。运行时可调，增大会裁掉更多上下边缘。
@export_range(0.1, 1.5, 0.01) var portrait_width: float = 0.85
## 叠放在牌桌浮层上方，避免技能选择遮住画面。
const PRESENTATION_LAYER := 96
## 标准设计画布，所有标题像素值按短边等比换算。
const DESIGN_SIZE := Vector2(1280, 720)
## 左下角标题基线，与参考图中的标题左端和下沿对齐。
const TITLE_ORIGIN := Vector2(182, 554)
## 短技能名使用原字号，过长时在可用宽度内缩小。
const TITLE_SIZE := 36
## 标题最大宽度，避免较长技能名遮挡画面中央。
const TITLE_WIDTH := 420.0
## 势力条最短长度，保证两字技能仍有足够的色彩面积。
const STRIPE_MIN := 116.0
## 单次暂停的可读标识，便于与战报、详情等持有者区分。
const PAUSE_REASON := "skill_cut_in"
## 背景、光流与剪影共用一次全屏绘制。
const EFFECT := preload("res://scripts/ui/skill_cut_in.gdshader")

## 由牌桌注入当前局的暂停服务，回放时不占用令牌。
var pause_service: GameplayPauseService
## 活动令牌，负值表示没有暂停所有权，连播期间保留同一令牌。
var _token := -1
## 同步连锁发动按公开顺序入队，空队列表示本段结束后可释放暂停。
var _queue: Array[Dictionary] = []
## 画面遮罩，接收鼠标输入防止点击穿透。
var _screen := ColorRect.new()
## 独立材质避免不同牌桌或回放共享进度。
var _effect := ShaderMaterial.new()
## 前景文字与菱形装饰独立绘制，不受立绘着色器影响。
var _caption := Control.new()
## 当前演出进度，0 为剪影，1 为完成。
var _phase := 0.0
## 当前公开技能名，默认空串，不从描述或日志中截取。
var _title := ""
## 当前势力条颜色，缺失时使用中性势力色。
var _color := Color.WHITE
## 原图宽高比，默认正方形，每次换图后更新。
var _aspect := 1.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = PRESENTATION_LAYER
	_effect.shader = EFFECT
	_screen.material = _effect
	add_child(_screen)
	_screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_screen.add_child(_caption)
	_caption.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_caption.draw.connect(_draw_caption)
	stop()


## 仅处理切入类别。联机重复包在表现通道过滤，回放复用录制的间隔。
func present(data: Dictionary, replay: bool = false) -> void:
	if data.get("kind") != "skill_cut_in":
		return
	# 角色仅用作数据库键，不能把外部回放字段直接当资源路径。
	var character_id := str(data.get("character_id", ""))
	# 只允许已注册武将的全幅画，没有素材时连已有演出的时间也不延长。
	var path := GameDatabase.get_full_image_path(character_id)
	if path.is_empty():
		return
	# 导入失败或资源类型不匹配同样跳过，避免空画面暂停。
	var texture := load(path) as Texture2D
	if texture == null:
		return
	# 按发动时角色查势力，避免用支付者之外的配音角色着色。
	var faction := GameDatabase.get_faction(str(GameDatabase.get_character(character_id).get("faction", "")))
	_queue.append({"texture":texture, "title":str(data.get("skill_name", "")), "color":faction.get("color", "")})
	if visible:
		return
	_start_next()
	if not replay and is_instance_valid(pause_service):
		_token = pause_service.acquire_pause(PAUSE_REASON)


## 先完成换图再显示遮罩，防止连播首帧出现上一名角色。
func _start_next() -> void:
	# 本次播放数据仅含本地资源与已公开信息。
	var entry: Dictionary = _queue.pop_front()
	# 当前全幅画，按实际纹理尺寸计算比例。
	var texture: Texture2D = entry.texture
	_aspect = texture.get_size().aspect()
	_title = entry.title
	_color = Color.from_string(str(entry.color), BattleUIStyle.get_color("faction_neutral"))
	_effect.set_shader_parameter("portrait", texture)
	_phase = 0.0
	_refresh()
	show()
	set_process(true)


func _process(delta: float) -> void:
	_phase += delta / maxf(duration_seconds, 0.1)
	if _phase < 1.0:
		_refresh()
	elif _queue.is_empty():
		stop()
	else:
		_start_next()


## 屏幕可在演出时缩放，宽屏按标准高度限制裁切。
func _refresh() -> void:
	# 相对视口的画幅宽高比，非零下限用于最小化窗口。
	var ratio := maxf(_screen.size.aspect(), 0.01)
	# 宽画幅不额外放大主体，窄画幅按可用宽度收缩。
	var width := portrait_width * minf(1.0, DESIGN_SIZE.aspect() / ratio)
	_effect.set_shader_parameter("extent", Vector2(width, width * ratio / _aspect))
	_effect.set_shader_parameter("phase", _phase)
	_caption.queue_redraw()


## 技能名从左侧滑入并晚于立绘淡出。
func _draw_caption() -> void:
	# 设计单位到视口像素的倍率，适配不同窗口大小。
	var unit := minf(_caption.size.x / DESIGN_SIZE.x, _caption.size.y / DESIGN_SIZE.y)
	if unit <= 0.0:
		return
	# 装饰使用设计单位，标题字号按视口等比变化。
	var area := _caption.size / unit
	_caption.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE * unit)
	# 标题在第 2 帧开始出现，到第 5 帧落定。
	var enter := smoothstep(0.04, 0.25, _phase)
	# 独立退场，立绘收回后仍显示几帧技能名。
	var alpha := enter * (1.0 - smoothstep(0.87, 1.0, _phase))
	# 标题相对屏幕左下定位。
	var origin := TITLE_ORIGIN + Vector2(-86.0 * (1.0 - enter), area.y - DESIGN_SIZE.y)
	_caption.draw_set_transform(origin * unit, 0.0, Vector2.ONE * unit)
	# 两个交叠的菱形映衬技能名，随势力条同步显现。
	var diamond := PackedVector2Array([Vector2(-75, 0), Vector2(0, -75), Vector2(75, 0), Vector2(0, 75), Vector2(-75, 0)])
	_caption.draw_polyline(diamond, Color(_color.lightened(0.35), alpha * 0.68), 2.0, true)
	_caption.draw_set_transform((origin + Vector2(0, -58)) * unit, 0.0, Vector2.ONE * unit * 0.72)
	_caption.draw_polyline(diamond, Color(_color.lightened(0.5), alpha * 0.46), 2.0, true)
	_caption.draw_set_transform(origin * unit, 0.0, Vector2.ONE * unit)
	# 按真实字体度量缩小长标题，避免裁掉尾字。
	var measured := Typography.SEMIBOLD.get_string_size(_title, HORIZONTAL_ALIGNMENT_LEFT, -1, TITLE_SIZE).x
	# 势力条向右展开，保持与文字的视觉重心错开。
	var width := clampf(measured, STRIPE_MIN, TITLE_WIDTH) * enter
	_caption.draw_rect(Rect2(22, 12, width, 14), Color(_color, alpha))
	# 底部高光与条身共用长度。
	_caption.draw_line(Vector2(22, 12), Vector2(22 + width, 12), Color(1, 1, 1, alpha * 0.65), 1.0)
	# 短标题使用标准字重与字号。
	var font_size := maxi(1, int(TITLE_SIZE * minf(1.0, TITLE_WIDTH / maxf(1.0, measured))))
	_caption.draw_string_outline(Typography.SEMIBOLD, Vector2.ZERO, _title, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, 6, Color(0.02, 0.04, 0.09, alpha * 0.86))
	_caption.draw_string(Typography.SEMIBOLD, Vector2.ZERO, _title, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, Color(1, 1, 1, alpha))


## 自然结束、重开、断线和卸载共用清理入口，只释放本组件的暂停。
func stop() -> void:
	hide()
	set_process(false)
	_queue.clear()
	_effect.set_shader_parameter("portrait", null)
	# 释放会同步恢复规则队列，先清空旧令牌，避免覆盖恢复期间新发动的演出。
	var previous_token := _token
	_token = -1
	if previous_token >= 0 and is_instance_valid(pause_service):
		pause_service.release_pause(previous_token)


func _exit_tree() -> void:
	stop()
