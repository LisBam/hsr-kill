class_name CharacterSelectionPanel
extends Control

## 标题、身份铭牌及选将按钮共享的局内美术。
const SELECTION_ART := preload("res://scripts/ui/selection_art.gd")

## 可取消的面板入场；只订阅显隐，不延迟关闭、提交或权威状态更新。
const SURFACE_MOTION: Script = preload("res://scripts/ui/ui_surface_motion.gd")

## 局内外壳样式；只组织面板与按钮层次，不改变规则语义色和内容尺寸。
const BATTLE_STYLE: Script = preload("res://scripts/ui/battle_surface_style.gd")

## 座次与身份选中按钮的固定字体色；纯白避免文字与强调底色重合，所有交互状态统一使用。
const SELECTED_ASSIGNMENT_FONT_COLOR: Color = Color.WHITE

## 选将界面组件。该组件只渲染观察者可见候选、临时高亮和确认进度，通过稳定武将 ID 发出选择请求。

## 玩家确认武将时发出的信号；参数为稳定武将配置 ID，不携带节点或配置引用。
signal character_selected(character_id: String)

## 玩家确认完整选将数据时发出的信号；包含武将 ID，可选座次、身份和 AI 调整目标，全部字段可序列化。
signal selection_submitted(selection_data: Dictionary)

## 玩家点击单张候选上方“换将”按钮时发出的信号；参数只包含被替换候选的稳定武将 ID。
signal candidate_replacement_requested(character_id: String)

## 本地修改自选座次或身份时发出的预览信号；参数始终是已经完成一号位与领袖联动后的稳定组合。
signal custom_assignment_preview_requested(seat_number: int, identity: String)

## 选将候选或公开领袖武将牌请求显示统一悬停信息时发出的转发信号。
signal information_requested(information: Dictionary, anchor_rect: Rect2)

## 选将武将牌结束悬停或节点释放时发出的统一信息关闭转发信号。
signal information_dismissed

## 正式武将牌场景；五张候选牌与局内角色牌复用同一 Node2D 模型和数据渲染逻辑。
const PLAYER_TARGET_VIEW_SCENE: PackedScene = preload("res://scenes/components/player_target_view.tscn")

## 选将标题节点的组件内相对路径；节点位于 SelectionFrame 下，不依赖场景唯一名称所有权。
const TITLE_LABEL_PATH: NodePath = NodePath("SelectionFrame/CharacterSelectionTitle")

## 选将状态文本节点的组件内相对路径；节点保留兼容但正式界面默认隐藏。
const STATUS_LABEL_PATH: NodePath = NodePath("SelectionFrame/CharacterSelectionStatus")

## 候选武将牌承载区的组件内相对路径；所有动态候选都只添加到该容器。
const CANDIDATE_AREA_PATH: NodePath = NodePath("SelectionFrame/CharacterCandidateArea")

## 候选滚动内容节点的组件内相对路径；正式武将牌和换将按钮都只添加到该节点。
const CANDIDATE_CONTENT_PATH: NodePath = NodePath("SelectionFrame/CharacterCandidateArea/CandidateScrollContent")

## 领袖武将牌承载区的组件内相对路径；领袖亮将后创建的只读牌面添加到该容器。
const LEADER_CHARACTER_AREA_PATH: NodePath = NodePath("SelectionFrame/LeaderCharacterArea")

## 领袖牌标题节点的组件内相对路径；仅在领袖牌面可见时同步显示。
const LEADER_CHARACTER_LABEL_PATH: NodePath = NodePath("SelectionFrame/LeaderCharacterLabel")

## 领袖牌与候选牌之间竖向分隔线的组件内相对路径；没有公开领袖时保持隐藏且不占候选区域。
const LEADER_DIVIDER_PATH: NodePath = NodePath("SelectionFrame/LeaderDivider")

## 旧场景缺少领袖分隔线时使用的默认矩形；2像素宽竖线位于领袖牌区与候选区之间。
const LEADER_DIVIDER_RECT: Rect2 = Rect2(200.0, 82.0, 2.0, 242.0)

## 旧场景缺少领袖分隔线时使用的暗金颜色；透明度0.72保证分隔可见但不抢占武将牌视觉层级。
const LEADER_DIVIDER_COLOR: Color = Color(0.78, 0.63, 0.34, 0.72)

## 选将确认按钮的组件内相对路径；按钮只提交稳定武将 ID。
const CONFIRM_BUTTON_PATH: NodePath = NodePath("SelectionFrame/ConfirmCharacterButton")

## 自选模式与 AI 调整模式切换全部武将列表的按钮路径。
const ALL_CHARACTERS_BUTTON_PATH: NodePath = NodePath("SelectionFrame/AllCharactersButton")

## 自选座次按钮容器路径；按钮数量按本局总座次动态创建。
const SEAT_BUTTONS_PATH: NodePath = NodePath("SelectionFrame/SeatButtons")

## 自选身份按钮容器路径；固定显示领袖、忠臣、反贼与内奸四种身份。
const IDENTITY_BUTTONS_PATH: NodePath = NodePath("SelectionFrame/IdentityButtons")

## 自选模式候选区域矩形；为多行全部武将与下方座次、身份按钮预留空间。
const CUSTOM_CANDIDATE_RECT: Rect2 = Rect2(24.0, 68.0, 992.0, 424.0)

## 非自选模式候选区与确认按钮之间的垂直安全间距；默认18像素，使隐藏控件不再保留空白区。
const NON_CUSTOM_CANDIDATE_CONFIRM_GAP: float = 18.0

## 全武将模式主框距离视口四边的安全边距；16像素可最大化牌面区域并避免贴边裁切。
const ALL_CHARACTERS_FRAME_MARGIN: float = 16.0

## 候选换将按钮宽度；96像素可稳定容纳“换将 20”且不遮挡相邻牌面。
const REPLACEMENT_BUTTON_WIDTH: float = 96.0

## 候选换将按钮高度；30像素与设置紧凑按钮规格一致，悬停时不会推动牌面布局。
const REPLACEMENT_BUTTON_HEIGHT: float = 30.0

## 换将按钮距候选牌底边的内缩；默认12像素使按钮在牌面底部略微上移且不额外占据候选网格高度。
const REPLACEMENT_BUTTON_BOTTOM_INSET: float = 12.0

## 全武将模式确认按钮上方与滚动区之间的间距；12像素保证滚动条不会贴住主要操作。
const ALL_CHARACTERS_CONFIRM_GAP: float = 12.0

## 全武将模式右上返回按钮为常驻菜单预留的横向空间；避免两个可点击入口发生视觉或输入覆盖。
const ALL_CHARACTERS_MENU_BUTTON_CLEARANCE: float = 192.0

## 四种身份按钮的稳定排列；显示文字与主题颜色均从该表统一解析。
const IDENTITY_OPTIONS: Array[Dictionary] = [
	{"id":"leader", "label":"领袖"},
	{"id":"loyalist", "label":"忠臣"},
	{"id":"rebel", "label":"反贼"},
	{"id":"renegade", "label":"内奸"},
	{"id":"landlord", "label":"地主"},
	{"id":"peasant", "label":"农民"},
	{"id":"blue", "label":"蓝方"},
	{"id":"red", "label":"红方"},
]

## 候选武将牌之间的水平与垂直间距；默认8像素，让多行候选在保留原尺寸牌面的前提下更紧凑。
@export_range(0.0, 48.0, 1.0) var candidate_gap: float = 8.0

## 鼠标滚轮每一格推动候选区的像素数；默认96像素约为半张武将牌高度，桌面端可快速浏览多行候选。
@export_range(24.0, 240.0, 1.0) var candidate_wheel_scroll_step: float = 96.0

## 候选武将悬停时的放大倍数；默认1.08提供清晰反馈且不会明显遮挡相邻牌，运行时无需动态修改。
@export_range(1.0, 1.25, 0.01) var candidate_hover_scale: float = 1.08
## 放大时在徽章、牌框和滚动区边缘之间保留的逻辑像素，避免贴边裁切。
const HOVER_EDGE_GAP := 2.0

## 候选武将悬停放大与恢复的过渡时长；默认0.14秒兼顾响应速度与缩放可见性，运行时无需动态修改。
@export_range(0.0, 0.5, 0.01) var candidate_hover_transition_seconds: float = 0.14

## 候选区空白位置开始拖动前允许的最大位移；超过该值后转为滚动，避免轻点空白区域误触控件。
@export_range(4.0, 48.0, 1.0) var candidate_blank_drag_tolerance: float = 18.0

## 已公开领袖武将牌的显示缩放；默认0.78使其弱于可选候选并保留分隔层级，运行时无需动态修改。
@export_range(0.5, 1.0, 0.01) var leader_character_scale: float = 1.0

## 选将标题；根据领袖先选、其他玩家同时选和等待公开三个状态显示明确说明。
## 使用富文本只为身份名称应用阵营色，其余提示保持主题主文字色。
@onready var _title_label: RichTextLabel = get_node_or_null(TITLE_LABEL_PATH) as RichTextLabel

## 阶段说明文本；展示领袖已亮武将和其他玩家确认进度，不泄漏隐藏选择内容。
@onready var _status_label: Label = get_node_or_null(STATUS_LABEL_PATH) as Label

## 候选武将牌承载区域；只负责提供局部坐标，牌面根节点保持 Node2D 类型。
@onready var _candidate_area: Control = get_node_or_null(CANDIDATE_AREA_PATH) as Control

## 候选滚动内容节点；其最小高度按实际行数更新，ScrollContainer据此决定是否显示垂直滚动条。
@onready var _candidate_content: Control = get_node_or_null(CANDIDATE_CONTENT_PATH) as Control

## 选将主框；普通模式保持场景几何，全武将模式临时扩展到视口安全边距内。
@onready var _selection_frame: Panel = get_node_or_null("SelectionFrame") as Panel

## 领袖武将牌承载区域；领袖确认后固定显示在选将框左侧，不参与候选点击或提交。
@onready var _leader_character_area: Control = get_node_or_null(LEADER_CHARACTER_AREA_PATH) as Control

## 领袖武将牌标题；仅在领袖已经亮将时显示，用于说明左侧只读牌面归属。
@onready var _leader_character_label: Label = get_node_or_null(LEADER_CHARACTER_LABEL_PATH) as Label

## 领袖牌与候选牌之间的竖向分隔线；只在领袖武将已经公开时显示。
@onready var _leader_divider: ColorRect = get_node_or_null(LEADER_DIVIDER_PATH) as ColorRect

## 选将确认按钮；只有已临时选中候选且规则快照允许选择时才可用。
@onready var _confirm_button: Button = get_node_or_null(CONFIRM_BUTTON_PATH) as Button

## “所有武将”按钮；仅房主权威选项允许时显示，切换只改变本地候选展示范围。
@onready var _all_characters_button: Button = get_node_or_null(ALL_CHARACTERS_BUTTON_PATH) as Button

## 座次按钮容器；自选模式按当前总人数生成一号位至末号位按钮。
@onready var _seat_buttons: HBoxContainer = get_node_or_null(SEAT_BUTTONS_PATH) as HBoxContainer

## 身份按钮容器；自选模式固定生成四种身份按钮并按剩余名额禁用。
@onready var _identity_buttons: HBoxContainer = get_node_or_null(IDENTITY_BUTTONS_PATH) as HBoxContainer

## 座次行标题；与按钮容器同时显隐。
@onready var _seat_selection_label: Label = get_node_or_null("SelectionFrame/SeatSelectionLabel") as Label

## 身份行标题；与按钮容器同时显隐。
@onready var _identity_selection_label: Label = get_node_or_null("SelectionFrame/IdentitySelectionLabel") as Label

## 最近一次选将快照；只包含本地可见候选和公开确认状态，用于重绘界面。
var _snapshot: Dictionary = {}

## 本地临时选中的武将 ID；点击确认前不会发送规则动作或改变公开状态。
var _selected_character_id: String = ""

## 1v1车轮战阵容阶段按点击顺序保存的三名武将ID；数组顺序就是不可变出场顺序。
var _selected_wheel_duel_lineup: Array[String] = []

## 当前候选武将 ID 到正式武将牌视图的映射；只用于同步金色选中边框。
var _candidate_views: Dictionary = {}

## 当前左侧领袖武将牌视图；领袖尚未确认或选将界面关闭时为 null。
var _leader_character_view: PlayerTargetView

## 候选武将 ID 到未缩放基础位置的映射；悬停补间始终相对该位置居中放大并恢复。
var _candidate_base_positions: Dictionary = {}

## 候选武将 ID 到基础缩放的映射；全部武将多行布局会缩小牌面，悬停仍相对该比例放大。
var _candidate_base_scales: Dictionary = {}

## 候选武将 ID 到当前缩放补间的映射；重复进入或离开时停止旧补间，避免多个动画同时写入同一节点。
var _candidate_hover_tweens: Dictionary = {}

## 候选武将 ID 到换将按钮的映射；只有仍可消耗换将卡的普通随机候选会创建按钮。
var _replacement_buttons: Dictionary = {}

## 候选区域存在领袖时的原始左边界；从场景保存几何读取，避免脚本重复硬编码布局坐标。
var _candidate_area_with_leader_left: float = 0.0

## 候选区域不存在领袖时的左边界；与领袖只读区域左边缘对齐，使候选直接占用空出的空间。
var _candidate_area_without_leader_left: float = 0.0

## 候选区域固定右边界；切换领袖占位时只改变左边界，不影响确认按钮或选将框宽度。
var _candidate_area_right: float = 0.0

## 场景保存的普通候选区域位置；退出全部武将多行布局时恢复，不硬编码重复几何。
var _candidate_default_position: Vector2 = Vector2.ZERO

## 场景保存的普通候选区域尺寸；退出全部武将多行布局时恢复。
var _candidate_default_size: Vector2 = Vector2.ZERO

## 必需场景节点是否已经完整绑定；为 false 时组件保持隐藏并拒绝渲染，避免产生连续空实例报错。
var _required_nodes_ready: bool = false

## 当前标题中身份文字实际使用的颜色；用于主题切换后重绘与自动化验证，不参与身份规则判断。
var _rendered_identity_color: Color = Color.WHITE

## 当前是否显示全部武将；只属于本地选将界面，不写入权威状态。
var _showing_all_characters: bool = false

## 当前临时选中的座次号；-1表示尚未选择，确认前不占用权威名额。
var _selected_seat_number: int = -1

## 当前临时选中的身份 ID；空字符串表示尚未选择。
var _selected_identity: String = ""

## 当前动态座次按钮映射；键为从1开始的座次号，值为主题按钮节点。
var _seat_button_views: Dictionary = {}

## 当前动态身份按钮映射；键为稳定身份 ID，值为主题按钮节点。
var _identity_button_views: Dictionary = {}

## 普通选将布局的节点矩形缓存；退出全武将模式时原样恢复，避免重复硬编码场景坐标。
var _default_layout_rects: Dictionary = {}

## 候选空白区域当前是否正在追踪鼠标或触摸拖动；只在未被武将牌输入区消费的手势中启用。
var _candidate_blank_drag_tracking: bool = false

## 候选空白区域拖动的起始画布坐标；用于区分点击、原生拖条操作与滚动手势。
var _candidate_blank_drag_start_position: Vector2 = Vector2.ZERO

## 候选空白区域最近一次画布坐标；连续拖动时以相邻事件的位移更新滚动值。
var _candidate_blank_drag_last_position: Vector2 = Vector2.ZERO

## 候选空白区域当前手势是否已进入滚动；进入后释放不会触发底层控件或后续点击。
var _candidate_blank_drag_active: bool = false


## 初始化确认信号并保持选将遮罩默认隐藏，直到收到规则核心快照。
func _ready() -> void:
	_ensure_leader_divider()
	_required_nodes_ready = _validate_required_nodes()
	if not _required_nodes_ready:
		visible = false
		return
	BATTLE_STYLE.apply_interaction_button(_confirm_button)
	SELECTION_ART.button(_confirm_button, true)
	_confirm_button.pressed.connect(_confirm_selection)
	_seat_buttons.draw.connect(SELECTION_ART.divider.bind(_seat_buttons, _selection_frame))
	BATTLE_STYLE.apply_interaction_button(_all_characters_button)
	_all_characters_button.pressed.connect(_toggle_all_characters)
	# 候选区只允许垂直滚动；横向始终由自适应列数完整容纳，避免左右滑动寻找牌面。
	var candidate_scroll: ScrollContainer = _candidate_area as ScrollContainer
	if candidate_scroll != null:
		candidate_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		# 候选滚动条始终保留，滚轮滚动后仍可通过右侧拖条继续浏览下方武将。
		candidate_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_ALWAYS
		# 空白候选区也必须能拖动；武将牌自身输入会先消费事件并走独立滚动信号，二者不会重复滚动。
		candidate_scroll.gui_input.connect(_on_candidate_area_gui_input)
		# 右侧原生拖条；与候选内容位移共用同一数值，直接拖动滑块也能显示相同位置。
		candidate_scroll.get_v_scroll_bar().value_changed.connect(_on_candidate_scroll_bar_value_changed)
	if _candidate_content != null:
		# 候选内容节点会覆盖滚动容器的全部空白区域；必须直接转发手势，否则空白位置会在此节点被拦截。
		_candidate_content.mouse_filter = Control.MOUSE_FILTER_STOP
		_candidate_content.size_flags_vertical = Control.SIZE_EXPAND_FILL
		_candidate_content.gui_input.connect(_on_candidate_area_gui_input)
	_status_label.visible = false
	_leader_character_label.visible = false
	_leader_character_area.visible = false
	_leader_divider.visible = false
	_all_characters_button.visible = false
	_seat_buttons.visible = false
	_identity_buttons.visible = false
	_seat_selection_label.visible = false
	_identity_selection_label.visible = false
	_candidate_area_with_leader_left = _candidate_area.position.x
	_candidate_area_without_leader_left = _leader_character_area.position.x
	_candidate_area_right = _candidate_area.position.x + _candidate_area.size.x
	_candidate_default_position = _candidate_area.position
	_candidate_default_size = _candidate_area.size
	_capture_default_layout()
	refresh_ui_style()
	visible = false
	SURFACE_MOTION.attach(_selection_frame, "modal")


## 按当前活动 UI 风格重绘选将框与候选武将牌；候选集合、临时选择和悬停补间保持不变。
func refresh_ui_style() -> void:
	if not _required_nodes_ready or not is_node_ready():
		return
	# 选将背景遮罩；保持阻断牌桌输入的行为，只更新主题透明色。
	var selection_shade: ColorRect = get_node_or_null("SelectionShade") as ColorRect
	if selection_shade != null:
		selection_shade.color = BATTLE_STYLE.get_color("shade")
	# 选将主框；统一使用主题选择面板与边框语义。
	var selection_frame: Panel = get_node_or_null("SelectionFrame") as Panel
	if selection_frame != null:
		selection_frame.add_theme_stylebox_override("panel", BATTLE_STYLE.make_inset_panel(BATTLE_STYLE.get_color("selection_panel"), BATTLE_STYLE.get_color("border"), 2, 6))
	_title_label.add_theme_color_override("default_color", BATTLE_STYLE.get_color("text_primary"))
	_title_label.add_theme_font_size_override("normal_font_size", 24)
	_title_label.add_theme_font_override("normal_font", Typography.SEMIBOLD)
	_status_label.add_theme_color_override("font_color", BATTLE_STYLE.get_color("text_secondary"))
	if _leader_character_label.visible:
		SELECTION_ART.badge(_leader_character_label, _public_badge_identity())
	_leader_divider.color = Color(BATTLE_STYLE.get_color("border"), 0.72)
	BATTLE_STYLE.apply_interaction_button(_confirm_button)
	SELECTION_ART.button(_confirm_button, true)
	BATTLE_STYLE.apply_interaction_button(_all_characters_button, BATTLE_STYLE.get_color("panel"), BATTLE_STYLE.get_color("accent"), _showing_all_characters)
	_seat_selection_label.add_theme_color_override("font_color", BATTLE_STYLE.get_color("text_secondary"))
	_identity_selection_label.add_theme_color_override("font_color", BATTLE_STYLE.get_color("text_secondary"))
	for seat_button_variant: Variant in _seat_button_views.values():
		# 当前座次按钮；选中项使用强调边框，禁用项继续保留低对比度主题。
		var seat_button: Button = seat_button_variant as Button
		if seat_button != null:
			_apply_assignment_button_style(seat_button, BATTLE_STYLE.get_color("accent"), int(seat_button.get_meta("seat_number", -1)) == _get_displayed_seat_number())
	for identity_variant: Variant in _identity_button_views.keys():
		# 当前身份按钮；边框使用身份语义色，使选择结果与局内身份徽记一致。
		var identity: String = str(identity_variant)
		var identity_button: Button = _identity_button_views[identity] as Button
		if identity_button != null:
			_apply_assignment_button_style(identity_button, BATTLE_STYLE.get_color("identity_%s" % identity, BATTLE_STYLE.get_color("accent")), identity == _selected_identity)
	for replacement_button_variant: Variant in _replacement_buttons.values():
		# 当前换将按钮；主题切换只重绘颜色，不改变剩余张数、悬停显隐或候选内容。
		var replacement_button: Button = replacement_button_variant as Button
		if replacement_button != null:
			BATTLE_STYLE.apply_interaction_button(replacement_button, BATTLE_STYLE.get_color("panel"), BATTLE_STYLE.get_color("accent"), false)
	if _leader_character_view != null and is_instance_valid(_leader_character_view):
		_leader_character_view.refresh_ui_style()
	for candidate_view_variant: Variant in _candidate_views.values():
		# 当前候选武将牌；只更新配色，不改变选中状态或基础位置。
		var candidate_view: PlayerTargetView = candidate_view_variant as PlayerTargetView
		if candidate_view != null and is_instance_valid(candidate_view):
			candidate_view.refresh_ui_style()
	# 当前身份标题；富文本颜色不会自动继承后续主题变化，需要按保存的本人身份重新写入。
	if visible and not _snapshot.is_empty():
		_render_header()


## 为仍在编辑器内存中的旧主场景补建领袖分隔线；新节点继续使用稳定相对路径参与统一校验和显隐。
func _ensure_leader_divider() -> void:
	if _leader_divider != null:
		return
	# 选将主框；旧场景只有在该稳定父节点存在时才能安全补建分隔线。
	var selection_frame: Control = get_node_or_null("SelectionFrame") as Control
	if selection_frame == null:
		return
	# 运行时领袖分隔线；几何和颜色与正式场景资源保持一致，编辑器重新载入场景后不会产生视觉差异。
	var runtime_leader_divider: ColorRect = ColorRect.new()
	runtime_leader_divider.name = StringName(LEADER_DIVIDER_PATH.get_name(LEADER_DIVIDER_PATH.get_name_count() - 1))
	runtime_leader_divider.position = LEADER_DIVIDER_RECT.position
	runtime_leader_divider.size = LEADER_DIVIDER_RECT.size
	runtime_leader_divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	runtime_leader_divider.color = LEADER_DIVIDER_COLOR
	runtime_leader_divider.visible = false
	selection_frame.add_child(runtime_leader_divider)
	_leader_divider = runtime_leader_divider


## 接收裁剪后的选将快照并重建候选牌；任何隐藏选择都不会进入该组件。
func bind_snapshot(snapshot: Dictionary) -> void:
	if not _required_nodes_ready:
		return
	# 自选座次身份关闭时，本次快照的座次与身份既不可选择也不可提交，任何上下文都不得保留本地缓存值。
	# 该归零必须先于下方的上下文延续判断：否则延续分支会跳过复位，让上一局或上一阶段的座次身份
	# 经“同一选将上下文”存活到本局，既写进标题也写进确认载荷。
	if not bool(snapshot.get("allow_custom_assignment", false)):
		_selected_seat_number = -1
		_selected_identity = ""
	# 当前滚动位置；同一选将上下文内换将或名额刷新后恢复，避免下方候选突然跳回列表顶部。
	var candidate_scroll: ScrollContainer = _candidate_area as ScrollContainer
	# 上一份快照的垂直滚动值；新阶段不恢复，同一阶段刷新时延迟写回。
	var previous_scroll_vertical: int = candidate_scroll.scroll_vertical if candidate_scroll != null else 0
	# 是否延续同一私有选将上下文；阶段或AI目标变化时必须清除全部临时选择。
	var preserves_local_context: bool = visible and str(_snapshot.get("phase", "")) == str(snapshot.get("phase", "")) and int(_snapshot.get("target_player_id", -1)) == int(snapshot.get("target_player_id", -1))
	_snapshot = snapshot.duplicate(true)
	if not preserves_local_context:
		_selected_character_id = str(snapshot.get("local_selected_character_id", "")) if bool(snapshot.get("retains_selected_character", false)) else ""
		_selected_wheel_duel_lineup.clear()
		# 首次进入最终自选阶段时，座次和身份按钮默认高亮首次随机分配的结果；普通选将不保留这些临时值。
		# 自选真人首任领袖也在第一次公开选将快照读取同一默认值，判断以权威allow_custom_assignment字段为准。
		_selected_seat_number = int(snapshot.get("preview_seat_number", snapshot.get("initial_seat_number", -1))) if bool(snapshot.get("allow_custom_assignment", false)) else -1
		_selected_identity = str(snapshot.get("preview_identity", snapshot.get("initial_identity", ""))) if bool(snapshot.get("allow_custom_assignment", false)) else ""
		_showing_all_characters = false
		_apply_all_characters_layout(false)
	elif str(snapshot.get("phase", "")) == CharacterSelectionService.PHASE_CUSTOM:
		# 权威预览回包；联机或其他输入源改变座次身份后以房主规范化结果覆盖本地临时状态。
		_selected_seat_number = int(snapshot.get("preview_seat_number", _selected_seat_number))
		_selected_identity = str(snapshot.get("preview_identity", _selected_identity))
	# 已确认、尚未轮到本地或仅等待其他玩家的阶段不显示空选将框，避免首任领袖确认后再次弹出无候选遮罩。
	# 车轮战抓将阶段是唯一例外：双方共享同一个公共候选池界面，必须常驻，未轮到本地时只读观察对方抓将。
	# 该阶段“轮到谁”改由候选逐槽的可点击性表达，不再用整个面板的显隐表达，避免另一方界面凭空消失。
	# 本地是否处于车轮战抓将阶段；该阶段面板常驻，未轮到时仍显示同一候选池与对方选择标记。
	var is_wheel_duel_draft: bool = str(_snapshot.get("selection_kind", "initial")) == "wheel_duel" and str(_snapshot.get("phase", "")) == WheelDuelSelectionService.PHASE_DRAFT
	visible = (bool(_snapshot.get("can_select", false)) or is_wheel_duel_draft) and not str(_snapshot.get("phase", "")).is_empty() and str(_snapshot.get("phase", "")) != CharacterSelectionService.PHASE_COMPLETE
	if not visible:
		return
	if str(_snapshot.get("selection_kind", "initial")) == "wheel_duel" and str(_snapshot.get("phase", "")) == WheelDuelSelectionService.PHASE_DRAFT:
		_selected_character_id = ""
	_render_header()
	_render_leader_character()
	_render_custom_assignment_controls()
	_render_candidates()
	# 首任领袖在最终自选阶段只确认座次身份：公开武将已由权威快照保留，候选列表刻意为空，不能套用“离开候选则清空选择”的普通规则。
	# 当前仅AI延后分配兼容快照可能带有该标记；已一次性确认的真人首任领袖不会再次显示本面板。
	var retains_initial_leader_character: bool = bool(_snapshot.get("retains_selected_character", false))
	if str(_snapshot.get("selection_kind", "initial")) != "wheel_duel" and not retains_initial_leader_character and not _get_displayed_candidate_ids().has(_selected_character_id):
		_selected_character_id = ""
		_selected_wheel_duel_lineup.clear()
	_update_confirm_state()
	if preserves_local_context and candidate_scroll != null:
		candidate_scroll.set_deferred("scroll_vertical", previous_scroll_vertical)


## 在正式对局开始后隐藏选将遮罩并清理动态候选牌。
func close() -> void:
	visible = false
	_apply_all_characters_layout(false)
	if not _required_nodes_ready:
		_snapshot.clear()
		_selected_character_id = ""
		_selected_seat_number = -1
		_selected_identity = ""
		_showing_all_characters = false
		return
	_clear_candidates()
	_clear_leader_character()
	_snapshot.clear()
	_selected_character_id = ""
	_selected_seat_number = -1
	_selected_identity = ""
	_showing_all_characters = false
	_clear_custom_assignment_buttons()


## 渲染阶段标题、公开领袖武将与其他玩家完成数量。
## 当前界面只保留阶段标题；公开领袖武将由左侧正式牌面表达，确认进度文本保持隐藏。
func _render_header() -> void:
	# 当前选将阶段；决定本地是领袖选择、其他玩家同时选择还是等待全员完成。
	var phase: String = str(_snapshot.get("phase", ""))
	# 当前选将用途；AI调整使用相同牌面组件但不显示本人身份、座次或身份按钮。
	var selection_kind: String = str(_snapshot.get("selection_kind", "initial"))
	# 本地是否可以选择；已经确认的玩家只看到等待提示，不再显示候选内容。
	var can_select: bool = bool(_snapshot.get("can_select", false))
	if selection_kind == "wheel_duel":
		var identity_name: String = "先手（红）" if str(_snapshot.get("local_identity", "")) == "red" else "后手（蓝）"
		var wheel_action_text: String = ""
		if phase == WheelDuelSelectionService.PHASE_DRAFT:
			wheel_action_text = "请选择候选武将，本批还需选择%d名" % int(_snapshot.get("remaining_picks_in_batch", 0)) if can_select else "请等待对方选择候选武将"
		elif phase == WheelDuelSelectionService.PHASE_LINEUP:
			wheel_action_text = "请按顺序选择3名出场武将" if can_select else "阵容已确认，请等待对方"
		_title_label.clear()
		_title_label.push_paragraph(HORIZONTAL_ALIGNMENT_CENTER)
		_title_label.append_text("你的身份为：%s，%s" % [identity_name, wheel_action_text])
		_title_label.pop()
		_status_label.text = ""
		return
	if selection_kind == "ai_adjustment":
		_title_label.clear()
		_title_label.push_paragraph(HORIZONTAL_ALIGNMENT_CENTER)
		_title_label.append_text("请为%s选择武将" % str(_snapshot.get("target_display_name", "AI角色")))
		_title_label.pop()
		_status_label.text = ""
		return
	# 当前展示身份：自选时优先本地临时选择，使点身份按钮后标题立即同步；普通模式读本人快照身份。
	var displayed_identity: String = ""
	if bool(_snapshot.get("allow_custom_assignment", false)) and not _selected_identity.is_empty():
		displayed_identity = _selected_identity
	else:
		displayed_identity = str(_snapshot.get("local_identity", "leader" if phase == CharacterSelectionService.PHASE_LEADER else "hidden"))
	# 当前展示座次：自选临时座优先，其次预览/初始/本地座次快照字段。
	var displayed_seat_number: int = _get_displayed_seat_number()
	# 全部模式统一动作文案：可选时“请选择你的武将”，已确认等待时提示等待其他玩家。
	var action_text: String = "请选择武将" if can_select else "请等待其他玩家选将"
	_set_identity_title(displayed_identity, displayed_seat_number, action_text)
	if _leader_character_label.visible and bool(_snapshot.get("retains_selected_character", false)):
		SELECTION_ART.badge(_leader_character_label, _public_badge_identity())
	_status_label.text = ""


## 返回标题应展示的本地座次号；优先临时自选，其次快照预览/初始/本地座次，未知时返回 -1。
func _get_displayed_seat_number() -> int:
	if _selected_seat_number >= 1:
		return _selected_seat_number
	var preview_seat_number: int = int(_snapshot.get("preview_seat_number", -1))
	if preview_seat_number >= 1:
		return preview_seat_number
	var local_seat_number: int = int(_snapshot.get("local_seat_number", -1))
	if local_seat_number >= 1:
		return local_seat_number
	var initial_seat_number: int = int(_snapshot.get("initial_seat_number", -1))
	if initial_seat_number >= 1:
		return initial_seat_number
	return -1


## 使用阵营语义色写入统一标题“你的身份为：xx，你的座次为x号位，动作文案”。
## 身份只来自观察者自己的裁剪选将快照或本地自选临时值；座次来自 `_get_displayed_seat_number`。
func _set_identity_title(identity: String, seat_number: int, action_text: String) -> void:
	# 玩家可见身份名称；未知旧快照使用“未知”保持标题完整，不推断其他角色身份。
	var identity_name: String = SELECTION_ART.NAMES.get(identity, "未知")
	# 玩家可见座次文案；有效座次显示“N号位”，未知时显示“未知”避免标题缺段。
	var seat_text: String = "%d号位" % seat_number if seat_number >= 1 else "未知"
	# 当前身份语义色；身份片段着色，座次与动作文案使用默认主文字色。
	# 身份与座次作为一个完整的亮金短语，身份语义色仅用于左侧铭牌。
	_rendered_identity_color = BATTLE_STYLE.get_color("identity_" + identity, Typography.MUTED)
	_title_label.clear()
	_title_label.push_paragraph(HORIZONTAL_ALIGNMENT_CENTER)
	_title_label.append_text("你的身份为：")
	_title_label.push_color(_rendered_identity_color)
	_title_label.append_text("%s · %s" % [identity_name, seat_text])
	_title_label.pop()
	_title_label.append_text("，" + action_text)
	_title_label.pop()


## 返回选将标题的纯文本内容；测试与无障碍适配可读取该值，不解析富文本控制代码。
func get_title_plain_text() -> String:
	return _title_label.get_parsed_text() if _title_label != null else ""


## 返回当前标题身份片段的阵营色；只读接口不允许调用方修改主题或身份。
func get_title_identity_color() -> Color:
	return _rendered_identity_color


## 只读取公开首位身份。本人保留已选武将时才允许使用本地身份预览，避免将其他人的牌误标为自己的身份。
func _public_badge_identity() -> String:
	# 胜者为王全员内奸，首位仅负责先选，快照的首位绑定字段为空。
	if str(_snapshot.get("match_mode", "")) == "winner_takes_all":
		return "renegade"
	if bool(_snapshot.get("retains_selected_character", false)):
		if not _selected_identity.is_empty():
			return _selected_identity
		return str(_snapshot.get("preview_identity", _snapshot.get("local_identity", "hidden")))
	return str(_snapshot.get("leader_identity", _get_first_seat_identity_id()))


## 在选将框左侧渲染已经公开的领袖武将牌；领袖阶段尚未确认时保持该区域隐藏。
func _render_leader_character() -> void:
	_clear_leader_character()
	# 自选阶段继续显示首次身份分配产生的公开领袖武将，只有AI调整用途不显示该只读区域。
	if str(_snapshot.get("selection_kind", "initial")) in ["ai_adjustment", "wheel_duel"]:
		_update_leader_partition(false)
		return
	# 已公开领袖武将 ID；空字符串表示领袖尚未完成选择，不创建占位牌。
	var leader_character_id: String = str(_snapshot.get("leader_character_id", ""))
	if leader_character_id.is_empty():
		_update_leader_partition(false)
		return
	# 领袖武将定义；用于左侧正式牌面的体力、势力、名称与插画。
	var character_definition: Dictionary = GameDatabase.get_character(leader_character_id)
	# 领袖势力定义；只提供牌面主题，不参与身份或阵营判定。
	var faction_definition: Dictionary = GameDatabase.get_faction(str(character_definition.get("faction", "")))
	_leader_character_view = PLAYER_TARGET_VIEW_SCENE.instantiate() as PlayerTargetView
	_leader_character_area.add_child(_leader_character_view)
	_leader_character_view.information_requested.connect(information_requested.emit)
	_leader_character_view.information_dismissed.connect(information_dismissed.emit)
	# 领袖只读牌面快照；不显示手牌数与对局装备，只表达已公开的武将选择。
	var leader_snapshot: Dictionary = {
		"player_id":int(_snapshot.get("leader_player_id", -1)),
		"display_name":SELECTION_ART.NAMES.get(_public_badge_identity(), "未知"),
		"character_id":leader_character_id,
		"character_revealed":true,
		"identity":_public_badge_identity(),
		"hp":int(character_definition.get("max_hp", 4)),
		"max_hp":int(character_definition.get("max_hp", 4)),
		"alive":true,
		"chained":false,
		"hand_count":0,
		"equipment":{},
		"judgment_area":[],
		"wooden_ox_storage_count":0,
	}
	_leader_character_view.configure_snapshot(leader_snapshot, character_definition, false, faction_definition)
	_leader_character_view.set_operation_state(false)
	_leader_character_view.scale = Vector2.ONE * leader_character_scale
	_leader_character_view.position = (_leader_character_area.size - _leader_character_view.card_size * leader_character_scale) * 0.5
	_leader_character_area.visible = true
	_leader_character_label.visible = true
	SELECTION_ART.badge(_leader_character_label, _public_badge_identity())
	_leader_character_label.position = Vector2(28, 65)
	_leader_character_label.size = Vector2(148, 46)
	_leader_character_area.position = Vector2(28, 132)
	_update_leader_partition(true)


## 使用正式 Node2D 武将牌横向排列本地候选；候选数量由快照决定，可从默认5张继续扩展。
func _render_candidates() -> void:
	_clear_candidates()
	if str(_snapshot.get("selection_kind", "initial")) == "wheel_duel":
		_render_wheel_duel_candidates()
		return
	# 本地可见候选数组；未轮到本地或已经确认时为空，不创建占位按钮。
	# 自选与AI调整开启全部武将入口时，服务快照会显式提供额外全量合法集合，界面仍不自行扫描或伪造规则候选。
	# 当前玩家候选数组；具体选择必须来自服务生成的五张候选牌。
	# “五张”是历史默认值；实际快照通常包含1至20张普通随机候选，首任领袖阶段可额外包含领袖技固定候选。
	var candidate_ids: Array = _get_displayed_candidate_ids()
	if candidate_ids.is_empty():
		# 首任领袖已经保留公开武将时不再渲染第二组选将牌，但仍必须显示确认座次身份的固定按钮。
		# 该空候选交互只保留给内部AI兼容协议；真人快照会同时关闭can_select并隐藏整个面板。
		_confirm_button.visible = not _selected_character_id.is_empty() and bool(_snapshot.get("retains_selected_character", false)) and bool(_snapshot.get("can_select", false))
		return
	_confirm_button.visible = true
	_confirm_button.text = "请选择武将牌"
	# 本人剩余换将卡；按钮只在随机候选视图、次数大于0且候选未锁定时创建。
	var replacement_cards_remaining: int = int(_snapshot.get("replacement_cards_remaining", 0))
	# 不可换将候选；领袖技固定武将由权威服务放入该集合，界面不自行识别技能。
	var locked_candidate_ids: Array = _snapshot.get("locked_candidate_ids", []) as Array
	for candidate_index: int in range(candidate_ids.size()):
		# 当前候选武将 ID；点击与确认只使用该稳定 ID。
		var character_id: String = str(candidate_ids[candidate_index])
		# 当前武将定义；用于体力、势力、技能说明和正式牌面插画渲染。
		var character_definition: Dictionary = GameDatabase.get_character(character_id)
		# 当前势力定义；候选牌与局内角色牌共用同一圆徽配色来源。
		var faction_definition: Dictionary = GameDatabase.get_faction(str(character_definition.get("faction", "")))
		# 正式武将牌节点；根类型为 Node2D，透明输入区域负责点击。
		var character_view: PlayerTargetView = PLAYER_TARGET_VIEW_SCENE.instantiate() as PlayerTargetView
		_candidate_content.add_child(character_view)
		character_view.information_requested.connect(information_requested.emit)
		character_view.information_dismissed.connect(information_dismissed.emit)
		# 候选牌拖动；只把已经超过点击容差的手势交给候选滚动区，短按仍是正常选将。
		character_view.set_scroll_gesture_enabled(true)
		character_view.scroll_gesture_moved.connect(_on_candidate_scroll_gesture_moved)
		# 候选牌快照；只包含表现所需字段，不伪造玩家规则状态或加入对局玩家数组。
		var candidate_snapshot: Dictionary = {
			"player_id":candidate_index,
			"display_name":"候选武将",
			"character_id":character_id,
			"character_revealed":true,
			"identity":"hidden",
			"hp":int(character_definition.get("max_hp", 4)),
			"max_hp":int(character_definition.get("max_hp", 4)),
			"alive":true,
			"chained":false,
			"hand_count":0,
			"equipment":{},
			"judgment_area":[],
			"wooden_ox_storage_count":0,
		}
		character_view.configure_snapshot(candidate_snapshot, character_definition, false, faction_definition)
		character_view.pressed.connect(_select_candidate.bind(character_id))
		character_view.hover_changed.connect(_on_candidate_hover_changed.bind(character_id))
		_candidate_views[character_id] = character_view
		if not _showing_all_characters and replacement_cards_remaining > 0 and not locked_candidate_ids.has(character_id):
			# 单张候选换将按钮；默认隐藏，只有鼠标停留在对应牌面或按钮自身上方时显示。
			var replacement_button: Button = Button.new()
			replacement_button.custom_minimum_size = Vector2(REPLACEMENT_BUTTON_WIDTH, REPLACEMENT_BUTTON_HEIGHT)
			replacement_button.size = replacement_button.custom_minimum_size
			replacement_button.text = "换将 %d" % replacement_cards_remaining
			replacement_button.tooltip_text = ""
			replacement_button.visible = false
			replacement_button.z_index = 20
			replacement_button.mouse_filter = Control.MOUSE_FILTER_STOP
			BATTLE_STYLE.apply_interaction_button(replacement_button, BATTLE_STYLE.get_color("panel"), BATTLE_STYLE.get_color("accent"), false)
			replacement_button.pressed.connect(_request_candidate_replacement.bind(character_id))
			replacement_button.mouse_entered.connect(_show_replacement_button.bind(character_id))
			replacement_button.mouse_exited.connect(_queue_replacement_button_visibility_refresh.bind(character_id))
			_candidate_content.add_child(replacement_button)
			_replacement_buttons[character_id] = replacement_button
	# 当前是否使用全部武将多行布局；随机候选超出一行时同样使用原尺寸垂直滚动。
	var uses_all_character_layout: bool = _showing_all_characters
	# 普通布局左边界；存在公开领袖时保留左侧牌位，否则使用无领袖的扩展区域。
	var normal_candidate_left: float = _candidate_area_with_leader_left if not str(_snapshot.get("leader_character_id", "")).is_empty() else _candidate_area_without_leader_left
	if not uses_all_character_layout:
		# 当前是否需要为座次身份控件保留下方区域；关闭自选或非最终自选阶段时，候选应直接扩展到确认按钮上方。
		var reserves_custom_assignment_space: bool = bool(_snapshot.get("allow_custom_assignment", false))
		# 普通候选区域高度；自选保留场景中的控件区域，其他模式使用原确认按钮位置计算可用高度。
		var normal_candidate_height: float = _candidate_default_size.y if reserves_custom_assignment_space else maxf(_confirm_button.position.y - NON_CUSTOM_CANDIDATE_CONFIRM_GAP - _candidate_default_position.y, _candidate_default_size.y)
		_candidate_area.position = Vector2(normal_candidate_left, _candidate_default_position.y)
		_candidate_area.size = Vector2(maxf(_candidate_area_right - normal_candidate_left, 0.0), normal_candidate_height)
	# 第一张正式候选牌；其场景尺寸是全部候选布局的唯一牌宽来源，避免桌面脚本重复保存几何常量。
	var first_character_view: PlayerTargetView = _candidate_views[str(candidate_ids[0])] as PlayerTargetView
	# 单张武将牌宽度；直接读取正式3:4牌面，不创建选将专用尺寸或硬编码副本。
	var card_width: float = first_character_view.card_size.x
	# 单张武将牌高度；多行全部武将布局同时使用该正式尺寸计算缩放。
	var card_height: float = first_character_view.card_size.y
	# 当前列数；按原尺寸牌面和区域宽度自动铺满，任何模式都不会为容纳更多候选缩小武将牌。
	var usable_width: float = maxf(_candidate_area.size.x - 16.0, card_width)
	# 当前区域最多可容纳列数；预留16像素给纵向滚动条及其安全间距。
	var maximum_column_count: int = maxi(int(floor((usable_width + candidate_gap) / (card_width + candidate_gap))), 1)
	# 实际列数；候选不足一整行时按实际数量收紧并保持整行居中。
	var column_count: int = mini(maximum_column_count, candidate_ids.size())
	# 当前行数；超过一行时由候选区垂直滚动，确认按钮始终位于滚动区外。
	var row_count: int = ceili(float(candidate_ids.size()) / float(maxi(column_count, 1)))
	# 单行或单行宽度；每一行独立居中，最后一行不足列数时不会偏向左侧。
	var scaled_card_width: float = card_width
	# 原尺寸牌高；候选滚动只增加内容高度，不缩放牌面。
	var scaled_card_height: float = card_height
	# 单行槽位高度；换将按钮覆盖牌面底部，不为它预留额外高度，悬停显隐不会造成后续行位移。
	var row_slot_height: float = scaled_card_height
	# 悬停顶部安全留白；放大后的首行候选仍完整显示在滚动裁切区内，不会被标题所在上方UI遮住。
	var hover_vertical_padding: float = card_height * (candidate_hover_scale - 1.0) * 0.5 + 1.0
	# 全部候选占用宽度；用于在候选区域中水平居中，并支持后续调整候选数量。
	# 多行布局中该值表示完整行的最大宽度；普通单行布局继续等于全部候选的实际占用宽度。
	var total_width: float = scaled_card_width * float(column_count) + candidate_gap * float(maxi(column_count - 1, 0))
	# 首张候选横坐标；区域宽度不足时从0开始，避免产生负坐标裁切。
	# 最后一行数量不足时会在循环内重新计算该行起点，其余完整行复用此值。
	var start_x: float = maxf((_candidate_area.size.x - total_width) * 0.5, 0.0)
	for candidate_index: int in range(candidate_ids.size()):
		# 当前候选武将 ID；用于按快照顺序取回已经创建的正式武将牌视图。
		var character_id: String = str(candidate_ids[candidate_index])
		# 当前候选武将牌；只更新布局位置，不重复配置数据或信号。
		# 全部武将模式额外更新同一节点的基础缩放，仍不重复配置牌面数据或连接信号。
		var character_view: PlayerTargetView = _candidate_views[character_id] as PlayerTargetView
		# 当前行列索引；全部武将按多行排列，普通候选行索引始终为0。
		var row_index: int = candidate_index / maxi(column_count, 1)
		# 当前列索引；每行从0开始并按原尺寸牌宽与间距递增。
		var column_index: int = candidate_index % maxi(column_count, 1)
		# 当前行实际卡牌数量；最后一行可能少于最大列数，需要单独计算居中起点。
		var row_item_count: int = mini(column_count, candidate_ids.size() - row_index * column_count)
		# 当前行实际宽度；用于让不满列的末行独立居中。
		var row_width: float = scaled_card_width * float(row_item_count) + candidate_gap * float(maxi(row_item_count - 1, 0))
		# 当前行起点；完整行沿用统一start_x，最后一行按实际牌数单独居中。
		var row_start_x: float = start_x if row_item_count == column_count else maxf((_candidate_area.size.x - row_width) * 0.5, 0.0)
		# 当前行顶部；顶部悬停留白使第一行放大时不会被候选裁切区域切掉。
		var row_top: float = hover_vertical_padding + float(row_index) * (row_slot_height + candidate_gap)
		# 当前牌面基础位置；换将按钮覆盖在牌面底部，不参与悬停缩放中心。
		var base_position: Vector2 = Vector2(row_start_x + float(column_index) * (scaled_card_width + candidate_gap), row_top)
		character_view.scale = Vector2.ONE
		character_view.position = base_position
		_candidate_base_positions[character_id] = base_position
		_candidate_base_scales[character_id] = 1.0
		# 当前候选换将按钮；水平居中覆盖在牌面底部，锁定候选不创建按钮且不影响网格高度。
		var replacement_button: Button = _replacement_buttons.get(character_id) as Button
		if replacement_button != null:
			replacement_button.position = Vector2(base_position.x + (card_width - REPLACEMENT_BUTTON_WIDTH) * 0.5, base_position.y + card_height - REPLACEMENT_BUTTON_HEIGHT - REPLACEMENT_BUTTON_BOTTOM_INSET)
	# 滚动内容尺寸；上下同时保留悬停放大空间，至少等于可视区域时也不会把首尾牌裁切。
	var content_height: float = row_slot_height * float(row_count) + candidate_gap * float(maxi(row_count - 1, 0)) + hover_vertical_padding * 2.0
	_candidate_content.custom_minimum_size = Vector2(maxf(_candidate_area.size.x - 16.0, 0.0), maxf(content_height, _candidate_area.size.y))
	# 内容最小尺寸改变后主动请求ScrollContainer重新计算滚动范围；尺寸由容器自行分配，不能手动覆盖。
	var candidate_scroll: ScrollContainer = _candidate_area as ScrollContainer
	if candidate_scroll != null:
		candidate_scroll.queue_sort()
		call_deferred("_refresh_candidate_scroll_bar_range")


## 渲染1v1车轮战公共候选池或本人五将阵容；暗置槽只创建牌背，不从客户端推断真实武将ID。
func _render_wheel_duel_candidates() -> void:
	_confirm_button.visible = bool(_snapshot.get("can_select", false))
	var phase: String = str(_snapshot.get("phase", ""))
	var candidate_entries: Array[Dictionary] = []
	if phase == WheelDuelSelectionService.PHASE_DRAFT:
		for slot_variant: Variant in _snapshot.get("pool_slots", []) as Array:
			var slot: Dictionary = slot_variant as Dictionary
			candidate_entries.append({
				"token":"slot:%d" % int(slot.get("slot_id", -1)),
				"character_id":str(slot.get("character_id", "")),
				"face_down":not bool(slot.get("face_up", false)),
				"selection_owner":str(slot.get("selection_owner", "")),
			})
	else:
		for character_id_variant: Variant in _snapshot.get("local_drafted_characters", []) as Array:
			var drafted_character_id: String = str(character_id_variant)
			candidate_entries.append({"token":drafted_character_id, "character_id":drafted_character_id, "face_down":false})
	if candidate_entries.is_empty():
		return
	_candidate_area.position = _candidate_default_position
	_candidate_area.size = Vector2(_candidate_area_right - _candidate_area_without_leader_left, maxf(_confirm_button.position.y - NON_CUSTOM_CANDIDATE_CONFIRM_GAP - _candidate_default_position.y, _candidate_default_size.y))
	_candidate_area.position.x = _candidate_area_without_leader_left
	for entry_index: int in range(candidate_entries.size()):
		var entry: Dictionary = candidate_entries[entry_index]
		var token: String = str(entry.get("token", ""))
		var character_id: String = str(entry.get("character_id", ""))
		var is_face_down: bool = bool(entry.get("face_down", false))
		# 已选择槽位相对当前观察者的归属；空字符串表示该槽仍可选择。
		var selection_owner: String = str(entry.get("selection_owner", ""))
		var character_definition: Dictionary = GameDatabase.get_character(character_id) if not character_id.is_empty() else {}
		var faction_definition: Dictionary = GameDatabase.get_faction(str(character_definition.get("faction", ""))) if not character_definition.is_empty() else {}
		var character_view: PlayerTargetView = PLAYER_TARGET_VIEW_SCENE.instantiate() as PlayerTargetView
		_candidate_content.add_child(character_view)
		character_view.set_scroll_gesture_enabled(true)
		character_view.scroll_gesture_moved.connect(_on_candidate_scroll_gesture_moved)
		if not is_face_down:
			character_view.information_requested.connect(information_requested.emit)
			character_view.information_dismissed.connect(information_dismissed.emit)
		var candidate_snapshot: Dictionary = {
			"player_id":entry_index,
			"display_name":"暗置候选" if is_face_down else "候选武将",
			"character_id":character_id,
			"character_revealed":not is_face_down,
			"identity":"hidden",
			"hp":int(character_definition.get("max_hp", 4)),
			"max_hp":int(character_definition.get("max_hp", 4)),
			"alive":true,
			"chained":false,
			"face_down":is_face_down,
			"hand_count":0,
			"equipment":{},
			"judgment_area":[],
			"wooden_ox_storage_count":0,
		}
		character_view.configure_snapshot(candidate_snapshot, character_definition, false, faction_definition)
		if selection_owner.is_empty() and bool(_snapshot.get("can_select", false)):
			character_view.pressed.connect(_select_candidate.bind(token))
		elif selection_owner.is_empty():
			# 车轮战抓将阶段未轮到本地时双方仍共享同一候选池：候选保留完整牌面但不接受点击。
			# 未禁用会把必然被规则层“当前尚未轮到该玩家抓将”拒绝的空操作暴露给玩家。
			character_view.set_interactable(false)
		else:
			character_view.set_interactable(false)
			# 我方使用深绿色、对方使用深红色；统一黑色描边由武将牌中央状态接口提供。
			var marker_text: String = "我方选择" if selection_owner == "self" else "对方选择"
			var marker_color: Color = Color("176b3a") if selection_owner == "self" else Color("8f1f28")
			character_view.set_center_status_marker(marker_text, marker_color)
		character_view.hover_changed.connect(_on_candidate_hover_changed.bind(token))
		_candidate_views[token] = character_view
	var first_view: PlayerTargetView = _candidate_views[str(candidate_entries[0].get("token", ""))] as PlayerTargetView
	var card_width: float = first_view.card_size.x
	var card_height: float = first_view.card_size.y
	var usable_width: float = maxf(_candidate_area.size.x - 16.0, card_width)
	var column_count: int = mini(maxi(int(floor((usable_width + candidate_gap) / (card_width + candidate_gap))), 1), candidate_entries.size())
	var row_count: int = ceili(float(candidate_entries.size()) / float(column_count))
	var hover_padding: float = card_height * (candidate_hover_scale - 1.0) * 0.5 + 1.0
	for entry_index: int in range(candidate_entries.size()):
		var token: String = str(candidate_entries[entry_index].get("token", ""))
		var row_index: int = entry_index / column_count
		var column_index: int = entry_index % column_count
		var row_item_count: int = mini(column_count, candidate_entries.size() - row_index * column_count)
		var row_width: float = card_width * row_item_count + candidate_gap * maxi(row_item_count - 1, 0)
		var base_position: Vector2 = Vector2(maxf((_candidate_area.size.x - row_width) * 0.5, 0.0) + column_index * (card_width + candidate_gap), hover_padding + row_index * (card_height + candidate_gap))
		var character_view: PlayerTargetView = _candidate_views[token] as PlayerTargetView
		character_view.position = base_position
		_candidate_base_positions[token] = base_position
		_candidate_base_scales[token] = 1.0
	_candidate_content.custom_minimum_size = Vector2(maxf(_candidate_area.size.x - 16.0, 0.0), maxf(row_count * card_height + maxi(row_count - 1, 0) * candidate_gap + hover_padding * 2.0, _candidate_area.size.y))
	_update_confirm_state()
	var candidate_scroll: ScrollContainer = _candidate_area as ScrollContainer
	if candidate_scroll != null:
		candidate_scroll.queue_sort()
		call_deferred("_refresh_candidate_scroll_bar_range")


## 返回当前需要展示的候选武将；“所有武将”开启时使用静态全量列表，否则使用本次随机候选。
func _get_displayed_candidate_ids() -> Array:
	if _showing_all_characters and bool(_snapshot.get("allow_all_characters", false)):
		return _get_sorted_all_character_ids()
	return (_snapshot.get("local_candidates", []) as Array).duplicate()


## 返回按图鉴势力顺序排列的全量武将稳定 ID；只改变“所有武将”页面的展示顺序，不影响权威快照内容。
## 说明：主菜单“所有卡牌”的“所有武将牌”与联机形象列表共用 CardGallerySort，本入口复用同一排序器，
## 保证三个界面的势力优先顺序（星穹列车、银河学者、贝洛伯格、仙舟联盟、匹诺康尼、翁法罗斯）长期一致。
## 注意：随机候选分支不调用本函数，普通选将仍完整保留服务下发的随机顺序与首任领袖固定前缀。
func _get_sorted_all_character_ids() -> Array:
	# 权威快照下发的全量武将稳定 ID；先复制再排序，避免修改快照数据本身。
	var character_ids: Array[String] = []
	for character_id_variant: Variant in _snapshot.get("all_character_ids", []) as Array:
		character_ids.append(str(character_id_variant))
	# 势力分组排序；未列出的扩展势力由共享排序器统一排在指定势力之后。
	character_ids.sort_custom(CardGallerySort.sort_character_ids)
	return character_ids


## 渲染“所有武将”入口以及自选座次、身份按钮；AI 调整选将只显示全部武将入口。
func _render_custom_assignment_controls() -> void:
	_clear_custom_assignment_buttons()
	# 是否允许展开全部武将；初次自选与启用联动设置后的 AI 调整都可显示。
	var allow_all_characters: bool = bool(_snapshot.get("allow_all_characters", false))
	_all_characters_button.visible = allow_all_characters and bool(_snapshot.get("can_select", false))
	_all_characters_button.text = "返回" if _showing_all_characters else "所有武将"
	# 是否允许选择座次与身份；AI 调整阶段明确关闭这两组控件。
	var allow_custom_assignment: bool = bool(_snapshot.get("allow_custom_assignment", false)) and bool(_snapshot.get("can_select", false)) and not _showing_all_characters
	if allow_custom_assignment:
		_restore_control_rect(_confirm_button, Rect2(796, 528, 218, 46))
	elif not _showing_all_characters and _default_layout_rects.has("confirm_button"):
		_restore_control_rect(_confirm_button, _default_layout_rects["confirm_button"])
	_seat_buttons.visible = allow_custom_assignment
	_identity_buttons.visible = allow_custom_assignment
	_seat_selection_label.text = "座次"
	_identity_selection_label.text = "身份"
	_seat_selection_label.visible = allow_custom_assignment
	_identity_selection_label.visible = allow_custom_assignment
	if not allow_custom_assignment:
		refresh_ui_style()
		return
	# 当前仍可提交的座次；已被其他玩家确认的按钮仍显示，但处于禁用状态。
	var available_seats: Array = _snapshot.get("seat_options", []) as Array
	# 本局总座次数；按钮数量必须等于场上总玩家数。
	var player_count: int = int(_snapshot.get("player_count", available_seats.size()))
	for seat_number: int in range(1, player_count + 1):
		# 当前座次按钮；使用元数据保存数字，不从中文文本反向解析。
		var seat_button: Button = Button.new()
		seat_button.custom_minimum_size = Vector2(63.0, 34.0)
		seat_button.text = "%d号位" % seat_number
		# 座次是持续的单选状态，不依赖鼠标是否仍按住或停留在按钮上。
		seat_button.toggle_mode = true
		seat_button.disabled = not available_seats.has(seat_number)
		seat_button.set_meta("seat_number", seat_number)
		seat_button.pressed.connect(_select_seat.bind(seat_number))
		_seat_buttons.add_child(seat_button)
		_seat_button_views[seat_number] = seat_button
	# 当前仍有名额的身份；仅渲染本模式可选身份（身份局不含地主/农民/蓝红，斗地不含身份局与2v2，2v2仅蓝红）。
	var available_identities: Array = _snapshot.get("identity_options", []) as Array
	# 本局模式；快照缺省时根据可选身份推断，避免错显跨模式按钮。
	var selection_mode: String = str(_snapshot.get("match_mode", ""))
	if selection_mode.is_empty():
		if available_identities.has("landlord") or available_identities.has("peasant"):
			selection_mode = "doudizhu"
		elif available_identities.has("blue") or available_identities.has("red"):
			selection_mode = "team2v2"
		else:
			selection_mode = "identity"
	for identity_option: Dictionary in IDENTITY_OPTIONS:
		# 当前身份稳定 ID 与显示名；按钮颜色由主题身份语义色决定。
		var identity: String = str(identity_option.get("id", ""))
		var is_doudizhu_identity: bool = identity == "landlord" or identity == "peasant"
		var is_team2v2_identity: bool = identity == "blue" or identity == "red"
		# 胜者为王：全员固定内奸，身份选择行只保留内奸，避免出现与模式无关的主公/忠臣/反贼按钮。
		if selection_mode == "winner_takes_all" and identity != "renegade":
			continue
		if selection_mode == "doudizhu" and not is_doudizhu_identity:
			continue
		if selection_mode == "team2v2" and not is_team2v2_identity:
			continue
		if selection_mode == "identity" and (is_doudizhu_identity or is_team2v2_identity):
			continue
		if selection_mode not in ["identity", "doudizhu", "team2v2"] and (is_doudizhu_identity or is_team2v2_identity):
			continue
		var identity_button: Button = Button.new()
		identity_button.custom_minimum_size = Vector2(92.0, 34.0)
		identity_button.text = str(identity_option.get("label", identity))
		identity_button.disabled = not available_identities.has(identity)
		identity_button.pressed.connect(_select_identity.bind(identity))
		_identity_buttons.add_child(identity_button)
		_identity_button_views[identity] = identity_button
	refresh_ui_style()


## 切换随机候选与全部武将列表；临时座次和身份选择保持不变。
func _toggle_all_characters() -> void:
	if not bool(_snapshot.get("allow_all_characters", false)):
		return
	_showing_all_characters = not _showing_all_characters
	_apply_all_characters_layout(_showing_all_characters)
	_all_characters_button.text = "返回" if _showing_all_characters else "所有武将"
	# 当前武将若不在切换后的展示列表中，清除临时选择防止确认不可见牌面。
	var displayed_candidates: Array = _get_displayed_candidate_ids()
	if not displayed_candidates.has(_selected_character_id):
		_selected_character_id = ""
	_render_custom_assignment_controls()
	_render_candidates()
	_update_confirm_state()
	refresh_ui_style()


## 返回本局一号位绑定的首任身份 ID；优先读服务快照，缺省时按模式推断（斗地主地主，身份局领袖）。
func _get_first_seat_identity_id() -> String:
	# 快照可显式给出空字符串（2v2 不绑定首任身份），因此不能用 is_empty 判断“是否有字段”。
	if _snapshot.has("first_seat_identity"):
		return str(_snapshot.get("first_seat_identity", ""))
	var selection_mode: String = str(_snapshot.get("match_mode", ""))
	if selection_mode.is_empty():
		# 快照未带模式时，用身份选项或本地身份推断，避免跨模式错绑。
		var available_identities: Array = _snapshot.get("identity_options", []) as Array
		var local_identity: String = str(_snapshot.get("local_identity", ""))
		if available_identities.has("landlord") or available_identities.has("peasant") or local_identity == "landlord" or local_identity == "peasant":
			return "landlord"
		if available_identities.has("blue") or available_identities.has("red") or local_identity == "blue" or local_identity == "red":
			return ""
		return "leader"
	if selection_mode == "doudizhu":
		return "landlord"
	if selection_mode == "team2v2":
		return ""
	if selection_mode == "winner_takes_all":
		# 胜者为王没有主公，一号位只承担先选职责，不绑定首任身份。
		return ""
	return "leader"


## 返回首任身份是否唯一绑定一号位；五人双地主时为 false，三人地主与身份局领袖为 true。
func _is_unique_first_seat_identity() -> bool:
	if _snapshot.has("unique_first_seat_identity"):
		return bool(_snapshot.get("unique_first_seat_identity", true))
	# 无快照字段时：斗地五人双地主不唯一，其余默认唯一。
	var first_seat_identity: String = _get_first_seat_identity_id()
	if first_seat_identity != "landlord":
		return true
	var player_count: int = int(_snapshot.get("player_count", 0))
	return player_count != 5


## 返回本局固定地主座次列表；优先读快照，缺省时按人数推断（3人=[1]，5人=[1,3]）。
func _get_landlord_seat_numbers() -> Array[int]:
	var result: Array[int] = []
	var raw: Array = _snapshot.get("landlord_seat_numbers", []) as Array
	for seat_variant: Variant in raw:
		var seat_number: int = int(seat_variant)
		if seat_number >= 1 and not result.has(seat_number):
			result.append(seat_number)
	if not result.is_empty():
		return result
	# 快照缺省：仅在斗地相关界面按人数回填固定地主位。
	var selection_mode: String = str(_snapshot.get("match_mode", ""))
	var available_identities: Array = _snapshot.get("identity_options", []) as Array
	var is_doudizhu: bool = selection_mode == "doudizhu" or available_identities.has("landlord") or _get_first_seat_identity_id() == "landlord"
	if not is_doudizhu:
		return result
	var player_count: int = int(_snapshot.get("player_count", 0))
	if player_count <= 0:
		player_count = int((_snapshot.get("seat_options", []) as Array).size())
	if player_count >= 1:
		result.append(1)
	if player_count >= 5:
		result.append(3)
	return result


## 从可用座次按钮中随机挑选一个地主位；无可用时返回 -1。
func _get_random_enabled_landlord_seat() -> int:
	var landlord_seats: Array[int] = _get_landlord_seat_numbers()
	var enabled_seat_numbers: Array[int] = []
	for seat_number: int in landlord_seats:
		var seat_button: Button = _seat_button_views.get(seat_number) as Button
		if seat_button != null and not seat_button.disabled:
			enabled_seat_numbers.append(seat_number)
	if enabled_seat_numbers.is_empty():
		return -1
	return enabled_seat_numbers[randi_range(0, enabled_seat_numbers.size() - 1)]


## 从可用座次按钮中随机挑选一个农民位（非地主座）；无可用时返回 -1。
func _get_random_enabled_peasant_seat() -> int:
	var landlord_seats: Array[int] = _get_landlord_seat_numbers()
	var enabled_seat_numbers: Array[int] = []
	for seat_number_variant: Variant in _seat_button_views.keys():
		var seat_number: int = int(seat_number_variant)
		var seat_button: Button = _seat_button_views[seat_number] as Button
		if landlord_seats.has(seat_number):
			continue
		if seat_button != null and not seat_button.disabled:
			enabled_seat_numbers.append(seat_number)
	if enabled_seat_numbers.is_empty():
		return -1
	return enabled_seat_numbers[randi_range(0, enabled_seat_numbers.size() - 1)]


## 返回本局 2v2 某座次绑定的蓝/红身份；优先读服务快照 `team2v2_identity_by_seat`。
func _get_team2v2_identity_for_seat(seat_number: int) -> String:
	var mapping: Dictionary = _snapshot.get("team2v2_identity_by_seat", {}) as Dictionary
	if mapping.has(seat_number):
		return str(mapping.get(seat_number, ""))
	# 字典键可能是字符串形式的座次号。
	if mapping.has(str(seat_number)):
		return str(mapping.get(str(seat_number), ""))
	return ""


## 返回本局 2v2 某蓝/红身份绑定的座次号列表；优先读快照字段，缺省时从映射表反查。
func _get_team2v2_seats_for_identity(identity: String) -> Array[int]:
	var result: Array[int] = []
	if identity == "blue":
		var raw_blue: Array = _snapshot.get("team2v2_blue_seat_numbers", []) as Array
		for seat_variant: Variant in raw_blue:
			var seat_number: int = int(seat_variant)
			if seat_number >= 1 and not result.has(seat_number):
				result.append(seat_number)
	elif identity == "red":
		var raw_red: Array = _snapshot.get("team2v2_red_seat_numbers", []) as Array
		for seat_variant: Variant in raw_red:
			var seat_number: int = int(seat_variant)
			if seat_number >= 1 and not result.has(seat_number):
				result.append(seat_number)
	if not result.is_empty():
		return result
	# 快照缺列表时：从座次→颜色映射反查，保证 UI 仍可联动。
	var mapping: Dictionary = _snapshot.get("team2v2_identity_by_seat", {}) as Dictionary
	for seat_key: Variant in mapping.keys():
		if str(mapping.get(seat_key, "")) != identity:
			continue
		var seat_number: int = int(seat_key)
		if seat_number >= 1 and not result.has(seat_number):
			result.append(seat_number)
	result.sort()
	return result


## 从可用座次按钮中随机挑选一个与指定蓝/红身份绑定的座次；无可用时返回 -1。
func _get_random_enabled_team2v2_seat(identity: String) -> int:
	var team_seats: Array[int] = _get_team2v2_seats_for_identity(identity)
	var enabled_seat_numbers: Array[int] = []
	for seat_number: int in team_seats:
		var seat_button: Button = _seat_button_views.get(seat_number) as Button
		if seat_button != null and not seat_button.disabled:
			enabled_seat_numbers.append(seat_number)
	if enabled_seat_numbers.is_empty():
		return -1
	return enabled_seat_numbers[randi_range(0, enabled_seat_numbers.size() - 1)]


## 选择一个临时座次；斗地地主位联动地主/农民位联动农民，2v2 按开局成队表联动蓝/红，身份局一号位联动领袖。
func _select_seat(seat_number: int) -> void:
	_selected_seat_number = seat_number
	var first_seat_identity: String = _get_first_seat_identity_id()
	var landlord_seats: Array[int] = _get_landlord_seat_numbers()
	var selection_mode: String = str(_snapshot.get("match_mode", ""))
	if not landlord_seats.is_empty() and first_seat_identity == "landlord":
		# 斗地主：1/3 号位固定地主，其余固定农民。
		if landlord_seats.has(seat_number):
			_selected_identity = "landlord"
		else:
			_selected_identity = "peasant"
	elif selection_mode == "team2v2" or (first_seat_identity.is_empty() and not _get_team2v2_identity_for_seat(seat_number).is_empty()):
		# 2v2：座次决定本局绑定色（1/4 同色、2/3 同色），选座即同步身份。
		var bound_identity: String = _get_team2v2_identity_for_seat(seat_number)
		if not bound_identity.is_empty():
			_selected_identity = bound_identity
	elif first_seat_identity.is_empty():
		# 无首任身份绑定的其他模式：座次与身份各自独立。
		pass
	elif seat_number == 1:
		_selected_identity = first_seat_identity
	elif _selected_identity == first_seat_identity and _is_unique_first_seat_identity():
		# 离开一号位时自动补全一个可用非首任身份，避免玩家必须再点一次身份按钮才能确认选将。
		_selected_identity = _get_random_enabled_identity(first_seat_identity)
	_update_custom_button_states()
	_render_header()
	_update_confirm_state()
	_request_custom_assignment_preview()


## 选择一个临时身份；斗地地主/农民联动固定座，2v2 蓝/红落到本局同色绑定座，身份局唯一首任身份联动一号位。
func _select_identity(identity: String) -> void:
	_selected_identity = identity
	var first_seat_identity: String = _get_first_seat_identity_id()
	var landlord_seats: Array[int] = _get_landlord_seat_numbers()
	var selection_mode: String = str(_snapshot.get("match_mode", ""))
	if not landlord_seats.is_empty() and first_seat_identity == "landlord":
		if identity == "landlord":
			# 已在地主位则保持；否则随机可用地主位（1 或 3）。
			if not landlord_seats.has(_selected_seat_number):
				var landlord_seat: int = _get_random_enabled_landlord_seat()
				if landlord_seat >= 1:
					_selected_seat_number = landlord_seat
		elif identity == "peasant":
			# 已在农民位则保持；否则随机可用农民位。
			if landlord_seats.has(_selected_seat_number) or _selected_seat_number < 1:
				var peasant_seat: int = _get_random_enabled_peasant_seat()
				if peasant_seat >= 1:
					_selected_seat_number = peasant_seat
	elif selection_mode == "team2v2" or identity == "blue" or identity == "red":
		# 2v2：选蓝/红 → 若当前座不在同色绑定表则落到可用同色座（优先保持已在同色座的当前选择）。
		var team_seats: Array[int] = _get_team2v2_seats_for_identity(identity)
		if not team_seats.is_empty() and not team_seats.has(_selected_seat_number):
			var team_seat: int = _get_random_enabled_team2v2_seat(identity)
			if team_seat >= 1:
				_selected_seat_number = team_seat
	elif first_seat_identity.is_empty():
		pass
	elif identity == first_seat_identity and _is_unique_first_seat_identity():
		_selected_seat_number = 1
	elif _selected_seat_number == 1 and identity != first_seat_identity:
		# 离开首任身份时自动补全一个可用非一号位座次，避免玩家必须再点一次座次按钮才能确认选将。
		_selected_seat_number = _get_random_enabled_seat(1)
	_update_custom_button_states()
	_render_header()
	_update_confirm_state()
	_request_custom_assignment_preview()


## 从当前可用身份按钮中随机选择一个排除项以外的身份；没有候选时返回空字符串并让确认按钮保持禁用。
func _get_random_enabled_identity(excluded_identity: String) -> String:
	# 当前可用身份池；只读取未禁用的实际按钮，避免本地随机到已被其他玩家预览或确认的身份。
	var enabled_identities: Array[String] = []
	for identity_variant: Variant in _identity_button_views.keys():
		# 当前身份按钮；禁用或排除项都不能作为自动补全结果。
		var identity: String = str(identity_variant)
		var identity_button: Button = _identity_button_views[identity] as Button
		if identity != excluded_identity and identity_button != null and not identity_button.disabled:
			enabled_identities.append(identity)
	if enabled_identities.is_empty():
		return ""
	# 当前随机索引；只决定本地补全按钮，不写入对局随机历史或改变候选武将随机源。
	var selected_index: int = randi_range(0, enabled_identities.size() - 1)
	return enabled_identities[selected_index]


## 从当前可用座次按钮中随机选择一个排除项以外的座次；没有候选时返回-1并让确认按钮保持禁用。
func _get_random_enabled_seat(excluded_seat_number: int) -> int:
	# 当前可用座次池；只读取未禁用的实际按钮，避免本地随机到已被其他玩家预览或确认的座次。
	var enabled_seat_numbers: Array[int] = []
	for seat_number_variant: Variant in _seat_button_views.keys():
		# 当前座次按钮；禁用或排除项都不能作为自动补全结果。
		var seat_number: int = int(seat_number_variant)
		var seat_button: Button = _seat_button_views[seat_number] as Button
		if seat_number != excluded_seat_number and seat_button != null and not seat_button.disabled:
			enabled_seat_numbers.append(seat_number)
	if enabled_seat_numbers.is_empty():
		return -1
	# 当前随机索引；只决定本地补全按钮，不写入对局随机历史或改变候选武将随机源。
	var selected_index: int = randi_range(0, enabled_seat_numbers.size() - 1)
	return enabled_seat_numbers[selected_index]


## 接收候选牌转发的拖动位移；手指或鼠标向上拖动时增加滚动值，以显示后续武将牌。
func _on_candidate_scroll_gesture_moved(relative: Vector2) -> void:
	_scroll_candidate_area_by(-relative.y)


## 处理候选区空白位置的鼠标与触屏拖动；候选牌自身已消费的手势不会到达这里，因此不会重复滚动或误选武将。
func _on_candidate_area_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		# 当前鼠标按键；滚轮由组件级_input统一处理，空白拖动只跟踪左键按下与释放。
		var mouse_event: InputEventMouseButton = event as InputEventMouseButton
		if mouse_event.button_index != MOUSE_BUTTON_LEFT:
			return
		if mouse_event.pressed:
			_candidate_blank_drag_tracking = true
			_candidate_blank_drag_active = false
			_candidate_blank_drag_start_position = mouse_event.position
			_candidate_blank_drag_last_position = mouse_event.position
			return
		_candidate_blank_drag_tracking = false
		_candidate_blank_drag_active = false
		return
	if event is InputEventMouseMotion and _candidate_blank_drag_tracking:
		# 当前鼠标位移；达到容差后才开始滚动，避免点击候选区空白时出现短促跳动。
		var motion_event: InputEventMouseMotion = event as InputEventMouseMotion
		if motion_event.position.distance_to(_candidate_blank_drag_start_position) > candidate_blank_drag_tolerance:
			_candidate_blank_drag_active = true
		if _candidate_blank_drag_active:
			_scroll_candidate_area_by(-motion_event.relative.y)
			get_viewport().set_input_as_handled()
		_candidate_blank_drag_last_position = motion_event.position
		return
	if event is InputEventScreenTouch and not _uses_touch_mouse_emulation():
		# 当前原始触屏按下或释放；Android模拟鼠标开启时只处理上方鼠标路径，防止同一次触摸滚动两遍。
		var touch_event: InputEventScreenTouch = event as InputEventScreenTouch
		if touch_event.pressed:
			_candidate_blank_drag_tracking = true
			_candidate_blank_drag_active = false
			_candidate_blank_drag_start_position = touch_event.position
			_candidate_blank_drag_last_position = touch_event.position
		else:
			_candidate_blank_drag_tracking = false
			_candidate_blank_drag_active = false
		return
	if event is InputEventScreenDrag and _candidate_blank_drag_tracking and not _uses_touch_mouse_emulation():
		# 当前原始触屏位移；与鼠标拖动使用同一容差和像素滚动方向，方便安卓端滑过武将间空白处。
		var touch_drag_event: InputEventScreenDrag = event as InputEventScreenDrag
		if touch_drag_event.position.distance_to(_candidate_blank_drag_start_position) > candidate_blank_drag_tolerance:
			_candidate_blank_drag_active = true
		if _candidate_blank_drag_active:
			_scroll_candidate_area_by(-touch_drag_event.relative.y)
			get_viewport().set_input_as_handled()
		_candidate_blank_drag_last_position = touch_drag_event.position


## 返回项目是否已经把触摸统一转换为鼠标事件；开启时空白候选拖动只走鼠标路径，避免重复消费位移。
func _uses_touch_mouse_emulation() -> bool:
	return bool(ProjectSettings.get_setting("input_devices/pointing/emulate_mouse_from_touch", false))


## 在候选滚动区内按像素增量移动并限制到可拖动范围；确认按钮位于兄弟节点，不会随此操作离开视口。
func _scroll_candidate_area_by(vertical_delta: float) -> void:
	# 当前候选滚动容器；节点异常或内容未布局完成时保持无操作。
	var candidate_scroll: ScrollContainer = _candidate_area as ScrollContainer
	if candidate_scroll == null:
		return
	_refresh_candidate_scroll_bar_range()
	# 当前竖向滚动条；动态候选内容与右侧滑块共用同一上下限与位置。
	var vertical_scroll_bar: ScrollBar = candidate_scroll.get_v_scroll_bar()
	var maximum_scroll_vertical: int = maxi(roundi(vertical_scroll_bar.max_value - vertical_scroll_bar.page), 0)
	# 当前内容位移；动态Node2D候选以内容局部位置作为稳定滚动来源。
	var current_scroll_vertical: int = roundi(-_candidate_content.position.y) if _candidate_content != null else candidate_scroll.scroll_vertical
	var next_scroll_vertical: int = clampi(roundi(float(current_scroll_vertical) + vertical_delta), 0, maximum_scroll_vertical)
	vertical_scroll_bar.set_block_signals(true)
	vertical_scroll_bar.value = float(next_scroll_vertical)
	vertical_scroll_bar.set_block_signals(false)
	if _candidate_content != null:
		_candidate_content.position.y = -float(next_scroll_vertical)


## 按候选内容实际高度刷新右侧拖条范围；动态Node2D候选不会稳定触发ScrollContainer内部范围计算。
func _refresh_candidate_scroll_bar_range() -> void:
	var candidate_scroll: ScrollContainer = _candidate_area as ScrollContainer
	if candidate_scroll == null or _candidate_content == null:
		return
	var vertical_scroll_bar: ScrollBar = candidate_scroll.get_v_scroll_bar()
	var viewport_height: float = candidate_scroll.size.y
	var content_height: float = maxf(_candidate_content.size.y, viewport_height)
	var maximum_scroll_vertical: int = maxi(ceili(content_height - viewport_height), 0)
	var current_scroll_vertical: int = clampi(roundi(-_candidate_content.position.y), 0, maximum_scroll_vertical)
	vertical_scroll_bar.set_block_signals(true)
	vertical_scroll_bar.min_value = 0.0
	vertical_scroll_bar.max_value = content_height
	vertical_scroll_bar.page = viewport_height
	vertical_scroll_bar.value = float(current_scroll_vertical)
	vertical_scroll_bar.set_block_signals(false)


## 接收右侧拖条的手动位置；候选内容同步平移，保证拖条、滚轮与空白拖动始终显示同一列表位置。
func _on_candidate_scroll_bar_value_changed(next_scroll_vertical: float) -> void:
	if _candidate_content == null:
		return
	var candidate_scroll: ScrollContainer = _candidate_area as ScrollContainer
	var maximum_scroll_vertical: int = maxi(roundi(candidate_scroll.get_v_scroll_bar().max_value - candidate_scroll.get_v_scroll_bar().page), 0) if candidate_scroll != null else 0
	_candidate_content.position.y = -float(clampi(roundi(next_scroll_vertical), 0, maximum_scroll_vertical))


## 优先处理候选区域内的鼠标滚轮；候选牌输入区即使覆盖整张牌，也不会再吞掉列表滚动事件。
func _input(event: InputEvent) -> void:
	if not visible or event is not InputEventMouseButton:
		return
	# 当前鼠标滚轮事件；只处理上下滚轮，点击和其他按键继续交给原有候选牌输入组件。
	var mouse_event: InputEventMouseButton = event as InputEventMouseButton
	if mouse_event.button_index not in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] or not mouse_event.pressed:
		return
	# 当前候选滚动容器；滚轮位于其全局矩形外时不能影响隐藏或背景中的候选列表。
	var candidate_scroll: ScrollContainer = _candidate_area as ScrollContainer
	if candidate_scroll == null or not candidate_scroll.get_global_rect().has_point(mouse_event.position):
		return
	# 当前滚动方向；Godot向下滚轮使用正增量，向上滚轮使用负增量。
	var scroll_delta: float = candidate_wheel_scroll_step if mouse_event.button_index == MOUSE_BUTTON_WHEEL_DOWN else -candidate_wheel_scroll_step
	_scroll_candidate_area_by(scroll_delta)
	get_viewport().set_input_as_handled()


## 向牌桌请求当前有效座次身份组合的权威预览；未完成领袖联动的半成品不提前改写所有角色展示。
func _request_custom_assignment_preview() -> void:
	if not bool(_snapshot.get("allow_custom_assignment", false)) or _selected_seat_number < 1 or _selected_identity.is_empty():
		return
	custom_assignment_preview_requested.emit(_selected_seat_number, _selected_identity)


## 同步动态座次与身份按钮的选中主题；禁用状态保持服务快照提供的名额结果。
func _update_custom_button_states() -> void:
	for seat_number_variant: Variant in _seat_button_views.keys():
		# 当前座次按钮；选中项使用强调状态。
		var seat_number: int = int(seat_number_variant)
		var seat_button: Button = _seat_button_views[seat_number] as Button
		_apply_assignment_button_style(seat_button, BATTLE_STYLE.get_color("accent"), seat_number == _get_displayed_seat_number())
	for identity_variant: Variant in _identity_button_views.keys():
		# 当前身份按钮；使用对应身份语义色作为边框。
		var identity: String = str(identity_variant)
		var identity_button: Button = _identity_button_views[identity] as Button
		_apply_assignment_button_style(identity_button, BATTLE_STYLE.get_color("identity_%s" % identity, BATTLE_STYLE.get_color("accent")), identity == _selected_identity)


## 为座次与身份按钮应用明确选中反馈；选中项同时改变背景、边框和字体色，未选项保持普通操作色。
func _apply_assignment_button_style(button: Button, border_color: Color, selected: bool) -> void:
	# 选中背景色；从主题操作底色向语义边框色混合，保持文字可读且在两套主题中都有明显变化。
	var background_color: Color = BATTLE_STYLE.get_color("action_button").lerp(border_color, 0.34) if selected else BATTLE_STYLE.get_color("action_button")
	if button.has_meta("seat_number"):
		button.set_pressed_no_signal(selected)
		# 当前座次使用完整主题强调色，避免暗金主按钮样式覆盖选中反馈。
		if selected:
			background_color = BATTLE_STYLE.get_color("primary_button")
	BATTLE_STYLE.apply_interaction_button(button, background_color if selected else BATTLE_STYLE.get_color("action_button"), BATTLE_STYLE.get_color("accent"), selected)
	if selected:
		# 已选按钮的底色承载座次或身份语义；各态文字固定白色，悬停按下也不能回退到同色字体。
		# 金色座次实底使用工厂计算的对比字色，身份语义色继续沿用白字。
		var selected_font_color: Color = Typography.INK
		button.add_theme_color_override("font_color", selected_font_color)
		button.add_theme_color_override("font_hover_color", selected_font_color)
		button.add_theme_color_override("font_pressed_color", selected_font_color)
		button.add_theme_color_override("font_hover_pressed_color", selected_font_color)
		button.add_theme_color_override("font_focus_color", selected_font_color)
		button.add_theme_color_override("font_disabled_color", selected_font_color)
	else:
		button.add_theme_color_override("font_focus_color", BATTLE_STYLE.get_color("button_font"))
	SELECTION_ART.button(button, false, selected)


## 清理动态座次与身份按钮；每次私有快照变化后按最新可用名额重建。
func _clear_custom_assignment_buttons() -> void:
	_seat_button_views.clear()
	_identity_button_views.clear()
	if _seat_buttons != null:
		for child: Node in _seat_buttons.get_children():
			_seat_buttons.remove_child(child)
			child.queue_free()
	if _identity_buttons != null:
		for child: Node in _identity_buttons.get_children():
			_identity_buttons.remove_child(child)
			child.queue_free()


## 更新本地临时选择和候选牌边框；规则状态在确认按钮点击前保持不变。
func _select_candidate(character_id: String) -> void:
	if str(_snapshot.get("selection_kind", "initial")) == "wheel_duel" and str(_snapshot.get("phase", "")) == WheelDuelSelectionService.PHASE_LINEUP:
		if _selected_wheel_duel_lineup.has(character_id):
			_selected_wheel_duel_lineup.erase(character_id)
		elif _selected_wheel_duel_lineup.size() < WheelDuelSelectionService.LINEUP_CHARACTER_COUNT_PER_PLAYER:
			_selected_wheel_duel_lineup.append(character_id)
		for candidate_id_variant: Variant in _candidate_views.keys():
			var lineup_character_id: String = str(candidate_id_variant)
			var lineup_view: PlayerTargetView = _candidate_views[lineup_character_id] as PlayerTargetView
			lineup_view.set_target_state(false, _selected_wheel_duel_lineup.has(lineup_character_id))
		_update_confirm_state()
		return
	_selected_character_id = character_id
	for candidate_id_variant: Variant in _candidate_views.keys():
		# 当前候选 ID；与临时选择相同时显示金色选中边框。
		var candidate_id: String = str(candidate_id_variant)
		# 当前候选牌视图；映射只在本次候选重绘期间有效。
		var candidate_view: PlayerTargetView = _candidate_views[candidate_id] as PlayerTargetView
		candidate_view.set_target_state(false, candidate_id == _selected_character_id)
	_update_confirm_state()


## 根据当前武将、座次与身份临时值更新确认按钮；AI 调整模式只要求选择武将。
func _update_confirm_state() -> void:
	if str(_snapshot.get("selection_kind", "initial")) == "wheel_duel":
		if str(_snapshot.get("phase", "")) == WheelDuelSelectionService.PHASE_LINEUP:
			_confirm_button.disabled = _selected_wheel_duel_lineup.size() != WheelDuelSelectionService.LINEUP_CHARACTER_COUNT_PER_PLAYER
			var lineup_names: Array[String] = []
			for lineup_character_id: String in _selected_wheel_duel_lineup:
				lineup_names.append(GameDatabase.resolve_character_name(lineup_character_id))
			_confirm_button.text = "确认顺序：%s" % " → ".join(lineup_names) if not lineup_names.is_empty() else "请按顺序选择3名武将"
		else:
			_confirm_button.disabled = _selected_character_id.is_empty()
			_confirm_button.text = "确认选择" if not _selected_character_id.is_empty() else "请选择候选武将"
		return
	# 自选模式完整性；普通选将与 AI 调整不要求座次和身份字段。
	# 座次身份只在首任领袖公开选将后的最终自选阶段要求；首任领袖阶段不能因隐藏控件而无法确认武将。
	# 当前真人首任领袖公开阶段同样要求完整分配；权威allow_custom_assignment是唯一判断来源。
	var requires_assignment: bool = bool(_snapshot.get("allow_custom_assignment", false))
	var assignment_complete: bool = not requires_assignment or (_selected_seat_number >= 1 and not _selected_identity.is_empty())
	_confirm_button.disabled = _selected_character_id.is_empty() or not assignment_complete
	if _selected_character_id.is_empty():
		_confirm_button.text = "请选择武将牌"
	elif requires_assignment and not assignment_complete:
		_confirm_button.text = "请选择座次与身份"
	else:
		_confirm_button.text = "确认选择：%s" % GameDatabase.resolve_character_name(_selected_character_id)
	# 长武将名按可用宽度调整字号，保留星形端饰和完整操作词。
	var available := _confirm_button.size.x - 36.0
	# 从模板的18像素开始测量，最小12像素以保持可读性。
	var pixels := 18
	while pixels > 12 and Typography.SEMIBOLD.get_string_size(_confirm_button.text, HORIZONTAL_ALIGNMENT_LEFT, -1, pixels).x > available:
		pixels -= 1
	_confirm_button.add_theme_font_size_override("font_size", pixels)


## 发出稳定武将 ID 选择请求；权威服务仍会再次校验阶段、玩家和候选列表。
func _confirm_selection() -> void:
	var is_wheel_lineup: bool = str(_snapshot.get("selection_kind", "initial")) == "wheel_duel" and str(_snapshot.get("phase", "")) == WheelDuelSelectionService.PHASE_LINEUP
	if (not is_wheel_lineup and _selected_character_id.is_empty()) or not bool(_snapshot.get("can_select", false)) or _confirm_button.disabled:
		return
	_confirm_button.disabled = true
	# 完整选将数据；普通模式的座次为-1、身份为空，AI调整模式额外携带目标玩家 ID。
	var selection_data: Dictionary = {
		"selection_kind":str(_snapshot.get("selection_kind", "initial")),
		"character_id":_selected_character_id,
		"seat_number":_selected_seat_number,
		"identity":_selected_identity,
		"target_player_id":int(_snapshot.get("target_player_id", -1)),
	}
	if str(_snapshot.get("selection_kind", "initial")) == "wheel_duel":
		selection_data["slot_id"] = _selected_character_id.trim_prefix("slot:").to_int() if not is_wheel_lineup else -1
		selection_data["character_ids"] = _selected_wheel_duel_lineup.duplicate()
	selection_submitted.emit(selection_data)
	if str(_snapshot.get("selection_kind", "initial")) != "wheel_duel":
		character_selected.emit(_selected_character_id)


## 清理所有动态候选牌；每次阶段快照重建，避免保留旧输入连接或高亮状态。
func _clear_candidates() -> void:
	for hover_tween_variant: Variant in _candidate_hover_tweens.values():
		# 当前候选缩放补间；候选节点释放前先停止，避免结束回调继续访问旧节点。
		var hover_tween: Tween = hover_tween_variant as Tween
		if hover_tween != null and hover_tween.is_valid():
			hover_tween.kill()
	_candidate_hover_tweens.clear()
	_candidate_base_positions.clear()
	_candidate_base_scales.clear()
	_candidate_views.clear()
	_replacement_buttons.clear()
	for child: Node in _candidate_content.get_children():
		_candidate_content.remove_child(child)
		child.queue_free()
	_candidate_content.custom_minimum_size = Vector2.ZERO


## 清理左侧领袖武将牌；阶段切换和重新开局时不会保留旧局节点。
func _clear_leader_character() -> void:
	_leader_character_view = null
	_leader_character_area.visible = false
	_leader_character_label.visible = false
	_leader_divider.visible = false
	for child: Node in _leader_character_area.get_children():
		_leader_character_area.remove_child(child)
		child.queue_free()


## 根据领袖是否已公开调整候选区域与分隔线；没有领袖时候选直接从原领袖区域左边缘开始排列。
func _update_leader_partition(has_public_leader: bool) -> void:
	if _candidate_area == null or _leader_divider == null:
		return
	# 当前候选区域左边界；有领袖时保留只读牌与竖线，没有领袖时直接占用全部横向空间。
	var candidate_left: float = _candidate_area_with_leader_left if has_public_leader else _candidate_area_without_leader_left
	_candidate_area.position.x = candidate_left
	_candidate_area.size.x = maxf(_candidate_area_right - candidate_left, 0.0)
	_leader_divider.visible = has_public_leader


## 播放候选武将居中缩放；鼠标移走时使用相同时长平滑恢复基础位置与1倍尺寸。
func _on_candidate_hover_changed(hovered: bool, character_id: String) -> void:
	# 当前候选武将牌；快照重建后旧悬停信号可能迟到，无有效节点时直接忽略。
	var character_view: PlayerTargetView = _candidate_views.get(character_id) as PlayerTargetView
	if character_view == null or not is_instance_valid(character_view) or not _candidate_base_positions.has(character_id) or not _candidate_base_scales.has(character_id):
		return
	if hovered:
		_show_replacement_button(character_id)
	else:
		_queue_replacement_button_visibility_refresh(character_id)
	# 当前候选已有补间；新的进入或离开状态应从实时变换继续，不叠加第二个写入者。
	var previous_tween: Tween = _candidate_hover_tweens.get(character_id) as Tween
	if previous_tween != null and previous_tween.is_valid():
		previous_tween.kill()
	# 当前目标缩放；离开时固定恢复1倍，进入时使用检查器配置倍数。
	# 普通候选继续遵循上述1倍语义；多行全武将候选则以自动计算的基础比例替代1倍。
	# 当前基础缩放；普通候选为1，全部武将多行布局会按区域自动缩小。
	var base_scale_value: float = float(_candidate_base_scales.get(character_id, 1.0))
	# 当前目标缩放；离开时恢复基础比例，进入时相对基础比例应用悬停倍数。
	var target_scale_value: float = base_scale_value * (candidate_hover_scale if hovered else 1.0)
	# 当前基础位置；缩放时向左上补偿半个尺寸差，使武将牌围绕视觉中心放大。
	var base_position: Vector2 = _candidate_base_positions[character_id]
	# 当前目标位置；Node2D 默认以左上角为原点，因此需要显式中心补偿。
	var target_position: Vector2 = base_position - character_view.card_size * (target_scale_value - base_scale_value) * 0.5
	if hovered:
		# 滚动区的可视范围换算到候选内容坐标，排除右侧滚动条。
		var viewport_rect := Rect2(-_candidate_content.position, _candidate_area.size)
		var scroll_bar := (_candidate_area as ScrollContainer).get_v_scroll_bar()
		if scroll_bar.visible:
			viewport_rect.size.x -= scroll_bar.size.x
		# 已滚出一部分的牌不强行拉回视口，避免鼠标悬停时跨行跳动。
		if viewport_rect.encloses(Rect2(base_position, character_view.card_size * base_scale_value)):
			# 势力章向左上突出，牌体原点并非可见外沿。
			var badge := character_view.get_node("FactionBadge") as Control
			var safe_rect := viewport_rect.grow(-HOVER_EDGE_GAP)
			target_position = target_position.clamp(safe_rect.position - badge.position * target_scale_value, safe_rect.end - character_view.card_size * target_scale_value)
	character_view.z_index = 10 if hovered else 0
	if candidate_hover_transition_seconds <= 0.0:
		character_view.scale = Vector2.ONE * target_scale_value
		character_view.position = target_position
		return
	# 当前悬停补间；位置与缩放并行使用二次缓出，进入和恢复都保持一致节奏。
	var hover_tween: Tween = create_tween()
	hover_tween.set_parallel(true)
	hover_tween.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	hover_tween.tween_property(character_view, "scale", Vector2.ONE * target_scale_value, candidate_hover_transition_seconds)
	hover_tween.tween_property(character_view, "position", target_position, candidate_hover_transition_seconds)
	_candidate_hover_tweens[character_id] = hover_tween
	hover_tween.finished.connect(_on_candidate_hover_tween_finished.bind(character_id, hover_tween))


## 清理已经完成的候选悬停补间索引；只有映射仍指向同一补间时才删除。
func _on_candidate_hover_tween_finished(character_id: String, hover_tween: Tween) -> void:
	if _candidate_hover_tweens.get(character_id) == hover_tween:
		_candidate_hover_tweens.erase(character_id)


## 直接显示指定候选的换将按钮；锁定候选或次数用尽时映射中不存在按钮，因此保持无入口状态。
func _show_replacement_button(character_id: String) -> void:
	# 当前候选换将按钮；只有权威快照允许的普通候选才会创建。
	var replacement_button: Button = _replacement_buttons.get(character_id) as Button
	if replacement_button != null and is_instance_valid(replacement_button):
		replacement_button.visible = true


## 延迟检查鼠标是否仍位于牌面或按钮；从牌面移动到上方按钮时不会在两者交界处闪退。
func _queue_replacement_button_visibility_refresh(character_id: String) -> void:
	call_deferred("_refresh_replacement_button_visibility", character_id)


## 根据实时鼠标位置刷新单个换将按钮；离开牌面和按钮后隐藏，进入任一范围时保持显示。
func _refresh_replacement_button_visibility(character_id: String) -> void:
	# 当前换将按钮；候选快照重建后旧延迟调用会安全忽略无效实例。
	var replacement_button: Button = _replacement_buttons.get(character_id) as Button
	# 当前候选武将牌；用于按正式牌面矩形判断鼠标是否仍停留。
	var character_view: PlayerTargetView = _candidate_views.get(character_id) as PlayerTargetView
	if replacement_button == null or character_view == null or not is_instance_valid(replacement_button) or not is_instance_valid(character_view):
		return
	# 当前鼠标画布坐标；按钮和Node2D牌面分别使用自身全局变换判断命中。
	var mouse_position: Vector2 = get_global_mouse_position()
	# 鼠标是否位于换将按钮；从牌面进入按钮时保持入口可见。
	var over_button: bool = replacement_button.get_global_rect().has_point(mouse_position)
	# 牌面局部鼠标坐标；正式武将牌原点位于左上角，card_size提供稳定3:4命中矩形。
	var character_local_mouse_position: Vector2 = character_view.get_global_transform().affine_inverse() * mouse_position
	# 鼠标是否位于候选牌面；离开牌面和按钮后才隐藏入口。
	var over_character: bool = Rect2(Vector2.ZERO, character_view.card_size).has_point(character_local_mouse_position)
	replacement_button.visible = over_button or over_character


## 提交单张候选换将请求并暂时禁用全部换将按钮；下一份权威快照会重建剩余张数与候选。
func _request_candidate_replacement(character_id: String) -> void:
	for replacement_button_variant: Variant in _replacement_buttons.values():
		# 当前换将按钮；统一禁用可防止网络往返期间连续点击重复消耗。
		var replacement_button: Button = replacement_button_variant as Button
		if replacement_button != null:
			replacement_button.disabled = true
	candidate_replacement_requested.emit(character_id)


## 缓存普通选将模式使用的稳定节点矩形；全武将模式退出后依此恢复原布局。
func _capture_default_layout() -> void:
	if _selection_frame == null:
		return
	_default_layout_rects = {
		"frame_offsets":Rect2(Vector2(_selection_frame.offset_left, _selection_frame.offset_top), Vector2(_selection_frame.offset_right, _selection_frame.offset_bottom)),
		"title":Rect2(_title_label.position, _title_label.size),
		"all_characters_button":Rect2(_all_characters_button.position, _all_characters_button.size),
		"candidate_area":Rect2(_candidate_area.position, _candidate_area.size),
		"confirm_button":Rect2(_confirm_button.position, _confirm_button.size),
	}


## 在全部武将模式中扩展主框和滚动候选区；确认按钮固定在主框底部且始终位于滚动区外。
func _apply_all_characters_layout(enabled: bool) -> void:
	if _selection_frame == null or _default_layout_rects.is_empty():
		return
	if not enabled:
		# 普通主框锚点；场景使用中心锚定的1040×600布局，退出全武将时恢复原偏移。
		var frame_offsets: Rect2 = _default_layout_rects.get("frame_offsets", Rect2(-520.0, -300.0, 1040.0, 600.0)) as Rect2
		_selection_frame.anchor_left = 0.5
		_selection_frame.anchor_top = 0.5
		_selection_frame.anchor_right = 0.5
		_selection_frame.anchor_bottom = 0.5
		_selection_frame.offset_left = frame_offsets.position.x
		_selection_frame.offset_top = frame_offsets.position.y
		_selection_frame.offset_right = frame_offsets.size.x
		_selection_frame.offset_bottom = frame_offsets.size.y
		_restore_control_rect(_title_label, _default_layout_rects.get("title", Rect2()) as Rect2)
		_restore_control_rect(_all_characters_button, _default_layout_rects.get("all_characters_button", Rect2()) as Rect2)
		_restore_control_rect(_candidate_area, _default_layout_rects.get("candidate_area", Rect2()) as Rect2)
		_restore_control_rect(_confirm_button, _default_layout_rects.get("confirm_button", Rect2()) as Rect2)
		_render_leader_character()
		return
	# 全武将模式只展示当前全量列表；首任领袖牌与分隔线必须同时隐藏，不能残留在扩展面板背景。
	_leader_character_area.visible = false
	_leader_character_label.visible = false
	_leader_divider.visible = false
	_selection_frame.anchor_left = 0.0
	_selection_frame.anchor_top = 0.0
	_selection_frame.anchor_right = 1.0
	_selection_frame.anchor_bottom = 1.0
	_selection_frame.offset_left = ALL_CHARACTERS_FRAME_MARGIN
	_selection_frame.offset_top = ALL_CHARACTERS_FRAME_MARGIN
	_selection_frame.offset_right = -ALL_CHARACTERS_FRAME_MARGIN
	_selection_frame.offset_bottom = -ALL_CHARACTERS_FRAME_MARGIN
	# 全屏主框实际尺寸；锚点和偏移赋值后可直接用于内部稳定矩形计算。
	var frame_size: Vector2 = _selection_frame.size
	# 右上返回按钮；在常驻菜单按钮左侧预留固定空间，避免遮挡返回入口或拦截其点击。
	var all_characters_button_x: float = maxf(frame_size.x - ALL_CHARACTERS_MENU_BUTTON_CLEARANCE - 164.0, 24.0)
	_restore_control_rect(_title_label, Rect2(24.0, 18.0, maxf(all_characters_button_x - 36.0, 0.0), 36.0))
	_restore_control_rect(_all_characters_button, Rect2(all_characters_button_x, 16.0, 164.0, 38.0))
	_restore_control_rect(_confirm_button, Rect2(maxf((frame_size.x - 260.0) * 0.5, 24.0), maxf(frame_size.y - 66.0, 68.0), 260.0, 48.0))
	# 候选滚动区；上方避开标题，下方停在固定确认按钮之前。
	var candidate_bottom: float = _confirm_button.position.y - ALL_CHARACTERS_CONFIRM_GAP
	_restore_control_rect(_candidate_area, Rect2(24.0, 68.0, maxf(frame_size.x - 48.0, 0.0), maxf(candidate_bottom - 68.0, 0.0)))


## 把缓存或计算得到的局部矩形写回控件；位置与尺寸同时更新，不改变节点锚点或输入行为。
func _restore_control_rect(control: Control, rect: Rect2) -> void:
	if control == null:
		return
	control.position = rect.position
	control.size = rect.size


## 校验选将组件依赖的静态节点；缺失时只输出一条包含全部节点名的长期诊断信息。
func _validate_required_nodes() -> bool:
	# 缺失节点名称数组；完整收集后一次性输出，避免每个 visible/text 赋值分别产生空实例错误。
	var missing_node_names: Array[String] = []
	if _title_label == null:
		missing_node_names.append(str(TITLE_LABEL_PATH))
	if _status_label == null:
		missing_node_names.append(str(STATUS_LABEL_PATH))
	if _candidate_area == null:
		missing_node_names.append(str(CANDIDATE_AREA_PATH))
	if _candidate_content == null:
		missing_node_names.append(str(CANDIDATE_CONTENT_PATH))
	if _selection_frame == null:
		missing_node_names.append("SelectionFrame")
	if _leader_character_area == null:
		missing_node_names.append(str(LEADER_CHARACTER_AREA_PATH))
	if _leader_character_label == null:
		missing_node_names.append(str(LEADER_CHARACTER_LABEL_PATH))
	if _leader_divider == null:
		missing_node_names.append(str(LEADER_DIVIDER_PATH))
	if _confirm_button == null:
		missing_node_names.append(str(CONFIRM_BUTTON_PATH))
	if _all_characters_button == null:
		missing_node_names.append(str(ALL_CHARACTERS_BUTTON_PATH))
	if _seat_buttons == null:
		missing_node_names.append(str(SEAT_BUTTONS_PATH))
	if _identity_buttons == null:
		missing_node_names.append(str(IDENTITY_BUTTONS_PATH))
	if _seat_selection_label == null:
		missing_node_names.append("SelectionFrame/SeatSelectionLabel")
	if _identity_selection_label == null:
		missing_node_names.append("SelectionFrame/IdentitySelectionLabel")
	if missing_node_names.is_empty():
		return true
	push_error("选将界面缺少必需节点：%s" % "、".join(missing_node_names))
	return false
