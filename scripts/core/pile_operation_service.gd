extends RefCounted

## 牌堆搜索、插入、暗置与获得操作。实体归属由移动服务提交。

## 对局提供唯一的状态、事件与选择入口，服务与所属控制器同寿命。
var _host: MatchController


## 每个对局只绑定自己的宿主，切换对局由控制器清理原有运行时。
func _init(host: MatchController) -> void:
	_host = host


## 令指定角色从摸牌堆或弃牌堆获得最顶上的指定牌；先完整检索摸牌堆，缺失时才检索弃牌堆。
func gain_top_named_card_from_draw_or_discard(player_id: int, definition_id: String, reason: String = "gain_named_card", allow_out_of_game: bool = false) -> CardMoveResolutionService:
	# 获得者；死亡、离场或终局后不再改变牌区。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null or not player.alive or (player.out_of_game and not allow_out_of_game) or _host.state.game_over or definition_id.is_empty():
		return _begin_pile_card_gain(player_id, -1, ["draw_pile", "discard_pile"], reason, allow_out_of_game)
	# 指定实体；数组末尾是牌堆顶与弃牌堆顶，倒序扫描保证取得最顶上的匹配牌而不改变其他牌相对顺序。
	var matched_card: CardInstance
	for draw_index: int in range(_host.state.draw_pile.size() - 1, -1, -1):
		# 当前摸牌堆候选；只比较稳定定义ID，不移动未命中的牌。
		var draw_card: CardInstance = _host.state.draw_pile[draw_index]
		if draw_card.definition_id == definition_id:
			matched_card = draw_card
			break
	if matched_card == null:
		for discard_index: int in range(_host.state.discard_pile.size() - 1, -1, -1):
			# 当前弃牌堆候选；从顶部向下遇到首张匹配牌后立即停止。
			var discard_card: CardInstance = _host.state.discard_pile[discard_index]
			if discard_card.definition_id == definition_id:
				matched_card = discard_card
				break
	return _begin_pile_card_gain(player_id, matched_card.uid if matched_card != null else -1, ["draw_pile", "discard_pile"], reason, allow_out_of_game, "%s从牌堆或弃牌堆获得了一张牌。" % player.display_name)


## 按类型、花色、规则牌名或定义ID分组，从摸牌堆或弃牌堆为角色获得每组指定数量的牌。
## 摸牌堆优先于弃牌堆，同一区域从顶部向下检索；某组不足时获得现存数量且不以其他组补足。
func gain_group_cards_from_draw_or_discard(player_id: int, group_kind: String, groups: Array, count_each: int, reason: String = "gain_group_cards", allow_out_of_game: bool = false) -> int:
	# 获得者；死亡、离场、终局或无效数量时不移动任何牌。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null or not player.alive or (player.out_of_game and not allow_out_of_game) or _host.state.game_over or count_each <= 0:
		return 0
	# 查询使用区域副本，锁定有限UID；取消不反复重试同一张，也不提前改变知识。
	var available_draw: Array[CardInstance] = _host.state.draw_pile.duplicate()
	# 弃牌堆副本；始终在摸牌堆检索完成后补足。
	var available_discard: Array[CardInstance] = _host.state.discard_pile.duplicate()
	# 实际候选清单；分组之间不会重复选同一实体。
	var selected_uids: Array[int] = []
	for group_variant: Variant in groups:
		# 当前分组值；语义沿用统一纯查询。
		var group_value: String = str(group_variant)
		for _copy_index: int in range(count_each):
			# 当前副本中最顶端的匹配牌。
			var matched_card: CardInstance = _find_top_group_card(available_draw, group_kind, group_value)
			if matched_card == null:
				matched_card = _find_top_group_card(available_discard, group_kind, group_value)
			if matched_card == null:
				break
			selected_uids.append(matched_card.uid)
			available_draw.erase(matched_card)
			available_discard.erase(matched_card)
	# 可等待批量获得；最终数量只能在完成后读取。
	var resolution: RefCounted = _host.begin_gain_cards(player_id, -1, selected_uids, ["draw_pile", "discard_pile"], reason, Callable(), allow_out_of_game)
	return resolution.count if resolution.completed else 0


## 从指定牌区顶部方向查找首张匹配分组的实体牌；只读查询不改变未命中牌的相对顺序。
func _find_top_group_card(card_zone: Array[CardInstance], group_kind: String, group_value: String) -> CardInstance:
	for card_index: int in range(card_zone.size() - 1, -1, -1):
		# 当前候选实体；分组属性由稳定牌定义或实体花色读取。
		var card: CardInstance = card_zone[card_index]
		# 当前牌静态定义；类型与规则牌名不受玩家显示名称模式影响。
		var definition: Dictionary = GameDatabase.get_card(card.definition_id)
		if group_kind == "type" and str(definition.get("type", "")) == group_value:
			return card
		if group_kind == "suit" and card.suit == group_value:
			return card
		if group_kind == "rule_name" and str(definition.get("rule_name", definition.get("original_name", ""))) == group_value:
			return card
		if group_kind == "definition_id" and card.definition_id == group_value:
			return card
	return null


## 从摸牌堆与弃牌堆获得指定数量且结算牌名字数相同的牌；优先选可取得数量最多的字数组，数量相同则优先含有更顶端牌的字数组。
func gain_same_name_length_cards_from_draw_or_discard(player_id: int, requested_count: int, reason: String = "gain_same_name_length_cards", allow_out_of_game: bool = false) -> int:
	# 获得者；死亡、未获明确离场许可的离场角色、终局或非正数量均不执行牌区移动。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null or not player.alive or (player.out_of_game and not allow_out_of_game) or _host.state.game_over or requested_count <= 0:
		return 0
	# 各结算名字数的可取得总数；摸牌堆与弃牌堆合并统计，属性【杀】等继续按统一rule_name计数。
	var available_count_by_name_length: Dictionary = {}
	for card_zone: Array[CardInstance] in [_host.state.draw_pile, _host.state.discard_pile]:
		for card: CardInstance in card_zone:
			# 当前实体的结算名字数；缺失定义返回0，不参与同字数取牌。
			var name_length: int = _host.get_card_original_name_length(card.definition_id)
			if name_length > 0:
				available_count_by_name_length[name_length] = int(available_count_by_name_length.get(name_length, 0)) + 1
	if available_count_by_name_length.is_empty():
		return 0
	# 最佳字数候选；先按可取得数量选择，平局时按“摸牌堆顶、弃牌堆顶”的扫描顺序维持稳定结果。
	var selected_name_length: int = 0
	var selected_available_count: int = -1
	for card_zone: Array[CardInstance] in [_host.state.draw_pile, _host.state.discard_pile]:
		for card_index: int in range(card_zone.size() - 1, -1, -1):
			# 当前顶向候选的名字数；同一名字数只在首次遇到时参与平局比较。
			var candidate_name_length: int = _host.get_card_original_name_length(card_zone[card_index].definition_id)
			var candidate_available_count: int = int(available_count_by_name_length.get(candidate_name_length, 0))
			if candidate_name_length > 0 and candidate_available_count > selected_available_count:
				selected_name_length = candidate_name_length
				selected_available_count = candidate_available_count
	if selected_name_length <= 0:
		return 0
	# 有限候选快照；先牌堆后弃牌堆，移动取消不会造成原地while自旋。
	var selected_uids: Array[int] = []
	for card_zone: Array[CardInstance] in [_host.state.draw_pile, _host.state.discard_pile]:
		for card_index: int in range(card_zone.size() - 1, -1, -1):
			if selected_uids.size() >= requested_count:
				break
			if _host.get_card_original_name_length(card_zone[card_index].definition_id) == selected_name_length:
				selected_uids.append(card_zone[card_index].uid)
	# 独立批次结果；每张完成全部窗口后才开始下一张。
	var resolution: RefCounted = _host.begin_gain_cards(player_id, -1, selected_uids, ["draw_pile", "discard_pile"], reason, Callable(), allow_out_of_game)
	return resolution.count if resolution.completed else 0


## 从指定牌区顶部方向查找首张结算牌名字数匹配的实体；只读查询不会重排或移动未命中牌。
func _find_top_card_by_name_length(card_zone: Array[CardInstance], name_length: int) -> CardInstance:
	for card_index: int in range(card_zone.size() - 1, -1, -1):
		# 当前实体；统一通过结算名称接口比较，避免显示名称模式影响实际规则。
		var card: CardInstance = card_zone[card_index]
		if _host.get_card_original_name_length(card.definition_id) == name_length:
			return card
	return null


## 令指定角色从摸牌堆获得最顶上的固定牌名字数卡牌；普通牌按《崩铁杀》自定义牌名计算，属性【杀】等规则名牌优先按规则名计算。
func gain_top_draw_card_by_name_length(player_id: int, name_length: int, reason: String = "gain_name_length_card") -> CardMoveResolutionService:
	# 获得者；无效角色和非正名字数不会查询或移动牌堆。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null or not player.alive or player.out_of_game or _host.state.game_over or name_length <= 0:
		return _begin_pile_card_gain(player_id, -1, ["draw_pile"], reason, false)
	# 指定实体；倒序扫描摸牌堆取得最顶上的匹配卡牌，弃牌堆不参与本接口。
	var matched_card: CardInstance
	for draw_index: int in range(_host.state.draw_pile.size() - 1, -1, -1):
		# 当前摸牌堆候选；统一结算名字数匹配时即为最顶上的合法实体。
		var draw_card: CardInstance = _host.state.draw_pile[draw_index]
		if _host.get_card_original_name_length(draw_card.definition_id) == name_length:
			matched_card = draw_card
			break
	return _begin_pile_card_gain(player_id, matched_card.uid if matched_card != null else -1, ["draw_pile"], reason, false, "%s从牌堆获得了一张牌。" % player.display_name)


## 令指定角色从摸牌堆顶向下获得首张满足序列化过滤条件的牌；弃牌堆与重洗流程不参与本次检索。
func gain_top_draw_card_matching(player_id: int, filter: Dictionary, reason: String = "gain_matching_draw_card") -> CardMoveResolutionService:
	# 获得者；死亡、离场、终局或空过滤条件不会移动任何牌。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null or not player.alive or player.out_of_game or _host.state.game_over or filter.is_empty():
		return _begin_pile_card_gain(player_id, -1, ["draw_pile"], reason, false)
	# 最顶端匹配实体；数组末尾是摸牌堆顶，倒序扫描不会改变未命中牌的相对顺序。
	var matched_card: CardInstance
	for draw_index: int in range(_host.state.draw_pile.size() - 1, -1, -1):
		# 当前摸牌堆候选；牌面与静态定义共同参与过滤器复核。
		var draw_card: CardInstance = _host.state.draw_pile[draw_index]
		if _does_draw_card_match_filter(draw_card, filter):
			matched_card = draw_card
			break
	return _begin_pile_card_gain(player_id, matched_card.uid if matched_card != null else -1, ["draw_pile"], reason, false, "%s从牌堆获得了一张牌。" % _host.format_player_state_log_name(player))


## 判断一张摸牌堆实体是否满足通用检索过滤器；全部已声明字段采用“且”关系，未声明字段不参与限制。
func _does_draw_card_match_filter(card: CardInstance, filter: Dictionary) -> bool:
	if card == null:
		return false
	# 当前牌静态定义；牌效、类型与属性均从稳定内容数据读取。
	var definition: Dictionary = GameDatabase.get_card(card.definition_id)
	# 单一定义ID限制；适合精确检索【桃】等固定牌。
	var required_definition_id: String = str(filter.get("definition_id", ""))
	if not required_definition_id.is_empty() and card.definition_id != required_definition_id:
		return false
	# 定义ID集合限制；空数组表示不限制，非空时至少命中其中一项。
	var required_definition_ids: Array = filter.get("definition_ids", []) as Array
	if not required_definition_ids.is_empty() and not required_definition_ids.has(card.definition_id):
		return false
	# 共享牌效限制；普通、火与雷【杀】可通过effect_id统一识别。
	var required_effect_id: String = str(filter.get("effect_id", ""))
	if not required_effect_id.is_empty() and str(definition.get("effect_id", "")) != required_effect_id:
		return false
	# 属性集合限制；用于只保留火焰与雷属性牌并排除普通属性。
	var required_natures: Array = filter.get("natures", []) as Array
	if not required_natures.is_empty() and not required_natures.has(str(definition.get("nature", "normal"))):
		return false
	# 卡牌类型限制；basic、trick与equipment使用内容数据中的稳定类型值。
	var required_type: String = str(filter.get("type", ""))
	if not required_type.is_empty() and str(definition.get("type", "")) != required_type:
		return false
	return true


## 把从牌堆或弃牌堆获得的实体恢复为仅获得者知晓的手牌信息；技能即使写明牌名也不向其他角色保留牌面知识。
func _prepare_hidden_pile_gain(card: CardInstance, player_id: int) -> void:
	if card == null:
		return
	card.shown = false
	card.known_to.clear()
	if player_id >= 0:
		card.known_to.append(player_id)
	card.private_owner_id = player_id


## 从牌堆顶亮出指定数量的公共牌并放入处理区。
func reveal_top_cards(count: int) -> Array[CardInstance]:
	# 亮牌结果；顺序与抽取顺序一致。
	var result: Array[CardInstance] = []
	for _index: int in range(maxi(count, 0)):
		if _host.state.draw_pile.is_empty():
			_host._reshuffle_discard_pile()
		if _host.state.draw_pile.is_empty():
			_host._end_match_as_draw("deck_empty_reveal")
			break
		# 当前亮出的牌；公共处理区不属于任何玩家。
		_host._ensure_card_movement()
		var card: CardInstance = _host.state.draw_pile.back()
		# 公共牌堆亮出不涉及玩家lose/gain生命周期；此处仅登记公共实体与知识，不存在可暂停规则窗口。
		if _host.card_movement.move_card(card, "processing", -1, "reveal", _host._current_rule_parent_event_id()) != null:
			result.append(card)
	return result


## 返回仅供指定观察者观看的牌堆顶候选；牌仍留在摸牌堆，选择暂停期间不会公开移动或改变原顺序。
func get_top_draw_card_candidates(viewer_id: int, count: int) -> Array[Dictionary]:
	# 私有候选结果；顺序从牌堆最上方到更下方，左侧牌因此对应更早的后续摸牌。
	var result: Array[Dictionary] = []
	if _host.state == null or _host.state.game_over or count <= 0:
		return result
	# 牌堆不足时先执行统一重洗；重洗事实公开，但观看到的具体牌面只进入选择者私有请求。
	if _host.state.draw_pile.size() < count and not _host.state.discard_pile.is_empty():
		_host._reshuffle_discard_pile()
	var actual_count: int = mini(count, _host.state.draw_pile.size())
	for offset: int in range(actual_count):
		# 当前牌堆顶实体；数组末尾是最顶端，offset递增表示逐步向牌堆下方观看。
		var card: CardInstance = _host.state.draw_pile[_host.state.draw_pile.size() - 1 - offset]
		result.append(_host._serialize_choice_candidate(card, -1, "processing", true))
	return result


## 将仍位于摸牌堆中的指定实体交给角色手牌；用于观看牌堆后的精确获得，不要求该牌仍是最顶端。
func gain_draw_pile_card_by_uid(player_id: int, card_uid: int, reason: String = "gain_viewed_draw_card") -> CardMoveResolutionService:
	# 获得者与目标实体；离场角色或已离开摸牌堆的旧UID不能完成获得。
	return _begin_pile_card_gain(player_id, card_uid, ["draw_pile"], reason, false, "%s从观看的牌中获得了一张牌。" % _host.format_player_log_name(player_id))


## 单张公共牌堆获得的共同边界；检索只确定UID，所有窗口和私有知识变更均在此后的移动步骤内完成。
func _begin_pile_card_gain(player_id: int, card_uid: int, source_zones: Array[String], reason: String, allow_out_of_game: bool = false, log_message: String = "") -> CardMoveResolutionService:
	return _host.begin_card_move(card_uid, "hand", player_id, reason, {"source_player_id":-1, "allowed_source_zones":source_zones, "visible_to":[player_id], "reset_hand_knowledge":true, "allow_out_of_game":allow_out_of_game, "on_complete":_log_successful_card_operation.bind(log_message)})


## 记录明确完成的事实文案；失败、取消和无实体请求不写成功日志。
func _log_successful_card_operation(result: Dictionary, log_message: String) -> void:
	if bool(result.get("success", false)) and not log_message.is_empty():
		_host.add_log(log_message)


## 将指定摸牌堆实体按双行结果放回牌堆顶或牌堆底；ordered_uids中前top_count张属于顶行。
func arrange_draw_pile_cards(ordered_uids: Array[int], top_count: int, reason: String = "pile_arrangement") -> bool:
	if _host.state == null or _host.state.game_over or ordered_uids.is_empty() or top_count < 0 or top_count > ordered_uids.size():
		return false
	# 当前可重排实体映射；所有UID必须唯一且仍在摸牌堆，旧请求不能重排已经被其他效果移动的牌。
	var cards_by_uid: Dictionary = {}
	for card_uid: int in ordered_uids:
		if cards_by_uid.has(card_uid):
			return false
		var matched_card: CardInstance = null
		for draw_card: CardInstance in _host.state.draw_pile:
			if draw_card.uid == card_uid:
				matched_card = draw_card
				break
		if matched_card == null:
			return false
		cards_by_uid[card_uid] = matched_card
	# 先移除全部被观看实体；牌堆中未参与本次排序的牌保持相对顺序不变。
	for card_uid: int in ordered_uids:
		_host.state.draw_pile.erase(cards_by_uid[card_uid] as CardInstance)
	# 底行从左到右表示由更上方到更下方；逐张push_front可得到右侧牌更靠近数组底端的实际结构。
	for ordered_index: int in range(top_count, ordered_uids.size()):
		_host.state.draw_pile.push_front(cards_by_uid[ordered_uids[ordered_index]] as CardInstance)
	# 顶行左侧是牌堆最上方；反向append后，最左牌最终位于数组末尾。
	for ordered_index: int in range(top_count - 1, -1, -1):
		_host.state.draw_pile.append(cards_by_uid[ordered_uids[ordered_index]] as CardInstance)
	_host.state.random_history.append({"kind":reason, "ordered_card_uids":ordered_uids.duplicate(), "top_count":top_count})
	_host._emit_state()
	return true


## 判断一个位次值是否为受支持的摸牌堆位次；只有 1（牌堆顶第一张）与 2（第二张）合法。
## 位次语义与「数组末尾为顶」的既有约定绑定，因此本判定是入堆端口与置牌端口共用的唯一前置校验。
func _is_valid_draw_pile_position(position: int) -> bool:
	return position == _host.DRAW_PILE_POSITION_TOP or position == _host.DRAW_PILE_POSITION_SECOND


## 判断一个位次值能否作为「按定义造牌入堆」的目标位次。
## 与置牌端口共用的 _is_valid_draw_pile_position 相比，本判定额外接受 DRAW_PILE_POSITION_RANDOM：
## 置牌端口服务的是玩家明确选择的「第一张/第二张」，而造牌入堆端口还要服务「随机洗入」类效果。
## 两个判定各自独立而不是互相放宽，避免「随机位次」这种只对造牌有意义的取值泄漏进玩家交互与私有事实。
func _is_valid_draw_pile_insert_position(position: int) -> bool:
	return position == _host.DRAW_PILE_POSITION_RANDOM or _is_valid_draw_pile_position(position)


## 按卡牌定义创建一张实体牌并按位次加入摸牌堆；返回新实体牌的 UID，失败返回 -1 且不产生任何副作用。
## 适用场景：专属锦囊牌（卡牌元数据 `exclusive: true`）等正常情况下**不加入游戏**、
## 只有被其他角色的技能或其他情况触发时才会按要求加入游戏的内容。
## 牌面取值优先级（自上而下，先命中者生效）：
## ① 调用方显式给出的合法 suit/rank；② 卡牌定义自带的 `suit`/`rank` 元数据；
## ③ 本局权威随机源 `_rng` 现场抽取。第③档结果与位次随机都会写入 `state.random_history`，
## 因此「随机加入五张」在存档恢复与回放重演时会得到同一组牌面与同一组位次（调用方禁止自行使用非权威随机源）。
## position 取值：DRAW_PILE_POSITION_TOP（1，牌堆顶第一张，最先被摸到）、DRAW_PILE_POSITION_SECOND（2，第二张），
## 或 DRAW_PILE_POSITION_RANDOM（0，由权威随机源在整副牌堆中均匀选一个位次）。
## 本端口只做「一次确定性地插入一张牌」，**不内置**「随机加入 N 张」的批量语义；插入几张、何时插入由调用方决定。
func create_and_insert_card_into_draw_pile(definition_id: String, suit: String, rank: int, position: int) -> int:
	# 对局前置；终局后不再允许任何内容向牌堆注入新实体，避免影响已经结算的胜负与已发出的快照。
	if _host.state == null or _host.state.game_over:
		return -1
	# 定义前置；定义不存在时不能造出无法查询牌面与类别的实体牌。
	if definition_id.is_empty() or GameDatabase.get_card_definition(definition_id) == null:
		return -1
	# 位次前置；非法位次必须零副作用地失败，且判定必须发生在任何随机数消费之前。
	if not _is_valid_draw_pile_insert_position(position):
		return -1
	# 卡牌定义副本；只用于读取卡牌自带牌面，不参与任何规则判定。
	var definition: Dictionary = GameDatabase.get_card(definition_id)
	# 最终牌面；调用方给出的花色点数不完整或不合法时整体改用同一来源，避免产生半随机的不一致牌面。
	var resolved_suit: String = suit
	var resolved_rank: int = rank
	if not CardInstance.is_valid_suit(resolved_suit) or not CardInstance.is_valid_rank(resolved_rank):
		# 卡牌自带牌面；专属牌没有牌堆条目，其花色点数由卡牌文件自己声明，属于该牌的内在属性。
		resolved_suit = str(definition.get(_host.CARD_METADATA_KEY_SUIT, ""))
		resolved_rank = int(definition.get(_host.CARD_METADATA_KEY_RANK, 0))
	# 本次是否动用了权威随机源取牌面；只有动用时才写随机历史，使显式指定的牌面也能被复盘核对。
	var used_authoritative_random: bool = false
	if not CardInstance.is_valid_suit(resolved_suit) or not CardInstance.is_valid_rank(resolved_rank):
		resolved_suit = _host.DRAW_PILE_INSERT_SUIT_POOL[_host._rng.randi_range(0, _host.DRAW_PILE_INSERT_SUIT_POOL.size() - 1)]
		resolved_rank = _host._rng.randi_range(_host.DRAW_PILE_INSERT_RANK_MIN, _host.DRAW_PILE_INSERT_RANK_MAX)
		used_authoritative_random = true
	# 本次是否动用了权威随机源取位次；洗入结果取决于抽牌时的牌堆张数，因此同样必须记账。
	var used_random_position: bool = position == _host.DRAW_PILE_POSITION_RANDOM
	# 最终位次；洗入时在「牌堆顶第一张（1）」到「牌堆最底一张的下一位（size + 1）」之间均匀取值。
	# 上界取 size + 1 而不是 size，是为了让新牌也能落到牌堆最底部，保证每个位次被选中的概率相同。
	var resolved_position: int = _host._rng.randi_range(_host.DRAW_PILE_POSITION_TOP, _host.state.draw_pile.size() + 1) if used_random_position else position
	# 新实体牌；此时它还不属于任何区域，所以必须走移动服务的「尚无区域的新牌」入口而不是 move_card
	# （后者对「来源区域等于目标区域且持有者未变」的重复请求会拒绝，新牌默认 zone 就是 draw_pile）。
	var inserted_card: CardInstance = CardInstance.new(definition_id, resolved_suit, resolved_rank)
	_host._ensure_card_movement()
	if _host.card_movement == null:
		return -1
	if used_authoritative_random or used_random_position:
		# 随机记账；字段与既有 arrange_draw_pile_cards 的写法一致，只保存可序列化数据。
		_host.state.random_history.append({
			"kind":_host.EXCLUSIVE_CARD_INSERT_REASON,
			"definition_id":definition_id,
			"suit":resolved_suit,
			"rank":resolved_rank,
			"position":resolved_position,
		})
	# 位次落位；移动服务负责产生恰好一条 card_moved 增量与一条移牌历史。
	if _host.card_movement.insert_new_card_into_draw_pile(inserted_card, resolved_position, _host.EXCLUSIVE_CARD_INSERT_REASON, _host.state.current_event_id) == null:
		return -1
	_host._emit_state()
	return inserted_card.uid


## 从游戏外创建一张具有定义牌面的实体牌并交给指定角色；成功返回实体 UID。
## 该入口不经过牌堆，适合开局获得专属牌；无效定义或角色返回 -1。
## 返回可等待的获得句柄；result.card_uid在completed且success后为真正入手实体UID，失败时没有新实体入区。
func create_card_in_player_hand(player_id: int, definition_id: String) -> CardMoveResolutionService:
	# 获得者；目标有效性和角色代次在前置完成后再次校验。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	# 静态牌面；专属牌沿用定义的固定花色、点数，不额外随机。
	var definition: Dictionary = GameDatabase.get_card(definition_id)
	if _host.state == null or _host.state.game_over or player == null or not player.alive or player.out_of_game or definition.is_empty():
		return CardMoveResolutionService.failed(_host)
	# 真实固定花色；非法定义不会创建实体或时机。
	var suit: String = str(definition.get(_host.CARD_METADATA_KEY_SUIT, ""))
	# 真实固定点数；合法范围由CardInstance统一定义。
	var rank: int = int(definition.get(_host.CARD_METADATA_KEY_RANK, 0))
	if not CardInstance.is_valid_suit(suit) or not CardInstance.is_valid_rank(rank):
		return CardMoveResolutionService.failed(_host)
	# 服务私有新实体；仅在获得提交后加入权威手牌。
	var card: CardInstance = CardInstance.new(definition_id, suit, rank)
	# 普通获得结果；下一个规则步骤等待其完整移动及批次After。
	var movement: CardMoveResolutionService = CardMoveResolutionService.new(_host)
	movement.resolve_new(card, player_id, "gain_outside_game", {"visible_to":[player_id]})
	return movement


## 将角色手牌、装备区或判定区的一张牌秘密置于牌堆顶指定位置。
## 不公开牌面与位次；移动服务负责维护原区域与装备状态。
## 返回可等待结果；私有移动本体原子提交，装备离区子效果结束后才completed。
func place_player_zone_card_on_draw_pile_top(player_id: int, card_uid: int, position: int) -> CardMoveResolutionService:
	if _host.state == null or _host.state.game_over or not _is_valid_draw_pile_position(position):
		return CardMoveResolutionService.failed(_host)
	# 有效持有者与区域内实体；不接受其他来源的牌。
	var player: PlayerState = _host.state.get_player(player_id)
	# 原区域实体；提交前由统一服务复核位置、代次及完整材料清单。
	var card: CardInstance = _host._find_player_zone_card(player_id, card_uid)
	if player == null or not player.alive or player.out_of_game or card == null or card.get_physical_card_uids().is_empty():
		return CardMoveResolutionService.failed(_host)
	return _host.begin_card_move(card_uid, "draw_pile", -1, _host.SECRET_PILE_PLACEMENT_REASON, {"source_player_id":player_id, "source_character_generation":player.character_generation, "allowed_source_zones":["hand", "equipment", "judgment"], "target_slot":"@%d" % position, "private_pile_placement":true, "commit_validation":Callable(self, "_can_commit_secret_placement").bind(player_id, card_uid), "on_complete":Callable(self, "_complete_secret_placement")})


## 预算让帧后的秘密置牌仍要求持有者在场；普通死亡清区的移牌服务不共享此限制。
func _can_commit_secret_placement(player_id: int, card_uid: int) -> bool:
	# 当前原持有者；角色代次、实体位置及完整成员由移动服务分别核对。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	return player != null and player.alive and not player.out_of_game and _host._find_player_zone_card(player_id, card_uid) != null


## 真实提交时清除全部原材料的知识和一次性手牌状态；不能在取消或等待期间提前隐藏其他角色的牌。
func _prepare_secret_pile_placement(card: CardInstance) -> void:
	# 当前全部原材料；主实体与附属成员均不向其他观察者保留旧知识。
	var materials: Array[CardInstance] = [card]
	materials.append_array(card.persistent_materials)
	# 当前需隐藏的原实体；持久复合牌必须覆盖主牌及全部内部材料。
	for material: CardInstance in materials:
		material.shown = false
		material.known_to.clear()
		material.private_owner_id = -1
		_host._hand_view_as_turn_expiries.erase(material.uid)
		if material.has_hand_view_as():
			material.clear_hand_view_as()
		material.clear_hand_view_as_presentation()
		material.clear_hand_mark_tags()


## 私有放置不写公开牌名、原因或位次日志；全部离区子内容结束后刷新各观察者自己的快照。
func _complete_secret_placement(result: Dictionary) -> void:
	if bool(result.get("success", false)):
		_host._emit_state()


## 写入一条「其他角色不可知」的置牌事实；成功返回 true。
## 该字段是私有事实的**唯一写点**：只有使用者本人与权威快照能读到它，其他观察者、AI 快照与回放都读不到。
## turn_player_id / turn_number 记录放置发生时所在的回合角色与全局回合号，供技能在本回合结束时做双重匹配，
## 避免跨回合把过期事实误判成本回合的置牌（与【万死】等既有时机的双重匹配口径一致）。
func set_private_pile_placement(player_id: int, card_uid: int, position: int, turn_player_id: int, turn_number: int) -> bool:
	if _host.state == null or player_id < 0 or card_uid < 0 or not _is_valid_draw_pile_position(position):
		return false
	# 事实持有者；角色不存在时不写任何残留。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null:
		return false
	player.private_pile_placement = {
		_host.PRIVATE_PLACEMENT_KEY_CARD_UID:card_uid,
		_host.PRIVATE_PLACEMENT_KEY_POSITION:position,
		_host.PRIVATE_PLACEMENT_KEY_TURN_PLAYER_ID:turn_player_id,
		_host.PRIVATE_PLACEMENT_KEY_TURN_NUMBER:turn_number,
	}
	# 私有事实不写日志、不派发公开时机；只刷新快照，且只有本人能读到新增内容。
	_host._emit_state()
	return true


## 返回指定角色当前待结算的置牌事实副本；没有事实时返回空字典。
## 本端口只供权威侧（技能结算、存档、回放）读取，不得把结果转发给其他观察者的界面或 AI。
func get_private_pile_placement(player_id: int) -> Dictionary:
	if _host.state == null or player_id < 0:
		return {}
	# 事实持有者；角色不存在时按“没有事实”处理。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null:
		return {}
	return player.private_pile_placement.duplicate(true)


## 清除指定角色的置牌事实；确实清除了至少一条事实时返回 true。
func clear_private_pile_placement(player_id: int) -> bool:
	if _host.state == null or player_id < 0:
		return false
	# 事实持有者；角色不存在或本来就没有事实时不做无意义广播。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null or player.private_pile_placement.is_empty():
		return false
	player.private_pile_placement = {}
	_host._emit_state()
	return true


## 把指定玩家的一张**手牌**置于摸牌堆顶第一张或第二张；成功返回 true。
## 位次语义：position = 1 表示牌堆顶第一张（随后摸牌时最先被摸到），2 表示第二张。
## 本端口服务「其他角色不可知」：放置过程**不写公共日志、不派发 lose/gain 等公开时机、不产生公开表现事件**。
## 因此它刻意绕过 `_move_card_with_timings` 而直接调用唯一移牌边界（与 `_refresh_starting_hand` 的既有做法一致）：
## 否则「某人的手牌离区、原因是 X」会被派发给全部技能，其他角色即可据此推断出放置事实。
func place_hand_card_on_draw_pile_top(player_id: int, card_uid: int, position: int) -> bool:
	if _host.state == null or _host.state.game_over:
		return false
	if not _is_valid_draw_pile_position(position):
		return false
	# 持有者前置；死亡或离场角色不能再秘密置牌。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		return false
	# 目标实体；必须确实是该玩家的**手牌**，装备区、判定区与木牛「粮」都不接受。
	var placed_card: CardInstance = null
	for hand_card: CardInstance in player.hand:
		if hand_card.uid == card_uid:
			placed_card = hand_card
			break
	if placed_card == null:
		return false
	_host._ensure_card_movement()
	if _host.card_movement == null:
		return false
	# 隐秘化处理；必须先清掉这张牌现有的牌面知识与手牌残留，否则它进入牌堆后仍带着「谁知道它」的痕迹。
	# 对应设计中的残余泄露面：_update_knowledge 对 draw_pile 不清理 known_to，手牌视为与标记也不会自动清理。
	_prepare_secret_pile_placement(placed_card)
	# 位次落位；位次标记复用与入堆端口完全相同的 `@N` 口径，禁止在别处另写字面量。
	if _host.card_movement.move_card(placed_card, "draw_pile", -1, _host.SECRET_PILE_PLACEMENT_REASON, _host.state.current_event_id, "@%d" % position) == null:
		return false
	_host._emit_state()
	return true


## 构建位次询问的三个稳定文字选项；顺序固定为「牌堆顶第一张 / 牌堆顶第二张 / 取消」，与玩家可见描述逐字一致。
## 选项 ID 是权威校验依据，标签只用于界面呈现；三者都必须存在，否则「取消始终可用」无法表达。
func _build_pile_slot_control_options() -> Array[Dictionary]:
	return [
		{"id":_host.PILE_SLOT_OPTION_TOP, "label":"牌堆顶第一张"},
		{"id":_host.PILE_SLOT_OPTION_SECOND, "label":"牌堆顶第二张"},
		{"id":_host.PILE_SLOT_OPTION_CANCEL, "label":"取消"},
	]


## 构建「一张手牌 + 一个牌堆位次」组合请求的完整协议字段；返回可直接交给 request_card_choice 的上下文。
## 本函数是 card_position 协议的**唯一来源**：选择类型、三个文字选项、取消选项声明与两个维度的数量范围都只在这里写入，
## 因此控制器自用端口（request_hand_card_pile_position）与技能侧包装（SkillDefinition.request_hand_card_pile_position）
## 不会各自维护一份协议字段，也就不会出现「两处选项集合不一致」这类分叉。
## 入参 context 中的业务字段（kind、技能恢复参数等）原样保留；同名协议字段由本函数覆盖，调用方不得自行预写。
func build_card_position_context(context: Dictionary = {}) -> Dictionary:
	# 协议上下文；深拷贝保证调用方的字典不会被本函数写入。
	var position_context: Dictionary = context.duplicate(true)
	position_context["choice_type_override"] = _host.CARD_POSITION_CHOICE_TYPE
	position_context["control_options"] = _build_pile_slot_control_options()
	position_context[_host.CONTEXT_KEY_CONTROL_CANCEL_OPTION_ID] = _host.PILE_SLOT_OPTION_CANCEL
	position_context["min_card_select"] = 1
	position_context["max_card_select"] = 1
	position_context["min_target_select"] = 0
	position_context["max_target_select"] = 0
	return position_context


## 创建「先选一张手牌、再选牌堆位次」的组合请求；返回值形状固定为 `{confirmed, card_uid, position}`。
## 位次选项固定三项，稳定 ID 见 PILE_SLOT_OPTION_*；只有选择了一张手牌才能确认前两项，取消始终可用。
## 候选只包含发起者自己的手牌，其他角色的手牌不会进入候选。
## 本入口是既有统一选择协议（ChoiceRequest）的组合使用，不引入第二套选择框架，也不新增归还逻辑。
## 适用场景：调用方**不需要**延迟恢复（纯规则测试、AI 直接提交、无界面结算）；
## 需要拿到延迟恢复结果的技能请改用 SkillDefinition.request_hand_card_pile_position()，它复用同一份协议上下文。
## allow_cancel 与 context 为可选补充参数：context 用于携带调用技能的 `kind` 与恢复上下文（须保持纯可序列化）。
func request_hand_card_pile_position(player_id: int, title: String, prompt: String, allow_cancel: bool = true, context: Dictionary = {}) -> Dictionary:
	# 组合选择上下文；协议字段统一由 build_card_position_context 写入，本端口不重复拼装。
	var position_context: Dictionary = build_card_position_context(context)
	_host.request_card_choice(player_id, title, prompt, _host.get_hand_candidates(player_id, player_id), 1, 1, allow_cancel, position_context)
	# 提交结果映射；服务器与纯规则测试会在本调用内完成结算，界面与 AI 的异步路径在恢复阶段读取同一份结果槽。
	var resolved_position: int = 0
	if _host._resolved_control_choice_id == _host.PILE_SLOT_OPTION_TOP:
		resolved_position = _host.DRAW_PILE_POSITION_TOP
	elif _host._resolved_control_choice_id == _host.PILE_SLOT_OPTION_SECOND:
		resolved_position = _host.DRAW_PILE_POSITION_SECOND
	# 本轮结算选中的手牌 UID；没有恰好选中一张牌时为 -1，表示本次放置未被确认。
	var resolved_card_uid: int = int(_host._resolved_card_choice_uids[0]) if _host._resolved_card_choice_uids.size() == 1 else -1
	return {
		"confirmed":resolved_position > 0 and resolved_card_uid >= 0,
		"card_uid":resolved_card_uid,
		"position":resolved_position,
	}


## 将角色普通手牌数调整至指定值；不足时摸牌，超出时由该角色选择并弃置差额。
func adjust_hand_size(player_id: int, target_count: int, completion_context: Dictionary = {}) -> bool:
	if _host.state == null or _host.state.game_over:
		return false
	# 调整角色；死亡或离场角色不能通过本机制移动手牌。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null or not player.alive or player.out_of_game:
		return false
	var normalized_target_count: int = maxi(target_count, 0)
	var difference: int = normalized_target_count - player.hand.size()
	if difference > 0:
		_host.draw(player_id, difference)
		# 摸牌产生嵌套选择时由通用调整机制登记调用者后续，避免技能读取控制器私有请求状态。
		if _host.has_pending_card_choice():
			var completion_skill_owner_id: int = int(completion_context.get("skill_owner_id", -1))
			var completion_skill_id: String = str(completion_context.get("skill_id", ""))
			if completion_skill_owner_id >= 0 and not completion_skill_id.is_empty():
				_host.defer_skill_settlement(completion_skill_owner_id, completion_skill_id, completion_context)
		return true
	if difference == 0:
		return true
	# 超出目标的手牌候选；选择上下文不直接绑定具体技能，完成后通过独立completion字段恢复调用者。
	var discard_count: int = -difference
	var candidates: Array[Dictionary] = _host._build_player_zone_candidates(player_id, player_id, true, false, false)
	var context: Dictionary = {"kind":"adjust_hand_size", "player_id":player_id, "target_count":normalized_target_count, "completion_context":completion_context.duplicate(true)}
	_host.request_card_choice(player_id, "调整手牌", "请选择%d张手牌弃置" % discard_count, candidates, discard_count, discard_count, false, context)
	return true


## 将五谷丰登亮出的牌交给指定玩家手牌。
func give_revealed_card(player_id: int, card: CardInstance) -> CardMoveResolutionService:
	return _host.begin_card_move(card.uid if card != null else -1, "hand", player_id, "gain", {"allowed_source_zones":["processing"], "visible_to":[player_id], "on_committed":Callable(self, "_log_revealed_gain")})


## 展示牌真实进入手牌后记录日志；前置取消不移除候选或宣布获得。
func _log_revealed_gain(result: Dictionary) -> void:
	_host.add_log("%s从展示牌中获得了%s。" % [_host.format_player_log_name(int(result.target_player_id)), _host.format_card_log_name((_host._find_card_location_by_uid(int(result.card_uid)) as Dictionary).get("card"))])


## 将未被选择的展示牌移入弃牌堆。
func discard_revealed_card(card: CardInstance) -> void:
	_host._move_to_discard(card)


## 将任意已由规则确认归属的实体牌置入弃牌堆；装备附属区清理使用同一权威移动端口。
func discard_card_instance(card: CardInstance) -> void:
	if card != null:
		_host._move_to_discard(card)
