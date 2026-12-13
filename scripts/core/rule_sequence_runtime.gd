extends RefCounted

## 规则步骤的执行器。同步进入与跨帧恢复使用同一套等待判定，不另设帧循环或任务队列。
## 控制器持有对局的活动索引，供选择、救援及牌效果用稳定 ID 投递结果。

## 权威对局端口；由控制器构造并持有本对象，不持有场景树外的独立对局状态。
var _host: Object

## 当前同步调用路径；空栈允许管线取得控制权，栈尾为新建子内容的直接父步骤。
var executing: Array[int] = []

## 下一序列身份，自 1 单调增长，换局也不复用，以拒绝迟到结果。
var next_id: int = 1


## 仅构造依赖，不在初始化期间读取尚未建立的对局。
func _init(host: Object) -> void:
	_host = host


## 先登记直接父级再开始执行。返回身份只表示成功创建，是否结束须查询活动索引。
func start(steps: Array[Callable], context: Dictionary) -> int:
	if _host.state == null or _host.state.game_over or steps.is_empty():
		return -1
	# 活动对象包含 Callable，续接栈与诊断只保留其 ID 和游标。
	var sequence: RuleStepSequence = RuleStepSequence.new(steps, context)
	sequence.sequence_id = next_id
	next_id += 1
	sequence.enclosing_judgment_request_ids.assign(_host._pending_judgment_request.keys())
	sequence.enclosing_play_phase_id = int(_host._active_independent_play_phase.get("phase_id", -1))
	sequence.enclosing_discard_phase_id = int(_host._active_extra_discard_phase.get("phase_id", -1))
	sequence.enclosing_extra_draw_phase_id = int(_host._active_extra_draw_phase.get("phase_id", -1))
	_host._rule_sequences[sequence.sequence_id] = sequence
	# 只登记直接父级，祖先通过各自的直接依赖自然等待。
	var parent: RuleStepSequence = current()
	if parent != null:
		sequence.parent_sequence_id = parent.sequence_id
		parent.pending_rule_sequence_ids.append(sequence.sequence_id)
	if not _host._active_rule_timing_events.is_empty():
		_host._active_rule_timing_events.back().pending_rule_sequence_ids.append(sequence.sequence_id)
	advance(sequence.sequence_id)
	return sequence.sequence_id


## 同步调用栈与异步等待栈不同；原生用牌仅挂到正在执行的步骤上。
func current() -> RuleStepSequence:
	return null if executing.is_empty() else _host._rule_sequences.get(executing.back()) as RuleStepSequence


## 进入一个序列，只有回调完全退出后才允许重新消费续接。重开可使整个执行栈失效。
func advance(sequence_id: int) -> void:
	# 旧局的迟到续接可能已经失去所属序列。
	var sequence: RuleStepSequence = _host._rule_sequences.get(sequence_id) as RuleStepSequence
	if sequence == null:
		return
	executing.append(sequence_id)
	_run(sequence)
	executing.erase(sequence_id)


## 每一步先压入父恢复点，子任务自然排在上方；同步完成的步骤立即撤销自己的恢复点。
func _run(sequence: RuleStepSequence) -> void:
	# 同一片执行步数上限，至少执行一步以保证活性。达到预算只让出控制权。
	var budget: int = maxi(_host.max_settlement_steps_per_pass, 1)
	for _index: int in range(budget):
		if _host.state == null or _host.state.game_over:
			return
		if not _host._is_rule_sequence_owner_valid(sequence):
			sequence.finish()
		if sequence.finished:
			_host._rule_sequences.erase(sequence.sequence_id)
			return
		# 只允许删除本步预留的记录，不能误弹同步插入的子任务。
		var slot: int = _reserve(sequence)
		if slot < 0:
			return
		sequence.skill_settlement_watermark = _host._next_skill_settlement_id
		if not sequence.execute_next():
			_host._record_settlement_fault("rule_sequence_invalid_step", {"sequence_id":sequence.sequence_id, "step":sequence.step})
		if not _host._rule_sequences.has(sequence.sequence_id):
			return
		if _host.state == null or _host.state.game_over:
			_host._rule_continuations.remove(slot)
			_host._rule_sequences.erase(sequence.sequence_id)
			return
		# 最后一步也可能打开子窗口。先核对归属，不能仅凭游标到尾就发布父完成。
		if not wait_reason(sequence).is_empty():
			return
		if sequence.finished:
			_host._rule_continuations.remove(slot)
			_host._rule_sequences.erase(sequence.sequence_id)
			return
		if _host._has_nested_settlement_barrier() or (_host.game_flow_pacer != null and _host.game_flow_pacer.has_pending_skill_interval()):
			return
		if not _host._rule_continuations.is_top(slot) or _host._find_sequence_child_settlement(sequence) >= 0:
			return
		_host._rule_continuations.remove(slot)
	_reserve(sequence)


## 预算耗尽和普通步骤使用同一登记路径。熔断拒绝时释放活动身份，避免父级永久等待。
func _reserve(sequence: RuleStepSequence) -> int:
	# 正值为唯一恢复点；负值由控制器记录具体熔断原因。
	var slot: int = _host._defer_rule_continuation("rule_sequence", {"sequence_id":sequence.sequence_id, "step":sequence.step})
	if slot < 0:
		_host._rule_sequences.erase(sequence.sequence_id)
	return slot


## 只判断属于该序列的等待。外部暂停、装备及节奏门控仍由结算管线统一处理。
func wait_reason(sequence: RuleStepSequence) -> String:
	if _host._native_events_pending(sequence.pending_native_event_ids):
		return "native_event"
	if _host._rule_sequences_pending(sequence.pending_rule_sequence_ids):
		return "rule_sequence"
	if _host._sequence_waits_for_child_judgment(sequence):
		return "judgment"
	if _host._sequence_waits_for_child_phase(sequence):
		return "phase"
	if _host._rule_event_waits_for_native_children(sequence.waiting_event):
		return "timing_content"
	if sequence.waiting_event != null and _host.trigger_manager != null and _host.trigger_manager.is_dispatch_deferred(sequence.waiting_event):
		return "timing_dispatch"
	return ""


## 优先推进最内层已就绪内容，每次只消费一条，控制器随后复核选择、触发与节奏门控。
func try_resume() -> bool:
	if not executing.is_empty() or _host._has_nested_settlement_barrier():
		return false
	# 负值说明栈顶属于其他类型；失效的正值续接则必须弹出，避免封死父任务。
	var sequence_id: int = _host._rule_continuations.top_sequence_id()
	if sequence_id < 0:
		return false
	# 已结束序列不会再次执行，由统一续接入口移除无效游标。
	var sequence: RuleStepSequence = _host._rule_sequences.get(sequence_id) as RuleStepSequence
	if sequence != null:
		if not wait_reason(sequence).is_empty():
			return false
		# 子技能的“然后”先于父级恢复，保留各技能原有登记顺序。
		var child_index: int = _host._find_sequence_child_settlement(sequence)
		if child_index >= 0:
			return _host._resume_deferred_skill_settlements(child_index)
	_host._resume_next_rule_continuation()
	return true
