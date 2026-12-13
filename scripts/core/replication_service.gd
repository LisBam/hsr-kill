extends RefCounted

## 处理远端命令和只读快照，转发战斗表现与远程候选预览。

## 权威对局，复用唯一事件栈、状态及选择协议。
var _host: MatchController

## 可靠有序通道按局记录最后一条已接收的音频序号，重连重发不会再播旧台词。
var _last_voice_sequence: int = -1

## 最近的权威播音所属对局，切换房间后不继承。
var _voice_match_id: String = ""


## 只在控制器创建时绑定，所有按局数据仍使用当前对局的生命周期。
func _init(host: MatchController) -> void:
	_host = host


## 处理网络网关交付的行为字典；网络与本地动作共用完全相同的校验入口。
func _on_network_command_received(command_data: Dictionary) -> void:
	if _host.network_gateway != null and _host.network_gateway.is_lan_client():
		return
	# 当前远端发送者；仅 LAN 内置传输提供正数 peer_id，REMOTE 外部适配器可保持0并自行返回错误。
	var sender_peer_id: int = _host.network_gateway.get_current_incoming_peer_id() if _host.network_gateway != null else 0
	_host._last_action_rejection_message = ""
	if not _host.submit_action(PlayerAction.from_dict(command_data)) and sender_peer_id > NetworkGateway.SERVER_PEER_ID:
		# 当前拒绝原因；规则入口通常已经写入明确文本，空值只用于异常扩展的稳定兜底。
		var rejection_message: String = _host._last_action_rejection_message if not _host._last_action_rejection_message.is_empty() else "房主拒绝了当前网络操作。"
		_host.network_gateway.send_game_event_to_peer("action_rejected", {"message":rejection_message}, sender_peer_id)


## 把网络 ChoiceResponse 转换为兼容动作入口；事件运行时仍会再次校验事件、玩家、数量和候选。
func _on_network_choice_response_received(response_data: Dictionary) -> void:
	if _host.network_gateway != null and _host.network_gateway.is_lan_client():
		return
	var response: ChoiceResponse = ChoiceResponse.from_dict(response_data)
	var action: PlayerAction = PlayerAction.new("choice_response", response.actor_id)
	action.client_sequence = response.client_sequence
	action.payload = response.to_dict()
	_host.submit_action(action)


## 局域网客户端接收房主定向快照；快照只驱动表现和无状态预览，不创建本地规则服务或随机源。
func _on_network_snapshot_received(snapshot_data: Dictionary) -> void:
	if _host.network_gateway == null or not _host.network_gateway.is_lan_client():
		return
	_host._remote_snapshot = snapshot_data.duplicate(true)
	# 本机被授权代提交的 actor 列表；房主在该 peer 的专属快照里下发，缺席等价于空列表（与改动前行为一致）。
	# 它只服务客户端的提交与请求放行判定，不写任何规则状态。
	_host._lan_proxy_actor_ids.clear()
	for actor_id_variant: Variant in _host._remote_snapshot.get(_host.SNAPSHOT_CONTROLLED_ACTOR_IDS_KEY, []) as Array:
		_host._lan_proxy_actor_ids.append(int(actor_id_variant))
	_host._remote_snapshot.erase(_host.SNAPSHOT_CONTROLLED_ACTOR_IDS_KEY)
	# 定向代操控快照把本机操作对象改写为被操控者：快照本身就是以该 actor 为观察者裁剪的（含其手牌与技能栏），
	# 因此界面全量跟随 local_human_player_id 即可正确显示被操控者的第一视角，界面无需新增任何接口。
	# 协议身份 _lan_bound_player_id 保持不变，代理授权与逐 peer 快照路由因此仍然成立。
	var delegated_viewer_id: int = int(_host._remote_snapshot.get(_host.SNAPSHOT_DELEGATED_VIEWER_ID_KEY, -1))
	_host._remote_snapshot.erase(_host.SNAPSHOT_DELEGATED_VIEWER_ID_KEY)
	if _host._lan_bound_player_id >= 0:
		# 代理快照切到被操控者；普通快照则交还协议绑定的自身视角（操控结束后的归位路径）。
		_host.local_human_player_id = delegated_viewer_id if delegated_viewer_id >= 0 else _host._lan_bound_player_id
	# 选将私有快照；房主把它嵌入同一可靠状态包，避免候选与公共 GameState 分两次到达造成界面闪烁。
	var selection_snapshot: Dictionary = (_host._remote_snapshot.get("character_selection", {}) as Dictionary).duplicate(true)
	_host._remote_snapshot.erase("character_selection")
	_host.state_changed.emit(_host._remote_snapshot.duplicate(true))
	_host.public_card_choice_display_changed.emit((_host._remote_snapshot.get("public_card_choice_display", {}) as Dictionary).duplicate(true))
	if not selection_snapshot.is_empty():
		_host.character_selection_changed.emit(selection_snapshot)


## 局域网客户端接收只属于自己的兼容 UI 选择请求；其他玩家请求不会由网关定向到本连接。
func _on_network_choice_request_received(request_data: Dictionary) -> void:
	if _host.network_gateway == null or not _host.network_gateway.is_lan_client():
		return
	# 请求选择者；兼容 UI 请求使用 chooser_id，通用 ChoiceRequest 使用 actor_id。
	var chooser_id: int = int(request_data.get("chooser_id", request_data.get("actor_id", -1)))
	# 默认只接受本人请求；本机是某被操控者的操控者时，房主会把该被操控者的请求定向到本连接，
	# 此时同样放行，否则被操控者的响应窗口会永久悬停（只有授权列表来自房主，客户端不得自行推断）。
	# 未携带 chooser_id 的兼容请求保持既有行为直接发出，由界面按请求自身的归属字段继续判定。
	if int(request_data.get("chooser_id", request_data.get("actor_id", -1))) < 0:
		_host.card_choice_requested.emit(request_data.duplicate(true))
		return
	if chooser_id != _host._bound_local_player_id() and not _host._lan_proxy_actor_ids.has(chooser_id):
		return
	_host.card_choice_requested.emit(request_data.duplicate(true))


## 局域网客户端分发房主发送的只读表现事件；事件白名单确保网络数据只能触发既有 UI 信号。
func _on_network_game_event_received(event_type: String, event_payload: Dictionary) -> void:
	if _host.network_gateway == null or not _host.network_gateway.is_lan_client():
		return
	if event_type == "log_added":
		_host.log_added.emit(str(event_payload.get("message", "")))
	elif event_type == "action_rejected":
		_host.action_rejected.emit(str(event_payload.get("message", "房主拒绝了当前操作。")))
	elif event_type == "card_presentation":
		_host.card_presentation_requested.emit((event_payload.get("presentation", {}) as Dictionary).duplicate(true))
	elif event_type == "card_transfer":
		_host.card_transfer_requested.emit(
			(event_payload.get("card", {}) as Dictionary).duplicate(true),
			int(event_payload.get("source_player_id", -1)),
			str(event_payload.get("source_zone", "")),
			int(event_payload.get("target_player_id", -1)),
			str(event_payload.get("target_zone", ""))
		)
	elif event_type == "draw_batch_started":
		_host.draw_presentation_batch_started.emit(int(event_payload.get("batch_id", -1)), int(event_payload.get("player_id", -1)))
	elif event_type == "draw_batch_finished":
		_host.draw_presentation_batch_finished.emit(int(event_payload.get("batch_id", -1)), int(event_payload.get("player_id", -1)))
	elif event_type == "card_animation_reset":
		_host.card_animation_ownership_reset_requested.emit(int(event_payload.get("card_uid", -1)))
	elif event_type == "skill_activated":
		_host.skill_activated.emit(int(event_payload.get("player_id", -1)), str(event_payload.get("skill_name", "")), (event_payload.get("context", {}) as Dictionary).duplicate(true))
	elif event_type == "skill_target_indicated":
		_host.skill_target_indicated.emit(int(event_payload.get("source_player_id", -1)), _host._int_array(event_payload.get("target_player_ids", []) as Array))
	elif event_type == "equipment_activated":
		_host.equipment_activated.emit(int(event_payload.get("player_id", -1)), str(event_payload.get("equipment_name", "")), (event_payload.get("context", {}) as Dictionary).duplicate(true))
	elif event_type == "voice_presentation":
		# 音源和备用牌音在同一包内，去重必须先于任何本机资源探测。
		var data: Dictionary = event_payload.get("presentation", {})
		if _accept_voice(data):
			_host.voice_presentation_requested.emit(data.duplicate(true))
	elif event_type == "public_card_choice_display":
		_host.public_card_choice_display_changed.emit((event_payload.get("display", {}) as Dictionary).duplicate(true))
	elif event_type == "match_finished":
		_host.match_finished.emit(str(event_payload.get("winner", "")))
	elif event_type == _host.PRESENTATION_EVENT_AHHA_MOMENT_STARTED:
		# 房主广播的阿哈时刻演出开始；复用既有表现信号交给表现层播放过场，
		# 客户端不因此重建规则对象、不配置 AhhaMomentSystem，也不执行任何概率判定与欢愉技队列。
		_host.ahha_moment_started.emit(int(event_payload.get("performance_count", 0)), str(event_payload.get("source", "")))
	elif event_type == "identity_behavior":
		# 房主广播的公开目标行为；客户端用本地身份模型重放同一推断，网络只承载行为本身而非房主算好的标记结果。
		_apply_replayed_identity_behavior(
			int(event_payload.get("actor_id", -1)),
			(event_payload.get("ai_profile", {}) as Dictionary).duplicate(true),
			_host._int_array(event_payload.get("target_ids", []) as Array)
		)
	elif event_type == "identity_response":
		# 房主广播的公开响应牌行为；上下文只含结算方向与相关角色，不含任何隐藏手牌或完整结算上下文。
		_apply_replayed_identity_response(
			int(event_payload.get("responder_id", -1)),
			str(event_payload.get("card_definition_id", "")),
			str(event_payload.get("trick_id", "")),
			(event_payload.get("response_context", {}) as Dictionary).duplicate(true)
		)


## 构建公开目标行为的广播载荷；只含房主已算好的只读身份观察配置与实际目标，不含任何隐藏状态。
func build_identity_behavior_payload(actor_id: int, ai_profile: Dictionary, target_ids: Array[int]) -> Dictionary:
	# 行为玩家稳定 ID；客户端按该 ID 更新自己身份模型中的对应条目。
	var behavior_actor_id: int = actor_id
	# 身份观察配置副本；沿用房主按当时权威快照算好的只读 AI 配置，客户端不重新推导以保证两侧证据完全一致。
	var behavior_ai_profile: Dictionary = ai_profile.duplicate(true)
	# 实际公开目标数组副本；保持声明顺序，空数组表示该行为没有目标。
	var behavior_target_ids: Array[int] = target_ids.duplicate()
	return {
		"actor_id":behavior_actor_id,
		"ai_profile":behavior_ai_profile,
		"target_ids":behavior_target_ids,
	}


## 构建公开响应牌行为的广播载荷；上下文只保留身份模型读取的三个公开键，避免整段结算上下文进入网络。
func build_identity_response_payload(responder_id: int, card_definition_id: String, trick_id: String, response_context: Dictionary) -> Dictionary:
	# 响应者稳定 ID；无懈可击的响应者即本次被观察的角色。
	var response_responder_id: int = responder_id
	# 响应牌定义 ID；客户端用本地同版本数据库解析该牌的模式与显式暴露值。
	var response_card_definition_id: String = card_definition_id
	# 原锦囊定义 ID；客户端据此还原该锦囊对目标的正负行为方向。
	var response_trick_id: String = trick_id
	# 公开响应上下文；只保留原锦囊使用者、当前目标与本次抵消方向，其余结算字段不下发。
	var public_response_context: Dictionary = {
		"source_id":int(response_context.get("source_id", -1)),
		"target_id":int(response_context.get("target_id", -1)),
		"negated":bool(response_context.get("negated", false)),
	}
	return {
		"responder_id":response_responder_id,
		"card_definition_id":response_card_definition_id,
		"trick_id":response_trick_id,
		"response_context":public_response_context,
	}


## 房主把一次公开目标行为广播给全部远端客户端；离线与 REMOTE 模式安全返回，本地观察不受影响。
func _broadcast_identity_behavior(actor_id: int, ai_profile: Dictionary, target_ids: Array[int]) -> void:
	if _host.network_gateway == null or not _host.network_gateway.is_lan_host() or not _host.network_gateway.is_lan_match_active():
		return
	_host.network_gateway.broadcast_game_event("identity_behavior", build_identity_behavior_payload(actor_id, ai_profile, target_ids))


## 房主把一次公开响应牌行为广播给全部远端客户端；网络层只承载公开结算方向，不下发任何身份推断结果。
func _broadcast_identity_response(responder_id: int, card_definition_id: String, trick_id: String, response_context: Dictionary) -> void:
	if _host.network_gateway == null or not _host.network_gateway.is_lan_host() or not _host.network_gateway.is_lan_match_active():
		return
	_host.network_gateway.broadcast_game_event("identity_response", build_identity_response_payload(responder_id, card_definition_id, trick_id, response_context))


## 客户端重放房主广播的公开目标行为；观察者固定为本地真人，因此本地玩家自己的行为与房主一致地不参与自动标记。
func _apply_replayed_identity_behavior(actor_id: int, ai_profile: Dictionary, target_ids: Array[int]) -> void:
	if _host.ai_coordinator == null or actor_id < 0 or ai_profile.is_empty():
		return
	# 重放所用快照；客户端以最近一次房主快照作为身份模型的背景数据，两者都没有时不重放。
	# 联机客户端只使用裁剪后的远端快照，不能读取可能遗留的旧本地对局。
	var observation_snapshot: Dictionary = _host._remote_snapshot
	if observation_snapshot.is_empty():
		return
	_host.ai_coordinator.observe_public_behavior(observation_snapshot, actor_id, ai_profile, target_ids, _host.local_human_player_id)


## 客户端重放房主广播的公开响应牌行为；牌面与锦囊定义从客户端本地数据库解析，不依赖网络下发完整定义。
func _apply_replayed_identity_response(responder_id: int, card_definition_id: String, trick_id: String, response_context: Dictionary) -> void:
	if _host.ai_coordinator == null or responder_id < 0 or card_definition_id.is_empty():
		return
	# 重放所用快照；与目标行为重放共用同一来源，保证两侧证据基于同一份对局数据。
	# 联机客户端只使用裁剪后的远端快照，不读取旧本地对局。
	var observation_snapshot: Dictionary = _host._remote_snapshot
	if observation_snapshot.is_empty():
		return
	# 响应牌静态定义；客户端与房主使用同版本内容数据库，可直接解析响应模式与显式暴露值。
	var counter_card_definition: Dictionary = GameDatabase.get_card(card_definition_id)
	# 原锦囊静态定义；用于把本次无懈的抵消结果还原为对目标的正负行为方向。
	var response_subject_definition: Dictionary = GameDatabase.get_card(trick_id)
	if counter_card_definition.is_empty() or response_subject_definition.is_empty():
		return
	_host.ai_coordinator.observe_card_response(observation_snapshot, responder_id, counter_card_definition, response_subject_definition, response_context, _host.local_human_player_id)


## 有序广播使用独立序号。仅对有序号的请求去重，不根据两端加载速度或本机时间判断。
func _accept_voice(data: Dictionary) -> bool:
	# 以快照标识排除迟到的上局包。开局首次快照到达前允许先收到已经公开的演出。
	var match_id: String = str(data.get("match_id", ""))
	if not match_id.is_empty() and not str(_host._remote_snapshot.get("match_id", "")).is_empty() and match_id != str(_host._remote_snapshot.match_id):
		return false
	if match_id != _voice_match_id:
		_voice_match_id = match_id
		_last_voice_sequence = -1
	# 只比较音频自己的序号，允许跳号，不能借用技能或卡牌的事件 ID。
	var serial: int = int(data.get("sequence", -1))
	if serial < 0:
		return not data.is_empty()
	if serial <= _last_voice_sequence:
		return false
	_last_voice_sequence = serial
	return true


## 清理客户端远端快照；离开房间或房主断开时调用，避免返回主菜单后仍用旧对局数据判断交互。
func clear_remote_network_state() -> void:
	_host._remote_snapshot.clear()
	_last_voice_sequence = -1
	_voice_match_id = ""


## 房主在正式开局广播或重连补发时主动重发当前状态；不推进阶段、不增加动作序号。
func replicate_current_state() -> void:
	_host._emit_state()


## 房主把兼容选择请求只发送给对应远端真人；本地房主和 AI 继续消费原有信号或调度器。
func _replicate_choice_request_to_remote_player(choice_data: Dictionary) -> void:
	if _host.network_gateway == null or not _host.network_gateway.is_lan_host() or not _host.network_gateway.is_lan_match_active():
		return
	# 请求选择者稳定 ID；不存在或已掉线时不发送，断线托管由独立回调接管。
	var chooser_id: int = int(choice_data.get("chooser_id", -1))
	# 对应远端 peer；房主自身固定为1，AI与掉线玩家返回0。
	# 请求的 actor 与候选仍归选择者所有；仅把投递连接解析为其当前合法输入提供者。
	var peer_id: int = _host.network_gateway.get_peer_id_for_player(_host._resolve_turn_input_submitter(chooser_id))
	if peer_id > NetworkGateway.SERVER_PEER_ID:
		# 代理请求可能要求从被操控者切回本体；先发送完整视角与授权，界面才会接受紧随其后的窗口。
		if _host.is_turn_input_delegated(chooser_id) or not _host._get_controlled_actor_ids_for_controller(chooser_id).is_empty():
			_host._emit_state()
		_host.network_gateway.send_choice_request_to_peer(choice_data, peer_id)


## 对局中远端玩家掉线后标记离线托管并注册基础 AI；当前选将、选择窗口或出牌阶段均从现有统一调度入口继续。
func _on_lan_match_peer_disconnected(player_id: int, display_name: String) -> void:
	if _host.network_gateway == null or not _host.network_gateway.is_lan_host() or _host.state == null or _host.state.game_over or player_id < 0:
		return
	# 当前断线玩家状态；已手动托管的玩家也必须切换为离线文案，并禁止后续取消托管。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null:
		return
	if player.auto_managed and player.auto_managed_offline:
		return
	# 掉线者既可能是操控者（其代打权立即失效，被操控者回落为本人）也可能是被操控者（登记一并清除）。
	# 清理排在托管设置之前，避免“登记已失效但仍被认为由掉线玩家操控”的中间态被快照广播出去。
	_host._clear_turn_input_delegation_for_player(player_id)
	_host._set_player_auto_management(player_id, true, true)
	_host.add_log("%s已断开连接，由 AI 接管后续操作。" % display_name)


## 对局中远端玩家携令牌重连成功后恢复真人控制；网关已重绑连接映射，这里负责解除离线托管并补发私有数据。
## 解除托管复用统一托管入口：注销基础 AI、递增动作序号、向重连客户端重发裁剪快照并重发仍在等待的选择请求。
func _on_lan_match_peer_reconnected(player_id: int, display_name: String) -> void:
	if _host.network_gateway == null or not _host.network_gateway.is_lan_host() or _host.state == null or player_id < 0:
		return
	# 重连玩家的权威状态；玩家缺失、终局或未处于托管时不修改任何规则字段，仅补发快照让客户端界面自行恢复。
	var player: PlayerState = _host.state.get_player(player_id)
	if player == null or _host.state.game_over or not player.auto_managed:
		# 未处于托管的正常重连也必须重发授权表：网关在掉线时已回收该 peer 的全部代理权。
		_host._rebuild_lan_proxy_authorizations()
		replicate_current_state()
		return
	_host._set_player_auto_management(player_id, false, false)
	# 重连只按当前权威登记表重新下发代理授权，**不**恢复掉线时已清除的登记：
	# 登记属于“本回合由谁操控”的规则事实，跨断线自动续存会让过期授权重新生效。
	_host._rebuild_lan_proxy_authorizations()
	_host.add_log("%s已重新连接，恢复手动操作。" % display_name)


## 使网关中全部断线座位预约失效；对局结束与重开新局时调用，旧对局的重连令牌不再能恢复座位。
## 重开新局时掉线玩家已不在真人映射内，其规则座位由 AI 正常补位，不存在可交还的托管状态。
func _invalidate_lan_seat_reservations() -> void:
	if _host.network_gateway != null and _host.network_gateway.is_lan_host():
		_host.network_gateway.clear_lan_seat_reservations()


## 客户端根据房主下发的完整合法动作集合生成普通卡牌预览；该结果只控制 UI，不能替代房主最终校验。
func _get_remote_card_use_preview(player_id: int, card_uid: int, selected_target_ids: Array[int]) -> Dictionary:
	# 默认预览；没有匹配动作时仍提供稳定字段，界面可安全禁用确定按钮。
	var result: Dictionary = {
		"card_found":false,
		"can_submit":false,
		"validation_error":"当前卡牌不可用。",
		"legal_target_ids":[],
		"normalized_target_ids":selected_target_ids.duplicate(),
		"target_mode":"",
		"min_targets":0,
		"max_targets":0,
		"description":"",
	}
	if player_id != _host.local_human_player_id or _host._remote_snapshot.is_empty() or bool(_host._remote_snapshot.get("game_over", false)):
		return result
	# 当前私有实体快照；只在本地手牌或木牛“粮”中查找，不读取其他玩家隐藏卡牌。
	var card_snapshot: Dictionary = _find_remote_owned_card_snapshot(player_id, card_uid, false)
	if card_snapshot.is_empty():
		return result
	# 当前静态卡牌定义；目标数量与说明属于公开内容数据，可在客户端本地数据库解析。
	var definition: Dictionary = GameDatabase.get_card(str(card_snapshot.get("definition_id", "")))
	result["card_found"] = true
	result["target_mode"] = str(definition.get("target_mode", ""))
	result["min_targets"] = int(definition.get("min_targets", 0))
	result["max_targets"] = int(definition.get("max_targets", 0))
	result["description"] = str(definition.get("description", ""))
	# 下一步合法目标集合；动作数组已经由房主按当前技能、装备、距离和次数修正完整枚举。
	var legal_target_ids: Array[int] = []
	# 权威动作中的最小目标数；技能或装备修正可以改变静态卡牌定义，因此从实际合法组合重新统计。
	var authoritative_minimum_target_count: int = -1
	# 权威动作中的最大目标数；用于客户端目标选择上限，避免静态 max_targets 忽略临时规则修正。
	var authoritative_maximum_target_count: int = -1
	for action_variant: Variant in _host._remote_snapshot.get("local_legal_actions", []) as Array:
		# 当前候选动作；只匹配同一实体的标准 use_card，不把重铸或装备动作混入目标预览。
		var action: Dictionary = action_variant as Dictionary
		if str(action.get("action_type", "")) != "use_card" or int(action.get("card_uid", -1)) != card_uid:
			continue
		# 当前动作目标；保留借刀杀人等顺序语义，前缀匹配决定下一次可点目标。
		var action_target_ids: Array[int] = _host._int_array(action.get("target_ids", []) as Array)
		authoritative_minimum_target_count = action_target_ids.size() if authoritative_minimum_target_count < 0 else mini(authoritative_minimum_target_count, action_target_ids.size())
		authoritative_maximum_target_count = maxi(authoritative_maximum_target_count, action_target_ids.size())
		if _int_arrays_equal(action_target_ids, selected_target_ids):
			result["can_submit"] = true
			result["validation_error"] = ""
			# 规则展开后的目标列表；群体牌 target_ids 仍为空，暗置预览必须读独立字段。
			var expanded_target_ids: Array[int] = _host._int_array(action.get("normalized_target_ids", []) as Array)
			if expanded_target_ids.is_empty():
				expanded_target_ids = action_target_ids.duplicate()
			result["normalized_target_ids"] = expanded_target_ids
		if _is_int_array_prefix(selected_target_ids, action_target_ids) and action_target_ids.size() > selected_target_ids.size():
			# 当前合法动作中紧随已选前缀的目标；加入去重集合供界面继续高亮。
			var next_target_id: int = action_target_ids[selected_target_ids.size()]
			if not legal_target_ids.has(next_target_id):
				legal_target_ids.append(next_target_id)
	result["legal_target_ids"] = legal_target_ids
	# 群体锦囊：提交形态目标为空，静态 max_targets 仍用于界面；权威组合数量对空数组无意义。
	var remote_target_mode: String = str(result.get("target_mode", ""))
	if remote_target_mode in ["all_players", "all_others"]:
		result["min_targets"] = int(definition.get("min_targets", 0))
		result["max_targets"] = int(definition.get("max_targets", 99))
	elif authoritative_minimum_target_count >= 0:
		result["min_targets"] = authoritative_minimum_target_count
		result["max_targets"] = authoritative_maximum_target_count
	return result


## 客户端根据房主合法动作集合生成装备主动预览；当前实现通用支持“材料为动作牌”和“装备为动作牌”两类元数据。
func _get_remote_equipment_action_preview(player_id: int, equipment_uid: int, payload: Dictionary, selected_target_ids: Array[int]) -> Dictionary:
	if player_id != _host.local_human_player_id or _host._remote_snapshot.is_empty():
		return {}
	# 当前装备快照；只从本地玩家公开装备区按实体 UID 查找。
	var equipment_snapshot: Dictionary = _find_remote_owned_card_snapshot(player_id, equipment_uid, true)
	if equipment_snapshot.is_empty():
		return {}
	# 当前装备定义；主动动作类型、材料数量和动作牌来源均由卡牌源码元数据前置声明。
	var definition: Dictionary = GameDatabase.get_card(str(equipment_snapshot.get("definition_id", "")))
	# 装备声明的出牌阶段动作类型；空值表示该装备没有可从此入口发动的主动动作。
	var action_type: String = str(definition.get("play_phase_action_type", ""))
	# 装备动作要求的材料数量；客户端据此判断是否具备形成完整合法动作的可能。
	var required_material_count: int = int(definition.get("play_phase_material_count", 0))
	# 动作牌来源模式；material 表示材料本身作为动作牌，其余模式使用装备实体作为动作牌。
	var action_card_source: String = str(definition.get("play_phase_action_card_source", "equipment"))
	# 当前客户端已选材料；顺序只用于提交表现，合法动作匹配按成员集合处理。
	var material_card_uids: Array[int] = _host._int_array(payload.get("material_card_uids", []) as Array)
	# 匹配当前材料的权威合法动作；只有完整材料组合才会产生候选。
	var matching_actions: Array[Dictionary] = []
	for action_variant: Variant in _host._remote_snapshot.get("local_legal_actions", []) as Array:
		# 当前权威合法动作；必须同时匹配动作类型、装备实体与已选材料。
		var action: Dictionary = action_variant as Dictionary
		if str(action.get("action_type", "")) != action_type:
			continue
		if action_card_source == "material":
			if material_card_uids.size() == 1 and int(action.get("card_uid", -1)) == material_card_uids[0]:
				matching_actions.append(action)
		else:
			# 动作 payload 中的材料；丈八蛇矛等装备以装备 UID 作为 card_uid，并单独保存材料数组。
			var action_material_uids: Array[int] = _host._int_array(((action.get("payload", {}) as Dictionary).get("material_card_uids", []) as Array))
			if int(action.get("card_uid", -1)) == equipment_uid and _int_arrays_have_same_members(action_material_uids, material_card_uids):
				matching_actions.append(action)
	# 装备预览默认值；说明来自本地静态定义，目标字段由匹配动作补齐。
	var result: Dictionary = {
		"card_found":material_card_uids.size() == required_material_count and not matching_actions.is_empty(),
		"can_submit":false,
		"validation_error":"请选择符合要求的手牌材料。",
		"legal_target_ids":[],
		"normalized_target_ids":selected_target_ids.duplicate(),
		"target_mode":"single_other",
		"min_targets":1,
		"max_targets":1,
		"description":str(definition.get("description", "")),
	}
	# 木牛流马的第一段只有材料选择；转移目标改由存入成功后的独立询问决定，因此本段不提供任何目标。
	if action_type == "store_wooden_ox" and not matching_actions.is_empty():
		result["card_found"] = material_card_uids.size() == required_material_count
		result["can_submit"] = bool(result["card_found"])
		result["validation_error"] = "" if bool(result["can_submit"]) else "请选择一张要存入木牛流马的手牌。"
		result["confirm_prompt"] = "确定后将这张手牌扣置为“粮”"
		result["legal_target_ids"] = []
		result["target_mode"] = "none"
		result["min_targets"] = 0
		result["max_targets"] = 0
		return result
	# 普通装备动作；使用完整合法动作目标数组执行前缀与精确匹配。
	var legal_target_ids: Array[int] = []
	for action: Dictionary in matching_actions:
		# 当前装备动作的有序目标数组；顺序影响多目标装备动作的后续选择提示。
		var action_target_ids: Array[int] = _host._int_array(action.get("target_ids", []) as Array)
		if _int_arrays_equal(action_target_ids, selected_target_ids):
			result["can_submit"] = true
			result["validation_error"] = ""
		if _is_int_array_prefix(selected_target_ids, action_target_ids) and action_target_ids.size() > selected_target_ids.size():
			# 当前匹配动作的下一合法目标；重复目标只保留一次高亮记录。
			var next_target_id: int = action_target_ids[selected_target_ids.size()]
			if not legal_target_ids.has(next_target_id):
				legal_target_ids.append(next_target_id)
	result["legal_target_ids"] = legal_target_ids
	return result


## 在远端裁剪快照中按 UID 查找本地玩家拥有的牌；equipment_only 决定搜索装备区或手牌与木牛区。
func _find_remote_owned_card_snapshot(player_id: int, card_uid: int, equipment_only: bool) -> Dictionary:
	for player_variant: Variant in _host._remote_snapshot.get("players", []) as Array:
		# 当前玩家快照；只处理与本地稳定玩家 ID 匹配的私有对象。
		var player_snapshot: Dictionary = player_variant as Dictionary
		if int(player_snapshot.get("player_id", -1)) != player_id:
			continue
		if equipment_only:
			for equipment_variant: Variant in (player_snapshot.get("equipment", {}) as Dictionary).values():
				# 当前公开装备实体；装备区牌面公开，可直接按 UID 返回完整副本。
				var equipment: Dictionary = equipment_variant as Dictionary
				if int(equipment.get("uid", -1)) == card_uid:
					return equipment.duplicate(true)
			return {}
		for card_variant: Variant in player_snapshot.get("hand", []) as Array:
			# 当前本地手牌实体；裁剪快照只会为观察者本人提供完整牌面。
			var hand_card: Dictionary = card_variant as Dictionary
			if int(hand_card.get("uid", -1)) == card_uid:
				return hand_card.duplicate(true)
		for card_variant: Variant in player_snapshot.get("wooden_ox_storage", []) as Array:
			# 当前木牛私有存牌实体；与手牌采用相同 UID 查找和副本返回规则。
			var stored_card: Dictionary = card_variant as Dictionary
			if int(stored_card.get("uid", -1)) == card_uid:
				return stored_card.duplicate(true)
		return {}
	return {}


## 判断两个整数数组是否逐项相等；目标选择顺序具有规则语义，不能使用无序集合比较。
func _int_arrays_equal(first_values: Array[int], second_values: Array[int]) -> bool:
	if first_values.size() != second_values.size():
		return false
	for index: int in range(first_values.size()):
		if first_values[index] != second_values[index]:
			return false
	return true


## 判断已选目标是否为某条完整合法动作目标的顺序前缀；用于借刀杀人等分步多目标高亮。
func _is_int_array_prefix(prefix_values: Array[int], complete_values: Array[int]) -> bool:
	if prefix_values.size() > complete_values.size():
		return false
	for index: int in range(prefix_values.size()):
		if prefix_values[index] != complete_values[index]:
			return false
	return true


## 判断两个材料 UID 数组是否包含相同成员；装备材料顺序不改变规则结果，但重复 UID 仍会因计数不等被拒绝。
func _int_arrays_have_same_members(first_values: Array[int], second_values: Array[int]) -> bool:
	if first_values.size() != second_values.size():
		return false
	for value: int in first_values:
		if not second_values.has(value):
			return false
	return true


## 将一条规则日志广播给全部局域网客户端；日志文本属于公开语义，不包含节点或可执行对象。
func _replicate_log_event(message: String) -> void:
	if _host.network_gateway != null and _host.network_gateway.is_lan_host() and _host.network_gateway.is_lan_match_active():
		_host.network_gateway.broadcast_game_event("log_added", {"message":message})


## 广播公开牌面表现；发送前移除“哪些玩家曾私下知晓此牌”等不影响画面的内部可见性元数据。
func _replicate_card_presentation_event(presentation_data: Dictionary) -> void:
	if _host.network_gateway == null or not _host.network_gateway.is_lan_host() or not _host.network_gateway.is_lan_match_active():
		return
	# 可发送表现副本；卡牌已经进入使用、展示或判定公共事件，牌面本身可公开。
	var safe_presentation: Dictionary = presentation_data.duplicate(true)
	# 可发送牌面副本；移除仅供权威端追踪隐藏知识的内部字段后再广播。
	var safe_card: Dictionary = (safe_presentation.get("card_data", {}) as Dictionary).duplicate(true)
	safe_card.erase("known_to")
	safe_card.erase("private_owner_id")
	safe_presentation["card_data"] = safe_card
	_host.network_gateway.broadcast_game_event("card_presentation", {"presentation":safe_presentation})


## 广播技能发动与卡牌使用、打出的语音表现；负载只含已公开数据，不泄露手牌归属、身份或随机种子。
func _replicate_voice_presentation_event(presentation_data: Dictionary) -> void:
	if _host.network_gateway == null or not _host.network_gateway.is_lan_host() or not _host.network_gateway.is_lan_match_active():
		return
	# 可发送副本；音频负载本身不含任何隐藏知识，深复制后即可安全广播给全部客户端。
	var safe_presentation: Dictionary = presentation_data.duplicate(true)
	_host.network_gateway.broadcast_game_event("voice_presentation", {"presentation":safe_presentation})


## 按观察者裁剪牌区移动表现；非当事人看到摸牌或私有手牌转移时只收到 UID 和统一牌背语义。
func _replicate_card_transfer_event(card_data: Dictionary, source_player_id: int, source_zone: String, target_player_id: int, target_zone: String) -> void:
	if _host.network_gateway == null or not _host.network_gateway.is_lan_host() or not _host.network_gateway.is_lan_match_active():
		return
	for peer_id_variant: Variant in _host.network_gateway.get_remote_player_assignments().keys():
		# 当前远端网络 peer；每个观察者需要独立裁剪同一次移动表现。
		var peer_id: int = int(peer_id_variant)
		# 当前 peer 对应的稳定玩家 ID；决定该观察者是否为私有牌转移当事人。
		var viewer_id: int = int(_host.network_gateway.get_remote_player_assignments().get(peer_id, -1))
		# 当前观察者能否看到完整牌面；公共来源、公开弃牌和转移当事人均可见。
		var reveal_card: bool = target_zone == "discard_pile" or source_player_id == viewer_id or target_player_id == viewer_id or source_zone not in ["draw_pile", "hand", "wooden_ox"]
		# 观察者牌面副本；未知牌只保留动画去重 UID 与可选摸牌批次编号。
		var viewer_card: Dictionary = card_data.duplicate(true) if reveal_card else {"uid":int(card_data.get("uid", -1))}
		if card_data.has(_host.DRAW_PRESENTATION_BATCH_ID_KEY):
			viewer_card[_host.DRAW_PRESENTATION_BATCH_ID_KEY] = int(card_data.get(_host.DRAW_PRESENTATION_BATCH_ID_KEY, -1))
		viewer_card.erase("known_to")
		viewer_card.erase("private_owner_id")
		_host.network_gateway.send_game_event_to_peer("card_transfer", {
			"card":viewer_card,
			"source_player_id":source_player_id,
			"source_zone":source_zone,
			"target_player_id":target_player_id,
			"target_zone":target_zone,
		}, peer_id)


## 广播摸牌表现批次开始；该事件只包含批次与目标玩家 ID，不包含牌面。
func _replicate_draw_batch_started_event(batch_id: int, player_id: int) -> void:
	if _host.network_gateway != null and _host.network_gateway.is_lan_host() and _host.network_gateway.is_lan_match_active():
		_host.network_gateway.broadcast_game_event("draw_batch_started", {"batch_id":batch_id, "player_id":player_id})


## 广播摸牌表现批次完成；客户端据此统一播放已经按观察者裁剪的批次卡牌。
func _replicate_draw_batch_finished_event(batch_id: int, player_id: int) -> void:
	if _host.network_gateway != null and _host.network_gateway.is_lan_host() and _host.network_gateway.is_lan_match_active():
		_host.network_gateway.broadcast_game_event("draw_batch_finished", {"batch_id":batch_id, "player_id":player_id})


## 广播牌面动画所有权重置信号；只含公开稳定 UID，不携带规则状态。
func _replicate_card_animation_reset_event(card_uid: int) -> void:
	if _host.network_gateway != null and _host.network_gateway.is_lan_host() and _host.network_gateway.is_lan_match_active():
		_host.network_gateway.broadcast_game_event("card_animation_reset", {"card_uid":card_uid})


## 广播已经实际发动的技能提示；上下文必须保持可序列化，只供目标线与中央提示消费。
func _replicate_skill_activated_event(player_id: int, skill_name: String, context: Dictionary) -> void:
	if _host.network_gateway != null and _host.network_gateway.is_lan_host() and _host.network_gateway.is_lan_match_active():
		# 只复制桌面绘制所需的公开字段，费用牌、私有选择和规则结果留在权威端。
		var public_context: Dictionary = {}
		for key: String in ["activation_id", "target_id", "target_ids", "recipient_id", "slash_user_id"]:
			if context.has(key):
				public_context[key] = context[key]
		_host.network_gateway.broadcast_game_event("skill_activated", {"player_id":player_id, "skill_name":skill_name, "context":public_context.duplicate(true)})


## 广播技能目标指示器请求；只发送来源与目标稳定ID，客户端自行解析座位锚点与绘制样式。
## 规则只在本机权威端推进，因此技能改写目标时客户端不会重跑同一段代码，必须依赖本广播才能看到同一指向。
func _replicate_skill_target_indicated_event(source_player_id: int, target_player_ids: Array[int]) -> void:
	if _host.network_gateway != null and _host.network_gateway.is_lan_host() and _host.network_gateway.is_lan_match_active():
		_host.network_gateway.broadcast_game_event("skill_target_indicated", {"source_player_id":source_player_id, "target_player_ids":target_player_ids.duplicate()})


## 广播已经实际生效的装备提示；不发送装备运行时实例或触发订阅。
func _replicate_equipment_activated_event(player_id: int, equipment_name: String, context: Dictionary) -> void:
	if _host.network_gateway != null and _host.network_gateway.is_lan_host() and _host.network_gateway.is_lan_match_active():
		_host.network_gateway.broadcast_game_event("equipment_activated", {"player_id":player_id, "equipment_name":equipment_name, "context":context.duplicate(true)})


## 广播公共选牌展示变化；五谷丰登等固定牌位对全部观察者可见，私有候选仍走定向选择请求。
func _replicate_public_card_choice_display_event(display_data: Dictionary) -> void:
	if _host.network_gateway != null and _host.network_gateway.is_lan_host() and _host.network_gateway.is_lan_match_active():
		_host.network_gateway.broadcast_game_event("public_card_choice_display", {"display":display_data.duplicate(true)})


## 广播终局结果；客户端只更新表现和后续按钮，不在本地重复执行奖惩或胜负判定。
func _replicate_match_finished_event(winner: String) -> void:
	if _host.network_gateway != null and _host.network_gateway.is_lan_host() and _host.network_gateway.is_lan_match_active():
		_host.network_gateway.broadcast_game_event("match_finished", {"winner":winner})


## 广播阿哈时刻演出开始；客户端据此播放同一次过场动画并自行决定是否暂停本机表现。
## 与其它 _replicate_* 一致，只在本机是房主且对局活跃时发送，离线与客户端模式零副作用。
## 不做去重：单次性由 AhhaMomentSystem 的本轮额度保证，重复广播本身就是“重播”语义。
## 只广播表现，不含暂停指令：客户端是“因为自己收到表现事件而自行暂停”，不是被远端命令暂停。
func _replicate_ahha_moment_started_event(performance_count: int, source: String) -> void:
	if _host.network_gateway == null or not _host.network_gateway.is_lan_host() or not _host.network_gateway.is_lan_match_active():
		return
	# 可发送负载；参演数量与来源常量都取自系统公开常量，本身不含任何隐藏知识，无需裁剪。
	_host.network_gateway.broadcast_game_event(_host.PRESENTATION_EVENT_AHHA_MOMENT_STARTED, {
		"performance_count":performance_count,
		"source":source,
	})
