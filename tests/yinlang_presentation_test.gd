extends Node

## 复用牌桌表现测试的八人快照，验证暂停状态下的原生点击、提交、重开及销毁。
const FIXTURE := preload("res://tests/battle_presentation_test.gd")
## 进入稳定帧后再测量布局，留出两次容器重排。
const SETTLE := 0.35
## 合成造牌列表中每一组分别覆盖不同长度和流式换行。
const CARDS := {"basic":["酒","杀","火杀","雷杀","闪","药"], "trick":["兵粮寸断","万物归虚","焚烧","借刀杀人","决斗","美梦沉眠","穷观阵","无懈可击","水淹七军","万箭齐发","丰饶馈赠","命运连结"], "equipment":["支离","高周波电锯","仁王盾","赤兔","爪黄飞电"]}
## 仅记录信号结果，不向实际对局发送操作。
var _results: Array[Array] = []
## 记录全部独立失败项，退出码用于持续回归。
var _errors := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	call_deferred("_run")


func _check(success: bool, label: String) -> void:
	if not success:
		_errors += 1
		printerr("YINLANG_PRESENTATION_FAIL " + label)


func _capture(label: String) -> void:
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png("res://.godot/yinlang_" + label + ".png")


## 从实际命中区中心派发鼠标事件，可检测遮罩错误与移动热区。
func _click(control: Control) -> void:
	# 移动和点击使用相同的逻辑坐标，避免依赖系统鼠标位置。
	var point := control.get_global_rect().get_center()
	# 移动到目标触发真实悬停。
	var motion := InputEventMouseMotion.new()
	motion.position = point
	get_viewport().push_input(motion, true)
	for down: bool in [true, false]:
		# 同一目标的按下与松开。
		var event := InputEventMouseButton.new()
		event.position = point
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		get_viewport().push_input(event, true)


## 用真实时钟测量稳态渲染，截图读回、构建布局与首次材质编译均在测量之外。
func _sample_render(label: String, duration_ms: int) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await get_tree().create_timer(SETTLE).timeout
	# 单调起始时间，用来计算真实经过的毫秒数。
	var start := Time.get_ticks_msec()
	# 只统计主循环帧，不使用物理帧。
	var frames := 0
	while Time.get_ticks_msec() - start < duration_ms:
		await get_tree().process_frame
		frames += 1
	print("YINLANG_RENDER ", label, " ", get_window().size, " fps=", snappedf(frames * 1000.0 / (Time.get_ticks_msec() - start), 0.1))


func _run() -> void:
	await GameDatabase.wait_until_ready()
	# 独立主场景，避免直接读取或写入任何存档。
	var main := FIXTURE.MAIN_SCENE.instantiate() as Control
	# 使用静态快照，禁止随机对局。
	var controller := main.get_node("MatchController") as MatchController
	controller.default_player_count = 1
	controller.local_human_player_id = 0
	add_child(main)
	await get_tree().create_timer(SETTLE).timeout
	main.get_node("MainMenu").hide()
	# 只借用快照构造，不执行另一个测试。
	var fixture := FIXTURE.new()
	controller.state_changed.emit(fixture._make_snapshot())
	fixture.free()
	get_tree().paused = true
	# 正式弹窗层由测试独立管理，不向控制器提交合成请求。
	var layer := preload("res://scenes/components/yinlang_windows_layer.tscn").instantiate() as YinlangWindowsLayer
	main.add_child(layer)
	layer.choice_submitted.connect(func(id: int, payload: String, yes: bool) -> void: _results.append([id, payload, yes]))
	# 组合候选覆盖两类常用图标。
	var inject := {"request_id":1,"context":{MatchController.YINLANG_WINDOW_CONTEXT_KEY:MatchController.YINLANG_WINDOW_INJECT,"pool_kind":ZhuruComposePools.KIND_JINCHENG,"timing_offering":["damage_after","character_die"],"effect_offering":["gain_basic","turn_attack_range_plus2"]}}
	layer.show_request(inject)
	await get_tree().create_timer(SETTLE).timeout
	# 直接操作两个互斥组，验证不能跳过确认条件。
	var compose := layer._compose_view
	_check(compose._confirm_button.disabled, "empty_confirm")
	_click(compose._timing_buttons[0])
	_check(compose._confirm_button.disabled and compose._timing_buttons[0].button_pressed, "single_pick")
	await get_tree().create_timer(SETTLE).timeout
	await _capture("inject")
	_click(compose._effect_buttons[1])
	_check(not compose._confirm_button.disabled, "both_picked")
	await get_tree().create_timer(SETTLE).timeout
	await _capture("ready")
	await _sample_render("inject", 6200)
	_click(compose._confirm_button)
	_check(not layer.visible and layer._motion.leaving() and _results.size() == 1 and _results[0][2], "instant_submit")
	layer.close()
	# 固定关键帧，排除同步保存 PNG 引起的下一帧时间跳跃。
	layer._motion.set_process(false)
	layer._motion._process(0.04)
	await _capture("flash")
	_check(compose._confirm_button.get("_face").size == compose._confirm_button.size, "confirm_face_size")
	_check(layer._frame.size == layer.COMPOSE_SIZE and layer._frame.get_global_rect().get_center().is_equal_approx(layer.size * 0.5), "depart_bounds")
	layer._motion._process(0.074)
	await _capture("collapse")
	layer._motion.set_process(true)
	await get_tree().create_timer(SETTLE).timeout
	_check(layer._compose_view == null and not layer._motion.leaving() and not layer._terminal.is_processing(), "confirm_cleanup")
	inject.request_id = 3
	inject.context.timing_offering = ["dying_recovered", "lose_card_outside_turn"]
	inject.context.effect_offering = ["turn_slash_limit_plus1", "take_other_turn_player_hand"]
	layer.show_request(inject)
	await get_tree().process_frame
	await get_tree().process_frame
	compose = layer._compose_view
	_click(compose._timing_buttons[0])
	_click(compose._effect_buttons[0])
	layer.show_request(inject)
	await get_tree().create_timer(SETTLE).timeout
	_check(not compose._confirm_button.disabled and layer._frame.size == layer.COMPOSE_SIZE, "early_click_and_wrap")
	_check(not compose._timing_buttons[0].has_node("BattleButtonMotion"), "duplicate_motion")
	await _capture("long")
	layer.close()
	# 造牌候选覆盖滚动区域以及默认牌名校验。
	var cards: Array[Dictionary] = []
	for group: String in CARDS:
		for title: String in CARDS[group]:
			cards.append({"id":"id" + str(cards.size()),"name":title,"type":group})
	# 保留输入和选择的原始请求。
	var mint := {"request_id":2,"context":{MatchController.YINLANG_WINDOW_CONTEXT_KEY:MatchController.YINLANG_WINDOW_AETHER,"copyable_cards":cards,"existing_card_names":["杀"]}}
	layer.show_request(mint)
	await get_tree().create_timer(SETTLE).timeout
	# 造牌视图重开前后必须复用。
	var view := layer._mint_view
	_click(view._name_edit)
	await get_tree().create_timer(SETTLE).timeout
	await _capture("aether")
	_check(view._name_edit.has_focus(), "focus")
	_check(view._card_scroll.get_v_scroll_bar().visible, "scroll")
	# 确认全局主题装配完后专属滚动条仍然保留青色。
	var thumb := view._card_scroll.get_v_scroll_bar().get_theme_stylebox("grabber") as StyleBoxFlat
	_check(thumb.border_color == Color("00f0ff"), "scroll_theme")
	_check(layer._frame.size == layer.MINT_SIZE, "mint_layout")
	_click(view._suit_buttons[1])
	_click(view._rank_buttons[9])
	_click(view._card_buttons[1])
	view._name_edit.text = "杀"
	view._name_edit.text_changed.emit("杀")
	_check(view._confirm_button.disabled, "duplicate")
	view._name_edit.text = "测试"
	view._name_edit.text_changed.emit("测试")
	_check(not view._confirm_button.disabled and view._selected_rank == 10 and view._selected_suit == "heart", "mint_selection")
	await get_tree().create_timer(SETTLE).timeout
	await _capture("mint")
	_click(view._confirm_button)
	layer.show_request(mint)
	_check(not layer._motion.leaving() and layer._mint_view == view and view._name_edit.text == "测试", "interrupted_exit")
	# 持续时间覆盖一次完整扫光以及至少一次随机分色。
	await _sample_render("aether", 6200)
	view._card_scroll.scroll_vertical = int(view._card_scroll.get_v_scroll_bar().max_value)
	await get_tree().create_timer(0.12).timeout
	_click(view._card_buttons.back())
	_check(view._card_buttons.back().button_pressed and not view._card_buttons[1].button_pressed, "scroll_and_pick")
	_click(view._cancel_button)
	_check(_results.size() == 3 and not _results[2][2], "cancel")
	layer._motion.set_process(false)
	layer._motion._process(0.035)
	await _capture("abort")
	_check(view._rank_buttons[0].get("_face").size == view._rank_buttons[0].size, "abort_face_size")
	layer._motion.set_process(true)
	await get_tree().create_timer(SETTLE).timeout
	_check(not layer._motion.leaving() and not layer._motion.is_processing() and not layer._terminal.is_processing() and layer.is_loaded_request(2), "cancel_cleanup")
	layer.close()
	get_tree().paused = false
	main.queue_free()
	await get_tree().process_frame
	print("YINLANG_PRESENTATION_DONE errors=", _errors)
	get_tree().quit(1 if _errors > 0 else 0)
