extends RefCounted

## 对局输入委托、授权与视角切换。对局状态仍以权威端为准。

## 权威对局，复用唯一事件栈、状态及选择协议。
var _host: MatchController


## 只在控制器创建时绑定，所有按局数据仍使用当前对局的生命周期。
func _init(host: MatchController) -> void:
	_host = host


## 建立「被操控者的本回合由操控者执行」的权威登记。
## 该端口只表达“谁提供输入”，不改变回合归属、不推进阶段、不解释任何具体牌或技能的含义；
## 调用方（例如延时锦囊判定为梅花时的牌效）负责决定何时登记，本机制不认识「主演」等任何内容概念。
## 前置条件（任一不满足即返回false且**不产生任何副作用**）：
## ① 两名角色均存在、存活且未移出游戏；② 不允许自己操控自己（禁止自环）；
## ③ 被操控者必须是当前回合角色（本回合才有“由别人代打”的语义）；
## ④ 操控者本人当前不得正在被他人操控（禁止链式操控）。
## 幂等与顶替：重复登记同一对返回true且不产生第二条事实；同一被操控者换一名操控者时按“唯一操控者”口径顶替。
## 输入来源：离线且操控者是本机真人时注销被操控者的基础AI并由真人代打，否则保持该座位由基础AI提供输入；
## 局域网下额外向网络网关下发代理授权，无法建立授权通道时按 TURN_INPUT_DELEGATE_LAN_REASON 显式降级。
## 返回值：登记成功（含幂等重复登记）为true；前置条件失败为false。
func begin_turn_input_delegation(controlled_player_id: int, controller_player_id: int) -> bool:
	if _host.state == null or _host.state.game_over or controlled_player_id < 0 or controller_player_id < 0:
		return false
	# 被操控者与操控者的权威状态；缺失、已死亡或已离场都不能建立登记。
	var controlled_player: PlayerState = _host.state.get_player(controlled_player_id)
	var controller_player: PlayerState = _host.state.get_player(controller_player_id)
	if controlled_player == null or controller_player == null:
		return false
	if not controlled_player.alive or controlled_player.out_of_game or not controller_player.alive or controller_player.out_of_game:
		return false
	if controlled_player_id == controller_player_id:
		return false
	if _host.state.current_player_id != controlled_player_id:
		return false
	# 禁止链式操控：操控者本人若正被他人操控，其输入归属已经不确定，不能再替第三人提供输入。
	if controller_player.turn_input_delegate_id != _host.TURN_INPUT_DELEGATE_NONE:
		return false
	# 幂等：已登记同一对时不重建任何状态，直接返回成功。
	if controlled_player.turn_input_delegate_id == controller_player_id:
		return true
	# 顶替：同一被操控者同一时刻至多一名操控者，旧操控者的授权表在写入新登记后统一重建。
	controlled_player.turn_input_delegate_id = controller_player_id
	_host._turn_input_delegation_turns[controlled_player_id] = {
		"turn_player_id": _host.state.current_player_id,
		"turn_number": _host.state.turn_number,
	}
	# 按操控者性质同步被操控者的输入来源：本机真人代打则注销其基础AI，其余情形保留该座位自己的输入通道。
	_sync_controlled_player_input_source(controlled_player_id, controller_player_id)
	# 重新登记成功后先清除上一次的降级诊断，再由本次授权结果决定是否重新写入。
	_host._turn_input_delegator_diagnostic_reason = ""
	# 局域网需要把「哪个 peer 可以代哪个 actor 提交」下发给网关，作为封包入口的第一道防线。
	# 授权通道建立不了时按显式降级处理：规则事实仍然成立（本回合确实由该操控者负责），
	# 但输入改由基础AI提供，并把该座位的真人输入通道让给AI，避免出现“谁都不能提交”的停滞。
	if _is_lan_authority_session() and not _install_lan_proxy_authorization(controller_player_id):
		_host._turn_input_delegator_diagnostic_reason = _host.TURN_INPUT_DELEGATE_LAN_REASON
		_apply_degraded_ai_input_source(controlled_player_id)
		_host.add_log("局域网代理授权不可用，该回合改由基础 AI 执行。")
	_host.refresh_public_state_snapshot()
	return true


## 撤销操控登记；controlled_player_id 小于0表示清除全场全部登记。
## 撤销与「第一视角归还」「代理授权回收」在同一处完成，避免出现“登记已清、视角或授权仍停在别人身上”的悬空状态。
## 返回值：至少清除了一条有效登记时为true；无可清除内容时为false。
func end_turn_input_delegation(controlled_player_id: int = -1) -> bool:
	if _host.state == null:
		return false
	if controlled_player_id >= 0:
		# 单条撤销不做回合匹配：显式撤销语义就是“立刻结束”，调用方已明确知道自己在撤销哪一条。
		return _clear_turn_input_delegation(controlled_player_id, _host.TURN_INPUT_DELEGATE_NONE, _host.TURN_INPUT_DELEGATE_NONE)
	# 全场清除；清除后统一归还第一视角并回收全部代理授权。
	var cleared_any: bool = false
	for player: PlayerState in _host.state.players:
		if player != null and player.turn_input_delegate_id != _host.TURN_INPUT_DELEGATE_NONE:
			player.turn_input_delegate_id = _host.TURN_INPUT_DELEGATE_NONE
			_host._turn_input_delegation_turns.erase(player.player_id)
			_sync_controlled_player_input_source(player.player_id, _host.TURN_INPUT_DELEGATE_NONE)
			cleared_any = true
	if not cleared_any:
		return false
	_rebuild_lan_proxy_authorizations()
	_restore_offline_view_after_delegation()
	_host.refresh_public_state_snapshot()
	return true


## 返回被操控者的操控者稳定ID；无登记、角色无效或对局不存在时返回 -1。纯查询，不写任何状态。
func get_turn_input_delegate_id(controlled_player_id: int) -> int:
	if _host.state == null or controlled_player_id < 0:
		return _host.TURN_INPUT_DELEGATE_NONE
	var player: PlayerState = _host.state.get_player(controlled_player_id)
	return player.turn_input_delegate_id if player != null else _host.TURN_INPUT_DELEGATE_NONE


## 判断指定角色当前是否正被他人操控。纯查询端口，供技能条件、界面表现与AI评估共用同一口径。
func is_turn_input_delegated(controlled_player_id: int) -> bool:
	return get_turn_input_delegate_id(controlled_player_id) != _host.TURN_INPUT_DELEGATE_NONE


## 返回指定 actor 当前是否被规则锁定操作（正被他人操控，本人不得提交）。纯查询，不写状态。
## 本判定**不复用** PlayerState.auto_managed：后者的语义是“基础AI代打”并会注册AI策略，
## 与本机制的“真人代打”语义不可混用，否则会出现真人与AI争抢同一 actor 的提交。
func _is_turn_input_locked(actor_id: int) -> bool:
	return is_turn_input_delegated(actor_id)


## 返回本次提交的调用方是否为该 actor 的**合法输入提供者**；用于输入锁定，允许代理而拒绝本人。
## 作用域严格限定于局域网客户端会话：只有客户端存在“本机绑定身份 vs 本机当前操作对象”的分歧，
## 因此本判定只负责拦住“已把视角切给被操控者、却又用被操控者自己的身份上行”的越权提交。
## 局域网房主与离线会话由既有的网关 peer 复核与本地座次判定负责，本函数一律返回 true 以保持既有行为不变
## （离线界面、AI、技能续接都可能替其它座位提交选择，额外收紧会破坏这些正式路径）。
## submitter_player_id 为动作提供者；小于0时按本机协议身份解析（界面与内部AI路径的标准写法）。
func _is_authorized_turn_input_caller(actor_id: int, submitter_player_id: int = -1) -> bool:
	if _host.network_gateway == null or not _host.network_gateway.is_lan_client():
		return true
	var effective_submitter_id: int = submitter_player_id if submitter_player_id >= 0 else _bound_local_player_id()
	return _resolve_turn_input_submitter(actor_id) == effective_submitter_id


## 解析「谁有权提供该角色的操作」；无代理时返回该角色本人。
## 该函数是三处权限判定（正式回合动作提交、可作答人类判定、局域网房主授权复核）的**唯一代理解析入口**，
## 任何新增的权限判定都必须走它，禁止各写一份内联判断，否则会出现“能取到动作却提交被拒”或反向缺陷。
## 返回值：合法提交者的稳定 player_id；角色无效或无登记时返回 actor_id 本身。
func _resolve_turn_input_submitter(actor_id: int) -> int:
	var delegate_id: int = get_turn_input_delegate_id(actor_id)
	return delegate_id if delegate_id != _host.TURN_INPUT_DELEGATE_NONE else actor_id


## 绑定局域网客户端的协议身份；由开局绑定入口调用，之后不再随界面视角变化。
## 房主与离线不调用它（其协议身份就是本地座次），因此本地授权复核仍按 local_human_player_id 判定。
func _bind_lan_bound_player_id(player_id: int) -> void:
	_host._lan_bound_player_id = player_id


## 返回本连接在协议与授权语义上代表的稳定玩家 ID。
## 离线与局域网房主返回 local_human_player_id：这两者的协议身份与本地座次恒等，允许“控制所有角色”改写它。
## 局域网客户端返回开局绑定值 _lan_bound_player_id：该值不随代理视角变化，是上行归属与代理授权的唯一依据。
## 方向性说明：代理提交授权、上行归属与可作答判定必须用本函数；界面呈现与动作构造用 local_human_player_id，
## 后者在局域网操控期间会被代理快照改写为被操控者，二者不可互换（互换即产生越权或界面错人）。
func _bound_local_player_id() -> int:
	# 房主同样会因代打切换界面视角；LAN 两端都必须使用开局锁定的协议身份。
	if _host.network_gateway != null and _host.network_gateway.mode == NetworkGateway.Mode.LAN and _host._lan_bound_player_id >= 0:
		return _host._lan_bound_player_id
	# 离线：优先使用“本机真人是谁”的影子值；未开局或手工装配的控制器没有影子值时回落到本地座次，
	# 保证任何未经过正式 start_match 的调用方都不会得到一个无效身份（-1 会被误判成“非法提交者”）。
	if _host.network_gateway == null or _host.network_gateway.mode != NetworkGateway.Mode.LAN:
		return _host._offline_human_identity_id if _host._offline_human_identity_id >= 0 else _host.local_human_player_id
	return _host.local_human_player_id


## 清除指定被操控者的操控登记，并在需要时归还第一视角与回收代理授权。
## turn_player_id 与 turn_number 用于跨回合安全匹配：只有“登记时所在的那个回合角色 + 回合号”同时成立才到期，
## 因此无关角色的回合结束不会误清除别的登记（与【万死】等既有时机的双重匹配口径一致）。
## 传 TURN_INPUT_DELEGATE_NONE 表示无条件清除（显式撤销路径使用）。
## 返回值：确实清除了登记时为true。
func _clear_turn_input_delegation(controlled_player_id: int, turn_player_id: int = MatchController.TURN_INPUT_DELEGATE_NONE, turn_number: int = MatchController.TURN_INPUT_DELEGATE_NONE) -> bool:
	if _host.state == null or controlled_player_id < 0:
		return false
	# 被操控者权威状态；角色缺失时清除残留索引即可，登记事实本身已无承载对象。
	var controlled_player: PlayerState = _host.state.get_player(controlled_player_id)
	if controlled_player == null:
		_host._turn_input_delegation_turns.erase(controlled_player_id)
		return false
	if controlled_player.turn_input_delegate_id == _host.TURN_INPUT_DELEGATE_NONE:
		_host._turn_input_delegation_turns.erase(controlled_player_id)
		return false
	# 跨回合安全匹配；索引缺失（例如从存档恢复）时按安全回退处理：当前回合结束时无条件清除该登记，
	# 只可能比“真实登记的回合”提前一轮到期，不会产生永久残留。
	var needs_turn_match: bool = turn_player_id != _host.TURN_INPUT_DELEGATE_NONE or turn_number != _host.TURN_INPUT_DELEGATE_NONE
	var delegation_turn: Dictionary = _host._turn_input_delegation_turns.get(controlled_player_id, {}) as Dictionary
	if needs_turn_match and not delegation_turn.is_empty():
		if turn_player_id != _host.TURN_INPUT_DELEGATE_NONE and int(delegation_turn.get("turn_player_id", _host.TURN_INPUT_DELEGATE_NONE)) != turn_player_id:
			return false
		if turn_number != _host.TURN_INPUT_DELEGATE_NONE and int(delegation_turn.get("turn_number", _host.TURN_INPUT_DELEGATE_NONE)) != turn_number:
			return false
	controlled_player.turn_input_delegate_id = _host.TURN_INPUT_DELEGATE_NONE
	_host._turn_input_delegation_turns.erase(controlled_player_id)
	_sync_controlled_player_input_source(controlled_player_id, _host.TURN_INPUT_DELEGATE_NONE)
	_rebuild_lan_proxy_authorizations()
	_restore_offline_view_after_delegation()
	_host.refresh_public_state_snapshot()
	return true


## 按当前权威登记表整体重建网络网关的代理授权表。
## 授权表只有这一个写点：登记写入与登记清除各调用一次，禁止其他位置直接改网关授权，
## 否则会出现“登记已撤销但仍能代理提交”的越权缺陷（对应设计风险 RK6）。
func _rebuild_lan_proxy_authorizations() -> void:
	if _host.network_gateway == null:
		return
	# 当前全部授权项；键为操控者 player_id，值为该操控者被授权代提交的 actor 列表。
	var authorized_actors_by_controller: Dictionary = {}
	if _host.state != null:
		for player: PlayerState in _host.state.players:
			if player == null or player.turn_input_delegate_id == _host.TURN_INPUT_DELEGATE_NONE:
				continue
			var controller_id: int = player.turn_input_delegate_id
			if not authorized_actors_by_controller.has(controller_id):
				authorized_actors_by_controller[controller_id] = [] as Array[int]
			(authorized_actors_by_controller[controller_id] as Array[int]).append(player.player_id)
	# 逐 peer 下发；房主本机（SERVER_PEER_ID）不参与 peer 授权，其提交由本地身份校验覆盖。
	for peer_id_variant: Variant in _host.network_gateway.get_remote_player_assignments().keys():
		var peer_id: int = int(peer_id_variant)
		var viewer_id: int = _host.network_gateway.get_remote_player_assignments().get(peer_id, -1)
		var actor_ids: Array[int] = authorized_actors_by_controller.get(viewer_id, [] as Array[int]) as Array[int]
		_host.network_gateway.set_lan_proxy_actor_ids(peer_id, actor_ids.duplicate())


## 为一个操控者安装局域网代理授权；返回是否成功建立授权通道。
## 授权条件不足时必须返回false，由调用方按 TURN_INPUT_DELEGATE_LAN_REASON 显式降级为基础AI代打，
## 不允许静默失效（否则被操控者的回合会既没有真人输入也没有AI输入而永久停滞）。
func _install_lan_proxy_authorization(controller_player_id: int) -> bool:
	if _host.network_gateway == null:
		return false
	# 操控者是房主本机时无需 peer 授权：其提交走本地路径，由 _is_lan_proxy_submission_authorized 的房主分支校验。
	if controller_player_id == _bound_local_player_id() and _host.network_gateway.is_lan_host():
		# 顶替远端操控者时也要回收其旧授权，房主本机本身无需新增 peer 授权。
		_rebuild_lan_proxy_authorizations()
		return true
	# 操控者对应的远端 peer；无效映射说明该操控者不在线，无法接收代理权。
	var controller_peer_id: int = _host.network_gateway.get_peer_id_for_player(controller_player_id)
	if controller_peer_id <= NetworkGateway.SERVER_PEER_ID:
		_host._turn_input_delegator_diagnostic_reason = _host.TURN_INPUT_DELEGATE_LAN_REASON
		return false
	_rebuild_lan_proxy_authorizations()
	return true


## 判断当前会话是否属于「有房主权威的局域网对局」；离线程与联机客户端都不做代理授权下发。
func _is_lan_authority_session() -> bool:
	return _host.network_gateway != null and _host.network_gateway.is_lan_host() and _host.network_gateway.is_lan_match_active()


## 返回本次网络动作是否由「actor 的合法输入提供者」所对应的 peer 发出；房主侧代理提交的第二道防线。
## 第一道防线在网关封包入口（peer 是否被登记为任何 actor 的代理，防止伪造封包越权）；
## 本函数把“发送者身份”与“该 actor 的合法提交者”对齐，因此它同时承担两件事：
## ① 代理授权正确性；② **回合操控的输入锁定**——被操控者的操作只能由操控者提供，被操控者本人以自己身份上行会被拒绝。
## 安全要点：本判定**只在发送者仍是有效远端真人时**才生效。命令回流信号可能在同一帧内进一步触发房主本机的
## 后续动作（例如房主收到客人提交后立即自行重开新局），此时网关的“当前发送者”仍停留在此前那个 peer 上；
## 若不校验 peer 有效性，那些房主本机动作会被误判成该远端 peer 的越权提交并整体拒绝（表现为重开后房主选将卡死）。
## 返回值：离线、房主本机提交、发送者已不是有效远端真人，或发送者确为该 actor 的合法提交者时为true。
func _is_lan_proxy_submission_authorized(action: PlayerAction) -> bool:
	if action == null or _host.network_gateway == null or not _host.network_gateway.is_lan_host():
		return true
	# 当前远端发送 peer；SERVER_PEER_ID 表示房主本机直接提交。
	var incoming_peer_id: int = _host.network_gateway.get_current_incoming_peer_id()
	if incoming_peer_id <= NetworkGateway.SERVER_PEER_ID:
		return _resolve_turn_input_submitter(action.actor_id) == _bound_local_player_id()
	# 发送者对应的在线稳定玩家 ID；无法反查说明该 peer 已被替换或断开，本次提交不再属于它。
	var sender_player_id: int = int(_host.network_gateway.get_remote_player_assignments().get(incoming_peer_id, -1))
	if sender_player_id < 0:
		return true
	# 核心判定：发送者必须恰好是该 actor 的合法提交者（未登记代理时即 actor 本人）。
	return _resolve_turn_input_submitter(action.actor_id) == sender_player_id


## 把被操控座的输入来源切换为基础AI；仅在操控登记无法建立真人输入通道（局域网显式降级）时调用。
## 该座位的真人输入通道必须同时让出：否则被操控者仍会以为自己能提交，而实际提交会被输入锁定拒绝，
## 表现为该回合既没有真人输入也没有AI输入而永久停滞。本函数只改输入来源，不改任何规则事实与到期语义。
func _apply_degraded_ai_input_source(controlled_player_id: int) -> void:
	if _host.ai_coordinator == null:
		return
	if not _host.ai_coordinator.is_ai_controlled(controlled_player_id):
		_host.ai_coordinator.register_basic_ai(controlled_player_id)


## 同步被操控者的输入来源：操控者是本机真人时注销其基础AI（改用真人输入），其余情形只在**该座位本来就没有
## 人类输入通道**时才补注册基础AI。本函数只做「谁能提交」的输入源同步，不改任何规则事实，也不决定何时登记或到期。
## 关键约束：局域网对局中的每个真人座位都有自己的上行通道，此时**不得**再为它注册基础AI——
## 否则AI会与真人争抢同一 actor 的提交，表现为该座位的输入被AI抢占、真人提交被判越权而整局停滞。
## 判定不读 `_control_all_characters_enabled`：登记已经表明该 actor 由本机真人负责，无论该本地设置是否开启，
## 都必须释放它的基础AI。否则“设置开启 + 有操控登记”时视角一旦跳到操控者，被操控者就会同时被AI接管。
func _sync_controlled_player_input_source(controlled_player_id: int, controller_player_id: int) -> void:
	if _host.ai_coordinator == null or _host.state == null:
		return
	var controlled_player: PlayerState = _host.state.get_player(controlled_player_id)
	if controlled_player == null:
		return
	# 输入来源跟随操控者而非原座位：远端真人代打 AI 座位时也必须停用原 AI，避免抢答。
	# 反向由 AI 操控真人座位时则启用该 actor 的 AI，确保原真人被锁定后仍有输入提供者。
	if controller_player_id >= 0 and _is_lan_authority_session():
		# 操控者托管时其输入仍由 AI 提供；在线映射本身不代表真人正在作答。
		var controller_player: PlayerState = _host.state.get_player(controller_player_id)
		if controller_player != null and not controller_player.auto_managed and (controller_player_id == _bound_local_player_id() or _host.network_gateway.get_peer_id_for_player(controller_player_id) > NetworkGateway.SERVER_PEER_ID):
			_host.ai_coordinator.unregister_ai(controlled_player_id)
			_host._set_player_auto_management(controlled_player_id, false, false)
			return
		_apply_degraded_ai_input_source(controlled_player_id)
		return
	if controller_player_id == _bound_local_player_id() or (controller_player_id == _host.TURN_INPUT_DELEGATE_NONE and controlled_player_id == _bound_local_player_id()):
		# 由本机真人代打：注销基础AI并解除托管，避免真人与AI同时向同一 actor 提交。
		_host.ai_coordinator.unregister_ai(controlled_player_id)
		_host._set_player_auto_management(controlled_player_id, false, false)
		return
	# 该座位已经有人类输入通道（在线的局域网真人）时不注册AI：它自己能提交，登记只改变“由谁提供输入”的判定。
	var has_human_channel: bool = _host.network_gateway != null and _host.network_gateway.is_lan_host() \
		and _host.network_gateway.is_lan_match_active() \
		and _host.network_gateway.get_peer_id_for_player(controlled_player_id) > NetworkGateway.SERVER_PEER_ID
	if has_human_channel:
		# 操控结束后，移除仅为代理期间补装的 AI；玩家自己的托管状态仍由托管服务负责。
		if not controlled_player.auto_managed:
			_host.ai_coordinator.unregister_ai(controlled_player_id)
		return
	# 其余情形（操控者是AI、或座位当前无人认领）：该座位仍需基础AI提供输入，确保回合不会无人推进。
	if not _host.ai_coordinator.is_ai_controlled(controlled_player_id):
		_host.ai_coordinator.register_basic_ai(controlled_player_id)


## 登记被清除后归还第一视角：离线把本地观察者交还给操控者本人，联机只需广播新的授权表。
func _restore_offline_view_after_delegation() -> void:
	if _host.network_gateway == null or _host.network_gateway.mode != NetworkGateway.Mode.OFFLINE:
		return
	if _host.state == null or _host.state.game_over:
		return
	# 归还目标：接管前的本机真人；没有接管记录时回落到主真人与当前回合角色。
	if _host._offline_delegated_view_active and _host._offline_human_identity_id >= 0:
		var return_target_id: int = _host._offline_human_identity_id
		_host._offline_delegated_view_active = false
		_host._offline_delegated_viewer_id = -1
		_host._set_offline_manual_control_player(return_target_id)
	_host._prepare_offline_controlled_view()
	# 废弃接管期间创建的旧AI等待任务，并使用新令牌重新安排当前选择或出牌动作；
	# 该收尾序列与关闭“控制所有角色”时的归还路径同源，缺少任一步都会留下悬停的无懈窗口或无人推进的回合。
	_host._ai_drive_token += 1
	_host._scheduled_ai_drive_token = -1
	_host._scheduled_ai_choice_request_id = -1
	_host._redrive_pending_negation_ai_tasks()
	_host._republish_manual_player_choice(_host.local_human_player_id)
	_host._ensure_ai_progress_after_resolution()
