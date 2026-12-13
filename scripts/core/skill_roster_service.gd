extends RefCounted

## 角色技能实例的安装、移除、限次和临时技能生命周期。身份键由对局统一维护。

## 对局提供唯一的状态、事件与选择入口，服务与所属控制器同寿命。
var _host: MatchController


## 每个对局只绑定自己的宿主，切换对局由控制器清理原有运行时。
func _init(host: MatchController) -> void:
	_host = host


## 把「实例键或技能ID」统一解析为容器中真实存在的实例键；空字符串表示未命中。
##
## 解析顺序：先按实例键精确匹配——既有调用方一律传技能ID，而单实例的键恰好等于技能ID，因此直接命中，
## 行为与「按技能ID取实例」完全一致；未命中且传入的是纯技能ID时，回退到该技能键序最小的实例。
## 显式实例键（含“#”序号）未命中时**不**回退：调用方明确要那一份实例，静默换一份会改错对象。
## 纯查询：不创建实例、不安装时机、不广播状态，因此可在 can_activate、AI 评分与时机回调中反复调用。
func _resolve_skill_instance_key(player_id: int, key_or_id: String) -> String:
	if key_or_id.is_empty():
		return ""
	# 当前技能实例表；未选将或技能尚未安装时为空字典。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	if player_skills.has(key_or_id):
		return key_or_id
	if key_or_id.contains("#"):
		return ""
	# 技能ID回退结果；遍历中保留键序最小的匹配项，从而稳定指向首实例。
	var fallback_key: String = ""
	for skill_key_variant: Variant in player_skills.keys():
		# 当前实例键；只有还原后等于目标技能ID的实例才参与回退。
		var skill_key: String = str(skill_key_variant)
		if SkillDefinition.base_skill_id_of(skill_key) != key_or_id:
			continue
		if fallback_key.is_empty() or skill_key < fallback_key:
			fallback_key = skill_key
	return fallback_key


## 为即将安装的技能实例分配实例键；首实例占用纯技能ID，后续实例占用最小的空闲序号。
##
## 键序规则为「技能ID本身最小，其后依次为 <技能ID>#2、<技能ID>#3……」，因此字符串比较即可得到
## 「首实例优先」的稳定顺序；界面按钮顺序、AI 候选顺序与存档遍历顺序都依赖该性质。
## 移除实例后空出的序号会被复用，避免长期对局中编号无限增长。
func _allocate_skill_instance_key(player_skills: Dictionary, skill_id: String) -> String:
	if not player_skills.has(skill_id):
		return skill_id
	# 候选序号；从2起递增，1被「首实例 == 技能ID」占用故不参与。
	var index: int = 2
	while player_skills.has("%s#%d" % [skill_id, index]):
		index += 1
	return "%s#%d" % [skill_id, index]


## 返回指定玩家当前持有的技能实例；空结果表示玩家未选择武将、未配置该技能或对局尚未完成技能安装。
## 参数接受实例键或技能ID：传技能ID时返回该技能的首实例，语义与「同名技能只有一份」时完全一致。
func get_skill_instance(player_id: int, skill_id: String) -> SkillDefinition:
	# 玩家技能实例表；键为实例键，值为仅属于该玩家的运行时对象。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	return player_skills.get(_resolve_skill_instance_key(player_id, skill_id)) as SkillDefinition


## 从技能选择、响应或续接上下文里解析出**精确的那一份技能实例**。
##
## 【为什么必须优先 instance_key】同名技能可以拥有多份实例，每份实例各自创建独立的选择请求与续接上下文。
## 若只按 `skill_id` 解析，`get_skill_instance` 会返回**首实例**，于是第二份实例的选择结果会被交回第一份实例处理——
## 表现是「玩家在第二份【进程】的窗口里选完，效果却按第一份的配置结算」，属于最难排查的一类错配。
## 上下文的 `instance_key` 由 `SkillDefinition._build_selection_context()` 在创建请求时写入，
## 与 `skill_id` 并存而不是替换（`skill_id` 仍是日志、AI 与规则层沿用的技能身份）。
##
## 【回落语义】缺失 `instance_key` 时回落 `skill_id`：旧回放、旧存档与非组合技能请求都只有技能ID，
## 它们的语义就是「该技能的首实例」，因此回落与改动前逐字节一致。
## 返回 null 表示技能已不在场（等待期间被移除或换将），调用方必须安全跳过。
func _resolve_skill_instance_from_context(context: Dictionary) -> SkillDefinition:
	# 技能持有者；跨角色选择仍由真实持有者实例处理。
	var skill_owner_id: int = int(context.get("skill_owner_id", -1))
	if skill_owner_id < 0:
		return null
	# 解析用的键；实例键优先，缺失时回落技能ID。
	var lookup_key: String = str(context.get("instance_key", ""))
	if lookup_key.is_empty():
		lookup_key = str(context.get("skill_id", ""))
	if lookup_key.is_empty():
		return null
	return get_skill_instance(skill_owner_id, lookup_key)


## 返回指定技能的全部已安装实例，按键序（首实例优先）排列；未安装时返回空数组。
## 界面、AI 与「按实例分别结算」的技能用本入口取得同名技能的每一份实例。
func get_skill_instances(player_id: int, skill_id: String) -> Array[SkillDefinition]:
	# 强类型返回结果；调用方按顺序逐个处理，不得依赖运行时对象在两次调用之间保持同一。
	var result: Array[SkillDefinition] = []
	# 目标技能ID；允许调用方传入实例键，统一还原后再匹配。
	var base_skill_id: String = SkillDefinition.base_skill_id_of(skill_id)
	if base_skill_id.is_empty():
		return result
	# 当前技能实例表；未选将或技能尚未安装时为空字典。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	for skill_key: String in _sorted_skill_instance_keys(player_skills, base_skill_id):
		# 当前实例对象；容器中可能存在空值，此处跳过以保证调用方无需判空。
		var skill: SkillDefinition = player_skills.get(skill_key) as SkillDefinition
		if skill != null:
			result.append(skill)
	return result


## 返回指定技能在容器中的全部实例键，按键序（首实例优先）排列；纯查询，供界面与存档使用。
func _sorted_skill_instance_keys(player_skills: Dictionary, base_skill_id: String) -> Array[String]:
	# 匹配到的实例键；先收集再排序，保证结果与字典插入顺序无关。
	var matched_keys: Array[String] = []
	for skill_key_variant: Variant in player_skills.keys():
		# 当前实例键；只有还原后等于目标技能ID的实例才属于本次查询。
		var skill_key: String = str(skill_key_variant)
		if SkillDefinition.base_skill_id_of(skill_key) == base_skill_id:
			matched_keys.append(skill_key)
	matched_keys.sort()
	return matched_keys


## 返回指定角色当前全部已安装技能实例键（含同名技能的每一份实例）；界面按此逐项渲染技能栏。
## 与 get_installed_skill_ids 的分工：本入口保留实例粒度，后者按技能ID去重。
func get_installed_skill_keys(player_id: int) -> Array[String]:
	# 已安装技能表；固有、模式、临时与局内获得技能均由同一容器维护。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	# 实例键结果；沿用安装字典顺序，调用方不得据此依赖运行时对象。
	var result: Array[String] = []
	for skill_key_variant: Variant in player_skills.keys():
		result.append(str(skill_key_variant))
	return result


## 返回指定角色某份技能实例的实例键；传入的实例不在该角色名下时返回空字符串。
## 供内容层在保存实例级配置前取得稳定标识，避免自行拼接“技能ID#序号”而猜错实际序号。
func get_skill_instance_key(player_id: int, skill: SkillDefinition) -> String:
	if skill == null:
		return ""
	# 容器内真实键；技能对象可能已被卸载，此时按对象反查不到任何键。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	for skill_key_variant: Variant in player_skills.keys():
		if player_skills.get(skill_key_variant) == skill:
			return str(skill_key_variant)
	return ""


## 读取某项技能实例的运行时配置深拷贝；未配置时返回空字典，调用方按默认行为处理。
## 键必须是实例键：同名技能的多份实例各有一份独立配置。
func get_runtime_skill_data(player_id: int, instance_key: String) -> Dictionary:
	# 目标角色；不存在时无配置可读。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null or instance_key.is_empty():
		return {}
	return (player.runtime_skill_data.get(instance_key, {}) as Dictionary).duplicate(true)


## 写入某项技能实例的运行时配置并广播状态；内容层在组合技能确定实例参数后调用。
## 传入空字典等价于清除该实例的配置；该数据进入公开快照与权威存档，因此只允许放可序列化值。
func set_runtime_skill_data(player_id: int, instance_key: String, data: Dictionary) -> void:
	# 目标角色；不存在时无处写入。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null or instance_key.is_empty():
		return
	if data.is_empty():
		player.runtime_skill_data.erase(instance_key)
	else:
		player.runtime_skill_data[instance_key] = data.duplicate(true)
	_host._emit_state()


## 永久授予一项数据库技能并立即安装；可配置每个全局回合次数与总发动次数，相同技能默认不会重复创建。
## 当前接口额外支持每轮次数，0表示对应维度不限制；新增参数置于末尾以兼容既有调用方。
## allow_duplicate 为 true 时允许同一角色持有同一技能的多个实例：新实例分配到独立的实例键与独立额度记录，
## 因此每份实例的每回合/每轮/总次数分别计算（这是「同名技能分别计算」的唯一入口）。
## allow_duplicate 为 false 时保持原有语义：只要该技能已有任一实例就直接拒绝并写日志。
func grant_acquired_skill(player_id: int, skill_id: String, per_turn_limit: int = 0, total_limit: int = 0, source: String = "runtime", allow_out_of_game: bool = false, per_round_limit: int = 0, allow_duplicate: bool = false) -> bool:
	return not _grant_acquired_skill_instance(player_id, skill_id, {}, per_turn_limit, total_limit, source, allow_out_of_game, per_round_limit, allow_duplicate).is_empty()


## 授予一项带**初始运行时配置**的局内技能；成功返回新实例的实例键，失败返回空字符串。
##
## 【为什么必须有这个端口】`grant_acquired_skill` 在授予过程中会立即调用 `skill.install()`，
## 而组合技能（【进程】/【缺陷】）的 `install()` 必须读到本实例的运行时配置才知道要订阅哪个时机。
## 若先授予、再补写配置，第一份实例会以「配置缺失」安装一次（不订阅任何时机）；之后即使补写配置，
## 订阅也不会重新建立，表现为「技能获得了、正文也对，但永远不触发」——而且没有任何报错。
## 因此本端口把「分配实例键 → 写入运行时配置 → 安装」收在同一处，保证 install() 一定能读到配置。
## 返回值是实例键（而不是布尔）：调用方需要它来写动态正文与后续查询，自行做差集既啰嗦又容易在
## 「同名技能已有多个实例」时定位错实例。
func grant_configured_skill(player_id: int, skill_id: String, runtime_data: Dictionary, per_turn_limit: int = 0, source: String = "runtime", allow_duplicate: bool = true) -> String:
	return _grant_acquired_skill_instance(player_id, skill_id, runtime_data, per_turn_limit, 0, source, false, 0, allow_duplicate)


## 授予并安装技能实例的内部实现；返回新实例键，未安装时返回空字符串。
## 全部对外授予入口共用本函数，保证「实例键分配、额度记录、初始配置写入、安装顺序」只有一份实现。
func _grant_acquired_skill_instance(player_id: int, skill_id: String, initial_runtime_data: Dictionary, per_turn_limit: int, total_limit: int, source: String, allow_out_of_game: bool, per_round_limit: int, allow_duplicate: bool) -> String:
	# 技能获得者；死亡、离场或无效角色不能取得新技能。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null or not player.alive or (player.out_of_game and not allow_out_of_game) or skill_id.is_empty():
		return ""
	# 当前技能实例表；固有、模式、临时与已获得技能共用同一运行时容器。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	# 该技能已有的任一实例键；按技能ID语义判定，因此“已有第二份实例”同样算已经拥有。
	var existing_instance_key: String = _resolve_skill_instance_key(player_id, skill_id)
	if not allow_duplicate and not existing_instance_key.is_empty():
		_host.add_log("%s已经拥有【%s】，本次获得未重复安装。" % [_host.format_player_state_log_name(player), _host.format_skill_log_name(skill_id)])
		return ""
	# 新技能运行时实例；领袖技不能通过普通局内效果绕过身份限制获得。
	var skill: SkillDefinition = GameDatabase.create_skill(skill_id)
	if skill == null or skill.leader_skill:
		return ""
	# 本次实例键；首实例占用纯技能ID，重复获得时占用最小空闲序号。
	var instance_key: String = _allocate_skill_instance_key(player_skills, skill_id)
	skill.set_instance_key(instance_key)
	skill.bind(_host, player_id)
	player_skills[instance_key] = skill
	_host.skill_instances_by_player[player_id] = player_skills
	# 已获得技能限制记录；0表示不限制，对应普通“获得技能”卡牌。
	# 键为实例键，因此同名技能的每一份实例各自持有一条额度记录；skill_id 字段保留还原后的技能ID供按技能汇总查询。
	player.acquired_skills[instance_key] = {
		"skill_id":skill_id,
		"source":source,
		"per_turn_limit":maxi(per_turn_limit, 0),
		"per_round_limit":maxi(per_round_limit, 0),
		"total_limit":maxi(total_limit, 0),
		"tracked_turn_number":_host.state.turn_number,
		"tracked_round_number":_host.state.round_number,
		"uses_this_turn":0,
		"uses_this_round":0,
		"total_uses":0,
	}
	# 初始运行时配置；必须在 install() 之前写入，否则技能安装时读不到自己的参数（组合技能会订阅不到时机）。
	if not initial_runtime_data.is_empty():
		player.runtime_skill_data[instance_key] = initial_runtime_data.duplicate(true)
	skill.install()
	_host.add_log("%s获得了技能【%s】。" % [_host.format_player_state_log_name(player), _host.format_skill_log_name(skill_id)])
	_host._emit_state()
	return instance_key


## 判断一项已安装技能是否仍有局内获得来源配置的发动额度；非获得技能不受本接口限制。
## 参数接受实例键或技能ID：传技能ID时命中该技能的首实例，因此单实例语义与改动前完全一致。
func can_use_acquired_skill(player_id: int, skill_id: String) -> bool:
	# 技能持有者；无效角色不能发动任何技能。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null or not player.alive:
		return false
	# 额度记录键；优先取容器中真实存在的实例键，实例已卸载但记录仍在时回落到调用方传入的键。
	var usage_key: String = _resolve_skill_instance_key(player_id, skill_id)
	if usage_key.is_empty():
		usage_key = skill_id
	if not player.acquired_skills.has(usage_key):
		return true
	# 当前限制记录；回合号不同视为本回合尚未使用，不必提前写回重置状态。
	var usage: Dictionary = player.acquired_skills.get(usage_key, {}) as Dictionary
	# 当前回合已用次数；跨回合时按0读取。
	var uses_this_turn: int = int(usage.get("uses_this_turn", 0)) if int(usage.get("tracked_turn_number", -1)) == _host.state.turn_number else 0
	# 当前轮已用次数；跨轮时按0读取，额外回合保持同一轮的累计限制。
	var uses_this_round: int = int(usage.get("uses_this_round", 0)) if int(usage.get("tracked_round_number", -1)) == _host.state.round_number else 0
	# 每回合限制；0表示无限制。
	var per_turn_limit: int = maxi(int(usage.get("per_turn_limit", 0)), 0)
	# 每轮限制；0表示无限制，独立于每回合与总次数统计。
	var per_round_limit: int = maxi(int(usage.get("per_round_limit", 0)), 0)
	# 总发动限制；0表示不会因累计次数失去技能。
	var total_limit: int = maxi(int(usage.get("total_limit", 0)), 0)
	return (per_turn_limit == 0 or uses_this_turn < per_turn_limit) and (per_round_limit == 0 or uses_this_round < per_round_limit) and (total_limit == 0 or int(usage.get("total_uses", 0)) < total_limit)


## 消耗一次已获得技能发动额度；普通固有技能返回true但不记录，达到总次数后立即失去该获得技能。
## 额度按实例键记账：同名技能的多份实例各自消耗自己的记录，互不影响。
func consume_acquired_skill_use(player_id: int, skill_id: String) -> bool:
	# 技能持有者；无效状态或额度耗尽时拒绝重复记录。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null or not can_use_acquired_skill(player_id, skill_id):
		return false
	# 额度记录键；与 can_use_acquired_skill 使用同一解析规则，保证「能否使用」与「消耗」落在同一条记录上。
	var usage_key: String = _resolve_skill_instance_key(player_id, skill_id)
	if usage_key.is_empty():
		usage_key = skill_id
	if not player.acquired_skills.has(usage_key):
		return true
	# 可写限制记录副本；跨回合先清零单回合计数再累加本次成功发动。
	var usage: Dictionary = (player.acquired_skills.get(usage_key, {}) as Dictionary).duplicate(true)
	if int(usage.get("tracked_turn_number", -1)) != _host.state.turn_number:
		usage["tracked_turn_number"] = _host.state.turn_number
		usage["uses_this_turn"] = 0
	# 新轮重置轮内已用次数；额外回合不改变round_number，因此会继续消耗同一轮额度。
	if int(usage.get("tracked_round_number", -1)) != _host.state.round_number:
		usage["tracked_round_number"] = _host.state.round_number
		usage["uses_this_round"] = 0
	usage["uses_this_turn"] = int(usage.get("uses_this_turn", 0)) + 1
	usage["uses_this_round"] = int(usage.get("uses_this_round", 0)) + 1
	usage["total_uses"] = int(usage.get("total_uses", 0)) + 1
	player.acquired_skills[usage_key] = usage
	# 总次数耗尽标记；先保存本次发动记录，再卸载技能，保证第五次【行军】完整生效后才失去。
	# 这里必须传实例键：传技能ID会连带移除同名技能的其他实例。
	var total_limit: int = maxi(int(usage.get("total_limit", 0)), 0)
	if total_limit > 0 and int(usage.get("total_uses", 0)) >= total_limit:
		remove_acquired_skill(player_id, usage_key)
	return true


## 移除一项确由局内获得来源安装的技能实例；固有、模式与临时技能不会被本接口误卸载。
## 参数接受实例键或技能ID：传技能ID时只移除该技能的首实例，其余同名实例保持安装。
func remove_acquired_skill(player_id: int, skill_id: String) -> bool:
	# 技能持有者；不存在获得记录时不改变运行时实例。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null:
		return false
	# 待移除记录的实例键；实例已卸载但记录仍在时回落到调用方传入的键。
	var instance_key: String = _resolve_skill_instance_key(player_id, skill_id)
	if instance_key.is_empty():
		instance_key = skill_id
	if not player.acquired_skills.has(instance_key):
		return false
	player.acquired_skills.erase(instance_key)
	# 该实例还原后的技能ID；日志与固有/模式来源判定都按技能ID进行。
	var base_skill_id: String = SkillDefinition.base_skill_id_of(instance_key)
	# 当前技能是否仍由交换后的武将牌、模式或临时来源提供；存在其他来源时只清除获得记录，不卸载共享实例。
	# 只有首实例（键 == 技能ID）才可能与固有/模式技能共用同一实例，序号实例必然是独立的一份，必须卸载。
	var native_skill_ids: Array = GameDatabase.get_character(player.character_id).get("skills", []) as Array
	var mode_skill_ids: Array[String] = _host.identity_rules.get_mode_skill_ids(player.identity, str(_host.state.match_mode))
	# 共享实例判定；首实例与固有或模式技能同名时视为同一份实例，仍由武将牌提供。
	var shared_with_character_source: bool = instance_key == base_skill_id and (native_skill_ids.has(base_skill_id) or mode_skill_ids.has(base_skill_id))
	if shared_with_character_source or player.temporary_skills.has(instance_key):
		_host._emit_state()
		return true
	# 当前技能实例；没有其他来源时卸载并移除。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	# 待卸载技能实例；卸载会释放全部时机订阅与修正器。
	var skill: SkillDefinition = player_skills.get(instance_key) as SkillDefinition
	if skill != null:
		skill.uninstall()
	player_skills.erase(instance_key)
	# 实例级运行时配置随实例一起清理，避免之后再次获得同名技能时读到上一份实例的残留参数。
	player.runtime_skill_data.erase(instance_key)
	_host.skill_instances_by_player[player_id] = player_skills
	_host.add_log("%s失去了技能【%s】。" % [_host.format_player_state_log_name(player), _host.format_skill_log_name(base_skill_id)])
	_host._emit_state()
	return true


## 动态授予一项数据库技能并立即安装；相同技能默认不会重复创建，失效信息记录在玩家公开运行时状态中。
## allow_duplicate 为 true 时允许同一角色持有同一临时技能的多个实例，每份实例占用独立实例键与独立失效轮次。
func grant_temporary_skill(player_id: int, skill_id: String, expires_at_round: int, allow_duplicate: bool = false) -> bool:
	# 技能获得者；死亡、离场或无效角色不能取得临时技能。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null or not player.alive or player.out_of_game or skill_id.is_empty():
		return false
	# 当前技能实例表；已经拥有同名固有或临时技能时只延长临时记录，不重复订阅事件。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	# 该技能已有的任一实例键；allow_duplicate 为假时复用首实例，为真时新建独立实例。
	var existing_instance_key: String = _resolve_skill_instance_key(player_id, skill_id)
	# 本次临时记录的实例键；未指定重复授予且已有实例时沿用既有实例键，否则分配新的空闲键。
	var instance_key: String = existing_instance_key if (not allow_duplicate and not existing_instance_key.is_empty()) else _allocate_skill_instance_key(player_skills, skill_id)
	if not player_skills.has(instance_key):
		# 新技能运行时实例；数据库工厂保证每名角色拥有独立状态。
		var skill: SkillDefinition = GameDatabase.create_skill(skill_id)
		if skill == null or skill.leader_skill:
			return false
		skill.set_instance_key(instance_key)
		skill.bind(_host, player_id)
		player_skills[instance_key] = skill
		_host.skill_instances_by_player[player_id] = player_skills
		skill.install()
	# 临时失效记录；skill_id 字段保留还原后的技能ID，便于按技能汇总查询。
	player.temporary_skills[instance_key] = {"skill_id":skill_id, "expires_at_round":maxi(expires_at_round, _host.state.round_number + 1)}
	return true


## 移除一项确由临时系统授予的技能实例；武将固有技能即使存在同名临时记录也始终保留。
## 参数接受实例键或技能ID：传技能ID时只移除该技能的首实例，其余同名实例保持安装。
func remove_temporary_skill(player_id: int, skill_id: String) -> bool:
	# 技能获得者；不存在临时记录时不改变任何技能实例。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null:
		return false
	# 待移除记录的实例键；记录已清理但实例仍在时回落到调用方传入的键。
	var instance_key: String = _resolve_skill_instance_key(player_id, skill_id)
	if instance_key.is_empty():
		instance_key = skill_id
	if not player.temporary_skills.has(instance_key):
		return false
	player.temporary_skills.erase(instance_key)
	# 该实例还原后的技能ID；固有来源判定与日志都按技能ID进行。
	var base_skill_id: String = SkillDefinition.base_skill_id_of(instance_key)
	# 武将固有技能ID；同名固有技能不能因临时期限结束而卸载。
	# 只有首实例（键 == 技能ID）才可能与固有技能共用同一实例，序号实例必然是独立的一份。
	var native_skill_ids: Array = GameDatabase.get_character(player.character_id).get("skills", []) as Array
	if instance_key == base_skill_id and native_skill_ids.has(base_skill_id):
		return true
	# 当前技能实例；卸载会同步清理时机订阅与纯查询修正器。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	var skill: SkillDefinition = player_skills.get(instance_key) as SkillDefinition
	if skill != null:
		skill.uninstall()
	player_skills.erase(instance_key)
	# 实例级运行时配置随实例一起清理，避免之后再次获得同名技能时读到上一份实例的残留参数。
	player.runtime_skill_data.erase(instance_key)
	_host.skill_instances_by_player[player_id] = player_skills
	return true


## 在新轮的roundStart触发前移除到期临时技能，确保“直到本轮结束”不延续到下一轮任何触发窗口。
func _expire_temporary_skills_for_round(round_number: int) -> void:
	for player: PlayerState in _host.state.players:
		# 待移除技能ID副本；遍历期间会修改temporary_skills，不能直接遍历原字典键视图。
		var expired_skill_ids: Array[String] = []
		for skill_id_variant: Variant in player.temporary_skills.keys():
			# 当前临时技能失效配置；旧格式或无效数据默认在当前轮移除，避免永久残留。
			var expiry_data: Dictionary = player.temporary_skills.get(skill_id_variant, {}) as Dictionary
			if int(expiry_data.get("expires_at_round", round_number)) <= round_number:
				expired_skill_ids.append(str(skill_id_variant))
		for skill_id: String in expired_skill_ids:
			remove_temporary_skill(player.player_id, skill_id)


## 为全部已选武将创建并安装独立技能实例；武将脚本中的直接引用顺序决定安装与技能栏顺序。
## saved_installed_skill_ids_by_player 只在读档时传入：键为玩家ID、值为该玩家存档时**实际安装**的技能ID列表。
## 传入某玩家条目时只安装列表内的技能，使「已被失去的技能」在读档后不会复活；缺该玩家条目（旧存档或新开局）时按
## 武将固有技能 + 模式技能完整安装，与改动前的行为逐字节一致。
func _install_all_character_skills(saved_installed_skill_ids_by_player: Dictionary = {}) -> void:
	_uninstall_all_character_skills()
	for player: PlayerState in _host.state.players:
		# 当前武将定义；skills 数组由 CharacterDefinition 从直接引用的技能脚本自动生成。
		var character: Dictionary = GameDatabase.get_character(player.character_id)
		# 当前玩家技能实例表；不同玩家即使持有同一技能也不会共享次数、标记或临时状态。
		var player_skills: Dictionary = {}
		# 待安装技能 ID；武将固有技能后追加模式/身份技能，避免覆盖同名键。
		var skill_ids_to_install: Array[String] = []
		for skill_id_variant: Variant in character.get("skills", []):
			skill_ids_to_install.append(str(skill_id_variant))
		for mode_skill_id: String in _host.identity_rules.get_mode_skill_ids(player.identity, str(_host.state.match_mode)):
			if not skill_ids_to_install.has(mode_skill_id):
				skill_ids_to_install.append(mode_skill_id)
		# 该玩家存档时实际安装的技能实例键；没有条目表示这是新开局或旧存档，此时不做任何裁剪。
		var has_saved_installed_skill_ids: bool = saved_installed_skill_ids_by_player.has(player.player_id)
		var saved_installed_skill_ids: Array = saved_installed_skill_ids_by_player.get(player.player_id, []) as Array
		for skill_id: String in skill_ids_to_install:
			# 读档裁剪：存档时未安装的技能（例如已被【留白】失去）不再安装；新开局的完整安装不受影响。
			if has_saved_installed_skill_ids and not saved_installed_skill_ids.has(skill_id):
				continue
			# 当前技能运行时实例；配置校验已保证正常开局时不会为空。
			var skill: SkillDefinition = GameDatabase.create_skill(skill_id)
			if skill == null:
				push_error("无法为玩家%d创建技能：%s" % [player.player_id, skill_id])
				continue
			# 领袖技归属校验；非领袖不会安装实例、订阅时机或进入主动技能列表，等价于本局不拥有该技能。
			if skill.leader_skill and player.identity != "leader":
				continue
			# 固有与模式技能永远安装为首实例，实例键即技能ID；显式写入可避免依赖“未设置即回落”的隐式约定。
			skill.set_instance_key(skill_id)
			skill.bind(_host, player.player_id)
			player_skills[skill_id] = skill
			skill.install()
		# 读档还原同名技能的额外实例：首实例已由上面的固有/模式循环安装，这里只补序号实例。
		# 旧存档的列表里全是纯技能ID（不含“#”），因此本循环对旧存档完全不执行，行为与改动前逐字节一致。
		if has_saved_installed_skill_ids:
			for saved_key_variant: Variant in saved_installed_skill_ids:
				# 当前存档实例键；首实例（不含“#”序号）已在上一步安装，重复项直接跳过。
				var saved_key: String = str(saved_key_variant)
				if saved_key.is_empty() or not saved_key.contains("#") or player_skills.has(saved_key):
					continue
				# 还原技能ID后按静态定义新建实例；技能定义缺失时明确报错，不再静默丢弃导致读档后技能数量悄悄变少。
				var restored_base_skill_id: String = SkillDefinition.base_skill_id_of(saved_key)
				var restored_skill: SkillDefinition = GameDatabase.create_skill(restored_base_skill_id)
				if restored_skill == null:
					push_error("无法为玩家%d还原技能实例：%s" % [player.player_id, saved_key])
					continue
				if restored_skill.leader_skill and player.identity != "leader":
					continue
				restored_skill.set_instance_key(saved_key)
				restored_skill.bind(_host, player.player_id)
				player_skills[saved_key] = restored_skill
				restored_skill.install()
		_host.skill_instances_by_player[player.player_id] = player_skills
		# 开局与读档的完整安装同样以本入口收尾，因此在这里统一落实「武将牌始终背面向上」类锁定规则。
		# 放在映射赋值之后：锁定查询只读取该映射，安装循环内查不到刚落装的新实例。
		_host.enforce_face_down_lock(player.player_id)


## 卸载上一局或动态移除的全部技能；事件总线订阅必须在清空实例引用前释放。
func _uninstall_all_character_skills() -> void:
	for player_skills_variant: Variant in _host.skill_instances_by_player.values():
		# 当前玩家技能实例表；遍历副本保证卸载回调可安全调整外部事件注册。
		var player_skills: Dictionary = player_skills_variant as Dictionary
		for skill_variant: Variant in player_skills.values():
			# 当前待卸载技能；无效实例直接跳过，避免场景释放期间重复访问。
			var skill: SkillDefinition = skill_variant as SkillDefinition
			if skill != null:
				skill.uninstall()
	_host.skill_instances_by_player.clear()


## 仅重新安装指定玩家当前武将的技能；车轮战换将使用该入口，避免卸载并重建对手未变化的技能实例。
func _reinstall_character_skills_for_player(player: PlayerState) -> void:
	if player == null:
		return
	# 旧武将技能实例；逐个卸载后清空该玩家映射，防止死亡武将的订阅继续响应规则时机。
	var previous_skills: Dictionary = _host.skill_instances_by_player.get(player.player_id, {}) as Dictionary
	for skill_variant: Variant in previous_skills.values():
		var previous_skill: SkillDefinition = skill_variant as SkillDefinition
		if previous_skill != null:
			previous_skill.uninstall()
	_host.skill_instances_by_player[player.player_id] = {}
	var player_skills: Dictionary = {}
	var character: Dictionary = GameDatabase.get_character(player.character_id)
	var skill_ids_to_install: Array[String] = []
	for skill_id_variant: Variant in character.get("skills", []) as Array:
		skill_ids_to_install.append(str(skill_id_variant))
	for mode_skill_id: String in _host.identity_rules.get_mode_skill_ids(player.identity, str(_host.state.match_mode)):
		if not skill_ids_to_install.has(mode_skill_id):
			skill_ids_to_install.append(mode_skill_id)
	for skill_id: String in skill_ids_to_install:
		# 换将重装完整装配新武将技能；【留白】等效果造成的是**一次性移除**，此处不按任何技能ID名单拦截。
		var skill: SkillDefinition = GameDatabase.create_skill(skill_id)
		if skill == null or skill.leader_skill and player.identity != "leader":
			continue
		skill.bind(_host, player.player_id)
		player_skills[skill_id] = skill
		skill.install()
	_host.skill_instances_by_player[player.player_id] = player_skills
	# 换将、失去技能后重装与复活都以本入口覆盖武将技能，因此同样在这里落实「武将牌始终背面向上」类锁定规则。
	# 放在映射赋值之后：锁定查询只读取该映射，安装循环内查不到刚落装的新实例。
	_host.enforce_face_down_lock(player.player_id)


## 使指定角色失去一项技能：卸载其实例、释放时机订阅，并清掉“已获得/临时技能”记录。
## 这是「失去技能」效果的**唯一通用接口**，供后续任何“失去某个技能”“失去所有技能”的设计直接调用。
## 语义要点：只移除**此刻真实安装**的技能，不记录任何名单、不做后续拦截；因此之后通过机缘卡、军功、复原武将牌
## 或换将等来源再获得同一技能时照常安装与发动（“失去”是一次性事实，不是不可逆的状态）。
## 参数接受实例键或技能ID，两者语义不同且都必须保留：
##   传实例键（含“#”序号）→ 只移除那一份实例，同名技能的其他实例继续安装；
##   传技能ID → 移除该技能的**全部**实例（“这个技能没有了”），这是既有调用方（换将、复原武将牌）依赖的语义。
## 返回值：确实移除了实例或记录时为true；技能本来就不属于该角色时返回false，不写日志也不广播。
func remove_skill(player_id: int, skill_id: String, reason: String = "") -> bool:
	# 目标角色；无效角色没有任何可移除的技能。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null or skill_id.is_empty():
		return false
	# 当前技能实例表；固有、模式、临时与局内获得技能共用同一容器。
	var player_skills: Dictionary = _host.skill_instances_by_player.get(player_id, {}) as Dictionary
	# 待移除的实例键集合；三个来源容器的键都是实例键，因此统一按同一规则筛选，顺序稳定。
	var target_keys: Array[String] = []
	# 调用方是否显式指定了某一份实例；含“#”序号即视为显式实例键。
	var explicit_instance_key: bool = skill_id.contains("#")
	for container_variant: Variant in [player_skills, player.acquired_skills, player.temporary_skills]:
		# 当前来源容器；实例为空但记录仍在时同样算“拥有”，必须一并清除，避免界面与AI读到幽灵技能。
		var container: Dictionary = container_variant as Dictionary
		for key_variant: Variant in container.keys():
			# 当前实例键；显式实例键要求精确相等，技能ID要求还原后相等。
			var key: String = str(key_variant)
			var matched: bool = key == skill_id if explicit_instance_key else SkillDefinition.base_skill_id_of(key) == skill_id
			if matched and not target_keys.has(key):
				target_keys.append(key)
	if target_keys.is_empty():
		return false
	# 逐份实例卸载：卸载会同步清理该技能声明的持续标记、时机订阅与纯查询修正器；必须先卸载再摘除引用。
	for key: String in target_keys:
		var skill: SkillDefinition = player_skills.get(key) as SkillDefinition
		if skill != null:
			skill.uninstall()
		player_skills.erase(key)
		player.acquired_skills.erase(key)
		player.temporary_skills.erase(key)
		# 实例级运行时配置随实例一起清理，避免之后再次获得同名技能时读到上一份实例的残留参数。
		player.runtime_skill_data.erase(key)
		# 轮回技公开状态；失去轮回技后不再保留其轮回数、轮回节与永劫标记，否则界面与AI会读到已不存在的进度。
		# 走轮回服务而非直接删键：该入口同时刷新永劫公开文本，使“技能被卸载”的清理责任只有一份实现。
		if _host.reincarnation_skill_service != null:
			_host.reincarnation_skill_service.clear_skill_state(player_id, key)
		else:
			player.reincarnation_skills.erase(key)
	_host.skill_instances_by_player[player_id] = player_skills
	_host.add_log("%s失去了技能【%s】%s。" % [_host.format_player_state_log_name(player), _host.format_skill_log_name(skill_id), "（%s）" % reason if not reason.is_empty() else ""])
	_host._emit_state()
	return true


## 使指定角色失去**当前拥有的全部技能**；只清算调用当刻真实存在的技能，不写名单、不做后续维护。
## 端口职责固定为：快照当前技能ID → 逐个调用 remove_skill → 清空轮回公开状态与记录牌名 → 广播状态。
## 逐个调用通用接口意味着每次单项移除都会各自广播一次，因此监听者看到的任一中间状态都是自洽的
## （已失去的技能消失、尚未移除的仍在），批量结束后的最后一次广播给出最终状态。
## 因此之后通过机缘卡、军功、复原武将牌等来源获得的新技能完全不受影响；重复调用在已无技能时直接返回false。
func remove_all_skills(player_id: int, reason: String = "") -> bool:
	# 目标角色；无效对局或无效角色没有可失去的技能。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null:
		return false
	# 本次清算涉及的技能实例键；必须在移除之前采集，否则“曾拥有的技能”这一信息会随实例一起消失。
	# 这里必须用实例键而非技能ID：技能ID去重后会漏掉同名技能的第二份及以后的实例，导致它们残留。
	var removed_skill_ids: Array[String] = get_installed_skill_keys(player_id)
	for acquired_skill_id_variant: Variant in player.acquired_skills.keys():
		var acquired_skill_id: String = str(acquired_skill_id_variant)
		if not removed_skill_ids.has(acquired_skill_id):
			removed_skill_ids.append(acquired_skill_id)
	for temporary_skill_id_variant: Variant in player.temporary_skills.keys():
		var temporary_skill_id: String = str(temporary_skill_id_variant)
		if not removed_skill_ids.has(temporary_skill_id):
			removed_skill_ids.append(temporary_skill_id)
	# 没有任何技能可失去时视为无事发生；由此保证重复触发不会产生第二条清算日志与重复状态广播。
	if removed_skill_ids.is_empty():
		return false
	# 逐个走通用接口：四类来源共用同一移除语义，单项移除的清理责任不会在批量路径里被重复实现一遍。
	for skill_id: String in removed_skill_ids:
		remove_skill(player_id, skill_id, reason)
	# 轮回技公开状态与记录牌名：失去全部技能后这两类数据已没有读者，清空以免界面残留入口。
	# 记录牌名由【解构】等技能产生，武将牌上的“查看记录”按钮据此判定是否可点，因此必须与技能一并清空。
	player.reincarnation_skills.clear()
	player.recorded_card_names.clear()
	# 技能已用牌名同理：技能已被移除，其私有历史不再有读者，保留会让复原后的同名技能误认为已经用过。
	player.skill_used_card_names.clear()
	# 实例级技能运行时配置同理：没有任何技能实例后这些配置已无读者，保留会让之后重新获得的同名技能读到残留参数。
	player.runtime_skill_data.clear()
	_host.add_log("%s失去了全部技能%s。" % [_host.format_player_state_log_name(player), "（%s）" % reason if not reason.is_empty() else ""])
	_host._emit_state()
	return true


## 重置指定角色除排除项以外的全部技能；复原限定技、出牌阶段限次、每回合限次、觉醒技与轮回进度。
## 复用复原武将牌技能入口重建固有技能实例：新建实例天然归零各技能脚本自行保存的私有额度。
## 排除项必须保留原实例：重建会把它自身的限定技标记一并清零，导致限定技可无限发动。
## 局内获得技能的额度记录在 acquired_skills 中，不随实例重建复原，因此在此显式归零已用次数。
## 返回值：被重置的固有技能数量，供测试断言与AI估值复用；排除项不计入。
func reset_all_other_skills(player_id: int, exclude_skill_id: String = "") -> int:
	# 目标角色；不存在时没有任何可重置内容。
	# 曾被【留白】等效果失去技能的角色同样可被重置：失去技能是一次性移除，此处按当前状态正常复原固有技能。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null:
		return 0
	var reset_count: int = _rebuild_character_skills_and_zero_usage(player, exclude_skill_id, "reset_all_other_skills")
	_host.add_log("%s重置了除【%s】以外的全部技能。" % [_host.format_player_state_log_name(player), _host.format_skill_log_name(exclude_skill_id)])
	_host._emit_state()
	return reset_count


## 重置指定角色的全部技能，不保留任何排除项；【揭质】以自身为目标重复【逐虚】效果时通过该端口发动。
## 与 reset_all_other_skills 的唯一差异是不存在排除项：调用方技能自身的限定技、阶段额度与局内获得次数同样归零。
## reason 只写入技能变化时机数据与日志，不参与规则判定；为空时回退为端口名，保证日志始终可读。
## 返回值：被重置的固有技能数量，供测试断言与AI估值复用。
func reset_all_skills(player_id: int, reason: String = "") -> int:
	# 目标角色；不存在时没有任何可重置内容。
	# 与 reset_all_other_skills 同理：失去技能是一次性移除，重置按当前状态正常复原，不做任何按角色整体拦截。
	var player: PlayerState = _host.state.get_player(player_id) if _host.state != null else null
	if player == null:
		return 0
	# 重置原因；缺省回退为端口名，使日志与技能变化时机始终带有可读来源。
	var reset_reason: String = reason if not reason.is_empty() else "reset_all_skills"
	var reset_count: int = _rebuild_character_skills_and_zero_usage(player, "", reset_reason)
	_host.add_log("%s重置了全部技能（%s）。" % [_host.format_player_state_log_name(player), reset_reason])
	_host._emit_state()
	return reset_count


## 两个重置端口共用的底层实现：重建固有技能实例，并把局内获得技能的已用次数与统计基准归零。
## exclude_skill_id 非空时回填该技能的原实例，保留其限定技与阶段额度等全部私有状态；为空表示不保留任何技能。
## reason 透传给复原武将牌技能入口，用于写入 changeSkillsAfter 时机数据。
## 返回值：被重置的固有技能数量；排除项不计入，因为它没有被重置。
func _rebuild_character_skills_and_zero_usage(player: PlayerState, exclude_skill_id: String, reason: String) -> int:
	# 排除项原实例；先取引用，复原结束后回填，保留其限定技与阶段额度等全部私有状态。
	var current_skills: Dictionary = _host.skill_instances_by_player.get(player.player_id, {}) as Dictionary
	var excluded_skill: SkillDefinition = current_skills.get(exclude_skill_id) as SkillDefinition
	# 复原武将牌上的全部固有技能；该入口会卸载旧实例并新建未使用实例，同时重置对应轮回进度。
	if not _host.restore_character_card_skills(player.player_id, reason):
		return 0
	# 复原后的技能表；排除项的新实例必须卸载后回填旧实例，否则两者会重复订阅同一时机。
	var rebuilt_skills: Dictionary = _host.skill_instances_by_player.get(player.player_id, {}) as Dictionary
	# 被重置的固有技能数量；排除项不计入，因为它没有被重置。
	var reset_count: int = rebuilt_skills.size()
	if excluded_skill != null:
		var rebuilt_excluded: SkillDefinition = rebuilt_skills.get(exclude_skill_id) as SkillDefinition
		rebuilt_skills[exclude_skill_id] = excluded_skill
		if rebuilt_excluded != null and rebuilt_excluded != excluded_skill:
			# 复原过程已经统一卸载了排除项的旧实例；此处卸载重建出的新实例并重新安装旧实例，
			# 否则回填进来的旧实例不会持有任何时机订阅，其第二段延迟效果将永远不会执行。
			rebuilt_excluded.uninstall()
			excluded_skill.install()
			reset_count -= 1
	# 局内获得技能；额度定义与已用次数同存于 acquired_skills，复原实例不会清空这些计数，必须逐项归零。
	for acquired_skill_id_variant: Variant in player.acquired_skills.keys():
		# 当前获得技能稳定ID；仅改写已用次数与统计基准，保留来源与三类上限定义。
		var acquired_skill_id: String = str(acquired_skill_id_variant)
		var usage: Dictionary = (player.acquired_skills.get(acquired_skill_id, {}) as Dictionary).duplicate(true)
		usage["uses_this_turn"] = 0
		usage["uses_this_round"] = 0
		usage["total_uses"] = 0
		usage["tracked_turn_number"] = _host.state.turn_number
		usage["tracked_round_number"] = _host.state.round_number
		player.acquired_skills[acquired_skill_id] = usage
	return reset_count
