extends RefCounted

## 单次用牌的声明、动态目标、内容与材料收尾。所有子任务只经权威调度器推进。

## 对局提供唯一的状态、事件与选择入口，服务与所属控制器同寿命。
var _host: MatchController


## 每个对局只绑定自己的宿主，切换对局由控制器清理原有运行时。
func _init(host: MatchController) -> void:
	_host = host


## 更新一张活动卡牌共享结算上下文中的单个可序列化字段；装备源码不能直接访问控制器内部字典。
func set_active_card_resolution_value(parent_card_uid: int, key: String, value: Variant) -> bool:
	if not _host._active_card_resolutions.has(parent_card_uid) or key.is_empty():
		return false
	# 当前活动结算上下文；更新后写回以保证后续目标读取最新值。
	var resolution_context: Dictionary = _host._active_card_resolutions[parent_card_uid] as Dictionary
	resolution_context[key] = value
	_host._active_card_resolutions[parent_card_uid] = resolution_context
	return true


## 将一张仍处于使用生命周期的牌对指定目标标记为无效；只跳过该目标内容，不取消其他合法目标。
func exclude_card_target(card_uid: int, target_id: int, _reason: String = "") -> bool:
	if not _host._card_use_contexts.has(card_uid):
		return false
	# 当前使用牌共享上下文；目标必须仍属于最终目标数组，客户端不能借此排除未指定角色。
	var card_use_context: Dictionary = _host._card_use_contexts[card_uid] as Dictionary
	if not (card_use_context.get("target_ids", []) as Array).has(target_id):
		return false
	# 被排除目标数组；重复请求保持幂等并继续返回true，便于多个效果安全表达同一结果。
	var excluded_target_ids: Array = card_use_context.get("excluded_target_ids", []) as Array
	if not excluded_target_ids.has(target_id):
		excluded_target_ids.append(target_id)
	card_use_context["excluded_target_ids"] = excluded_target_ids
	_host._card_use_contexts[card_uid] = card_use_context
	return true


## 将一张仍处于使用生命周期的牌对指定目标标记为直击；响应流程会跳过该目标的可响应牌询问。
func add_card_direct_hit_target(card_uid: int, target_id: int, _reason: String = "") -> bool:
	if not _host._card_use_contexts.has(card_uid):
		return false
	# 当前使用牌共享上下文；只允许最终目标获得直击标记，避免伪造无关角色响应状态。
	var card_use_context: Dictionary = _host._card_use_contexts[card_uid] as Dictionary
	if not (card_use_context.get("target_ids", []) as Array).has(target_id):
		return false
	# 直击目标数组；重复追加保持幂等，后续【杀】和锦囊响应统一读取本字段。
	var direct_hit_target_ids: Array = card_use_context.get("direct_hit_target_ids", []) as Array
	if not direct_hit_target_ids.has(target_id):
		direct_hit_target_ids.append(target_id)
	card_use_context["direct_hit_target_ids"] = direct_hit_target_ids
	_host._card_use_contexts[card_uid] = card_use_context
	return true


## 为当前使用牌对指定目标累加伤害加值；数据保存在使用牌共享customArgs中并随目标内容读取。
func add_card_target_damage_bonus(card_uid: int, target_id: int, amount: int, _reason: String = "") -> bool:
	if amount == 0 or not _host._card_use_contexts.has(card_uid):
		return false
	# 当前使用牌上下文；只能修改仍属于最终目标数组的角色，避免技能向无关角色预埋伤害。
	var card_use_context: Dictionary = _host._card_use_contexts[card_uid] as Dictionary
	if not (card_use_context.get("target_ids", []) as Array).has(target_id):
		return false
	# 每目标参数字典；字符串目标ID保证网络与回放序列化后键语义稳定。
	var custom_args: Dictionary = (card_use_context.get("custom_args", {}) as Dictionary).duplicate(true)
	var target_args: Dictionary = (custom_args.get(str(target_id), {}) as Dictionary).duplicate(true)
	target_args["damage_bonus"] = int(target_args.get("damage_bonus", 0)) + amount
	custom_args[str(target_id)] = target_args
	card_use_context["custom_args"] = custom_args
	_host._card_use_contexts[card_uid] = card_use_context
	# 同步落到仍在等待提交的用牌修改窗口；只写共享上下文会被随后的结果提交用派发前快照覆盖。
	_publish_pending_custom_args(card_uid, str(target_id), "damage_bonus", amount)
	return true


## 返回当前使用牌对指定目标已经登记的伤害加值；没有活动上下文时返回0。
func get_card_target_damage_bonus(card_uid: int, target_id: int) -> int:
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	var custom_args: Dictionary = card_use_context.get("custom_args", {}) as Dictionary
	var target_args: Dictionary = custom_args.get(str(target_id), {}) as Dictionary
	return int(target_args.get("damage_bonus", 0))


## 替换一次正在结算的用牌的目标数组；供技能在异步恢复后把目标改写落到权威结算。
## 目标数组允许包含重复项：重复项表示该牌对该角色结算多次，与 normalize_targets 的保留重复项语义一致，
## 因此本入口不做去重，是否去重由技能按自身牌面语义决定。
## 同时写共享上下文与等待窗口，缺一不可：只写共享上下文会被提交时的派发前快照整体覆盖。
## 返回值：找到对应的活动用牌上下文并写入时返回true；牌已结算完毕或不存在时返回false且不产生副作用。
func replace_card_use_targets(card_uid: int, target_ids: Array[int], reason: String = "") -> bool:
	# 当前用牌共享上下文；牌不在结算中时静默失败，由调用方技能自行决定是否提示。
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	if card_use_context.is_empty():
		return false
	# 替换后的目标数组；保持调用方给出的顺序与重复项，控制器不额外排序或归一化。
	var replaced_target_ids: Array[int] = target_ids.duplicate()
	card_use_context["target_ids"] = replaced_target_ids
	# 改写来源标记；只作可追溯数据，不参与任何规则判定，供回放与测试断言确认改写由哪个技能发起。
	card_use_context["targets_replaced_reason"] = reason
	_host._card_use_contexts[card_uid] = card_use_context
	# 同步落到仍在等待提交的用牌修改窗口；只写共享上下文会被随后的结果提交用派发前快照覆盖。
	_publish_pending_target_ids(card_uid, replaced_target_ids)
	return true


## 为一名角色的一次用牌补记“不计入使用次数限制”的豁免历史；供技能在使用牌声明之后追加豁免。
## 与声明步骤（_card_use_step_declare）的写入口径完全一致：整局与出牌阶段两份豁免历史同时递增，
## 因此次数查询的净计数“使用 - 豁免”会减少，已经达到上限的牌族重新变为可用，无需改动任何校验分支。
## 上述两份同时递增仅适用于该角色自己的出牌阶段；阶段外用牌没有阶段使用记录，也不得追加阶段豁免。
## 只改次数统计，不修改已经发生的使用事实，不移动牌、不创建选择，也不广播状态快照。
## 幂等性由调用方技能负责：同一次用牌重复调用会重复豁免，使该牌族的可使用次数被额外放宽。
## 返回值：目标角色不存在或牌定义为空时返回false。
func mark_card_use_limit_exempt(player_id: int, card_definition_id: String) -> bool:
	if _host.state == null or card_definition_id.is_empty():
		return false
	# 目标角色；不存在时没有任何次数历史可以追加。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null:
		return false
	# 整局使用次数豁免；与声明步骤写入同一字段，保证历史口径完全一致。
	player.card_use_limit_exempt_history[card_definition_id] = int(player.card_use_limit_exempt_history.get(card_definition_id, 0)) + 1
	# 出牌阶段使用次数豁免；两份历史必须同时递增，否则整局限次与阶段限次会出现不一致的净计数。
	if _host.is_play_phase_of(player_id):
		player.play_phase_card_use_limit_exempt_history[card_definition_id] = int(player.play_phase_card_use_limit_exempt_history.get(card_definition_id, 0)) + 1
	return true


## 把异步恢复期间写入的目标改写同步到仍在等待提交的用牌修改窗口。
## 与 _publish_pending_custom_args 同一原因：使用牌时机的“派发”与“结果提交”是两个独立步骤，
## 技能在恢复回调里改写的目标必须同时落到该窗口的事件数据，否则提交时会用派发前快照整体覆盖共享上下文。
## 没有等待中的窗口时保持纯写入，不影响旧流程。
func _publish_pending_target_ids(card_uid: int, target_ids: Array[int]) -> void:
	# 等待中的使用牌修改窗口；同一张牌同一时刻至多有一个窗口处于等待应答状态。
	var pending_event: RuleEvent = _find_pending_card_timing_event(card_uid)
	if pending_event == null:
		return
	# 事件侧目标数组；与共享上下文使用同一份“保留重复项”协议。
	pending_event.data["target_ids"] = target_ids.duplicate()


## 把异步恢复期间写入的每目标自定义参数同步到仍在等待提交的用牌修改窗口。
## 使用牌时机的“派发”与“结果提交”是两个独立步骤：可选技能尚未应答时序列不会提交结果，
## 技能在恢复回调里写入的实时数据必须同时落到该窗口的事件数据，否则提交时会用派发前
## 快照整体覆盖共享上下文，技能效果静默失效。没有等待中的窗口时保持纯写入，不影响旧流程。
func _publish_pending_custom_args(card_uid: int, target_key: String, argument_name: String, amount: int) -> void:
	if amount == 0:
		return
	# 等待中的使用牌修改窗口；同一张牌同一时刻至多有一个窗口处于等待应答状态。
	var pending_event: RuleEvent = _find_pending_card_timing_event(card_uid)
	if pending_event == null:
		return
	# 事件侧每目标参数字典；与共享上下文使用同一套字符串目标键协议。
	var custom_args: Dictionary = (pending_event.data.get("custom_args", {}) as Dictionary).duplicate(true)
	var target_args: Dictionary = (custom_args.get(target_key, {}) as Dictionary).duplicate(true)
	target_args[argument_name] = int(target_args.get(argument_name, 0)) + amount
	custom_args[target_key] = target_args
	pending_event.data["custom_args"] = custom_args


## 返回当前正等待可选技能应答的使用牌修改窗口；没有等待中的窗口时返回null。
## 只扫描续接中的步骤序列，不新增需要跨帧维护或进入快照的运行时状态。
func _find_pending_card_timing_event(card_uid: int) -> RuleEvent:
	# 最近创建的候选序列身份；嵌套窗口取最内层，确保数据落到真正等待应答的那一个。
	var latest_sequence_id: int = -1
	# 最近创建的候选窗口事件；未命中任何序列时为null，调用方据此跳过同步。
	var latest_event: RuleEvent = null
	for sequence_id_variant: Variant in _host._rule_sequences.keys():
		# 当前序列身份；数值越大表示创建越晚。
		var sequence_id: int = int(sequence_id_variant)
		if sequence_id <= latest_sequence_id:
			continue
		# 当前序列；已结束或被取消的序列不持有等待窗口。
		var sequence: RuleStepSequence = _host._rule_sequences[sequence_id] as RuleStepSequence
		if sequence == null or sequence.waiting_event == null:
			continue
		# 事件数据契约；使用牌修改窗口固定携带卡牌UID与每目标自定义参数两组字段。
		if int(sequence.waiting_event.data.get("card_uid", -1)) != card_uid:
			continue
		if not sequence.waiting_event.data.has("custom_args"):
			continue
		latest_sequence_id = sequence_id
		latest_event = sequence.waiting_event
	return latest_event


## 记录一张牌收到的一次直接响应及响应者；只累计直接以该牌为父对象的实际打出，不递归计算响应牌受到的反响应。
func record_card_direct_response(card_uid: int, responder_id: int = -1) -> bool:
	if card_uid < 0 or not _host._card_use_contexts.has(card_uid):
		return false
	# 当前使用牌上下文；直接响应数在整张牌的全部目标间共享，适用于【决斗】连续打【杀】等流程。
	var card_use_context: Dictionary = _host._card_use_contexts[card_uid] as Dictionary
	card_use_context["direct_response_count"] = maxi(int(card_use_context.get("direct_response_count", 0)) + 1, 0)
	# 直接响应者ID序列；保留重复项，使同一角色在【决斗】中连续打出的多张【杀】仍逐张计数。
	var direct_response_player_ids: Array = (card_use_context.get("direct_response_player_ids", []) as Array).duplicate()
	direct_response_player_ids.append(responder_id)
	card_use_context["direct_response_player_ids"] = direct_response_player_ids
	_host._card_use_contexts[card_uid] = card_use_context
	return true


## 返回一张仍处于使用生命周期中的牌累计收到的直接响应数；生命周期外或无响应时返回0。
func get_card_direct_response_count(card_uid: int) -> int:
	return maxi(int((_host._card_use_contexts.get(card_uid, {}) as Dictionary).get("direct_response_count", 0)), 0)


## 返回除指定角色外的直接响应牌数量；用于“其他角色响应”语义，未知旧记录按其他角色处理以保持兼容。
func get_card_direct_response_count_excluding_player(card_uid: int, excluded_player_id: int) -> int:
	# 当前使用牌上下文；生命周期外没有可统计的响应。
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	# 响应者序列；每个元素对应一张实际打出的直接响应牌，同一角色可出现多次。
	var responder_ids: Array = card_use_context.get("direct_response_player_ids", []) as Array
	if responder_ids.is_empty():
		return get_card_direct_response_count(card_uid)
	# 排除指定角色后的响应牌数量；负数未知ID不会等于任何正常玩家ID。
	var result: int = 0
	for responder_id_variant: Variant in responder_ids:
		if int(responder_id_variant) != excluded_player_id:
			result += 1
	return result


## 返回一张仍处于使用生命周期中的牌的最终目标数；使用牌时机增删目标后读取最新权威数组。
func get_card_use_target_count(card_uid: int) -> int:
	return (_host._card_use_contexts.get(card_uid, {}) as Dictionary).get("target_ids", []).size()


## 从响应上下文登记对父牌的一次直接响应；缺少父牌UID的救援、装备询问和独立响应不会误计数。
func _record_direct_response_from_context(context: Dictionary) -> void:
	record_card_direct_response(int(context.get("parent_card_uid", -1)), int(context.get("responder_id", -1)))


## 判断卡牌是否使用统一逐目标游标结算；装备、延时锦囊与五谷保留各自的整牌上下文。
func _uses_active_target_resolution(definition: Dictionary, target_ids: Array[int]) -> bool:
	# 卡牌文件声明的结算模式；per_target 逐目标创建 content，whole 一次读取完整目标数组。
	var resolution_mode: String = str(definition.get("resolution_mode", "per_target"))
	return not target_ids.is_empty() and resolution_mode == "per_target"


## 建立一张牌的逐目标结算上下文；目标游标在创建任何异步请求前写入，恢复时不会重复处理上一目标。
func _begin_active_card_resolution(card: CardInstance, actor_id: int, target_ids: Array[int], card_use_event_id: int = -1) -> void:
	# 当前卡牌定义；【杀】需要把酒加值、属性和无视防具状态保存为整张牌共享参数。
	var definition: Dictionary = GameDatabase.get_card(card.definition_id)
	# 活动结算上下文；target_index 指向下一名未开始结算的目标，current_target_id 表示正在等待响应的目标。
	var resolution_context: Dictionary = {
		"parent_card_uid":card.uid,
		"card_use_event_id":card_use_event_id,
		"actor_id":actor_id,
		"card_definition_id":card.definition_id,
		"target_ids":target_ids.duplicate(),
		"target_index":0,
		"current_target_id":-1,
		"virtual_storage":((_host._card_use_contexts.get(card.uid, {}) as Dictionary).get("virtual_storage", {}) as Dictionary).duplicate(true),
	}
	# 完整目标语义始终保留；普通牌无需读取，角色顺序敏感的卡牌可直接复用。
	resolution_context["effect_target_ids"] = target_ids.duplicate()
	# 当前卡牌源码；牌族共享参数由对应文件或共享组件写入，控制器不识别 effect_id。
	var source_definition: CardDefinition = GameDatabase.get_card_definition(card.definition_id)
	if source_definition != null:
		source_definition.configure_resolution_context(_host, card, actor_id, resolution_context)
		# 完整声明目标；角色语义辅助目标只在此写入共享上下文，后续目标时机继续只遍历实际结算目标。
		var requested_targets_context: Dictionary = _host._card_use_contexts.get(card.uid, {}) as Dictionary
		source_definition.configure_requested_target_context(_host, card, actor_id, requested_targets_context.get("requested_target_ids", target_ids) as Array[int], resolution_context)
	_host._active_card_resolutions[card.uid] = resolution_context
	if source_definition != null and source_definition.on_resolution_started(_host, card, actor_id, resolution_context):
		return


## 标记活动卡牌的当前目标已经完成并继续下一目标；没有活动上下文时兼容旧单目标调用并直接收尾。
func _complete_active_card_target(parent_card_uid: int) -> void:
	if not _host._active_card_resolutions.has(parent_card_uid):
		_host._finalize_processing_card(parent_card_uid)
		return
	# 当前活动上下文；清除目标标记后保留已经递增的下一目标游标。
	var resolution_context: Dictionary = _host._active_card_resolutions[parent_card_uid] as Dictionary
	# 当前目标 ID；异步响应或选择结束时在清除标记前补齐 useCardToEnd、After 与【杀】尾部。
	var completed_target_id: int = int(resolution_context.get("current_target_id", -1))
	if completed_target_id >= 0:
		_finish_card_target_lifecycle(parent_card_uid, completed_target_id, int(resolution_context.get("card_use_event_id", -1)))
	resolution_context["current_target_id"] = -1
	_host._active_card_resolutions[parent_card_uid] = resolution_context


## 构造使用牌与逐目标时机共享的标准数据；数组和字典均深复制，触发器修改后必须由专用执行函数显式写回。
func _build_card_use_timing_data(card_uid: int, target_id: int = -1) -> Dictionary:
	# 当前使用牌上下文；缺失时返回最小 UID 数据供取消或异常收尾记录。
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	return {
		"card_uid":card_uid,
		"card_id":str(card_use_context.get("card_definition_id", "")),
		# 逻辑牌花色与颜色；供“成为某花色/颜色牌的目标”类内容读取，例如【弃和】比较来牌花色与手牌花色。
		# 取值按多材料聚合结果：同花色材料取该花色，多花色同色材料取颜色且花色为 none，无材料虚拟牌两者均为 none。
		"card_suit":str(card_use_context.get("card_suit", "none")),
		"card_color":str(card_use_context.get("card_color", "none")),
		"target_id":target_id,
		"target_ids":(card_use_context.get("target_ids", []) as Array).duplicate(),
		"excluded_target_ids":(card_use_context.get("excluded_target_ids", []) as Array).duplicate(),
		"direct_hit_target_ids":(card_use_context.get("direct_hit_target_ids", []) as Array).duplicate(),
		"custom_args":(card_use_context.get("custom_args", {}) as Dictionary).duplicate(true),
		"virtual_storage":(card_use_context.get("virtual_storage", {}) as Dictionary).duplicate(true),
	}


## 返回当前使用牌保存的虚拟扩展存储副本；实体牌或已完成牌效返回空字典，调用方不得修改核心上下文。
func get_card_virtual_storage(card_uid: int) -> Dictionary:
	# 使用牌生命周期上下文；只有仍在结算中的逻辑牌保留扩展存储。
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	return (card_use_context.get("virtual_storage", {}) as Dictionary).duplicate(true)


## 开始一名目标的牌效生命周期；同时为【杀】派发 shaBefore 与 shaBegin，任一取消都会产生对应取消时机。
func _begin_card_target_lifecycle(card_uid: int, target_id: int, parent_event_id: int) -> bool:
	# 当前逐目标共享上下文；同一目标异步恢复时不会重复派发 Before 与 Begin。
	var resolution_context: Dictionary = _host._active_card_resolutions.get(card_uid, {}) as Dictionary
	if bool(resolution_context.get("target_lifecycle_started", false)) and not bool(resolution_context.get("target_lifecycle_finished", false)) and int(resolution_context.get("current_target_id", -1)) == target_id:
		return true
	# 当前使用牌上下文与使用者；player 角色对应使用者，target 角色对应当前生效目标。
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	# 当前目标的时机数据；后续窗口读取前一窗口的最终修改。
	var timing_data: Dictionary = _build_card_use_timing_data(card_uid, target_id)
	# 当前牌定义；effect_id=slash 的三种【杀】共享专属时机。
	var definition: Dictionary = GameDatabase.get_card(str(card_use_context.get("card_definition_id", "")))
	# 本目标的生命周期窗口；数据声明次序，公共步骤负责逐个等待。
	var timing_names: Array[String] = ["useCardToBefore", "useCardToBegin"]
	if str(definition.get("effect_id", "")) == "slash":
		timing_names.append_array(["shaBefore", "shaBegin"])
	resolution_context["target_lifecycle_started"] = true
	resolution_context["target_lifecycle_finished"] = false
	_host._active_card_resolutions[card_uid] = resolution_context
	_run_card_lifecycle_timings(card_uid, target_id, parent_event_id, timing_names, timing_data, true)
	return not (_host._card_use_contexts.get(card_uid, {}) as Dictionary).get("excluded_target_ids", []).has(target_id)


## 完成一名目标的牌效生命周期；异步和同步路径共用标记，确保 useCardToEnd、After 与 shaEnd、After 只派发一次。
func _finish_card_target_lifecycle(card_uid: int, target_id: int, parent_event_id: int) -> void:
	# 当前逐目标共享上下文；未开始或已经完成时不补造事件。
	var resolution_context: Dictionary = _host._active_card_resolutions.get(card_uid, {}) as Dictionary
	if not bool(resolution_context.get("target_lifecycle_started", false)) or bool(resolution_context.get("target_lifecycle_finished", false)):
		return
	# 当前使用牌上下文与使用者；用于角色关系匹配和牌族判断。
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	# 当前目标的结束数据；尾部技能按固定次序逐项完成。
	var timing_data: Dictionary = _build_card_use_timing_data(card_uid, target_id)
	# 牌定义；杀族追加专属End与After，其余牌只使用公共逐目标窗口。
	var definition: Dictionary = GameDatabase.get_card(str(card_use_context.get("card_definition_id", "")))
	# 本目标的收尾窗口；先登记完成标记，防止嵌套结算重新进入同一尾部。
	var timing_names: Array[String] = []
	if str(definition.get("effect_id", "")) == "slash":
		timing_names.append_array(["shaEnd", "shaAfter"])
	timing_names.append_array(["useCardToEnd", "useCardToAfter"])
	resolution_context["target_lifecycle_finished"] = true
	_host._active_card_resolutions[card_uid] = resolution_context
	_run_card_lifecycle_timings(card_uid, target_id, parent_event_id, timing_names, timing_data)


## 把一个生命周期组展开为可暂停的内容步骤；每次时机结果读取都发生在其子结算结束后。
func _run_card_lifecycle_timings(card_uid: int, target_id: int, parent_event_id: int, timing_names: Array[String], timing_data: Dictionary, cancel_body: bool = false) -> void:
	# 当前原生内容持有生命周期结果；内部子牌仍可继续。
	var pause_owner_id: int = _host.event_scheduler.get_current_event_id()
	# 独立内容令牌；仅此生命周期释放，不恢复选择或全局暂停。
	var pause_token_id: int = _host.event_scheduler.pause_registry.acquire("rule_content", pause_owner_id, "card_lifecycle", false)
	# 声明式步骤；每个窗口单独派发，最后一项也必须读取异步取消结果。
	var steps: Array[Callable] = []
	# 当前生命周期时机名；声明顺序就是等待与发布顺序，不在恢复时重排。
	for timing_name: String in timing_names:
		steps.append(Callable(self, "_emit_card_lifecycle_step").bind(timing_name))
	steps.append(_finish_card_lifecycle_step)
	steps.append(Callable(self, "_release_card_content_sequence").bind(pause_token_id))
	if _host.run_rule_sequence(steps, {"card_uid":card_uid, "target_id":target_id, "parent_event_id":parent_event_id, "timing_data":timing_data, "cancel_body":cancel_body, "pause_token_id":pause_token_id}) < 0:
		_host.event_scheduler.pause_registry.resolve(pause_token_id, "card_lifecycle_unavailable")


## 等待前一窗口后派发下一窗口；只读规则数据与稳定ID，不保存实体卡牌引用。
func _emit_card_lifecycle_step(sequence: RuleStepSequence, timing_name: String) -> void:
	if not _read_card_lifecycle_result(sequence):
		return
	# 当前使用牌上下文；清理后的旧序列没有权力重新创建时机。
	var card_use_context: Dictionary = _host._card_use_contexts.get(int(sequence.context.get("card_uid", -1)), {}) as Dictionary
	if card_use_context.is_empty():
		_release_card_content_sequence(sequence, int(sequence.context.get("pause_token_id", -1)))
		sequence.finish()
		return
	# 使用者；全局窗口和目标窗口采用同一角色归属。
	var actor_id: int = int(card_use_context.get("actor_id", -1))
	sequence.wait_for_timing(_host._emit_rule_timing(timing_name, actor_id, actor_id, int(sequence.context.get("target_id", -1)), sequence.context.get("timing_data", {}) as Dictionary, int(sequence.context.get("parent_event_id", -1))))


## 最后一个窗口同样需要等待后提交结果；不能因为没有下个窗口而遗漏取消。
func _finish_card_lifecycle_step(sequence: RuleStepSequence) -> void:
	_read_card_lifecycle_result(sequence)


## 读取上一窗口最终数据；主体取消只排除对应范围，保留牌材料回收与取消通知。
func _read_card_lifecycle_result(sequence: RuleStepSequence) -> bool:
	if bool(sequence.context.get("lifecycle_stopped", false)):
		return false
	# 原始规则窗口；首次步骤没有前置结果，直接继续。
	var event: RuleEvent = sequence.waiting_event
	if event == null:
		return true
	sequence.waiting_event = null
	sequence.context["timing_data"] = event.data.duplicate(true)
	if not bool(sequence.context.get("cancel_body", false)) or not (event.cancelled or event.neutralized):
		return true
	# 原牌身份；目标取消不能结束其他目标的效果。
	var card_uid: int = int(sequence.context.get("card_uid", -1))
	# 目标范围；负数代表整牌主体取消。
	var target_id: int = int(sequence.context.get("target_id", -1))
	# 暂停后重新读取的共享上下文；避免旧快照覆盖其他子技能的合法修改。
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	sequence.context["lifecycle_stopped"] = true
	if card_use_context.is_empty():
		return false
	if target_id < 0:
		card_use_context["cancelled"] = true
		card_use_context["cancel_reason"] = event.termination_reason
	else:
		# 当前已排除目标；重复取消只保留一次身份。
		var excluded_target_ids: Array = card_use_context.get("excluded_target_ids", []) as Array
		if not excluded_target_ids.has(target_id):
			excluded_target_ids.append(target_id)
		card_use_context["excluded_target_ids"] = excluded_target_ids
		# 被取消目标不再派发成功End/After；取消通知仍可包含自己的子选择。
		var resolution_context: Dictionary = _host._active_card_resolutions.get(card_uid, {}) as Dictionary
		resolution_context["target_lifecycle_finished"] = true
		_host._active_card_resolutions[card_uid] = resolution_context
	_host._card_use_contexts[card_uid] = card_use_context
	if target_id >= 0:
		sequence.wait_for_timing(_host._emit_rule_timing("shaCancelled" if event.name.begins_with("sha") else "useCardToCancelled", event.player_id, event.source_id, target_id, event.data, int(sequence.context.get("parent_event_id", -1))))
	return false


## 从无懈可击未抵消的当前目标重新进入效果；恢复键保证本次不会再次创建相同目标的无懈询问。
func _resume_active_card_target(parent_card_uid: int) -> void:
	if not _host._active_card_resolutions.has(parent_card_uid):
		_host._finalize_processing_card(parent_card_uid)
		return
	# 当前活动上下文；current_target_id 在目标响应完成前保持不变。
	var resolution_context: Dictionary = _host._active_card_resolutions[parent_card_uid] as Dictionary
	# 原始处理区卡牌；旧选择恢复时牌已离区则终止上下文。
	var parent_card: CardInstance = _host._find_processing_card(parent_card_uid)
	if parent_card == null:
		_host._active_card_resolutions.erase(parent_card_uid)
		return
	# 当前目标 ID；无有效目标说明上下文已经由其他恢复路径推进。
	var target_id: int = int(resolution_context.get("current_target_id", -1))
	if target_id < 0:
		return
	# 恢复后的单目标效果结果；卡牌源码可从共享上下文恢复双目标或整张牌特有语义。
	var destination: String = _host.effect_resolver.resolve_target(parent_card, int(resolution_context.get("actor_id", -1)), target_id, resolution_context)
	if destination == "pending" or _host.has_pending_card_choice() or _host.state.game_over:
		return
	_complete_active_card_target(parent_card_uid)


## 按配置 ID 返回玩家当前装备实体；可选装备触发使用实体 UID 防止等待期间替换装备后误发动。
func _get_equipment_card_by_definition(player_id: int, definition_id: String) -> CardInstance:
	# 指定玩家；不存在时没有可发动装备。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null:
		return null
	for card_variant: Variant in player.equipment.values():
		# 当前装备实体；定义 ID 匹配时返回原对象供只读校验和候选序列化。
		var equipment_card: CardInstance = card_variant as CardInstance
		if equipment_card.definition_id == definition_id:
			return equipment_card
	return null


## 创建一张虚拟牌并使用；单材料转化继承材料花色点数，多材料转化按材料聚合花色与颜色。
## 可选规则覆写只表达技能的距离、次数或目标上限修正，材料真实花色与颜色由本入口强制写入并参与最终目标校验。
func execute_virtual_card_use(actor_id: int, virtual_card_definition_id: String, material_card_uids: Array[int], target_ids: Array[int], log_message: String, rule_overrides: Dictionary = {}, virtual_storage: Dictionary = {}, declaration: Dictionary = {}) -> bool:
	if virtual_card_definition_id.is_empty() or material_card_uids.is_empty():
		return false
	# 单材料转化牌的花色；多材料时改由材料聚合结果覆盖。
	var virtual_suit: String = "none"
	# 单材料转化牌的点数；默认0表示多材料虚拟牌没有可继承点数。
	var virtual_rank: int = 0
	# 多材料聚合颜色；空字符串表示颜色可直接由聚合花色推导，例如两张黑桃当【杀】。
	var virtual_color_override: String = ""
	if material_card_uids.size() == 1:
		# 唯一材料牌；允许来自手牌、木牛“粮”或装备区，lose子事件仍会再次复核区域。
		var single_material: CardInstance = _find_owned_virtual_material(actor_id, material_card_uids[0])
		if single_material == null:
			return false
		virtual_suit = single_material.suit
		virtual_rank = single_material.rank
	else:
		# 多材料牌实体；每张材料必须在创建代理前仍归使用者所有，否则无法确定本次真实花色与颜色。
		var material_cards: Array[CardInstance] = []
		for material_card_uid: int in material_card_uids:
			# 当前材料实体；缺失即拒绝本次使用，避免按猜测颜色指定目标。
			var material_card: CardInstance = _find_owned_virtual_material(actor_id, material_card_uid)
			if material_card == null:
				return false
			material_cards.append(material_card)
		# 材料聚合结果；同花色视为该花色，同色不同花色保留颜色但无花色，异色无色。
		var material_aggregate: Dictionary = VirtualCard.resolve_material_aggregate(material_cards)
		virtual_suit = str(material_aggregate.get("suit", "none"))
		# 聚合颜色覆写；花色已能表达颜色时保持空字符串，只有“某色无花色”才写入。
		if virtual_suit == "none" and str(material_aggregate.get("color", "none")) != "none":
			virtual_color_override = str(material_aggregate.get("color", "none"))
	# 逻辑代理实体；只在本次CardUseEvent的处理区生命周期内存在。
	# 它只承担规则语义（聚合花色、聚合颜色、点数与目标合法性），展示身份全部交给逐张材料载体，
	# 因此不再在代理上写入 last_hand_view_as_* 展示字段——那会让“逻辑牌本身”变成额外的第二张牌面。
	var virtual_card: CardInstance = CardInstance.new(virtual_card_definition_id, virtual_suit, virtual_rank)
	virtual_card.color_override = virtual_color_override
	virtual_card.zone = "void"
	virtual_card.owner_id = -1
	# 本次被消耗的材料实体；必须在任何材料离开原区域之前收集：
	# 材料一旦离开手牌区，其花色点数与“手牌视为”状态会被移牌服务复位，届时读不到真实牌面。
	var presentation_materials: Array[CardInstance] = []
	for material_card_uid: int in material_card_uids:
		# 当前材料实体；缺失表示材料已不可用，直接拒绝本次使用，而不是按猜测牌面生成表现。
		var presentation_material: CardInstance = _find_owned_virtual_material(actor_id, material_card_uid)
		if presentation_material == null:
			return false
		presentation_materials.append(presentation_material)
	# 逐张材料展示牌面；有实体材料的转化牌一律按“材料牌面 + 逻辑牌标签”呈现，不再额外绘制逻辑牌本身。
	# 单材料与多材料共用同一构造路径，因此单材料转化的视觉结果与改动前逐字段一致。
	var presentation_faces: Array[Dictionary] = ConvertedCardPresentation.build_faces(presentation_materials, virtual_card_definition_id)
	# 虚拟牌规范目标；技能附加目标数后的多目标【杀】同样必须按使用者起算的顺时针顺序结算，不能保留点击顺序。
	var normalized_target_ids: Array[int] = _host.card_rules.normalize_targets(actor_id, virtual_card, target_ids)
	# 最终规则覆写；复制技能参数后用真实代理牌颜色覆盖同名字段，禁止调用方伪造材料颜色绕过来牌限制。
	var validated_rule_overrides: Dictionary = rule_overrides.duplicate(true)
	validated_rule_overrides["card_color"] = virtual_card.get_color()
	# 虚拟牌最终合法性；在移动任何材料或创建处理区表现前统一复核次数、距离、目标组合与目标技能免疫。
	if _host.card_rules.validate_virtual_use(actor_id, virtual_card_definition_id, normalized_target_ids, validated_rule_overrides) != "":
		return false
	_host._ensure_card_movement()
	# 新代理未登记任何标准区域；进入处理区是无lose/gain的原子实体创建，真实材料由父用牌序列独立消费。
	if _host.card_movement.move_card(virtual_card, "processing", -1, "virtual_card_begin", _host.state.current_event_id) == null:
		return false
	if not log_message.is_empty():
		_host.add_log(log_message)
	_execute_card_use(actor_id, virtual_card, normalized_target_ids, material_card_uids, true, target_ids, virtual_storage, presentation_faces, false, declaration)
	return true


## 使用一张没有实体材料的虚拟牌；用于以体力等非牌资源为费用的“视为使用”技能，virtual_storage可携带连续结算稳定标签。
func execute_cardless_virtual_card_use(actor_id: int, virtual_card_definition_id: String, target_ids: Array[int], log_message: String = "", rule_overrides: Dictionary = {}, virtual_storage: Dictionary = {}, declaration: Dictionary = {}) -> bool:
	if _host.state == null or _host.state.game_over or virtual_card_definition_id.is_empty():
		return false
	# 无花色无点数代理牌；其只存在于本次CardUseEvent处理区生命周期，不会成为牌堆实体。
	var virtual_card: CardInstance = CardInstance.new(virtual_card_definition_id, "none", 0)
	virtual_card.zone = "void"
	virtual_card.owner_id = -1
	# 经卡牌规则排序后的最终目标ID；后续用牌事件只消费该强类型数组。
	# 规则覆写必须一并传入：视为牌的目标模式可能取自另一张牌的定义补丁，
	# 若这里用未打补丁的定义展开，就会与紧随其后的合法性复核各用一套 target_mode 而互相否决。
	var normalized_target_ids: Array[int] = _host.card_rules.normalize_targets(actor_id, virtual_card, target_ids, rule_overrides)
	# 本次无材料虚拟牌的规则覆写副本；加入无色事实后进行最终合法性复核。
	var validated_rule_overrides: Dictionary = rule_overrides.duplicate(true)
	validated_rule_overrides["card_color"] = "none"
	if _host.card_rules.validate_virtual_use(actor_id, virtual_card_definition_id, normalized_target_ids, validated_rule_overrides) != "":
		return false
	_host._ensure_card_movement()
	# 新代理未登记任何标准区域；进入处理区是无lose/gain的原子实体创建，真实材料由父用牌序列独立消费。
	if _host.card_movement.move_card(virtual_card, "processing", -1, "virtual_card_begin", _host.state.current_event_id) == null:
		return false
	if not log_message.is_empty():
		_host.add_log(log_message)
	_execute_card_use(actor_id, virtual_card, normalized_target_ids, [], true, target_ids, virtual_storage, [], false, declaration)
	return true


## 把位于摸牌堆或弃牌堆的实体牌作为一次**真实用牌**结算。
##
## 【为什么必须新建】既有两条通路都不合格：
## ① `_equip_conquest_enemy_from_piles` 是私有函数（技能不可调用）且直接 `equip_from_processing`，
##    完全绕过 useCard 时机、次数上限与目标校验；
## ② 两个虚拟牌入口只接受「虚拟牌定义」，无法使用牌堆里已经存在的**实体牌**。
##
## 【执行顺序】与普通出牌同源：权威定位 → 区域校验 → 目标归一化 → 合法性复核 → 统一移牌进处理区 → 完整用牌管线。
## 因此 `useCard*` 时机、出牌阶段次数上限、距离与目标存活校验全部照常生效；
## 牌进入处理区后由卡牌自身的 `resolve` 决定最终去向（装备牌会调用 `equip_from_processing`）。
##
## 【限制】只接受**牌堆两个区域**中的牌：本端口的用途是「使用牌堆里的牌」，
## 手牌、装备区、判定区的牌各自有既有通路，混用会让「这张牌到底从哪来」变得不可追溯。
## 返回true表示请求已受理；处理区移动和原生用牌子树由父步骤等待，提交前再次复核原角色与目标。
func execute_pile_card_use(actor_id: int, card_uid: int, target_ids: Array[int], rule_overrides: Dictionary = {}, virtual_storage: Dictionary = {}) -> bool:
	if _host.state == null or _host.state.game_over:
		return false
	# 行动者状态；死亡或离场角色不能使用任何牌。
	var actor: PlayerState = _host.state.get_player(actor_id)
	if actor == null or not actor.alive or actor.out_of_game:
		return false
	# 牌的权威位置；缺失表示该 UID 不在任何区域。
	var location: Dictionary = _host._find_card_location_by_uid(card_uid)
	if location.is_empty():
		return false
	# 被使用的实体牌；位置查询已保证存在，此处仍显式判空以防御异常历史数据。
	var card: CardInstance = location.get("card") as CardInstance
	if card == null:
		return false
	# 所在区域；只允许牌堆两个区域，其他区域走各自的既有通路。
	var zone: String = str(location.get("zone", ""))
	if zone != "draw_pile" and zone != "discard_pile":
		return false
	# 目标归一化；规则覆写必须一并传入，否则会与紧随其后的复核各用一套 target_mode 而互相否决。
	var normalized_target_ids: Array[int] = _host.card_rules.normalize_targets(actor_id, card, target_ids, rule_overrides)
	# 完整合法性复核（含次数上限、距离、目标存活）；非空字符串即拒绝原因。
	# 牌堆实体不属于使用者手牌，不能使用要求持牌的 validate_use；复用不要求材料的同源目标和次数校验。
	# 颜色取实际实体牌，并先执行使用禁令，避免牌堆路径绕过作用于非手牌的技能限制。
	var pile_rule_overrides: Dictionary = rule_overrides.duplicate(true)
	pile_rule_overrides["card_color"] = card.get_color()
	if not _host.validate_skill_card_action_permission(actor_id, card, CardDefinition.CARD_ACTION_USE).is_empty():
		return false
	if not _host.card_rules.validate_virtual_use(actor_id, card.definition_id, normalized_target_ids, pile_rule_overrides).is_empty():
		return false
	# 原角色与牌堆来源快照；先等待入处理区，再提交原生用牌子树。
	var generation: int = actor.character_generation
	# 声明目标数组；异步前置结束后按原目标复核，不重新选取替代目标。
	var declared_target_ids: Array[int] = target_ids.duplicate()
	_host.run_rule_sequence([
		func(sequence: RuleStepSequence) -> void: sequence.effect_result = _host.begin_card_move(card_uid, "processing", -1, "pile_card_use", {"source_zone":zone, "source_player_id":-1}),
		func(sequence: RuleStepSequence) -> void:
			if sequence.effect_result == null or sequence.effect_result.count != 1:
				return
			# 原使用者；入处理区期间死亡或换将时只回收已移入的原材料。
			var current_actor: PlayerState = _host.state.get_player(actor_id)
			# 当前原实体；其他效果取得后不再消费。
			var current_card: CardInstance = _host._find_processing_card(card_uid)
			if current_card == null:
				return
			if current_actor == null or not current_actor.alive or current_actor.out_of_game or current_actor.character_generation != generation or not _host.validate_skill_card_action_permission(actor_id, current_card, CardDefinition.CARD_ACTION_USE).is_empty() or not _host.card_rules.validate_virtual_use(actor_id, current_card.definition_id, normalized_target_ids, pile_rule_overrides).is_empty():
				_host._move_to_discard(current_card, -2, false)
				return
			_execute_card_use(actor_id, current_card, normalized_target_ids, [], false, declared_target_ids, virtual_storage, [], true),
	])
	return true


## 随机使用摸牌堆中的一张装备牌；没有装备牌时返回 false 且不消耗随机数。
##
## 【随机源】候选下标必须经 `pick_random_candidate_index` 取得并写入 `random_history`，
## 否则回放与联机对局无法复现同一张被使用的牌（本项目禁止在规则层直接调用 `randi()`）。
## 【目标】装备牌的目标模式固定为 `self`，因此目标数组恒为使用者本人。
func use_random_equipment_card_from_draw_pile(player_id: int, reason: String = "use_random_pile_equipment") -> bool:
	if _host.state == null or _host.state.game_over:
		return false
	# 行动者状态；死亡或离场角色不能使用任何牌。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		return false
	# 摸牌堆中的全部装备牌 UID；顺序固定为牌堆顺序，保证候选枚举可复现。
	var candidate_uids: Array[int] = []
	for card: CardInstance in _host.state.draw_pile:
		if str(GameDatabase.get_card(card.definition_id).get("type", "")) == "equipment":
			candidate_uids.append(card.uid)
	if candidate_uids.is_empty():
		_host.add_log("%s的%s未找到可使用的装备牌。" % [_host.format_player_state_log_name(player), _host.format_log_reason(reason)])
		return false
	# 权威随机下标；历史数据记录来源与候选数，便于回放核对。
	var selected_index: int = _host.pick_random_candidate_index(candidate_uids.size(), "use_random_pile_equipment", {"player_id":player_id, "reason":reason, "candidate_count":candidate_uids.size()})
	if selected_index < 0 or selected_index >= candidate_uids.size():
		return false
	# 被选中的装备牌 UID；随后走与普通出牌同源的真实用牌管线。
	var selected_uid: int = candidate_uids[selected_index]
	# 装备牌的目标模式为 self，因此目标固定为使用者本人。
	var equipment_target_ids: Array[int] = [player_id]
	if not execute_pile_card_use(player_id, selected_uid, equipment_target_ids, {"ignore_phase_limit":true}, {"source_skill_id":reason}):
		return false
	_host.add_log("%s因%s随机使用了摸牌堆中的一张装备牌。" % [_host.format_player_state_log_name(player), _host.format_log_reason(reason)])
	return true


## 按 UID 查找玩家可作为转化材料的当前拥有牌；支持普通手牌、木牛“粮”与已装备牌。
func _find_owned_virtual_material(player_id: int, card_uid: int) -> CardInstance:
	# 材料持有者；不存在时不能从任何区域提供转化材料。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null:
		return null
	# 手牌与木牛“粮”属于统一可使用牌源；命中后直接返回实体对象供只读校验或统一移动。
	var playable_card: CardInstance = player.find_playable_card(card_uid)
	if playable_card != null:
		return playable_card
	for equipment_variant: Variant in player.equipment.values():
		# 当前装备实体；只按稳定 UID 命中，不依赖槽位或卡牌定义名称。
		var equipment_card: CardInstance = equipment_variant as CardInstance
		if equipment_card.uid == card_uid and not bool(equipment_card.persistent_view_as.get("ephemeral", false)):
			return equipment_card
	return null


## 执行已通过合法性校验的出牌动作。
## presentation_faces 为“有实体材料的转化牌”逐张材料的展示牌面数据；空数组表示绘制逻辑牌本身（真实牌与无材料视为使用）。
func _execute_card_use(actor_id: int, card: CardInstance, target_ids: Array[int], material_card_uids: Array[int] = [], virtual_proxy: bool = false, requested_target_ids: Array[int] = [], virtual_storage: Dictionary = {}, presentation_faces: Array[Dictionary] = [], materials_already_moved: bool = false, declaration: Dictionary = {}) -> void:
	if _host.state == null or _host.state.game_over or card == null:
		return
	if _host.card_use_event_service == null:
		_host.card_use_event_service = CardUseEventService.new()
	# 当前卡牌定义；用于次数计数与日志。
	# 当前逻辑牌；真实牌也通过 VirtualCard 描述逻辑属性，实体材料 UID 始终独立保存。
	# 当前卡牌定义快照；提供逻辑属性、效果类型和默认自然属性，不持有运行时状态。
	var definition: Dictionary = GameDatabase.get_card(card.definition_id)
	# 完整声明目标；未提供辅助目标时与实际目标完全一致，确保普通牌不维护第二套数组。
	var declared_target_ids: Array[int] = requested_target_ids.duplicate() if not requested_target_ids.is_empty() else target_ids.duplicate()
	# 本次使用的逻辑牌快照；后续视为牌与多材料牌可以复用完全相同的事件字段。
	var virtual_card: VirtualCard = VirtualCard.new(card.definition_id, card.suit, card.rank, str(definition.get("nature", "normal")))
	# 本次逻辑牌颜色；实体牌、单材料转化与多材料聚合牌统一读取代理实体颜色，回放可据此还原来牌颜色。
	virtual_card.color = card.get_color()
	# 本次逻辑牌扩展存储；仅允许基础可序列化值，技能可借此把多材料花色等规则数据传递到后续时机。
	virtual_card.storage = virtual_storage.duplicate(true)
	# 实体牌默认以自身作为唯一材料；无材料虚拟牌必须保持空数组，避免后续lose子事件把处理区代理误校验为发动者持有的费用牌。
	if material_card_uids.is_empty() and not virtual_proxy:
		virtual_card.add_material(card.uid)
	else:
		for material_card_uid: int in material_card_uids:
			virtual_card.add_material(material_card_uid)
	# 使用牌事件上下文；仅包含可序列化规则数据，不保存 CardInstance、节点或 Callable。
	# 声明角色代次；异步材料处理不得把原用牌请求转交给同座位的新武将。
	var use_actor: PlayerState = _host.state.get_player(actor_id)
	var event_context: Dictionary = {
		"actor_id":actor_id,
		"actor_character_generation":use_actor.character_generation if use_actor != null else -1,
		"card_id":card.definition_id,
		"card_uid":card.uid,
		"target_ids":target_ids.duplicate(),
		"requested_target_ids":declared_target_ids.duplicate(),
		"virtual_card":virtual_card.to_dict(),
		"material_card_uids":virtual_card.material_card_uids.duplicate(),
		"virtual_storage":virtual_card.storage.duplicate(true),
		"virtual_proxy":virtual_proxy,
		"presentation_faces":presentation_faces.duplicate(true),
	}
	# CardUseEvent 的固定内容步骤；每一步只安排下一层子事件或推进一个明确规则边界。
	var content_steps: Array[Callable] = [
		_card_use_step_declare,
		_card_use_step_begin_lifecycle,
		_card_use_step_enqueue_use_timings,
		_card_use_step_enqueue_target_timings,
		_card_use_step_enqueue_content_before,
		_card_use_step_resolve_content,
		_card_use_step_enqueue_content_after,
		_card_use_step_finish_lifecycle,
		_card_use_step_prepare_after,
	]
	# 正式对局挂到长期根事件；独立规则测试没有根事件时让 CardUseEvent 自身成为本次调度根。
	# 规则内容内优先归属当前原生事件，仅无活动事件时回退长期根，确保父内容等待子牌完整after。
	var parent_event_id: int = _host.event_scheduler.get_current_event_id()
	if parent_event_id < 0:
		parent_event_id = _host.event_scheduler.root_event_id
	# 卡牌使用父事件；逻辑牌与实体材料牌分开记录，当前实体牌 UID 是唯一材料。
	# 真实使用牌父事件；它会一直留在栈中等待全部选择、目标内容和 after 回收结束。
	var use_event: GameEvent = _host.card_use_event_service.create_use_event(_host.event_scheduler, parent_event_id, event_context, content_steps)
	if use_event == null:
		return
	# 发起用牌的直接父步骤；跨帧只等待本次创建的事件身份。
	var parent_sequence: RuleStepSequence = _host._sequence_runtime.current()
	if parent_sequence != null:
		parent_sequence.pending_native_event_ids.append(use_event.event_id)
	if not _host._active_rule_timing_events.is_empty():
		_host._active_rule_timing_events.back().pending_native_event_ids.append(use_event.event_id)
	use_event.card["virtual_id"] = use_event.event_id
	# 卡牌使用生命周期上下文；contentAfter 必须等待全部同步或异步目标效果完成后再写入。
	# 使用牌生命周期共享上下文；字典只保存稳定 ID、游标和规则标记，异步恢复不持有牌对象。
	_host._card_use_contexts[card.uid] = {
		"event_id":use_event.event_id,
		"actor_id":actor_id,
		"card_definition_id":card.definition_id,
		# 逻辑牌花色与颜色；写入后由 _build_card_use_timing_data 导出到全部为牌时机，
		# 使“成为某花色/颜色牌的目标”类技能无需在处理区反查实体牌，也不受多材料转化与无材料虚拟牌差别影响。
		"card_suit":virtual_card.suit,
		"card_color":virtual_card.color,
		"target_ids":target_ids.duplicate(),
		"requested_target_ids":declared_target_ids.duplicate(),
		"excluded_target_ids":[],
		"direct_hit_target_ids":[],
		"direct_response_count":0,
		"direct_response_player_ids":[],
		"custom_args":{},
		"material_card_uids":virtual_card.material_card_uids.duplicate(),
		"virtual_storage":virtual_card.storage.duplicate(true),
		"virtual_proxy":virtual_proxy,
		# 牌堆用牌在入口已通过权威移牌进入处理区；避免后续 lose 子事件错误要求材料仍在使用者手中。
		"materials_moved":materials_already_moved,
		# 转化技能专属声明只放在本局用牌上下文，绝不从牌面或可变的 virtual_storage 推断。
		"skill_declaration":declaration,
		# 逐张材料展示牌面；非空时声明步骤按材料逐张发表现，空数组表示仍绘制逻辑牌本身。
		"presentation_faces":presentation_faces.duplicate(true),
		"destination":"pending",
		"content_complete":false,
		"enclosing_play_phase_id":int(_host._active_independent_play_phase.get("phase_id", -1)),
	}
	if parent_event_id < 0:
		_host.event_scheduler.start(use_event.event_id)
	else:
		_host.event_scheduler.drain()


## CardUseEvent 第一步：创建真实 lose 子事件；材料进入处理区后才声明使用次数、日志与牌面表现。
func _card_use_step_declare(event: GameEvent, scheduler: EventScheduler) -> void:
	# 当前实体材料 UID；基础牌只有一个材料，后续多材料牌仍从同一逻辑牌数组读取。
	var card_uid: int = int(event.context.get("card_uid", -1))
	# 当前共享生命周期；事件已失效时中止，防止旧事件移动新对局中的同 UID 牌。
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	if card_use_context.is_empty() or _host.state == null or _host.state.game_over:
		event.abort("card_use_context_missing")
		return
	if not bool(card_use_context.get("materials_moved", false)):
		# lose 子事件上下文；移动原因和材料 UID 可直接供回放重建处理区变化。
		var lose_context: Dictionary = event.context.duplicate(true)
		lose_context["to_zone"] = "processing"
		lose_context["reason"] = "use"
		scheduler.create_child(event.event_id, "lose", "card_move", [_execute_use_card_lose_event], lose_context)
		card_use_context["materials_moved"] = true
		_host._card_use_contexts[card_uid] = card_use_context
		# 对应 useCard 第一步。登记失牌子事件后立即声明技能，不等材料触发的后续效果。
		var declaration: Dictionary = card_use_context.get("skill_declaration", {})
		if not declaration.is_empty():
			_host.request_card_action_voice(int(card_use_context.actor_id), str(card_use_context.card_definition_id), _host.VOICE_PLAY_MODE_USE, str(declaration.instance_key), true, declaration)
		event.redo()
		return
	if bool(card_use_context.get("declared", false)) or bool(card_use_context.get("cancelled", false)):
		return
	# 处理区中的使用牌；lose 子事件失败或材料已被其他规则移动时不能继续伪造声明。
	var card: CardInstance = _host._find_processing_card(card_uid)
	# 使用者状态；死亡或不存在时取消本次牌效，但材料仍由 after 队列按规则回收。
	# 使用牌的玩家状态；从其手牌移至处理区。
	var actor_id: int = int(card_use_context.get("actor_id", -1))
	# 当前使用者状态；用于次数统计、日志和卡牌展示来源。
	var actor: PlayerState = _host.state.get_player(actor_id)
	if card == null or actor == null:
		card_use_context["cancelled"] = true
		card_use_context["cancel_reason"] = "material_or_actor_missing"
		_host._card_use_contexts[card_uid] = card_use_context
		return
	# 声明使用完整的实际物理材料；区域装备拆组后不再沿用仅主实体的初始选择数组。
	event.card_uids.assign(card_use_context.get("material_card_uids", []) as Array)
	event.card["material_card_uids"] = event.card_uids.duplicate()
	event.context["material_card_uids"] = event.card_uids.duplicate()
	# 当前卡牌定义；次数统计和最终区域所有权均来自统一配置。
	var definition: Dictionary = GameDatabase.get_card(card.definition_id)
	# 本次牌是否不计入配置化次数限制；使用前已经通过基础上限校验，声明后仍保留完整使用事实。
	var does_not_count_toward_play_limit: bool = _host.skill_card_use_does_not_count_toward_play_limit(actor_id, definition)
	actor.card_use_history[card.definition_id] = int(actor.card_use_history.get(card.definition_id, 0)) + 1
	_host._record_card_used_this_turn(actor_id, card.definition_id)
	# 当前出牌阶段使用历史；只服务 phase 作用域限次查询，不替代完整回合使用记录。
	# 阶段外使用不属于使用者自己的出牌阶段；选择窗口覆盖阶段名时由 is_play_phase_of 还原真实阶段。
	if _host.is_play_phase_of(actor_id):
		actor.play_phase_card_use_history[card.definition_id] = int(actor.play_phase_card_use_history.get(card.definition_id, 0)) + 1
	if does_not_count_toward_play_limit:
		actor.card_use_limit_exempt_history[card.definition_id] = int(actor.card_use_limit_exempt_history.get(card.definition_id, 0)) + 1
		if _host.is_play_phase_of(actor_id):
			actor.play_phase_card_use_limit_exempt_history[card.definition_id] = int(actor.play_phase_card_use_limit_exempt_history.get(card.definition_id, 0)) + 1
	# 当前卡牌源码；牌族兼容统计与声明时触发由对应文件维护。
	var source_definition: CardDefinition = GameDatabase.get_card_definition(card.definition_id)
	if source_definition != null:
		source_definition.on_card_declared(_host, actor, card)
	# 使用牌目标日志；空目标（如【酒】【无中生有】）不追加目标片段。
	var use_target_text: String = _host.format_target_log_names(event.target_ids)
	if use_target_text.is_empty():
		_host.add_log("%s使用了%s。" % [_host.format_player_state_log_name(actor), _host.format_card_log_name(card)])
	else:
		_host.add_log("%s使用了%s，目标为%s。" % [_host.format_player_state_log_name(actor), _host.format_card_log_name(card), use_target_text])
	# 只有正常规则终点为弃牌堆的牌接管后续 processing -> discard 表现，装备与延时锦囊保留未来真实离区动画。
	var owns_discard_transfer: bool = str(definition.get("final_zone", "discard")) == "discard" and not bool(card_use_context.get("virtual_proxy", false))
	# 卡牌展示请求只携带序列化数据与稳定玩家 ID，界面可据此播放飞牌和目标指示动画，不持有权威状态对象。
	# 使用时完整声明目标；借刀杀人等角色语义牌可据此生成多段顺序指示线。
	var requested_presentation_target_ids: Array[int] = _host._int_array(card_use_context.get("requested_target_ids", event.target_ids) as Array)
	# 分阶段指示线；普通牌返回空数组并继续使用实际目标单段表现。
	var presentation_indicator_stages: Array[Dictionary] = source_definition.get_presentation_indicator_stages(actor_id, requested_presentation_target_ids, event.target_ids) if source_definition != null else []
	# 逐张材料展示牌面；有实体材料的转化牌按“材料牌面 + 逻辑牌标签”逐张呈现，不再额外绘制逻辑牌本身。
	var presentation_faces: Array = card_use_context.get("presentation_faces", []) as Array
	if presentation_faces.is_empty():
		_host._request_card_presentation(card, actor_id, event.target_ids, "useCard", event.event_id, owns_discard_transfer, presentation_indicator_stages)
	else:
		for presentation_face_variant: Variant in presentation_faces:
			# 单张材料的展示牌面；弃牌所有权一律为 false：
			# 材料自身的 processing -> discard_pile 增量已被表现层判定为处理区收尾，
			# 且展示载体 UID 与材料 UID 不同，无法也不应登记弃牌认领。
			_host._emit_card_presentation(presentation_face_variant as Dictionary, actor_id, event.target_ids, "useCard", event.event_id, false, presentation_indicator_stages)
	# 音频表现：声明使用后请求一次卡牌语音；与“打出”共用同一份音效，虚拟牌按实际结算定义取音。
	if (card_use_context.get("skill_declaration", {}) as Dictionary).is_empty():
		_host.request_card_voice(actor_id, card.definition_id, _host.VOICE_PLAY_MODE_USE)
	# 兼容扩展事件；现有独立技能仍可监听 card_used，新的源码级技能应优先监听真实 useCard 时机子事件。
	_host._dispatch_rule_event(RuleEvent.new("card_used", actor_id, event.target_ids[0] if not event.target_ids.is_empty() else -1, {"card_uid":card.uid, "card_id":card.definition_id, "target_ids":event.target_ids.duplicate()}))
	card_use_context["declared"] = true
	_host._card_use_contexts[card_uid] = card_use_context


## 在 lose 子事件内把全部实体材料移动到 processing；移动历史直接关联真实 lose 事件 ID。
func _execute_use_card_lose_event(event: GameEvent, _scheduler: EventScheduler) -> void:
	# 用牌材料服务；真实牌和多材料虚拟牌均由lose事件持有完整等待边界。
	var material_service: RefCounted = preload("res://scripts/core/card_use_material_resolution_service.gd").new(_host)
	material_service.resolve(event, true)


## 在牌进入处理区并完成声明后派发 useCardBefore 与 useCardBegin；取消会保留材料收尾但跳过后续牌效。
func _card_use_step_begin_lifecycle(event: GameEvent, _scheduler: EventScheduler) -> void:
	# 当前使用牌 UID；用于取得跨全部目标共享的生命周期上下文。
	var card_uid: int = int(event.context.get("card_uid", -1))
	# 使用牌共享上下文；声明失败时仍按取消路径收尾处理区材料。
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	if card_use_context.is_empty() or bool(card_use_context.get("lifecycle_started", false)):
		return
	# 使用牌时机数据；与后续 useCard0 至 useCard 保持相同标准字段。
	var timing_data: Dictionary = _build_card_use_timing_data(card_uid)
	card_use_context["lifecycle_started"] = true
	_host._card_use_contexts[card_uid] = card_use_context
	_run_card_lifecycle_timings(card_uid, -1, event.event_id, ["useCardBefore", "useCardBegin"], timing_data, true)


## 安排 useCard0/useCard1/yingbian/useCard2/useCard 五组真实时机子事件。
func _card_use_step_enqueue_use_timings(event: GameEvent, scheduler: EventScheduler) -> void:
	_host.card_use_event_service.enqueue_use_timings(scheduler, event, _execute_card_use_timing_event)


## 逐目标触发顺序；无名杀会先让全部目标经过同一阶段，再进入下一阶段，不能对单个目标连续跑完四个时机。
## 在全部全局时机结束后按最新目标数组逐次安排四组时机；每个子事件结束后重新读取动态目标。
func _card_use_step_enqueue_target_timings(event: GameEvent, scheduler: EventScheduler) -> void:
	# 当前使用牌 UID；用于读取唯一共享生命周期上下文。
	var card_uid: int = int(event.context.get("card_uid", -1))
	# 使用牌共享上下文；全局或上一目标时机都可调整目标数组，每次 redo 必须重新读取。
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	event.target_ids.clear()
	for target_id_variant: Variant in card_use_context.get("target_ids", event.context.get("target_ids", [])) as Array:
		event.target_ids.append(int(target_id_variant))
	# 当前逐目标阶段索引；范围0至3，达到数组长度表示四组时机均已结束。
	var timing_stage_index: int = int(card_use_context.get("target_timing_stage_index", 0))
	if timing_stage_index >= CardUseEventService.TARGET_TIMING_NAMES.size():
		card_use_context.erase("target_timing_stage_index")
		card_use_context.erase("target_timing_processed_ids")
		_host._card_use_contexts[card_uid] = card_use_context
		return
	# 本阶段已经创建过时机的目标 ID；数组保留重复项，使同一角色在目标数组出现多次时按出现次数分别触发。
	var processed_target_ids: Array = card_use_context.get("target_timing_processed_ids", []) as Array
	# 本轮目标遍历副本；普通多目标按当前行动座次重排，借刀等具有位置语义的目标继续由规则服务保留原顺序。
	var target_iteration_ids: Array[int] = event.target_ids.duplicate()
	# 处理区实体；动态目标排序复用与动作提交相同的卡牌规则，缺失时保持共享数组现有顺序完成防御性收口。
	var card: CardInstance = _host._find_processing_card(card_uid)
	if card != null:
		target_iteration_ids = _host.card_rules.normalize_targets(int(card_use_context.get("actor_id", -1)), card, event.target_ids)
	# 下一名未处理目标；按 noname getTriggerTarget 的计数语义比较当前目标数与已触发数，动态增删和重复目标都不依赖漂移下标。
	var next_target_id: int = -1
	for target_id: int in target_iteration_ids:
		if processed_target_ids.count(target_id) < event.target_ids.count(target_id):
			next_target_id = target_id
			break
	if next_target_id < 0:
		card_use_context["target_timing_stage_index"] = timing_stage_index + 1
		card_use_context["target_timing_processed_ids"] = []
		_host._card_use_contexts[card_uid] = card_use_context
		event.redo()
		return
	processed_target_ids.append(next_target_id)
	card_use_context["target_timing_processed_ids"] = processed_target_ids
	_host._card_use_contexts[card_uid] = card_use_context
	# 当前稳定时机名称；只有全部当前目标完成后才会递增到下一阶段。
	var timing_name: String = CardUseEventService.TARGET_TIMING_NAMES[timing_stage_index]
	_host.card_use_event_service.enqueue_target_timing(scheduler, event, timing_name, next_target_id, _execute_card_use_timing_event)
	event.redo()


## 安排唯一 contentBefore 子事件；卡牌定义可在该时机准备整牌共享数据。
func _card_use_step_enqueue_content_before(event: GameEvent, scheduler: EventScheduler) -> void:
	_host.card_use_event_service.enqueue_content_before(scheduler, event, _execute_card_content_before_event)


## 执行一个真实使用牌时机并把触发器修改写回 CardUseEvent 的共享可序列化上下文。
func _execute_card_use_timing_event(event: GameEvent, _scheduler: EventScheduler) -> void:
	# 时机稳定名称；由 CardUseEventService 按源码顺序写入。
	var timing_name: String = str(event.context.get("timing_name", event.name))
	# 原使用牌 UID；用于取得跨时机共享的目标排除、直击和自定义参数。
	var card_uid: int = int(event.context.get("card_uid", -1))
	# 当前使用牌共享上下文；全部时机只通过该字典交换可序列化规则字段。
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	if card_use_context.is_empty():
		event.abort("card_use_context_missing")
		return
	# 当前目标 ID；全局使用牌时机使用-1，逐目标时机在每次执行前重新校验角色仍在场。
	var target_id: int = int(event.context.get("target_id", -1))
	if target_id >= 0:
		# 当前目标状态；死亡或离场目标结束自身时机，不影响其他目标继续。
		var target: PlayerState = _host.state.get_player(target_id)
		if target == null or not target.alive or target.out_of_game:
			event.cancel("target_out_of_game")
			return
	# 触发器可修改的数据副本；标准键与无名杀 excluded/directHit/customArgs 保持一一对应。
	var timing_data: Dictionary = {
		"card_uid":card_uid,
		"card_id":str(card_use_context.get("card_definition_id", "")),
		# 逻辑牌花色与颜色；与 _build_card_use_timing_data 保持同名同义，逐目标时机与使用牌时机读取同一份事实。
		"card_suit":str(card_use_context.get("card_suit", "none")),
		"card_color":str(card_use_context.get("card_color", "none")),
		"target_ids":(card_use_context.get("target_ids", []) as Array).duplicate(),
		"excluded_target_ids":(card_use_context.get("excluded_target_ids", []) as Array).duplicate(),
		"direct_hit_target_ids":(card_use_context.get("direct_hit_target_ids", []) as Array).duplicate(),
		"custom_args":(card_use_context.get("custom_args", {}) as Dictionary).duplicate(true),
		"virtual_storage":(card_use_context.get("virtual_storage", {}) as Dictionary).duplicate(true),
	}
	# 同步规则事件；处理器仍使用 RuleEvent 端口，但生命周期、父子关系和暂停位置由当前 GameEvent 承载。
	# 派发入口同步返回不代表处理器已全部结束；下方序列单独等待最终修改结果。
	var rule_event: RuleEvent = RuleEvent.new(timing_name, int(card_use_context.get("actor_id", -1)), target_id, timing_data, int(card_use_context.get("actor_id", -1)))
	rule_event.event_id = event.event_id
	rule_event.parent_id = event.parent_id
	# 时机派发与结果提交分为两步；可选技能尚未应答时不能提前复制目标或取消结果。
	# 内容暂停只持有父主体，子牌可执行；结果提交后才释放。
	var pause_token_id: int = _host.event_scheduler.pause_registry.acquire("rule_content", event.event_id, "card_timing_children", false)
	if _host.run_rule_sequence([
		Callable(self, "_dispatch_card_rule_timing").bind(rule_event),
		Callable(self, "_apply_card_rule_timing").bind(card_uid, target_id, event.event_id),
		Callable(self, "_release_card_content_sequence").bind(pause_token_id),
	]) < 0:
		_host.event_scheduler.pause_registry.resolve(pause_token_id, "card_timing_unavailable")


## 派发使用牌修改窗口并保留原对象；结果步骤等待同一时机的全部触发器结束。
## 等待窗口必须在派发前登记：同步技能在派发过程中就会写入修改参数，只有此时窗口已可
## 从当前序列查到，这些写入才能同步落到事件数据，而不被随后的结果提交用派发前快照覆盖。
func _dispatch_card_rule_timing(sequence: RuleStepSequence, rule_event: RuleEvent) -> void:
	sequence.wait_for_timing(rule_event)
	_host._dispatch_timing_service_event(rule_event)


## 提交异步修改窗口的最终结果；只修改仍存在的用牌上下文与运行时事件。
func _apply_card_rule_timing(sequence: RuleStepSequence, card_uid: int, target_id: int, event_id: int) -> void:
	# 等待完成的原规则事件；包含所有处理器的最终修改与终止原因。
	var rule_event: RuleEvent = sequence.waiting_event
	# 重新取得的共享上下文；暂停期间原牌可能因终局或换将边界被清理。
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	if rule_event == null or card_use_context.is_empty():
		return
	# 派发后的实时共享上下文；同步技能可能通过控制器辅助接口直接追加排除或直击目标，不能被派发前复制出的RuleEvent旧数组覆盖。
	var live_card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	# 触发器输出；目标数组以RuleEvent为准，排除与直击属于可叠加集合，需与同步辅助接口写入的实时结果稳定合并。
	card_use_context["target_ids"] = (rule_event.data.get("target_ids", card_use_context.get("target_ids", [])) as Array).duplicate()
	card_use_context["excluded_target_ids"] = _host._merge_unique_int_arrays(rule_event.data.get("excluded_target_ids", []) as Array, live_card_use_context.get("excluded_target_ids", []) as Array)
	card_use_context["direct_hit_target_ids"] = _host._merge_unique_int_arrays(rule_event.data.get("direct_hit_target_ids", []) as Array, live_card_use_context.get("direct_hit_target_ids", []) as Array)
	card_use_context["custom_args"] = (rule_event.data.get("custom_args", card_use_context.get("custom_args", {})) as Dictionary).duplicate(true)
	if rule_event.cancelled or rule_event.neutralized:
		if target_id >= 0:
			# 已排除目标数组；当前目标只追加一次，后续 content 据此跳过牌效。
			var excluded_target_ids: Array = card_use_context.get("excluded_target_ids", []) as Array
			if not excluded_target_ids.has(target_id):
				excluded_target_ids.append(target_id)
			card_use_context["excluded_target_ids"] = excluded_target_ids
		else:
			card_use_context["cancelled"] = true
			card_use_context["cancel_reason"] = rule_event.termination_reason
	_host._card_use_contexts[card_uid] = card_use_context
	_host.event_scheduler.apply_rule_event_result(event_id, rule_event)


## 执行唯一 contentBefore 边界；整牌内容组件可通过共享 custom_args 读取前置触发器结果。
func _execute_card_content_before_event(event: GameEvent, _scheduler: EventScheduler) -> void:
	# 使用牌共享上下文；结果保留最终目标与三组可修改规则字段供回放检查。
	var card_uid: int = int(event.context.get("card_uid", -1))
	# 当前使用牌共享上下文；contentBefore 只导出深拷贝，不向子事件暴露可变引用。
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	event.result = {
		"target_ids":(card_use_context.get("target_ids", []) as Array).duplicate(),
		"excluded_target_ids":(card_use_context.get("excluded_target_ids", []) as Array).duplicate(),
		"direct_hit_target_ids":(card_use_context.get("direct_hit_target_ids", []) as Array).duplicate(),
		"custom_args":(card_use_context.get("custom_args", {}) as Dictionary).duplicate(true),
	}


## 效果执行器返回的结束区域；装备与延时锦囊已在执行器中完成移动，多目标牌由活动游标负责最终收尾。
## 逐次安排目标 content；每个目标效果都是可暂停子事件，父事件通过 redo 等待并继续下一目标。
func _card_use_step_resolve_content(event: GameEvent, scheduler: EventScheduler) -> void:
	# 当前使用牌 UID；全部异步恢复均以实体材料 UID 找回唯一生命周期。
	var card_uid: int = int(event.context.get("card_uid", -1))
	# 当前使用牌共享上下文；目标、终点和内容初始化标记均从这里恢复。
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	if card_use_context.is_empty():
		event.abort("card_use_context_missing")
		return
	if bool(card_use_context.get("cancelled", false)):
		card_use_context["destination"] = "discard"
		card_use_context["content_complete"] = true
		_host._card_use_contexts[card_uid] = card_use_context
		return
	# 处理区实体；材料提前离开表示效果已被其他规则接管，父事件只完成后置时机而不重复移动。
	var card: CardInstance = _host._find_processing_card(card_uid)
	if card == null:
		card_use_context["destination"] = "consumed"
		card_use_context["content_complete"] = true
		_host._card_use_contexts[card_uid] = card_use_context
		return
	# 最新卡牌定义；目标分流只读取卡牌源码声明的 resolution_mode。
	var definition: Dictionary = GameDatabase.get_card(card.definition_id)
	# 当前最终目标数组；使用牌时机可能增删目标，因此不能继续读取动作提交时的旧副本。
	var resolved_target_ids: Array[int] = []
	for target_id_variant: Variant in card_use_context.get("target_ids", []) as Array:
		resolved_target_ids.append(int(target_id_variant))
	if _uses_active_target_resolution(definition, resolved_target_ids):
		if not bool(card_use_context.get("effect_initialized", false)):
			card_use_context["effect_initialized"] = true
			_host._card_use_contexts[card_uid] = card_use_context
			_begin_active_card_resolution(card, int(card_use_context.get("actor_id", -1)), resolved_target_ids, event.event_id)
			if _host.has_pending_card_choice():
				event.redo()
				return
		# 活动逐目标上下文；不存在表示外部规则已经完整接管并结束牌效。
		var resolution_context: Dictionary = _host._active_card_resolutions.get(card_uid, {}) as Dictionary
		if resolution_context.is_empty():
			card_use_context["destination"] = "discard"
			card_use_context["content_complete"] = true
			_host._card_use_contexts[card_uid] = card_use_context
			return
		# 前置生命周期独占一次原生步骤；结束后才允许声明目标content。
		if bool(resolution_context.get("target_content_pending", false)):
			# 已锁定目标；仅在本次Before/Begin结束后重新检查有效性和排除状态。
			var prepared_target_id: int = int(resolution_context.get("current_target_id", -1))
			resolution_context["target_content_pending"] = false
			_host._active_card_resolutions[card_uid] = resolution_context
			# 当前目标状态；前置窗口允许死亡、离场或移除目标。
			var prepared_target: PlayerState = _host.state.get_player(prepared_target_id)
			if prepared_target != null and prepared_target.alive and not prepared_target.out_of_game and not (card_use_context.get("excluded_target_ids", []) as Array).has(prepared_target_id):
				_host.card_use_event_service.enqueue_target_content(scheduler, event, prepared_target_id, _execute_card_content_event)
			else:
				resolution_context["current_target_id"] = -1
				_host._active_card_resolutions[card_uid] = resolution_context
			event.redo()
			return
		# 下一目标游标；每创建一个 content 子事件前立即递增，选择恢复不会重复进入同一目标。
		var target_index: int = int(resolution_context.get("target_index", 0))
		# 活动目标数组；保留初始化时的稳定行动顺序和重复出现次数。
		var target_ids: Array = resolution_context.get("target_ids", []) as Array
		if target_index >= target_ids.size():
			_host._active_card_resolutions.erase(card_uid)
			card_use_context["destination"] = "discard"
			card_use_context["content_complete"] = true
			_host._card_use_contexts[card_uid] = card_use_context
			return
		# 当前准备创建 content 的目标 ID；读取后立即推进游标以保证异步幂等。
		var target_id: int = int(target_ids[target_index])
		resolution_context["target_index"] = target_index + 1
		resolution_context["current_target_id"] = target_id
		_host._active_card_resolutions[card_uid] = resolution_context
		# 死亡、离场目标不创建虚假的 content 事件，并派发 Omitted 表示主体未执行。
		var target: PlayerState = _host.state.get_player(target_id)
		if target == null or not target.alive:
			_host._emit_rule_timing("useCardToOmitted", int(card_use_context.get("actor_id", -1)), int(card_use_context.get("actor_id", -1)), target_id, _build_card_use_timing_data(card_uid, target_id), event.event_id)
			resolution_context["current_target_id"] = -1
			_host._active_card_resolutions[card_uid] = resolution_context
			event.redo()
			return
		# 已排除目标；Excluded 与 Omitted 分开记录，便于技能判断是规则排除还是角色离场。
		if (card_use_context.get("excluded_target_ids", []) as Array).has(target_id):
			_host._emit_rule_timing("useCardToExcluded", int(card_use_context.get("actor_id", -1)), int(card_use_context.get("actor_id", -1)), target_id, _build_card_use_timing_data(card_uid, target_id), event.event_id)
			resolution_context["current_target_id"] = -1
			_host._active_card_resolutions[card_uid] = resolution_context
			event.redo()
			return
		# 只登记Before/Begin，不预先把后续主体放进可运行子队列。
		resolution_context["target_content_pending"] = true
		_host._active_card_resolutions[card_uid] = resolution_context
		_begin_card_target_lifecycle(card_uid, target_id, event.event_id)
		event.redo()
		return
	if not bool(card_use_context.get("whole_content_enqueued", false)):
		card_use_context["whole_content_enqueued"] = true
		_host._card_use_contexts[card_uid] = card_use_context
		_host.card_use_event_service.enqueue_target_content(scheduler, event, -1, _execute_card_content_event)
		event.redo()


## 执行单个目标或整牌 content；出现响应/选择时仅暂停本 content 子事件，不推进父 CardUseEvent。
func _execute_card_content_event(event: GameEvent, _scheduler: EventScheduler) -> void:
	# 当前实体牌 UID；用于取得处理区对象与活动目标共享参数。
	var card_uid: int = int(event.context.get("card_uid", -1))
	# 当前处理区实体；离开处理区后不能重复执行原牌内容。
	var card: CardInstance = _host._find_processing_card(card_uid)
	# 当前使用牌共享上下文；整牌内容从这里读取最终目标与使用者。
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	if card == null or card_use_context.is_empty():
		event.cancel("processing_card_missing")
		return
	# 当前目标 ID；-1表示五谷、装备或延时锦囊等整牌内容。
	var target_id: int = int(event.context.get("target_id", -1))
	# 前置生命周期可能在本子事件排队期间异步取消；牌效执行前必须重新检查最终排除结果。
	if target_id >= 0 and (card_use_context.get("excluded_target_ids", []) as Array).has(target_id):
		_complete_active_card_target(card_uid)
		event.cancel("target_lifecycle_cancelled")
		return
	if target_id < 0 and bool(card_use_context.get("content_complete", false)):
		# 整牌异步效果已经由恢复回调完成；content 事件恢复时只读取最终区域，禁止再次执行亮牌、选择或其他一次性效果。
		event.result = {"target_ids":(card_use_context.get("target_ids", []) as Array).duplicate(), "destination":str(card_use_context.get("destination", "discard"))}
		return
	# 牌效中的回复、伤害、摸牌与选择会创建独立规则序列；暂停当前content事件直至这些子序列完成。
	var pause_token_id: int = _host.event_scheduler.pause_registry.acquire("card_content", event.event_id, "card_effect_children", false)
	var steps: Array[Callable] = [
		Callable(self, "_resolve_card_content_sequence").bind(event),
		Callable(self, "_finish_card_content_sequence").bind(event),
		Callable(self, "_release_card_content_sequence").bind(pause_token_id),
	]
	if _host.run_rule_sequence(steps, {"sequence_kind":"card_content", "card_uid":card_uid, "target_id":target_id, "event_id":event.event_id}) < 0:
		_host.event_scheduler.pause_registry.resolve(pause_token_id, "card_content_sequence_unavailable")


## 执行牌效主体；新建规则序列会先于下一个父内容步骤完成。
func _resolve_card_content_sequence(sequence: RuleStepSequence, event: GameEvent) -> void:
	# 原使用牌 UID；响应恢复与换将边界均通过稳定身份复核。
	var card_uid: int = int(sequence.context.card_uid)
	# 当前处理区实体；异步等待期间已离区时，不重新执行牌效。
	var card: CardInstance = _host._find_processing_card(card_uid)
	# 使用牌共享上下文；空上下文表示父牌生命周期已被终止清理。
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	if card == null or card_use_context.is_empty():
		event.cancel("processing_card_missing")
		sequence.finish()
		return
	# 当前目标 ID；-1表示一次处理整张牌的完整目标数组。
	var target_id: int = int(sequence.context.target_id)
	if target_id >= 0 and _host._active_card_resolutions.has(card_uid):
		# 当前逐目标参数；保存牌属性、伤害量和卡牌定义扩展上下文。
		var resolution_context: Dictionary = _host._active_card_resolutions[card_uid] as Dictionary
		sequence.context["destination"] = _host.effect_resolver.resolve_target(card, int(resolution_context.get("actor_id", -1)), target_id, resolution_context)
		return
	# 整牌目标顺序；装备、延时牌与五谷等效果只执行一次。
	var whole_targets: Array[int] = []
	for target_id_variant: Variant in card_use_context.get("target_ids", []) as Array:
		whole_targets.append(int(target_id_variant))
	sequence.context["whole_target_ids"] = whole_targets
	sequence.context["destination"] = _host.effect_resolver.resolve(card, int(card_use_context.get("actor_id", -1)), whole_targets)


## 子牌效序列完成后提交content结果、目标生命周期及父事件暂停释放。
func _finish_card_content_sequence(sequence: RuleStepSequence, event: GameEvent) -> void:
	# 当前处理区牌；牌效可能在其子流程中已经由专用恢复入口完成整牌收尾。
	var card_uid: int = int(sequence.context.card_uid)
	# 当前目标 ID；逐目标After只由同步完整目标或响应恢复入口之一提交。
	var target_id: int = int(sequence.context.target_id)
	# 效果目的地；pending表示卡牌专用恢复入口仍负责目标完成。
	var destination: String = str(sequence.context.get("destination", "discard"))
	# 当前共享上下文；专用异步恢复可能已经写入最终目的地与完成标记。
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	if target_id >= 0:
		if destination != "pending" and _host._active_card_resolutions.has(card_uid):
			# 活动目标游标；生命周期完成后清除当前目标，父Use事件方可进入下一目标。
			var resolution_context: Dictionary = _host._active_card_resolutions[card_uid] as Dictionary
			_finish_card_target_lifecycle(card_uid, target_id, event.event_id)
			resolution_context["current_target_id"] = -1
			_host._active_card_resolutions[card_uid] = resolution_context
		event.result = {"target_id":target_id, "destination":destination}
	else:
		# 整牌目标与最终区域；异步选择已提交结果时以共享上下文为权威。
		var whole_targets: Array = card_use_context.get("target_ids", []) as Array
		if bool(card_use_context.get("content_complete", false)):
			destination = str(card_use_context.get("destination", destination))
		elif destination != "pending":
			card_use_context["destination"] = destination
			card_use_context["content_complete"] = true
			_host._card_use_contexts[card_uid] = card_use_context
		event.result = {"target_ids":whole_targets.duplicate(), "destination":destination}


## 所有牌效、目标After及其子技能都完成后释放content子事件。
func _release_card_content_sequence(_sequence: RuleStepSequence, pause_token_id: int) -> void:
	if _host.event_scheduler != null and _host.event_scheduler.pause_registry != null:
		_host.event_scheduler.pause_registry.resolve(pause_token_id, "card_effect_children_complete")


## 在全部 content 子事件完成后安排唯一 contentAfter，禁止响应恢复路径重复创建。
func _card_use_step_enqueue_content_after(event: GameEvent, scheduler: EventScheduler) -> void:
	# 使用牌最终区域；正常效果已在上一阶段写入，缺失时按处理区牌的默认弃置语义收口。
	var card_uid: int = int(event.context.get("card_uid", -1))
	# 当前使用牌共享上下文；最终区域和后置状态只从该生命周期读取。
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	# 最终区域名称；pending 防御性回退为默认 discard，避免处理区实体永久滞留。
	var destination: String = str(card_use_context.get("destination", "discard"))
	if destination == "pending":
		destination = "discard"
		card_use_context["destination"] = destination
		_host._card_use_contexts[card_uid] = card_use_context
	_host.card_use_event_service.enqueue_content_after(scheduler, event, _execute_card_content_after_event, destination)


## 写入唯一 contentAfter 结果；该子事件到达即证明全部同步效果与选择 token 已完成。
func _execute_card_content_after_event(event: GameEvent, _scheduler: EventScheduler) -> void:
	event.result = {"destination":str(event.context.get("destination", "discard")), "card_uid":int(event.context.get("card_uid", -1))}


## 在全部目标内容和 contentAfter 完成后派发 useCardEnd 与 useCardAfter；被取消的整牌改派 useCardCancelled。
func _card_use_step_finish_lifecycle(event: GameEvent, _scheduler: EventScheduler) -> void:
	# 当前使用牌 UID；生命周期尾部只允许执行一次。
	var card_uid: int = int(event.context.get("card_uid", -1))
	# 使用牌共享上下文；后置弃牌尚未执行，因此材料仍可通过 UID 关联处理区记录。
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	if card_use_context.is_empty() or bool(card_use_context.get("lifecycle_finished", false)):
		return
	# 结束窗口数据；取消理由沿用前置窗口结果，材料收尾仍由CardUseEvent.after负责。
	var timing_data: Dictionary = _build_card_use_timing_data(card_uid)
	card_use_context["lifecycle_finished"] = true
	_host._card_use_contexts[card_uid] = card_use_context
	if bool(card_use_context.get("cancelled", false)):
		timing_data["reason"] = str(card_use_context.get("cancel_reason", "cancelled"))
		_run_card_lifecycle_timings(card_uid, -1, event.event_id, ["useCardCancelled"], timing_data)
	else:
		_run_card_lifecycle_timings(card_uid, -1, event.event_id, ["useCardEnd", "useCardAfter"], timing_data)


## CardUseEvent 主体最后一步：把默认弃牌放入 after 队列，其他终点只清理共享上下文。
func _card_use_step_prepare_after(event: GameEvent, scheduler: EventScheduler) -> void:
	# 使用牌最终区域；只有仍在 processing 且终点为 discard 时创建 orderingDiscard。
	var card_uid: int = int(event.context.get("card_uid", -1))
	# 当前使用牌共享上下文；父事件结果在清理字典前从这里复制。
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	# 最终区域名称；只有 discard 需要 after 回收，其他区域已由牌效移动完成。
	var destination: String = str(card_use_context.get("destination", "discard"))
	# 已展开的原物理材料来自消费结果，包含虚拟装备拆组后的全部实体。
	event.context["material_card_uids"] = (card_use_context.get("material_card_uids", event.context.get("material_card_uids", [])) as Array).duplicate()
	event.card_uids.assign(event.context.material_card_uids as Array)
	event.card["material_card_uids"] = event.card_uids.duplicate()
	if destination == "discard" and _host._find_processing_card(card_uid) != null:
		_host.card_use_event_service.enqueue_ordering_discard(scheduler, event, _execute_ordering_discard_event)
	else:
		_host._active_card_resolutions.erase(card_uid)
		_host._card_use_contexts.erase(card_uid)
	event.result = {
		"destination":destination,
		"target_ids":(card_use_context.get("target_ids", []) as Array).duplicate(),
		"excluded_target_ids":(card_use_context.get("excluded_target_ids", []) as Array).duplicate(),
		"direct_hit_target_ids":(card_use_context.get("direct_hit_target_ids", []) as Array).duplicate(),
		"custom_args":(card_use_context.get("custom_args", {}) as Dictionary).duplicate(true),
	}


## orderingDiscard 内容：创建真实 cardsDiscard 子事件；父 CardUseEvent 保持在 after 队列直到移动完成。
func _execute_ordering_discard_event(event: GameEvent, scheduler: EventScheduler) -> void:
	# cardsDiscard 上下文；材料 UID 与原 CardUseEvent ID 可供移动历史和回放建立完整关联。
	var discard_context: Dictionary = event.context.duplicate(true)
	discard_context["from_zone"] = "processing"
	discard_context["to_zone"] = "discard_pile"
	discard_context["reason"] = "ordering_discard"
	scheduler.create_child(event.event_id, "cardsDiscard", "card_move", [_execute_cards_discard_event], discard_context)


## cardsDiscard 内容：把仍在处理区的原使用牌移动到弃牌堆，并清理该牌全部运行时游标与暂停索引。
func _execute_cards_discard_event(event: GameEvent, _scheduler: EventScheduler) -> void:
	# 材料回收服务；父牌after队列必须等待逐张弃牌及所有后置通知结束。
	var material_service: RefCounted = preload("res://scripts/core/card_use_material_resolution_service.gd").new(_host)
	material_service.resolve(event, false)


## 返回当前使用牌是否对指定目标具有 directHit；响应与无懈查询只读该标记，不修改事件游标。
func is_card_target_direct_hit(card_uid: int, target_id: int) -> bool:
	# 当前 CardUseEvent 共享上下文；不存在时表示响应牌或兼容调用没有直击语义。
	var card_use_context: Dictionary = _host._card_use_contexts.get(card_uid, {}) as Dictionary
	return (card_use_context.get("direct_hit_target_ids", []) as Array).has(target_id)


## 返回指定响应者是否被父使用牌的直击集合禁止响应；父牌UID缺失时保持普通响应规则。
func is_response_blocked_by_direct_hit(responder_id: int, context: Dictionary) -> bool:
	# 响应父牌UID；所有标准【杀】、决斗、群体锦囊与装备响应上下文均使用此稳定字段。
	var parent_card_uid: int = int(context.get("parent_card_uid", -1))
	return parent_card_uid >= 0 and is_card_target_direct_hit(parent_card_uid, responder_id)
