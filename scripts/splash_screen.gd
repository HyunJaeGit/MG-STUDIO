extends Control
## Short creator-brand splash shown before opening the voice workspace.

const MAIN_SCENE := "res://scenes/voice_main.tscn"
const SPLASH_DURATION := 1.45

var _loading_bar: ProgressBar
var _started_at_msec := 0


func _ready() -> void:
	_started_at_msec = Time.get_ticks_msec()
	_build_screen()
	_open_workspace_after_splash()


func _process(_delta: float) -> void:
	if _loading_bar == null:
		return
	var elapsed := float(Time.get_ticks_msec() - _started_at_msec) / 1000.0
	_loading_bar.value = fposmod(elapsed * 72.0, 100.0)


func _build_screen() -> void:
	var background := ColorRect.new()
	background.color = Color("0b1020")
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(background)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)

	var brand := VBoxContainer.new()
	brand.alignment = BoxContainer.ALIGNMENT_CENTER
	brand.add_theme_constant_override("separation", 12)
	center.add_child(brand)

	var mark := TextureRect.new()
	mark.texture = load("res://assets/branding/patking_mark.svg")
	mark.custom_minimum_size = Vector2(112, 112)
	mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	mark.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	brand.add_child(mark)

	var creator_name := Label.new()
	creator_name.text = "팻킹"
	creator_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	creator_name.add_theme_font_size_override("font_size", 34)
	creator_name.add_theme_color_override("font_color", Color("edf4ff"))
	brand.add_child(creator_name)

	var product_name := Label.new()
	product_name.text = "말글 스튜디오"
	product_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	product_name.add_theme_font_size_override("font_size", 16)
	product_name.add_theme_color_override("font_color", Color("aab7cb"))
	brand.add_child(product_name)

	_loading_bar = ProgressBar.new()
	_loading_bar.custom_minimum_size = Vector2(150, 4)
	_loading_bar.show_percentage = false
	_loading_bar.min_value = 0.0
	_loading_bar.max_value = 100.0
	_loading_bar.value = 0.0
	_loading_bar.add_theme_stylebox_override("background", _make_bar_style(Color("263448")))
	_loading_bar.add_theme_stylebox_override("fill", _make_bar_style(Color("63b7ff")))
	brand.add_child(_loading_bar)


func _make_bar_style(color: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(3)
	return style


func _open_workspace_after_splash() -> void:
	await get_tree().create_timer(SPLASH_DURATION).timeout
	get_tree().change_scene_to_file(MAIN_SCENE)
