extends RefCounted

## 每次公开发动或独立语音有自己的身份。只有 commit 写入规则历史并发布实际 skillAfter。
## 凭证由本次内容步骤直接传递，不能从网络动作、候选或历史记录反向推测。

## 本局权威服务宿主，重新开局时从宿主读取新 state。
var _host: MatchController

## 仅在本控制器内递增。父事件相同、实例相同也可先后合法发动多次。
var _serial: int = 0


func _init(host: MatchController) -> void:
	_host = host


## 先查精确实例的配置，允许动态装配技能按实例指定音源。
func _metadata(player_id: int, key: String) -> Dictionary:
	# 实例在选择后可能已经卸载，仍可用基础定义读取公开音频元数据。
	var skill: SkillDefinition = _host.get_skill_instance(player_id, key)
	return skill.get_metadata() if skill != null else GameDatabase.get_skill(SkillDefinition.base_skill_id_of(key))


## 返回独立的本局表现凭证。只含稳定数据，可以原样带入后续规则步骤。
func _ticket(player_id: int, key: String, owner_player_id: int = -1) -> Dictionary:
	_serial += 1
	return {"activation_id":_serial, "match_id":_host.state.match_id, "player_id":player_id, "owner_player_id":owner_player_id if owner_player_id >= 0 else player_id, "instance_key":key, "parent_event_id":_host.state.current_event_id}


## 显式语音允许 direct 和关闭自动提示的技能调用，不触碰任何技能额度。
func play_audio(player_id: int, key: String) -> Dictionary:
	if _host.state == null or _host.state.game_over or key.is_empty() or _host.state.get_player(player_id) == null:
		return {}
	# 纯语音只占用语音部分，后续确认仍可补齐发动提示和日志。
	var ticket: Dictionary = _ticket(player_id, key)
	_send_voice(ticket, _metadata(player_id, key), {})
	return ticket


## 语音与日志可以分开执行，同一份凭证不会重复发出语音请求。
func _send_voice(ticket: Dictionary, metadata: Dictionary, fallback: Dictionary) -> void:
	if ticket.has("voice_sent"):
		return
	ticket["voice_sent"] = _host._voice_event_service.request_skill_voice(int(ticket.player_id), SkillDefinition.base_skill_id_of(str(ticket.instance_key)), metadata, int(ticket.activation_id), int(ticket.owner_player_id), fallback)


## 手动 logSkill 可在确定目标后、效果前执行，不会抢先触发技能派生规则。
func present(player_id: int, key: String, context: Dictionary = {}, owner_player_id: int = -1) -> Dictionary:
	if _host.state == null or _host.state.game_over or key.is_empty() or _host.state.get_player(player_id) == null:
		return {}
	# 凭证属于本次完整表现，提交时不再产生第二轮日志、选线和音频。
	var ticket: Dictionary = _ticket(player_id, key, owner_player_id)
	_show(ticket, context, _metadata(int(ticket.owner_player_id), key), {})
	return ticket


## 选择和规则校验尚未完成时只预留身份，不播放也不写入历史。用牌服务拿到同一份凭证后负责公开。
func reserve_card(actor_id: int, key: String, targets: Array[int]) -> Dictionary:
	# 目标仅供正式宣告时画线使用，不携带材料或手牌信息。
	var ticket: Dictionary = _ticket(actor_id, key)
	ticket["defer_to_card"] = true
	ticket["target_ids"] = targets.duplicate()
	return ticket


## 正式用牌与响应共用音源选择。无音频配置时保留牌音，有配置时单次下发技能音及其备用牌音。
func present_card(actor_id: int, card_id: String, play_mode: String, key: String, allow_card_audio: bool, ticket: Dictionary) -> Dictionary:
	if _host.state == null or _host.state.game_over:
		return {}
	if key.is_empty():
		if allow_card_audio:
			_host.request_card_voice(actor_id, card_id, play_mode)
		return {}
	if ticket.has("activation_id") and (ticket.match_id != _host.state.match_id or ticket.player_id != actor_id or ticket.instance_key != key):
		return {}
	if bool(ticket.get("shown", false)):
		return ticket
	# 技能来源由权威的用牌或响应服务传入，不能从客户端动作推断。
	var metadata: Dictionary = _metadata(actor_id, key)
	# 备用牌音只在允许普通牌音时传给客户端。
	var fallback: Dictionary = _host._voice_event_service.card_payload(actor_id, card_id, play_mode) if allow_card_audio else {}
	# 对应 useCard 的 log 开关，respond 的显式 logSkill 不受用牌开关影响。
	var result: Dictionary = ticket if ticket.has("activation_id") else _ticket(actor_id, key)
	if play_mode == _host.VOICE_PLAY_MODE_RESPOND or bool(metadata.get("log", true)):
		_show(result, {"virtual_card_id":card_id, "target_ids":result.get("target_ids", [])}, metadata, fallback)
	else:
		result["shown"] = true
		_send_cut_in(result, metadata)
	if allow_card_audio and not metadata.get("audio", true):
		_host.request_card_voice(actor_id, card_id, play_mode)
	return result


## 发动提示和目标线使用公开时刻的目标快照。调用点可早于费用提交，绝不写入规则历史。
func _show(ticket: Dictionary, context: Dictionary, metadata: Dictionary, fallback: Dictionary) -> void:
	if bool(ticket.get("shown", false)):
		return
	ticket["shown"] = true
	# 发动者可能与技能持有者不同，以调用 logSkill 的实际角色为准。
	var player_id: int = int(ticket.player_id)
	# 使用技能名的统一格式，日志不展示内部编号。
	var skill_name: String = _host.format_skill_log_name(SkillDefinition.base_skill_id_of(str(ticket.instance_key)))
	# 角色只在本次同步表现中使用。
	var player: PlayerState = _host.state.get_player(player_id)
	# 技能目标日志片段；有目标时追加“，目标为xx”。
	var skill_target_text: String = _host.format_target_log_names(context.get("target_ids", []) as Array)
	if skill_target_text.is_empty():
		skill_target_text = _host.format_target_log_names([context.get("target_id", -1)])
	if skill_target_text.is_empty():
		for fallback_key: String in ["recipient_id", "slash_user_id", "restricted_target_ids"]:
			if fallback_key == "restricted_target_ids":
				skill_target_text = _host.format_target_log_names(context.get(fallback_key, []) as Array)
			else:
				skill_target_text = _host.format_target_log_names([context.get(fallback_key, -1)])
			if not skill_target_text.is_empty():
				break
	if skill_target_text.is_empty():
		_host.add_log("%s发动了【%s】。" % [_host.format_player_state_log_name(player), skill_name])
	else:
		_host.add_log("%s发动了【%s】，目标为%s。" % [_host.format_player_state_log_name(player), skill_name, skill_target_text])
	# 技能表现上下文副本；目标线等客户端表现只读取已经确认的稳定目标字段，不能持有或改写规则历史原字典。
	var presentation_context: Dictionary = context.duplicate(true)
	presentation_context["activation_id"] = ticket.activation_id
	_host.skill_activated.emit(player_id, skill_name, presentation_context)
	_send_voice(ticket, metadata, fallback)
	_send_cut_in(ticket, metadata)


## 普通发动紧随语音。关闭提示的技能也可单独开启立绘，独立点播音频不等于发动。
func _send_cut_in(ticket: Dictionary, metadata: Dictionary) -> void:
	if metadata.get("Cut_in", false):
		_host.request_skill_cut_in(int(ticket.player_id), SkillDefinition.base_skill_id_of(str(ticket.instance_key)), str(metadata.get("name", "")))


## 普通发动自动执行表现。手动声明、静默维护、关闭 popup 以及转化牌已接管的路径只提交规则事实。
func commit(player_id: int, skill_id: String, context: Dictionary, presentation: Dictionary, owner_player_id: int = -1) -> bool:
	if _host.state == null or _host.state.game_over or skill_id.is_empty():
		return false
	# 实例键用于规则历史，基础 ID 用于名称和资源。
	var instance_key: String = skill_id
	# 基础 ID 不包含实例序号。
	var base_skill_id: String = SkillDefinition.base_skill_id_of(skill_id)
	# 持有者由绑定技能传入，禁止用支付者的同名实例决定语音。控制器直接记录时默认本人持有。
	var holder_id: int = owner_player_id if owner_player_id >= 0 else player_id
	# 本次声明的实际生效条件与表现选项。
	var metadata: Dictionary = _metadata(holder_id, instance_key)
	# 离场技能可显式声明支持离场时生效。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null or not player.alive or (player.out_of_game and not bool(metadata.get("out_of_game_skill", false))):
		return false
	# 显式声明后仅消费本次凭证，不能重用上一局或另一个技能的完整提示。
	var ticket: Dictionary = presentation if presentation.has("activation_id") else _ticket(player_id, instance_key, holder_id)
	if bool(ticket.get("committed", false)) or ticket.match_id != _host.state.match_id:
		return false
	if (ticket.get("shown", false) or ticket.get("defer_to_card", false)) and (ticket.player_id != player_id or ticket.owner_player_id != holder_id or ticket.instance_key != instance_key):
		return false
	# 选择和子步骤可能深复制凭证。仅在跨步提交时复核历史，避免副本重复消费原实例的额度。
	if presentation.has("activation_id"):
		for entry: Dictionary in player.skill_history:
			if entry.get("activation_id", -1) == ticket.activation_id:
				return false
	if not ticket.get("shown", false):
		ticket["player_id"] = player_id
		ticket["instance_key"] = instance_key
	ticket["committed"] = true
	# 按技能 ID 记录展示名，保留实例键供重复技能独立追踪。
	var skill_name: String = _host.format_skill_log_name(base_skill_id)
	player.skill_history.append({"skill_id":base_skill_id, "instance_key":instance_key, "skill_name":skill_name, "event_id":_host.state.current_event_id, "turn_number":_host.state.turn_number, "context":context.duplicate(true), "activation_id":ticket.activation_id})
	if not bool(presentation.get("defer_to_card", false)) and not bool(metadata.get("direct", false)) and bool(metadata.get("popup", not bool(metadata.get("silent", false)))) and bool(context.get("skill_popup", true)):
		_show(ticket, context, metadata, {})
	elif not ticket.get("shown", false) and not ticket.get("defer_to_card", false):
		_send_cut_in(ticket, metadata)
	# 实际发动时机；区别于主动按钮提交时的兼容skillAfter，触发技与选择恢复后的发动同样从本入口统一发布。
	var skill_instance: SkillDefinition = _host.get_skill_instance(player_id, instance_key)
	# 实际发动的纯数据时机负载；包含原上下文、重复标记与当次唯一令牌。
	# skill_id 保持技能ID语义，instance_key 供按实例订阅方区分同名技能的多份实例。
	var actual_timing_data: Dictionary = {
		"skill_id":base_skill_id,
		"instance_key":instance_key,
		"context":context.duplicate(true),
		"actual_activation":true,
		"activation_id":ticket.activation_id,
		"repeated_activation":bool(context.get("repeated_activation", false)),
		"activation_repeat_token":skill_instance.get_last_activation_repeat_token() if skill_instance != null else -1,
	}
	_host._emit_rule_timing("skillAfter", player_id, player_id, -1, actual_timing_data)
	return true
