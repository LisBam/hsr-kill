extends "res://tests/damage_sequence_test.gd"

## 卡牌生命周期异步回归；复用伤害测试的权威请求与隔离对局夹具。


## 各窗口独立等待，最终取消和卸载状态必须在后续效果前生效。
func _run() -> void:
	# 当前被测前置时机；每轮创建独立对局，避免其他取消窗口掩盖失败。
	for timing_name: String in ["useCardBefore", "useCardBegin", "useCard0", "useCard1", "yingbian", "useCard2", "useCard", "useCardToPlayer", "useCardToTarget", "useCardToPlayered", "useCardToTargeted", "useCardToBefore", "useCardToBegin", "shaBefore", "shaBegin"]:
		await _test_cancel_after_choice(timing_name)
	await _test_lifecycle_window_order()
	await _test_response_after_window()
	await _test_virtual_material_windows()
	await _test_virtual_material_cancellation()
	await _test_material_generation_change()
	await _test_real_material_cancellation()
	await _test_ordering_discard_wait()
	_test_unsubscribed_snapshot()
	_test_trigger_order_choice()
	_test_ineligible_trigger_does_not_prompt()
	_test_skill_child_wait()
	if _controller != null:
		_controller.free()
	if not _failed:
		print("CARD_TIMING_SEQUENCE_PASS windows=15 lifecycle response subscription skill")
	get_tree().quit(1 if _failed else 0)


## 多材料虚拟牌逐张完成失牌窗口，第二材料和用牌主体不能越过前张材料的选择。
func _test_virtual_material_windows() -> void:
	for timing_name: String in ["loseBefore", "loseBegin", "loseEnd", "loseAfter"]:
		_reset_controller()
		# 两份真实费用；使用无伤害的酒牌隔离响应选择，检测主体是否提前给予增益。
		var materials: Array[CardInstance] = [_add_material(), _add_material()]
		_controller.trigger_manager.subscribe(timing_name, self, _pause_window)
		_check(_controller.execute_virtual_card_use(0, "jiu", [materials[0].uid, materials[1].uid], [], "", {"ignore_phase_limit":true}), "virtual use rejected")
		_check(_controller.has_pending_card_choice(), timing_name + " missing material pause")
		_check(materials[1].zone == "hand", timing_name + " moved second material early")
		_check(int(_controller.state.get_player(0).card_use_history.get("jiu", 0)) == 0, timing_name + " declared before material completion")
		_submit_choice()
		_check(_controller.has_pending_card_choice(), timing_name + " missing second material pause")
		_check(int(_controller.state.get_player(0).card_use_history.get("jiu", 0)) == 0, timing_name + " declared before second material completion")
		_submit_choice()
		await _settle_card()
		_check(_controller.state.discard_pile.has(materials[0]) and _controller.state.discard_pile.has(materials[1]), timing_name + " lost material cleanup")
		_check(int(_controller.state.get_player(0).card_use_history.get("jiu", 0)) == 1, timing_name + " declaration count")
		_check_clean("virtual " + timing_name)


## 第二份费用在异步前置窗口被取消时，不声明牌效；已提交的第一份费用仍由父牌回收。
func _test_virtual_material_cancellation() -> void:
	_reset_controller()
	# 独立材料实体；取消第二张时第一张已提交，不回滚已经成立的失牌事实。
	var materials: Array[CardInstance] = [_add_material(), _add_material()]
	_controller.trigger_manager.subscribe("loseBefore", self, _pause_window)
	_controller.execute_virtual_card_use(0, "jiu", [materials[0].uid, materials[1].uid], [], "", {"ignore_phase_limit":true})
	_submit_choice()
	_check(_paused_event != null and materials[0].zone == "processing", "second material did not wait")
	if _paused_event != null:
		_paused_event.cancel("test_material_cancel")
	_submit_choice()
	await _settle_card()
	_check(materials[1].zone == "hand" and materials[0].zone == "discard_pile", "cancelled fee moved or committed fee stranded")
	_check(int(_controller.state.get_player(0).card_use_history.get("jiu", 0)) == 0, "cancelled virtual card declared")
	_check_clean("cancelled virtual materials")


## 失牌前置等待期间换将时，旧请求不能再消费原座位当前手牌。
func _test_material_generation_change() -> void:
	_reset_controller()
	# 两张仍在原区域的材料；代次变化后两张都必须保留。
	var materials: Array[CardInstance] = [_add_material(), _add_material()]
	_controller.trigger_manager.subscribe("loseBegin", self, _pause_window)
	_controller.execute_virtual_card_use(0, "jiu", [materials[0].uid, materials[1].uid], [], "", {"ignore_phase_limit":true})
	_controller.state.get_player(0).character_generation += 1
	_submit_choice()
	await _settle_card()
	_check(materials[0].zone == "hand" and materials[1].zone == "hand", "old material request consumed changed generation")
	_check(int(_controller.state.get_player(0).card_use_history.get("jiu", 0)) == 0, "changed generation declared virtual card")
	_check_clean("material generation")


## 真实牌与虚拟材料使用同一取消协议；失牌前取消保留原实体和未声明状态。
func _test_real_material_cancellation() -> void:
	_reset_controller()
	# 尚在手牌区的真实杀；取消失牌时不产生伤害或使用次数。
	var card: CardInstance = CardInstance.new("sha", "spade", 7)
	card.owner_id = 0
	card.zone = "hand"
	_controller.state.get_player(0).hand.append(card)
	_controller.trigger_manager.subscribe("loseBegin", self, _pause_window)
	_controller._execute_card_use(0, card, [1])
	if _paused_event != null:
		_paused_event.cancel("test_real_material_cancel")
	_submit_choice()
	_controller.event_scheduler.drain()
	_check(_controller.state.get_player(0).hand.has(card) and _controller.state.get_player(1).hp == 20, "cancelled real material consumed or caused damage")
	_check(_controller._card_use_contexts.is_empty() and int(_controller.state.get_player(0).card_use_history.get("sha", 0)) == 0, "cancelled real card leaked context or counted use")
	_check_clean("real material cancellation")


## 使用牌的after回收同样逐张等待；不能在第一张弃牌After内提前回收第二张或结束父牌。
func _test_ordering_discard_wait() -> void:
	_reset_controller()
	# 已声明后需要回收的两张费用；逻辑代理必须直到实体回收结束才返回void。
	var materials: Array[CardInstance] = [_add_material(), _add_material()]
	_controller.trigger_manager.subscribe("cardsDiscardAfter", self, _pause_window)
	_controller.execute_virtual_card_use(0, "jiu", [materials[0].uid, materials[1].uid], [], "", {"ignore_phase_limit":true})
	_check(_controller.has_pending_card_choice() and materials[0].zone == "discard_pile" and materials[1].zone == "processing", "ordering discard skipped first after")
	_check(not _controller._card_use_contexts.is_empty(), "parent card finished before discard after")
	_submit_choice()
	_check(_controller.has_pending_card_choice() and not _controller._card_use_contexts.is_empty(), "parent card finished before second discard after")
	_submit_choice()
	await _settle_card()
	_check(_controller._card_use_contexts.is_empty() and _controller.state.processing_area.is_empty(), "ordering discard stranded parent")
	_check_clean("ordering discard")


## 创建合法的普通手牌费用，测试只依赖其稳定身份与当前区域。
func _add_material() -> CardInstance:
	# 材料实体；同花色保证虚拟牌聚合不影响本组时序断言。
	var card: CardInstance = CardInstance.new("shan", "spade", 7)
	card.owner_id = 0
	card.zone = "hand"
	_controller.state.get_player(0).hand.append(card)
	return card


## 等待每个前置窗口后取消，当前目标不得受到伤害，处理区必须正常清理。
func _test_cancel_after_choice(timing_name: String) -> void:
	_reset_controller()
	_controller.trigger_manager.subscribe(timing_name, self, _pause_window)
	# 实体杀；使用正式处理区移动与牌效流程验证取消不会吞材料收尾。
	var card: CardInstance = CardInstance.new("sha", "spade", 7)
	card.owner_id = 0
	card.zone = "hand"
	_controller.state.get_player(0).hand.append(card)
	_controller._execute_card_use(0, card, [1])
	_check(_controller.has_pending_card_choice() and _paused_event != null and _paused_event.name == timing_name, timing_name + " missing window")
	_check(_controller.state.get_player(1).hp == 20, timing_name + " applied while waiting")
	if _paused_event != null:
		_paused_event.cancel("test_after_choice")
	_submit_choice()
	await _settle_card()
	_check(_controller.state.get_player(1).hp == 20, timing_name + " lost asynchronous cancellation")
	_check(_controller.state.processing_area.is_empty() and _controller.state.discard_pile.has(card), timing_name + " lost ordering discard")
	_check_clean(timing_name)


## 同一牌的前后时机必须严格逐个完成；不会在End技能等待时提前发布After。
func _test_lifecycle_window_order() -> void:
	_reset_controller()
	# 按规则声明的生命周期顺序；每组使用一个暂停，恢复前只能出现这一组中的当前项。
	var timing_names: Array[String] = ["useCardBefore", "useCardBegin", "useCardToBefore", "useCardToBegin", "shaBefore", "shaBegin", "shaEnd", "shaAfter", "useCardToEnd", "useCardToAfter", "useCardEnd", "useCardAfter"]
	# 已观察时机；监听总线入口可发现后续时机在选择尚未结束时抢跑。
	var observed: Array[String] = []
	# 当前生命周期名；分别监听发布顺序并在触发处理器内制造选择暂停。
	for timing_name: String in timing_names:
		_controller.event_bus.subscribe(timing_name, self, func(event: RuleEvent) -> void: observed.append(event.name))
		_controller.trigger_manager.subscribe(timing_name, self, _pause_window)
	# 用于驱动完整响应和伤害的实体杀；目标无闪，普通响应放弃后命中一次。
	var card: CardInstance = CardInstance.new("sha", "spade", 7)
	card.owner_id = 0
	card.zone = "hand"
	_controller.state.get_player(0).hand.append(card)
	_controller._execute_card_use(0, card, [1])
	# 有限步进次数；覆盖生命周期12次暂停和普通响应，避免测试自身在失败时无限等待。
	for attempt: int in range(60):
		if _controller.has_pending_card_choice():
			# 当前选择种类；窗口选择必须对应刚刚开始的最后一个生命周期时机。
			var choice_kind: String = str((_controller._pending_card_choice.get("context", {}) as Dictionary).get("kind", ""))
			if choice_kind == "test_window":
				_check(observed.size() <= timing_names.size() and observed.back() == str((_controller._pending_card_choice.get("context", {}) as Dictionary).get("test_timing_name", "")), "lifecycle advanced while waiting: " + str(observed))
			_submit_choice()
		_controller._resume_settlement_pipeline()
		_controller.event_scheduler.drain()
		if _controller.state.processing_area.is_empty():
			break
		await get_tree().process_frame
	_check(observed == timing_names, "lifecycle order " + str(observed))
	_check(_controller.state.get_player(1).hp == 19, "lifecycle repeated or lost damage: hp=" + str(_controller.state.get_player(1).hp))
	_check_clean("lifecycle")


## 响应结束时先关闭旧询问；After里的新询问必须被保留，并先于父牌效果完成。
func _test_response_after_window() -> void:
	_reset_controller()
	_controller.trigger_manager.subscribe("chooseToRespondAfter", self, _pause_window)
	# 普通杀；目标放弃闪后，响应After内的新技能选择仍属于本次响应的子结算。
	var card: CardInstance = CardInstance.new("sha", "spade", 7)
	card.owner_id = 0
	card.zone = "hand"
	_controller.state.get_player(0).hand.append(card)
	_controller._execute_card_use(0, card, [1])
	_submit_choice()
	_check(_controller.has_pending_card_choice() and _controller.state.get_player(1).hp == 20, "response After swallowed nested choice or applied damage early")
	if _controller.has_pending_card_choice():
		_submit_choice()
	await _settle_card()
	_check(_controller.state.get_player(1).hp == 19, "response result did not resume exactly once")
	_check_clean("response After")


## 已开始时机只保留排序快照，执行前重新检查订阅身份。
## 等待期间卸载并重新安装同一所有者，旧排序快照也不能重新触发该技能。
func _test_unsubscribed_snapshot() -> void:
	_reset_controller()
	# 独立订阅所有者；本对象仍存活，排除仅检查Object有效性带来的假通过。
	var owner: RefCounted = RefCounted.new()
	# 旧与新回调调用计数；第一次事件均不得运行，下一事件只执行新订阅一次。
	var invocations: Array[int] = [0, 0]
	_controller.trigger_manager.subscribe("damageBegin4", self, _pause_window, 10)
	_controller.trigger_manager.subscribe("damageBegin4", owner, func(_event: RuleEvent) -> void: invocations[0] += 1)
	_controller.damage(0, 1, 1)
	_controller.trigger_manager.unsubscribe_owner(owner)
	_controller.trigger_manager.subscribe("damageBegin4", owner, func(_event: RuleEvent) -> void: invocations[1] += 1)
	_submit_choice()
	_check(invocations == [0, 0], "uninstalled or newly installed subscription entered old snapshot")
	_controller.trigger_manager.unsubscribe_owner(self)
	_controller.damage(0, 1, 1)
	_check(invocations == [0, 1], "new event failed to collect new subscription")
	_check_clean("subscription")


## 通过正式技能、规则序列和动作入口选择同一座的触发顺序，等待时获得的新技能只进入尚未结束的座位。
func _test_trigger_order_choice() -> void:
	_reset_controller()
	# 顺序断言覆盖询问前、选择后和补入其他座的三个边界。
	var order: Array[String] = []
	# 两个普通可见技能，允许选择后注册项先执行。
	var first: SkillDefinition = SkillDefinition.new({"id":"first", "name":"先登记"})
	# 选择的技能执行时重新安装，已完成集合必须阻止其重复参与。
	var second: SkillDefinition = SkillDefinition.new({"id":"second", "name":"后登记"})
	# 纯维护项不要求持有人排序，和可见项同级时先执行。
	var maintenance: SkillDefinition = SkillDefinition.new({"id":"maintenance", "name":"维护"})
	for skill: SkillDefinition in [first, second, maintenance]:
		skill.bind(_controller, 0)
	_controller.skill_instances_by_player[0] = {"first":first, "second":second, "maintenance":maintenance}
	first.subscribe_timing("phaseZhunbeiBegin", func(_event: RuleEvent) -> void: order.append("first"))
	second.subscribe_timing("phaseZhunbeiBegin", func(_event: RuleEvent) -> void:
		order.append("second")
		_controller.trigger_manager.unsubscribe_owner(second)
		second.subscribe_timing("phaseZhunbeiBegin", func(_next: RuleEvent) -> void: order.append("duplicate"))
	)
	maintenance.subscribe_timing("phaseZhunbeiBegin", func(_event: RuleEvent) -> void: order.append("maintenance"), "player", 0, false, false, Callable(), false, true)
	# 原时机在选择前挂起；任何可见技能都不得抢跑。
	var window: RuleEvent = _controller._emit_rule_timing("phaseZhunbeiBegin", 0, 0, -1)
	# 从真实请求构造提交，刻意反转原始登记顺序。
	var request: Dictionary = _controller._pending_card_choice.duplicate(true)
	_check(order == ["maintenance"] and not request.is_empty() and _controller.trigger_manager.is_dispatch_deferred(window), "trigger order did not pause: %s" % [order])
	if request.is_empty():
		_controller.trigger_manager.unsubscribe_owner(second)
		return
	_check(request.context.kind == "trigger_order" and request.chooser_id == 0 and request.control_options.size() == 2, "trigger order request not scoped to owner")
	# 1号座位未轮到，获得的新技能仍应进入同一个时机，不能越过0号的询问。
	var added: SkillDefinition = SkillDefinition.new({"id":"new", "name":"后获得"})
	added.bind(_controller, 1)
	_controller.skill_instances_by_player[1] = {"new":added}
	added.subscribe_timing("phaseZhunbeiBegin", func(_event: RuleEvent) -> void: order.append("new"), "global", 100)
	# 走真实选择校验与回复提交，不直接修改任何窗口数据。
	var action: PlayerAction = PlayerAction.new("choose_cards", 0)
	action.payload = {"request_id":request.request_id, "selected_control_id":"second", "confirmed":true}
	_check(_controller._submit_card_choice(action), "trigger order selection rejected")
	_controller._resume_settlement_pipeline()
	_check(order == ["maintenance", "second", "first", "new"] and window.is_terminal(), "trigger order selection interrupted %s" % [order])
	_check(not _controller._submit_card_choice(action), "duplicate trigger order accepted")
	_check_clean("trigger order")
	_controller.trigger_manager.unsubscribe_owner(second)


## 飞扬缺少判定牌或两张手牌时不应和弦奏争抢顺序，弦奏自己的选择照常保留。
func _test_ineligible_trigger_does_not_prompt() -> void:
	for no_judgment: bool in [true, false]:
		_reset_controller()
		# 第一组有手牌无判定牌，第二组有判定牌但仅一张手牌。
		var player: PlayerState = _controller.state.get_player(0)
		_add_material()
		if no_judgment:
			_add_material()
		else:
			# 判定区占位只检测实体所在区域与持有者关联。
			var delayed: CardInstance = CardInstance.new("lebu", "heart", 6)
			delayed.zone = "judgment"
			delayed.owner_id = 0
			player.judgment_area.append(delayed)
		_controller.skill_instances_by_player[0] = {}
		for skill_id: String in ["feiyang", "xianzou"]:
			# 同一套正式定义同时覆盖安装和动态条件检查。
			var skill: SkillDefinition = GameDatabase.create_skill(skill_id)
			skill.bind(_controller, 0)
			_controller.skill_instances_by_player[0][skill_id] = skill
			skill.install()
		_controller._emit_rule_timing("phaseJudgeBegin", 0, 0, -1)
		_check(_controller._pending_card_choice.get("context", {}).get("kind", "") == "xianzou_recast", "ineligible feiyang offered for ordering")
		_submit_choice()
		_check_clean("ineligible feiyang")


## 正式加护技能使用通用步骤接口；横置的子时机尚未完成时不能抢先授予护盾。
func _test_skill_child_wait() -> void:
	_reset_controller()
	# 加护实例；按正式安装路径登记，保持技能与武将代次保护。
	var skill: SkillDefinition = GameDatabase.create_skill("jiahu")
	skill.bind(_controller, 0)
	_controller.skill_instances_by_player[0] = {"jiahu":skill}
	skill.install()
	_controller.trigger_manager.subscribe("linkAfter", self, _pause_window)
	_controller._emit_rule_timing("phaseZhunbeiBegin", 0, 0, -1)
	_submit_choice([1])
	_check(_controller.has_pending_card_choice() and _controller.state.get_player(1).chained and _controller.state.get_player(1).shield == 0, "skill skipped link child wait")
	_submit_choice()
	_check(_controller.state.get_player(1).shield == 1, "skill failed to grant exactly one shield")
	_check_clean("skill steps")


## 只放弃合法响应并排空当前内容，不借助看门狗推进或直接移动实体牌。
func _settle_card() -> void:
	# 最大推进次数60；有限循环失败时保留原状态，不借助看门狗修补。
	for attempt: int in range(60):
		if _controller.has_pending_card_choice():
			_submit_choice()
		_controller._resume_settlement_pipeline()
		_controller.event_scheduler.drain()
		if _controller.state.processing_area.is_empty():
			return
		await get_tree().process_frame
	_check(false, "card settlement did not finish")
