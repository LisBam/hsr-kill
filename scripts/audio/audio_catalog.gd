class_name AudioCatalog
extends RefCounted

## 音频资源目录解析器。
## 该组件是纯逻辑组件：只根据逻辑标识（技能ID、角色ID、卡牌ID、性别、BGM场景）推导候选资源路径，
## 并负责音频流的加载与缓存；不持有任何节点、不播放、不读取对局状态，因此可被独立单元测试。
## 路径发现全部使用 ResourceLoader.exists() 探测，不使用 DirAccess 目录扫描：
## 导出包中音频资源的磁盘文件名会被改写为 .oggvorbisstr 等导入名，目录扫描结果不可靠。
## 编号由 ResourceLoader.list_directory 枚举导入前的逻辑文件名，再用 exists 校验，兼容导出包。


## 技能音效目录；技能音效以稳定技能 ID 或 audio 声明的音源别名为基准。
const SKILL_AUDIO_DIR: String = "res://game_data/skills/audio"

## 卡牌音效目录；性别专属配音放在该目录的 male/female 子目录中，根目录保留不分性别的通用文件。
const CARD_AUDIO_DIR: String = "res://game_data/cards/audio"

## 卡牌音效的男声子目录名；与角色定义中的 gender 取值完全一致，因此可直接用于路径拼接。
const CARD_GENDER_MALE: String = "male"

## 卡牌音效的女声子目录名；与角色定义中的 gender 取值完全一致。
const CARD_GENDER_FEMALE: String = "female"

## 卡牌基础伴随音效基名；与具体牌名无关，仅在选用牌音时播放。
## 它是叠加在专属牌名配音之下的固定一层，因此不是“缺失时才用”的兜底素材。
const CARD_DEFAULT_AUDIO_BASENAME: String = "default"

## 武将阵亡语音目录；文件名以武将源码文件名（即武将稳定ID）为基准，例如希儿为 xier.mp3。
## 它与技能音效目录分开：阵亡语音表达的是“这名武将阵亡了”，与具体技能无关，
## 因此既不参与技能音效的四级短路，也没有跨武将共用的通用兜底层。
const CHARACTER_DIE_AUDIO_DIR: String = "res://game_data/characters/audio/die"

## 全局效果音目录；承载与具体技能、卡牌、角色无关的通用音效。
## 目录内的文件名即效果标识本身，迁移自无名杀 audio/effect，因此解析时不做任何前缀或后缀推导。
const EFFECT_AUDIO_DIR: String = "res://game_data/audio/effect"

## 背景音乐目录；BGM按场景基名加可选序号构成候选池。
const BGM_DIR: String = "res://game_data/BGM"

## 背景音乐默认曲目的游戏内显示名；文件不带序号后缀时使用该名称。
const BGM_DEFAULT_DISPLAY_NAME: String = "默认"

## 音频扩展名探测优先级；ogg体积最小且支持循环标记，wav与mp3作为兼容备选依次探测。
const AUDIO_EXTENSIONS: Array[String] = ["ogg", "wav", "mp3"]

## 多音效池允许的最大序号；序号从1开始，上限8足以覆盖同一配音的多套变体，同时限制无效探测次数。
## 此范围仅供未提供目录的旧内存探测器使用，实际资源目录没有编号上限。
const MAX_POOL_SIZE: int = 8

## 多音效池的首个序号；与命名约定一致，编号文件形如 gangfeng_1、gangfeng_2。
const FIRST_POOL_INDEX: int = 1

## 卡牌名称体系后缀：崩铁杀自定义牌名；与 GameSettings.NameMode.CUSTOM 语义一致。
const NAME_SYSTEM_CUSTOM: String = "custom"

## 卡牌名称体系后缀：原版三国杀牌名；与 GameSettings.NameMode.ORIGINAL 语义一致。
const NAME_SYSTEM_ORIGINAL: String = "original"

## 主菜单BGM场景标识；对应 game_data/BGM/menu 系列文件。
const BGM_SCENE_MENU: String = "menu"

## 战斗BGM场景标识；对应 game_data/BGM/battle 系列文件，进入对局后含选将与结算阶段持续播放。
const BGM_SCENE_BATTLE: String = "battle"
## 当前场景到独立曲库的映射，文件名无需场景前缀和编号。
const BGM_FOLDERS := {BGM_SCENE_MENU:"main_menu", BGM_SCENE_BATTLE:"battle"}

## 已加载音频流缓存；键为资源路径、值为 AudioStream，命中后不再重复读取磁盘。
var _stream_cache: Dictionary = {}

## 资源存在性探测器；留空时使用引擎的 ResourceLoader.exists，自动化测试可注入内存探测器以覆盖全部回退分支。
var path_probe: Callable = Callable()

## 可选虚拟目录，按路径返回文件名列表。默认为空以使用引擎资源目录，供离线测试模拟任意编号。
var directory_probe: Callable = Callable()

## 目录到基名和编号集合的索引，首次访问才构建；不缓存音频内容，清空缓存后重新发现新增文件。
var _numbered_files: Dictionary = {}


## 解析技能音效的最终候选池。
## 查找顺序为四级短路规则：
## 一、<技能ID>_<角色ID>_<序号> 角色专属多音效池；
## 二、<技能ID>_<角色ID> 角色专属单音效；
## 三、<技能ID>_<序号> 通用多音效池；
## 四、<技能ID> 通用单音效。
## 任一级命中即返回，不再向下回退；全部缺失时返回空数组，由调用方静默处理。
func resolve_skill_voice_pool(skill_id: String, character_id: String) -> Array[String]:
	# 规范化技能ID；空ID无法构造任何路径，直接返回空池。
	var normalized_skill_id: String = skill_id.strip_edges()
	if normalized_skill_id.is_empty():
		return []
	# 规范化角色ID；缺失时跳过专属两级只按通用音效回退，保证未指定武将时仍有配音。
	var normalized_character_id: String = character_id.strip_edges()
	if not normalized_character_id.is_empty():
		# 角色专属基名；技能ID与角色ID正向拼接，即使角色ID自身含下划线也不会与序号产生歧义。
		var exclusive_base: String = "%s/%s_%s" % [SKILL_AUDIO_DIR, normalized_skill_id, normalized_character_id]
		# 角色专属多音效池；非空即命中，池内随机由播放组件负责。
		var exclusive_pool: Array[String] = _collect_existing_pool(exclusive_base)
		if not exclusive_pool.is_empty():
			return exclusive_pool
		# 角色专属单音效；专属池缺失时才回退到该角色的单一配音。
		var exclusive_single: String = _resolve_existing_path(exclusive_base)
		if not exclusive_single.is_empty():
			# 专属单音效包成单元素池；统一返回类型便于播放组件复用同一个随机入口。
			var exclusive_single_pool: Array[String] = [exclusive_single]
			return exclusive_single_pool
	# 通用基名；未命中角色专属音效时回退到全部角色共享的配音。
	var common_base: String = "%s/%s" % [SKILL_AUDIO_DIR, normalized_skill_id]
	# 通用多音效池；非空即命中，避免池与单音效混播导致随机性失真。
	var common_pool: Array[String] = _collect_existing_pool(common_base)
	if not common_pool.is_empty():
		return common_pool
	# 通用单音效；四级全部缺失时返回空池。
	var common_single: String = _resolve_existing_path(common_base)
	if not common_single.is_empty():
		# 通用单音效包成单元素池；与专属单音效保持同一返回结构。
		var common_single_pool: Array[String] = [common_single]
		return common_single_pool
	return []


## 解析卡牌被使用或打出时应当播放的全部音效路径，按播放先后排列。
## 卡牌音效由两层叠加而成：
## 一、基础伴随音效 default：仅在选用牌音时播放，与牌名无关，因此任何卡牌都至少有它；
## 二、专属牌名配音：按“性别 → 名称体系”由精确到笼统逐级解析，命中哪一级就用哪一级，缺失时不播放。
## 返回数组可能只含基础音效（该牌没有专属配音），也可能为空（连基础素材都缺失）。
## 同一张牌的“使用”与“打出”共用同一组音效，因此本函数不需要动作模式参数。
func resolve_card_voice_paths(card_id: String, current_name_system: String, gender: String = "") -> Array[String]:
	# 播放路径结果；基础音效固定排在第一位，专属配音命中后追加在它之后。
	var resolved_paths: Array[String] = []
	# 基础伴随音效；与具体卡牌无关，因此它的存在性与卡牌ID无关，缺素材时该层静默跳过。
	var default_path: String = _resolve_existing_path("%s/%s" % [CARD_AUDIO_DIR, CARD_DEFAULT_AUDIO_BASENAME])
	if not default_path.is_empty():
		resolved_paths.append(default_path)
	# 规范化卡牌ID；空ID无法构造专属路径，此时只保留基础伴随音效。
	var normalized_card_id: String = card_id.strip_edges()
	if normalized_card_id.is_empty():
		return resolved_paths
	# 当前名称体系；未知取值回退崩铁杀自定义牌名，与 GameSettings 的默认模式保持一致。
	var primary_system: String = NAME_SYSTEM_ORIGINAL if current_name_system == NAME_SYSTEM_ORIGINAL else NAME_SYSTEM_CUSTOM
	# 回退名称体系；当前体系缺失时改用另一套牌名的配音，实现双向回退。
	var fallback_system: String = NAME_SYSTEM_CUSTOM if primary_system == NAME_SYSTEM_ORIGINAL else NAME_SYSTEM_ORIGINAL
	# 性别子目录路径前缀；未指定或未登记的性别取值不参与拼接，直接跳过性别专属三级。
	var normalized_gender: String = gender.strip_edges()
	var gender_prefix: String = "%s/%s" % [CARD_AUDIO_DIR, normalized_gender] if _is_supported_gender(normalized_gender) else ""
	# 候选基名清单；按“精确到笼统”排列，性别比名称体系更精确，因此性别层级整体优先。
	var candidate_bases: Array[String] = []
	if not gender_prefix.is_empty():
		candidate_bases.append("%s/%s_%s" % [gender_prefix, normalized_card_id, primary_system])
		candidate_bases.append("%s/%s_%s" % [gender_prefix, normalized_card_id, fallback_system])
		candidate_bases.append("%s/%s" % [gender_prefix, normalized_card_id])
	candidate_bases.append("%s/%s_%s" % [CARD_AUDIO_DIR, normalized_card_id, primary_system])
	candidate_bases.append("%s/%s_%s" % [CARD_AUDIO_DIR, normalized_card_id, fallback_system])
	candidate_bases.append("%s/%s" % [CARD_AUDIO_DIR, normalized_card_id])
	for candidate_base: String in candidate_bases:
		# 当前层级候选路径；命中即停止，保证更精确的配音优先于笼统配音。
		var voice_path: String = _resolve_existing_path(candidate_base)
		if not voice_path.is_empty():
			resolved_paths.append(voice_path)
			break
	return resolved_paths


## 解析一名武将阵亡时应当播放的候选语音池。
## 查找顺序为两级短路规则：
## 一、<武将ID>_<序号> 多音效池；
## 二、<武将ID> 单音效。
## 任一级命中即返回，不再向下回退；全部缺失时返回空数组，由调用方静默处理。
## 与技能音效不同，阵亡语音没有通用兜底层：某名武将没有投放素材时保持静默，
## 避免全部武将共用一句与自身身份不符的台词。
func resolve_character_die_voice_pool(character_id: String) -> Array[String]:
	# 规范化武将ID；空ID无法构造任何路径，直接返回空池（未选将的场合由此静默）。
	var normalized_character_id: String = character_id.strip_edges()
	if normalized_character_id.is_empty():
		return []
	# 阵亡语音基名；武将ID直接作为文件名，与武将源码文件名保持同一命名主体。
	var die_base: String = "%s/%s" % [CHARACTER_DIE_AUDIO_DIR, normalized_character_id]
	# 多音效池；非空即命中，池内随机由播放组件负责。
	var die_pool: Array[String] = _collect_existing_pool(die_base)
	if not die_pool.is_empty():
		return die_pool
	# 单音效；多套变体缺失时才回退到该武将唯一的一句阵亡语音。
	var die_single: String = _resolve_existing_path(die_base)
	if not die_single.is_empty():
		# 单音效包成单元素池；与多音效池统一返回类型，便于播放组件复用同一个随机入口。
		var die_single_pool: Array[String] = [die_single]
		return die_single_pool
	return []


## 解析一个全局效果音的素材路径。
## 效果音是全局唯一素材：同一效果标识在全部对局、全部角色与全部牌上共用同一份音频，
## 既不区分性别与角色，也没有专属多音效池，因此只按扩展名优先级探测 EFFECT_AUDIO_DIR/<效果标识>。
## 返回空字符串表示该效果没有投放素材，由调用方静默跳过；本函数不做任何兜底或近似匹配。
func resolve_effect_path(effect_id: String) -> String:
	# 规范化效果标识；空标识无法构造任何候选路径，直接返回空字符串。
	var normalized_effect_id: String = effect_id.strip_edges()
	if normalized_effect_id.is_empty():
		return ""
	return _resolve_existing_path("%s/%s" % [EFFECT_AUDIO_DIR, normalized_effect_id])


## 解析指定场景的BGM候选池。
## 同一场景的无序号单曲与多首编号曲目会合并为同一候选池，随机选曲但不影响循环播放。
## 返回空数组表示该场景没有可用BGM，由调用方保持当前播放状态不变。
func resolve_bgm_pool(scene_id: String) -> Array[String]:
	# 规范化场景标识；空标识无法定位BGM目录中的文件。
	var normalized_scene_id: String = scene_id.strip_edges()
	if not BGM_FOLDERS.has(normalized_scene_id):
		return []
	# 场景基名；全部BGM位于统一目录下，以场景标识作为文件名前缀。
	# 现以子目录隔离场景，枚举导入前的逻辑文件名以兼容导出包。
	var base_path: String = BGM_DIR.path_join(BGM_FOLDERS[normalized_scene_id])
	# 候选池；先收集编号曲目，再补充无序号单曲，二者都可参与随机。
	# 当前按文件名排序，未设置或素材移除时默认第一首。
	var pool: Array[String] = []
	if not directory_probe.is_valid() and not DirAccess.dir_exists_absolute(base_path):
		return pool
	# 只枚举直接子项，不递归进入其他曲库。
	var entries: PackedStringArray = directory_probe.call(base_path) if directory_probe.is_valid() else ResourceLoader.list_directory(base_path)
	for entry: String in entries:
		if not AUDIO_EXTENSIONS.has(entry.get_extension().to_lower()):
			continue
		# 保存完整资源路径，避免不同目录中同名歌曲互相覆盖。
		var single_path := base_path.path_join(entry)
		if _path_exists(single_path):
			pool.append(single_path)
	pool.sort()
	return pool


## 仅接受当前目录中实际存在的曲目，旧存档或空目录安全回退。
static func selected_bgm(pool: Array[String], preferred: String) -> String:
	if pool.has(preferred):
		return preferred
	return "" if pool.is_empty() else pool[0]


## 解析BGM素材路径在游戏内的显示名称。
## 文件名结构为 <场景>[_<序号>]：序号后缀只由数字构成，因此尾部不是纯数字时一律按该场景的默认曲目处理，
## 显示为“默认”；尾部是数字时显示为“默认 <序号>”，使同一场景的多首候选曲目在界面与日志中可区分。
## 该名称只用于展示，不参与播放决策与随机选曲。
func get_bgm_display_name(bgm_path: String) -> String:
	# 文件基名；去掉目录与扩展名后只保留场景标识与可选序号。
	var base_name: String = bgm_path.get_file().get_basename()
	# 独立曲库保留原始名称及数字；下方旧命名规则仅兼容根目录历史路径。
	if bgm_path.get_base_dir().get_file() in BGM_FOLDERS.values():
		return base_name
	if base_name.is_empty():
		return BGM_DEFAULT_DISPLAY_NAME
	# 序号前缀位置；从最后一个下划线处切分，场景标识自身含下划线时不会误判成序号。
	var separator_index: int = base_name.rfind("_")
	if separator_index < 0:
		return BGM_DEFAULT_DISPLAY_NAME
	# 候选序号文本；为空或不是纯数字都说明该文件是本场景的默认曲目。
	var index_text: String = base_name.substr(separator_index + 1)
	if index_text.is_empty() or not index_text.is_valid_int():
		return BGM_DEFAULT_DISPLAY_NAME
	return "%s %s" % [BGM_DEFAULT_DISPLAY_NAME, index_text]


## 加载音频流；路径为空、资源不存在或类型不符时返回 null，由调用方静默跳过播放。
## 加载成功的流会进入缓存，同一路径后续请求不再读取磁盘。
func load_stream(path: String) -> AudioStream:
	if path.is_empty():
		return null
	if _stream_cache.has(path):
		return _stream_cache[path] as AudioStream
	if not ResourceLoader.exists(path):
		return null
	# 磁盘加载结果；非 AudioStream 资源（例如同名误放的场景文件）按缺失处理，不写入缓存。
	var stream: AudioStream = ResourceLoader.load(path) as AudioStream
	if stream == null:
		return null
	_stream_cache[path] = stream
	return stream


## 清空音频流缓存；仅供诊断与自动化测试使用，正常流程不需要主动调用。
func clear_cache() -> void:
	_stream_cache.clear()
	_numbered_files.clear()


## 只剥离末尾的正整数，避免把带下划线的角色专属录音误归入通用池。
func _pool_indices(base_path: String) -> Array:
	if path_probe.is_valid() and not directory_probe.is_valid():
		return range(FIRST_POOL_INDEX, MAX_POOL_SIZE + 1)
	# 以所在目录分组，让战斗与图鉴查找不同技能时复用一次枚举。
	var directory := base_path.get_base_dir()
	if not _numbered_files.has(directory):
		# 每个基名下用编号去重，同号不同格式交给原有扩展名优先级处理。
		var groups: Dictionary = {}
		# 引擎返回相对逻辑文件名，过滤目录、导入旁文件以及非音频资源。
		var entries: PackedStringArray = directory_probe.call(directory) if directory_probe.is_valid() else ResourceLoader.list_directory(directory)
		for entry: String in entries:
			if not AUDIO_EXTENSIONS.has(entry.get_extension()):
				continue
			# 去掉扩展名后按最后一个下划线拆分，保留音源和角色的完整 ID。
			var parts := entry.get_basename().rsplit("_", true, 1)
			if parts.size() != 2 or not parts[1].is_valid_int():
				continue
			# 只接受标准十进制正整数，拒绝负数、前导零及显式正号。
			var number := parts[1].to_int()
			if number >= FIRST_POOL_INDEX and str(number) == parts[1]:
				groups.get_or_add(parts[0], {})[number] = true
		_numbered_files[directory] = groups
	# 按整数升序保证图鉴依次播放，缺号不会阻断后续录音。
	var indices: Array = _numbered_files[directory].get(base_path.get_file(), {}).keys()
	indices.sort()
	return indices


## 收集以给定基名加序号构成的多音效池；返回全部实际存在的路径，序号按升序排列。
func _collect_existing_pool(base_path: String) -> Array[String]:
	# 池路径结果；只包含真实存在的文件，随机时不会命中空路径。
	var pool: Array[String] = []
	for pool_index: int in _pool_indices(base_path):
		# 当前序号的候选路径；扩展名按全局优先级探测。
		var resolved_path: String = _resolve_existing_path("%s_%d" % [base_path, pool_index])
		if not resolved_path.is_empty():
			pool.append(resolved_path)
	return pool


## 判定性别取值是否对应一个真实的卡牌音效子目录；未知性别不参与路径拼接。
func _is_supported_gender(gender: String) -> bool:
	return gender == CARD_GENDER_MALE or gender == CARD_GENDER_FEMALE


## 按扩展名优先级探测单个音频文件；返回首个存在的完整路径，全部不存在时返回空字符串。
func _resolve_existing_path(base_path: String) -> String:
	for extension: String in AUDIO_EXTENSIONS:
		# 当前扩展名的候选路径；扩展名顺序即音频格式的优先顺序。
		var candidate_path: String = "%s.%s" % [base_path, extension]
		if _path_exists(candidate_path):
			return candidate_path
	return ""


## 判定候选路径是否存在；已注入探测器时使用探测器，否则使用引擎资源存在性检查。
func _path_exists(candidate_path: String) -> bool:
	if path_probe.is_valid():
		return bool(path_probe.call(candidate_path))
	return ResourceLoader.exists(candidate_path)
