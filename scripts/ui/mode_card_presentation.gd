extends Node

## 模式陈列卡的独立装饰组件。父节点仍是原生Button，选择、焦点与开局信号由首页管理。
## 卡面使用矢量徽记、序号和深色信息页脚；不加载武将数据库，不持有游戏模式状态。

## 卡片序号；0至6用于读取静态徽记与栏目短名，默认0对应身份模式，运行时无需调整。
@export_range(0, 6, 1) var mode_index: int = 0
## 深色页脚高度；默认106像素，与卡片标题区相匹配，修改时应同步场景中的文字边距。
@export_range(80.0, 140.0, 1.0) var footer_height: float = 106.0
## 徽记尺寸；默认108像素，0以外的正数均可，用于调整装饰比例，运行时无需修改。
@export_range(64.0, 160.0, 1.0) var emblem_size: float = 108.0
## 内框距边缘的留白；默认14像素，避免装饰线与卡片边框重叠。
const INSET: float = 14.0
## 序号与模式短名；纯展示文案，不用于解析规则ID或提交玩法请求。
const CAPTIONS: Array[String] = ["STANDARD", "CHALLENGE", "TEAM PLAY", "DUEL", "FORTUNE", "EXPEDITION", "SURVIVAL"]
## 七种模式的矢量徽记；只作为低成本界面装饰，尺寸由emblem_size统一控制。
const EMBLEMS: Array[Texture2D] = [
	preload("res://assets/ui/menu/identity.svg"),
	preload("res://assets/ui/menu/crown.svg"),
	preload("res://assets/ui/menu/team.svg"),
	preload("res://assets/ui/menu/duel.svg"),
	preload("res://assets/ui/menu/fortune.svg"),
	preload("res://assets/ui/menu/expedition.svg"),
	preload("res://assets/ui/menu/survival.svg"),
]
## 静态底材按明暗分区，适应紧凑窗口时仅纸面随高度变化。
const FACE := preload("res://assets/ui/menu/face.svg")
## 轨道、切角和箭头共用一张深色底图。
const BASE := preload("res://assets/ui/menu/base.svg")
## 选中外框含勾选及右下角高光，外扩量对应纹理透明边缘。
const SELECTED := preload("res://assets/ui/menu/selection.svg")
## 选中框在卡面四周的留白，避免裁掉发光边线。
const BLEED := 9.0
## 模式简述按七种展示顺序排列，不参与模式判定。
const TAGS := ["随机身份，阵营对抗", "智勇博弈 · 单挑或合作挑战", "默契配合 · 团队战术对抗", "逐个击破 · 极限单挑对决", "每轮机缘 · 阵营对抗", "协力闯关 · 迎战强敌", "全员混战 · 生存至最后"]
## 静态装饰与共用字重。
const ART := preload("res://scripts/ui/menu_art.gd")
## 原生卡片按钮；初始为空，入树后绑定直接父节点，组件不越界查找首页。
var _button: Button
## 复用的页脚样式；只在主题改变时重建，不在每次绘制分配资源。
var _footer: StyleBoxFlat


## 注册绘制和主题监听；没有逐帧处理，不改变原按钮的点击区域。
func _ready() -> void:
	_button = get_parent() as Button
	_button.get_child(0).get_child(0).add_theme_font_override("font", Typography.SEMIBOLD)
	_button.draw.connect(_draw_card)
	_button.resized.connect(_button.queue_redraw)
	_button.toggled.connect(_on_toggled)
	GameSettings.ui_style_changed.connect(_on_style_changed)
	refresh_style()


## 切换选中态仅请求重绘；按钮信号继续由原有业务代码消费。
func _on_toggled(_selected: bool) -> void:
	_button.queue_redraw()


## 等主题协调器写入活动配色后再更新装饰，避免混用新旧主题。
func _on_style_changed(_style_id: String) -> void:
	call_deferred("refresh_style")


## 构造深色页脚；其浅色文字使用on_dark语义，与内容面的深色正文分离。
func refresh_style() -> void:
	_footer = StyleBoxFlat.new()
	_footer.bg_color = Color("504638")
	_footer.set_corner_radius_all(11)
	_footer.corner_radius_bottom_left = 11
	_footer.corner_radius_bottom_right = 11
	_button.queue_redraw()


## 绘制没有鼠标区域的装饰；所有坐标由宿主尺寸计算，窗口拉伸后自动保持比例。
func _draw_card() -> void:
	# 可用卡面矩形；留出页脚和边缘，避免徽记遮挡文字。
	var face: Rect2 = Rect2(Vector2.ONE * INSET, Vector2(_button.size.x - INSET * 2.0, _button.size.y - footer_height - INSET * 2.0))
	# 香槟金线色；选中时提高饱和度，无需额外闪烁动画。
	var gold: Color = ART.GOLD if _button.button_pressed else Color("9b845e")
	# 展示序号；超出范围时钳制，编辑器中不产生数组越界。
	var index: int = clampi(mode_index, 0, CAPTIONS.size() - 1)
	# 中央徽记位置；相对纸面中心略下移，为顶部编号留出呼吸空间。
	var center: Vector2 = face.get_center() + Vector2(0.0, 16.0)
	# 紧凑卡身的徽记绘制尺寸；保留顶部编号空间，不修改按钮布局或文字字号。
	var fitted_emblem_size: float = minf(emblem_size * 1.22, face.size.y - INSET)
	# 纸面和暗色页脚精确相接，保留原生按钮的点击尺寸。
	var seam := _button.size.y - footer_height
	_button.draw_texture_rect(FACE, Rect2(0, 0, _button.size.x, seam + 1), false)
	_button.draw_texture_rect(BASE, Rect2(0, seam, _button.size.x, footer_height), false)
	_button.draw_texture_rect(EMBLEMS[index], Rect2(center - Vector2.ONE * fitted_emblem_size * 0.5, Vector2.ONE * fitted_emblem_size), false)
	# 信息胶囊随短句宽度伸缩，右侧留出箭头空间。
	var width := Typography.MEDIUM.get_string_size(TAGS[index], HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x + 16.0
	_button.draw_style_box(_footer, Rect2(24, seam + 70, width, 21))
	_button.draw_string(Typography.MEDIUM, Vector2(32, seam + 85), TAGS[index], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, ART.LIGHT)
	_button.draw_string(Typography.CAPTION, Vector2(25, 34), "%02d  /" % (index + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color("856c49"))
	_button.draw_string(Typography.CAPTION, Vector2(62, 34), CAPTIONS[index], HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color("473a2c"))
	if _button.button_pressed:
		_button.draw_texture_rect(SELECTED, Rect2(Vector2.ZERO, _button.size).grow(BLEED), false)
		if width < 137:
			_button.draw_string(Typography.CAPTION, Vector2(164, seam + 85), "SELECTED", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, gold)
