extends Node

## 用非零阶段间隔暴露阶段结束后被空闲结算出口重新打开的出牌窗口。
const INTERVAL: float = 0.35
## 允许低帧率下的阶段调度完成，超时视为失败。
const TIMEOUT_MS: int = 4000


func _ready() -> void:
	call_deferred("_run")


## 通过正式牌桌输入分发点击，检查松开当帧及后续每帧的真实按钮与权威请求。
func _run() -> void:
	GameSettings.set("_settings_file_path", "res://.godot/end_play_button.cfg")
	await GameDatabase.wait_until_ready()
	# 复用正式场景，保留控制器与显示层的信号连接。
	var table := preload("res://scenes/main.tscn").instantiate()
	add_child(table)
	await get_tree().process_frame
	table.get_node("MainMenu").hide()
	# 固定本地操作者以排除随机选将与 AI 响应。
	var controller := table.get_node("MatchController") as MatchController
	controller.local_human_player_id = 0
	controller.game_flow_interval_seconds = INTERVAL
	controller.state = GameState.new()
	controller.state.match_id = "end-play-button"
	controller.state.current_player_id = 0
	controller.state.current_phase = "draw"
	controller.state.turn_number = 1
	for seat in range(3):
		# 三名存活玩家保证不会提前触发胜负判定。
		var player := PlayerState.new(seat, "测试%d" % seat)
		player.identity = ["leader", "loyalist", "rebel"][seat]
		player.character_id = "dan_heng"
		player.hp = 4
		player.max_hp = 4
		controller.state.players.append(player)
	controller._rebuild_match_rule_services_and_root_event()
	controller._enter_play_phase(0)
	await get_tree().create_timer(INTERVAL).timeout
	# 复用正式按钮，避免直接调用提交方法绕过界面输入与信号。
	var button := table.get_node("%EndPlayButton") as Button
	if not button.is_visible_in_tree() or button.disabled:
		push_error("END_PLAY_FAIL setup " + str(controller.state.current_choice_request))
		get_tree().quit(1)
		return
	# 显示状态及请求变动记录能捕获同一帧中途被重建的控件。
	var changes: Array[String] = []
	button.visibility_changed.connect(func() -> void:
		changes.append("%s:%s:%s" % [button.visible, controller.state.current_phase, controller.state.current_choice_request.get("request_id", -1)])
	)
	# 连续两个出牌阶段同名，只有真正进入下一实例才允许重开按钮。
	if not controller.add_play_phase(0, "end_play_test"):
		push_error("END_PLAY_FAIL extra phase setup")
		get_tree().quit(1)
		return
	for expect_extra: bool in [true, false]:
		changes.clear()
		if not await _check_transition(controller, button, changes, expect_extra):
			get_tree().quit(1)
			return
	controller.game_flow_transition_coordinator.cancel_pending()
	table.queue_free()
	await get_tree().process_frame
	print("END_PLAY_PASS")
	get_tree().quit()


## 连续观测同一阶段实例，分别检查转入额外出牌和转入弃牌。
func _check_transition(controller: MatchController, button: Button, changes: Array[String], expect_extra: bool) -> bool:
	# 只按实例号区分同名阶段，避免把额外出牌的正常显示误算为闪回。
	var scope := controller.get_play_phase_scope_id()
	for down in [true, false]:
		# 使用视口内的按钮中心坐标，模拟真实按下与松开。
		var click := InputEventMouseButton.new()
		click.position = button.get_global_rect().get_center()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = down
		get_viewport().push_input(click, true)
		if down:
			await get_tree().process_frame
	# 超时上限防止界面阻塞时测试无限等待。
	var deadline := Time.get_ticks_msec() + TIMEOUT_MS
	# 包括松开当帧，记录直至阶段切换后的可见帧数。
	var visible_frames := 0
	while controller.state.current_phase == "play" and controller.get_play_phase_scope_id() == scope and Time.get_ticks_msec() < deadline:
		if button.is_visible_in_tree() or controller._has_active_play_choice():
			visible_frames += 1
		await get_tree().process_frame
	print("END_PLAY phase=", controller.state.current_phase, " visible_frames=", visible_frames, " changes=", changes)
	if visible_frames > 0 or changes.size() != (2 if expect_extra else 1):
		return false
	if expect_extra:
		return controller.get_play_phase_scope_id() != scope and button.is_visible_in_tree() and not button.disabled and controller._has_active_play_choice()
	return controller.state.current_phase == "discard" and not button.visible and not controller._has_active_play_choice()
