extends RefCounted

## 响应材料与装备响应。统一选择候选、响应身份及消耗后续接。

## 对局提供唯一的状态、事件与选择入口，服务与所属控制器同寿命。
var _host: MatchController


## 每个对局只绑定自己的宿主，切换对局由控制器清理原有运行时。
func _init(host: MatchController) -> void:
	_host = host


## 向指定角色询问是否打出一张响应牌；玩家与 AI 共用选择请求和 choose_cards 提交入口。
func request_response_card(player_id: int, response_pattern: String, prompt: String, context: Dictionary) -> CardInstance:
	return request_response_card_patterns(player_id, [response_pattern], prompt, context)


## 向指定角色同时询问多种响应牌；候选共享同一个时机和窗口，所选实体牌仍按自身响应模式校验并消耗。
func request_response_card_patterns(player_id: int, response_patterns: Array[String], prompt: String, context: Dictionary) -> CardInstance:
	# 响应者状态；死亡或无效角色不能创建响应窗口。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		return null
	# 直击目标不创建空响应窗口；【掠袭】等效果写入父牌直击集合后，目标不能用任何响应牌或响应技能。
	if _host.is_response_blocked_by_direct_hit(player_id, context):
		return null
	# 回合域不可响应；【缺陷】的「你不可响应其他角色使用的牌直到回合结束」在此拦截。
	# 必须与直击判定并列放在**候选构建之前**：若只在候选层过滤，装备入口与响应转化技能会绕过它，
	# 表现为「界面没有候选但规则仍放行」的不一致。
	if _host.is_response_blocked_until_turn_end(player_id):
		return null
	# 去重后的合法响应模式；空数组不能创建没有明确规则语义的响应请求。
	var allowed_patterns: Array[String] = []
	for response_pattern: String in response_patterns:
		if not response_pattern.is_empty() and not allowed_patterns.has(response_pattern):
			allowed_patterns.append(response_pattern)
	if allowed_patterns.is_empty():
		return null
	# 同一响应时机已经失败的装备入口；判定型装备失败后不会在重开窗口中再次出现，其他手牌与装备仍正常保留。
	var excluded_response_candidate_uids: Array[int] = _host._int_array(context.get("excluded_response_candidate_uids", []) as Array)
	# 完整响应上下文；恢复回调使用同一模式集合校验实体牌，不能由客户端自行声明所选牌的响应类型。
	var response_context: Dictionary = context.duplicate(true)
	# 本次结算整体停用的装备槽位；【杀】宣布无视防具后，目标防具提供的响应入口（如八卦阵）在本次响应的每次重试中都不得出现。
	response_context["ignored_response_equipment_slots"] = _get_ignored_equipment_response_slots(response_context)
	# 需要优先独立询问的装备候选；同一时机只取装备区稳定遍历顺序中的首个入口，取消或失败后通过排除集合继续寻找下一项。
	var immediate_equipment_candidate: Dictionary = _get_immediate_equipment_response_candidate(player, allowed_patterns, excluded_response_candidate_uids, _read_ignored_equipment_slots(response_context))
	# 可响应候选；手牌与木牛“粮”都按实际 UID 提供给本人，规则定义决定是否匹配响应模式。
	var candidates: Array[Dictionary] = []
	if not immediate_equipment_candidate.is_empty():
		candidates.append(immediate_equipment_candidate)
	else:
		candidates = _build_response_choice_candidates(player, allowed_patterns, excluded_response_candidate_uids, _read_ignored_equipment_slots(response_context))
	response_context["responder_id"] = player_id
	response_context["response_patterns"] = allowed_patterns.duplicate()
	response_context["response_prompt"] = prompt
	# 父牌当前直接响应数；AI可据此评估【制动】在决斗或强制命中后的累计增伤风险，客户端不能修改权威计数。
	var response_parent_card_uid: int = int(response_context.get("parent_card_uid", -1))
	if response_parent_card_uid >= 0:
		response_context["direct_response_count"] = _host.get_card_direct_response_count(response_parent_card_uid)
		# 预期伤害来源；决斗以当前对手为准，排除来源本人的响应才能准确估算“其他角色响应”增伤。
		var response_damage_source_id: int = int(response_context.get("opponent_id", response_context.get("actor_id", response_context.get("source_id", -1))))
		response_context["direct_response_count_excluding_source"] = _host.get_card_direct_response_count_excluding_player(response_parent_card_uid, response_damage_source_id)
	# 独立装备入口 UID；恢复时取消也会把该入口加入排除集合并重新打开原普通响应窗口。
	if not immediate_equipment_candidate.is_empty():
		response_context["immediate_response_equipment_uid"] = int(immediate_equipment_candidate.get("uid", -1))
	# 当前候选需要显式点击的转化技能；该列表由实体候选反向汇总，确保任何合法视为牌在本次响应窗口都有可用技能入口。
	var response_conversion_skill_ids: Array[String] = []
	for candidate: Dictionary in candidates:
		# 候选声明的转化技能；普通实体响应牌保持空字符串，不会额外点亮技能按钮。
		var response_skill_id: String = str(candidate.get("required_response_skill_id", ""))
		if not response_skill_id.is_empty() and not response_conversion_skill_ids.has(response_skill_id):
			response_conversion_skill_ids.append(response_skill_id)
	response_context["response_conversion_skill_ids"] = response_conversion_skill_ids
	# 响应允许主动不出牌；即使候选为空也创建请求，保证 AI 与真实玩家经历相同问询。
	# 当前窗口标题与提示；独立装备询问使用装备名称和自身提示，普通窗口保持原响应语义。
	var request_title: String = str(immediate_equipment_candidate.get("response_title", "响应询问"))
	# 当前窗口说明；独立装备提示由卡牌源码提供，避免控制器硬编码具体装备名。
	var request_prompt: String = str(immediate_equipment_candidate.get("response_prompt", prompt))
	var selected_uids: Array[int] = _host.request_card_choice(player_id, request_title, request_prompt, candidates, 0, 1, true, response_context)
	if _host.has_pending_card_choice() or selected_uids.is_empty():
		return null
	# 同步兼容调用也持有消费结果对象；异步时由原响应上下文接收，不提前解释为空响应。
	var resolution: RefCounted = begin_response_choice(response_context, selected_uids, allowed_patterns, "auto")
	return resolution.result if resolution.completed else null


## 返回当前响应上下文需要整体停用的装备槽位；【杀】结算宣布无视防具时，目标防具提供的响应入口必须失效。
func _get_ignored_equipment_response_slots(context: Dictionary) -> Array[String]:
	# 无视防具结论；由发起本次响应的卡牌源码写入共享结算上下文，控制器只读取该只读语义标记。
	if not bool(context.get("ignore_armor", false)):
		return []
	# 被停用的装备槽位；返回副本，调用方不能修改全局槽位声明。
	return _host.ARMOR_EQUIPMENT_SLOTS.duplicate()


## 从响应上下文读取需要整体停用的装备槽位；缺失或格式异常时返回空数组，保持原有全部候选。
func _read_ignored_equipment_slots(response_context: Dictionary) -> Array[String]:
	return _host._string_array(response_context.get("ignored_response_equipment_slots", []) as Array)


## 返回装备实体当前所在的装备槽名；不在任何槽位时返回空字符串。
func _find_equipment_slot_for_card(player: PlayerState, equipment_card: CardInstance) -> String:
	if player == null or equipment_card == null:
		return ""
	for equipment_slot_variant: Variant in player.equipment.keys():
		# 当前槽位名与其实体；比较只依赖实体身份与稳定槽位名，不使用具体装备定义ID白名单。
		var equipment_slot: String = str(equipment_slot_variant)
		if player.equipment[equipment_slot] == equipment_card:
			return equipment_slot
	return ""


## 返回当前响应时机最先需要独立询问的装备候选；普通装备继续留在统一响应候选窗口中。
func _get_immediate_equipment_response_candidate(player: PlayerState, allowed_patterns: Array[String], excluded_card_uids: Array[int], ignored_equipment_slots: Array[String] = []) -> Dictionary:
	# 默认空候选；无存活角色、无装备或装备不支持当前模式时保持普通响应流程。
	var result: Dictionary = {}
	if player == null or not player.alive or player.out_of_game:
		return result
	# 回合域不可响应；装备响应入口（如八卦阵）不走统一手牌候选，因此必须在此独立拦截。
	if _host.is_response_blocked_until_turn_end(player.player_id):
		return result
	for equipment_variant: Variant in player.equipment.values():
		# 当前装备实体；同一响应时机已取消或判定失败的入口不能再次询问。
		var equipment_card: CardInstance = equipment_variant as CardInstance
		if equipment_card == null or excluded_card_uids.has(equipment_card.uid):
			continue
		# 当前装备所在槽位；被本次结算整体停用的槽位不建立独立询问。
		if ignored_equipment_slots.has(_find_equipment_slot_for_card(player, equipment_card)):
			continue
		# 当前装备源码；只有同时支持本响应模式并声明优先询问时才建立独立窗口。
		var equipment_definition: CardDefinition = GameDatabase.get_card_definition(equipment_card.definition_id)
		if equipment_definition == null or not equipment_definition.can_offer_equipment_response(_host, player.player_id, allowed_patterns) or not equipment_definition.uses_immediate_equipment_response_prompt():
			continue
		result = _host._serialize_choice_candidate(equipment_card, player.player_id, "equipment", true, str(GameDatabase.get_card(equipment_card.definition_id).get("slot", "")))
		result["response_title"] = GameSettings.resolve_instance_card_name(equipment_card.to_dict(), equipment_definition.get_metadata())
		result["response_prompt"] = equipment_definition.get_immediate_equipment_response_prompt()
		return result
	return result


## 构造指定玩家在同一响应模式集合下的私有候选；普通逐人响应与无懈同时响应共用此入口。
func _build_response_choice_candidates(player: PlayerState, allowed_patterns: Array[String], excluded_card_uids: Array[int] = [], ignored_equipment_slots: Array[String] = []) -> Array[Dictionary]:
	# 可序列化候选结果；只包含响应者本人可见的实体牌与公开装备入口。
	var candidates: Array[Dictionary] = []
	if player == null or not player.alive or player.out_of_game:
		return candidates
	# 回合域不可响应；候选层再拦一次，保证任何绕过 request_response_card_patterns 的调用方也拿到一致结论。
	if _host.is_response_blocked_until_turn_end(player.player_id):
		return candidates
	for card: CardInstance in player.get_playable_cards():
		if excluded_card_uids.has(card.uid):
			continue
		# 打出禁令（技能纯查询）；被否决的牌不进入任何响应窗口，因此真人界面、AI 响应与联机验证读取同一份候选。
		# 核心层不按区域预筛：木牛流马牌源是否可用由技能钩子自行按牌的所在区域决定。
		if not _host.validate_skill_card_action_permission(player.player_id, card, _host.CARD_ACTION_PLAY).is_empty():
			continue
		# 当前候选定义；普通杀与属性杀可共享 sha 响应模式。
		var definition: Dictionary = GameDatabase.get_card(card.definition_id)
		# 实体牌是否可直接响应；可直接响应时不要求额外点击转化技能。
		var provides_direct_response: bool = allowed_patterns.has(_get_provided_response_pattern(definition))
		# 响应转化技能ID；只有实体牌无法直接响应时才作为显式技能材料加入。
		var response_skill_id: String = "" if provides_direct_response else _get_response_conversion_skill_id(player.player_id, card, allowed_patterns)
		if provides_direct_response or not response_skill_id.is_empty():
			# 当前序列化候选；技能材料附带显式要求，客户端在点击技能前不会开放选择。
			var candidate: Dictionary = _host._serialize_choice_candidate(card, player.player_id, card.zone, true)
			if not response_skill_id.is_empty():
				candidate["required_response_skill_id"] = response_skill_id
			candidates.append(candidate)
	# 装备响应候选；每件装备源码自行判断响应模式和材料条件。
	for equipment_variant: Variant in player.equipment.values():
		# 当前装备实体；候选只作为发动入口，不会离开装备区。
		var equipment_card: CardInstance = equipment_variant as CardInstance
		if excluded_card_uids.has(equipment_card.uid):
			continue
		# 当前装备所在槽位；被本次结算整体停用的槽位不进入候选，避免无视防具时仍能发动防具响应。
		if ignored_equipment_slots.has(_find_equipment_slot_for_card(player, equipment_card)):
			continue
		# 当前装备定义；定义钩子返回 true 时加入同一响应窗口。
		var equipment_definition: CardDefinition = GameDatabase.get_card_definition(equipment_card.definition_id)
		# 装备自身是否提供响应入口；提供时不应再要求武将转化技能。
		var provides_equipment_response: bool = equipment_definition != null and equipment_definition.can_offer_equipment_response(_host, player.player_id, allowed_patterns)
		# 装备牌作为武将技能材料时同样必须显式点击技能。
		var response_skill_id: String = "" if provides_equipment_response else _get_response_conversion_skill_id(player.player_id, equipment_card, allowed_patterns)
		if provides_equipment_response or not response_skill_id.is_empty():
			# 当前装备候选；保留槽位并附加可选转化技能ID。
			var candidate: Dictionary = _host._serialize_choice_candidate(equipment_card, player.player_id, "equipment", true, str(GameDatabase.get_card(equipment_card.definition_id).get("slot", "")))
			if not response_skill_id.is_empty():
				candidate["required_response_skill_id"] = response_skill_id
			candidates.append(candidate)
	return candidates


## 在独立装备被取消或判定型装备失败后重开同一响应时机，并永久排除本次已经处理的装备 UID。
func _retry_response_after_equipment_attempt(context: Dictionary, responder_id: int, response_patterns: Array[String], equipment_uid: int) -> CardInstance:
	# 重试上下文；移除上一次选择标记，并把已处理装备加入本响应时机的排除集合。
	var retry_context: Dictionary = context.duplicate(true)
	retry_context.erase("selected_response_equipment_uid")
	retry_context.erase("immediate_response_equipment_uid")
	retry_context.erase("equipment_material_uids")
	# 已排除装备 UID；数组会跨多次判定型装备失败累积，但只作用于当前响应上下文。
	var excluded_response_candidate_uids: Array[int] = _host._int_array(retry_context.get("excluded_response_candidate_uids", []) as Array)
	if not excluded_response_candidate_uids.has(equipment_uid):
		excluded_response_candidate_uids.append(equipment_uid)
	retry_context["excluded_response_candidate_uids"] = excluded_response_candidate_uids
	# 原响应提示；上下文缺失时使用稳定通用文本，不把具体牌名硬编码进控制器。
	var response_prompt: String = str(context.get("response_prompt", "请选择是否响应。"))
	return request_response_card_patterns(responder_id, response_patterns, response_prompt, retry_context)


## 把可空响应牌转换为续接安全快照；空字典稳定表示本次明确放弃或响应失效。
func _serialize_optional_response_card(response_card: CardInstance) -> Dictionary:
	return response_card.to_dict() if response_card != null else {}


## 从续接上下文恢复可空响应牌；既有 UID 不会消耗新的实体编号。
func _deserialize_optional_response_card(response_card_data: Dictionary) -> CardInstance:
	return CardInstance.from_dict(response_card_data) if not response_card_data.is_empty() else null


## 应用一张已经完成移动的父牌响应结果；后续又产生选择时只续接目标完成，不重复执行牌效回调。
func _continue_consumed_card_response(rule_context: Dictionary, response_card: CardInstance) -> void:
	# 响应内容先登记父位置；子伤害没有选牌但仍有后续步骤时也不能提前发布目标After。
	var steps: Array[Callable] = [_apply_consumed_card_response, _finish_consumed_card_response]
	_host.run_rule_sequence(steps, {"rule_context":rule_context.duplicate(true), "response_card":_serialize_optional_response_card(response_card)})


## 已消费响应只执行一次；伤害、判定和技能等子流程在下一步骤前完成。
func _apply_consumed_card_response(sequence: RuleStepSequence) -> void:
	_host.effect_resolver.continue_response(sequence.context.rule_context, _deserialize_optional_response_card(sequence.context.response_card))


## 子内容全部结束后才完成父目标；取消、死亡与额外阶段不依靠全局无选择状态推测。
func _finish_consumed_card_response(sequence: RuleStepSequence) -> void:
	# 原父响应参数；包含目标是否由本入口收尾的显式契约。
	var rule_context: Dictionary = sequence.context.rule_context
	if bool(rule_context.get("complete_parent_target_after_response", false)):
		_host._complete_active_card_target(int(rule_context.get("parent_card_uid", -1)))


## 恢复判定型装备的异步响应结果；失败时排除本装备并重开原响应窗口，成功时按原技能、卡牌或装备路由继续。
func continue_async_equipment_judgment_response(context: Dictionary, response_card: CardInstance, failed_equipment_uid: int) -> void:
	if context.has("response_resolution_sequence_id"):
		# 原响应消费序列；已失效的判定不能恢复新请求。
		var sequence: RuleStepSequence = _host._rule_sequences.get(int(context.response_resolution_sequence_id)) as RuleStepSequence
		if sequence != null:
			sequence.context["equipment_response_card"] = _serialize_optional_response_card(response_card)
		return
	# 独立装备源码的兼容接收也进入步骤管线，等待重试和其子效果后再通知原调用者。
	_host.run_rule_sequence([Callable(self, "_continue_independent_equipment_response")], {"rule_context":context.duplicate(true), "response_card":_serialize_optional_response_card(response_card), "failed_equipment_uid":failed_equipment_uid})


## 独立装备判定完成后的结果接收；不登记第二套响应恢复类型。
func _continue_independent_equipment_response(sequence: RuleStepSequence) -> void:
	# 原响应规则上下文；保留其父牌、技能和已排除装备身份。
	var context: Dictionary = sequence.context.rule_context
	# 判定返回的逻辑牌；空结果会重新询问剩余合法候选。
	var response_card: CardInstance = _deserialize_optional_response_card(sequence.context.response_card)
	if response_card != null:
		_host._record_direct_response_from_context(context)
	else:
		response_card = _retry_response_after_equipment_attempt(context, int(context.get("responder_id", context.get("target_id", -1))), _host._string_array(context.get("response_patterns", [])), int(sequence.context.failed_equipment_uid))
		if _host.has_pending_card_choice() or _host._sequence_waits_for_child_judgment(sequence):
			return
	_dispatch_resolved_response(context, response_card, "auto")


## 把一次响应选择接入可等待消费与唯一接收路由；调用方无需手工登记失牌后的恢复状态。
func begin_response_choice(context: Dictionary, selected_uids: Array[int], response_patterns: Array[String], route: String) -> RefCounted:
	# 响应选择服务；运行期对象不写入网络或回放数据。
	var resolution: RefCounted = preload("res://scripts/core/response_choice_resolution_service.gd").new(_host)
	resolution.begin(context, selected_uids, response_patterns, route)
	return resolution


## 仅在响应全部窗口结束后调用原接收者；每个路由仍按稳定ID复核原技能或父牌。
func _dispatch_resolved_response(context: Dictionary, response_card: CardInstance, route: String) -> void:
	if _host.state == null or _host.state.game_over:
		return
	if context.has("rule_response_sequence_id"):
		# 结果槽仅属于原步骤；迟到应答不能找到新局或新技能序列。
		var response_sequence: RuleStepSequence = _host._rule_sequences.get(int(context.rule_response_sequence_id)) as RuleStepSequence
		if response_sequence != null:
			response_sequence.response_card = response_card
		return
	if route == "auto":
		if str(context.get("kind", "")) == "dying_response":
			# 原救援序列结果槽；消费完成后才允许其回复步骤继续。
			var sequence: RuleStepSequence = _host._rule_sequences.get(int(context.get("rescue_sequence_id", -1))) as RuleStepSequence
			if sequence != null:
				sequence.context["response_card"] = _serialize_optional_response_card(response_card)
			return
		if not str(context.get("skill_id", "")).is_empty():
			route = "skill"
		elif int(context.get("parent_card_uid", -1)) >= 0:
			route = "card"
		elif not str(context.get("equipment_definition_id", "")).is_empty():
			route = "equipment"
	if route == "skill":
		# 原技能实例；代次失效时不能继续新武将的同名技能。
		var skill: SkillDefinition = _host._resolve_skill_instance_from_context(context)
		if skill != null and skill.matches_character_generation(int(context.get("skill_character_generation", -1))) and skill.can_use_effect(bool(context.get("locked_skill_segment", false))):
			skill.continue_response(context, response_card)
	elif route == "card":
		_continue_consumed_card_response(context, response_card)
	elif route == "equipment":
		# 原装备源码；实体有效性由其稳定上下文再次复核。
		var definition: CardDefinition = GameDatabase.get_card_definition(str(context.get("equipment_definition_id", "")))
		if definition != null:
			definition.continue_equipment_response(_host, context, response_card)
	elif route == "negation":
		_host._continue_consumed_trick_negation(context, int(context.get("responder_id", -1)), bool(context.get("negated", false)), response_card)
	elif route == "simultaneous":
		if response_card != null:
			_host._continue_consumed_simultaneous_negation(context, int(context.get("responder_id", -1)), response_card)
		else:
			# 获胜候选在消费前失效；保持原奇偶状态重新询问，不错误结束原锦囊。
			var chain_result: Dictionary = _host._advance_trick_negation_chain(context)
			if not bool(chain_result.get("pending", false)):
				_host._finish_simultaneous_negation_submission(context)


## 按选择请求提交的 UID 消耗响应牌；再次校验区域和响应模式后进入弃牌堆并播放动画。
func _consume_response_card_uid(player_id: int, card_uid: int, response_pattern: String) -> CardInstance:
	return _consume_response_card_uid_patterns(player_id, card_uid, [response_pattern])


## 按候选响应模式集合消耗一张实体牌；用于【桃】与【酒】等共享时机但牌名不同的单一询问窗口。
## 本入口严格区分“使用”与“打出”：两者都经处理区进入弃牌堆，都不构成一次“弃置牌”动作。
func _consume_response_card_uid_patterns(player_id: int, card_uid: int, response_patterns: Array[String], equipment_material_uids: Array[int] = [], response_skill_id: String = "", response_context: Dictionary = {}) -> CardInstance:
	# 同步兼容入口；生产调用者持有结果对象，并在自己的下一步骤中读取完成结果。
	var resolution: RefCounted = begin_response_resolution(player_id, card_uid, response_patterns, equipment_material_uids, response_skill_id, response_context)
	return resolution.result if resolution.completed else null


## 创建可等待响应内容；结果对象不进入快照，由调用者的运行期步骤持有。
func begin_response_resolution(player_id: int, card_uid: int, response_patterns: Array[String], equipment_material_uids: Array[int] = [], response_skill_id: String = "", response_context: Dictionary = {}) -> RefCounted:
	# 唯一响应消费服务；普通牌、技能转化、无材料技能和装备方案共用此入口。
	var resolution: RefCounted = preload("res://scripts/core/response_resolution_service.gd").new(_host)
	resolution.begin(player_id, card_uid, response_patterns, equipment_material_uids, response_skill_id, response_context)
	return resolution


## 返回一张牌实际能够提供的响应模式；映射基于牌效语义，避免所有可被无懈的普通锦囊都被误当成【无懈可击】。
func _get_provided_response_pattern(definition: Dictionary) -> String:
	# 卡牌文件显式提供的响应模式；新增响应牌不需要登记牌效兼容映射。
	return str(definition.get("provided_response_pattern", ""))


## 解析一次响应请求的卡牌动作类别；优先读取内容层在响应上下文中显式声明的 response_action。
## 未显式声明时按响应模式回落：【无懈可击】【桃】【酒】只有“使用”一种合法动作，
## 【杀】与【闪】既可能被使用也可能被打出，必须由发起响应的内容显式声明，缺省按“打出”处理。
## response_patterns 故意声明为无类型 Array：内容层会以 ["shan"] 这类字面量数组直接调用本端口，
## 而 GDScript 的 Array[String] 形参在运行时拒绝无类型数组实参并抛错，因此这里只做逐元素字符串读取。
func resolve_response_action(response_context: Dictionary, response_patterns: Array) -> String:
	# 内容层显式声明；只接受两个稳定取值，非法值按未声明处理而不猜测语义。
	var declared_action: String = str(response_context.get("response_action", ""))
	if _host.CARD_ACTIONS.has(declared_action):
		return declared_action
	# 模式集合推导结果；【桃】与【酒】共享救援窗口时要求全部模式同为“使用”才成立。
	var deduced_action: String = ""
	for pattern_variant: Variant in response_patterns:
		# 当前响应模式；统一转为字符串后再查表，未登记模式（【杀】【闪】与扩展响应标签）一律按“打出”处理。
		var response_pattern: String = str(pattern_variant)
		# 当前响应模式的默认动作；缺失登记时回落到“打出”，保证未迁移内容行为不变。
		var pattern_action: String = str(_host.RESPONSE_PATTERN_ACTION_DEFAULTS.get(response_pattern, _host.DEFAULT_RESPONSE_ACTION))
		if deduced_action.is_empty():
			deduced_action = pattern_action
		elif deduced_action != pattern_action:
			return _host.DEFAULT_RESPONSE_ACTION
	return deduced_action if not deduced_action.is_empty() else _host.DEFAULT_RESPONSE_ACTION


## 返回一次卡牌动作对应的主体时机名；使用走 useCard，打出走 respond，两者互斥且不会同时派发。
func _get_card_action_main_timing(action: String) -> String:
	return "useCard" if action == _host.CARD_ACTION_USE else "respond"


## 返回一次卡牌动作对应的音频动作模式；两种动作共用同一份音效，该字段只影响解析与诊断。
func _get_card_action_voice_mode(action: String) -> String:
	return _host.VOICE_PLAY_MODE_USE if action == _host.CARD_ACTION_USE else _host.VOICE_PLAY_MODE_RESPOND


## 构造一次使用或打出的公开日志；动词由动作类别决定，实体牌名沿用统一牌名格式化。
func _build_card_action_log(player: PlayerState, card: CardInstance, action: String) -> String:
	return "%s%s%s。" % [_host.format_player_state_log_name(player), _get_card_action_verb(action), _host.format_card_log_name(card)]


## 返回动作类别对应的中文动词；日志是玩家判断“这张牌算使用还是打出”的唯一公开依据。
func _get_card_action_verb(action: String) -> String:
	return "使用了" if action == _host.CARD_ACTION_USE else "打出了"


## 判断玩家的一张当前拥有牌能否由任一已安装技能转化为本次响应；技能只声明合法性，不移动实体牌。
func _can_skill_convert_response_card(player_id: int, card: CardInstance, response_patterns: Array[String]) -> bool:
	return not _get_response_conversion_skill_id(player_id, card, response_patterns).is_empty()


## 返回首个能把指定材料转化为本次响应的已安装技能ID；空字符串表示没有合法转化入口。
func _get_response_conversion_skill_id(player_id: int, card: CardInstance, response_patterns: Array[String]) -> String:
	if card == null:
		return ""
	# 当前玩家的运行时技能表；按武将配置顺序稳定查找，保证多个转化技能并存时结果确定。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	for skill_variant: Variant in player_skills.values():
		# 当前转化技能；被动、触发和普通主动技能默认返回false。
		var skill: SkillDefinition = skill_variant as SkillDefinition
		if skill != null and skill.can_use_effect() and _host.can_use_acquired_skill(player_id, skill.get_id()) and skill.can_convert_response_card(card, response_patterns):
			return skill.get_id()
	return ""


## 返回一条响应选择中被点击装备的源码定义；普通手牌、失效装备或不支持当前模式时返回 null。
func _get_equipment_response_definition(choice_data: Dictionary, selected_uid: int) -> CardDefinition:
	# 选择者状态；装备必须仍位于其公开装备区。
	var player: PlayerState = _host.state.get_player(int(choice_data.get("chooser_id", -1)))
	if player == null:
		return null
	# 当前响应模式集合；由权威请求创建，客户端不能自行扩展。
	var response_patterns: Array[String] = _host._string_array((choice_data.get("context", {}) as Dictionary).get("response_patterns", []) as Array)
	for equipment_variant: Variant in player.equipment.values():
		# 当前装备实体；UID 必须与选择完全一致。
		var equipment_card: CardInstance = equipment_variant as CardInstance
		if equipment_card.uid != selected_uid:
			continue
		# 当前装备定义；再次调用候选钩子防止等待期间条件变化。
		var equipment_definition: CardDefinition = GameDatabase.get_card_definition(equipment_card.definition_id)
		# 当前装备所在槽位；本次结算整体停用的槽位不再是合法响应入口，迟到提交必须与候选阶段得到同一结论。
		if _read_ignored_equipment_slots(choice_data.get("context", {}) as Dictionary).has(_find_equipment_slot_for_card(player, equipment_card)):
			return null
		if equipment_definition != null and equipment_definition.can_offer_equipment_response(_host, player.player_id, response_patterns):
			return equipment_definition
		return null
	return null


## 消耗若干已经由装备源码验证的普通手牌，并生成按材料聚合花色与颜色的虚拟响应牌。
## 装备转化的响应同样区分“使用”与“打出”，材料经处理区进入弃牌堆，不构成一次“弃置牌”动作。
func consume_virtual_equipment_response(player_id: int, equipment_uid: int, material_card_uids: Array[int], response_pattern: String, virtual_card_definition_id: String, log_message: String, response_context: Dictionary = {}) -> CardInstance:
	# 材料角色；源码仍负责装备条件与数量，此处再次验证UID、区域和重复材料。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null or material_card_uids.is_empty() or response_pattern.is_empty() or virtual_card_definition_id.is_empty():
		return null
	# 原始材料实体与快照；生成方案不会提前移动或通知消费。
	var material_cards: Array[CardInstance] = []
	# 稳定原材料快照；用于等待后展示和来源判定。
	var material_snapshots: Array[Dictionary] = []
	# 去重身份；同一实体不得支付两份材料费用。
	var seen: Array[int] = []
	for material_uid: int in material_card_uids:
		# 当前普通手牌材料；装备响应定义已经限制其合法区域。
		var material: CardInstance = player.find_hand_card(material_uid)
		if material == null or seen.has(material_uid):
			return null
		seen.append(material_uid)
		material_cards.append(material)
		material_snapshots.append(material.to_dict())
	# 逻辑响应聚合；不继承多材料中的任一点数。
	var aggregate: Dictionary = VirtualCard.resolve_material_aggregate(material_cards)
	# 方案的逻辑代理；它不进入权威牌区域。
	var candidate: CardInstance = CardInstance.new(virtual_card_definition_id, str(aggregate.get("suit", "none")), 0)
	if candidate.suit == "none" and str(aggregate.get("color", "none")) != "none":
		candidate.color_override = str(aggregate.color)
	# 纯数据材料方案；由响应序列在前置窗口之后逐张消费。
	var plan: Dictionary = {"equipment_uid":equipment_uid, "material_uids":material_card_uids.duplicate(), "material_snapshots":material_snapshots, "candidate":candidate.to_dict(), "presentation_faces":ConvertedCardPresentation.build_faces(material_cards, virtual_card_definition_id), "log_message":log_message}
	# 当前装备选择归属的响应序列；只写入其方案，不创建第二个消费循环。
	var sequence: RuleStepSequence = _host._rule_sequences.get(int(response_context.get("response_resolution_sequence_id", -1))) as RuleStepSequence
	if sequence != null:
		sequence.context["equipment_response_plan"] = plan
		return candidate
	# 独立兼容调用同样经统一服务；只有同步完成时立即返回最终牌。
	var context: Dictionary = response_context.duplicate(true)
	context["equipment_response_plan"] = plan
	return _consume_response_card_uid_patterns(player_id, -1, [response_pattern], [], "", context)
