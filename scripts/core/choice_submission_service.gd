extends RefCounted

## 选择应答的合法性、事件身份校验与消耗，等待结束窗口后向原结算交付一次结果。

## 权威对局，复用唯一事件栈、状态及选择协议。
var _host: MatchController


## 只在控制器创建时绑定，所有按局数据仍使用当前对局的生命周期。
func _init(host: MatchController) -> void:
	_host = host


## 校验并接受统一选择动作；同步 AI 返回给调用栈，人类和网络提交则恢复牌与目标对应的规则上下文。
func _submit_card_choice(action: PlayerAction) -> bool:
	if _host._pending_card_choice.is_empty():
		return _host._reject("当前没有等待处理的选牌请求。")
	if action.actor_id != int(_host._pending_card_choice.get("chooser_id", -1)):
		return _host._reject("该选择请求不属于当前行动者。")
	if int(action.payload.get("request_id", -1)) != int(_host._pending_card_choice.get("request_id", -2)):
		return _host._reject("选择请求已经失效。")
	if action.payload.has("event_id") and int(action.payload.get("event_id", -1)) != int(_host._pending_card_choice.get("runtime_event_id", -2)):
		return _host._reject("选择响应所属事件已经失效。")
	# 提交的实体牌 UID；逐项转换为整数并禁止重复选择。
	var selected_uids: Array[int] = []
	for uid_variant: Variant in action.payload.get("selected_card_uids", []):
		var selected_uid: int = int(uid_variant)
		if selected_uids.has(selected_uid):
			return _host._reject("不能重复选择同一张牌。")
		selected_uids.append(selected_uid)
	# 允许选择的 UID 集合；来源仅为本次请求快照。
	var candidate_uids: Array[int] = []
	for candidate_variant: Variant in _host._pending_card_choice.get("candidates", []):
		candidate_uids.append(int((candidate_variant as Dictionary).get("uid", -1)))
	for selected_uid: int in selected_uids:
		if not candidate_uids.has(selected_uid):
			return _host._reject("选择中包含不属于当前请求的牌。")
	# 提交的目标 ID；按操作顺序保留并禁止重复选择同一角色。
	var selected_target_ids: Array[int] = _host._int_array(action.payload.get("selected_target_ids", []) as Array)
	if selected_target_ids.size() != (action.payload.get("selected_target_ids", []) as Array).size():
		return _host._reject("目标选择数据格式无效。")
	# 允许选择的目标集合；来源仅为本次权威请求快照。
	var candidate_target_ids: Array[int] = _host._int_array(_host._pending_card_choice.get("target_ids", []) as Array)
	# 已见目标集合；重复目标不能通过组合请求提交。
	var seen_target_ids: Dictionary = {}
	for selected_target_id: int in selected_target_ids:
		if seen_target_ids.has(selected_target_id):
			return _host._reject("不能重复选择同一目标。")
		if not candidate_target_ids.has(selected_target_id):
			return _host._reject("选择中包含不属于当前请求的目标。")
		seen_target_ids[selected_target_id] = true
	# 当前请求选择类型；control 与 bool 使用单个稳定字符串，不占用卡牌或目标数组。
	var choice_type: String = str(_host._pending_card_choice.get("choice_type", "card"))
	# 提交的文字控制项 ID；空字符串表示取消或本请求不使用控制项维度。
	var selected_control_id: String = str(action.payload.get("selected_control_id", ""))
	# 权威文字控制项 ID；显示标签不参与规则校验，避免客户端伪造任意效果键。
	var candidate_control_ids: Array[String] = []
	for option_variant: Variant in _host._pending_card_choice.get("control_options", []) as Array:
		candidate_control_ids.append(str((option_variant as Dictionary).get("id", "")))
	# 自由控制项标记；为真时跳过白名单比对，改由下方按选择类型做结构校验。
	var allow_free_control_id: bool = bool(_host._pending_card_choice.get("allow_free_control_id", false))
	if not selected_control_id.is_empty() and (choice_type not in ["control", "bool", "target_control", "arrange", _host.CARD_POSITION_CHOICE_TYPE, _host.YINLANG_COMPOSE_CHOICE_TYPE, _host.YINLANG_MINT_CHOICE_TYPE] or (not allow_free_control_id and not candidate_control_ids.has(selected_control_id))):
		return _host._reject("选择中包含无效文字选项。")
	# 卡牌与目标的独立数量范围；普通选牌的兼容字段继续映射到卡牌维度。
	var min_select: int = int(_host._pending_card_choice.get("min_card_select", _host._pending_card_choice.get("min_select", 0)))
	var max_select: int = int(_host._pending_card_choice.get("max_card_select", _host._pending_card_choice.get("max_select", 0)))
	# 目标选择数量；普通选牌保持0至0，纯目标与组合选择使用请求显式范围。
	var min_target_select: int = int(_host._pending_card_choice.get("min_target_select", 0))
	var max_target_select: int = int(_host._pending_card_choice.get("max_target_select", 0))
	var allow_cancel: bool = bool(_host._pending_card_choice.get("allow_cancel", false))
	# 是否确认当前选择；旧 choose_cards 动作未携带 confirmed 时按是否存在选择或强制数量推断。
	var confirmed: bool = bool(action.payload.get("confirmed", not selected_uids.is_empty() or not selected_target_ids.is_empty() or not selected_control_id.is_empty() or min_select > 0 or min_target_select > 0))
	if not confirmed and not allow_cancel:
		return _host._reject("当前选择不能取消。")
	if confirmed and choice_type in ["control", "bool", "target_control"]:
		# 控制项数量范围；当前协议使用空字符串表示0项、非空字符串表示1项。
		var selected_control_count: int = 0 if selected_control_id.is_empty() else 1
		var minimum_control_count: int = int(_host._pending_card_choice.get("min_select", 0))
		var maximum_control_count: int = int(_host._pending_card_choice.get("max_select", 1))
		if selected_control_count < minimum_control_count or selected_control_count > maximum_control_count:
			return _host._reject("选择的文字选项数量不符合要求。")
	if confirmed and choice_type == "arrange":
		# 排序请求必须携带唯一顶行数量；该数量允许0或全部候选，分别表示全部置底或全部置顶。
		if not selected_control_id.begins_with("top_count_"):
			return _host._reject("牌堆排序缺少牌堆顶行数量。")
		var arrangement_top_count: int = int(selected_control_id.trim_prefix("top_count_"))
		if arrangement_top_count < 0 or arrangement_top_count > selected_uids.size():
			return _host._reject("牌堆排序的牌堆顶行数量无效。")
	if confirmed and choice_type == _host.CARD_POSITION_CHOICE_TYPE:
		# 位次放置必须同时提交「恰好一张手牌 + 一个有效位次」；两者任一不合法都整条拒绝。
		# 取消只能通过 confirmed = false 表达，因此不接受 PILE_SLOT_OPTION_CANCEL 作为已确认位次，
		# 否则会出现“既确认了放置又声明取消”的自相矛盾请求。
		if selected_uids.size() != 1:
			return _host._reject("牌堆位次放置必须选择恰好一张手牌。")
		if selected_control_id != _host.PILE_SLOT_OPTION_TOP and selected_control_id != _host.PILE_SLOT_OPTION_SECOND:
			return _host._reject("牌堆位次放置必须选择一个有效的牌堆位次。")
	if confirmed and choice_type == _host.YINLANG_COMPOSE_CHOICE_TYPE:
		# 组合窗口的结构校验；时机键必须属于时机池，效果键必须属于本次声明的类别池。
		# 不能只校验「前缀正确」：前缀相同的伪造效果键会让技能按未实现分支静默什么都不做。
		var compose_error: String = _host._validate_yinlang_compose_control_id(selected_control_id)
		if not compose_error.is_empty():
			return _host._reject(compose_error)
	if confirmed and choice_type == _host.YINLANG_MINT_CHOICE_TYPE:
		# 造牌窗口的结构校验；牌名格式与唯一性、花色点数合法性、被复制牌定义是否存在都必须在这里复核。
		var mint_error: String = _host._validate_yinlang_mint_control_id(selected_control_id)
		if not mint_error.is_empty():
			return _host._reject(mint_error)
	# 文字控制项的数量已在上方按 control_id 校验；不能再把其空实体牌数组误判为“选择的牌数不足”。
	if confirmed and choice_type not in ["control", "bool", "target_control", _host.YINLANG_COMPOSE_CHOICE_TYPE, _host.YINLANG_MINT_CHOICE_TYPE] and selected_uids.size() < min_select:
		return _host._reject("选择的牌数不足。")
	if selected_uids.size() > max_select:
		return _host._reject("选择的牌数超过上限。")
	# 请求声明的合法牌组；用于“选择两张牌名字数相同”等跨候选组合约束，客户端不能只凭数量绕过。
	if confirmed and not _host.CHOICE_COMBINATIONS.allows_cards(_host._pending_card_choice.get("context", {}) as Dictionary, selected_uids):
		return _host._reject("所选卡牌组合不符合当前技能要求。")
	# 响应转化技能必须由本次提交明确选择；普通实体响应牌不能伪造或继承技能ID。
	var selected_response_skill_id: String = str(action.payload.get("response_skill_id", ""))
	# 无材料响应技能；只允许在respond请求中以空实体数组提交，定义ID会由技能钩子再次推导而非信任客户端。
	var cardless_response_skill_id: String = str(action.payload.get("cardless_response_skill_id", ""))
	var cardless_response_definition_id: String = ""
	# 候选要求的响应技能ID；单选响应候选通过自身元数据声明，普通选择保持空字符串。
	var required_response_skill_id: String = ""
	if confirmed and selected_uids.size() == 1:
		for candidate_variant: Variant in _host._pending_card_choice.get("candidates", []) as Array:
			# 当前候选快照；稳定UID匹配后读取其转化技能要求。
			var candidate: Dictionary = candidate_variant as Dictionary
			if int(candidate.get("uid", -1)) == selected_uids[0]:
				required_response_skill_id = str(candidate.get("required_response_skill_id", ""))
				break
	if cardless_response_skill_id.is_empty() and selected_response_skill_id != required_response_skill_id:
		return _host._reject("请先发动对应技能，再选择该响应材料。")
	if not cardless_response_skill_id.is_empty():
		if choice_type != "respond" or not confirmed or not selected_uids.is_empty() or not selected_response_skill_id.is_empty():
			return _host._reject("无材料响应技能的选择格式无效。")
		# 当前无材料响应技能；必须仍安装、可在本响应入口发动且返回匹配当前响应牌型的定义。
		var cardless_skill: SkillDefinition = _host.get_skill_instance(action.actor_id, cardless_response_skill_id)
		var response_patterns_for_skill: Array[String] = _host._string_array((_host._pending_card_choice.get("context", {}) as Dictionary).get("response_patterns", []) as Array)
		if cardless_skill == null or not _host.can_activate_skill(action.actor_id, cardless_response_skill_id, (_host._pending_card_choice.get("context", {}) as Dictionary)):
			return _host._reject("无材料响应技能当前不可发动。")
		cardless_response_definition_id = cardless_skill.get_cardless_response_definition_id(response_patterns_for_skill)
		var cardless_definition: Dictionary = GameDatabase.get_card(cardless_response_definition_id)
		if cardless_response_definition_id.is_empty() or not response_patterns_for_skill.has(_host._get_provided_response_pattern(cardless_definition)):
			return _host._reject("无材料响应技能不能提供当前要求的响应牌。")
		# 原选择先按正式请求ID关闭，实际技能生命周期与费用随后由响应内容完整等待。
	if confirmed and selected_target_ids.size() < min_target_select:
		return _host._reject("选择的目标数不足。")
	if selected_target_ids.size() > max_target_select:
		return _host._reject("选择的目标数超过上限。")
	if confirmed and not _host.CHOICE_COMBINATIONS.allows_targets(_host._pending_card_choice.get("context", {}) as Dictionary, selected_target_ids, selected_uids):
		return _host._reject("所选目标组合不符合当前技能要求。")
	# 已完成请求上下文；运行时确认接收后再清空窗口，避免失败响应把仍可重试的权威请求提前丢失。
	var completed_choice: Dictionary = _host._pending_card_choice.duplicate(true)
	# 已完成请求的基础上下文；显式响应技能随选择结果进入恢复流程，不由材料牌反向猜测。
	var completed_response_context: Dictionary = (completed_choice.get("context", {}) as Dictionary).duplicate(true)
	completed_response_context["selected_response_skill_id"] = selected_response_skill_id
	completed_response_context["selected_cardless_response_skill_id"] = cardless_response_skill_id
	completed_response_context["selected_cardless_response_definition_id"] = cardless_response_definition_id
	completed_choice["context"] = completed_response_context
	# 装备响应材料；普通选牌保持空数组，具体装备声明所需普通手牌数量与校验规则。
	var equipment_material_uids: Array[int] = []
	# 被选择装备的源码定义；非装备响应候选返回 null。
	var response_equipment_definition: CardDefinition
	if selected_uids.size() == 1:
		response_equipment_definition = _host._get_equipment_response_definition(completed_choice, selected_uids[0])
	if response_equipment_definition != null:
		# 已完成请求的恢复上下文；只保存实体 UID 数组，效果恢复不会持有界面状态或卡牌对象。
		# 已完成请求的恢复上下文；记录所选装备入口，使无结果的判定型装备可以回到同一手牌响应时机。
		var completed_context: Dictionary = (completed_choice.get("context", {}) as Dictionary).duplicate(true)
		completed_context["selected_response_equipment_uid"] = selected_uids[0]
		if response_equipment_definition.get_equipment_response_material_count() > 0:
			# 需要的材料数量；当前丈八蛇矛为2，后续装备可声明其他非负数量。
			var required_material_count: int = response_equipment_definition.get_equipment_response_material_count()
			equipment_material_uids = _host._int_array(action.payload.get("material_card_uids", []) as Array)
			if equipment_material_uids.is_empty() and _host.ai_coordinator.is_ai_controlled(action.actor_id):
				# AI 装备响应材料；策略按卡牌文件保留价值选择最低费用牌并继续走装备源码校验。
				var ai_player: PlayerState = _host.state.get_player(action.actor_id)
				if ai_player != null and ai_player.hand.size() >= required_material_count:
					# 全部普通手牌 UID；木牛“粮”不进入丈八蛇矛等装备材料候选。
					var candidate_material_uids: Array[int] = []
					for hand_card: CardInstance in ai_player.hand:
						candidate_material_uids.append(hand_card.uid)
					equipment_material_uids = _host.ai_coordinator.choose_low_value_card_uids(action.actor_id, _host.state.to_dict(action.actor_id, true), candidate_material_uids, required_material_count)
			# 装备响应材料错误；请求保持活动，玩家仍可重新选择合法材料后提交。
			var material_error: String = response_equipment_definition.validate_equipment_response_materials(_host, action.actor_id, selected_uids[0], equipment_material_uids)
			if not material_error.is_empty():
				return _host._reject(material_error)
			completed_context["equipment_material_uids"] = equipment_material_uids.duplicate()
		completed_choice["context"] = completed_context
	# 通用运行时响应；AI、本地和网络使用完全相同的 ChoiceResponse 字段与权威候选校验。
	var runtime_response: ChoiceResponse = ChoiceResponse.new(
		int(completed_choice.get("runtime_request_id", completed_choice.get("request_id", -1))),
		int(completed_choice.get("runtime_event_id", -1)),
		action.actor_id,
		confirmed
	)
	runtime_response.card_ids = selected_uids.duplicate()
	runtime_response.target_ids = selected_target_ids.duplicate()
	runtime_response.control_id = selected_control_id
	runtime_response.client_sequence = action.client_sequence
	runtime_response.source = "ai" if _host.ai_coordinator.is_ai_controlled(action.actor_id) else ("network" if _host.network_gateway.mode != NetworkGateway.Mode.OFFLINE else "local")
	# 先解决选择自身 token 但延迟排空事件栈；具体效果必须应用选择结果后才能继续父 content 事件。
	if not _host.event_scheduler.submit_choice(runtime_response, true):
		return _host._reject("事件运行时拒绝了已过期的选择结果。")
	# 当前请求已经被事件运行时接受；清除此前的AI提交失败计数，后续新请求使用独立请求ID重新统计。
	_host._ai_choice_submit_failures.erase(int(completed_choice.get("request_id", -1)))
	# 已提交的延时提示必须立刻失效，避免空窗残留阻塞出牌窗口恢复。
	_host._cancel_paced_response_prompt(int(completed_choice.get("request_id", -1)))
	_host._pending_card_choice.clear()
	# 仅归还仍由本次选择占用的公开阶段。子结算已切换到新阶段时，旧答复不能倒写流程。
	if _host.state.current_phase == "choice":
		_host.state.current_phase = str(completed_choice.get("resume_phase", "play"))
	_host._resolved_card_choice_uids = selected_uids.duplicate()
	_host._resolved_target_choice_ids = selected_target_ids.duplicate()
	_host._resolved_control_choice_id = selected_control_id
	_host._resolved_equipment_material_uids = equipment_material_uids.duplicate()
	_host._resolved_response_skill_id = selected_response_skill_id
	_host.state.action_sequence += 1
	# 步骤式选择不依赖人类/AI同步模式，结果始终写入所属序列的同一结果槽。
	# 先让已提交窗口退出，再派发After；新技能请求不能被旧窗口拒绝或被随后clear抹掉。
	if RuleTimingCatalog.has_timing("%sAfter" % str(completed_choice.get("choice_event_name", "chooseCard"))):
		_host.run_rule_sequence([
			Callable(self, "_emit_completed_choice_after").bind(completed_choice, runtime_response),
			Callable(self, "_continue_completed_choice").bind(completed_choice, runtime_response, equipment_material_uids, selected_response_skill_id),
		])
	else:
		# 普通选牌没有After子窗口，必须立即应用结果；正在等待本选择的外层判定不能被误认成本选择新建的子任务。
		_continue_completed_choice(null, completed_choice, runtime_response, equipment_material_uids, selected_response_skill_id)
	if bool(completed_choice.get("deferred", false)):
		# 同一时机的后续可选技能必须等当前技能效果与其可能创建的后续选择完成后再按座次询问。
		# 所有被选择插入打断的触发、装备、规则后半段、技能与阶段统一从同一优先级管线恢复。
		_host._resume_settlement_pipeline()
	# 没有卡牌内容 token 的阶段级选择也必须在结果应用后完成其选择事件并恢复父事件。
	_host.event_scheduler.drain()
	if bool(completed_choice.get("deferred", false)):
		# 新的 chooseToUse 必须等原 CardUseEvent 及其后续目标全部排空后再创建，避免后续响应覆盖已经提前发布的出牌请求快照。
		if not _host.state.game_over and _host.state.current_phase == "play" and not _host.has_pending_play_interaction():
			_host._begin_play_choice(_host.state.current_player_id)
		_host._emit_state()
		# AI 出牌被响应或技能选择暂停后，原异步驱动已经结束；统一续接入口负责下一动作或新子选择。
		_host._ensure_ai_progress_after_resolution()
	return true


## 派发已完成选择的After窗口；父响应结果等待该窗口及其子选择全部完成。
func _emit_completed_choice_after(sequence: RuleStepSequence, completed_choice: Dictionary, runtime_response: ChoiceResponse) -> void:
	# 选择完成时机；当前目录仅对 chooseToUse、chooseToRespond 和拼点等流程声明 After，普通选牌不会伪造不存在的事件。
	var choice_after_name: String = "%sAfter" % str(completed_choice.get("choice_event_name", "chooseCard"))
	if RuleTimingCatalog.has_timing(choice_after_name):
		sequence.wait_for_timing(_host._emit_rule_timing(choice_after_name, runtime_response.actor_id, runtime_response.actor_id, -1, {"confirmed":runtime_response.confirmed, "selected_card_uids":runtime_response.card_ids.duplicate(), "selected_target_ids":runtime_response.target_ids.duplicate(), "selected_control_id":runtime_response.control_id, "kind":str((completed_choice.get("context", {}) as Dictionary).get("kind", ""))}, int(completed_choice.get("runtime_event_id", -1))))


## 恢复已被权威接受的选择事实；嵌套选择不能覆盖父选择的牌、目标或装备费用槽。
func _continue_completed_choice(_sequence: RuleStepSequence, completed_choice: Dictionary, runtime_response: ChoiceResponse, equipment_material_uids: Array[int], selected_response_skill_id: String) -> void:
	_host._resolved_card_choice_uids = runtime_response.card_ids.duplicate()
	_host._resolved_target_choice_ids = runtime_response.target_ids.duplicate()
	_host._resolved_control_choice_id = runtime_response.control_id
	_host._resolved_equipment_material_uids = equipment_material_uids.duplicate()
	_host._resolved_response_skill_id = selected_response_skill_id
	if bool(completed_choice.get("deferred", false)) or (completed_choice.get("context", {}) as Dictionary).has("rule_sequence_id"):
		_continue_card_choice(completed_choice.get("context", {}) as Dictionary, runtime_response.card_ids, runtime_response.target_ids, runtime_response.confirmed, runtime_response.control_id)


## 把统一选择结果打包成装备第二段钩子需要的 ChoiceResponse；只做数据搬运，不判定任何规则。
func _build_equipment_choice_response(context: Dictionary, selected_uids: Array[int], selected_target_ids: Array[int], confirmed: bool, selected_control_id: String) -> ChoiceResponse:
	# 选择者 ID；创建请求时由控制器写入，缺失时回退 -1 让内容层自行放弃。
	var response: ChoiceResponse = ChoiceResponse.new(-1, -1, int(context.get("choice_chooser_id", -1)), confirmed)
	response.card_ids = selected_uids.duplicate()
	response.target_ids = selected_target_ids.duplicate()
	response.control_id = selected_control_id
	return response


## 根据暂停上下文恢复具体效果；各分支只调用公开规则操作，不读取任何 UI 节点。
func _continue_card_choice(context: Dictionary, selected_uids: Array[int], selected_target_ids: Array[int] = [], confirmed: bool = true, selected_control_id: String = "") -> void:
	if context.has("rule_response_sequence_id"):
		_host.begin_response_choice(context, selected_uids, _host._string_array(context.get("response_patterns", [])), "step")
		return
	# 步骤式内容使用自己的结果槽；仍走统一请求校验，只免去每个技能手写恢复分支。
	if context.has("rule_sequence_id"):
		# 原选择归属序列；失效或重开后没有对应对象时安全丢弃迟到结果。
		var sequence: RuleStepSequence = _host._rule_sequences.get(int(context.get("rule_sequence_id", -1))) as RuleStepSequence
		if sequence != null:
			sequence.choice_response = ChoiceResponse.new(-1, -1, int(context.get("choice_chooser_id", -1)), confirmed)
			sequence.choice_response.card_ids = selected_uids.duplicate()
			sequence.choice_response.target_ids = selected_target_ids.duplicate()
			sequence.choice_response.control_id = selected_control_id
		return
	# 选择用途；由创建请求的规则函数写入稳定字符串。
	var choice_kind: String = str(context.get("kind", ""))
	# 机缘组件自有选择恢复；只识别opportunity前缀上下文，避免与普通卡牌和技能选择产生硬编码关联。
	if choice_kind.begins_with("opportunity_") and _host.opportunity_system != null:
		# 机缘选择响应；牌与目标均保留玩家提交顺序，具体效果由独立解析器继续复核。
		var opportunity_response: ChoiceResponse = ChoiceResponse.new(-1, -1, int(context.get("opportunity_owner_id", -1)), confirmed)
		opportunity_response.card_ids = selected_uids.duplicate()
		opportunity_response.target_ids = selected_target_ids.duplicate()
		opportunity_response.control_id = selected_control_id
		if _host.opportunity_system.continue_choice(context, opportunity_response):
			return
	# 技能自有选择恢复；技能 ID 与持有者 ID 由创建请求的技能源码写入上下文。
	var skill_id: String = str(context.get("skill_id", ""))
	if not skill_id.is_empty():
		# 创建请求的技能实例；优先按 instance_key 精确命中，等待期间失去技能时旧选择安全失效。
		var skill_owner_id: int = int(context.get("skill_owner_id", -1))
		var skill: SkillDefinition = _host._resolve_skill_instance_from_context(context)
		# 请求创建时的武将代次；缺失字段兼容旧回放，新请求必须与当前技能实例严格一致。
		var skill_character_generation: int = int(context.get("skill_character_generation", -1))
		if skill != null and skill.matches_character_generation(skill_character_generation) and skill.can_use_effect(bool(context.get("locked_skill_segment", false))):
			# 技能响应模式；非空时先统一消费实体牌，再把结果交回技能文件。
			var skill_response_patterns: Array[String] = _host._string_array(context.get("response_patterns", []) as Array)
			if not skill_response_patterns.is_empty():
				var skill_responder_id: int = int(context.get("responder_id", skill_owner_id))
				_host.begin_response_choice(context, selected_uids, skill_response_patterns, "skill")
				return
			else:
				# 技能通用选择结果；牌与目标保留玩家提交顺序，具体组合语义由技能文件继续复核。
				var skill_response: ChoiceResponse = ChoiceResponse.new(-1, -1, int(context.get("choice_chooser_id", skill_owner_id)), confirmed)
				skill_response.card_ids = selected_uids.duplicate()
				skill_response.target_ids = selected_target_ids.duplicate()
				skill_response.control_id = selected_control_id
				if skill.continue_selection(context, skill_response):
					return
	# 卡牌自有选择恢复；牌、目标和确认状态完整交回父牌源码，控制器只保留阶段与全局系统选择。
	var card_response: ChoiceResponse = ChoiceResponse.new(-1, -1, int(context.get("actor_id", context.get("source_id", -1))), confirmed)
	card_response.card_ids = selected_uids.duplicate()
	card_response.target_ids = selected_target_ids.duplicate()
	card_response.control_id = selected_control_id
	if _host.effect_resolver.continue_selection(context, card_response):
		return
	# 濒死与无懈属于对局级响应协议，不绑定某一张处理区父牌。
	if choice_kind == "dying_response":
		_host._continue_dying_choice(context, selected_uids)
		return
	if choice_kind == "trick_negation":
		_host._continue_trick_negation_choice(context, selected_uids)
		return
	# 卡牌源码响应；响应模式由请求端口写入上下文，控制器只负责统一消费实体并交回父牌定义。
	var response_patterns: Array[String] = _host._string_array(context.get("response_patterns", []) as Array)
	if not response_patterns.is_empty() and int(context.get("parent_card_uid", -1)) >= 0:
		# 响应者 ID；多数牌使用 responder_id，【杀】通用上下文使用 target_id。
		var responder_id: int = int(context.get("responder_id", context.get("target_id", -1)))
		_host.begin_response_choice(context, selected_uids, response_patterns, "card")
		return
	# 无处理区父牌的装备恢复；装备定义 ID 由创建请求的卡牌源码写入上下文。
	var equipment_definition_id: String = str(context.get("equipment_definition_id", ""))
	if not equipment_definition_id.is_empty():
		# 创建请求的装备定义；只调用其公开恢复钩子，不按具体装备 ID 分支。
		var equipment_definition: CardDefinition = GameDatabase.get_card_definition(equipment_definition_id)
		if equipment_definition != null:
			if choice_kind.contains("response"):
				# 响应者 ID；装备效果响应上下文统一使用 responder_id。
				var responder_id: int = int(context.get("responder_id", -1))
				_host.begin_response_choice(context, selected_uids, _host._string_array(context.get("response_patterns", [])), "equipment")
				return
			elif equipment_definition.continue_equipment_selection(_host, context, _build_equipment_choice_response(context, selected_uids, selected_target_ids, confirmed, selected_control_id)):
				return
			elif equipment_definition.continue_equipment_choice(_host, context, selected_uids):
				return
	if choice_kind == "discard_phase":
		_host._continue_discard_phase_choice(context, selected_uids)
	elif choice_kind == "adjust_hand_size":
		# 调整手牌数的弃置步骤；等待期间失效的UID安全跳过，正常强制选择会完整达到目标数量。
		var adjustment_player_id: int = int(context.get("player_id", -1))
		# 原完成接收者；整批弃牌及其After结束后再交回，不依赖是否出现人类选择。
		var completion_context: Dictionary = context.get("completion_context", {}) as Dictionary
		_host.begin_discard_cards(adjustment_player_id, selected_uids, ["hand"], adjustment_player_id, "adjust_hand_size", func(_count: int) -> void:
			# 原技能身份；只登记一次后续，实际代次由技能续接校验。
			var completion_skill_owner_id: int = int(completion_context.get("skill_owner_id", -1))
			# 稳定技能ID；没有技能接收者的通用调整只完成自身批次。
			var completion_skill_id: String = str(completion_context.get("skill_id", ""))
			if completion_skill_owner_id >= 0 and not completion_skill_id.is_empty():
				_host.defer_skill_settlement(completion_skill_owner_id, completion_skill_id, completion_context)
		)
	elif choice_kind == "extra_discard_phase":
		_host._continue_extra_discard_phase_choice(context, selected_uids)
	elif choice_kind == "discard_target":
		_host._continue_target_card_choice(context, selected_uids, false)
	elif choice_kind == "steal_target":
		_host._continue_target_card_choice(context, selected_uids, true)
