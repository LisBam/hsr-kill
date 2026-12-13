extends RefCounted

## 构造和发布选择请求，选择身份由事件调度器分配，界面和 AI 共享候选协议。

## 权威对局，复用唯一事件栈、状态及选择协议。
var _host: MatchController


## 只在控制器创建时绑定，所有按局数据仍使用当前对局的生命周期。
func _init(host: MatchController) -> void:
	_host = host


## 创建统一选择请求；默认用于选牌，包装接口可通过上下文切换为选目标或牌目标组合。
func request_card_choice(chooser_id: int, title: String, prompt: String, candidates: Array[Dictionary], min_select: int, max_select: int, allow_cancel: bool, context: Dictionary) -> Array[int]:
	if _host.state == null or _host.state.game_over or not _host._pending_card_choice.is_empty() or not _host._pending_negation_choices.is_empty():
		return []
	# 当前选择者；死亡角色始终不能建立请求，离场角色仅可继续明确标记为离场技的自身选择。
	var choice_player: PlayerState = _host.state.get_player(chooser_id)
	var allow_out_of_game_chooser: bool = bool(context.get("allow_out_of_game_chooser", false))
	if choice_player == null or not choice_player.alive or (choice_player.out_of_game and not allow_out_of_game_chooser):
		return []
	_host._resolved_card_choice_uids.clear()
	_host._resolved_target_choice_ids.clear()
	_host._resolved_equipment_material_uids.clear()
	_host._resolved_control_choice_id = ""
	_host._resolved_response_skill_id = ""
	# 选择事件名称；响应、弃牌和普通选牌使用稳定名称，调用方可通过 choice_event_name 指定其他已实现选择类型。
	var choice_type: String = str(context.get("choice_type_override", "card"))
	# 默认选择事件名称；目标与组合选择使用各自标准名称，普通请求使用 chooseCard。
	var default_choice_event_name: String = "chooseTarget" if choice_type in ["target", "target_control"] else ("chooseCardTarget" if choice_type == "card_target" else ("chooseToMove" if choice_type == "arrange" else "chooseCard"))
	# 最终选择事件名称；内容可显式覆盖为目录中已经实现的其他选择事件。
	var choice_event_name: String = str(context.get("choice_event_name", default_choice_event_name))
	# 选择用途稳定标识；用于恢复具体卡牌、装备、阶段或技能步骤。
	var choice_kind: String = str(context.get("kind", ""))
	if choice_type == "card" and (not (context.get("response_patterns", []) as Array).is_empty() or choice_kind == "trick_negation"):
		choice_type = "respond"
		choice_event_name = "chooseToRespond"
	elif choice_type == "card" and choice_kind == "discard_phase":
		choice_type = "discard"
		choice_event_name = "chooseToDiscard"
	# 目标候选；target 与 card_target 请求只传递稳定玩家 ID，不向客户端暴露 PlayerState 引用。
	var choice_target_ids: Array[int] = []
	for target_id: int in _host._int_array(context.get("choice_target_ids", []) as Array):
		# 当前目标候选；统一入口只公开仍存活且在场的角色，具体技能仍可继续收紧目标条件。
		var choice_target: PlayerState = _host.state.get_player(target_id)
		if choice_target != null and choice_target.alive and not choice_target.out_of_game and not choice_target_ids.has(target_id):
			choice_target_ids.append(target_id)
	# 卡牌维度范围；普通选牌沿用函数参数，组合选择可通过上下文独立配置。
	var minimum_card_count: int = int(context.get("min_card_select", 0 if choice_type in ["target", "target_control", "control", "bool"] else min_select))
	# 卡牌维度上限；始终不小于下限，避免异常技能参数创建无法完成的请求。
	var maximum_card_count: int = maxi(int(context.get("max_card_select", 0 if choice_type in ["target", "target_control", "control", "bool"] else max_select)), minimum_card_count)
	# 目标维度范围；纯选目标默认沿用函数参数，组合选择默认要求0名目标并由包装接口显式填写。
	var minimum_target_count: int = int(context.get("min_target_select", min_select if choice_type == "target" else 0))
	# 目标维度上限；始终不小于下限。
	var maximum_target_count: int = maxi(int(context.get("max_target_select", max_select if choice_type == "target" else minimum_target_count)), minimum_target_count)
	# 选择前时机只在目录确实存在对应 Before 名称时派发；普通 chooseCard 当前只有 Begin 时机。
	var choice_before_name: String = "%sBefore" % choice_event_name
	if RuleTimingCatalog.has_timing(choice_before_name):
		var choice_before_event: RuleEvent = _host._emit_rule_timing(choice_before_name, chooser_id, chooser_id, -1, {"choice_type":choice_type, "kind":choice_kind, "min_count":min_select, "max_count":max_select})
		if choice_before_event != null and (choice_before_event.cancelled or choice_before_event.neutralized):
			return []
	# 所有已登记选择类型的 Begin 时机在创建权威请求前触发；取消时不会产生无法提交的界面窗口。
	var choice_begin_name: String = "%sBegin" % choice_event_name
	if RuleTimingCatalog.has_timing(choice_begin_name):
		var choice_begin_event: RuleEvent = _host._emit_rule_timing(choice_begin_name, chooser_id, chooser_id, -1, {"choice_type":choice_type, "kind":choice_kind, "min_count":min_select, "max_count":max_select})
		if choice_begin_event != null and (choice_begin_event.cancelled or choice_begin_event.neutralized):
			return []
	# 请求创建前的规则阶段；选择提交后必须恢复，避免把响应窗口误当作新的回合阶段。
	var resume_phase: String = _host.state.current_phase
	# 候选只读副本；UI 和 AI 只能看到请求明确公开的牌面，不能取得 CardInstance 引用。
	var serialized_candidates: Array[Dictionary] = []
	for candidate: Dictionary in candidates:
		serialized_candidates.append(candidate.duplicate(true))
	# 文字选项只读副本；每项仅保留稳定 ID 与显示标签，不允许脚本对象或回调进入选择协议。
	var serialized_control_options: Array[Dictionary] = []
	for option_variant: Variant in context.get("control_options", []) as Array:
		# 当前文字选项；空 ID、空标签和重复 ID 均不进入权威候选。
		var option: Dictionary = option_variant as Dictionary
		var option_id: String = str(option.get("id", ""))
		var option_label: String = str(option.get("label", ""))
		if option_id.is_empty() or option_label.is_empty():
			continue
		var duplicate_option: bool = false
		for existing_option: Dictionary in serialized_control_options:
			if str(existing_option.get("id", "")) == option_id:
				duplicate_option = true
				break
		if not duplicate_option:
			serialized_control_options.append({"id":option_id, "label":option_label})
	# 未注册 AI 的正式对局角色等待本地或网络动作；无 match_id 的纯规则测试使用标准放弃动作避免悬停。
	var interactive_human: bool = not _host.ai_coordinator.is_ai_controlled(chooser_id) and _host.local_human_player_id >= 0 and not _host.state.match_id.is_empty()
	# 当前选择者是否由内置 AI 控制；AI 选择同样异步等待，避免响应牌和效果选牌绕过可调节的响应节奏。
	# 无 match_id 的纯规则状态不属于正在运行的对局，继续同步调用策略以保持测试与服务端预演确定性。
	var ai_controlled_chooser: bool = _host.ai_coordinator.is_ai_controlled(chooser_id) and not _host.state.match_id.is_empty()
	_host._pending_card_choice = {
		"request_id":-1,
		"chooser_id":chooser_id,
		"title":title,
		"prompt":prompt,
		"candidates":serialized_candidates,
		"choice_type":choice_type,
		"target_ids":choice_target_ids.duplicate(),
		"control_options":serialized_control_options.duplicate(true),
		"min_select":maxi(min_select, 0),
		"max_select":maxi(max_select, min_select),
		"min_card_select":maxi(minimum_card_count, 0),
		"max_card_select":maxi(maximum_card_count, minimum_card_count),
		"min_target_select":maxi(minimum_target_count, 0),
		"max_target_select":maxi(maximum_target_count, minimum_target_count),
		"allow_cancel":allow_cancel,
		# 自由控制项标记；只有选项无法预先枚举的窗口请求为真，提交阶段据此切换校验分支。
		"allow_free_control_id":bool(context.get("allow_free_control_id", false)),
		"resume_phase":resume_phase,
		"context":context.duplicate(true),
		"choice_event_name":choice_event_name,
		"deferred":interactive_human or ai_controlled_chooser,
	}
	# 请求结构自检；没有任何标准合法动作的请求无法由玩家、AI或网络完成，必须在注册暂停令牌前安全拒绝。
	# allow_cancel=true 时 _build_card_choice_actions 必含取消动作，即使 candidates 为空（火攻同花色、铁壁无【闪】等隐私询问）也不得在此跳过。【无懈可击】并行登记不走本入口，仍可空候选不建阻塞窗口。
	if _host._build_card_choice_actions(_host._pending_card_choice).is_empty():
		if allow_cancel:
			# 防御分支：未来枚举若遗漏取消动作，仍强制可取消并继续登记，避免私密空候选被静默吞掉。
			_host._pending_card_choice["allow_cancel"] = true
		else:
			var invalid_choice_kind: String = str((_host._pending_card_choice.get("context", {}) as Dictionary).get("kind", "unknown"))
			_host._pending_card_choice.clear()
			_host._reject("选择请求没有合法结果，已跳过以避免流程停滞：%s。" % invalid_choice_kind)
			return []
	# 独立选择事件；控制器的兼容恢复分支继续执行具体效果，EventScheduler 负责请求身份和旧响应失效。
	# 选择父事件；规则效果内创建的响应必须挂到当前 content 子事件，阶段级选择则回退到长期根事件。
	var choice_parent_event_id: int = _host.event_scheduler.get_current_event_id()
	if choice_parent_event_id < 0:
		# 调度器才是活动树的权威来源；重置后旧控制器摘要ID不能作为新请求父节点。
		choice_parent_event_id = _host.event_scheduler.root_event_id
	# 调用方请求的稳定父事件；连续选择可复用原卡牌时机，避免把后续选择挂到已经解决的上一条选择事件。
	var requested_choice_parent_event_id: int = int(context.get("choice_parent_event_id", -1))
	# 被请求父事件的只读摘要；只有尚未终结的事件才能继续接收子选择，过期值安全回退当前事件。
	var requested_parent_event_snapshot: Dictionary = _host.event_scheduler.get_event_snapshot(requested_choice_parent_event_id)
	if requested_choice_parent_event_id >= 0 and not requested_parent_event_snapshot.is_empty() and not bool(requested_parent_event_snapshot.get("finalized", true)):
		choice_parent_event_id = requested_choice_parent_event_id
	# 独立选择事件；控制器恢复分支执行具体结果，EventScheduler 负责父子阻塞、请求身份和旧响应失效。
	var choice_event: GameEvent = _host.event_scheduler.create_event(choice_event_name, "choice", [], context, choice_parent_event_id)
	choice_event.player_id = chooser_id
	var runtime_request: ChoiceRequest = ChoiceRequest.new(choice_event.event_id, chooser_id, choice_type, prompt)
	runtime_request.min_count = maxi(min_select, 0)
	runtime_request.max_count = maxi(max_select, min_select)
	runtime_request.min_card_count = maxi(minimum_card_count, 0)
	runtime_request.max_card_count = maxi(maximum_card_count, minimum_card_count)
	runtime_request.min_target_count = maxi(minimum_target_count, 0)
	runtime_request.max_target_count = maxi(maximum_target_count, minimum_target_count)
	runtime_request.forced = not allow_cancel
	runtime_request.can_cancel = allow_cancel
	# 自由控制项标记；必须随请求一起登记，才能让联机与回放恢复出同一套校验口径。
	runtime_request.allow_free_control_id = bool(context.get("allow_free_control_id", false))
	runtime_request.base_context = context.duplicate(true)
	# 实际选择父事件ID；后续连续选择可显式复用这个仍在等待的规则事件，避免依赖短生命周期的选择事件栈顶。
	runtime_request.base_context["choice_parent_event_id"] = choice_parent_event_id
	runtime_request.active_context = context.duplicate(true)
	# 当前选择可发动的主动技能；响应入口与普通选牌入口分别查询，结果只进入请求上下文不改变牌候选。
	var active_entry: String = "chooseToRespond" if choice_event_name == "chooseToRespond" else "chooseCard"
	runtime_request.base_context["active_entry"] = active_entry
	# 标准可发动技能；响应转换材料会在候选生成时额外声明对应技能，不能因其未实现普通主动入口而从本次响应按钮中遗漏。
	# 使用实例键：同名技能的多份实例各自成为一个按钮；响应转换声明仍是技能ID，两者在单实例时完全同形。
	var active_skill_ids: Array[String] = _host.get_active_skill_keys(chooser_id, active_entry, context)
	for response_skill_id_variant: Variant in context.get("response_conversion_skill_ids", []) as Array:
		# 候选已由权威转化查询生成；只补充非空且未重复的稳定技能ID。
		var response_skill_id: String = str(response_skill_id_variant)
		if not response_skill_id.is_empty() and not active_skill_ids.has(response_skill_id):
			active_skill_ids.append(response_skill_id)
	runtime_request.base_context["active_skill_ids"] = active_skill_ids
	runtime_request.active_context = runtime_request.base_context.duplicate(true)
	_host._pending_card_choice["context"] = runtime_request.base_context.duplicate(true)
	for candidate: Dictionary in serialized_candidates:
		runtime_request.card_ids.append(int(candidate.get("uid", -1)))
	runtime_request.target_ids = choice_target_ids.duplicate()
	for option: Dictionary in serialized_control_options:
		runtime_request.control_ids.append(str(option.get("id", "")))
	# 选择请求必须使用事件调度器分配的全局 ID；控制器自有序号不能与 chooseToUse 或其他请求共用命名空间。
	var registered_request: ChoiceRequest = _host.event_scheduler.request_choice(runtime_request)
	if registered_request == null:
		# 登记失败时撤销临时事件并清空待处理状态，禁止界面显示无法提交的假窗口。
		_host._pending_card_choice.clear()
		choice_event.abort("choice_registration_failed")
		return []
	runtime_request = registered_request
	_host._card_choice_sequence = runtime_request.request_id
	_host._ai_choice_submit_failures.erase(runtime_request.request_id)
	_host._pending_card_choice["request_id"] = runtime_request.request_id
	_host._pending_card_choice["runtime_event_id"] = choice_event.event_id
	_host._pending_card_choice["runtime_request_id"] = runtime_request.request_id
	# 技能或效果子选择一旦登记成功，必须关闭可能在流程间隔空窗期误开的出牌请求，避免旧 chooseToUse 继续占用运行时请求表。
	if choice_type != "use":
		_host._cancel_active_play_choice("nested_choice_started")
	_host.state.current_phase = "choice"
	_publish_card_choice_request(_host._pending_card_choice, choice_type == "respond")
	# 当前调用不在调度器内容步骤内时立即把选择子事件压栈；调度中重入 drain 会安全返回并由外层循环接管。
	_host.event_scheduler.drain()
	if interactive_human:
		return []
	if ai_controlled_chooser:
		# 响应牌提示由节奏组件延时发布时，AI 必须在提示发布后才开始自身等待，避免与人类窗口同帧抢先提交。
		if choice_type != "respond" or _host.game_flow_pacer == null or _host.game_flow_interval_seconds <= 0.0:
			_host._schedule_ai_card_choice_response(runtime_request.request_id, chooser_id)
		return []
	# 非交互回退的合法动作列表；纯规则测试仍只从标准动作中选择，不能直接移动候选牌。
	var legal_actions: Array[Dictionary] = _host._build_card_choice_actions(_host._pending_card_choice)
	# 兼容策略快照；仅用于生成回退动作，不向策略暴露可变状态。
	var full_snapshot: Dictionary = _host.state.to_dict(chooser_id, true)
	_host._append_limited_skill_usage_to_snapshot(full_snapshot)
	# 兼容策略选择结果；仍需经 submit_action 与 request_id、UID 和数量校验。
	var ai_response: ChoiceResponse = _host.ai_coordinator.request_choice(chooser_id, full_snapshot, runtime_request, _host._pending_card_choice, legal_actions, _host.get_ai_hand_pressure(chooser_id))
	var action_data: Dictionary = {}
	if ai_response != null:
		var ai_action: PlayerAction = PlayerAction.new("choose_cards", chooser_id)
		ai_action.payload = {"request_id":int(_host._pending_card_choice.get("request_id", runtime_request.request_id)), "event_id":ai_response.event_id, "selected_card_uids":ai_response.card_ids.duplicate(), "selected_target_ids":ai_response.target_ids.duplicate(), "selected_control_id":ai_response.control_id, "confirmed":ai_response.confirmed}
		action_data = ai_action.to_dict()
	if action_data.is_empty() or not _host._submit_ai_action(PlayerAction.from_dict(action_data)):
		# 同步规则测试也复用标准合法动作回退，固定牌组和响应转换字段不能退化为“前N项候选”。
		var fallback_action_data: Dictionary = _host._build_ai_choice_fallback_action(_host._pending_card_choice)
		if not fallback_action_data.is_empty():
			_host._submit_ai_action(PlayerAction.from_dict(fallback_action_data))
	return _host._resolved_card_choice_uids.duplicate()


## 创建单项文字选项请求；选项 ID 参与权威校验，显示标签仅供界面呈现，具体效果由恢复上下文决定。
func request_control_choice(chooser_id: int, title: String, prompt: String, options: Array[Dictionary], allow_cancel: bool = true, context: Dictionary = {}) -> String:
	# 控制项上下文；稳定选择类型与候选副本由本包装接口统一写入，调用方只维护业务 kind。
	var control_context: Dictionary = context.duplicate(true)
	control_context["choice_type_override"] = "control"
	control_context["control_options"] = options.duplicate(true)
	control_context["min_card_select"] = 0
	control_context["max_card_select"] = 0
	control_context["min_target_select"] = 0
	control_context["max_target_select"] = 0
	request_card_choice(chooser_id, title, prompt, [], 1, 1, allow_cancel, control_context)
	return _host._resolved_control_choice_id


## 创建「自由控制项」请求；用于合法答案无法预先枚举的窗口（组合枚举、自由文本牌名）。
##
## 【为什么不能复用 request_control_choice】该入口固定写入 choice_type="control" 并把 options 当作
## 权威白名单（`ChoiceRequest.validate_response` 会用 `control_ids.has(control_id)` 拒绝未登记项）。
## 组合技能有 23 × 24 种合法答案、造牌牌名是任意文本，逐项枚举既不现实也会让每个请求携带数百条无效选项。
## 因此这里改用调用方指定的 choice_type，并把请求标记为 allow_free_control_id，由 `_submit_card_choice`
## 按该类型的结构规则做等价强度的校验（键必须属于本次声明的池、牌名必须通过格式与唯一性校验）。
## options 仅作为界面提示文本使用，**不**参与权威校验，也不写入 control_ids。
func request_free_control_choice(chooser_id: int, title: String, prompt: String, choice_type: String, allow_cancel: bool = true, context: Dictionary = {}) -> String:
	# 控制项上下文；稳定选择类型与自由控制项标记由本包装接口统一写入，调用方只维护业务 kind。
	var control_context: Dictionary = context.duplicate(true)
	control_context["choice_type_override"] = choice_type
	control_context["allow_free_control_id"] = true
	control_context["control_options"] = []
	control_context["min_card_select"] = 0
	control_context["max_card_select"] = 0
	control_context["min_target_select"] = 0
	control_context["max_target_select"] = 0
	request_card_choice(chooser_id, title, prompt, [], 1, 1, allow_cancel, control_context)
	return _host._resolved_control_choice_id


## 从候选键中按权威随机源抽取不重复的若干项；供「默认只展示 2 个候选」这类随机提供项使用。
##
## 【为什么必须走这里】随机结果会改变后续可选内容，直接调用 randi() 会让回放与联机对局无法复现。
## 每一次抽取都独立写入 random_history（kind 由调用方给出，data 里带抽取序号），
## 因此读档重放时按同一顺序重放抽取即可得到同一批候选。
func pick_random_distinct_keys(candidate_keys: Array, count: int, history_kind: String, history_data: Dictionary = {}) -> Array[String]:
	# 抽取结果；不足时返回全部候选，绝不重复。
	var result: Array[String] = []
	if candidate_keys.is_empty() or count <= 0:
		return result
	# 剩余候选；每次抽中后从池中移除，保证结果互不重复。
	var remaining: Array[String] = []
	for key_variant: Variant in candidate_keys:
		remaining.append(str(key_variant))
	# 实际抽取次数；不会超过候选总数。
	var draw_count: int = mini(count, remaining.size())
	for draw_index: int in range(draw_count):
		# 本次抽取的历史数据；带上抽取序号使同一窗口的多次抽取各自留下可重放记录。
		var draw_history: Dictionary = history_data.duplicate(true)
		draw_history["draw_index"] = draw_index
		# 本次抽中的下标；候选数随抽取递减，因此历史里同时记录当时的候选数。
		var selected_index: int = _host.pick_random_candidate_index(remaining.size(), history_kind, draw_history)
		if selected_index < 0 or selected_index >= remaining.size():
			break
		result.append(remaining[selected_index])
		remaining.remove_at(selected_index)
	return result


## 创建目标与文字选项同时提交的复合请求；目标和选项均由同一权威ChoiceResponse复核。
func request_target_control_choice(chooser_id: int, title: String, prompt: String, target_ids: Array[int], options: Array[Dictionary], allow_cancel: bool = true, context: Dictionary = {}) -> Dictionary:
	# 复合选择上下文；控制项沿用min_select范围，目标维度固定选择一名角色。
	var combined_context: Dictionary = context.duplicate(true)
	combined_context["choice_type_override"] = "target_control"
	combined_context["control_options"] = options.duplicate(true)
	combined_context["choice_target_ids"] = target_ids.duplicate()
	combined_context["min_card_select"] = 0
	combined_context["max_card_select"] = 0
	combined_context["min_target_select"] = 1
	combined_context["max_target_select"] = 1
	request_card_choice(chooser_id, title, prompt, [], 1, 1, allow_cancel, combined_context)
	return {"target_ids":_host._resolved_target_choice_ids.duplicate(), "control_id":_host._resolved_control_choice_id}


## 发布一条兼容选择请求；响应牌窗口按游戏速度延时显示，其他选牌与目标请求保持立即可操作。
func _publish_card_choice_request(choice_data: Dictionary, paced_response: bool) -> void:
	if not _host._is_delegated_choice_current_operator(choice_data):
		return
	# 当前请求 ID；独立业务键允许同时无懈的多个请求并行等待且互不取消。
	var request_id: int = int(choice_data.get("request_id", -1))
	# 离线全角色控制把并行无懈转为同一玩家依次操作；后登记请求保留权威并行状态，但等前一名明确放弃后再显示。
	if _host._control_all_characters_enabled and not _host._pending_negation_choices.is_empty():
		var first_pending_request_id: int = int(_host._pending_negation_choices.keys()[0])
		if request_id != first_pending_request_id:
			return
	if not paced_response or _host.game_flow_pacer == null or _host.game_flow_interval_seconds <= 0.0 or request_id < 0:
		if _host._prepare_offline_controlled_view(int(choice_data.get("chooser_id", -1))):
			_host._emit_state()
		_host.card_choice_requested.emit(choice_data.duplicate(true))
		_host._replicate_choice_request_to_remote_player(choice_data)
		return
	# 延时提示回调；到期后会重新读取权威待处理请求，不长期持有候选牌副本。
	var publish_callback: Callable = Callable(self, "_emit_paced_card_choice_request").bind(request_id)
	_host.game_flow_pacer.schedule("response_prompt:%d" % request_id, _host.game_flow_interval_seconds, publish_callback)


## 发出仍然有效的延时响应提示；请求已提交、取消或重开时不显示过期窗口。
func _emit_paced_card_choice_request(request_id: int) -> void:
	if not _host._pending_card_choice.is_empty() and int(_host._pending_card_choice.get("request_id", -1)) == request_id:
		if _host._prepare_offline_controlled_view(int(_host._pending_card_choice.get("chooser_id", -1))):
			_host._emit_state()
		_host.card_choice_requested.emit(_host._pending_card_choice.duplicate(true))
		_host._replicate_choice_request_to_remote_player(_host._pending_card_choice)
		# 当前普通响应选择者；AI 从提示已经公开的时刻开始计算自身响应等待，人类则继续等待标准动作提交。
		var chooser_id: int = int(_host._pending_card_choice.get("chooser_id", -1))
		if chooser_id >= 0 and _host.ai_coordinator.is_ai_controlled(chooser_id):
			_host._schedule_ai_card_choice_response(request_id, chooser_id)
		return
	if _host._pending_negation_choices.has(request_id):
		# 当前同时无懈请求；每名响应者拥有独立私有候选，提示只发送对应请求的只读副本。
		var negation_choice_data: Dictionary = _host._pending_negation_choices.get(request_id, {}) as Dictionary
		if not _host._is_delegated_choice_current_operator(negation_choice_data):
			return
		if _host._prepare_offline_controlled_view(int(negation_choice_data.get("chooser_id", -1))):
			_host._emit_state()
		_host.card_choice_requested.emit(negation_choice_data.duplicate(true))
		_host._replicate_choice_request_to_remote_player(negation_choice_data)
		# 当前无懈响应者；与普通响应一致，从提示发布后再开始独立 AI 等待。
		var responder_id: int = int(negation_choice_data.get("chooser_id", -1))
		# 当前无懈轮次；迟到任务仍由轮次 ID 和请求 ID 双重校验。
		var response_context: Dictionary = negation_choice_data.get("context", {}) as Dictionary
		if responder_id >= 0 and _host.ai_coordinator.is_ai_controlled(responder_id):
			_host._run_simultaneous_negation_ai_after_delay(request_id, responder_id, int(response_context.get("negation_round_id", -1)))


## 创建统一选目标请求；该接口复用同一事件、暂停、AI、网络与恢复协议，不生成只供技能使用的旁路状态机。
func request_target_choice(chooser_id: int, prompt: String, target_ids: Array[int], min_select: int = 1, max_select: int = 1, allow_cancel: bool = true, context: Dictionary = {}) -> Array[int]:
	# 选目标上下文；包装接口只补充选择维度与候选，具体 kind 和技能步骤由调用方保留。
	var target_context: Dictionary = context.duplicate(true)
	target_context["choice_type_override"] = "target"
	target_context["choice_event_name"] = str(target_context.get("choice_event_name", "chooseTarget"))
	target_context["choice_target_ids"] = target_ids.duplicate()
	target_context["min_card_select"] = 0
	target_context["max_card_select"] = 0
	target_context["min_target_select"] = min_select
	target_context["max_target_select"] = max_select
	request_card_choice(chooser_id, "选择目标", prompt, [], min_select, max_select, allow_cancel, target_context)
	return _host._resolved_target_choice_ids.duplicate()


## 创建统一选牌并选目标请求；返回同步测试结果，正式本地、AI或网络流程通过技能 continue_selection 异步恢复。
func request_card_target_choice(chooser_id: int, title: String, prompt: String, candidates: Array[Dictionary], target_ids: Array[int], min_cards: int, max_cards: int, min_targets: int, max_targets: int, allow_cancel: bool, context: Dictionary = {}) -> Dictionary:
	# 组合选择上下文；牌与目标使用独立数量范围，避免复用单一 min_count 产生歧义。
	var combined_context: Dictionary = context.duplicate(true)
	combined_context["choice_type_override"] = "card_target"
	combined_context["choice_event_name"] = str(combined_context.get("choice_event_name", "chooseCardTarget"))
	combined_context["choice_target_ids"] = target_ids.duplicate()
	combined_context["min_card_select"] = min_cards
	combined_context["max_card_select"] = max_cards
	combined_context["min_target_select"] = min_targets
	combined_context["max_target_select"] = max_targets
	request_card_choice(chooser_id, title, prompt, candidates, min_cards, max_cards, allow_cancel, combined_context)
	return {"card_ids":_host._resolved_card_choice_uids.duplicate(), "target_ids":_host._resolved_target_choice_ids.duplicate()}


## 写入一份全体观察者可见的公共选牌展示；规则卡牌负责生成牌位与归属，界面只消费序列化副本。
func set_public_card_choice_display(display_data: Dictionary) -> void:
	if _host.state == null:
		return
	_host.state.public_card_choice_display = display_data.duplicate(true)
	_host.public_card_choice_display_changed.emit(_host.state.public_card_choice_display.duplicate(true))


## 清理指定类型的公共选牌展示；kind 为空时无条件清理，避免旧卡牌结算误关同步创建的新展示。
func clear_public_card_choice_display(kind: String = "") -> void:
	if _host.state == null or _host.state.public_card_choice_display.is_empty():
		return
	if not kind.is_empty() and str(_host.state.public_card_choice_display.get("kind", "")) != kind:
		return
	_host.state.public_card_choice_display.clear()
	_host.public_card_choice_display_changed.emit({})
