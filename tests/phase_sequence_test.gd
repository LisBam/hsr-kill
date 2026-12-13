extends "res://tests/damage_sequence_test.gd"

## 阶段窗口专项测试；隔离阶段间计时和下一回合，只验证正式规则时序与状态提交。

## 隔离节奏出口的权威控制器；记录后继而不自动开启下一阶段。
class PhaseController extends MatchController:
	## 最后登记的后继方法；空值表示当前阶段尚未完整结束。
	var next_phase_method: String = ""
	## 出牌入口次数；只计数，不创建与本测试无关的操作根。
	var play_body_count: int = 0

	## 阶段后继必须在所有窗口完成后才到达此出口。
	func _schedule_phase_transition(_player_id: int, _expected_phase: String, callback: Callable) -> void:
		next_phase_method = str(callback.get_method())

	## 记录主体开放次数，检验Begin暂停时不能提前开放操作。
	func _begin_play_choice(_player_id: int, phase_entry: bool = false) -> void:
		# 已有正式请求时重复恢复应幂等；仅计入真实新建的操作窗口。
		var had_choice: bool = _has_active_play_choice()
		super._begin_play_choice(_player_id, phase_entry)
		if not had_choice and _has_active_play_choice():
			play_body_count += 1


## 工厂只替换流程展示与输入出口，触发、规则序列和生命期逻辑均执行正式代码。
func _create_controller() -> MatchController:
	return PhaseController.new()


## 所有失败聚合为非零退出；没有看门狗替测试推进状态。
func _run() -> void:
	_test_turn_entry_windows()
	_test_turn_cancellation()
	_test_stale_turn_entry()
	_test_discard_window()
	_test_waiting_skip()
	_test_turn_chain()
	_test_stale_transition()
	_test_last_step_trigger()
	_test_game_over_during_choice()
	_test_lifecycle_cancellation()
	_test_draw_windows()
	_test_finish_windows()
	_test_phase_change()
	if _controller != null:
		_controller.free()
	if not _failed:
		print("PHASE_SEQUENCE_PASS lifecycle_cancel draw_windows finish_windows phase_change")
	get_tree().quit(1 if _failed else 0)


## 主动跳过阶段时，后继切换必须晚于 Skipped 窗口中最后一次应答。
func _test_waiting_skip() -> void:
	for phase_name: String in ["judgment", "draw", "play", "discard"]:
		_reset_controller()
		_controller.state.current_player_id = 0
		_controller.state.current_phase = phase_name
		# 使用实际目录查询，以便验证四类阶段共享的名称契约。
		var timing: String = RuleTimingCatalog.get_main_phase_timing_name(phase_name, "Skipped")
		# 永久跳过和预先标记可以同时存在，窗口内再次请求必须拒绝。
		_controller.mark_player_phase_skipped(0, phase_name)
		_controller.trigger_manager.subscribe(timing, self, _reject_nested_skip.bind(phase_name), 5)
		_controller.trigger_manager.subscribe(timing, self, _pause_window)
		_check(_controller.skip_current_main_phase(0, phase_name, "test"), timing + " rejected")
		_check(_controller.has_pending_card_choice() and (_controller as PhaseController).next_phase_method.is_empty(), timing + " advanced early")
		_check(not _controller.skip_current_main_phase(0, phase_name, "duplicate"), timing + " duplicate skip accepted")
		_submit_choice()
		_check(_controller.state.current_phase == phase_name + "_skipped" and not (_controller as PhaseController).next_phase_method.is_empty(), timing + " missing successor")
		_check_clean(timing)


## 在询问改变公开阶段前尝试重入，确保由窗口本身拒绝重复提交。
func _reject_nested_skip(event: RuleEvent, phase_name: String) -> void:
	_check(not _controller.skip_current_main_phase(event.player_id, phase_name, "nested"), event.name + " nested skip accepted")


## 普通及独立弃牌阶段都应先读手牌上限，等待修改窗口，再向主体交付最终数量。
func _test_discard_window() -> void:
	for scope: String in ["", ":extra:4"]:
		_reset_controller()
		# 两张手牌、上限一张，等到应答后改为无需弃牌。
		var player: PlayerState = _controller.state.get_player(0)
		player.hp = 1
		player.hand.clear()
		player.hand.append(CardInstance.new("sha", "heart", 3))
		player.hand.append(CardInstance.new("shan", "club", 4))
		# 只记录主体真实收到的数量，等待中必须为空。
		var received: Array[int] = []
		# 每个作用域有独立的生命周期，完成后检查无残留。
		var lifecycle := preload("res://scripts/core/phase_lifecycle_service.gd").new(_controller)
		_controller.trigger_manager.subscribe("phaseDiscard", self, _pause_window)
		lifecycle.begin("phaseDiscard", 0, {"extra_phase":not scope.is_empty()}, -1, func() -> void: received.append(preload("res://scripts/core/phase_lifecycle_service.gd").discard_count_for(_controller._started_phase_lifecycles, player, scope)), Callable(), scope)
		_check(received.is_empty() and _controller.has_pending_card_choice(), "discard opened before reply")
		_check(int(_paused_event.data.get("discard_count", -1)) == 1, "phaseDiscard initial count")
		_paused_event.data["discard_count"] = 0
		_submit_choice()
		_check(received == [0], "discard count after reply %s" % [received])
		lifecycle.complete("phaseDiscard", 0, {}, -1, Callable(), scope)
		_check(_controller._started_phase_lifecycles.is_empty(), "discard lifecycle leaked")
		_check_clean("phaseDiscard")


## 首次切换也允许插入交互，任何前置窗口未完成都不得创建准备阶段。
func _test_turn_entry_windows() -> void:
	for timing: String in ["phaseBefore", "roundStart", "phaseBeforeStart", "phaseBeforeEnd", "phaseBeginStart", "phaseBegin", "phaseChange"]:
		_reset_controller()
		_controller.state.current_player_id = 0
		# 准备阶段进入及退出次数，排除恢复时重复调度。
		var trace: Array[String] = []
		_controller.trigger_manager.subscribe(timing, self, _pause_window)
		for phase_window: String in ["phaseZhunbeiBefore", "phaseZhunbeiBegin", "phaseZhunbeiEnd", "phaseZhunbeiAfter"]:
			_controller.trigger_manager.subscribe(phase_window, self, _record_preparation.bind(trace))
		_controller._continue_turn_start({"player_id":0, "starts_new_round":true})
		_check(_controller.has_pending_card_choice() and trace.is_empty(), timing + " preparation entered before reply")
		_submit_choice()
		_check(trace == ["phaseZhunbeiBefore", "phaseZhunbeiBegin", "phaseZhunbeiEnd", "phaseZhunbeiAfter"], timing + " preparation order %s" % [trace])
		_check_clean(timing)


## 每一个可取消的回合前置窗口都要等待取消通知和终止通知，再且仅再轮转一次。
func _test_turn_cancellation() -> void:
	for timing: String in ["phaseBefore", "phaseBeforeStart", "phaseBeforeEnd", "phaseBeginStart", "phaseBegin"]:
		_reset_controller()
		_controller.state.current_player_id = 0
		# 只跟踪原玩家的通知，避免把后继回合的准备阶段计入取消分支。
		var trace: Array[String] = []
		_controller.trigger_manager.subscribe(timing, self, _pause_window, 0, 0, "player")
		for ending: String in ["phaseCancelled", "phaseOver", "phaseZhunbeiBefore", "phaseEnd", "phaseAfter"]:
			_controller.trigger_manager.subscribe(ending, self, _record_preparation.bind(trace), 5, 0, "player")
		for ending: String in ["phaseCancelled", "phaseOver"]:
			_controller.trigger_manager.subscribe(ending, self, _pause_window, 0, 0, "player")
		_controller._continue_turn_start({"player_id":0, "starts_new_round":true})
		_check(_paused_event != null and _paused_event.name == timing, timing + " missing cancellation window")
		_paused_event.cancel("test_cancel")
		_submit_choice()
		_check(trace == ["phaseCancelled"] and _controller.state.current_phase == "choice" and _controller._pending_card_choice.get("resume_phase") == "start" and _paused_event.name == "phaseCancelled", timing + " cancellation raced ahead")
		_submit_choice()
		_check(trace == ["phaseCancelled", "phaseOver"] and _controller.state.current_phase == "choice" and _controller._pending_card_choice.get("resume_phase") == "start" and _paused_event.name == "phaseOver", timing + " over raced ahead")
		_submit_choice()
		_check(trace == ["phaseCancelled", "phaseOver"] and _controller.state.current_phase != "start", timing + " cancelled turn resumed")
		_check_clean(timing + " cancellation")


## 原角色仍在场时，任何一项边界变化均使旧的首次切换失效。
func _test_stale_turn_entry() -> void:
	for boundary: String in ["turn_number", "turn_event_id", "phase"]:
		_reset_controller()
		_controller.state.current_player_id = 0
		# 旧回调不得再创建准备阶段或提交其后继。
		var trace: Array[String] = []
		_controller.trigger_manager.subscribe("phaseChange", self, _pause_window)
		_controller.trigger_manager.subscribe("phaseZhunbeiBefore", self, _record_preparation.bind(trace))
		_controller._continue_turn_start({"player_id":0, "starts_new_round":false})
		match boundary:
			"turn_number": _controller.state.turn_number += 1
			"turn_event_id": _controller._current_turn_event_id += 1
			"phase": _controller.state.current_phase = "draw"
		_submit_choice()
		_check(trace.is_empty() and (_controller as PhaseController).next_phase_method.is_empty(), boundary + " resumed stale turn")
		_check_clean(boundary)


## 由实际发布顺序收集窗口，不在测试端模拟阶段。
func _record_preparation(event: RuleEvent, trace: Array[String]) -> void:
	trace.append(event.name)


## 六阶段的Before和Begin异步取消均不得开放主体，也不得伪造End或After。
func _test_lifecycle_cancellation() -> void:
	# 标准六阶段前缀；每个都有独立的取消范围。
	for base_name: String in ["phaseZhunbei", "phaseJudge", "phaseDraw", "phaseUse", "phaseDiscard", "phaseJieshu"]:
		# 两个可取消入口；每次重建控制器避免订阅污染。
		for suffix: String in ["Before", "Begin"]:
			_reset_controller()
			# 主体和取消后继次数；取消窗口的所有子内容结束后才允许调用后继。
			var calls: Array[int] = [0, 0]
			_controller.trigger_manager.subscribe(base_name + suffix, self, _pause_window)
			_controller._begin_phase_lifecycle(base_name, 0, {"turn_number":1}, -1, func() -> void: calls[0] += 1, func() -> void: calls[1] += 1)
			_check(_controller.has_pending_card_choice() and calls == [0, 0], base_name + suffix + " opened body early")
			_paused_event.cancel("phase_test_cancel")
			_submit_choice()
			_check(calls == [0, 1] and _controller._started_phase_lifecycles.is_empty(), base_name + suffix + " lost cancellation")
			_check_clean(base_name + suffix)


## 摸牌阶段每个窗口可插入选择；前置修改最终生效，结束窗口不会再次摸牌。
func _test_draw_windows() -> void:
	# 数量窗口和完成窗口；同样的异步边界在每个位置分别测试。
	for timing: String in ["phaseDrawBefore", "phaseDrawBegin", "phaseDrawBegin1", "phaseDrawBegin2", "phaseDrawEnd", "phaseDrawAfter"]:
		_reset_controller()
		# 足量牌堆；10仅为夹具，避免补牌逻辑影响计数。
		for card_index: int in range(10):
			_controller.state.draw_pile.append(CardInstance.new("shan", "heart", card_index + 1))
		_controller.trigger_manager.subscribe(timing, self, _pause_window)
		_controller._enter_draw_phase(0)
		_check(_controller.has_pending_card_choice() and (_controller as PhaseController).next_phase_method.is_empty(), timing + " advanced early")
		# 前置窗口中的修改应在应答后回读；完成窗口只能观察已成立的2张摸牌。
		var is_before: bool = timing not in ["phaseDrawEnd", "phaseDrawAfter"]
		_check(_controller.state.get_player(0).hand.size() == (0 if is_before else 2), timing + " drew early")
		if is_before:
			_paused_event.data["draw_count"] = 3
		_submit_choice()
		_check(_controller.state.get_player(0).hand.size() == (3 if is_before else 2), timing + " lost draw count or repeated draw")
		_check((_controller as PhaseController).next_phase_method == "_enter_play_phase", timing + " lost successor")
		_check(_controller._started_phase_lifecycles.is_empty(), timing + " leaked lifecycle")
		_check_clean(timing)


## 结束阶段和回合End分开等待，后续窗口不能在前一个窗口的选择未完成时提前发布。
func _test_finish_windows() -> void:
	# 结束阶段及回合尾部时机；每次只暂停其中一个位置。
	var timings: Array[String] = ["phaseJieshuBefore", "phaseJieshuBegin", "phaseJieshu", "phaseJieshuEnd", "phaseJieshuAfter", "phaseEnd", "phase_finish", "phaseAfter"]
	# 暂停位置；完整记录真实发布顺序。
	for paused_index: int in range(timings.size()):
		_reset_controller()
		# 时机记录；订阅总线观察当前窗口已开始但后继尚未发布。
		var order: Array[String] = []
		for timing: String in timings:
			_controller.event_bus.subscribe(timing, self, func(event: RuleEvent) -> void: order.append(event.name))
		_controller.trigger_manager.subscribe(timings[paused_index], self, _pause_window)
		_controller._enter_finish_phase(0)
		_check(order == timings.slice(0, paused_index + 1), timings[paused_index] + " crossed next window: " + str(order))
		_submit_choice()
		_check(order == timings, timings[paused_index] + " missing or repeated finish window: " + str(order))
		_check_clean(timings[paused_index])


## 阶段切换通知等待时仍展示原阶段，正式Begin和操作入口都不得抢跑。
func _test_phase_change() -> void:
	_reset_controller()
	_controller.trigger_manager.subscribe("phaseChange", self, _pause_window)
	_controller._enter_play_phase(0)
	_check(_controller.state.current_phase == "choice" and (_controller as PhaseController).play_body_count == 0, "phaseChange committed before child: %s/%d" % [_controller.state.current_phase, (_controller as PhaseController).play_body_count])
	_submit_choice()
	_check(_controller.state.current_phase == "play" and (_controller as PhaseController).play_body_count == 1, "phaseChange did not open one body: %s/%d" % [_controller.state.current_phase, (_controller as PhaseController).play_body_count])
	_check_clean("phaseChange")


## 原定 0 号机缘前奏被打断，1 号额外回合中插入一次独立阶段并追加回合，随后经过存档往返。
func _test_turn_chain() -> void:
	_reset_controller()
	# 机缘前奏已计入本轮；额外回合即使属于锚点也不能再开轮。
	var turn_order := _controller._turn_order
	_check(_controller.add_phase(1) and _controller.add_phase(2), "extra turn registration")
	_check(turn_order.interrupt_prelude(_controller.state, 0, true) == 1 and turn_order.is_extra, "prelude did not yield")
	_controller.state.current_player_id = 1
	_controller.state.current_phase = "play"
	_check(not _controller._will_start_new_round(0), "extra turn counted as round")
	_check(_controller.request_extra_play_phase(2, 1, "test", {}), "independent play rejected")
	_check(_controller.state.current_player_id == 2 and _controller._has_active_play_choice(), "independent play not active")
	_check(_controller.add_phase(1), "chained registration")
	_controller._complete_active_independent_play_phase()
	_check(_controller.state.current_player_id == 1 and turn_order.is_extra, "nested phase lost turn owner")
	# 模拟存档的 JSON 往返，覆盖数字类型变化和深拷贝隔离。
	var snapshot: Dictionary = {}
	turn_order.capture_into(snapshot)
	turn_order.reset()
	turn_order.restore(JSON.parse_string(JSON.stringify(snapshot)) as Dictionary)
	_check(turn_order.queued == [2, 1] and turn_order.resume_seats == [0], "save lost insertion order")
	_check(turn_order.advance(_controller.state, 1) == {"player_id":2}, "extra turn FIFO")
	_check(turn_order.advance(_controller.state, 2) == {"player_id":1}, "chain overwritten")
	_check(turn_order.advance(_controller.state, 1) == {"player_id":0, "starts_new_round":true}, "prelude not restored")
	_check(not turn_order.is_extra and turn_order.prelude.is_empty() and turn_order.resume_seats.is_empty(), "return consumed twice")
	_check(turn_order.advance(_controller.state, 0) == {"player_id":1}, "ordinary turn not restored")
	_check(_controller.add_phase(2) and _controller.add_phase(0), "new chain rejected")
	_controller.state.players[2].out_of_game = true
	_check(turn_order.advance(_controller.state, 0) == {"player_id":0}, "invalid queued seat not skipped")
	_controller.state.players[1].alive = false
	_controller.state.players[2].out_of_game = false
	_check(turn_order.advance(_controller.state, 0) == {"player_id":2}, "dead resume seat not skipped")


## 同一角色连续进入同名阶段也必须隔离旧计时器。
func _test_stale_transition() -> void:
	_reset_controller()
	# 第一回合登记，下一回合即使玩家和阶段不变也必须拒绝。
	var turn: int = _controller.state.turn_number
	# 合法回调只执行一次，旧回合回调不得接管。
	var calls: Array[int] = [0]
	_controller.state.turn_number += 1
	for captured_turn: int in [turn, turn + 1]:
		_controller._execute_scheduled_phase_transition(_controller.state.match_id, captured_turn, 0, "test", func() -> void: calls[0] += 1)
	_check(calls[0] == 1, "stale timer crossed turn boundary")


## 父内容最后一步发布可暂停的时机，外层技能只能在该窗口的剩余触发器结束后继续。
func _test_last_step_trigger() -> void:
	_reset_controller()
	# 顺序必须覆盖恢复后的内层处理器、外层后继和最终资源回收。
	var order: Array[String] = []
	_controller.trigger_manager.subscribe("inner", self, _pause_window, 10)
	_controller.trigger_manager.subscribe("inner", self, func(_event: RuleEvent) -> void: order.append("inner"))
	# 父级游标只前进一次，不重复发布窗口。
	var parent_id: int = _controller.run_rule_sequence([
		func(_parent: RuleStepSequence) -> void:
			order.append("parent")
			_controller.run_rule_sequence([func(child: RuleStepSequence) -> void: _controller.emit_sequence_timing(child, "inner")]),
		func(_parent: RuleStepSequence) -> void: order.append("tail"),
	])
	_check(_controller.is_rule_sequence_pending(parent_id) and order == ["parent"], "parent crossed pending trigger")
	# 栈顶应为最后一步的子序列；订阅回调完成前，游标走完仍不代表已经提交。
	var child_id: int = _controller._rule_continuations.top_sequence_id()
	_check(child_id != parent_id and _controller.is_rule_sequence_pending(child_id), "last step dropped child")
	_submit_choice()
	_check(order == ["parent", "inner", "tail"], "wrong trigger resume order " + str(order))
	_check_clean("last step trigger")


## 对局在技能询问中结束，之后不应保留可唤醒的选择、触发器、装备或回合任务。
func _test_game_over_during_choice() -> void:
	_reset_controller()
	_controller.trigger_manager.subscribe("closing", self, _pause_window)
	_controller.add_phase(1)
	_controller.run_rule_sequence([func(sequence: RuleStepSequence) -> void: _controller.emit_sequence_timing(sequence, "closing")])
	_check(_controller.has_pending_card_choice() and _controller.trigger_manager.has_deferred_dispatches(), "closing fixture")
	_controller._end_match_as_draw("deck_empty_draw")
	_check(_controller.state.game_over and not _controller.has_pending_card_choice(), "choice survived game over")
	_check(_controller._turn_order.queued.is_empty() and not _controller._settlement_resume_scheduled, "turn survived game over")
	_check(_controller.event_scheduler.get_live_event_count() == 0 and not _controller.event_scheduler.pause_registry.has_active(), "runtime survived game over")
	_check_clean("game over")
