extends RefCounted

## 一次请求一个枚举器。只生成标准动作，获取无材料响应技能时才查询外部；不读场景、不发布请求、不提交结果。

## 组合协议同时供提交与运行时校验使用，材料无序，目标有序。
const COMBINATIONS = preload("res://scripts/data/choice_combinations.gd")

## 只读请求快照，构造期间不跨帧，不保留对局对象。
var _request: Dictionary

## 当前技能声明的限制与 AI 提示，缺省时使用普通候选。
var _context: Dictionary

## 候选按声明顺序枚举，同分选择保持稳定。
var _candidates: Array

## 合法目标身份，JSON 数字还原为整数后比较。
var _targets: Array[int] = []

## 每次定长组合枚举预算，由控制器统一配置。
var _limit: int

## 请求的牌数闭区间，零下界允许不选牌。
var _cards: Vector2i

## 请求的目标数闭区间，零上界表示纯材料或选项请求。
var _counts: Vector2i

## 结果按取消、特殊响应、常规动作的顺序构建，只包含普通字典。
var _actions: Array[Dictionary] = []


## 同步读取请求，旧请求缺少独立牌数时使用通用数量字段。
func _init(request: Dictionary, limit: int) -> void:
	_request = request
	_context = request.get("context", {})
	_candidates = request.get("candidates", [])
	_targets.assign(request.get("target_ids", []))
	_limit = limit
	_cards = Vector2i(int(request.get("min_card_select", request.get("min_select", 0))), int(request.get("max_card_select", request.get("max_select", 0))))
	_counts = Vector2i(int(request.get("min_target_select", 0)), int(request.get("max_target_select", 0)))


## 自由选项由内容侧给出评分短名单；只有响应类型会调用技能查询端口。
func build(skill_lookup: Callable, free_limit: int) -> Array[Dictionary]:
	_actions = []
	if _request.get("allow_cancel", false):
		_emit([], [], "", false)
	# 类型只决定协议结构，不按武将或技能 ID 分派。
	var kind: String = str(_request.get("choice_type", "card"))
	if _request.get("allow_free_control_id", false) and _context.has("ai_candidate_control_ids"):
		_free_controls(free_limit)
	elif kind == "arrange":
		_arrange()
	elif kind == "card_position":
		for candidate: Dictionary in _candidates:
			if int(candidate.uid) >= 0:
				_controls([int(candidate.uid)], [])
	elif kind == "target_control":
		for targets: Array in _target_groups([]):
			_controls([], targets)
	elif kind in ["control", "bool"]:
		_controls([], [])
	else:
		if kind == "respond":
			_cardless_responses(skill_lookup)
		_selections()
	return _actions


## 单一动作封装。取消不受确认约束，响应技能与材料技能各自使用原协议字段。
func _emit(cards: Array, targets: Array, control: String = "", confirmed: bool = true, extra: Dictionary = {}) -> void:
	# 每个动作独占所选数组，避免后续策略改写相邻候选。
	var action: PlayerAction = PlayerAction.new("choose_cards", int(_request.get("chooser_id", -1)))
	action.payload = {"request_id":int(_request.get("request_id", -1)), "selected_card_uids":cards.duplicate(), "selected_target_ids":targets.duplicate(), "selected_control_id":control, "confirmed":confirmed}
	action.payload.merge(extra)
	_actions.append(action.to_dict())


## 取消单独用 confirmed=false 表示，不能再把对应按钮当成有效位次。
func _controls(cards: Array, targets: Array) -> void:
	for option: Dictionary in _request.get("control_options", []):
		# 控件稳定标识，不使用本地化文字。
		var key: String = str(option.get("id", ""))
		if not key.is_empty() and key != str(_context.get("control_cancel_option_id", "")):
			_emit(cards, targets, key)


## 保留内容侧评分顺序并按不同选项计数，避免穷举所有牌名、花色和点数。
func _free_controls(limit: int) -> void:
	# 已输出的标识集合，不影响最前面的取消动作。
	var emitted: Dictionary = {}
	for value: Variant in _context.get("ai_candidate_control_ids", []):
		# 原始控制项交给提交端再次解析与校验。
		var key: String = str(value)
		if emitted.size() >= limit:
			break
		if not key.is_empty() and not emitted.has(key):
			emitted[key] = true
			_emit([], [], key)


## 排序窗口只产出一个完整建议，缺少等长建议时保持原候选顺序。
func _arrange() -> void:
	# 顺序是规则的一部分，不能使用无序材料键。
	var ordered: Array[int] = []
	ordered.assign(_context.get("ai_ordered_card_uids", []))
	if ordered.size() != _candidates.size():
		ordered.clear()
		for candidate: Dictionary in _candidates:
			ordered.append(int(candidate.uid))
	# 牌堆顶数量必须在整组范围内，其余按顺序放回底部。
	var top: int = clampi(int(_context.get("ai_top_count", ordered.size())), 0, ordered.size())
	_emit(ordered, [], "top_count_%d" % top)


## 无材料响应先于实体材料候选，消费时重新验证技能和费用。
func _cardless_responses(lookup: Callable) -> void:
	# 响应牌型由创建者声明，空列表不自行推测牌型。
	var patterns: Array[String] = []
	patterns.assign(_context.get("response_patterns", []))
	for skill_id: String in _context.get("active_skill_ids", []):
		# 只在同步查询期间访问当前持有的技能实例。
		var skill: SkillDefinition = lookup.call(int(_request.chooser_id), skill_id)
		if skill != null and not skill.get_cardless_response_definition_id(patterns).is_empty():
			_emit([], [], "", true, {"cardless_response_skill_id":skill_id})


## 目标分组保留技能声明顺序。只有未声明有序组合时才从候选生成无重复组合。
func _target_groups(cards: Array) -> Array:
	# 映射未命中时空数组表示拒绝，null 才表示没有组合约束。
	var groups: Variant = COMBINATIONS.target_options(_context, cards)
	# 目标列表始终以当前请求的候选和数量为准。
	var result: Array = []
	if groups != null:
		for group: Array in groups:
			if group.size() < _counts.x or group.size() > _counts.y:
				continue
			# 目标不能重用同一身份，也不能引用已从请求移除的座位。
			var ids: Array[int] = []
			for value: Variant in group:
				if not _targets.has(int(value)) or ids.has(int(value)):
					break
				ids.append(int(value))
			if ids.size() == group.size() and not result.has(ids):
				result.append(ids)
		return result
	if _counts.y == 1:
		# 单材料的目标过滤独立于多目标有序组合。
		var mapping: Dictionary = _context.get("target_ids_by_card_id", {})
		# JSON 与本地字典的键类型不同。
		var allowed: Array = mapping.get(str(cards[0]), mapping.get(cards[0], _targets)) if cards.size() == 1 else _targets
		for target_id: int in _targets:
			if allowed.has(target_id):
				result.append([target_id])
		return result
	for count: int in range(maxi(_counts.x, 1), mini(_counts.y, _targets.size()) + 1):
		result.append_array(COMBINATIONS.enumerate_ids(_targets, count, _limit))
	return result


## 可选单牌并单目标时允许只选目标；零材料确认必须由内容显式声明。
func _selections() -> void:
	if _cards.y == 0 and _counts.y == 0:
		if _context.get("ai_allow_confirm", false):
			_emit([], [])
		return
	if _cards.x == 0 and _counts.y > 0 and COMBINATIONS.allows_cards(_context, []):
		for targets: Array in _target_groups([]):
			_emit([], targets)
	if _cards.y == 1:
		for candidate: Dictionary in _candidates:
			# 单牌也必须服从材料白名单，视为技仍使用其独立字段。
			var selection: Array[int] = [int(candidate.uid)]
			if not COMBINATIONS.allows_cards(_context, selection):
				continue
			# 只有声明必需响应技能的候选才写入该字段。
			var skill_id: String = str(candidate.get("required_response_skill_id", ""))
			if _counts.y > 0:
				for targets: Array in _target_groups(selection):
					_emit(selection, targets)
			else:
				_emit(selection, [], "", true, {} if skill_id.is_empty() else {"response_skill_id":skill_id})
	elif _cards.y > 1:
		_multiple_cards()


## 普通必选请求取最小数量，可选多牌按总预算枚举。显式白名单能直接找到较大数量的合法解。
func _multiple_cards() -> void:
	# 不超出材料数量；只选全量的倾向仅用于原可选请求。
	var last: int = mini(_cards.y, _candidates.size())
	# 明确要求完整组合的技能不会先被单牌填满预算。
	var first: int = last if _cards.x == 0 and _context.get("ai_full_selection_only", false) else maxi(_cards.x, 1)
	if _cards.x > 0 and _counts.y == 0 and not _context.has("valid_card_combinations"):
		last = mini(last, first)
	# 限制普通组合数量，保留同一材料的所有有序目标方案。
	var remaining: int = _limit
	for count: int in range(first, last + 1):
		for cards: Array in COMBINATIONS.cards(_candidates, count, remaining, _context):
			if _counts.y > 0:
				for targets: Array in _target_groups(cards):
					_emit(cards, targets)
			else:
				_emit(cards, [])
			remaining -= 1
			if remaining <= 0:
				return
