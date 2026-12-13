extends Control

## 轻量启动入口；首屏不引用正式牌桌、规则脚本或原画，先显示反馈，再由引擎后台加载正式场景。
## 只管理启动资源和场景移交，不等待数据库或创建对局；数据库继续通过自己的就绪信号发布目录。

## 正式首页场景路径；以字符串保存避免preload重新引入启动阻塞，通常无需运行时修改。
@export_file("*.tscn") var main_scene_path: String = "res://scenes/main.tscn"

## 启动进度轨道色；固定纸面中性色，加载主题前即可使用，运行时无需修改。
## 默认深灰轨道避免启动时闪现浅色，颜色独立于资源加载进度。
@export var progress_track_color: Color = Color("303840")
## 启动进度填充色；低饱和金色与首页一致，运行时无需修改。
@export var progress_fill_color: Color = Color("b59a66")
## 进度条圆角半径；默认3逻辑像素，只影响绘制，运行时无需修改。
@export_range(0, 12, 1) var progress_corner_radius: int = 3

## 启动背景色；默认深石墨与首页同色系，不依赖主场景加载，运行时无需修改。
@export var background_color: Color = Color("191e24")
## 启动标题色；默认暖白保证深底对比度，运行时无需修改。
@export var title_color: Color = Color("e3ddd1")
## 启动状态色；默认柔和暖灰区分标题层级，运行时无需修改。
@export var status_color: Color = Color("bbb7ae")

## 启动状态文字；加载失败时保留可读错误，避免无反馈黑屏。
@onready var _status_label: Label = %BootStatus

## 加载中显示不定进度，只有主场景可用时才填满，避免用耗时推测资源完成百分比。
@onready var _progress_bar: ProgressBar = %BootProgress

## 入口独占的场景加载线程。每次成功启动都要领取一次结果，提前离树也由入口负责回收。
var _scene_thread: Thread = Thread.new()


## 仅在独立线程解析资源。路径在启动时按值传入，后台不读取节点属性或操作场景树。
static func _load_main_scene(path: String) -> PackedScene:
	return ResourceLoader.load(path, "PackedScene") as PackedScene


## 先留出首帧绘制机会，再提交后台场景请求；启动界面本身始终可响应系统窗口事件。
func _ready() -> void:
	($Background as ColorRect).color = background_color
	($Center/Content/Title as Label).add_theme_color_override("font_color", title_color)
	_status_label.add_theme_color_override("font_color", status_color)
	# 启动入口使用轻量样式工厂；不加载牌桌、原画或规则资源。
	var progress_track: StyleBoxFlat = StyleBoxFlat.new()
	progress_track.bg_color = progress_track_color
	progress_track.set_corner_radius_all(progress_corner_radius)
	_progress_bar.add_theme_stylebox_override("background", progress_track)
	# 金色填充用于显示活动状态，加载完成前不承诺具体百分比。
	var progress_fill: StyleBoxFlat = StyleBoxFlat.new()
	progress_fill.bg_color = progress_fill_color
	progress_fill.set_corner_radius_all(progress_corner_radius)
	_progress_bar.add_theme_stylebox_override("fill", progress_fill)
	set_process(false)
	await get_tree().process_frame
	if not is_inside_tree():
		return
	await get_tree().process_frame
	if not is_inside_tree():
		return
	if _scene_thread.start(_load_main_scene.bind(main_scene_path)) != OK:
		_status_label.text = "游戏加载失败，请重新启动游戏"
		return
	_progress_bar.indeterminate = true
	set_process(true)


## 只在后台线程返回后领取一次结果，避免加载期间在主线程等待磁盘或脚本解析。
func _process(_delta: float) -> void:
	if _scene_thread.is_alive():
		return
	set_process(false)
	_progress_bar.indeterminate = false
	# 已完整准备的正式场景；场景节点仍由主线程创建，后台线程不操作场景树。
	var packed: PackedScene = _scene_thread.wait_to_finish() as PackedScene
	if packed == null:
		_status_label.text = "游戏加载失败，请重新启动游戏"
		return
	_progress_bar.value = _progress_bar.max_value
	if get_tree().change_scene_to_packed(packed) != OK:
		_status_label.text = "无法进入游戏，请重新启动游戏"


## 若用户在加载时就关闭窗口，仍需等待资源解析结束再销毁线程，丢弃结果且不切换场景。
func _exit_tree() -> void:
	set_process(false)
	if _scene_thread.is_started():
		_scene_thread.wait_to_finish()
