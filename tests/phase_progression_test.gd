extends Node

## 阶段恢复回归。验证延时锦囊、阶段跳过、翻面与濒死取消经过异步选择后都能继续到唯一合法阶段。

## 测试控制器；按正式组件结构装配，所有选择仍经过 EventScheduler 与 MatchController 权威校验。
var _controller: MatchController

## 最近一次属于本地玩家的统一选牌请求；用于模拟界面点击确定或取消。
var _local_choice_request: Dictionary = {}

## 测试状态安装序号；每次重建权威状态时生成不同 match_id，避免旧请求命中新场景。
var _state_sequence: int = 0

## 测试是否已经结束；失败与成功出口共用该标记，防止异步 AI 计时器重复退出。
var _finished: bool = false


## 延迟运行回归，确保自动加载数据与控制器子节点均已完成初始化。
func _ready() -> void:
	call_deferred("_run")


## 依次验证跳过摸牌、跳过出牌、翻面跳回合、救援取消和阶段开始技能跳过后的旧时机失效路径。
func _run() -> void:
	_create_controller()
	_test_skip_draw_after_deferred_negation()
	if _finished:
		return
	_test_skip_play_after_deferred_negation()
	if _finished:
		return
	_test_face_down_turn_progression()
	if _finished:
		return
	await _test_dying_cancel_progression()
	if _finished:
		return
	_test_xianzou_skip_invalidates_feiyang_prompt()
	if _finished:
		return
	# 失效 AI 任务令牌；让各场景已创建的短计时器自然结束后再释放控制器，避免测试退出时残留对象。
	_controller._ai_drive_token += 1
	await get_tree().create_timer(0.03).timeout
	remove_child(_controller)
	_controller.free()
	print("PHASE_PROGRESSION_PASS")
	_finished = true
	get_tree().quit(0)


## 创建正式依赖结构；一号和二号非本地玩家由基础 AI 同步完成选择，避免测试等待不存在的客户端。
func _create_controller() -> void:
	_controller = MatchController.new()
	_controller.name = "MatchController"
	# 规则事件总线；名称与正式控制器的节点依赖保持一致。
	var event_bus: RuleEventBus = RuleEventBus.new()
	event_bus.name = "RuleEventBus"
	_controller.add_child(event_bus)
	# AI 协调器；非本地救援者与下一回合角色使用基础策略。
	var ai_coordinator: AICoordinator = AICoordinator.new()
	ai_coordinator.name = "AICoordinator"
	_controller.add_child(ai_coordinator)
	# 离线通信网关；选择来源与正式单机对局保持一致。
	var network_gateway: NetworkGateway = NetworkGateway.new()
	network_gateway.name = "NetworkGateway"
	_controller.add_child(network_gateway)
	add_child(_controller)
	_controller.local_human_player_id = 0
	_controller.randomize_local_human_seat = false
	# 本测试只验证阶段规则与异步选择恢复，关闭相邻阶段的表现等待以保留同步断言边界。
	_controller.game_flow_interval_seconds = 0.0
	_controller.ai_action_delay_seconds = 0.01
	_controller.delayed_judgment_preview_seconds = 0.0
	_controller.delayed_judgment_result_pause_seconds = 0.0
	_controller.ai_coordinator.register_basic_ai(1)
	_controller.ai_coordinator.register_basic_ai(2)
	_controller.card_choice_requested.connect(_on_card_choice_requested)


## 安装一份三人权威状态并重置运行时；领袖、忠臣、反贼并存可避免单次死亡立即结束对局。
func _install_state() -> GameState:
	_state_sequence += 1
	# 新权威状态；非空 match_id 令0号玩家的选择走真实延迟提交路径。
	var game_state: GameState = GameState.new()
	game_state.match_id = "phase-progression-%d" % _state_sequence
	for player_id: int in range(3):
		# 当前测试玩家；身份顺序保证0号忠臣死亡后对局仍继续。
		var player: PlayerState = PlayerState.new(player_id, "测试玩家%d" % (player_id + 1))
		player.identity = ["loyalist", "leader", "rebel"][player_id]
		player.character_id = "gepard"
		player.character_revealed = true
		game_state.players.append(player)
	_controller.event_scheduler.reset()
	# 长生命周期根事件；阶段、选择和卡牌事件全部挂在该根节点下。
	var root_event: GameEvent = _controller.event_scheduler.create_event("RootGameEvent", "root", [], {"match_id":game_state.match_id})
	_controller.event_scheduler.begin_root(root_event.event_id, true)
	_controller._runtime_root_event_id = root_event.event_id
	_controller._current_turn_event_id = -1
	_controller._pending_card_choice.clear()
	_controller._resolved_card_choice_uids.clear()
	_controller._negation_resume_results.clear()
	_controller._active_card_resolutions.clear()
	_controller._card_use_contexts.clear()
	_controller._queued_equipment_triggers.clear()
	_controller._play_choice_request_id = -1
	_controller._play_choice_event_id = -1
	_controller._play_choice_actor_id = -1
	_controller._play_choice_match_id = ""
	_controller._scheduled_ai_drive_token = -1
	_controller._scheduled_ai_choice_request_id = -1
	_controller._ai_drive_token += 1
	_controller.state = game_state
	_controller.card_rules = CardRuleService.new(game_state)
	_controller.effect_resolver = CardEffectResolver.new(_controller, game_state)
	_controller.card_movement = CardMovementService.new(game_state)
	_controller.modifier_pipeline = RuleModifierPipeline.new()
	_controller.rule_query = RuleQuery.new(game_state, _controller.card_rules, _controller.modifier_pipeline)
	_local_choice_request.clear()
	return game_state


## 验证兵粮寸断的无懈询问暂停判定，取消后完成判定并跳过固定2张摸牌，再进入唯一出牌请求。
func _test_skip_draw_after_deferred_negation() -> void:
	# 本场状态；0号玩家持有无懈并成为兵粮寸断目标。
	var game_state: GameState = _install_state()
	# 本地无懈可击；确保判定阶段产生可取消的人类响应请求。
	var counter_card: CardInstance = _add_card(game_state.players[0], "wuxie", "spade", 11, "hand")
	# 兵粮寸断实体；进入0号玩家判定区等待本回合结算。
	var supply_shortage: CardInstance = _add_card(game_state.players[0], "bingliang", "spade", 10, "judgment")
	# 两张保留牌堆牌；跳过摸牌成功时它们不会进入玩家手牌。
	var first_draw_card: CardInstance = _add_draw_card(game_state, "sha", "club", 3)
	# 第二张保留牌堆牌；与第一张共同验证基础摸牌数固定为2且本次完全跳过。
	var second_draw_card: CardInstance = _add_draw_card(game_state, "shan", "diamond", 4)
	# 兵粮判定牌；红桃不是梅花，因此取消无懈后必须记录跳过摸牌阶段。
	var supply_judgment: CardInstance = _add_draw_card(game_state, "tao", "heart", 6)
	_controller._start_turn(0)
	if game_state.current_phase != "choice" or not _controller.has_pending_card_choice() or _controller._has_active_play_choice() or str((_local_choice_request.get("context", {}) as Dictionary).get("kind", "")) != "trick_negation":
		_fail("skip_draw_not_paused phase=%s" % game_state.current_phase)
		return
	if not _submit_local_cancel(_local_choice_request):
		return
	if game_state.current_phase != "play" or not _controller._has_active_play_choice() or _controller.has_pending_card_choice() or not bool(game_state.players[0].skipped_phases.get("draw", false)) or game_state.players[0].hand.size() != 1 or game_state.draw_pile.size() != 2 or not game_state.draw_pile.has(first_draw_card) or not game_state.draw_pile.has(second_draw_card) or not game_state.discard_pile.has(supply_judgment) or not game_state.discard_pile.has(supply_shortage) or game_state.players[0].find_hand_card(counter_card.uid) == null:
		_fail("skip_draw_resume phase=%s hand=%d draw=%d" % [game_state.current_phase, game_state.players[0].hand.size(), game_state.draw_pile.size()])


## 验证乐不思蜀的异步无懈取消后跳过出牌，自动完成弃牌与结束阶段并转交下一回合。
func _test_skip_play_after_deferred_negation() -> void:
	# 本场状态；0号玩家持有无懈并成为乐不思蜀目标。
	var game_state: GameState = _install_state()
	# 本地无懈可击；用于暂停乐不思蜀判定并模拟玩家取消。
	var counter_card: CardInstance = _add_card(game_state.players[0], "wuxie", "club", 12, "hand")
	# 乐不思蜀实体；判定未被抵消时将设置跳过出牌阶段。
	var indulgence: CardInstance = _add_card(game_state.players[0], "lebu", "heart", 6, "judgment")
	# 下一回合第一张摸牌；确保转交到1号玩家后牌堆仍足够完成固定摸2张。
	var next_draw_one: CardInstance = _add_draw_card(game_state, "sha", "club", 5)
	# 下一回合第二张摸牌；与前一张共同防止牌堆耗尽触发平局。
	var next_draw_two: CardInstance = _add_draw_card(game_state, "shan", "heart", 8)
	# 当前回合第一张摸牌；乐不思蜀只跳过出牌，不会跳过本回合固定摸2张。
	var current_draw_one: CardInstance = _add_draw_card(game_state, "sha", "diamond", 5)
	# 当前回合第二张摸牌；位于判定牌下方并在0号玩家摸牌阶段进入其手牌。
	var current_draw_two: CardInstance = _add_draw_card(game_state, "shan", "club", 8)
	# 乐不思蜀判定牌；黑桃不是红桃，因此取消无懈后必须跳过出牌阶段。
	var indulgence_judgment: CardInstance = _add_draw_card(game_state, "tao", "spade", 9)
	_controller._start_turn(0)
	if game_state.current_phase != "choice" or _local_choice_request.is_empty():
		_fail("skip_play_not_paused")
		return
	if not _submit_local_cancel(_local_choice_request):
		return
	if game_state.current_player_id != 1 or game_state.current_phase != "play" or game_state.turn_number != 2 or not bool(game_state.players[0].skipped_phases.get("play", false)) or not _controller._has_active_play_choice() or _controller.has_pending_card_choice() or game_state.players[0].find_hand_card(counter_card.uid) == null or game_state.players[0].find_hand_card(current_draw_one.uid) == null or game_state.players[0].find_hand_card(current_draw_two.uid) == null or not game_state.discard_pile.has(indulgence) or not game_state.discard_pile.has(indulgence_judgment) or game_state.players[1].find_hand_card(next_draw_one.uid) == null or game_state.players[1].find_hand_card(next_draw_two.uid) == null:
		_fail("skip_play_resume current=%d phase=%s turn=%d skipped=%s active=%s pending=%s" % [game_state.current_player_id, game_state.current_phase, game_state.turn_number, game_state.players[0].skipped_phases, _controller._has_active_play_choice(), _controller.has_pending_card_choice()])


## 验证翻面角色翻回正面后跳过整回合，并直接为下一名存活角色建立出牌请求。
## 回合前窗口先于翻面。取消后只能交接下家，不得误开当前角色的准备阶段或结尾窗口。
func _test_face_down_turn_progression() -> void:
	# 本场状态；0号玩家以背面状态开始回合。
	var game_state: GameState = _install_state()
	game_state.players[0].face_down = true
	# 下一回合第一张摸牌；保证1号玩家正常完成摸牌阶段。
	var next_draw_one: CardInstance = _add_draw_card(game_state, "sha", "spade", 2)
	# 下一回合第二张摸牌；保证阶段推进不会因空牌堆提前终局。
	var next_draw_two: CardInstance = _add_draw_card(game_state, "shan", "heart", 2)
	# 回合开始时机计数；按时机名累计派发次数，用于区分“被跳过的回合”和“下家真实回合”。
	var turn_start_timing_counts: Dictionary = {}
	# 完整轨迹按实际行动者记录，避免两个回合互相抵消次数错误。
	var trace: Array[String] = []
	for timing_name: String in ["phase_start", "phaseBefore", "roundStart", "phaseBeforeStart", "phaseBeforeEnd", "phaseBeginStart", "phaseBegin", "phaseChange", "phaseZhunbeiBefore", "phaseCancelled", "phaseOver", "phaseEnd", "phaseAfter"]:
		_controller.trigger_manager.subscribe(timing_name, self, _on_turn_start_timing.bind(timing_name, turn_start_timing_counts), 0, -1, "global")
		_controller.trigger_manager.subscribe(timing_name, self, _record_turn_timing.bind(trace), 0, -1, "global")
	_controller._start_turn(0)
	# 无名杀 content.phase 的前置窗口在两个回合各一次，实际开始信号仅下家一次。
	if int(turn_start_timing_counts.get("phase_start", 0)) != 1 or int(turn_start_timing_counts.get("phaseBefore", 0)) != 2 or int(turn_start_timing_counts.get("phaseBeforeStart", 0)) != 2 or int(turn_start_timing_counts.get("phaseBegin", 0)) != 1:
		_fail("face_down_turn_start_timings=%s" % [turn_start_timing_counts])
	# 首轮只有一次 roundStart，第二名玩家进入出牌前必须经历四次阶段切换。
	var expected: Array[String] = [
		"0/phaseBefore", "0/roundStart", "0/phaseBeforeStart", "0/phaseBeforeEnd", "0/phaseCancelled", "0/phaseOver",
		"1/phaseBefore", "1/phaseBeforeStart", "1/phaseBeforeEnd", "1/phase_start", "1/phaseBeginStart", "1/phaseBegin",
		"1/phaseChange", "1/phaseZhunbeiBefore", "1/phaseChange", "1/phaseChange", "1/phaseChange",
	]
	if trace != expected:
		_fail("face_down_order=%s" % [trace])
	if game_state.players[0].face_down or game_state.current_player_id != 1 or game_state.current_phase != "play" or game_state.turn_number != 2 or not _controller._has_active_play_choice() or game_state.players[1].find_hand_card(next_draw_one.uid) == null or game_state.players[1].find_hand_card(next_draw_two.uid) == null:
		_fail("face_down_resume current=%d phase=%s" % [game_state.current_player_id, game_state.current_phase])


## 验证濒死者的桃酒同窗请求可以取消，且取消后直接推进下一救援者；后续 AI 救援经过延迟响应，当前角色死亡后才转交回合。
func _test_dying_cancel_progression() -> void:
	# 本场状态；0号忠臣在自己的出牌阶段进入濒死，死亡后身份局仍继续。
	var game_state: GameState = _install_state()
	game_state.current_player_id = 0
	game_state.current_phase = "play"
	game_state.players[0].hp = 0
	# 本地桃实体；救援请求必须把它列为候选，同时仍允许玩家点击取消。
	var peach_card: CardInstance = _add_card(game_state.players[0], "tao", "heart", 3, "hand")
	# 下一回合第一张摸牌；当前角色死亡后供1号玩家正常摸牌。
	var next_draw_one: CardInstance = _add_draw_card(game_state, "sha", "club", 7)
	# 下一回合第二张摸牌；避免死亡转交后因牌堆不足结束对局。
	var next_draw_two: CardInstance = _add_draw_card(game_state, "shan", "diamond", 7)
	_controller._resolve_dying(0, -1)
	# 本地桃酒同窗请求；当前只有桃所以候选数为1，但允许模式必须在同一上下文中同时包含桃和酒。
	var peach_request: Dictionary = _local_choice_request.duplicate(true)
	# 请求允许的响应模式；濒死者本人固定同时拥有桃与酒的选择时机。
	var response_patterns: Array = (peach_request.get("context", {}) as Dictionary).get("response_patterns", []) as Array
	if peach_request.is_empty() or not bool(peach_request.get("allow_cancel", false)) or (peach_request.get("candidates", []) as Array).size() != 1 or not response_patterns.has("tao") or not response_patterns.has("jiu"):
		_fail("dying_peach_request")
		return
	if not _submit_local_cancel(peach_request):
		return
	# 桃酒同窗取消后的 AI 救援完成标记；两个 AI 都需要经过统一响应延迟后明确放弃，不能同步跳过询问。
	var dying_resume_completed: bool = false
	for _wait_frame_index: int in range(20):
		await get_tree().process_frame
		if not game_state.players[0].alive and game_state.current_player_id == 1 and game_state.current_phase == "play":
			dying_resume_completed = true
			# 下一回合 AI 的普通出牌计时器；救援恢复完成后立即失效，避免干扰本用例的阶段断言。
			_controller._ai_drive_token += 1
			break
	if not dying_resume_completed:
		_fail("dying_ai_response_timeout phase=%s pending=%s current=%d turn=%d reason=%s winner=%s alive=%s continuations=%s" % [game_state.current_phase, _controller.has_pending_card_choice(), game_state.current_player_id, game_state.turn_number, game_state.end_reason, game_state.winner, game_state.players.map(func(player: PlayerState) -> bool: return player.alive), _controller._rule_continuations.to_array()])
		return
	if game_state.players[0].alive or game_state.players[0].find_hand_card(peach_card.uid) != null or game_state.current_player_id != 1 or game_state.current_phase != "play" or game_state.turn_number != 1 or _controller.has_pending_card_choice() or not _controller._has_active_play_choice() or game_state.players[1].find_hand_card(next_draw_one.uid) == null or game_state.players[1].find_hand_card(next_draw_two.uid) == null:
		_fail("dying_cancel_resume alive=%s current=%d phase=%s" % [game_state.players[0].alive, game_state.current_player_id, game_state.current_phase])


## 验证弦奏跳过判定阶段后终止原 phaseJudgeBegin 续列，斗地主地主的飞扬不会越过阶段边界继续询问。
func _test_xianzou_skip_invalidates_feiyang_prompt() -> void:
	# 本场状态；0号玩家同时拥有武将技能弦奏与斗地主地主模式技能飞扬。
	var game_state: GameState = _install_state()
	# 弦奏重铸材料；梅花首次在本轮使用，满足判定阶段发动条件。
	var recast_card: CardInstance = _add_card(game_state.players[0], "sha", "club", 6, "hand")
	# 第一张保留手牌；与下一张共同满足飞扬原本的两张手牌费用条件，确保测试能识别错误询问。
	_add_card(game_state.players[0], "shan", "heart", 7, "hand")
	# 第二张保留手牌；弦奏重铸后玩家仍至少有两张手牌，飞扬条件不会因费用不足而自然消失。
	_add_card(game_state.players[0], "tao", "spade", 8, "hand")
	# 判定区延时锦囊；跳过判定后必须原样保留，使飞扬条件不会因判定区为空而自然消失。
	var delayed_card: CardInstance = _add_card(game_state.players[0], "lebu", "diamond", 9, "judgment")
	# 重铸补牌；保证弦奏完整完成实体移动与固定摸一张流程。
	_add_draw_card(game_state, "sha", "diamond", 10)
	# 正常摸牌阶段的第一张牌；取消摸牌阶段弦奏后应进入0号玩家手牌。
	_add_draw_card(game_state, "shan", "club", 11)
	# 正常摸牌阶段的第二张牌；与前一张共同保证阶段主体可以完成固定摸二张。
	_add_draw_card(game_state, "tao", "heart", 12)
	# 弦奏运行时实例；先安装以复现武将技能早于模式技能登记的正式顺序。
	var xianzou: SkillDefinition = _install_runtime_skill(0, "xianzou")
	# 飞扬运行时实例；后安装以保证它成为暂停的 phaseJudgeBegin 中尚未执行的下一处理器。
	var feiyang: SkillDefinition = _install_runtime_skill(0, "feiyang")
	if xianzou == null or feiyang == null:
		_fail("xianzou_feiyang_skill_missing")
		return
	_controller._start_turn(0)
	# 两个技能均符合费用与判定条件，持有人先选择弦奏，不能由安装顺序直接决定。
	var order_request: Dictionary = _local_choice_request.duplicate(true)
	# 选项只能来自当前座次和最高可用优先级，提交仍走完整动作协议。
	var order_context: Dictionary = order_request.get("context", {}) as Dictionary
	if order_context.get("kind", "") != "trigger_order" or order_context.get("control_options", []) != [{"id":"xianzou", "label":"弦奏"}, {"id":"feiyang", "label":"飞扬"}]:
		_fail("xianzou_feiyang_order=%s" % [order_context])
		return
	# 提交的顺序只选择下一项，不能消耗弦奏费用或直接跳过判定阶段。
	var order_action: PlayerAction = PlayerAction.new("choose_cards", 0)
	order_action.payload = {"request_id":order_request.request_id, "selected_control_id":"xianzou", "confirmed":true}
	if not _controller.submit_action(order_action):
		_fail("xianzou_feiyang_order_rejected")
		return
	# 判定阶段首个发动询问必须属于弦奏；选择重铸后由通用跳过端口终止本次Begin事件。
	var judgment_xianzou_request: Dictionary = _local_choice_request.duplicate(true)
	var judgment_xianzou_context: Dictionary = judgment_xianzou_request.get("context", {}) as Dictionary
	if str(judgment_xianzou_context.get("kind", "")) != "xianzou_recast" or str(judgment_xianzou_context.get("phase_name", "")) != "judgment":
		_fail("xianzou_judgment_prompt=%s" % [judgment_xianzou_context])
		return
	if not _submit_local_choice(judgment_xianzou_request, [recast_card.uid], true):
		return
	# 跳过后的下一项合法询问属于摸牌阶段弦奏；若出现飞扬，说明旧判定Begin续列越过了阶段边界。
	var draw_xianzou_request: Dictionary = _local_choice_request.duplicate(true)
	var draw_xianzou_context: Dictionary = draw_xianzou_request.get("context", {}) as Dictionary
	if str(draw_xianzou_context.get("kind", "")) != "xianzou_recast" or str(draw_xianzou_context.get("phase_name", "")) != "draw":
		_fail("stale_judgment_prompt_after_skip=%s" % [draw_xianzou_context])
		return
	if not _submit_local_choice(draw_xianzou_request, [], false):
		return
	# 摸牌阶段完成后应进入出牌阶段弦奏询问；取消后才建立正常chooseToUse窗口。
	var play_xianzou_request: Dictionary = _local_choice_request.duplicate(true)
	var play_xianzou_context: Dictionary = play_xianzou_request.get("context", {}) as Dictionary
	if str(play_xianzou_context.get("kind", "")) != "xianzou_recast" or str(play_xianzou_context.get("phase_name", "")) != "play":
		_fail("xianzou_play_prompt=%s" % [play_xianzou_context])
		return
	if not _submit_local_choice(play_xianzou_request, [], false):
		return
	if game_state.current_phase != "play" or _controller.has_pending_card_choice() or not _controller._has_active_play_choice() or not bool(game_state.players[0].skipped_phases.get("judgment", false)) or not game_state.players[0].judgment_area.has(delayed_card):
		_fail("xianzou_skip_flow_stalled phase=%s pending=%s skipped=%s" % [game_state.current_phase, _controller.has_pending_card_choice(), game_state.players[0].skipped_phases])


## 向指定玩家区域加入一张实体牌；测试只使用 hand 与 judgment 两种公开稳定区域。
func _add_card(player: PlayerState, definition_id: String, suit: String, rank: int, zone: String) -> CardInstance:
	# 新实体牌；所有权与区域在加入数组前完整写入，避免选择候选读取到默认牌堆状态。
	var card: CardInstance = CardInstance.new(definition_id, suit, rank)
	card.zone = zone
	card.owner_id = player.player_id
	if zone == "hand":
		player.hand.append(card)
	else:
		player.judgment_area.append(card)
	return card


## 向牌堆顶部加入一张实体牌；GameState 使用数组末尾作为牌堆顶。
func _add_draw_card(game_state: GameState, definition_id: String, suit: String, rank: int) -> CardInstance:
	# 新牌堆实体牌；公共牌堆没有所属玩家。
	var card: CardInstance = CardInstance.new(definition_id, suit, rank)
	card.zone = "draw_pile"
	card.owner_id = -1
	game_state.draw_pile.append(card)
	return card


## 提交当前本地请求的空选择；返回 false 表示权威运行时拒绝了取消动作。
func _submit_local_cancel(choice_request: Dictionary) -> bool:
	# 标准取消动作；空 UID 数组只能在请求 allow_cancel=true 时通过。
	var action: PlayerAction = PlayerAction.new("choose_cards", 0)
	action.payload = {"request_id":int(choice_request.get("request_id", -1)), "selected_card_uids":[]}
	if _controller.submit_action(action):
		return true
	_fail("cancel_rejected request=%d" % int(choice_request.get("request_id", -1)))
	return false


## 提交当前本地请求的显式选择结果；测试用卡牌UID与确认状态完整复用正式统一动作协议。
func _submit_local_choice(choice_request: Dictionary, selected_card_uids: Array[int], confirmed: bool) -> bool:
	# 标准选择动作；请求ID来自捕获的权威快照，不能使用后续窗口覆盖后的编号。
	var action: PlayerAction = PlayerAction.new("choose_cards", 0)
	action.payload = {"request_id":int(choice_request.get("request_id", -1)), "selected_card_uids":selected_card_uids.duplicate(), "confirmed":confirmed}
	if _controller.submit_action(action):
		return true
	_fail("choice_rejected request=%d" % int(choice_request.get("request_id", -1)))
	return false


## 为指定玩家安装一个真实技能实例；触发订阅与正式对局保持一致，便于复现武将技能和模式技能的登记顺序。
func _install_runtime_skill(player_id: int, skill_id: String) -> SkillDefinition:
	# 新技能实例；自动目录缺失时返回null并由调用场景输出稳定失败标签。
	var skill: SkillDefinition = GameDatabase.create_skill(skill_id)
	if skill == null:
		return null
	skill.bind(_controller, player_id)
	# 玩家当前技能表；同一角色可按正式安装顺序追加武将技能和模式技能。
	var player_skills: Dictionary = _controller.skill_instances_by_player.get(player_id, {}) as Dictionary
	player_skills[skill_id] = skill
	_controller.skill_instances_by_player[player_id] = player_skills
	skill.install()
	return skill


## 捕获属于0号本地玩家的统一选择请求；AI 请求不会覆盖等待断言的本地上下文。
func _on_card_choice_requested(choice_data: Dictionary) -> void:
	if int(choice_data.get("chooser_id", -1)) == 0:
		_local_choice_request = choice_data.duplicate(true)


## 累计回合开始时机的派发次数；计数表由调用方持有，回调只做自增，避免测试订阅改变规则顺序。
func _on_turn_start_timing(_event: RuleEvent, timing_name: String, counts: Dictionary) -> void:
	counts[timing_name] = int(counts.get(timing_name, 0)) + 1


## 同一窗口内以规则事件本身的角色身份判定归属。
func _record_turn_timing(event: RuleEvent, trace: Array[String]) -> void:
	trace.append("%d/%s" % [event.player_id, event.name])


## 输出稳定失败原因并以非0状态退出，便于命令行定位具体阶段恢复断言。
func _fail(reason: String) -> void:
	if _finished:
		return
	_finished = true
	printerr("PHASE_PROGRESSION_FAIL %s" % reason)
	get_tree().quit(1)
