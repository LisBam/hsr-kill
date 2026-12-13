extends Node

## 正式牌桌与真实武将资源验证，覆盖画面、暂停和发动凭证的协作。
## 捕获当前用例收到的公开类别，初始为空，用于验证语音与画面同帧且不重复。
var _events: Array[String] = []


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	call_deferred("_run")


## 使用稳定错误码，便于无窗口回归自动定位失败分支。
func _fail(reason: String) -> void:
	push_error(reason)
	get_tree().quit(1)


func _run() -> void:
	# 正式场景确保音频、回放和演出层均已订阅。
	var table := (load("res://scenes/main.tscn") as PackedScene).instantiate()
	add_child(table)
	# 只建立本次公开发动需要的最小角色状态，不让 AI 参加选择。
	var host := table.get_node("MatchController") as MatchController
	host.state = GameState.new()
	host.state.match_id = "cut_in_test"
	# 轮回公开时仍为白厄。
	var player := PlayerState.new(0, "白厄")
	player.character_id = "baie"
	host.state.players.append(player)
	# 从牌桌取得真实组件，防止只验证孤立动画却漏接正式信号。
	var view = table.get("_skill_cut_in")
	# 用两张实际全幅画覆盖不同视口和动画各阶段，检查屏幕边界与原画比例。
	for character_id: String in ["jialahe", "yinlang"]:
		# 以源纹理为准，换图后仍验证实际宽高比。
		var art := load(GameDatabase.get_full_image_path(character_id)) as Texture2D
		for ratio: float in [16.0 / 9.0, 21.0 / 9.0, 4.0 / 3.0, 0.75]:
			for frame in range(61):
				# 归一化的矩形居中显示，两轴均须在单位视口内。
				var extent: Vector2 = view._fit_extent(ratio, art.get_size().aspect(), frame / 60.0)
				if extent.x > 1.0 or extent.y > 1.0 or not is_equal_approx(extent.aspect() * ratio, art.get_size().aspect()):
					_fail("cut_in_bounds_%s_%d" % [character_id, frame])
					return
	host.voice_presentation_requested.connect(func(data: Dictionary) -> void: _events.append(str(data.kind)))
	# 开启自动演出的技能，公开和提交复用一份凭证。
	var skill := GameDatabase.create_skill("lunhui")
	if not SkillDefinition.new({"limited":true}).Cut_in or not SkillDefinition.new({"awakening":true}).Cut_in or GameDatabase.create_skill("guangfu").Cut_in or GameDatabase.create_skill("jianying").Cut_in:
		_fail("cut_in_defaults")
		return
	skill.bind(host, 0)
	host.skill_instances_by_player[0] = {"lunhui":skill}
	skill.log_skill_and_commit()
	if _events != ["skill", "skill_cut_in"] or not view.visible or not get_tree().paused or view._title != "轮回":
		_fail("cut_in_activation %s" % str(_events))
		return
	if view._color != Color("b985d6") or not GameDatabase.get_full_image_path("bronya").ends_with("/buluoniya.png"):
		_fail("cut_in_faction_or_script_lookup")
		return
	# 未标记技能仅在调用 cut_in 时加入队列，不增加语音或历史。
	var manual := GameDatabase.create_skill("buzhui")
	manual.bind(host, 0)
	manual.log_skill()
	if not view._queue.is_empty():
		_fail("cut_in_unmarked_auto")
		return
	_events.clear()
	manual.cut_in()
	if _events != ["skill_cut_in"] or view._queue.size() != 1 or player.skill_history.size() != 1:
		_fail("cut_in_manual")
		return
	# 外部暂停模拟战报，演出自然结束后不能解除战报暂停。
	var other := host.acquire_gameplay_pause("cut_in_external")
	await get_tree().create_timer(1.45, true).timeout
	if not view.visible or view._title != "补缀":
		_fail("cut_in_hold_too_short")
		return
	await get_tree().create_timer(0.55, true).timeout
	if view.visible or host.gameplay_pause_service.get_active_reasons() != ["cut_in_external"]:
		_fail("cut_in_queue_release")
		return
	host.release_gameplay_pause(other)
	player.character_id = "missing_character"
	manual.cut_in()
	if view.visible or get_tree().paused:
		_fail("cut_in_missing_image")
		return
	player.character_id = "zhenzhu"
	manual.cut_in()
	table.call("_reset_presentation_for_new_match")
	if view.visible or get_tree().paused:
		_fail("cut_in_reset")
		return
	# 回放只重现画面，不能把回放时钟连同场景树一起暂停。
	table.call("_on_replay_presentation_step", {"e":"voice", "data":{"kind":"skill_cut_in", "character_id":"zhenzhu", "skill_name":"补缀"}})
	if not view.visible or get_tree().paused or view._title != "补缀":
		_fail("cut_in_replay")
		return
	view.stop()
	print("SKILL_CUT_IN_PASS")
	get_tree().quit()
