extends Control
## Windows prototype UI for recording Korean speech and transcribing PCM WAV files.

signal modulation_finished(result: Dictionary)

const MODULATION_SCRIPT_PATH := "res://scripts/voice_modulation.py"
const TEMP_RECORDING_PATH := "user://recording.wav"
const TEMP_MODULATION_PATH := "user://voice_modulation.wav"
const LIVE_CHUNK_PATH := "user://live_chunk.wav"
const WORKER_PATH := "res://scripts/speech_worker.py"
const KEYWORD_SAMPLES_PATH := "user://keyword_samples"
const KEYWORD_MODEL_PATH := "user://keyword_model.json"
const DEFAULT_RECORDINGS_PATH := "user://recordings"
const LIVE_CHUNK_SECONDS := 1.2
const LIVE_OVERLAP_SECONDS := 0.85
const LIVE_MAX_CHUNK_SECONDS := 3.5

const MENU_NEW_SESSION := 10
const MENU_OPEN_AUDIO := 11
const MENU_SAVE_AUDIO := 12
const MENU_SAVE_TEXT := 13
const MENU_QUIT := 14
const MENU_PREFERENCES := 15
const SETTINGS_PATH := "user://preferences.cfg"
const WINDOW_SIZES := [Vector2i(1000, 760), Vector2i(1200, 900), Vector2i(1440, 1080)]
const SHORTCUT_OPTIONS := {
	"record": [KEY_SPACE, KEY_F5],
	"stop": [KEY_ESCAPE, KEY_F8],
	"transcribe": [KEY_ENTER, KEY_F6],
	"monitor": [KEY_L, KEY_F7],
}
const MENU_UNDO := 20
const MENU_REDO := 21
const MENU_SELECT_ALL := 22
const MENU_COPY_TEXT := 23
const MENU_RECORDINGS_FOLDER := 30
const MENU_LIVE_MONITOR := 31
const MENU_USAGE := 40
const MENU_ABOUT := 41
const RECORDING_RENAME := 50
const RECORDING_DELETE := 51

var _python_path := ""
var _selected_audio_path := ""
var _modulation_result_path := ""
var _capture_effect: AudioEffectCapture
var _live_pitch_effect: AudioEffectPitchShift
var _live_tone_eq: AudioEffectEQ6
var _live_pitch_target := 1.0
var _live_eq_targets := PackedFloat32Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
var _live_monitor_bus_index := -1
var _microphone_player: AudioStreamPlayer
var _live_monitor_enabled := false
var _recording := false
var _recording_paused := false
var _recorded_frames := PackedVector2Array()
var _recorded_seconds := 0.0
var _record_seconds := 0.0
var _worker := Thread.new()
var _speech_worker_pid := -1
var _mailbox_path := ""
var _speech_model_ready := false
var _model_trained := false
var _speech_request_busy := false
var _speech_request_id := 0
var _speech_response_id := ""
var _speech_request_session := 0
var _recording_session := 0
var _speech_request_kind := ""
var _pending_final_transcription := false
var _live_frames := PackedVector2Array()
var _live_last_chunk_end := 0
var _live_transcript := ""
var _last_live_match_end := 0
var _last_live_match_chunk_end := 0
var _pending_live_start := 0
var _pending_live_end := 0
var _enrolling_next := false
var _modulation_amount := 0.5
var _recordings_folder := ""
var _playhead := 0.0
var _wave_duration := 0.0
var _wave_drag := false
var _render_for_save := false
var _render_amount := 0.5
var _render_source := ""

var _status_label: Label
var _file_label: Label
var _result_edit: TextEdit
var _record_button: Button
var _pause_button: Button
var _reset_button: Button
var _transcribe_button: Button
var _copy_button: Button
var _save_button: Button
var _open_audio_button: Button
var _sample_kind: OptionButton
var _enroll_button: Button
var _train_button: Button
var _sample_count_label: Label
var _voice_slider: VSlider
var _voice_amount_label: Label
var _input_meter: ProgressBar
var _input_meter_label: Label
var _live_monitor_toggle: CheckButton
var _modulate_button: Button
var _preview_button: Button
var _save_modulated_button: Button
var _preview_player: AudioStreamPlayer
var _file_dialog: FileDialog
var _save_dialog: FileDialog
var _modulated_save_dialog: FileDialog
var _recordings_folder_dialog: FileDialog
var _recordings_list: ItemList
var _recording_selection_label: Label
var _drag_start := -1
var _drag_active := false
var _delete_paths := PackedStringArray()
var _waveform: Control
var _waveform_label: Label
var _waveform_peaks := PackedVector2Array()
var _recordings_folder_label: Label
var _recording_actions_button: MenuButton
var _selected_recording_path := ""
var _rename_recording_dialog: ConfirmationDialog
var _delete_recording_dialog: ConfirmationDialog
var _rename_recording_edit: LineEdit
var _save_original_button: Button
var _about_dialog: AcceptDialog
var _usage_dialog: AcceptDialog
var _settings_dialog: AcceptDialog
var _preferences := ConfigFile.new()
var _tray_id := DisplayServer.INVALID_INDICATOR_ID
var _tray_supported := false
var _monitor_volume := 75.0
var _live_menu_popup: PopupMenu


func _ready() -> void:
	_preferences.load(SETTINGS_PATH)
	_tray_supported = DisplayServer.has_feature(DisplayServer.FEATURE_STATUS_INDICATOR) and not Engine.is_embedded_in_editor()
	_build_ui()
	_build_preferences_dialog()
	_setup_microphone_capture()
	_monitor_volume = clampf(float(_preferences.get_value("audio", "monitor_volume", 75.0)), 0.0, 100.0)
	_preview_player.volume_db = _volume_db(float(_preferences.get_value("audio", "playback_volume", 100.0)))
	if not Engine.is_embedded_in_editor() and DisplayServer.get_name() != "headless":
		_apply_window_size(clampi(int(_preferences.get_value("general", "window_size", 0)), 0, WINDOW_SIZES.size() - 1))
	get_tree().auto_accept_quit = false
	get_window().close_requested.connect(_on_close_requested)
	_start_speech_worker()
	modulation_finished.connect(_on_modulation_finished)


func _process(delta: float) -> void:
	_smooth_live_effects(delta)
	_poll_speech_worker()
	if _preview_player.playing:
		_playhead = _preview_player.get_playback_position()
		_waveform.queue_redraw()
	if _recording:
		if not _recording_paused:
			_record_seconds += delta
			_drain_microphone_capture()
			_maybe_submit_live_chunk()
		if not _speech_request_busy and not _recording_paused:
			var mode_text := "녹음 중 · 라이브" if _live_monitor_enabled else "녹음 중"
			_status_label.text = "%s · %s" % [mode_text, _format_duration(_record_seconds)]
	else:
		_drain_microphone_capture()


func _build_ui() -> void:
	_python_path = ProjectSettings.globalize_path("res://runtime/tts-venv/Scripts/python.exe")
	_recordings_folder = _load_recordings_folder()
	DirAccess.make_dir_recursive_absolute(_recordings_folder)
	_apply_ui_theme()

	var background := ColorRect.new()
	background.color = Color("0b1020")
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(background)

	var page := MarginContainer.new()
	page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	page.add_theme_constant_override("margin_left", 22)
	page.add_theme_constant_override("margin_right", 22)
	page.add_theme_constant_override("margin_top", 16)
	page.add_theme_constant_override("margin_bottom", 16)
	add_child(page)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	page.add_child(root)
	_build_main_menu(root)

	var header := HBoxContainer.new()
	root.add_child(header)
	var title := Label.new()
	title.text = "말글 스튜디오"
	title.add_theme_font_size_override("font_size", 24)
	header.add_child(title)
	var header_spacer := Control.new()
	header_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(header_spacer)
	_status_label = Label.new()
	_status_label.text = "준비 중"
	_status_label.add_theme_color_override("font_color", Color("aab7cb"))
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_status_label.custom_minimum_size.x = 160
	header.add_child(_status_label)

	var workspace := HBoxContainer.new()
	workspace.size_flags_vertical = Control.SIZE_EXPAND_FILL
	workspace.add_theme_constant_override("separation", 12)
	root.add_child(workspace)

	var editor_column := VBoxContainer.new()
	editor_column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	editor_column.size_flags_stretch_ratio = 1.0
	editor_column.size_flags_vertical = Control.SIZE_EXPAND_FILL
	editor_column.add_theme_constant_override("separation", 10)
	workspace.add_child(editor_column)

	var toolbar := PanelContainer.new()
	editor_column.add_child(toolbar)
	var toolbar_row := HBoxContainer.new()
	toolbar_row.add_theme_constant_override("separation", 6)
	toolbar.add_child(toolbar_row)
	_record_button = _make_icon_button("res://assets/ui/record.svg", "녹음 시작", Vector2(46, 42))
	_record_button.pressed.connect(_toggle_recording)
	toolbar_row.add_child(_record_button)
	_set_record_button_appearance(false)
	_preview_button = Button.new()
	_preview_button.text = "▶"
	_preview_button.tooltip_text = "재생 / 일시정지"
	_preview_button.accessibility_name = "재생 / 일시정지"
	_preview_button.custom_minimum_size = Vector2(42, 42)
	_preview_button.disabled = true
	_preview_button.pressed.connect(_toggle_preview)
	toolbar_row.add_child(_preview_button)
	_pause_button = _make_icon_button("res://assets/ui/pause.svg", "일시정지", Vector2(42, 42))
	_pause_button.disabled = true
	_pause_button.pressed.connect(_toggle_recording_pause)
	toolbar_row.add_child(_pause_button)
	_reset_button = _make_icon_button("res://assets/ui/new_session.svg", "새 작업", Vector2(42, 42))
	_reset_button.disabled = true
	_reset_button.pressed.connect(_reset_session)
	toolbar_row.add_child(_reset_button)
	_save_original_button = _make_icon_button("res://assets/ui/save.svg", "현재 WAV 저장", Vector2(42, 42))
	_save_original_button.disabled = true
	_save_original_button.pressed.connect(_save_current_audio)
	toolbar_row.add_child(_save_original_button)
	var separator := VSeparator.new()
	toolbar_row.add_child(separator)
	_open_audio_button = _make_icon_button("res://assets/ui/folder.svg", "WAV 파일 열기", Vector2(42, 42))
	_open_audio_button.pressed.connect(_open_audio_dialog)
	toolbar_row.add_child(_open_audio_button)
	_file_label = Label.new()
	_file_label.text = "녹음하거나 WAV 파일을 여세요"
	_file_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_file_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_file_label.add_theme_color_override("font_color", Color("aab7cb"))
	toolbar_row.add_child(_file_label)
	var meter_panel := PanelContainer.new()
	meter_panel.size_flags_horizontal = Control.SIZE_SHRINK_END
	toolbar_row.add_child(meter_panel)
	var meter_row := HBoxContainer.new()
	meter_row.add_theme_constant_override("separation", 6)
	meter_panel.add_child(meter_row)
	var meter_icon := Label.new()
	meter_icon.text = "●"
	meter_icon.add_theme_color_override("font_color", Color("54d6a0"))
	meter_icon.tooltip_text = "마이크 입력 레벨"
	meter_row.add_child(meter_icon)
	_input_meter = ProgressBar.new()
	_input_meter.min_value = 0.0
	_input_meter.max_value = 1.0
	_input_meter.show_percentage = false
	_input_meter.custom_minimum_size = Vector2(92, 12)
	_input_meter.add_theme_stylebox_override("background", _make_panel_style(Color("0b1320"), Color("2a374b"), 6, 1))
	var meter_fill := StyleBoxFlat.new()
	meter_fill.bg_color = Color("54d6a0")
	meter_fill.set_corner_radius_all(6)
	_input_meter.add_theme_stylebox_override("fill", meter_fill)
	meter_row.add_child(_input_meter)
	_input_meter_label = Label.new()
	_input_meter_label.text = "대기"
	_input_meter_label.custom_minimum_size.x = 38
	_input_meter_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_input_meter_label.add_theme_color_override("font_color", Color("aab7cb"))
	meter_row.add_child(_input_meter_label)

	var text_panel := PanelContainer.new()
	text_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	text_panel.size_flags_stretch_ratio = 1.0
	editor_column.add_child(text_panel)
	var text_column := VBoxContainer.new()
	text_column.add_theme_constant_override("separation", 8)
	text_panel.add_child(text_column)
	var text_toolbar := HBoxContainer.new()
	text_column.add_child(text_toolbar)
	var text_heading := Label.new()
	text_heading.text = "음성 텍스트 전환"
	text_heading.add_theme_font_size_override("font_size", 18)
	text_toolbar.add_child(text_heading)
	var text_spacer := Control.new()
	text_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_toolbar.add_child(text_spacer)
	_transcribe_button = _make_icon_button("res://assets/ui/transcribe.svg", "음성 다시 인식", Vector2(38, 36))
	_transcribe_button.disabled = true
	_transcribe_button.pressed.connect(_start_transcription)
	text_toolbar.add_child(_transcribe_button)
	_result_edit = TextEdit.new()
	_result_edit.placeholder_text = "변환된 문장이 여기에 표시됩니다."
	_result_edit.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_result_edit.custom_minimum_size.y = 132
	_result_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_result_edit.tooltip_text = "변환된 문장을 수정할 수 있습니다."
	text_column.add_child(_result_edit)
	_waveform_label = Label.new()
	_waveform_label.text = "파형 · WAV 파일을 선택하세요"
	text_column.add_child(_waveform_label)
	_waveform = Control.new()
	_waveform.custom_minimum_size.y = 112
	_waveform.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_waveform.gui_input.connect(_on_waveform_input)
	_waveform.draw.connect(_draw_waveform)
	_waveform.resized.connect(_waveform.queue_redraw)
	text_column.add_child(_waveform)
	var text_actions := HBoxContainer.new()
	text_actions.add_theme_constant_override("separation", 6)
	text_column.add_child(text_actions)
	var action_spacer := Control.new()
	action_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text_actions.add_child(action_spacer)
	_copy_button = _make_icon_button("res://assets/ui/copy.svg", "텍스트 복사", Vector2(38, 36))
	_copy_button.pressed.connect(_copy_result)
	text_actions.add_child(_copy_button)
	_save_button = _make_icon_button("res://assets/ui/text_save.svg", "텍스트 저장", Vector2(38, 36))
	_save_button.pressed.connect(_save_result_dialog)
	text_actions.add_child(_save_button)

	var browser_panel := PanelContainer.new()
	browser_panel.custom_minimum_size.x = 235
	browser_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	workspace.add_child(browser_panel)
	var browser := VBoxContainer.new()
	browser.add_theme_constant_override("separation", 8)
	browser_panel.add_child(browser)
	var browser_header := HBoxContainer.new()
	browser.add_child(browser_header)
	var browser_title := Label.new()
	browser_title.text = "녹음 파일"
	browser_title.add_theme_font_size_override("font_size", 16)
	browser_header.add_child(browser_title)
	var browser_spacer := Control.new()
	browser_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	browser_header.add_child(browser_spacer)
	var folder_button := _make_icon_button("res://assets/ui/folder.svg", "녹음 폴더 선택", Vector2(34, 32))
	folder_button.pressed.connect(_choose_recordings_folder)
	browser_header.add_child(folder_button)
	var refresh_button := _make_icon_button("res://assets/ui/refresh.svg", "목록 새로고침", Vector2(34, 32))
	refresh_button.pressed.connect(_refresh_recordings_list)
	browser_header.add_child(refresh_button)
	_recording_actions_button = MenuButton.new()
	_recording_actions_button.text = "⋯"
	_recording_actions_button.tooltip_text = "선택한 녹음 파일 작업"
	_recording_actions_button.custom_minimum_size = Vector2(34, 32)
	browser_header.add_child(_recording_actions_button)
	var recording_actions_popup := _recording_actions_button.get_popup()
	recording_actions_popup.add_item("이름 변경…", RECORDING_RENAME)
	recording_actions_popup.add_item("삭제…", RECORDING_DELETE)
	recording_actions_popup.id_pressed.connect(_on_recording_actions_pressed)
	recording_actions_popup.about_to_popup.connect(_sync_recording_actions_menu)
	_recordings_folder_label = Label.new()
	_update_recordings_folder_label()
	_recordings_folder_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_recordings_folder_label.add_theme_color_override("font_color", Color("8f9eb4"))
	browser.add_child(_recordings_folder_label)
	_recordings_list = ItemList.new()
	_recordings_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_recordings_list.select_mode = ItemList.SELECT_MULTI
	_recordings_list.multi_selected.connect(_on_recording_multi_selected)
	_recordings_list.gui_input.connect(_on_recordings_input)
	_recordings_list.tooltip_text = "드래그 또는 Shift로 범위 선택 · Delete로 삭제"
	browser.add_child(_recordings_list)
	_recording_selection_label = Label.new()
	_recording_selection_label.text = "드래그로 선택 · Delete로 삭제"
	_recording_selection_label.add_theme_font_size_override("font_size", 12)
	browser.add_child(_recording_selection_label)
	_rename_recording_dialog = ConfirmationDialog.new()
	_rename_recording_dialog.title = "녹음 파일 이름 변경"
	_rename_recording_dialog.dialog_text = "새 파일 이름을 입력하세요. WAV 확장자는 유지됩니다."
	_rename_recording_dialog.min_size = Vector2i(440, 180)
	_rename_recording_edit = LineEdit.new()
	_rename_recording_edit.placeholder_text = "파일 이름"
	_rename_recording_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_rename_recording_dialog.add_child(_rename_recording_edit)
	_rename_recording_dialog.confirmed.connect(_rename_selected_recording)
	add_child(_rename_recording_dialog)
	_delete_recording_dialog = ConfirmationDialog.new()
	_delete_recording_dialog.title = "녹음 파일 삭제"
	_delete_recording_dialog.ok_button_text = "삭제"
	_delete_recording_dialog.cancel_button_text = "취소"
	_delete_recording_dialog.confirmed.connect(_delete_selected_recording)
	add_child(_delete_recording_dialog)

	var voice_panel := PanelContainer.new()
	root.add_child(voice_panel)
	var voice_row := HBoxContainer.new()
	voice_row.add_theme_constant_override("separation", 14)
	voice_panel.add_child(voice_row)
	var voice_title := Label.new()
	voice_title.text = "변조"
	voice_title.add_theme_font_size_override("font_size", 17)
	voice_row.add_child(voice_title)
	var voice_level := VBoxContainer.new()
	voice_level.add_theme_constant_override("separation", 2)
	voice_row.add_child(voice_level)
	var female_label := Label.new()
	female_label.text = "여성 보이스"
	female_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	female_label.add_theme_color_override("font_color", Color("aab7cb"))
	voice_level.add_child(female_label)
	_voice_slider = VSlider.new()
	_voice_slider.min_value = 0.0
	_voice_slider.max_value = 1.0
	_voice_slider.step = 0.01
	_voice_slider.value = 0.5
	_voice_slider.custom_minimum_size = Vector2(30, 74)
	_voice_slider.tooltip_text = "위는 여성 보이스, 아래는 남성 보이스입니다. 재생 또는 저장할 때 적용합니다."
	var vertical_track := StyleBoxFlat.new()
	vertical_track.bg_color = Color("263448")
	vertical_track.set_corner_radius_all(5)
	vertical_track.content_margin_left = 4.0
	vertical_track.content_margin_right = 4.0
	_voice_slider.add_theme_stylebox_override("grabber_area", vertical_track)
	var vertical_active := StyleBoxFlat.new()
	vertical_active.bg_color = Color("3a8ee6")
	vertical_active.set_corner_radius_all(5)
	vertical_active.content_margin_left = 4.0
	vertical_active.content_margin_right = 4.0
	_voice_slider.add_theme_stylebox_override("grabber_area_highlight", vertical_active)
	_voice_slider.value_changed.connect(_on_voice_slider_changed)
	voice_level.add_child(_voice_slider)
	var male_label := Label.new()
	male_label.text = "남성 보이스"
	male_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	male_label.add_theme_color_override("font_color", Color("aab7cb"))
	voice_level.add_child(male_label)
	var voice_spacer := Control.new()
	voice_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	voice_row.add_child(voice_spacer)
	_voice_amount_label = Label.new()
	_voice_amount_label.text = "원본"
	_voice_amount_label.add_theme_color_override("font_color", Color("aab7cb"))
	voice_row.add_child(_voice_amount_label)
	_live_monitor_toggle = CheckButton.new()
	_live_monitor_toggle.text = "내 소리 듣기"
	_live_monitor_toggle.tooltip_text = "녹음 없이 입력 음성을 모니터링합니다. 이어폰을 권장합니다."
	_live_monitor_toggle.toggled.connect(_on_live_monitor_toggled)
	voice_row.add_child(_live_monitor_toggle)
	_save_modulated_button = Button.new()
	_save_modulated_button.text = "변조 WAV 저장"
	_save_modulated_button.tooltip_text = "현재 레버 값으로 바꾼 WAV를 저장합니다."
	_save_modulated_button.disabled = true
	_save_modulated_button.pressed.connect(_save_current_audio)
	voice_row.add_child(_save_modulated_button)

	_file_dialog = FileDialog.new()
	_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.add_filter("*.wav", "PCM WAV 오디오")
	_file_dialog.file_selected.connect(_on_audio_selected)
	add_child(_file_dialog)
	_recordings_folder_dialog = FileDialog.new()
	_recordings_folder_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	_recordings_folder_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_recordings_folder_dialog.dir_selected.connect(_on_recordings_folder_selected)
	add_child(_recordings_folder_dialog)
	_save_dialog = FileDialog.new()
	_save_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_save_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_save_dialog.add_filter("*.txt", "텍스트 파일")
	_save_dialog.file_selected.connect(_on_save_selected)
	add_child(_save_dialog)
	_modulated_save_dialog = FileDialog.new()
	_modulated_save_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_modulated_save_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_modulated_save_dialog.add_filter("*.wav", "WAV 오디오")
	_modulated_save_dialog.file_selected.connect(_on_modulated_save_selected)
	add_child(_modulated_save_dialog)
	_preview_player = AudioStreamPlayer.new()
	add_child(_preview_player)
	_preview_player.finished.connect(func():
		_preview_button.text = "▶"
		_playhead = 0.0
		_waveform.queue_redraw()
	)
	_about_dialog = AcceptDialog.new()
	_about_dialog.title = "정보 및 라이선스"
	_about_dialog.dialog_text = "말글 스튜디오\n개발 시작일: 2026.12.05 (프로젝트 기록 기준)\n배포일: 미배포\n\n제작자: 팻킹\n문의: fatking25@kakao.com\nGitHub: 공개 저장소 미등록\n\n앱 코드·브랜드: © 2026 팻킹. All rights reserved.\n엔진: Godot Engine (MIT License)\n시험용 구성요소의 개별 고지는 LICENSES.md를 확인하세요."
	_about_dialog.min_size = Vector2i(520, 300)
	add_child(_about_dialog)
	_build_usage_dialog()
	_refresh_recordings_list()
	_on_voice_slider_changed(_voice_slider.value)
	_update_action_buttons()


func _build_usage_dialog() -> void:
	_usage_dialog = AcceptDialog.new()
	_usage_dialog.title = "말글 스튜디오 사용법"
	_usage_dialog.ok_button_text = "닫기"
	_usage_dialog.exclusive = true
	add_child(_usage_dialog)
	var tabs := TabContainer.new()
	tabs.custom_minimum_size = Vector2(710, 320)
	_usage_dialog.add_child(tabs)
	_add_usage_tab(tabs, "시작하기", """[b]말한 내용을 글로 남기고 목소리를 바꿔 보세요[/b]

1. 빨간 녹음 버튼을 누르거나 상단 폴더 버튼으로 WAV 파일을 엽니다.
2. 녹음을 끝내면 오른쪽 목록에 녹음이 저장되고, 가운데에 변환된 글이 나타납니다. 불러온 파일은 글 영역 오른쪽 위의 변환 버튼을 누르세요.
3. 글을 고친 뒤 복사하거나 텍스트 파일로 저장합니다. 목소리를 바꾸려면 아래 레버를 움직여 보세요.""")
	_add_usage_tab(tabs, "녹음", """[b]녹음은 Space, 저장은 Esc[/b]

1. 선택한 파일이 없을 때 Space를 누르면 녹음을 시작합니다. 파일이 선택되어 있으면 녹음 버튼을 누르세요.
2. 녹음 중 Space를 누르면 잠시 멈춥니다. 다시 누르면 같은 녹음에 이어서 말할 수 있습니다.
3. Esc를 누르면 녹음을 끝내고 저장합니다. 일시정지 중에도 저장할 수 있습니다.
4. 저장된 원본은 오른쪽 목록에서 확인합니다. 녹음 버튼과 일시정지 버튼으로도 같은 동작을 할 수 있습니다.

입력 막대가 움직이지 않으면 마이크 연결과 Windows 마이크 권한을 확인하세요.""")
	_add_usage_tab(tabs, "텍스트", """[b]녹음하거나 불러온 말소리를 글로 바꾸기[/b]

녹음이 끝나면 글 변환을 자동으로 시작합니다. WAV를 열었다면 Ctrl+Enter 또는 글 영역 오른쪽 위의 변환 버튼을 누르세요.
변환된 문장을 클릭해 띄어쓰기와 맞춤법을 고칠 수 있습니다.
아래 복사 버튼으로 다른 앱에 붙여넣거나, Ctrl+Shift+S로 텍스트를 저장하세요.""")
	_add_usage_tab(tabs, "듣기와 변조", """[b]녹음 확인과 목소리 바꾸기[/b]

오른쪽 목록에서 WAV를 한 번 누르면 파형과 전체 길이를 확인할 수 있습니다. 녹음 버튼 옆 ▶ 또는 Space로 재생합니다. 파형을 클릭하거나 드래그하면 재생 위치를 옮깁니다.
레버를 위로 올리면 여성 보이스, 아래로 내리면 남성 보이스 방향으로 바뀝니다. 가운데는 원본입니다.
레버를 움직인 뒤 ▶로 바뀐 소리를 듣고, 저장 버튼이나 Ctrl+S로 저장할 위치를 고르세요.
‘내 소리 듣기’를 켜면 지금 말하는 목소리를 들을 수 있습니다. 녹음은 별도로 시작하세요. 이어폰을 사용하면 스피커 소리가 마이크로 다시 들어가는 일을 줄일 수 있습니다.""")
	_add_usage_tab(tabs, "파일 관리", """[b]녹음이 저장되는 위치와 파일 정리[/b]

오른쪽 위 폴더 버튼으로 저장 위치를 바꿉니다. 표시된 경로 위에 마우스를 올리면 전체 경로가 보입니다.
파일 하나를 선택하고 ⋯ 메뉴에서 이름을 바꿀 수 있습니다.
여러 파일을 정리하려면 목록에서 위아래로 드래그한 뒤 Delete를 누르세요. 확인창에서 삭제 대상 개수를 확인할 수 있습니다. 삭제한 파일은 앱에서 복구할 수 없습니다.""")
	_add_usage_tab(tabs, "단축키", """[b]녹음과 듣기[/b]
Space   파일 재생 / 일시정지 · 파일이 없으면 녹음 시작 · 녹음 중에는 일시정지 / 재개
Esc   녹음 종료 및 저장
Ctrl+L   내 소리 듣기 켜기 / 끄기
Ctrl+Enter   선택한 음성을 글로 변환

[b]파일과 글 편집[/b]
Ctrl+N   새 작업     Ctrl+O   WAV 열기
Ctrl+S   현재 WAV 저장     Ctrl+Shift+S   텍스트 저장
Delete   파일 목록에서 선택한 파일 삭제
Ctrl+Z / Ctrl+Y   실행 취소 / 다시 실행
Ctrl+A / Ctrl+C   글 전체 선택 / 복사
F1   사용법 열기

위 표는 기본 단축키입니다. 파일 → 설정 → 단축키에서 변경할 수 있습니다. 글 입력칸에서 Space는 띄어쓰기입니다.""")


func _add_usage_tab(tabs: TabContainer, title: String, content: String) -> void:
	var page := RichTextLabel.new()
	page.name = title
	page.bbcode_enabled = true
	page.text = content
	page.add_theme_font_size_override("normal_font_size", 16)
	page.add_theme_font_size_override("bold_font_size", 18)
	page.add_theme_constant_override("line_separation", 6)
	tabs.add_child(page)


func _build_preferences_dialog() -> void:
	_settings_dialog = AcceptDialog.new()
	_settings_dialog.title = "설정"
	_settings_dialog.ok_button_text = "닫기"
	_settings_dialog.exclusive = true
	add_child(_settings_dialog)
	var tabs := TabContainer.new()
	tabs.custom_minimum_size = Vector2(560, 320)
	_settings_dialog.add_child(tabs)
	var general := _settings_page(tabs, "일반")
	var windows := _settings_options(general, "창 크기", ["1000 × 760", "1200 × 900", "1440 × 1080"])
	windows.select(clampi(int(_preferences.get_value("general", "window_size", 0)), 0, WINDOW_SIZES.size() - 1))
	windows.disabled = Engine.is_embedded_in_editor()
	windows.item_selected.connect(func(index: int):
		_apply_window_size(index)
		_store_setting("general", "window_size", index)
	)
	var tray := CheckButton.new()
	tray.text = "창을 닫으면 시스템 트레이로 보내기"
	tray.disabled = not _tray_supported
	tray.button_pressed = bool(_preferences.get_value("general", "close_to_tray", true))
	tray.toggled.connect(func(enabled: bool): _store_setting("general", "close_to_tray", enabled))
	general.add_child(tray)
	var tray_hint := Label.new()
	tray_hint.text = "트레이 아이콘을 누르면 창이 다시 열립니다.\n앱을 끝내려면 파일 → 완전 종료를 선택하세요." if _tray_supported else "트레이 기능은 Windows의 독립 실행 창에서 사용할 수 있습니다."
	general.add_child(tray_hint)
	var folder := Button.new()
	folder.text = "녹음 폴더 변경…"
	folder.pressed.connect(func():
		_settings_dialog.hide()
		_choose_recordings_folder()
	)
	general.add_child(folder)
	var speech := _settings_page(tabs, "음성 인식")
	var speech_label := Label.new()
	speech_label.text = "자주 쓰는 이름이나 단어"
	speech.add_child(speech_label)
	var words := LineEdit.new()
	words.max_length = 160
	words.placeholder_text = "예: 말글 스튜디오, 프로젝트 이름"
	words.text = str(_preferences.get_value("speech", "hotwords", ""))
	var save_words := func(): _store_setting("speech", "hotwords", words.text.strip_edges())
	words.focus_exited.connect(save_words)
	words.text_submitted.connect(func(_value: String): save_words.call())
	_settings_dialog.confirmed.connect(save_words)
	speech.add_child(words)
	var words_hint := Label.new()
	words_hint.text = "쉼표로 구분해서 입력하세요. 다음 변환부터 참고합니다."
	speech.add_child(words_hint)
	var audio := _settings_page(tabs, "음향")
	_add_volume_setting(audio, "내 소리 듣기 음량", "monitor_volume", 75.0)
	_add_volume_setting(audio, "녹음 파일 재생 음량", "playback_volume", 100.0)
	var hint := Label.new()
	hint.text = "두 음량은 듣는 소리에만 적용됩니다."
	audio.add_child(hint)
	var shortcuts := _settings_page(tabs, "단축키")
	_add_shortcut_setting(shortcuts, "녹음 시작 / 일시정지 / 재개", "record", ["Space", "F5"])
	_add_shortcut_setting(shortcuts, "녹음 종료 및 저장", "stop", ["Esc", "F8"])
	_add_shortcut_setting(shortcuts, "음성 텍스트 전환", "transcribe", ["Ctrl+Enter", "F6"])
	_add_shortcut_setting(shortcuts, "내 소리 듣기", "monitor", ["Ctrl+L", "F7"])


func _settings_page(tabs: TabContainer, title: String) -> VBoxContainer:
	var margin := MarginContainer.new()
	margin.name = title
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	tabs.add_child(margin)
	var page := VBoxContainer.new()
	page.add_theme_constant_override("separation", 12)
	margin.add_child(page)
	return page


func _settings_options(page: VBoxContainer, title: String, choices: Array[String]) -> OptionButton:
	var row := HBoxContainer.new()
	page.add_child(row)
	var label := Label.new()
	label.text = title
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(label)
	var options := OptionButton.new()
	for choice in choices:
		options.add_item(choice)
	row.add_child(options)
	return options


func _add_shortcut_setting(page: VBoxContainer, title: String, action: String, choices: Array[String]) -> void:
	var options := _settings_options(page, title, choices)
	options.select(_shortcut_choice(action))
	options.item_selected.connect(func(index: int): _store_setting("shortcuts", action, index))


func _add_volume_setting(page: VBoxContainer, title: String, setting: String, default: float) -> void:
	var label := Label.new()
	page.add_child(label)
	var slider := HSlider.new()
	slider.max_value = 100
	slider.step = 5
	slider.value = clampf(float(_preferences.get_value("audio", setting, default)), 0.0, 100.0)
	label.text = "%s · %d%%" % [title, slider.value]
	page.add_child(slider)
	slider.value_changed.connect(func(value: float):
		label.text = "%s · %d%%" % [title, value]
		if setting == "monitor_volume":
			_monitor_volume = value
			_update_monitor_output()
		else:
			_preview_player.volume_db = _volume_db(value)
		_store_setting("audio", setting, value)
	)


func _volume_db(percent: float) -> float:
	return maxf(-80.0, linear_to_db(clampf(percent, 0.0, 100.0) / 100.0))


func _update_monitor_output() -> void:
	if _live_monitor_bus_index >= 0:
		var audible := _live_monitor_enabled and not _recording_paused
		AudioServer.set_bus_volume_db(_live_monitor_bus_index, _volume_db(_monitor_volume) if audible else -80.0)


func _store_setting(section: String, key: String, value: Variant) -> void:
	_preferences.set_value(section, key, value)
	if _preferences.save(SETTINGS_PATH) != OK:
		_status_label.text = "설정을 저장하지 못했어요."


func _apply_window_size(index: int) -> void:
	var window := get_window()
	var area := DisplayServer.screen_get_usable_rect(window.current_screen)
	var requested: Vector2i = WINDOW_SIZES[index]
	var scale_factor := minf(1.0, minf(float(area.size.x - 32) / requested.x, float(area.size.y - 80) / requested.y))
	if scale_factor <= 0.0:
		return
	window.mode = Window.MODE_WINDOWED
	window.size = Vector2i(Vector2(requested) * scale_factor)
	window.position = area.position + (area.size - window.size) / 2


func _on_close_requested() -> void:
	if _recording:
		_status_label.text = "녹음을 끝내고 저장한 뒤 창을 닫아 주세요."
		return
	if _tray_supported and bool(_preferences.get_value("general", "close_to_tray", true)):
		if _tray_id == DisplayServer.INVALID_INDICATOR_ID:
			_tray_id = DisplayServer.create_status_indicator(preload("res://assets/branding/patking_mark.svg"), "말글 스튜디오 열기", _restore_from_tray)
		if _tray_id != DisplayServer.INVALID_INDICATOR_ID:
			_live_monitor_toggle.button_pressed = false
			_preview_player.stop()
			get_window().mode = Window.MODE_MINIMIZED
			return
	_quit_application()


func _restore_from_tray(_button: int, _position: Vector2i) -> void:
	if _tray_id == DisplayServer.INVALID_INDICATOR_ID:
		return
	get_window().mode = Window.MODE_WINDOWED
	get_window().grab_focus()
	_clear_tray_indicator()


func _clear_tray_indicator() -> void:
	if _tray_id == DisplayServer.INVALID_INDICATOR_ID:
		return
	DisplayServer.delete_status_indicator(_tray_id)
	_tray_id = DisplayServer.INVALID_INDICATOR_ID


func _quit_application() -> void:
	if _recording:
		_status_label.text = "녹음을 끝내고 저장한 뒤 종료해 주세요."
		return
	get_tree().quit()


func _shortcut_choice(action: String) -> int:
	return clampi(int(_preferences.get_value("shortcuts", action, 0)), 0, 1)


func _matches_shortcut(event: InputEventKey, action: String, default_ctrl: bool = false) -> bool:
	var choice := _shortcut_choice(action)
	return event.keycode == SHORTCUT_OPTIONS[action][choice] and event.ctrl_pressed == (default_ctrl and choice == 0)


func _input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or _record_button == null:
		return
	for window in find_children("*", "Window", true, false):
		if window.visible:
			return
	if event.alt_pressed or event.meta_pressed or event.shift_pressed:
		return
	var focus := get_viewport().gui_get_focus_owner()
	if _matches_shortcut(event, "record"):
		if event.keycode == KEY_SPACE and (focus is TextEdit or focus is LineEdit):
			return
		get_viewport().set_input_as_handled()
		if not event.echo:
			if _recording:
				_toggle_recording_pause()
			elif not _selected_audio_path.is_empty():
				if _recordings_list.get_selected_items().size() <= 1:
					_toggle_preview()
			elif _recordings_list.get_selected_items().is_empty() and not _record_button.disabled:
				_toggle_recording()
	elif _matches_shortcut(event, "stop") and _recording:
		get_viewport().set_input_as_handled()
		if not event.echo:
			_finish_recording()
	elif _matches_shortcut(event, "transcribe", true) and not _transcribe_button.disabled:
		get_viewport().set_input_as_handled()
		if not event.echo:
			_start_transcription()
	elif _matches_shortcut(event, "monitor", true) and not _live_monitor_toggle.disabled:
		get_viewport().set_input_as_handled()
		if not event.echo:
			_live_monitor_toggle.button_pressed = not _live_monitor_enabled


func _build_main_menu(root: VBoxContainer) -> void:
	var menu_row := HBoxContainer.new()
	menu_row.add_theme_constant_override("separation", 2)
	root.add_child(menu_row)

	var file_button := MenuButton.new()
	file_button.text = "파일"
	file_button.flat = true
	menu_row.add_child(file_button)
	var file_popup := file_button.get_popup()
	file_popup.add_item("새 작업", MENU_NEW_SESSION, (KEY_MASK_CTRL | KEY_N) as Key)
	file_popup.add_item("WAV 열기…", MENU_OPEN_AUDIO, (KEY_MASK_CTRL | KEY_O) as Key)
	file_popup.add_separator()
	file_popup.add_item("현재 WAV 저장", MENU_SAVE_AUDIO, (KEY_MASK_CTRL | KEY_S) as Key)
	file_popup.add_item("텍스트 TXT 저장…", MENU_SAVE_TEXT, (KEY_MASK_CTRL | KEY_MASK_SHIFT | KEY_S) as Key)
	file_popup.add_separator()
	file_popup.add_item("설정…", MENU_PREFERENCES)
	file_popup.add_item("완전 종료", MENU_QUIT)
	file_popup.id_pressed.connect(_on_file_menu_pressed)

	var edit_button := MenuButton.new()
	edit_button.text = "편집"
	edit_button.flat = true
	menu_row.add_child(edit_button)
	var edit_popup := edit_button.get_popup()
	edit_popup.add_item("실행 취소", MENU_UNDO, (KEY_MASK_CTRL | KEY_Z) as Key)
	edit_popup.add_item("다시 실행", MENU_REDO, (KEY_MASK_CTRL | KEY_Y) as Key)
	edit_popup.add_separator()
	edit_popup.add_item("전체 선택", MENU_SELECT_ALL, (KEY_MASK_CTRL | KEY_A) as Key)
	edit_popup.add_item("텍스트 복사", MENU_COPY_TEXT, (KEY_MASK_CTRL | KEY_C) as Key)
	edit_popup.id_pressed.connect(_on_edit_menu_pressed)

	var settings_button := MenuButton.new()
	settings_button.text = "설정"
	settings_button.flat = true
	menu_row.add_child(settings_button)
	var settings_popup := settings_button.get_popup()
	settings_popup.add_item("녹음 폴더 선택…", MENU_RECORDINGS_FOLDER)
	settings_popup.add_check_item("내 소리 듣기", MENU_LIVE_MONITOR)
	settings_popup.id_pressed.connect(_on_settings_menu_pressed)
	settings_popup.about_to_popup.connect(_sync_settings_menu)
	_live_menu_popup = settings_popup

	var help_button := MenuButton.new()
	help_button.text = "도움말"
	help_button.flat = true
	menu_row.add_child(help_button)
	var help_popup := help_button.get_popup()
	help_popup.add_item("사용법 및 단축키", MENU_USAGE, KEY_F1)
	help_popup.add_item("제작자 및 라이선스 정보", MENU_ABOUT)
	help_popup.id_pressed.connect(_on_help_menu_pressed)


func _on_file_menu_pressed(item_id: int) -> void:
	match item_id:
		MENU_NEW_SESSION:
			_reset_session()
		MENU_OPEN_AUDIO:
			_open_audio_dialog()
		MENU_SAVE_AUDIO:
			_save_current_audio()
		MENU_SAVE_TEXT:
			_save_result_dialog()
		MENU_PREFERENCES:
			_settings_dialog.popup_centered()
		MENU_QUIT:
			_quit_application()


func _on_edit_menu_pressed(item_id: int) -> void:
	match item_id:
		MENU_UNDO:
			_result_edit.undo()
		MENU_REDO:
			_result_edit.redo()
		MENU_SELECT_ALL:
			_result_edit.grab_focus()
			_result_edit.select_all()
		MENU_COPY_TEXT:
			_copy_result()


func _on_settings_menu_pressed(item_id: int) -> void:
	match item_id:
		MENU_RECORDINGS_FOLDER:
			_choose_recordings_folder()
		MENU_LIVE_MONITOR:
			_live_monitor_toggle.button_pressed = not _live_monitor_enabled
			_on_live_monitor_toggled(_live_monitor_toggle.button_pressed)
			_sync_settings_menu()


func _sync_settings_menu() -> void:
	if _live_menu_popup == null:
		return
	var item_index := _live_menu_popup.get_item_index(MENU_LIVE_MONITOR)
	if item_index >= 0:
		_live_menu_popup.set_item_checked(item_index, _live_monitor_enabled)


func _on_help_menu_pressed(item_id: int) -> void:
	match item_id:
		MENU_USAGE:
			_usage_dialog.popup_centered()
		MENU_ABOUT:
			_show_about_dialog()


func _make_icon_button(icon_path: String, hint: String, button_size: Vector2) -> Button:
	var button := Button.new()
	button.custom_minimum_size = button_size
	button.tooltip_text = hint
	button.accessibility_name = hint
	button.icon = load(icon_path)
	button.expand_icon = true
	return button


func _show_about_dialog() -> void:
	_about_dialog.popup_centered()


func _choose_recordings_folder() -> void:
	_recordings_folder_dialog.current_dir = _recordings_folder
	_recordings_folder_dialog.popup_centered_ratio(0.7)


func _on_recordings_folder_selected(path: String) -> void:
	_recordings_folder = path
	_selected_recording_path = ""
	_store_setting("audio", "recordings_folder", path)
	_update_recordings_folder_label()
	_refresh_recordings_list()
	_status_label.text = "녹음 폴더를 변경했어요."


func _update_recordings_folder_label() -> void:
	if _recordings_folder_label == null:
		return
	var normalized_path := _recordings_folder.replace("\\", "/").trim_suffix("/")
	var path_parts := normalized_path.split("/", false)
	if path_parts.size() > 3:
		var last_parts := path_parts.slice(path_parts.size() - 2, path_parts.size())
		_recordings_folder_label.text = "%s/…/%s" % [path_parts[0], "/".join(last_parts)]
	else:
		_recordings_folder_label.text = normalized_path
	_recordings_folder_label.tooltip_text = "전체 경로: %s" % _recordings_folder
	_recordings_folder_label.accessibility_name = "녹음 폴더 경로: %s" % _recordings_folder


func _load_recordings_folder() -> String:
	var preferences := ConfigFile.new()
	if preferences.load("user://preferences.cfg") == OK:
		var saved_path := str(preferences.get_value("audio", "recordings_folder", ""))
		if not saved_path.is_empty() and DirAccess.dir_exists_absolute(saved_path):
			return saved_path
	return ProjectSettings.globalize_path(DEFAULT_RECORDINGS_PATH)


func _refresh_recordings_list() -> void:
	if _recordings_list == null:
		return
	_recordings_list.clear()
	var directory := DirAccess.open(_recordings_folder)
	if directory == null:
		DirAccess.make_dir_recursive_absolute(_recordings_folder)
		_selected_recording_path = ""
		_sync_recording_actions_menu()
		return
	var wav_paths := PackedStringArray()
	directory.list_dir_begin()
	var filename := directory.get_next()
	while not filename.is_empty():
		if not directory.current_is_dir() and filename.to_lower().ends_with(".wav"):
			wav_paths.append(filename)
		filename = directory.get_next()
	directory.list_dir_end()
	wav_paths.sort()
	wav_paths.reverse()
	var selected_index := -1
	for path in wav_paths:
		_recordings_list.add_item(path.get_basename())
		_recordings_list.set_item_metadata(_recordings_list.item_count - 1, _recordings_folder.path_join(path))
		if str(_recordings_list.get_item_metadata(_recordings_list.item_count - 1)) == _selected_recording_path:
			selected_index = _recordings_list.item_count - 1
	if selected_index >= 0:
		_recordings_list.select(selected_index)
	else:
		_selected_recording_path = ""
	_sync_recording_actions_menu()


func _on_recordings_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_DELETE:
		_request_recording_delete()
		_recordings_list.accept_event()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if not event.pressed and _drag_active:
			_recordings_list.accept_event()
		_drag_start = _recordings_list.get_item_at_position(event.position, true) if event.pressed and not event.ctrl_pressed and not event.shift_pressed else -1
		_drag_active = false
	elif event is InputEventMouseMotion and _drag_start >= 0 and (event.button_mask & MOUSE_BUTTON_MASK_LEFT):
		var end := _recordings_list.get_item_at_position(event.position, false)
		if end >= 0 and (end != _drag_start or _drag_active):
			_drag_active = true
			_recordings_list.deselect_all()
			for index in range(mini(_drag_start, end), maxi(_drag_start, end) + 1):
				_recordings_list.select(index, false)
			_sync_recording_actions_menu()
			_recordings_list.accept_event()


func _on_recording_multi_selected(index: int, selected: bool) -> void:
	if selected and _recordings_list.get_selected_items().size() == 1:
		_on_recording_list_selected(index)
	_sync_recording_actions_menu()


func _show_waveform(path: String) -> void:
	_waveform_peaks.clear()
	_playhead = 0.0
	_wave_duration = 0.0
	_waveform_label.text = "파형 · WAV 파일을 선택하세요"
	_waveform.queue_redraw()
	if path.is_empty():
		return
	var wav := AudioStreamWAV.load_from_file(path)
	if wav == null:
		_waveform_label.text = "파형을 열 수 없어요"
		return
	_wave_duration = wav.get_length()
	_waveform_label.text = "파형  ·  0:00 — %s  ·  %.2f초" % [_format_duration(wav.get_length()), wav.get_length()]
	if wav.format != AudioStreamWAV.FORMAT_16_BITS and wav.format != AudioStreamWAV.FORMAT_8_BITS:
		_waveform_label.text += "  ·  PCM 파형 미지원"
		return
	var data := wav.data
	var bytes := 2 if wav.format == AudioStreamWAV.FORMAT_16_BITS else 1
	var channels := 2 if wav.stereo else 1
	var stride := bytes * channels
	var frames := floori(float(data.size()) / stride)
	var bins := mini(frames, 420)
	for bin in range(bins):
		var start := floori(float(bin) * frames / bins)
		var end := floori(float(bin + 1) * frames / bins)
		var peak := Vector2.ZERO
		for frame in range(start, end, maxi(1, ceili(float(end - start) / 256.0))):
			for channel in range(channels):
				var offset := frame * stride + channel * bytes
				var value := data.decode_s16(offset) / 32768.0 if bytes == 2 else data.decode_s8(offset) / 128.0
				peak.x = minf(peak.x, value)
				peak.y = maxf(peak.y, value)
		_waveform_peaks.append(peak)


func _on_waveform_input(event: InputEvent) -> void:
	if _wave_duration <= 0.0 or _waveform.size.x <= 0.0 or _recording:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_wave_drag = event.pressed
		if not _wave_drag:
			return
	elif not (event is InputEventMouseMotion and _wave_drag and (event.button_mask & MOUSE_BUTTON_MASK_LEFT)):
		return
	_playhead = clampf(event.position.x / _waveform.size.x, 0.0, 1.0) * _wave_duration
	if _preview_player.playing:
		_preview_player.seek(minf(_playhead, maxf(0.0, _preview_player.stream.get_length() - 0.01)))
	_waveform.queue_redraw()


func _draw_waveform() -> void:
	var extent := _waveform.size
	_waveform.draw_rect(Rect2(Vector2.ZERO, extent), Color("0d1522"))
	var middle := (extent.y - 22) / 2.0
	_waveform.draw_line(Vector2(0, middle), Vector2(extent.x, middle), Color("33465e"))
	if _wave_duration <= 0.0:
		return
	var font := _waveform.get_theme_default_font()
	var step := maxf(1.0, ceilf(_wave_duration / maxf(2.0, extent.x / 90.0)))
	for tick in range(floori(_wave_duration / step) + 1):
		var second := tick * step
		var x := extent.x * second / _wave_duration
		_waveform.draw_line(Vector2(x, 0), Vector2(x, extent.y - 17), Color("33465e"))
		_waveform.draw_string(font, Vector2(minf(x + 3, extent.x - 44), extent.y - 4), "%.0f초" % second, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color("b7c8df"))
	for index in range(_waveform_peaks.size()):
		var x := (index + 0.5) * extent.x / _waveform_peaks.size()
		var peak := _waveform_peaks[index]
		_waveform.draw_line(Vector2(x, middle - peak.y * (middle - 3)), Vector2(x, middle - peak.x * (middle - 3)), Color("65dceb"), maxf(1.0, extent.x / _waveform_peaks.size()))
	var cursor := clampf(_playhead / _wave_duration * extent.x, 1.0, extent.x - 1.0)
	_waveform.draw_line(Vector2(cursor, 0), Vector2(cursor, extent.y - 20), Color("ffcb72"), 2.0)
	_waveform_label.text = "파형  ·  %.2f초 / %.2f초" % [_playhead, _wave_duration]


func _on_recording_list_selected(index: int) -> void:
	if _recording or _worker.is_started():
		return
	var path := str(_recordings_list.get_item_metadata(index))
	_on_audio_selected(path)
	_selected_recording_path = path
	_sync_recording_actions_menu()


func _sync_recording_actions_menu() -> void:
	if _recording_actions_button == null:
		return
	var popup := _recording_actions_button.get_popup()
	var count := _recordings_list.get_selected_items().size()
	_recording_selection_label.text = "%d개 선택 · Delete로 삭제" % count if count else "드래그로 선택 · Delete로 삭제"
	var rename_index := popup.get_item_index(RECORDING_RENAME)
	var delete_index := popup.get_item_index(RECORDING_DELETE)
	if rename_index >= 0:
		popup.set_item_disabled(rename_index, count != 1)
	if delete_index >= 0:
		popup.set_item_disabled(delete_index, count == 0)


func _on_recording_actions_pressed(action_id: int) -> void:
	if action_id == RECORDING_DELETE:
		_request_recording_delete()
		return
	var selected := _recordings_list.get_selected_items()
	if action_id == RECORDING_RENAME and selected.size() == 1:
		_selected_recording_path = str(_recordings_list.get_item_metadata(selected[0]))
		_rename_recording_edit.text = _selected_recording_path.get_file().get_basename()
		_rename_recording_dialog.popup_centered()
		_rename_recording_edit.grab_focus()
		_rename_recording_edit.select_all()


func _request_recording_delete() -> void:
	if _recording or _worker.is_started() or _speech_request_busy:
		return
	_delete_paths.clear()
	for index in _recordings_list.get_selected_items():
		_delete_paths.append(str(_recordings_list.get_item_metadata(index)))
	if _delete_paths.is_empty():
		return
	var target := _delete_paths[0].get_file() if _delete_paths.size() == 1 else "선택한 WAV %d개" % _delete_paths.size()
	_delete_recording_dialog.dialog_text = "삭제 대상: %s\n삭제 후 복구할 수 없습니다." % target
	_delete_recording_dialog.popup_centered()


func _rename_selected_recording() -> void:
	var new_stem := _rename_recording_edit.text.strip_edges()
	if new_stem.is_empty():
		_status_label.text = "파일 이름을 입력하세요."
		return
	if new_stem.ends_with(".%s" % _selected_recording_path.get_extension()):
		new_stem = new_stem.trim_suffix(".%s" % _selected_recording_path.get_extension())
	var invalid_windows_filename_chars := ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"]
	for invalid_character in invalid_windows_filename_chars:
		if new_stem.contains(invalid_character):
			_status_label.text = "파일 이름에 사용할 수 없는 문자가 있어요."
			return
	var old_path := _selected_recording_path
	if old_path.get_extension().to_lower() != "wav" or old_path.get_base_dir() != _recordings_folder:
		_status_label.text = "녹음 폴더의 WAV 파일만 변경할 수 있어요."
		return
	var extension := old_path.get_extension()
	var new_path := old_path.get_base_dir().path_join("%s.%s" % [new_stem, extension])
	if new_path == old_path:
		return
	if FileAccess.file_exists(new_path):
		_status_label.text = "같은 이름의 파일이 이미 있어요."
		return
	var rename_error := DirAccess.rename_absolute(old_path, new_path)
	if rename_error != OK:
		_status_label.text = "파일 이름을 바꾸지 못했어요."
		return
	if _selected_audio_path == old_path:
		_selected_audio_path = new_path
		_file_label.text = new_path.get_file()
	if _modulation_result_path == old_path:
		_modulation_result_path = new_path
	_selected_recording_path = new_path
	_refresh_recordings_list()
	_status_label.text = "파일 이름을 바꿨어요."


func _delete_selected_recording() -> void:
	var deleted := 0
	var requested := _delete_paths.size()
	for path in _delete_paths:
		if DirAccess.remove_absolute(path) != OK:
			continue
		deleted += 1
		if _selected_audio_path == path:
			_selected_audio_path = ""
			_file_label.text = "녹음하거나 WAV 파일을 여세요"
			_clear_modulation_result()
		if _modulation_result_path == path:
			_clear_modulation_result()
		if _selected_recording_path == path:
			_selected_recording_path = ""
			_show_waveform(_selected_audio_path)
	_delete_paths.clear()
	_refresh_recordings_list()
	_update_action_buttons()
	_status_label.text = "삭제 %d개 · 실패 %d개" % [deleted, requested - deleted]


func _save_original_recording() -> void:
	if _selected_audio_path.is_empty():
		return
	var source_path := _selected_audio_path
	var destination_name := source_path.get_file()
	var destination_path := _recordings_folder.path_join(destination_name)
	var copy_index := 1
	while FileAccess.file_exists(destination_path):
		destination_path = _recordings_folder.path_join("%s_%d.%s" % [destination_name.get_basename(), copy_index, destination_name.get_extension()])
		copy_index += 1
	if source_path.begins_with(_recordings_folder):
		_status_label.text = "원본 파일은 녹음 폴더에 저장되어 있어요."
		return
	var data := FileAccess.get_file_as_bytes(source_path)
	if data.is_empty():
		_status_label.text = "원본 WAV를 읽지 못했어요."
		return
	var output := FileAccess.open(destination_path, FileAccess.WRITE)
	if output == null:
		_status_label.text = "녹음 폴더에 저장하지 못했어요."
		return
	output.store_buffer(data)
	output.close()
	_selected_audio_path = destination_path
	_file_label.text = destination_path.get_file()
	_refresh_recordings_list()
	_status_label.text = "원본 WAV를 저장했어요."


func _save_recording_to_folder(recording: AudioStreamWAV, suffix: String) -> String:
	var error := DirAccess.make_dir_recursive_absolute(_recordings_folder)
	if error != OK and error != ERR_ALREADY_EXISTS:
		return ""
	var stamp := Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	var path := _recordings_folder.path_join("%s_%s.wav" % [stamp, suffix])
	var copy_index := 2
	while FileAccess.file_exists(path):
		path = _recordings_folder.path_join("%s_%02d_%s.wav" % [stamp, copy_index, suffix])
		copy_index += 1
	if recording.save_to_wav(path) != OK:
		return ""
	return path

func _apply_ui_theme() -> void:
	# Keep a restrained dark palette while giving each control clear hover and focus states.
	var app_theme := Theme.new()
	app_theme.set_color("font_color", "Label", Color("edf2fa"))
	app_theme.set_color("font_color", "Button", Color("edf2fa"))
	app_theme.set_color("font_hover_color", "Button", Color("ffffff"))
	app_theme.set_color("font_pressed_color", "Button", Color("ffffff"))
	app_theme.set_color("font_disabled_color", "Button", Color("a0adbf"))
	app_theme.set_color("font_color", "TextEdit", Color("e6edf7"))
	app_theme.set_color("font_placeholder_color", "TextEdit", Color("718097"))
	app_theme.set_color("caret_color", "TextEdit", Color("65b6ff"))
	app_theme.set_color("selection_color", "TextEdit", Color("385b84"))
	app_theme.set_font_size("font_size", "Label", 15)
	app_theme.set_font_size("font_size", "Button", 14)
	app_theme.set_font_size("font_size", "TextEdit", 15)
	app_theme.set_constant("h_separation", "VBoxContainer", 10)
	app_theme.set_constant("v_separation", "VBoxContainer", 10)
	app_theme.set_constant("h_separation", "HBoxContainer", 10)
	app_theme.set_constant("v_separation", "HBoxContainer", 10)
	app_theme.set_stylebox("panel", "PanelContainer", _make_panel_style(Color("151d2a"), Color("29374a"), 12, 1))
	app_theme.set_stylebox("normal", "Button", _make_panel_style(Color("202b3a"), Color("35445a"), 8, 1))
	app_theme.set_stylebox("hover", "Button", _make_panel_style(Color("2b394b"), Color("5c83b1"), 8, 1))
	app_theme.set_stylebox("pressed", "Button", _make_panel_style(Color("172337"), Color("65b6ff"), 8, 1))
	app_theme.set_stylebox("disabled", "Button", _make_panel_style(Color("202a37"), Color("3a485b"), 8, 1))
	app_theme.set_stylebox("focus", "Button", _make_panel_style(Color("202b3a"), Color("65b6ff"), 8, 2))
	app_theme.set_stylebox("normal", "TextEdit", _make_panel_style(Color("101722"), Color("35445a"), 9, 1))
	app_theme.set_stylebox("focus", "TextEdit", _make_panel_style(Color("101722"), Color("65b6ff"), 9, 1))
	theme = app_theme


func _make_panel_style(fill: Color, border: Color, radius: int, border_width: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = fill
	style.border_color = border
	style.set_border_width_all(border_width)
	style.set_corner_radius_all(radius)
	style.content_margin_left = 12.0
	style.content_margin_right = 12.0
	style.content_margin_top = 10.0
	style.content_margin_bottom = 10.0
	return style


func _set_record_button_appearance(is_recording: bool) -> void:
	var fill := Color("b9364d") if is_recording else Color("c8465c")
	var hover := Color("d94b63") if is_recording else Color("df586d")
	var border := Color("ff8794") if is_recording else Color("ff9aa4")
	_record_button.add_theme_stylebox_override("normal", _make_panel_style(fill, border, 9, 1))
	_record_button.add_theme_stylebox_override("hover", _make_panel_style(hover, Color("ffd0d5"), 9, 1))
	_record_button.add_theme_stylebox_override("pressed", _make_panel_style(Color("96283a"), Color("ffb0b8"), 9, 1))
	_record_button.add_theme_stylebox_override("focus", _make_panel_style(fill, Color("ffffff"), 9, 2))


func _begin_enrollment() -> void:
	if not _speech_model_ready or _recording or _speech_request_busy:
		return
	_enrolling_next = true
	var sample_id := _sample_kind.get_item_id(_sample_kind.selected)
	var phrase := "안녕하세요" if sample_id == 0 else "평소 다른 말"
	_status_label.text = "다음 녹음에서 %s라고 말한 뒤 녹음을 정지하세요. 음성은 이 PC에만 저장됩니다." % phrase
	_file_label.text = "학습 샘플 녹음 대기"
	_record_button.grab_focus()


func _format_duration(seconds: float) -> String:
	var total := int(seconds)
	var minutes: int = floori(float(total) / 60.0)
	return "%02d:%02d" % [minutes, total % 60]


func _toggle_recording_pause() -> void:
	if not _recording or _enrolling_next:
		return
	if not _recording_paused:
		_drain_microphone_capture()
		_recording_paused = true
		AudioServer.set_bus_volume_db(_live_monitor_bus_index, -80.0)
		_pause_button.text = ""
		_pause_button.icon = load("res://assets/ui/resume.svg")
		_pause_button.tooltip_text = "녹음을 이어갑니다."
		_status_label.text = "일시정지 · %s" % _format_duration(_recorded_seconds)
	else:
		_capture_effect.clear_buffer()
		_recording_paused = false
		_update_monitor_output()
		_pause_button.text = ""
		_pause_button.icon = load("res://assets/ui/pause.svg")
		_pause_button.tooltip_text = "녹음을 잠시 멈춥니다."
		_status_label.text = "녹음 중 · %s" % _format_duration(_recorded_seconds)


func _reset_session() -> void:
	_recording_session += 1
	_recording = false
	_recording_paused = false
	_input_meter.value = 0.0
	_input_meter_label.text = "대기"
	_enrolling_next = false
	_record_seconds = 0.0
	_recorded_seconds = 0.0
	_recorded_frames.clear()
	_live_frames.clear()
	_live_last_chunk_end = 0
	_last_live_match_end = 0
	_last_live_match_chunk_end = 0
	_live_transcript = ""
	_selected_audio_path = ""
	_pending_final_transcription = false
	if _speech_request_busy and _speech_request_kind != "train":
		_speech_request_busy = false
	_capture_effect.clear_buffer()
	_update_monitor_output()
	if not _live_monitor_enabled and _microphone_player.is_playing():
		_microphone_player.stop()
	_record_button.text = ""
	_record_button.icon = load("res://assets/ui/record.svg")
	_record_button.tooltip_text = "녹음 시작"
	_pause_button.text = ""
	_pause_button.icon = load("res://assets/ui/pause.svg")
	_pause_button.tooltip_text = "녹음을 잠시 멈춥니다."
	_selected_recording_path = ""
	_recordings_list.deselect_all()
	_sync_recording_actions_menu()
	_show_waveform("")
	_file_label.text = "입력 음성 없음"
	_result_edit.text = ""
	_clear_modulation_result()
	_update_action_buttons()
	_pause_button.disabled = true
	_reset_button.disabled = true
	_status_label.text = "새 녹음을 시작할 수 있어요."


func _on_voice_slider_changed(value: float) -> void:
	_modulation_amount = value
	var settings := _get_modulation_settings(value)
	_update_live_pitch()
	_update_live_tone(settings)
	_voice_amount_label.text = "원본" if is_equal_approx(value, 0.5) else "남성 보이스" if value < 0.5 else "여성 보이스"
	if not _recording and not _selected_audio_path.is_empty():
		_preview_player.stop()
		_preview_button.text = "▶"
		_update_action_buttons()


func _update_live_pitch() -> void:
	if _live_pitch_effect == null:
		return
	var settings := _get_modulation_settings(_modulation_amount)
	_live_pitch_target = pow(2.0, float(settings["semitones"]) / 12.0)


func _update_live_tone(_settings: Dictionary) -> void:
	if _live_tone_eq == null:
		return
	var direction := 1.0 if _modulation_amount > 0.5 else -1.0
	var strength := absf(_modulation_amount - 0.5) * 2.0
	# Broad spectral balance is a light tone cue, not a formant shifter.
	_live_eq_targets[1] = -0.6 * direction * strength
	_live_eq_targets[2] = -0.4 * direction * strength
	_live_eq_targets[4] = 0.6 * direction * strength
	_live_eq_targets[5] = 0.3 * direction * strength


func _smooth_live_effects(delta: float) -> void:
	# Ease knob changes over 50 ms to avoid abrupt pitch/EQ parameter jumps.
	var blend := 1.0 - exp(-delta / 0.05)
	if _live_pitch_effect != null:
		_live_pitch_effect.pitch_scale = lerpf(_live_pitch_effect.pitch_scale, _live_pitch_target, blend)
	if _live_tone_eq != null:
		for band in _live_eq_targets.size():
			var current := _live_tone_eq.get_band_gain_db(band)
			var next_gain := lerpf(current, _live_eq_targets[band], blend)
			if absf(next_gain - current) > 0.01:
				_live_tone_eq.set_band_gain_db(band, next_gain)


func _on_live_monitor_toggled(enabled: bool) -> void:
	_live_monitor_enabled = enabled
	if _microphone_player != null:
		if enabled or _recording:
			if not _microphone_player.is_playing():
				_microphone_player.play()
		elif _microphone_player.is_playing():
			_microphone_player.stop()
	_update_monitor_output()
	if enabled:
		_status_label.text = "내 소리 듣기 켜짐 · 이어폰 권장"
	else:
		_status_label.text = "내 소리 듣기 꺼짐"
	_sync_settings_menu()


func _get_modulation_settings(value: float) -> Dictionary:
	var slider_value := clampf(value, 0.0, 1.0)
	var strength: float
	var semitones: float
	var formant_scale: float
	var tilt_db_per_octave := 0.0
	if slider_value < 0.5:
		strength = (0.5 - slider_value) * 2.0
		semitones = lerpf(0.0, -5.0, strength)
		formant_scale = lerpf(1.0, 0.90, strength)
		tilt_db_per_octave = lerpf(0.0, 0.8, strength)
	else:
		strength = (slider_value - 0.5) * 2.0
		semitones = lerpf(0.0, 5.0, strength)
		formant_scale = lerpf(1.0, 1.12, strength)
		tilt_db_per_octave = lerpf(0.0, -0.8, strength)
	return {
		"semitones": semitones,
		"formant_scale": formant_scale,
		"tilt_db_per_octave": tilt_db_per_octave,
	}


func _train_keyword_model() -> void:
	if not _speech_model_ready or _speech_request_busy:
		return
	_write_speech_request("", "train")


func _count_samples(sample_class: String) -> int:
	var folder := ProjectSettings.globalize_path(KEYWORD_SAMPLES_PATH.path_join(sample_class))
	var directory := DirAccess.open(folder)
	if directory == null:
		return 0
	var count := 0
	directory.list_dir_begin()
	var entry := directory.get_next()
	while not entry.is_empty():
		if not directory.current_is_dir() and entry.to_lower().ends_with(".wav"):
			count += 1
		entry = directory.get_next()
	directory.list_dir_end()
	return count


func _refresh_sample_counts() -> void:
	if _sample_count_label == null:
		return
	_sample_count_label.text = "안녕하세요 %d/3 · 다른 말 %d/3" % [
		_count_samples("target"), _count_samples("other"),
	]
	if _train_button != null:
		_train_button.disabled = not _speech_model_ready or _speech_request_busy or _count_samples("target") < 3 or _count_samples("other") < 3
	if _transcribe_button != null:
		_transcribe_button.disabled = not _speech_model_ready or _selected_audio_path.is_empty() or _speech_request_busy or _recording


func _save_enrollment_recording(recording: AudioStreamWAV) -> bool:
	var sample_class := "target" if _sample_kind.get_item_id(_sample_kind.selected) == 0 else "other"
	var class_path := ProjectSettings.globalize_path(KEYWORD_SAMPLES_PATH.path_join(sample_class))
	var make_error := DirAccess.make_dir_recursive_absolute(class_path)
	if make_error != OK and make_error != ERR_ALREADY_EXISTS:
		_status_label.text = "학습 샘플 폴더를 만들지 못했습니다."
		return false
	var sample_index := _count_samples(sample_class) + 1
	var filename := "%s_%03d.wav" % [sample_class, sample_index]
	var save_error := recording.save_to_wav(class_path.path_join(filename))
	if save_error != OK:
		_status_label.text = "학습 녹음을 저장하지 못했습니다. 오류 코드: %d" % save_error
		return false
	return true


func _setup_microphone_capture() -> void:
	# Keep a raw capture bus for transcription and a separate pitch-shifted monitor bus.
	_live_monitor_bus_index = AudioServer.get_bus_count()
	AudioServer.add_bus(_live_monitor_bus_index)
	AudioServer.set_bus_name(_live_monitor_bus_index, "Voice Monitor")
	AudioServer.set_bus_send(_live_monitor_bus_index, "Master")
	AudioServer.set_bus_volume_db(_live_monitor_bus_index, -80.0)
	_live_pitch_effect = AudioEffectPitchShift.new()
	_live_pitch_effect.fft_size = AudioEffectPitchShift.FFT_SIZE_1024
	_live_pitch_effect.oversampling = 4
	AudioServer.add_bus_effect(_live_monitor_bus_index, _live_pitch_effect)
	_live_tone_eq = AudioEffectEQ6.new()
	AudioServer.add_bus_effect(_live_monitor_bus_index, _live_tone_eq)
	var capture_bus_index := AudioServer.get_bus_count()
	AudioServer.add_bus(capture_bus_index)
	AudioServer.set_bus_name(capture_bus_index, "Microphone Capture")
	AudioServer.set_bus_send(capture_bus_index, "Voice Monitor")
	AudioServer.set_bus_volume_db(capture_bus_index, 0.0)
	_capture_effect = AudioEffectCapture.new()
	_capture_effect.buffer_length = 2.0
	AudioServer.add_bus_effect(capture_bus_index, _capture_effect)
	_microphone_player = AudioStreamPlayer.new()
	_microphone_player.stream = AudioStreamMicrophone.new()
	_microphone_player.bus = "Microphone Capture"
	add_child(_microphone_player)
	_update_live_pitch()


func _start_speech_worker() -> void:
	if not FileAccess.file_exists(_python_path):
		_status_label.text = "로컬 음성 인식기를 시작할 Python을 찾지 못했습니다."
		return
	_mailbox_path = ProjectSettings.globalize_path("user://speech_worker_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(_mailbox_path)
	var python_args := PackedStringArray([
		"-X", "utf8", ProjectSettings.globalize_path(WORKER_PATH), _mailbox_path,
		ProjectSettings.globalize_path(KEYWORD_SAMPLES_PATH),
		ProjectSettings.globalize_path(KEYWORD_MODEL_PATH),
	])
	_speech_worker_pid = OS.create_process(_python_path, python_args, false)
	_status_label.text = "준비 중…"


func _poll_speech_worker() -> void:
	if _mailbox_path.is_empty():
		return
	var status_path := _mailbox_path.path_join("status.json")
	if FileAccess.file_exists(status_path):
		var status_data: Variant = JSON.parse_string(FileAccess.get_file_as_string(status_path))
		if status_data is Dictionary:
			if status_data.get("state") == "ready" and bool(status_data.get("asr_ready", false)) and not _speech_model_ready:
				_speech_model_ready = true
				_model_trained = bool(status_data.get("model_trained", false))
				_status_label.text = "준비 완료"
				_refresh_sample_counts()
				_update_action_buttons()
				if _pending_final_transcription and not _recording:
					_pending_final_transcription = false
					_start_transcription()
		if status_data.get("state") == "error":
			_status_label.text = "인식 준비 실패 · 설정 확인"
	var response_path := _mailbox_path.path_join("response.json")
	if not _speech_request_busy or not FileAccess.file_exists(response_path):
		return
	var response: Variant = JSON.parse_string(FileAccess.get_file_as_string(response_path))
	DirAccess.remove_absolute(response_path)
	if not response is Dictionary:
		return
	if str(response.get("id", "")) != _speech_response_id:
		return
	_speech_request_busy = false
	if _speech_request_kind != "train" and _speech_request_session != _recording_session:
		_refresh_sample_counts()
		return
	if response.get("ok", false):
		if response.get("kind") == "train":
			_model_trained = true
			_status_label.text = "새 작업을 시작할 수 있어요."
		elif response.get("kind") == "live":
			if _speech_request_session == _recording_session:
				var live_lines := _response_sentence_lines(response)
				_append_live_lines(live_lines)
				if not live_lines.is_empty():
					_status_label.text = "받아쓰는 중 · %s" % _format_duration(_recorded_seconds)
		else:
			var recognized_text := str(response.get("text", ""))
			var final_lines := _response_sentence_lines(response)
			_result_edit.text = "\n".join(final_lines)
			_live_transcript = _result_edit.text
			if not _live_transcript.is_empty():
				_live_transcript += "\n"
			if recognized_text.is_empty():
				_status_label.text = "문장을 찾지 못했어요. 다시 말해보세요."
			else:
				_status_label.text = "인식 완료"
	else:
		_status_label.text = "인식하지 못했어요. 다시 시도해보세요."
	if not _recording:
		_update_action_buttons()
		if _pending_final_transcription:
			_pending_final_transcription = false
			_start_transcription()
	_refresh_sample_counts()


func _write_speech_request(audio_path: String, kind: String) -> void:
	_speech_request_id += 1
	_speech_request_session = _recording_session
	_speech_request_kind = kind
	var request_path := _mailbox_path.path_join("request.json")
	var temporary_path := request_path + ".tmp"
	var file := FileAccess.open(temporary_path, FileAccess.WRITE)
	if file == null:
		_status_label.text = "음성 인식 요청 파일을 만들지 못했습니다."
		return
	file.store_string(JSON.stringify({"id": str(_speech_request_id), "kind": kind, "path": audio_path, "hotwords": str(_preferences.get_value("speech", "hotwords", ""))}))
	file.close()
	DirAccess.rename_absolute(temporary_path, request_path)
	_speech_response_id = str(_speech_request_id)
	_speech_request_busy = true
	if kind != "live":
		_transcribe_button.disabled = true
		_record_button.disabled = true
		_open_audio_button.disabled = true
		if _modulate_button != null:
			_modulate_button.disabled = true
		_reset_button.disabled = kind == "train"
	if kind == "live":
		_status_label.text = "받아쓰는 중…"
	elif kind == "train":
		_status_label.text = "내 음성 샘플에서 키워드 모델을 만드는 중…"
	else:
		_status_label.text = "음성을 인식하는 중…"


func _response_sentence_lines(response: Dictionary) -> PackedStringArray:
	var source_segments: Array = response.get("segments", [])
	if source_segments.is_empty():
		var full_text := str(response.get("text", ""))
		if not full_text.is_empty():
			source_segments.append(full_text)
	var sentence_breaker := RegEx.new()
	sentence_breaker.compile("[.!?。！？]+\\s+")
	var lines := PackedStringArray()
	for raw_segment in source_segments:
		var segment_text := str(raw_segment).strip_edges()
		if segment_text.is_empty():
			continue
		var sentence_start := 0
		for boundary in sentence_breaker.search_all(segment_text):
			var sentence_end: int = boundary.get_end()
			var sentence: String = segment_text.substr(sentence_start, sentence_end - sentence_start).strip_edges()
			if not sentence.is_empty():
				lines.append(sentence)
			sentence_start = sentence_end
		var trailing_sentence: String = segment_text.substr(sentence_start).strip_edges()
		if not trailing_sentence.is_empty():
			lines.append(trailing_sentence)
	return lines


func _append_live_lines(lines: PackedStringArray) -> void:
	for sentence in lines:
		var previous_words := _live_transcript.strip_edges().replace("\n", " ").split(" ", false)
		var incoming_words := sentence.split(" ", false)
		if incoming_words.is_empty():
			continue
		var overlap := 0
		var maximum_overlap: int = mini(previous_words.size(), incoming_words.size())
		for count in range(maximum_overlap, 0, -1):
			var matches := true
			for offset in count:
				if previous_words[previous_words.size() - count + offset] != incoming_words[offset]:
					matches = false
					break
			if matches:
				overlap = count
				break
		if overlap == incoming_words.size():
			continue
		var novel_words := incoming_words.slice(overlap)
		var novel_text := " ".join(novel_words)
		if not novel_text.is_empty():
			_live_transcript += novel_text + "\n"
	_result_edit.text = _live_transcript


func _update_action_buttons() -> void:
	_preview_button.disabled = _recording or _selected_audio_path.is_empty() or _worker.is_started()
	_save_modulated_button.disabled = _preview_button.disabled or is_equal_approx(_modulation_amount, 0.5)
	_transcribe_button.disabled = not _speech_model_ready or _selected_audio_path.is_empty() or _speech_request_busy or _recording
	if _modulate_button != null:
		_modulate_button.disabled = _selected_audio_path.is_empty() or _worker.is_started() or _speech_request_busy or _recording
	_record_button.disabled = _worker.is_started() or (_speech_request_busy and not _recording)
	_open_audio_button.disabled = _worker.is_started() or (_speech_request_busy and not _recording) or _recording
	if _save_original_button != null:
		_save_original_button.disabled = _selected_audio_path.is_empty() or _recording
	if _enroll_button != null:
		_enroll_button.disabled = _recording or _speech_request_busy
	if _train_button != null:
		_train_button.disabled = not _speech_model_ready or _speech_request_busy or _count_samples("target") < 3 or _count_samples("other") < 3
	_live_monitor_toggle.disabled = _recording
	_reset_button.disabled = (_recorded_frames.is_empty() and _result_edit.text.is_empty() and _selected_audio_path.is_empty()) or (_speech_request_busy and _speech_request_kind == "train")
	if not _recording:
		_pause_button.disabled = true


func _drain_microphone_capture() -> void:
	if _capture_effect != null:
		var available := _capture_effect.get_frames_available()
		if available > 0:
			var captured := _capture_effect.get_buffer(available)
			var energy := 0.0
			for frame in captured:
				energy += (frame.x * frame.x + frame.y * frame.y) * 0.5
			var rms := sqrt(energy / maxf(float(captured.size()), 1.0))
			var level_db := 20.0 * log(maxf(rms, 0.000001)) / log(10.0)
			_input_meter.value = clampf((level_db + 54.0) / 54.0, 0.0, 1.0)
			_input_meter_label.text = "%0.0f dB" % level_db
			if _recording:
				_recorded_frames.append_array(captured)
				_live_frames.append_array(captured)
				_recorded_seconds = float(_recorded_frames.size()) / AudioServer.get_mix_rate()


func _maybe_submit_live_chunk() -> void:
	if _enrolling_next or _recording_paused or not _speech_model_ready or _speech_request_busy:
		return
	var sample_rate: int = int(AudioServer.get_mix_rate())
	var current_end := _live_frames.size()
	if current_end - _live_last_chunk_end < int(sample_rate * LIVE_CHUNK_SECONDS):
		return
	var start := maxi(current_end - int(sample_rate * LIVE_MAX_CHUNK_SECONDS), maxi(0, _live_last_chunk_end - int(sample_rate * LIVE_OVERLAP_SECONDS)))
	var chunk := _live_frames.slice(start, current_end)
	if chunk.size() < int(sample_rate):
		return
	if not _save_float_chunk_as_wav(chunk, sample_rate):
		return
	_pending_live_start = start
	_pending_live_end = current_end
	_live_last_chunk_end = current_end
	_write_speech_request(ProjectSettings.globalize_path(LIVE_CHUNK_PATH), "live")


func _save_float_chunk_as_wav(frames: PackedVector2Array, sample_rate: int) -> bool:
	var pcm := PackedByteArray()
	pcm.resize(frames.size() * 4)
	for index in frames.size():
		pcm.encode_s16(index * 4, int(clampf(frames[index].x, -1.0, 0.999969) * 32768.0))
		pcm.encode_s16(index * 4 + 2, int(clampf(frames[index].y, -1.0, 0.999969) * 32768.0))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = sample_rate
	stream.stereo = true
	stream.data = pcm
	return stream.save_to_wav(ProjectSettings.globalize_path(LIVE_CHUNK_PATH)) == OK


func _open_audio_dialog() -> void:
	_file_dialog.popup_centered_ratio(0.75)


func _on_audio_selected(path: String) -> void:
	_selected_recording_path = ""
	_selected_audio_path = path
	_clear_modulation_result()
	_file_label.text = path.get_file()
	_update_action_buttons()
	_show_waveform(path)
	_status_label.text = "WAV를 불러왔어요."


func _toggle_recording() -> void:
	if _recording:
		_finish_recording()
		return
	if _capture_effect == null:
		_status_label.text = "마이크 녹음 장치를 준비하지 못했습니다."
		return
	if not _microphone_player.is_playing():
		_microphone_player.play()
	_selected_audio_path = ""
	_selected_recording_path = ""
	_recordings_list.deselect_all()
	_sync_recording_actions_menu()
	_clear_modulation_result()
	_show_waveform("")
	_preview_button.disabled = true
	_save_modulated_button.disabled = true
	_file_label.text = "마이크 녹음 중"
	_record_seconds = 0.0
	_recorded_seconds = 0.0
	_recorded_frames.clear()
	_capture_effect.clear_buffer()
	_live_frames.clear()
	_live_last_chunk_end = 0
	_last_live_match_end = 0
	_last_live_match_chunk_end = 0
	_live_transcript = ""
	_pending_final_transcription = false
	_result_edit.text = ""
	_recording = true
	_recording_paused = false
	_record_button.text = ""
	_record_button.icon = load("res://assets/ui/stop.svg")
	_record_button.tooltip_text = "녹음 정지"
	_set_record_button_appearance(true)
	_pause_button.disabled = _enrolling_next
	_pause_button.text = ""
	_pause_button.icon = load("res://assets/ui/pause.svg")
	_pause_button.tooltip_text = "녹음을 잠시 멈춥니다."
	_reset_button.disabled = false
	_transcribe_button.disabled = true
	if _modulate_button != null:
		_modulate_button.disabled = true
	_open_audio_button.disabled = true
	_live_monitor_toggle.disabled = true


func _finish_recording() -> void:
	if not _recording_paused:
		_drain_microphone_capture()
	_recording = false
	_recording_paused = false
	_update_monitor_output()
	if not _live_monitor_enabled:
		_microphone_player.stop()
	_record_button.text = ""
	_record_button.icon = load("res://assets/ui/record.svg")
	_record_button.tooltip_text = "녹음 시작"
	_set_record_button_appearance(false)
	_input_meter.value = 0.0
	_input_meter_label.text = "완료"
	_pause_button.disabled = true
	_pause_button.text = ""
	_pause_button.icon = load("res://assets/ui/pause.svg")
	var recording := _make_recording_stream()
	if recording == null or _recorded_seconds < 0.5:
		if not _live_monitor_enabled:
			_microphone_player.stop()
		_enrolling_next = false
		_update_action_buttons()
		_open_audio_button.disabled = false
		_status_label.text = "녹음이 너무 짧거나 입력이 없습니다. 마이크 연결을 확인하세요."
		return
	if _enrolling_next:
		var sample_saved := _save_enrollment_recording(recording)
		_enrolling_next = false
		_selected_audio_path = ""
		_file_label.text = "학습 샘플 등록 완료" if sample_saved else "학습 샘플 저장 실패"
		_refresh_sample_counts()
		_update_action_buttons()
		_open_audio_button.disabled = false
		if sample_saved:
			_status_label.text = "샘플을 이 PC에 저장했습니다. 두 종류를 각각 3회 이상 모은 뒤 모델 학습을 누르세요."
		return
	var path := _save_recording_to_folder(recording, "원본")
	if path.is_empty():
		_update_action_buttons()
		_open_audio_button.disabled = false
		_status_label.text = "녹음 파일을 저장하지 못했어요. 폴더 권한을 확인하세요."
		return
	_selected_audio_path = path
	_selected_recording_path = path
	_file_label.text = path.get_file()
	_refresh_recordings_list()
	_show_waveform(path)
	_status_label.text = "녹음이 저장됐어요."
	_update_action_buttons()
	_open_audio_button.disabled = false
	if _speech_model_ready:
		if _speech_request_busy:
			_pending_final_transcription = true
		else:
			_start_transcription()
	else:
		_pending_final_transcription = true
		_status_label.text = "녹음 완료 · 로컬 인식기 준비 후 텍스트로 변환합니다."
	_reset_button.disabled = false


func _make_recording_stream() -> AudioStreamWAV:
	return _make_stream_from_frames(_recorded_frames)


func _make_stream_from_frames(frames: PackedVector2Array) -> AudioStreamWAV:
	if frames.is_empty():
		return null
	var pcm := PackedByteArray()
	pcm.resize(frames.size() * 4)
	for index in frames.size():
		pcm.encode_s16(index * 4, int(clampf(frames[index].x, -1.0, 0.999969) * 32768.0))
		pcm.encode_s16(index * 4 + 2, int(clampf(frames[index].y, -1.0, 0.999969) * 32768.0))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = int(AudioServer.get_mix_rate())
	stream.stereo = true
	stream.data = pcm
	return stream


func _start_transcription() -> void:
	if _selected_audio_path.is_empty():
		_status_label.text = "먼저 WAV 파일을 열거나 음성을 녹음하세요."
		return
	if not _speech_model_ready or _speech_request_busy:
		return
	_write_speech_request(ProjectSettings.globalize_path(_selected_audio_path), "file")


func _get_recording_stem(path: String) -> String:
	var stem := path.get_file().get_basename()
	if stem.ends_with("_원본"):
		stem = stem.trim_suffix("_원본")
	return stem


func _start_modulation() -> void:
	if _selected_audio_path.is_empty():
		_status_label.text = "먼저 WAV 파일을 열거나 마이크 녹음을 완료하세요."
		return
	if not FileAccess.file_exists(_python_path):
		_status_label.text = "개발용 Python을 찾지 못했습니다. README 안내를 확인하세요."
		return
	if _worker.is_started():
		return
	var settings := _get_modulation_settings(_modulation_amount)
	_render_amount = _modulation_amount
	_render_source = _selected_audio_path
	var output_path := ProjectSettings.globalize_path("user://preview_%d.wav" % OS.get_process_id())
	if _modulate_button != null:
		_modulate_button.disabled = true
	_transcribe_button.disabled = true
	_record_button.disabled = true
	_open_audio_button.disabled = true
	_preview_button.disabled = true
	_save_modulated_button.disabled = true
	_status_label.text = "목소리를 바꾸는 중…"
	_worker.start(_run_modulation.bind(
		_selected_audio_path,
		output_path,
		float(settings["semitones"]),
		float(settings["formant_scale"]),
		float(settings["tilt_db_per_octave"])
	))


func _run_modulation(
	input_path: String,
	output_path: String,
	semitones: float,
	formant_scale: float,
	tilt_db_per_octave: float
) -> void:
	var output: Array = []
	var args := PackedStringArray([
		"-X", "utf8",
		ProjectSettings.globalize_path(MODULATION_SCRIPT_PATH),
		input_path,
		output_path,
		str(semitones),
		str(formant_scale),
		str(tilt_db_per_octave),
	])
	var exit_code := OS.execute(_python_path, args, output, false, false)
	var raw := "\n".join(output).strip_edges()
	var parsed: Variant = JSON.parse_string(raw)
	var result: Dictionary = parsed if parsed is Dictionary else {
		"ok": false,
		"error": "변조 프로세스 결과를 읽지 못했습니다. 종료 코드: %d" % exit_code,
	}
	if exit_code != 0:
		result["ok"] = false
	call_deferred("_complete_modulation", result)


func _complete_modulation(result: Dictionary) -> void:
	if _worker.is_started():
		_worker.wait_to_finish()
	modulation_finished.emit(result)


func _on_modulation_finished(result: Dictionary) -> void:
	_modulation_result_path = str(result.get("output", "")) if result.get("ok", false) else ""
	_update_action_buttons()
	if _modulation_result_path.is_empty():
		_status_label.text = "목소리를 바꾸지 못했어요."
	elif _render_source == _selected_audio_path and is_equal_approx(_render_amount, _modulation_amount):
		if _render_for_save:
			_save_modulated_dialog()
		else:
			_play_preview(_modulation_result_path)


func _clear_modulation_result() -> void:
	_modulation_result_path = ""
	if _preview_player != null:
		_preview_player.stop()
	if _preview_button != null:
		_preview_button.text = "▶"


func _save_current_audio() -> void:
	if _recording or _worker.is_started() or _selected_audio_path.is_empty():
		return
	if is_equal_approx(_modulation_amount, 0.5):
		_save_original_recording()
	elif _has_current_render():
		_save_modulated_dialog()
	else:
		_render_for_save = true
		_start_modulation()


func _has_current_render() -> bool:
	return not _modulation_result_path.is_empty() and _render_source == _selected_audio_path and is_equal_approx(_render_amount, _modulation_amount)


func _toggle_preview() -> void:
	if _recording or _worker.is_started() or _selected_audio_path.is_empty():
		return
	if _preview_player.playing:
		_playhead = _preview_player.get_playback_position()
		_preview_player.stop()
		_preview_button.text = "▶"
		_waveform.queue_redraw()
	elif is_equal_approx(_modulation_amount, 0.5):
		_play_preview(_selected_audio_path)
	elif _has_current_render():
		_play_preview(_modulation_result_path)
	else:
		_render_for_save = false
		_start_modulation()


func _play_preview(path: String) -> void:
	var wav := AudioStreamWAV.load_from_file(path)
	if wav == null:
		_status_label.text = "재생할 파일을 열지 못했어요."
		return
	_preview_player.stream = wav
	_preview_player.play(_playhead if _playhead < wav.get_length() else 0.0)
	_preview_button.text = "Ⅱ"


func _save_modulated_dialog() -> void:
	if _modulation_result_path.is_empty():
		return
	_modulated_save_dialog.current_dir = _recordings_folder
	var stem := _get_recording_stem(_selected_audio_path)
	_modulated_save_dialog.current_file = stem + ("_다시.wav" if stem.ends_with("_변조") else "_변조.wav")
	_modulated_save_dialog.popup_centered_ratio(0.65)


func _on_modulated_save_selected(path: String) -> void:
	var data := FileAccess.get_file_as_bytes(_modulation_result_path)
	if data.is_empty():
		_status_label.text = "변조 파일을 읽지 못했어요."
		return
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_status_label.text = "저장할 위치에 쓸 수 없습니다."
		return
	file.store_buffer(data)
	file.close()
	_refresh_recordings_list()
	_status_label.text = "WAV를 저장했어요."


func _copy_result() -> void:
	if _result_edit.text.is_empty():
		_status_label.text = "복사할 결과가 없습니다."
		return
	DisplayServer.clipboard_set(_result_edit.text)
	_status_label.text = "복사했어요."


func _save_result_dialog() -> void:
	if _result_edit.text.is_empty():
		_status_label.text = "저장할 결과가 없습니다."
		return
	_save_dialog.current_file = "transcript.txt"
	_save_dialog.popup_centered_ratio(0.65)


func _on_save_selected(path: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_status_label.text = "파일을 저장하지 못했습니다. 쓰기 권한을 확인하세요."
		return
	file.store_string(_result_edit.text)
	file.close()
	_status_label.text = "TXT를 저장했어요."


func _exit_tree() -> void:
	_clear_tray_indicator()
	if _speech_worker_pid > 0 and not _mailbox_path.is_empty():
		var stop_file := FileAccess.open(_mailbox_path.path_join("stop"), FileAccess.WRITE)
		if stop_file != null:
			stop_file.store_string("stop")
			stop_file.close()
