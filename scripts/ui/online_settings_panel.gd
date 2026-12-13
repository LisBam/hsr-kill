class_name OnlineSettingsPanel
extends Control

## 联机资料与图鉴共用的静态框饰。
const SECTION := preload("res://scripts/ui/menu_section_art.gd")
## 单个选中标记随选中槽移动，缓存重建时一并释放。
var _current_frame: TextureRect
## 金框外扩量，避免覆盖武将名称和牌边。
const FRAME_PAD := 5.0

## 局外样式工厂；只改变菜单表现，正式牌面与战斗界面保持独立。
const MENU_STYLE: Script = preload("res://scripts/ui/menu_visual_style.gd")

## 局外过渡服务；由首页子节点提供，独立复用本面板时安全回退同步交互。
const MENU_MOTION: Script = preload("res://scripts/ui/menu_motion.gd")

## 联机资料设置组件。该组件只编辑跨大厅复用的玩家名称与武将形象，作为主菜单客户区内容页展示，布局与模式选择页同款左右分栏，不创建网络连接或修改对局状态。

## 玩家保存资料或取消返回时发出的关闭请求；主菜单据此切回模式选择内容页，不依赖组件内部节点路径。
signal close_requested()

## 正式武将牌场景；联机形象选择与选将、局内角色牌复用同一插画和主题渲染组件。
const PLAYER_TARGET_VIEW_SCENE: PackedScene = preload("res://scenes/components/player_target_view.tscn")

## 列表未准备完成时覆盖形象区域的共用组件；保留页面其他操作。
const GALLERY_LOADING_COVER_SCRIPT: Script = preload("res://scripts/ui/gallery_loading_cover.gd")

## 共享图鉴加载调度器；负责后台插画与每帧工作预算，不参与页面业务。
const GALLERY_VIEW_LOADER_SCRIPT: Script = preload("res://scripts/ui/gallery_view_loader.gd")

## 每行显示的武将牌数量；默认5张可在右侧详情区内保留舒适间距，运行时一般无需动态修改。
## 全宽陈列区默认7列；保持0.72倍正式武将牌，宽度变更应同步确认触摸区域与横向边距。
@export_range(1, 8, 1) var avatar_columns: int = 7

## 联机形象武将牌的显示比例；默认0.72可同时展示两行候选，运行时只影响资料面板布局。
@export_range(0.5, 1.0, 0.01) var avatar_card_scale: float = 0.72

## 同行武将牌之间的水平间距；默认18像素用于清晰区分相邻候选，运行时只影响资料面板布局。
@export_range(0.0, 48.0, 1.0) var avatar_horizontal_gap: float = 18.0

## 相邻武将牌行之间的垂直间距；默认16像素避免选中描边与下一行牌面相交，运行时只影响资料面板布局。
@export_range(0.0, 48.0, 1.0) var avatar_vertical_gap: float = 16.0

## 每帧最多创建的可见形象牌数量；默认2张减少卡顿，运行时可按设备性能调整。
## 补充：当前默认4张，优先准备当前屏，再填充上下缓冲区。
@export_range(1, 8, 1) var visible_views_per_frame: int = 4

## 每帧牌面装配时间预算（毫秒）；默认3限制CPU尖峰，单张装配不可抢占；运行时修改在下次布局刷新生效。
@export_range(0.5, 8.0, 0.5) var view_creation_budget_ms: float = 3.0

## 视口上下提前准备的屏幕高度倍数；默认2倍，运行时可按设备内存调整。
@export_range(0.0, 5.0, 0.5) var prefetch_viewport_count: float = 2.0

## 右侧详情区遮罩透明度；默认0.18与模式选择预览遮罩一致，运行时只影响视觉明暗。
@export_range(0.0, 1.0, 0.01) var detail_shade_opacity: float = 0.18

## 底部操作栏不透明度；默认0.88与模式选择操作栏一致，运行时不影响资料提交逻辑。
@export_range(0.0, 1.0, 0.01) var action_panel_opacity: float = 0.88

## 旧版全屏遮罩节点；联机设置现与模式选择对等切换客户区，保留该节点仅兼容既有场景资源且始终隐藏。
@onready var _backdrop: ColorRect = %OnlineSettingsBackdrop

## 联机设置外框；左侧分区列表与右侧资料详情共同位于此容器内，样式与 MainMenuFrame 对齐。
@onready var _panel: PanelContainer = %OnlineSettingsFrame

## 左侧分区列表；与模式选择页左侧模式列表同宽同款，当前仅承载“联机资料”一项。
@onready var _side_list: PanelContainer = %OnlineSettingsSideList

## 左侧列表标题；固定显示“联机设置”，对应模式选择页的“模式选择”标题。
@onready var _side_list_title: Label = %OnlineSettingsSideListTitle

## 左侧联机资料分区卡片；当前唯一分区入口，保持选中态表达资料编辑上下文。
@onready var _profile_section_button: Button = %OnlineProfileSectionButton

## 左侧分区主标题；显示“联机资料”，对应身份模式卡片中的模式名层级。
@onready var _profile_section_name: Label = %OnlineProfileSectionName

## 左侧分区副标题；显示“名称与形象”，对应身份模式卡片中的人数说明层级。
@onready var _profile_section_hint: Label = %OnlineProfileSectionHint

## 左侧分区选中指示线；读取主题强调色，与身份模式卡片左侧竖线视觉一致。
@onready var _profile_section_indicator: ColorRect = %OnlineProfileSectionIndicator

## 右侧资料详情区；承载名称编辑、武将形象列表与底部操作栏。
@onready var _detail_panel: PanelContainer = %OnlineSettingsDetailPanel

## 右侧详情底色；使用主题桌面色层次，替代模式选择预览中的大图背景。
@onready var _detail_surface: ColorRect = %OnlineSettingsDetailSurface

## 右侧详情遮罩；只改善前景文本可读性，透明度与模式选择预览遮罩一致。
@onready var _detail_shade: ColorRect = %OnlineSettingsDetailShade

## 当前形象说明；位于形象列表标题行右侧，显示所选武将本地化名称，不暴露稳定英文 ID。
@onready var _selected_avatar_label: Label = %OnlineSelectedAvatarLabel

## 底部操作栏；承载取消与保存按钮，位于纵向分栏最底部，高 z_index 避免武将牌 Node2D 绘制遮挡。
@onready var _action_panel: PanelContainer = %OnlineSettingsActionPanel

## 玩家名称输入框；最大长度与局域网协议统一为20个 Unicode 字符，保存前仍会经过全局标准化。
@onready var _player_name_input: LineEdit = %OnlinePlayerNameInput

## 武将形象选区滚动容器；武将数量超过当前可视区域时允许纵向浏览全部候选。
@onready var _avatar_scroll: ScrollContainer = %OnlineAvatarScroll

## 动态武将牌承载区；脚本按稳定排序写入正式 PlayerTargetView 节点，不保存规则对象引用。
@onready var _avatar_content: Control = %OnlineAvatarContent

## 保存并返回按钮；提交标准化名称与稳定武将 ID 后请求主菜单切回模式选择内容页。
@onready var _save_button: Button = %OnlineSettingsSaveButton

## 取消返回按钮；放弃本次未保存编辑并请求主菜单切回模式选择内容页。
@onready var _cancel_button: Button = %OnlineSettingsCancelButton

## 当前临时选择的稳定武将 ID；点击保存前不写入 GameSettings，取消时直接丢弃。
var _selected_character_id: String = ""

## 武将 ID 到正式牌面视图的映射；只用于同步选中描边与主题刷新，不参与网络或规则状态。
var _avatar_views: Dictionary = {}


## 已构建候选的内容与布局签名；默认-1表示尚未构建，可检测数据库重载和检查器参数变化。
var _avatar_cache_signature: int = -1

## 形象滚动区等待遮罩；当前屏准备完成后隐藏，名称和页面导航保持可用。
var _loading_cover: ColorRect

## 当前页面的通用加载组件；只在范围变化或牌面尚未准备完整时处理帧。
var _view_loader: GALLERY_VIEW_LOADER_SCRIPT

## 固定尺寸形象条目；保留完整候选目录，加载器只筛选视口与邻屏范围。
var _avatar_entries: Array[Dictionary] = []


## 按滚动位置逐帧创建附近的形象牌，离开视口后释放牌面并保留选择数据。
## 补充：已创建形象牌现在缓存至目录或布局失效，滚回时直接复用。
## 加载工作由GalleryViewLoader按事件唤醒；页面不再逐帧扫描全部目录。


## 初始化资料面板信号与主题监听；组件默认隐藏，只有主菜单顶部“联机设置”内容页被选中后才接收输入。
func _ready() -> void:
	visible = false
	_loading_cover = GALLERY_LOADING_COVER_SCRIPT.new() as ColorRect
	add_child(_loading_cover)
	_view_loader = GALLERY_VIEW_LOADER_SCRIPT.new()
	add_child(_view_loader)
	_view_loader.bind(_avatar_scroll, _loading_cover, _create_avatar_entry_view)
	_backdrop.visible = false
	_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_selected_avatar_label.reparent(_player_name_input.get_parent(), false)
	_player_name_input.max_length = GameSettings.MAX_ONLINE_PLAYER_NAME_LENGTH
	_player_name_input.select_all_on_focus = false
	_save_button.pressed.connect(_save_and_close)
	_cancel_button.pressed.connect(_cancel_and_close)
	_profile_section_button.pressed.connect(_keep_profile_section_selected)
	GameSettings.ui_style_changed.connect(_on_ui_style_changed)
	refresh_ui_style()


## 打开联机资料设置内容页；每次从全局设置重新载入名称与形象，保证取消后再次进入不会保留未提交内容。
func open_panel() -> void:
	visible = true
	MENU_MOTION.enter(self)
	move_to_front()
	_loading_cover.call("set_loading", true, _avatar_scroll)
	_player_name_input.text = GameSettings.online_player_name
	_player_name_input.caret_column = _player_name_input.text.length()
	_rebuild_avatar_options()
	_refresh_avatar_view_loading()
	_keep_profile_section_selected()
	# 操作栏与形象列表纵向分栏；仍抬升 z_index，避免 Node2D 武将牌绘制压过取消/保存按钮。
	_action_panel.z_index = 20
	call_deferred("_focus_primary_control")


## 将形象候选与检查器预算提交给共享调度器；以下范围策略由组件执行，页面只维护选择与目录。
func _refresh_avatar_view_loading() -> void:
	# 以下策略由独立加载组件执行；保留页面原有的范围、缓存与遮罩契约。
	# 本帧剩余创建额度；优先处理当前可视区域，再准备上下缓冲区。
	# 当前滚动视口边界；额外预取多个屏幕以减少快速滚动时等待。
	# 当前形象槽和已创建的牌面；已访问牌面持续缓存至目录失效。
	# 第一轮优先当前屏，第二轮处理上下缓冲范围。
	# 当前屏有未完成牌面时保持遮罩；已缓存牌面不会重复创建。
	_view_loader.visible_views_per_frame = visible_views_per_frame
	_view_loader.prefetch_viewport_count = prefetch_viewport_count
	_view_loader.creation_budget_ms = view_creation_budget_ms
	_view_loader.refresh(_avatar_entries)


## 按当前活动主题刷新左右分栏、摘要、输入框、按钮与动态武将牌；不改变任何临时编辑或已保存资料。
func refresh_ui_style() -> void:
	if not is_node_ready():
		return
	BattleUIStyle.apply_main_menu_scroll_bar_style(_avatar_scroll.get_v_scroll_bar())
	_backdrop.color = BattleUIStyle.get_color("shade")
	_panel.add_theme_stylebox_override("panel", _make_frame_panel())
	_side_list.add_theme_stylebox_override("panel", _make_flat_inner_panel(BattleUIStyle.get_color("panel"), BattleUIStyle.get_color("border")))
	_detail_panel.add_theme_stylebox_override("panel", _make_flat_inner_panel(BattleUIStyle.get_color("metal_panel"), BattleUIStyle.get_color("border")))
	_detail_surface.color = BattleUIStyle.get_color("table_surface")
	_detail_shade.color = Color(BattleUIStyle.get_color("panel"), detail_shade_opacity)
	_action_panel.add_theme_stylebox_override("panel", _make_flat_inner_panel(Color(BattleUIStyle.get_color("metal_panel"), action_panel_opacity), BattleUIStyle.get_color("accent"), 1, 0))
	_action_panel.z_index = 20
	_profile_section_indicator.color = BattleUIStyle.get_color("accent")
	_side_list_title.add_theme_color_override("font_color", BattleUIStyle.get_color("text_secondary"))
	_profile_section_name.add_theme_color_override("font_color", BattleUIStyle.get_color("text_primary"))
	_profile_section_hint.add_theme_color_override("font_color", BattleUIStyle.get_color("text_secondary"))
	_selected_avatar_label.add_theme_color_override("font_color", BattleUIStyle.get_color("text_primary"))
	(%OnlinePlayerNameLabel as Label).add_theme_color_override("font_color", BattleUIStyle.get_color("text_secondary"))
	(%OnlineAvatarLabel as Label).add_theme_color_override("font_color", BattleUIStyle.get_color("text_secondary"))
	MENU_STYLE.apply_interaction_button(_profile_section_button, BattleUIStyle.get_color("action_button"), BattleUIStyle.get_color("accent"), true)
	_apply_line_edit_style(_player_name_input)
	MENU_STYLE.apply_interaction_button(_save_button, BattleUIStyle.get_color("action_button"), BattleUIStyle.get_color("accent"), true)
	MENU_STYLE.apply_interaction_button(_cancel_button, BattleUIStyle.get_color("panel"), BattleUIStyle.get_color("border"), false)
	SECTION.section(_panel, _side_list, _detail_panel, _side_list_title, true)
	SECTION.tab(_profile_section_button, true)
	SECTION.field(_player_name_input, false)
	for label: Label in [%OnlineAvatarLabel, %OnlinePlayerNameLabel, _selected_avatar_label]:
		label.add_theme_color_override("font_color", SECTION.ART.GOLD)
		SECTION.ART.bold(label)
	# 联机底板在布局内部，向下补齐面板底边并保持按钮居中。
	var paper := SECTION.ART.texture(SECTION.ART.PAPER)
	paper.expand_margin_bottom = 4
	paper.expand_margin_top = 4
	paper.content_margin_right = 30
	_action_panel.add_theme_stylebox_override("panel", paper)
	SECTION.ART.actions(_save_button, _cancel_button, "SAVE & RETURN")
	for avatar_view_variant: Variant in _avatar_views.values():
		# 当前武将形象牌面；只刷新主题颜色，临时选择与布局保持不变。
		var avatar_view: PlayerTargetView = avatar_view_variant as PlayerTargetView
		if avatar_view != null and is_instance_valid(avatar_view):
			avatar_view.refresh_ui_style()


## 从数据库全部现有武将重建形象候选；显示顺序按中文名称稳定排序，新增武将无需修改本组件。
## 补充：当前先按需求指定的势力顺序分组，再在同一势力内按中文名称稳定排序。
func _rebuild_avatar_options() -> void:
	# 内容版本与布局参数组成缓存签名；数据库重载或检查器调整后重建候选。
	# 每次打开仍恢复已保存形象，取消未保存编辑不会被缓存保留。
	# 先检查版本，缓存命中时不重新枚举、深拷贝和排序全部武将。
	var next_cache_signature: int = hash([GameDatabase.content_revision, avatar_columns, avatar_card_scale, avatar_horizontal_gap, avatar_vertical_gap])
	if next_cache_signature == _avatar_cache_signature and not _avatar_entries.is_empty():
		# 每次打开恢复已保存的形象；目录字典仅查键，不创建任何规则对象。
		var saved_id: String = GameSettings.online_avatar_character_id
		_selected_character_id = saved_id if GameDatabase.characters.has(saved_id) else str(_avatar_entries[0]["id"])
		_save_button.disabled = false
		_update_avatar_selection()
		return
	# 当前已登记武将 ID；复制后按显示名排序，避免直接依赖数据库字典遍历顺序。
	# 共用稳定目录顺序；缓存未命中时才执行一次正式排序。
	var character_ids: Array[String] = CardGallerySort.get_sorted_character_ids()
	_clear_avatar_options()
	_avatar_cache_signature = next_cache_signature
	if character_ids.is_empty():
		_selected_character_id = ""
		_selected_avatar_label.text = "当前形象：暂无可用武将牌"
		_save_button.disabled = true
		_avatar_content.custom_minimum_size = Vector2(_avatar_scroll.size.x, 1.0)
		return
	# 已保存形象；配置缺失或对应武将被移除时回退到排序后的第一张武将牌。
	var saved_character_id: String = GameSettings.online_avatar_character_id
	_selected_character_id = saved_character_id if character_ids.has(saved_character_id) else character_ids[0]
	_save_button.disabled = false
	# 场景中配置的统一牌面尺寸；占位槽不创建完整牌面和插画。
	var prototype: PlayerTargetView = PLAYER_TARGET_VIEW_SCENE.instantiate() as PlayerTargetView
	# 第一张武将牌的缩放尺寸；全部候选复用同一正式场景规格，因此可作为统一布局基准。
	var scaled_card_size: Vector2 = prototype.card_size * avatar_card_scale
	prototype.free()
	for character_index: int in range(character_ids.size()):
		# 当前稳定武将 ID；点击与保存只提交该值，牌面文本使用数据库本地化名称。
		var character_id: String = character_ids[character_index]
		# 当前武将定义；用于牌面体力、势力、名称和插画展示。
		var character_definition: Dictionary = GameDatabase.get_character(character_id)
		# 当前势力定义；只提供正式牌面的圆徽名称与主题颜色。
		var faction_definition: Dictionary = GameDatabase.get_faction(str(character_definition.get("faction", "")))
		# 当前候选占位容器；Control 负责滚动内容尺寸，武将牌根节点仍保持可复用的 Node2D 类型。
		var avatar_slot: Control = Control.new()
		avatar_slot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		avatar_slot.size = scaled_card_size
		avatar_slot.position = _resolve_avatar_slot_position(character_index, scaled_card_size) + Vector2.DOWN * FRAME_PAD
		avatar_slot.set_meta("character_id", character_id)
		avatar_slot.set_meta("character_index", character_index)
		avatar_slot.set_meta("definition", character_definition)
		avatar_slot.set_meta("faction", faction_definition)
		_avatar_content.add_child(avatar_slot)
		_avatar_entries.append({"id":character_id, "slot":avatar_slot, "definition":character_definition, "view":null})
	# 实际行数；向上取整保证最后一行不完整时仍为全部候选保留滚动高度。
	var row_count: int = ceili(float(character_ids.size()) / float(avatar_columns))
	# 实际显示列数；武将不足一行时按真实数量收紧内容并保持整体居中。
	var visible_column_count: int = mini(character_ids.size(), avatar_columns)
	# 全部候选占用宽高；供 CenterContainer 居中滚动内容。
	_build_current_frame(scaled_card_size)
	_avatar_content.custom_minimum_size = Vector2(
		visible_column_count * scaled_card_size.x + maxi(visible_column_count - 1, 0) * avatar_horizontal_gap,
		row_count * scaled_card_size.y + maxi(row_count - 1, 0) * avatar_vertical_gap + FRAME_PAD * 2
	)
	_update_avatar_selection()


## 将页面专有的形象创建逻辑适配为通用条目回调；选择、手势与信号仍由页面持有。
func _create_avatar_entry_view(entry: Dictionary) -> void:
	_create_avatar_view(entry["slot"] as Control)
	entry["view"] = _avatar_views.get(str(entry["id"]))


## 为可见槽创建正式武将牌，选择状态来自面板数据而非节点生命周期。
func _create_avatar_view(avatar_slot: Control) -> void:
	# 当前武将资料；仅用于本地形象展示，不进入对局或网络状态。
	var character_id: String = str(avatar_slot.get_meta("character_id"))
	var character_definition: Dictionary = avatar_slot.get_meta("definition")
	var faction_definition: Dictionary = avatar_slot.get_meta("faction")
	# 联机形象预览快照；只包含牌面渲染字段，不进入 GameState、网络快照或选将流程。
	var avatar_snapshot: Dictionary = {
		"player_id": int(avatar_slot.get_meta("character_index")),
		"display_name": "联机形象",
		"character_id": character_id,
		"character_revealed": true,
		"identity": "hidden",
		"hp": int(character_definition.get("max_hp", 4)),
		"max_hp": int(character_definition.get("max_hp", 4)),
		"alive": true,
		"chained": false,
		"hand_count": 0,
		"equipment": {},
		"judgment_area": [],
		"wooden_ox_storage_count": 0,
	}
	# 当前正式武将牌；组件只渲染静态资料并发出点击，不创建玩家或对局状态。
	var avatar_view: PlayerTargetView = PLAYER_TARGET_VIEW_SCENE.instantiate() as PlayerTargetView
	avatar_view.scale = Vector2.ONE * avatar_card_scale
	avatar_view.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	avatar_view.configure_snapshot(avatar_snapshot, character_definition, false, faction_definition)
	# 先配置再入树，使_ready直接呈现最终快照，避免先创建默认牌面再全量重绘。
	avatar_slot.add_child(avatar_view)
	# 列表拖动手势；武将牌 Node2D 会拦截滚轮外的拖动，开启后才能在形象列表中纵向滚动。
	avatar_view.set_match_overlays_visible(false)
	avatar_view.set_scroll_gesture_enabled(true)
	avatar_view.scroll_gesture_moved.connect(_on_avatar_scroll_gesture_moved)
	avatar_view.pressed.connect(_select_avatar.bind(character_id))
	_avatar_views[character_id] = avatar_view
	avatar_view.set_target_state(false, character_id == _selected_character_id)


## 按网格索引计算武将牌槽位左上角；列数与间距均来自导出参数，便于在检查器中微调布局。
func _resolve_avatar_slot_position(character_index: int, scaled_card_size: Vector2) -> Vector2:
	# 当前行内列号；从左到右填充，满列后换行。
	var column_index: int = character_index % avatar_columns
	# 当前行号；从上到下递增。
	var row_index: int = int(character_index / float(avatar_columns))
	return Vector2(
		column_index * (scaled_card_size.x + avatar_horizontal_gap),
		row_index * (scaled_card_size.y + avatar_vertical_gap)
	)


## 武将 ID 排序比较；按中文显示名升序，名称相同再按稳定 ID，保证联机形象列表顺序可复现。
## 补充：势力分组顺序与“所有武将牌”图鉴共用 CardGallerySort，避免两个入口排列不一致。
func _sort_character_ids_by_name(left_character_id: String, right_character_id: String) -> bool:
	# 左侧武将显示名；用于玩家可见排序。
	var left_name: String = GameDatabase.resolve_character_name(left_character_id)
	# 右侧武将显示名；用于玩家可见排序。
	var right_name: String = GameDatabase.resolve_character_name(right_character_id)
	# 共享势力排序结果；优先处理所有非相等条目。
	var shared_result: bool = CardGallerySort.sort_character_ids(left_character_id, right_character_id)
	# 反向共享势力排序结果；与正向结果共同识别完全相等条目。
	var reverse_shared_result: bool = CardGallerySort.sort_character_ids(right_character_id, left_character_id)
	if shared_result or reverse_shared_result:
		return shared_result
	if left_name == right_name:
		return left_character_id < right_character_id
	return left_name < right_name


## 把武将牌拖动手势转给形象滚动容器；只调整纵向滚动偏移，不改变当前临时形象选择。
func _on_avatar_scroll_gesture_moved(relative: Vector2) -> void:
	_avatar_scroll.scroll_vertical = maxi(0, int(_avatar_scroll.scroll_vertical - relative.y))


## 选中指定稳定武将 ID 作为临时联机形象；在保存前不写入 GameSettings。
func _select_avatar(character_id: String) -> void:
	if character_id.is_empty() or not _avatar_views.has(character_id):
		return
	_selected_character_id = character_id
	_update_avatar_selection()


## 将当前临时形象同步到所有武将牌选中状态，并更新玩家可见的中文名称说明。
func _update_avatar_selection() -> void:
	for character_id_variant: Variant in _avatar_views.keys():
		# 当前稳定武将 ID；只用于比较选择，不显示给玩家。
		var character_id: String = str(character_id_variant)
		# 当前武将形象视图；选中的唯一牌面使用主题强调色描边。
		var avatar_view: PlayerTargetView = _avatar_views[character_id] as PlayerTargetView
		if avatar_view.is_target_selected != (character_id == _selected_character_id):
			avatar_view.set_target_state(false, character_id == _selected_character_id)
	for entry: Dictionary in _avatar_entries:
		if entry["id"] == _selected_character_id:
			_current_frame.position = (entry["slot"] as Control).position - Vector2.ONE * FRAME_PAD
			break
	_selected_avatar_label.text = "当前形象：%s" % GameDatabase.resolve_character_name(_selected_character_id)


## 保持左侧联机资料分区始终为选中态；当前仅一项分区，点击不得取消按下。
func _keep_profile_section_selected() -> void:
	_profile_section_button.set_pressed_no_signal(true)


## 保存标准化名称与稳定武将形象 ID；资料更新完成后由主菜单统一切回模式选择内容页。
func _save_and_close() -> void:
	GameSettings.set_online_player_name(_player_name_input.text)
	GameSettings.set_online_avatar_character_id(_selected_character_id)
	MobileKeyboardGuard.release_text_focus_and_hide(get_viewport())
	close_requested.emit()


## 放弃本次临时编辑并返回模式选择内容页；全局名称与形象配置保持打开面板前的值。
func _cancel_and_close() -> void:
	MobileKeyboardGuard.release_text_focus_and_hide(get_viewport())
	close_requested.emit()


## 清理全部动态武将形象牌；重新打开或数据库刷新时不会保留旧信号、牌面或选择描边。
func _clear_avatar_options() -> void:
	_view_loader.suspend()
	_avatar_entries.clear()
	_avatar_views.clear()
	for child: Node in _avatar_content.get_children():
		_avatar_content.remove_child(child)
		child.queue_free()


## 为玩家名称输入框应用当前主题的常态与焦点边框；文本编辑行为仍由 Godot LineEdit 管理。
func _apply_line_edit_style(line_edit: LineEdit) -> void:
	line_edit.add_theme_stylebox_override("normal", MENU_STYLE.make_decade_button(BattleUIStyle.get_color("panel"), BattleUIStyle.get_color("border"), false))
	line_edit.add_theme_stylebox_override("focus", MENU_STYLE.make_decade_button(BattleUIStyle.get_color("action_button"), BattleUIStyle.get_color("accent"), true))
	line_edit.add_theme_color_override("font_color", BattleUIStyle.get_color("text_primary"))
	line_edit.add_theme_color_override("caret_color", BattleUIStyle.get_color("accent"))
	line_edit.add_theme_color_override("selection_color", Color(BattleUIStyle.get_color("accent"), 0.42))


## 创建与主菜单外框一致的内嵌面板；保留主题阴影，保证联机设置页与模式选择页外框观感统一。
func _make_frame_panel() -> StyleBoxFlat:
	return MENU_STYLE.make_inset_panel(Color.TRANSPARENT, Color.TRANSPARENT, 0, 0)


## 创建没有重复阴影的内层面板；外框保留唯一强阴影，内部只用细边区分内容层级。
func _make_flat_inner_panel(background_color: Color, border_color: Color, border_width: int = 1, corner_radius: int = 5) -> StyleBoxFlat:
	# 内层面板样式；复用主题工厂的边距与圆角后移除阴影，避免多层金框产生视觉噪声。
	var style: StyleBoxFlat = MENU_STYLE.make_panel(background_color, border_color, border_width, corner_radius)
	style.shadow_size = 0
	style.shadow_offset = Vector2.ZERO
	return style


## 把初始焦点放到当前平台的安全控件；Android等待玩家主动点击名称框，避免打开面板时自动弹出输入法。
func _focus_primary_control() -> void:
	if not visible:
		return
	if OS.get_name() == "Android":
		MobileKeyboardGuard.focus_non_text(_save_button)
		return
	_player_name_input.grab_focus()


## 响应全局 UI 风格切换；只重绘当前面板与已有武将牌，不重置未保存编辑。
func _on_ui_style_changed(_style_id: String) -> void:
	refresh_ui_style()


## 联机设置打开时允许 Esc 执行与取消按钮相同的安全返回行为。
func _unhandled_input(event: InputEvent) -> void:
	if visible and event.is_action_pressed("ui_cancel"):
		_cancel_and_close()
		get_viewport().set_input_as_handled()

## 选中框属于滚动内容并穿透鼠标，延迟创建武将插画时也不会拦截手势。
func _build_current_frame(card_size: Vector2) -> void:
	_current_frame = SECTION.ART.ornament(_avatar_content, preload("res://assets/ui/menu/selected.svg"), Rect2(Vector2.ZERO, card_size + Vector2.ONE * FRAME_PAD * 2))
	_current_frame.z_index = 5
	SECTION.ART.caption(_current_frame, "CURRENT", Rect2(0, card_size.y - 29, _current_frame.size.x, 12), 9, SECTION.ART.GOLD).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	SECTION.ART.caption(_current_frame, "当前形象", Rect2(0, card_size.y - 17, _current_frame.size.x, 19), 13, SECTION.ART.GOLD).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
