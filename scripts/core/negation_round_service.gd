extends RefCounted

## 无懈响应轮次。统一维护本轮候选的发布、应答归属、失效回收与下一轮交接。

## 对局提供唯一的状态、事件与选择入口，服务与所属控制器同寿命。
var _host: MatchController


## 每个对局只绑定自己的宿主，切换对局由控制器清理原有运行时。
func _init(host: MatchController) -> void:
	_host = host


## 恢复无懈可击选择；延时锦囊回到原判定步骤，普通锦囊恢复当前目标效果。
func _continue_trick_negation_choice(context: Dictionary, selected_uids: Array[int]) -> void:
	_host.begin_response_choice(context, selected_uids, ["wuxie"], "negation")


## 把一张已经消费的无懈写入奇偶链并继续下一轮；空响应只推进当前询问游标。
func _continue_consumed_trick_negation(context: Dictionary, responder_id: int, final_negated: bool, counter_card: CardInstance) -> void:
	if counter_card != null:
		final_negated = not final_negated
		# 当前响应玩家；等待期间失效时仍保留回放事实，但日志安全回退到玩家编号。
		var responder: PlayerState = _host.state.get_player(responder_id)
		_host.add_log("%s使用【无懈可击】，当前锦囊%s。" % [responder.display_name if responder != null else "玩家%d" % responder_id, "被抵消" if final_negated else "恢复生效"])
	context["negated"] = final_negated
	if counter_card != null:
		# 成功响应后开启新一轮无懈询问；任何角色均可继续响应刚打出的【无懈可击】。
		context["response_index"] = 0
		_record_wuxie_chain_response(context, responder_id, counter_card)
	else:
		# 当前角色放弃响应；只推进本轮询问游标，不结束整条响应链。
		context["response_index"] = int(context.get("response_index", 0)) + 1
	# 后续链结果；存在下一名可响应者时会立即创建新请求，完整一轮无人响应才返回完成状态。
	var chain_result: Dictionary = _advance_trick_negation_chain(context)
	if bool(chain_result.get("pending", false)):
		return
	_finish_trick_negation_chain(context, bool(chain_result.get("negated", final_negated)))


## 记录一张实际打出的【无懈可击】并更新可回放的奇偶状态；该状态始终绑定原锦囊的当前目标。
func _record_wuxie_chain_response(context: Dictionary, responder_id: int, counter_card: CardInstance) -> void:
	# 已完成响应结果；每项只保存稳定玩家、实体牌和原锦囊信息，不持有可变对象引用。
	var response_results: Array = (context.get("wuxie_response_results", []) as Array).duplicate(true)
	# 本张无懈直接响应的对象；第一张响应原锦囊，后续无懈只响应上一张无懈，不重复累计到原锦囊。
	var responded_card_uid: int = int(context.get("parent_card_uid", -1)) if response_results.is_empty() else int((response_results.back() as Dictionary).get("card_uid", -1))
	response_results.append({"player_id":responder_id, "card_uid":counter_card.uid, "card_id":counter_card.definition_id, "respond_to":str(context.get("trick_id", "")) if response_results.is_empty() else "wuxie", "respond_to_card_uid":responded_card_uid})
	context["wuxie_response_results"] = response_results
	if response_results.size() == 1:
		_host.record_card_direct_response(int(context.get("parent_card_uid", -1)), responder_id)
	# 原锦囊定义；无懈身份观察通过其目标收益与当前奇偶结果判断本次响应的忠反方向。
	var response_subject_definition: Dictionary = GameDatabase.get_card(str(context.get("trick_id", "")))
	# 成功打出的无懈可击公开行为；仅在原使用者已有暴露且响应者不是目标本人时形成身份线索。
	_host.ai_coordinator.observe_card_response(_host.state.to_dict(-1, true), responder_id, GameDatabase.get_card(counter_card.definition_id), response_subject_definition, context, _host.local_human_player_id)
	# 同一公开响应行为同步给远端客户端；只下发公开结算方向，客户端本地重放以保持各自独立推断。
	_host._broadcast_identity_response(responder_id, counter_card.definition_id, str(context.get("trick_id", "")), context)
	# 当前无懈状态对象；按已有响应顺序重建，确保异步上下文与独立状态类使用同一奇偶规则。
	var wuxie_state: WuxieChainState = WuxieChainState.new(int(context.get("root_event_id", _host.state.current_event_id)))
	for response_variant: Variant in response_results:
		# 单次历史响应；重建时逐项翻转状态并保留原始可序列化字段。
		var response_result: Dictionary = response_variant as Dictionary
		wuxie_state.add_response(int(response_result.get("player_id", -1)), response_result)
	_host._record_runtime_event("WuxieChainState", "response", {"trick_id":str(context.get("trick_id", "")), "target_id":int(context.get("target_id", -1))}, wuxie_state.to_dict())


## 从当前游标继续询问无懈可击；返回 pending 表示等待选择，返回完成结果表示本轮所有角色均已放弃。
## 并行响应补充：正式对局会在同一轮为全部存活玩家登记请求，最先提交合法无懈的玩家取得本轮结算权。
func _advance_trick_negation_chain(context: Dictionary) -> Dictionary:
	if _host.state == null or _host.state.game_over:
		return {"pending":false, "negated":bool(context.get("negated", false))}
	if not _host._pending_negation_choices.is_empty():
		return {"pending":true, "negated":bool(context.get("negated", false))}
	# 无正式对局 ID 的规则测试无法等待真实输入；使用行动顺序作为同帧响应的稳定裁决顺序。
	if _host.state.match_id.is_empty():
		return _resolve_simultaneous_negation_synchronously(context)
	_begin_simultaneous_negation_round(context)
	return {"pending":not _host._pending_negation_choices.is_empty(), "negated":bool(context.get("negated", false))}


## 在无交互规则测试中同步完成无懈链；每轮仍检查全部存活角色，但同帧并列响应按固定行动顺序裁决。
func _resolve_simultaneous_negation_synchronously(context: Dictionary) -> Dictionary:
	# 同步签名保留给预演调用者；内部可以让出帧或等待技能，不会提前完成奇偶链。
	var resolution: RefCounted = preload("res://scripts/core/negation_preview_resolution_service.gd").new(_host)
	resolution.begin(context)
	return {"pending":not resolution.completed, "negated":resolution.negated if resolution.completed else bool(context.get("negated", false))}


## 返回是否仍有未完成无懈链；预演让出帧也视为等待，不仅检查真人选择。
func has_pending_trick_negation() -> bool:
	if not _host._pending_negation_choices.is_empty():
		return true
	for sequence: RuleStepSequence in _host._rule_sequences.values():
		if str(sequence.context.get("sequence_kind", "")) == "negation_preview" and not bool(sequence.context.get("completed", false)):
			return true
	return false


## 为一轮无懈可击同时登记全部存活玩家；候选按玩家分别保存，公共状态只公开统一高亮名单。
func _begin_simultaneous_negation_round(context: Dictionary) -> void:
	if _host.state == null or _host.state.game_over or not _host._pending_negation_choices.is_empty():
		return
	_host._negation_round_sequence += 1
	# 当前轮可序列化上下文；每个玩家请求取得独立副本，任何客户端都不能修改其他玩家候选。
	var round_context: Dictionary = context.duplicate(true)
	round_context["negation_round_id"] = _host._negation_round_sequence
	if not round_context.has("negation_parent_event_id"):
		round_context["negation_parent_event_id"] = _host.event_scheduler.get_current_event_id()
	if not round_context.has("resume_phase"):
		round_context["resume_phase"] = _host.state.current_phase
	# 本轮全部存活响应者；无论是否持有无懈都进入公共名单，避免高亮泄露私有手牌。
	var responder_ids: Array[int] = []
	for responder_id_variant: Variant in round_context.get("response_order_ids", []) as Array:
		# 当前响应者 ID；公共名单防御性去重并跳过死亡或离场角色。
		var responder_id: int = int(responder_id_variant)
		# 当前响应者状态；不存在或死亡时不创建已经无效的网络请求。
		var responder: PlayerState = _host.state.get_player(responder_id)
		if responder != null and responder.alive and not responder_ids.has(responder_id):
			responder_ids.append(responder_id)
	_host.state.current_phase = "choice"
	_host.state.simultaneous_response_display = {
		"kind":"trick_negation",
		"round_id":_host._negation_round_sequence,
		"responder_ids":responder_ids.duplicate(),
		"target_id":int(round_context.get("target_id", -1)),
		"trick_id":str(round_context.get("trick_id", "")),
	}
	# 公共高亮先于私有请求发布，界面不会在首个请求到达时短暂暴露单一行动者。
	_host._emit_state()
	for responder_id: int in responder_ids:
		_register_simultaneous_negation_choice(responder_id, round_context)
	if _host._pending_negation_choices.is_empty():
		# 本轮无人拥有合法无懈候选时直接结束询问；公共名单仍已统一发布，不会逐座位暴露跳过过程。
		_host.state.simultaneous_response_display.clear()
		_host.state.current_phase = str(round_context.get("resume_phase", "play"))
	_refresh_simultaneous_choice_snapshot()
	_host._emit_state()


## 为一名玩家登记本轮私有无懈请求；候选为空时只保留公共高亮，不创建阻塞窗口。
func _register_simultaneous_negation_choice(responder_id: int, round_context: Dictionary) -> void:
	# 当前响应者状态；登记前再次复核存活，避免创建无法提交的请求。
	var responder: PlayerState = _host.state.get_player(responder_id)
	if responder == null or not responder.alive:
		return
	# 当前响应者私有候选；其他观察者只能通过裁剪快照看到空候选。
	var candidates: Array[Dictionary] = _host._build_response_choice_candidates(responder, ["wuxie"])
	if candidates.is_empty():
		# 无候选玩家已经包含在公共高亮名单中，但不创建只能放弃的私有阻塞窗口。
		return
	# 当前玩家独立上下文；响应者、AI选择倾向与响应模式均由权威端写入。
	var response_context: Dictionary = round_context.duplicate(true)
	response_context["responder_id"] = responder_id
	response_context["response_patterns"] = ["wuxie"]
	response_context["ai_prefer_select"] = _should_auto_negate(responder, int(round_context.get("source_id", -1)), int(round_context.get("target_id", -1)), str(round_context.get("trick_id", "")), bool(round_context.get("negated", false)))
	# 当前目标角色；询问文字使用武将名，不把玩家昵称或 AI 前缀混入卡牌规则提示。
	var target: PlayerState = _host.state.get_player(int(round_context.get("target_id", -1)))
	# 当前目标武将名；异常状态下使用稳定通用描述。
	var target_name: String = _host._player_character_name(target) if target != null else "当前目标"
	# 当前询问文字；抵消状态决定本轮无懈将令原锦囊恢复还是无效。
	var prompt: String = "是否使用【无懈可击】令锦囊对%s的效果%s？" % [target_name, "恢复生效" if bool(round_context.get("negated", false)) else "无效"]
	# 当前选择事件；所有并行请求都挂在原锦囊 content 事件下，不形成按座次串行父子链。
	var choice_event: GameEvent = _host.event_scheduler.create_event("chooseToRespond", "choice", [], response_context, int(round_context.get("negation_parent_event_id", _host.event_scheduler.root_event_id)))
	choice_event.player_id = responder_id
	# 当前运行时请求；0至1张且允许取消，候选已经在登记前确认非空。
	var runtime_request: ChoiceRequest = ChoiceRequest.new(choice_event.event_id, responder_id, "respond", prompt)
	runtime_request.min_count = 0
	runtime_request.max_count = 1
	runtime_request.forced = false
	runtime_request.can_cancel = true
	runtime_request.base_context = response_context.duplicate(true)
	runtime_request.active_context = response_context.duplicate(true)
	for candidate: Dictionary in candidates:
		runtime_request.card_ids.append(int(candidate.get("uid", -1)))
	# 已登记请求；失败时终止临时事件，其他玩家请求仍可独立继续。
	var registered_request: ChoiceRequest = _host.event_scheduler.request_choice(runtime_request)
	if registered_request == null:
		choice_event.abort("negation_choice_registration_failed")
		return
	# 桌面兼容请求快照；保留 chooser_id 字段供现有卡牌选择组件直接复用。
	var choice_data: Dictionary = {
		"request_id":registered_request.request_id,
		"chooser_id":responder_id,
		"title":"响应询问",
		"prompt":prompt,
		"candidates":candidates.duplicate(true),
		"min_select":0,
		"max_select":1,
		"allow_cancel":true,
		"resume_phase":str(round_context.get("resume_phase", "play")),
		"context":response_context.duplicate(true),
		"deferred":true,
		"runtime_event_id":choice_event.event_id,
		"runtime_request_id":registered_request.request_id,
	}
	_host._pending_negation_choices[registered_request.request_id] = choice_data
	_host._publish_card_choice_request(choice_data, true)
	if _host.ai_coordinator.is_ai_controlled(responder_id):
		# 关闭流程节奏的规则测试仍立即启动 AI 等待；正式对局由延时提示发布回调统一启动。
		if _host.game_flow_pacer == null or _host.game_flow_interval_seconds <= 0.0:
			_run_simultaneous_negation_ai_after_delay(registered_request.request_id, responder_id, _host._negation_round_sequence)


## 等待统一 AI 响应延迟后提交本轮决定；所有 AI 计时器并行启动，先到达的合法无懈立即获胜。
func _run_simultaneous_negation_ai_after_delay(request_id: int, responder_id: int, round_id: int) -> void:
	# 并行无懈计时器同样服从对局暂停；暂停不会改变恢复后的先到先结算语义。
	_host._schedule_ai_response(_resolve_simultaneous_negation_ai.bind(request_id, responder_id, round_id))


## 计时只表示允许尝试提交；先核对原请求及控制权，过期任务不能接管新窗口。
func _resolve_simultaneous_negation_ai(request_id: int, responder_id: int, round_id: int) -> void:
	if _host.state == null or _host.state.game_over or round_id != _host._negation_round_sequence or not _host._pending_negation_choices.has(request_id):
		return
	if _host.is_gameplay_paused():
		# 暂停恰好覆盖计时器到期时重新等待同一请求；否则AI请求会永久残留并把无懈链卡在询问阶段。
		_run_simultaneous_negation_ai_after_delay(request_id, responder_id, round_id)
		return
	# 当前 AI 私有请求；只读副本用于生成合法动作，不允许策略修改权威候选。
	var choice_data: Dictionary = (_host._pending_negation_choices.get(request_id, {}) as Dictionary).duplicate(true)
	if int(choice_data.get("chooser_id", -1)) != responder_id or not _host.ai_coordinator.is_ai_controlled(responder_id):
		return
	# 当前运行时请求；字段与登记时的稳定 ID 完全一致，迟到结果无法命中新轮。
	var runtime_request: ChoiceRequest = ChoiceRequest.new(int(choice_data.get("runtime_event_id", -1)), responder_id, "respond", str(choice_data.get("prompt", "")))
	runtime_request.request_id = request_id
	runtime_request.min_count = 0
	runtime_request.max_count = 1
	runtime_request.can_cancel = true
	# 当前合法动作；空选择与每张候选分别通过相同权威提交入口。
	var legal_actions: Array[Dictionary] = _host._build_card_choice_actions(choice_data)
	# 当前 AI 完整快照；策略只读并按上下文中的收益倾向决定是否响应。
	var full_snapshot: Dictionary = _host.state.to_dict(responder_id, true)
	# 当前 AI 响应；空返回使用明确放弃作为保守结果。
	var ai_response: ChoiceResponse = _host.ai_coordinator.request_choice(responder_id, full_snapshot, runtime_request, choice_data, legal_actions, _host.get_ai_hand_pressure(responder_id))
	# 当前标准动作；即使放弃也携带同一请求 ID 进入权威校验。
	var action: PlayerAction = PlayerAction.new("choose_cards", responder_id)
	action.payload = {"request_id":request_id, "event_id":int(choice_data.get("runtime_event_id", -1)), "selected_card_uids":ai_response.card_ids.duplicate() if ai_response != null else []}
	_host._submit_ai_action(action)


## 校验并提交一名玩家在同时无懈轮次中的响应；成功出牌后原子关闭同轮其他请求。
func _submit_simultaneous_negation_choice(action: PlayerAction) -> bool:
	# 当前请求 ID；必须仍属于正在等待的同一无懈轮次。
	var request_id: int = int(action.payload.get("request_id", -1))
	if not _host._pending_negation_choices.has(request_id):
		return _host._reject("无懈可击响应请求已经失效。")
	# 当前私有请求；提交者、候选和事件 ID 都从权威副本复核。
	var choice_data: Dictionary = (_host._pending_negation_choices.get(request_id, {}) as Dictionary).duplicate(true)
	if action.actor_id != int(choice_data.get("chooser_id", -1)):
		return _host._reject("该无懈可击请求不属于当前玩家。")
	if action.payload.has("event_id") and int(action.payload.get("event_id", -1)) != int(choice_data.get("runtime_event_id", -2)):
		return _host._reject("无懈可击响应所属事件已经失效。")
	# 本次选择 UID；无懈请求最多选择一张，空数组表示明确放弃。
	var selected_uids: Array[int] = _host._int_array(action.payload.get("selected_card_uids", []) as Array)
	if selected_uids.size() > 1:
		return _host._reject("无懈可击响应最多选择一张牌。")
	# 当前合法候选 UID；只来源于该响应者收到的私有请求。
	var candidate_uids: Array[int] = []
	for candidate_variant: Variant in choice_data.get("candidates", []) as Array:
		candidate_uids.append(int((candidate_variant as Dictionary).get("uid", -1)))
	if not selected_uids.is_empty() and not candidate_uids.has(selected_uids[0]):
		return _host._reject("选择中包含不属于本次无懈询问的牌。")
	# 当前运行时响应；先解决本请求 token，具体链状态更新完成后再统一排空事件树。
	var runtime_response: ChoiceResponse = ChoiceResponse.new(request_id, int(choice_data.get("runtime_event_id", -1)), action.actor_id, not selected_uids.is_empty())
	runtime_response.card_ids = selected_uids.duplicate()
	runtime_response.client_sequence = action.client_sequence
	runtime_response.source = "ai" if _host.ai_coordinator.is_ai_controlled(action.actor_id) else ("network" if _host.network_gateway.mode != NetworkGateway.Mode.OFFLINE else "local")
	if not _host.event_scheduler.submit_choice(runtime_response, true):
		return _host._reject("事件运行时拒绝了已过期的无懈响应。")
	_host._cancel_paced_response_prompt(request_id)
	_host._pending_negation_choices.erase(request_id)
	_host.state.action_sequence += 1
	# 当前轮共享上下文；所有请求都持有相同初始链状态，首个合法响应成为唯一写入者。
	var context: Dictionary = (choice_data.get("context", {}) as Dictionary).duplicate(true)
	if not selected_uids.is_empty():
		_close_remaining_simultaneous_negation_choices()
		_host.state.simultaneous_response_display.clear()
		_host.state.current_choice_request.clear()
		context["responder_id"] = action.actor_id
		context["equipment_material_uids"] = _host._int_array(action.payload.get("material_card_uids", []))
		_host.begin_response_choice(context, selected_uids, ["wuxie"], "simultaneous")
		_host.event_scheduler.drain()
		_host._emit_state()
		return true
	if not _host._pending_negation_choices.is_empty():
		_refresh_simultaneous_choice_snapshot()
		_host.event_scheduler.drain()
		_host._emit_state()
		_publish_next_control_all_negation_choice()
		return true
	# 本轮最后一名响应者明确放弃；此时没有失效实体需要重试，应直接以当前奇偶结果结束无懈链。
	if selected_uids.is_empty():
		_finish_simultaneous_negation_submission(context)
		return true
	# 已选择实体在消费时失效；同轮请求已经关闭时重新建立完整一轮，避免一次失败提交错误结束无懈链。
	var retry_chain_result: Dictionary = _advance_trick_negation_chain(context)
	if not bool(retry_chain_result.get("pending", false)):
		_finish_simultaneous_negation_submission(context)
	else:
		_host.event_scheduler.drain()
		_host._emit_state()
	return true


## 写入一张已经取得本轮结算权的无懈并开启下一轮；完整一轮无人响应时才恢复原锦囊。
func _continue_consumed_simultaneous_negation(context: Dictionary, responder_id: int, counter_card: CardInstance) -> void:
	context["negated"] = not bool(context.get("negated", false))
	_record_wuxie_chain_response(context, responder_id, counter_card)
	# 获胜响应者；等待期间离场时仍保留已经成立的响应事实，日志使用稳定玩家编号回退。
	var responder: PlayerState = _host.state.get_player(responder_id)
	_host.add_log("%s使用【无懈可击】，当前锦囊%s。" % [responder.display_name if responder != null else "玩家%d" % responder_id, "被抵消" if bool(context.get("negated", false)) else "恢复生效"])
	# 成功响应立即开启下一轮，允许任意玩家继续反无懈；新请求登记后再恢复调度栈。
	var chain_result: Dictionary = _advance_trick_negation_chain(context)
	if not bool(chain_result.get("pending", false)):
		_finish_simultaneous_negation_submission(context)
		return
	_host.event_scheduler.drain()
	_host._emit_state()


## 完成一条不再等待下一轮的同时无懈链，并恢复原卡牌、判定或出牌阶段的唯一后续流程。
func _finish_simultaneous_negation_submission(context: Dictionary) -> void:
	_host.state.simultaneous_response_display.clear()
	_host.state.current_choice_request.clear()
	_host.state.current_phase = str(context.get("resume_phase", "play"))
	_finish_trick_negation_chain(context, bool(context.get("negated", false)))
	_host._resume_settlement_pipeline()
	_host.event_scheduler.drain()
	# 原父牌尚可能有后续目标；响应层只结束自己的内容，出牌窗口由统一空闲出口恢复。
	_host._emit_state()
	if not _host.state.game_over and _host.state.current_phase == "play" and _host.ai_coordinator.is_ai_controlled(_host.state.current_player_id) and not _host.has_pending_card_choice():
		_host._schedule_ai_action()


## 以系统放弃响应关闭本轮剩余请求；请求历史保留取消结果，但不会再次进入链恢复分支。
func _close_remaining_simultaneous_negation_choices() -> void:
	# 待关闭请求 ID 副本；提交运行时响应会修改原字典，因此不能直接遍历键视图。
	var remaining_request_ids: Array = _host._pending_negation_choices.keys().duplicate()
	for request_id_variant: Variant in remaining_request_ids:
		# 当前剩余请求 ID；可能已被更早的同步回调移除，提交前再次复核。
		var request_id: int = int(request_id_variant)
		if not _host._pending_negation_choices.has(request_id):
			continue
		# 当前剩余请求；系统只提交空选择并释放 token，不消费任何实体牌。
		var choice_data: Dictionary = _host._pending_negation_choices.get(request_id, {}) as Dictionary
		# 当前系统响应；actor 与 event 必须保持原请求归属才能通过运行时校验。
		var response: ChoiceResponse = ChoiceResponse.new(request_id, int(choice_data.get("runtime_event_id", -1)), int(choice_data.get("chooser_id", -1)), false)
		response.source = "system"
		_host.event_scheduler.submit_choice(response, true)
		_host._cancel_paced_response_prompt(request_id)
		_host._pending_negation_choices.erase(request_id)


## 把本地玩家仍活动的并行请求写入单请求兼容快照；其他玩家候选继续只通过各自网络请求传递。
func _refresh_simultaneous_choice_snapshot() -> void:
	if _host.state == null:
		return
	_host.state.current_choice_request.clear()
	for choice_variant: Variant in _host._pending_negation_choices.values():
		# 当前私有请求；桌面兼容快照只选择本地玩家本人，避免最后登记的 AI 请求覆盖本地手牌交互。
		var choice_data: Dictionary = choice_variant as Dictionary
		if int(choice_data.get("chooser_id", -1)) != _host.local_human_player_id:
			continue
		# 当前候选 UID；快照继续使用 ChoiceRequest 的 card_ids 字段，不复制完整牌面对象。
		var card_ids: Array[int] = []
		for candidate_variant: Variant in choice_data.get("candidates", []) as Array:
			card_ids.append(int((candidate_variant as Dictionary).get("uid", -1)))
		_host.state.current_choice_request = {
			"request_id":int(choice_data.get("request_id", -1)),
			"event_id":int(choice_data.get("runtime_event_id", -1)),
			"actor_id":_host.local_human_player_id,
			"choice_type":"respond",
			"prompt":str(choice_data.get("prompt", "")),
			"card_ids":card_ids,
			"selected_card_ids":[],
			"base_context":choice_data.get("context", {}) as Dictionary,
			"active_context":choice_data.get("context", {}) as Dictionary,
		}


## 返回指定观察者本人仍在等待提交的全部请求 ID；普通兼容选择与同时无懈共用一个稳定清单。
## 联机客户端按“本人当前请求”解释快照字段，而单槽位 current_choice_request 只能表达一条请求：
## 并行无懈同时为多名玩家登记请求时，其他玩家的请求编号会覆盖该槽位，客户端据此对账就会把
## 自己仍在等待的无懈窗口误判为已失效并清空，表现为询问一闪而过后既不能使用也无法放弃。
## 因此这里按观察者投射本人请求清单，使界面只在权威端确实不再等待该请求时才关闭窗口。
func _get_pending_choice_request_ids(viewer_id: int) -> Array[int]:
	# 待办请求 ID 清单；只包含该观察者自己的请求，其他玩家的私有请求不进入本快照。
	var request_ids: Array[int] = []
	if viewer_id < 0:
		return request_ids
	# 普通兼容选择；单槽位权威副本只属于其实际选择者，其他观察者继续只读观察。
	if not _host._pending_card_choice.is_empty() and int(_host._pending_card_choice.get("chooser_id", -1)) == viewer_id:
		request_ids.append(int(_host._pending_card_choice.get("request_id", -1)))
	# 同时无懈响应；同一轮可以为全部存活玩家并行登记，必须逐条比对本人才不会漏掉仍在等待的窗口。
	for choice_variant: Variant in _host._pending_negation_choices.values():
		# 当前私有请求；响应者不属于本观察者时不属于其待办清单。
		var choice_data: Dictionary = choice_variant as Dictionary
		if int(choice_data.get("chooser_id", -1)) == viewer_id:
			request_ids.append(int(choice_data.get("request_id", -1)))
	return request_ids


## 离线全角色控制中发布下一名仍待操作角色的无懈请求；普通离线与联机仍保持原并行发布语义。
func _publish_next_control_all_negation_choice() -> void:
	# LAN 的不同连接仍并行作答；同一操控者负责的两个 actor 按当前视角依次发布。
	if _host._is_lan_authority_session():
		for choice_variant: Variant in _host._pending_negation_choices.values():
			# 尚待作答的请求；只重发属于操控者双角色集合的当前窗口。
			var delegated_choice: Dictionary = choice_variant as Dictionary
			# 该请求真正的输入提供者；普通独立玩家不受代理窗口重发影响。
			var submitter_id: int = _host._resolve_turn_input_submitter(int(delegated_choice.get("chooser_id", -1)))
			if not _host._get_controlled_actor_ids_for_controller(submitter_id).is_empty() and _host._is_delegated_choice_current_operator(delegated_choice):
				_host._publish_card_choice_request(delegated_choice, false)
		return
	if not _host._control_all_characters_enabled or _host._pending_negation_choices.is_empty():
		return
	for choice_variant: Variant in _host._pending_negation_choices.values():
		var choice_data: Dictionary = choice_variant as Dictionary
		if int(choice_data.get("chooser_id", -1)) != _host.local_human_player_id:
			continue
		_host.card_choice_requested.emit(choice_data.duplicate(true))
		return


## 完成异步无懈链并恢复原目标；被抵消时只跳过当前目标，未抵消时从同一目标的效果入口继续。
func _finish_trick_negation_chain(context: Dictionary, final_negated: bool) -> void:
	if context.has("rule_negation_sequence_id"):
		# 原规则内容结果槽；链结束只交回最终奇偶，父步骤负责继续效果。
		var sequence: RuleStepSequence = _host._rule_sequences.get(int(context.rule_negation_sequence_id)) as RuleStepSequence
		if sequence != null:
			sequence.context["negated"] = final_negated
		return
	if context.has("judgment_area_sequence_id"):
		# 原判定阶段结果槽；链完成只归还结果，不提前执行延时牌定义。
		var sequence: RuleStepSequence = _host._rule_sequences.get(int(context.judgment_area_sequence_id)) as RuleStepSequence
		if sequence != null:
			sequence.context.negated = final_negated
		return
	# 原锦囊 UID；选择等待期间必须仍位于处理区。
	var parent_card_uid: int = int(context.get("parent_card_uid", -1))
	# 原锦囊实体；等待期间已经离开处理区时禁止恢复旧效果。
	var parent_card: CardInstance = _host._find_processing_card(parent_card_uid)
	if parent_card == null:
		return
	if final_negated:
		_host._emit_rule_timing("eventNeutralized", int(context.get("target_id", -1)), int(context.get("source_id", -1)), int(context.get("target_id", -1)), {"card_uid":parent_card_uid, "card_id":parent_card.definition_id, "negated":true})
		# 当前锦囊源码；需要避免重复无效目标的牌自行声明是否记录本回合AI记忆。
		var negated_definition: CardDefinition = GameDatabase.get_card_definition(parent_card.definition_id)
		if negated_definition != null and negated_definition.records_failed_ai_target_when_negated():
			_host.record_failed_card_target(int(context.get("source_id", -1)), parent_card.definition_id, int(context.get("target_id", -1)))
	if bool(context.get("delayed_judgment", false)):
		_host._resolve_delayed_judgment_card(int(context.get("target_id", -1)), parent_card, final_negated)
		return
	if _host.effect_resolver.continue_negation(context, final_negated):
		return
	if final_negated:
		_host._complete_active_card_target(parent_card_uid)
		return
	# 恢复键；效果执行器重新查询无懈可击时读取 false 并直接继续当前目标。
	var source_id: int = int(context.get("source_id", -1))
	var target_id: int = int(context.get("target_id", -1))
	var trick_id: String = str(context.get("trick_id", parent_card.definition_id))
	var resume_key: String = _negation_resume_key(parent_card_uid, source_id, target_id, trick_id)
	_host._negation_resume_results[resume_key] = false
	# 普通锦囊重新进入当前目标效果；延时锦囊无使用者时直接结束本次处理，避免重新放置同一判定牌。
	if source_id < 0:
		_host._finalize_processing_card(parent_card_uid)
		return
	_host._resume_active_card_target(parent_card_uid)


## 处理普通锦囊的【无懈可击】响应链；附加上下文用于阶段型锦囊在异步响应后回到原步骤。
func resolve_trick_negation(source_id: int, target_id: int, trick_id: String, continuation_context: Dictionary = {}) -> bool:
	if _host.state == null or _host.state.game_over:
		return false
	# 附加上下文指定的原锦囊 UID；五谷展示牌等处理区附属牌存在时必须优先使用稳定 UID 定位父牌。
	var parent_card_uid_hint: int = int(continuation_context.get("parent_card_uid", -1))
	# 当前被响应锦囊；普通锦囊和延时锦囊结算时都位于公共处理区。
	var parent_card: CardInstance = _host._find_processing_card(parent_card_uid_hint) if parent_card_uid_hint >= 0 else _find_processing_card_by_definition(trick_id)
	# 当前锦囊目标是否被直击；其本人不进入无懈名单，但其他角色仍可对该锦囊正常使用无懈。
	var target_response_blocked: bool = parent_card != null and _host.is_card_target_direct_hit(parent_card.uid, target_id)
	# 恢复结果键；本地玩家提交后重新进入效果执行器时只读取一次，避免再次弹出同一询问。
	var resume_key: String = _negation_resume_key(parent_card.uid if parent_card != null else -1, source_id, target_id, trick_id)
	if _host._negation_resume_results.has(resume_key):
		var resumed_negated: bool = bool(_host._negation_resume_results[resume_key])
		_host._negation_resume_results.erase(resume_key)
		return resumed_negated
	# 当前抵消状态；每使用一张【无懈可击】翻转一次，最终为 true 表示原锦囊被抵消。
	var negated: bool = false
	# 本次目标独立的响应顺序；无名杀在每个 useCardToBegin 目标事件上分别建立无懈链，多目标牌不会共享一次抵消结果。
	var response_order_ids: Array[int] = []
	for player: PlayerState in _host._get_alive_players_in_action_order(_host.state.current_player_id):
		if target_response_blocked and player.player_id == target_id:
			continue
		response_order_ids.append(player.player_id)
	# 无懈响应上下文；全部字段可序列化，异步选择后能够从准确响应者与目标继续。
	var negate_context: Dictionary = {
		"kind":"trick_negation",
		"parent_card_uid":parent_card.uid if parent_card != null else -1,
		"source_id":source_id,
		"target_id":target_id,
		"trick_id":trick_id,
		"negated":negated,
		"response_order_ids":response_order_ids,
		"response_index":0,
		"wuxie_response_results":[],
		"root_event_id":_host.state.current_event_id,
		# 动作类别显式声明为“使用”：【无懈可击】只有“使用”一种合法动作，不是“打出”也不是“弃置”。
		"response_action":_host.CARD_ACTION_USE,
	}
	for context_key_variant: Variant in continuation_context.keys():
		# 附加上下文字段名；仅复制可序列化阶段信息，不覆盖当前无懈响应的核心归属字段。
		var context_key: String = str(context_key_variant)
		if not negate_context.has(context_key):
			negate_context[context_key] = continuation_context[context_key_variant]
	# 链推进结果；正式对局通常在首个可响应角色处暂停，无人持有无懈时同步返回未抵消。
	var chain_result: Dictionary = _advance_trick_negation_chain(negate_context)
	return bool(chain_result.get("negated", false))


## 构造无懈可击恢复键；所有字段均为可序列化值，支持同名牌对不同目标分别结算。
func _negation_resume_key(parent_card_uid: int, source_id: int, target_id: int, trick_id: String) -> String:
	return "%d:%d:%d:%s" % [parent_card_uid, source_id, target_id, trick_id]


## 按定义 ID 查找处理区中的原锦囊；同一同步结算栈只会有一张对应父牌。
func _find_processing_card_by_definition(definition_id: String) -> CardInstance:
	for processing_card: CardInstance in _host.state.processing_area:
		if processing_card.definition_id == definition_id:
			return processing_card
	return null


## 基础无懈可击策略；根据身份关系和锦囊收益方向决定是否自动响应。
func _should_auto_negate(responder: PlayerState, source_id: int, target_id: int, trick_id: String, currently_negated: bool) -> bool:
	if _host.ai_coordinator != null and _host.ai_coordinator.is_ai_controlled(responder.player_id):
		# 无名杀式无懈评估上下文；奇偶状态、来源、目标与锦囊 ID 均由权威规则层提供。
		var negation_context: Dictionary = {"source_id":source_id, "target_id":target_id, "trick_id":trick_id, "negated":currently_negated}
		return _host.ai_coordinator.should_negate(responder.player_id, _host.state.to_dict(responder.player_id, true), negation_context)
	# 响应者对目标的阵营态度；正值为友方，负值为敌方。
	var target_attitude: int = _host._identity_attitude(responder.identity, _host.state.get_player(target_id).identity if _host.state.get_player(target_id) != null else "")
	# 该锦囊对目标是否通常有利；收益方向由对应卡牌文件声明，新增锦囊无需修改白名单。
	var beneficial: bool = bool(GameDatabase.get_card(trick_id).get("ai_beneficial", false))
	if not currently_negated:
		return (beneficial and target_attitude < 0) or (not beneficial and target_attitude > 0)
	# 反无懈旨在恢复对友方的有利效果或恢复对敌方的有害效果。
	return (beneficial and target_attitude > 0) or (not beneficial and target_attitude < 0)
