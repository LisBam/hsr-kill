extends Node

## 局外表现集中回归：真实首页、四页导航、七模式、图鉴详情、模态重入、动态大厅及战斗隔离。

## 每次等待的最长常规过渡；0.36秒覆盖0.28秒入场及一帧调度，不使用游戏速度配置。
const SETTLE_SECONDS: float = 0.36
## 测试主场景；复用正式资源验证组件路径和调用关系。
const MAIN_SCENE: PackedScene = preload("res://scenes/main.tscn")
## 只由切页中断用例请求的纹理，路径字符串避免加载测试脚本时就命中引擎缓存。
const PENDING_ART_PATH: String = "res://tests/fixtures/menu_pending_art.tres"


## 等数据库与场景构建完成后开始，避免把资源异步加载误判为过渡问题。
func _ready() -> void:
	call_deferred("_run")


## 失败立即结束进程；用于命令行集中检查，不依赖断言后仍运行的图形调试器。
func _check(condition: bool, message: String) -> bool:
	if not condition:
		printerr("MENU_PRESENTATION_FAIL: " + message)
		get_tree().quit(1)
	return condition


## 等待真实Tween时间；动画与规则速度解耦，测试也不修改时间缩放。
func _settle(seconds: float = SETTLE_SECONDS) -> void:
	await get_tree().create_timer(seconds).timeout


## 仅显式传入--capture-menu时输出渲染截图；普通无头回归不读取GPU画面。
func _capture(file_name: String) -> void:
	if not OS.get_cmdline_user_args().has("--capture-menu") or DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://.godot/menu_review"))
	get_viewport().get_texture().get_image().save_png("res://.godot/menu_review/%s.png" % file_name)


## 覆盖完整局外生命周期，不创建网络会话或正式对局。
func _run() -> void:
	# 独立测试偏好文件；不写入玩家的正式本地配置。
	GameSettings.set("_settings_file_path", "res://.godot/menu_presentation_test.cfg")
	await GameDatabase.wait_until_ready()
	GameSettings.set_ui_style(UIStyleRegistry.STYLE_CLASSIC)
	GameSettings.set_next_match_mode(GameSettings.MATCH_MODE_IDENTITY)
	# 正式首页实例；只在本测试进程生存。
	var main: Control = MAIN_SCENE.instantiate() as Control
	add_child(main)
	await _settle()
	await _capture("01_home")
	# 首页及装配器；必须仅挂载于局外根节点。
	var menu: MainMenu = main.get_node("MainMenu") as MainMenu
	# 加载前的三个操作按钮矩形；加载提示的最小宽度不得推动按钮或改变点击范围。
	var action_button_rects: Dictionary = {}
	for button_name: String in ["MainMenuSettingsButton", "MainMenuLanButton", "StartGameButton"]:
		action_button_rects[button_name] = (menu.get_node("%" + button_name) as Control).get_global_rect()
	# 内容加载提示；真实布局必须为指定文案保留足够宽度，且不遮挡右侧设置按钮。
	menu.call("_show_status", MainMenu.DATABASE_LOADING_STATUS_TEXT, false)
	await get_tree().process_frame
	# 状态标签；用实际字体测量完整字符串，而不是只检查节点是否可见。
	var loading_status: Label = menu.get_node("%MainMenuStatusLabel") as Label
	# 设置按钮；状态标签扩宽后必须保持独立点击区域。
	var settings_button: Button = menu.get_node("%MainMenuSettingsButton") as Button
	if not _check(loading_status.text == "正在加载中..." and loading_status.size.x >= loading_status.get_theme_font("font").get_string_size(loading_status.text, HORIZONTAL_ALIGNMENT_LEFT, -1, loading_status.get_theme_font_size("font_size")).x and not loading_status.get_global_rect().intersects(settings_button.get_global_rect()), "加载提示被截断或遮挡按钮"):
		return
	await _capture("loading_status")
	for button_name: String in action_button_rects:
		if not _check((menu.get_node("%" + button_name) as Control).get_global_rect().is_equal_approx(action_button_rects[button_name]), "加载提示改变了操作按钮位置: " + button_name):
			return
	menu.call("_on_database_ready")
	if not _check(not loading_status.visible, "加载完成后应清除加载提示"):
		return
	if not _check(menu.get_node("%ModeCardsVBox") is HBoxContainer and menu.get_node("MainMenuFrame/MainMenuContent") is VBoxContainer and menu.has_node("MenuPresentation"), "主菜单必须保留横向模式卡和现有表现组件"):
		return
	# 表现装配器；使用属性接口测试检查器开关。
	var presentation: Node = menu.get_node("MenuPresentation")
	# 原始开始按钮；验证视觉按压不会改变实际布局矩形。
	var start: Button = menu.get_node("%StartGameButton") as Button
	# 点击前的命中矩形；视觉变换前后必须相同。
	var start_rect: Rect2 = start.get_global_rect()
	start.button_down.emit()
	# 同步推进反馈轨道，避免真实窗口首次激活的系统鼠标事件干扰合成按压信号。
	var press_tween: Tween = start.get_node("MenuButtonMotion").get("_tween") as Tween
	press_tween.custom_step(0.10)
	if not _check(start.get_global_rect().is_equal_approx(start_rect) and start.offset_transform_visual_only and start.offset_transform_scale.x < 1.0, "按压必须只改变视觉变换 before=%s after=%s scale=%s disabled=%s" % [start_rect, start.get_global_rect(), start.offset_transform_scale, start.disabled]):
		return
	start.button_up.emit()
	await _settle()
	if not _check(start.offset_transform_scale.is_equal_approx(Vector2.ONE), "松开必须回弹到原尺寸"):
		return
	# 战斗菜单中的按钮；局外装配器不得越界挂载组件。
	var battle_button: BaseButton = main.get_node("%MenuButton") as BaseButton
	if not _check(not battle_button.has_node("MenuButtonMotion"), "战斗按钮必须保持独立"):
		return
	# 四个导航入口；逐一覆盖静态页及运行时构建的回放页。
	var nav_names: Array[String] = ["MainMenuOnlineSettingsButton", "MainMenuAllCardsButton", "MainMenuMatchReplayButton", "TopIdentityModeButton"]
	# 与入口对应的业务页面；作为唯一可见页验证对象。
	var page_names: Array[String] = ["OnlineSettingsPanel", "AllCardsPanel", "MatchReplayPanel", "MainMenuFrame"]
	for index: int in range(nav_names.size()):
		(menu.get_node("%" + nav_names[index]) as Button).pressed.emit()
		await _settle()
		if index < 2:
			# 以首屏遮罩消失作为截图条件，避免慢速设备只截到准备提示。
			var cover := menu.get_node(page_names[index]).get("_loading_cover") as Control
			for frame: int in range(360):
				if not cover.visible:
					break
				await get_tree().process_frame
			if not _check(not cover.visible, "首屏加载超时 " + page_names[index]):
				return
		await _capture("page_%d" % index)
		# 当前业务页面；淡入完成后必须完全可见并恢复视觉位置。
		var page: Control = menu.get_node(page_names[index]) as Control
		if not _check(page.visible and is_equal_approx(page.modulate.a, 1.0) and page.offset_transform_position.is_zero_approx(), "页面切换未归位: " + page_names[index]):
			return
	# 原主题；测试只写入独立偏好文件，检查后恢复当前运行的展示。
	var original_style: String = GameSettings.ui_style_id
	# 主菜单客户区几何；切换配色后模式列表与底部操作区必须保持原位。
	var menu_content_rect: Rect2 = (menu.get_node("MainMenuFrame/MainMenuContent") as Control).get_global_rect()
	# 底部操作区域；主题只重绘颜色，不重新安排按钮。
	var menu_action_rect: Rect2 = (menu.get_node("%MainMenuActionPanel") as Control).get_global_rect()
	# 从不同主题开始触发真实选择变更，避免重复选择默认项时的幂等行为跳过保存。
	for old_id: String in ["night", "space_mono", "decade_wood", "premium_black_gold"]:
		GameSettings.set_ui_style(old_id)
		if not _check(GameSettings.ui_style_id == original_style and original_style == "classic", "历史主题未归一化 " + old_id):
			return
	if not _check(not menu.has_node("%MainMenuUiStyleOption") and not main.has_node("%UiStyleOption") and UIStyleRegistry.get_style_ids() == ["classic"], "风格入口仍存在"):
		return
	if not _check((menu.get_node("MainMenuFrame/MainMenuContent") as Control).get_global_rect().is_equal_approx(menu_content_rect) and (menu.get_node("%MainMenuActionPanel") as Control).get_global_rect().is_equal_approx(menu_action_rect), "旧配置改变了首页布局"):
		return
	if not _check(start.get_theme_stylebox("normal") is StyleBoxTexture and menu.get_node("MenuCarriage").texture != null and not menu.has_node("MenuAmbient"), "静态主菜单素材缺失"):
		return
	# 两处真实设置下拉；新增主题必须同时可选且保持原风格的稳定ID。
	# 局内菜单共用同一注册顺序；切换后选项必须同步。
		# 真实下拉索引；通过正式信号验证选择、活动主题与稳定标识保存链路。
		# 主按钮背景；三套主题必须读取当前强调语义，不能残留上一个主题颜色。
			# 派生主题的实际主菜单底色与正文；亮暗必须同时切换，不能只改背景。
			# 独立测试配置；验证新稳定ID可持久化，旧设置无需迁移。
	await _settle(0.10)
	# 七个模式快速切换；重点检查可打断Tween不留下摘要半透明状态。
	var mode_names: Array[String] = ["IdentityModeButton", "DouDizhuModeButton", "Team2v2ModeButton", "WheelDuelModeButton", "OpportunityBrawlModeButton", "ConquestModeButton", "WinnerTakesAllModeButton"]
	# 与模式卡顺序对应的摘要名称；切换时只显示当前名称，不显示附加说明。
	# 摘要同时保留一行简短介绍，规则提示仍隐藏。
	var mode_titles: Array[String] = ["身份模式", "斗地主", "2v2", "1v1车轮战", "机缘大乱斗", "过关斩将", "胜者为王"]
	if not _check((menu.get_node("%MainMenuModeListTitle") as Label).text == "模式选择", "模式列表标题必须简洁显示模式选择"):
		return
	for index: int in range(mode_names.size()):
		(menu.get_node("%" + mode_names[index]) as Button).pressed.emit()
		await get_tree().process_frame
		if not _check((menu.get_node("%MainMenuModeTitle") as Label).text == mode_titles[index] and (menu.get_node("%MainMenuModeDescription") as Label).visible and not (menu.get_node("%MainMenuModeDescription") as Label).text.is_empty() and not (menu.get_node("%MainMenuModeRuleHint") as Label).visible, "模式摘要必须显示名称和简介两行: " + mode_names[index]):
			return
	await _settle()
	# 当前摘要；模式状态仍由原业务写入GameSettings。
	var summary: Control = menu.get_node("%MainMenuModeSummaryPanel") as Control
	if not _check(GameSettings.next_match_mode == GameSettings.MATCH_MODE_WINNER_TAKES_ALL and is_equal_approx(summary.modulate.a, 1.0), "快速切模式必须保留最后一次选择"):
		return
	menu.call("_open_mode_details")
	await _settle()
	await _capture("02_mode_details")
	menu.call("_close_mode_details", false)
	await _settle()
	menu.call("_select_identity_mode")
	(menu.get_node("%MenuQuickSettings") as Button).pressed.emit()
	await _settle()
	await _capture("02_settings")
	# 设置模态；关闭过程中再次打开应取消旧回调并恢复输入。
	var settings: Control = menu.get_node("%MainMenuSettingsPanel") as Control
	menu.call("_close_settings")
	menu.call("_open_settings")
	await _settle()
	if not _check(settings.visible and settings.mouse_behavior_recursive != Control.MOUSE_BEHAVIOR_DISABLED, "重开设置必须取消迟到关闭"):
		return
	menu.call("_close_settings")
	menu.call("_close_settings")
	await _settle()
	if not _check(not settings.visible and not (menu.get_node("%MainMenuSettingsBackdrop") as Control).visible, "重复关闭必须只执行一次并清除遮罩"):
		return
	menu.call("_open_all_cards")
	await _settle()
	# 图鉴与首名合法武将；不手写武将ID，数据变化不影响界面测试。
	var gallery: AllCardsPanel = menu.get_node("AllCardsPanel") as AllCardsPanel
	# 势力菜单从实际武将生成，筛选与搜索共享同一次布局更新。
	var factions: OptionButton = gallery.get_node("%GalleryFaction")
	if not _check(factions.item_count > 1, "武将势力缺失"):
		return
	factions.select(1)
	factions.item_selected.emit(1)
	await get_tree().process_frame
	for entry: Dictionary in gallery.get("_entries"):
		if not _check(entry["slot"].visible == (entry["definition"].get("faction") == factions.get_item_metadata(1)), "筛选结果与武将势力不一致"):
			return
	factions.select(0)
	factions.item_selected.emit(0)
	(gallery.get_node("%GalleryHelp") as Button).pressed.emit()
	await _settle()
	if not _check((gallery.get_node("%AllCardsInfoTitle") as Label).text == "卡牌图鉴说明", "图鉴说明未打开"):
		return
	await _capture("03_guide")
	gallery.call("_close_information", false)
	gallery.call("_open_information", "characters", "baie")
	await _settle()
	if not _check(gallery.get_node("%AllCardsInfoTitle").horizontal_alignment == HORIZONTAL_ALIGNMENT_LEFT, "角色名应在星轨标题栏左侧"):
		return
	await _capture("03_card_details")
	# 白厄三项固有技能在标准窗口中应完整可见。
	if not _check(not gallery.get_node("%AllCardsInfoCharacterSkillScroll").get_v_scroll_bar().visible, "白厄详情底部被裁剪"):
		return
	# 交叉点击不同技能验证独立游标、循环以及实际音频资源路径。
	var preview := gallery.get("_sheet") as AudioStreamPlayer
	for sample: String in ["fuhuo_1", "lunhui_1", "fuhuo_2", "fuhuo_1", "lunhui_2", "xinji_1", "xinji_2"]:
		# 试听按钮由稳定技能 ID 命名。
		var voice := gallery.find_child("Voice_" + sample.get_slice("_", 0), true, false) as Button
		if not _check(voice != null and not voice.disabled, "技能台词入口不可用 " + sample):
			return
		voice.pressed.emit()
		if not _check(preview.playing and preview.stream.resource_path.ends_with(sample.replace("_", "_baie_") + ".wav"), "台词顺序不符 " + sample):
			return
	gallery.call("_close_information")
	await _settle()
	if not _check(not preview.playing and preview.stream == null and not (gallery.get_node("%AllCardsInfoBackdrop") as Control).visible, "图鉴详情关闭必须移除模态并停止试听"):
		return
	for category: String in ["game_cards", "opportunities", "characters"]:
		gallery.call("_select_category", category)
		await _settle(0.10)
	if not _check((gallery.get("_entries") as Array).size() > 0, "图鉴子页必须保留内容"):
		return
	# 在图鉴仍可见时提交未缓存插画，随后立即切页，避免硬件速度决定是否覆盖最后一张预取。
	ArtworkLoader.prepare_from_definition({"art_path": PENDING_ART_PATH})
	if not _check(ArtworkLoader.has_pending(), "切换页面前应有尚未领取的图鉴插画任务"):
		return
	menu.call("_open_match_replay")
	await _settle()
	# 回放共享模态；验证动态创建的输入和按钮也已接入表现服务。
	var replay: MatchReplayPanel = menu.get_node("MatchReplayPanel") as MatchReplayPanel
	replay.call("_open_path_modal", "import")
	await _settle()
	await _capture("04_replay_modal")
	if not _check(replay.find_child("ReplayPathModalConfirm", true, false).has_node("MenuButtonMotion"), "动态回放模态按钮遗漏动效"):
		return
	replay.call("_close_path_modal")
	await _settle()
	# 内存中的十人回放摘要覆盖长名单滚动，避免向用户目录写入测试文件。
	var roster: Array[Dictionary] = []
	for seat in range(10):
		roster.append({"display_name": "玩家 %02d" % (seat + 1)})
	# 覆盖顶置项、普通项和右侧档案的实际排版。
	var archive: Array[Dictionary] = [
		{"file_name": "列车上的对决.lisbam_replay", "pinned": true, "file_size": 536576, "header": {
			"match_mode": "identity", "saved_at_unix": 1767236400, "player_count": roster.size(),
			"players": roster, "game_over": true, "duration_msec": 720000, "step_count": 256,
			"snapshot_count": 80, "log_count": 98, "presentation_count": 78}},
		{"file_name": "车轮战.lisbam_replay"}
	]
	replay._render_archive(archive)
	(replay._list_container.get_child(0) as Button).pressed.emit()
	await _settle()
	if not _check(replay._detail_scroll.get_v_scroll_bar().visible and replay.get_global_rect().encloses(replay._play_button.get_global_rect()) and replay.get_global_rect().encloses(replay._delete_button.get_global_rect()), "回放长名单应独立滚动并保留完整操作行"):
		return
	await _capture("04_replay_detail")
	replay.refresh_replay_list()
	menu.call("_select_identity_mode")
	menu.call("_open_lan_panel")
	await _settle()
	await _capture("05_connection")
	# 连接面板；关闭只发出原有请求，不建立测试网络端口。
	var entry: LanLobbyPanel = menu.get_node("LanLobbyPanel") as LanLobbyPanel
	entry.call("_request_leave")
	await _settle()
	if not _check(not entry.visible, "连接入口退场必须回到首页"):
		return
	# 本地展示快照；只含UI需要的公开字段，无真实网络会话。
	var snapshot: Dictionary = {"role": "host", "local_peer_id": 1, "member_count": 1, "player_count": 4, "game_mode_id": "identity", "members": [{"peer_id": 1, "seat_index": 0, "display_name": "界面测试", "avatar_character_id": str(GameDatabase.characters.keys()[0]), "is_host": true}], "chat_history": []}
	# 大厅组件；变更聊天不能重建座位或丢失其交互状态。
	var lobby: OnlineLobbyPanel = menu.get_node("OnlineLobbyPanel") as OnlineLobbyPanel
	lobby.bind_lobby(snapshot, ["127.0.0.1"], 7000)
	menu.show_online_lobby()
	await _settle()
	if not _check(lobby.get_node("LobbyCarriage").texture == menu.get_node("MenuCarriage").texture and not lobby.has_node("MenuAmbient"), "大厅应复用静态车厢背景"):
		return
	await _capture("06_lobby")
	# 第一张座位节点标识；快照重复绑定后应保持实例不变。
	var seat_id: int = (lobby.get("_seat_views") as Array)[0].get_instance_id()
	snapshot["chat_history"] = [{"display_name": "界面测试", "message": "缓存验证"}]
	lobby.bind_lobby(snapshot, ["127.0.0.1"], 7000)
	if not _check((lobby.get("_seat_views") as Array)[0].get_instance_id() == seat_id, "聊天刷新不得重建座位"):
		return
	lobby.call("_open_settings")
	await _settle()
	await _capture("07_lobby_settings")
	lobby.call("_close_settings")
	await _settle()
	if not _check(not (lobby.get_node("%OnlineLobbySettingsPanel") as Control).visible, "大厅设置必须完整退出"):
		return
	lobby.call("_open_settings")
	lobby.confirm_match_started()
	if not _check(not lobby.visible and not (lobby.get_node("%OnlineLobbySettingsPanel") as Control).visible, "权威开局必须立即清理大厅及其模态"):
		return
	# 关闭动效时必须同步关闭，便于静态展示与业务测试复用。
	presentation.set("animations_enabled", false)
	menu.visible = false
	await get_tree().process_frame
	if not _check((presentation.get_node("Motion").get("_active") as Dictionary).is_empty(), "离开首页必须回收全部过渡"):
		return
	if not _check(not ArtworkLoader.has_pending(), "隐藏图鉴后仍有未领取的插画任务"):
		return
	if not _check(not get_tree().process_frame.is_connected(ArtworkLoader.poll_pending), "没有插画任务时应停止逐帧轮询"):
		return
	main.queue_free()
	await get_tree().process_frame
	if not _check(not is_instance_valid(main) and not ArtworkLoader.has_pending(), "卸载首页后仍有未回收的图鉴插画请求或场景节点"):
		return
	print("MENU_PRESENTATION_PASS: pages, modes, classic theme, input geometry, modal cancellation, gallery, replay, lobby reuse, battle isolation")
	get_tree().quit(0)
