extends RefCounted

## 只决定下一个行动座位与恢复位置。回合事实、轮次、时机发布由控制器在取得结果后提交。

## 等待执行的额外完整回合，允许同一座位多次入队。空队列表示正常轮转，按技能结算先后消费。
var queued: Array[int] = []

## 额外回合链最外层的返回座位；-1 表示无正常下家。保留数组以读取既有过关存档。
var resume_seats: Array[int] = []

## 回合前机缘已执行时保存原角色和开轮事实，空字典表示从常规回合入口恢复。
var prelude: Dictionary = {}

## 当前属于额外回合链时为真，初始为普通回合；额外回合不能递增轮数或重入机缘。
var is_extra: bool = false


## 新局必须同时清空排队和返回点，避免跨局复用。
func reset() -> void:
	queued.clear()
	resume_seats.clear()
	prelude.clear()
	is_extra = false


## 登记只代表获得一个名额。允许暂离的技能可显式放宽登记条件，执行前仍然复核。
func enqueue(state: GameState, player_id: int, allow_out_of_game: bool = false) -> bool:
	if state == null or state.game_over:
		return false
	# 权威对象只在本次检查期间使用，排队不保留玩家引用。
	var player: PlayerState = state.get_player(player_id)
	if player == null or not player.alive or (player.out_of_game and not allow_out_of_game):
		return false
	queued.append(player_id)
	return true


## 从回合前机缘插入额外回合，返回首名执行者。-1 表示无需中断原前奏。
func interrupt_prelude(state: GameState, pending_player_id: int, starts_new_round: bool) -> int:
	# 与普通交接共用同一消费入口，仅在成功进入链时保存恢复位置。
	var extra_id: int = _take_extra(state, pending_player_id)
	if extra_id >= 0:
		prelude = {"player_id":pending_player_id, "starts_new_round":starts_new_round}
	return extra_id


## 返回空字典表示无人可行动。只有携带 starts_new_round 的结果才从机缘之后恢复。
func advance(state: GameState, finished_player_id: int) -> Dictionary:
	# 普通下家只在链入口确定一次；额外回合内追加的回合不得改变返回座位。
	var normal: PlayerState = null if is_extra else state.get_next_alive_player(finished_player_id)
	# 先排空仍合法的额外回合，期间不消费最外层恢复点。
	var extra_id: int = _take_extra(state, normal.player_id if normal != null else -1)
	if extra_id >= 0:
		return {"player_id":extra_id}
	if not is_extra:
		return {"player_id":normal.player_id} if normal != null else {}
	# 无返回座位的旧存档按结束座位继续，避免以 -1 作为合法角色。
	var resume_id: int = resume_seats.pop_back() if not resume_seats.is_empty() else -1
	is_extra = not resume_seats.is_empty()
	if not is_extra and not prelude.is_empty():
		# 先移交再调用外部逻辑，避免重入重复消费同一前奏。
		var pending: Dictionary = prelude
		prelude = {}
		if _can_act(state, int(pending.get("player_id", -1))):
			return pending
	if _can_act(state, resume_id):
		return {"player_id":resume_id}
	normal = state.get_next_alive_player(resume_id if resume_id >= 0 else finished_player_id)
	return {"player_id":normal.player_id} if normal != null else {}


## 失效座位仅跳过该次机会，不吞掉后续额外回合。-1 表示队列已耗尽。
func _take_extra(state: GameState, resume_id: int) -> int:
	while not queued.is_empty():
		# 每项只出队一次，尚未存活或已离场的角色不能执行。
		var candidate: int = queued.pop_front()
		if not _can_act(state, candidate):
			continue
		if not is_extra:
			resume_seats.append(resume_id)
		is_extra = true
		return candidate
	return -1


## 入场资格以执行时的权威状态为准。
func _can_act(state: GameState, player_id: int) -> bool:
	# 缺失角色与离场角色都不能建立回合。
	var player: PlayerState = state.get_player(player_id)
	return player != null and player.alive and not player.out_of_game


## 只写入自己负责的键，沿用 turn_flow 的原层级及字段名。快照不共享可变队列。
func capture_into(flow: Dictionary) -> void:
	flow["current_turn_is_extra"] = is_extra
	flow["extra_turn_queue"] = queued.duplicate()
	flow["extra_turn_resume_player_ids"] = resume_seats.duplicate()
	flow["pending_turn_start_context"] = prelude.duplicate(true)


## JSON 数字可能为浮点型；旧存档缺少前奏字段时按原有的普通返回座位恢复。
func restore(flow: Dictionary) -> void:
	reset()
	is_extra = bool(flow.get("current_turn_is_extra", false))
	for value: Variant in flow.get("extra_turn_queue", []) as Array:
		queued.append(int(value))
	for value: Variant in flow.get("extra_turn_resume_player_ids", []) as Array:
		resume_seats.append(int(value))
	if is_extra:
		prelude = (flow.get("pending_turn_start_context", {}) as Dictionary).duplicate(true)
		if not prelude.is_empty():
			prelude["player_id"] = int(prelude.get("player_id", -1))
