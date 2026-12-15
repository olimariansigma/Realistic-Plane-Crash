class_name PostCrashBar
extends PanelContainer
## What the player sees when the wreck is at rest: the destruction tally, the
## personal best, and the three things they will want next in one tap: go
## again (the same aircraft and start), watch the impact, read the report.

signal retry_pressed
signal replay_pressed
signal report_pressed

const WIDTH := 640.0

var _headline: Label
var _detail: Label
var _record: Label
var _retry: Button


func setup() -> void:
	custom_minimum_size = Vector2(WIDTH, 0.0)
	add_theme_stylebox_override(&"panel", UiStyle.panel_box(Color(0.06, 0.075, 0.1, 0.84)))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	add_child(box)
	# A low strip along the bottom: the wreck is in the middle of the screen
	# and must stay in view, so the score is one line and the details small.
	var top := HBoxContainer.new()
	box.add_child(top)
	_headline = _label(26, UiStyle.ACCENT)
	_headline.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_headline.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(_headline)
	_record = _label(20, UiStyle.TEXT)
	_record.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	top.add_child(_record)
	_detail = _label(16, UiStyle.TEXT)
	_detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	box.add_child(_detail)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	box.add_child(row)
	_retry = _button("RETRY", UiStyle.ACCENT)
	_retry.name = "RetryButton"
	_retry.pressed.connect(func() -> void: retry_pressed.emit())
	row.add_child(_retry)
	var replay := _button("REPLAY")
	replay.pressed.connect(func() -> void: replay_pressed.emit())
	row.add_child(replay)
	var report := _button("REPORT")
	report.pressed.connect(func() -> void: report_pressed.emit())
	row.add_child(report)
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BEGIN
	visible = false


## `lines` from CrashTally.lines; `record_line` the best / new record text.
func show_tally(lines: PackedStringArray, record_line: String, is_record: bool) -> void:
	_headline.text = lines[0] if lines.size() > 0 else ""
	_detail.text = "\n".join(lines.slice(1)) if lines.size() > 1 else ""
	_record.text = record_line
	_record.add_theme_color_override(&"font_color", Color(1.0, 0.85, 0.3) if is_record else UiStyle.TEXT)
	var m := UiStyle.safe_margins(self)
	offset_left = -WIDTH * 0.5
	offset_right = WIDTH * 0.5
	offset_bottom = -(m.w + 8.0)
	offset_top = offset_bottom
	visible = true


func _label(size: int, color: Color) -> Label:
	var l := Label.new()
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _button(text: String, accent: Color = Color(0, 0, 0, 0)) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(0.0, 52.0)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.add_theme_font_size_override("font_size", 22)
	UiStyle.style_button(b, accent)
	return b
