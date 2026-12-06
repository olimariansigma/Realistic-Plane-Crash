extends Control
## Aircraft Crash Lab launcher.
##
## The installed app is this launcher plus the Godot engine. The game itself is
## a resource pack (.pck, a few MB) published on the "releases" branch of the
## public game repo, served raw (no key is needed to download it). On every
## start the launcher reads that branch's manifest.json, downloads
## the pack for this platform when there is a newer build, checks its size and
## SHA-256, and keeps it in user://game/. PLAY loads the pack into res://,
## creates the game's autoloads (listed in the manifest) and switches to its
## main scene. Nothing of the game is compiled into the launcher, so it never
## goes stale; only a change to the engine or to project settings needs a new
## launcher (manifest "launcher_min" / "engine").
##
## Offline, the last downloaded pack still plays. A download goes to a .part
## file and only replaces the installed pack once it has been verified.
##
## The launcher also carries a game build of its own (res://bundled/, put
## there by tools/build_launcher.sh): a fresh install plays at once, even
## offline and before any release has been published, and later downloads
## replace it as usual.
##
## Test hooks (environment): CRASHLAB_RELEASES_URL serves manifest.json and the
## packs from another base URL instead (the local launcher test); CRASHLAB_LAUNCHER_AUTOPLAY
## presses PLAY as soon as a game is ready. The launcher prints one
## "LAUNCHER: <state>" line per state change for that test to read.

## Bump for every launcher release; Android versionCode is this + 1.
const LAUNCHER_VERSION := 2
## Where updates are published (tools/publish_release.sh): manifest.json and
## the packs it names at the top, launcher installers under launcher/.
## Launcher 1 looked at a crash-lab-releases repo that was never created.
const UPDATES_URL := "https://raw.githubusercontent.com/olimariansigma/Realistic-Plane-Crash/releases/"
## Opened by GET NEW LAUNCHER when the manifest names no installer.
const LAUNCHER_PAGE := "https://github.com/olimariansigma/Realistic-Plane-Crash/tree/releases/launcher"
const GAME_DIR := "user://game/"
const PACK_PATH := "user://game/crash-lab.pck"
const PART_PATH := "user://game/download.part"
const INSTALLED_PATH := "user://game/installed.json"
const BUNDLED_PACK := "res://bundled/game.pck"
const BUNDLED_MANIFEST := "res://bundled/manifest.json"
const MANIFEST_TIMEOUT := 15.0
## A download that receives nothing for this long is abandoned.
const STALL_TIMEOUT := 30.0

const BG_TOP := Color(0.05, 0.07, 0.1)
const BG_BOTTOM := Color(0.11, 0.14, 0.19)
const TEXT := Color(0.91, 0.93, 0.96)
const DIM := Color(0.6, 0.65, 0.72)
const ACCENT := Color(1.0, 0.353, 0.212)
const GOOD := Color(0.3, 0.8, 0.36)

enum State { CHECKING, DOWNLOADING, READY, OFFLINE, NO_GAME, FAILED, STARTING }
enum Fetch { NONE, MANIFEST, PACK }

var _state: State = State.CHECKING
var _fetch: Fetch = Fetch.NONE
var _http: HTTPRequest
var _manifest: Dictionary = {}
var _installed: Dictionary = {}
var _platform: String = ""
var _base: String = UPDATES_URL
var _autoplay: bool = false
var _need_launcher: bool = false
var _newer_launcher: bool = false
var _last_bytes: int = 0
var _stall: float = 0.0

var _status: Label
var _detail: Label
var _notes: Label
var _bar: ProgressBar
var _play: Button
var _retry: Button
var _get_launcher: Button
var _footer: Label


func _ready() -> void:
	_platform = OS.get_name().to_lower()
	var override := OS.get_environment("CRASHLAB_RELEASES_URL")
	if not override.is_empty():
		_base = override if override.ends_with("/") else override + "/"
	_autoplay = OS.has_environment("CRASHLAB_LAUNCHER_AUTOPLAY")
	DirAccess.make_dir_recursive_absolute(GAME_DIR)
	_installed = _read_json(INSTALLED_PATH)
	if not FileAccess.file_exists(PACK_PATH):
		_installed = {}
	_install_bundled()
	_build_ui()
	_http = HTTPRequest.new()
	_http.max_redirects = 8
	_http.request_completed.connect(_on_request_completed)
	add_child(_http)
	_check()


# ------------------------------------------------------------------ flow

func _check() -> void:
	_need_launcher = false
	_newer_launcher = false
	_set_state(State.CHECKING, "Checking for updates...", "")
	_fetch = Fetch.MANIFEST
	_http.download_file = ""
	_http.timeout = MANIFEST_TIMEOUT
	# The query string asks the CDN for a fresh copy, not one cached minutes ago.
	var url := _base + "manifest.json?t=%d" % int(Time.get_unix_time_from_system())
	if _http.request(url) != OK:
		_offline("Could not start the update check.")


func _on_request_completed(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var fetch := _fetch
	_fetch = Fetch.NONE
	var ok := result == HTTPRequest.RESULT_SUCCESS and code >= 200 and code < 300
	if fetch == Fetch.MANIFEST:
		if result == HTTPRequest.RESULT_SUCCESS and code == 404:
			_no_release()
			return
		if not ok:
			_offline("No connection to the update server (%s)." % _describe(result, code))
			return
		var parsed: Variant = JSON.parse_string(body.get_string_from_utf8())
		if not parsed is Dictionary:
			_offline("The update server sent something unreadable.")
			return
		_on_manifest(parsed as Dictionary)
	elif fetch == Fetch.PACK:
		if not ok:
			DirAccess.remove_absolute(PART_PATH)
			_fail_download("Download failed (%s)." % _describe(result, code))
			return
		_on_pack_downloaded()


func _on_manifest(manifest: Dictionary) -> void:
	_manifest = manifest
	var packs: Dictionary = manifest.get("packs", {})
	var engine := "%d.%d.%d" % [Engine.get_version_info().major, Engine.get_version_info().minor,
			Engine.get_version_info().patch]
	_need_launcher = int(manifest.get("launcher_min", 1)) > LAUNCHER_VERSION \
			or String(manifest.get("engine", engine)) != engine
	# A newer launcher that is not required yet: offered, not forced.
	_newer_launcher = int(manifest.get("launcher_latest", LAUNCHER_VERSION)) > LAUNCHER_VERSION
	if _need_launcher or not packs.has(_platform):
		var why := "This launcher is too old for game v%s." % manifest.get("version", "?") if _need_launcher \
				else "No game build for %s in the latest release." % OS.get_name()
		if _has_game():
			_set_state(State.READY, why, "You can still play v%s, the version you have." % _installed.get("version", "?"))
		else:
			_set_state(State.NO_GAME, why, "Get the new launcher to play.")
		return
	if _has_game() and int(_installed.get("build", -1)) >= int(manifest.get("build", 0)):
		_set_state(State.READY, "Up to date: v%s" % _installed.get("version", "?"), "")
		return
	_download()


func _download() -> void:
	var pack: Dictionary = _manifest.packs[_platform]
	var file := String(pack.get("file", ""))
	var url := _base + file
	DirAccess.remove_absolute(PART_PATH)
	_fetch = Fetch.PACK
	_http.download_file = PART_PATH
	_http.timeout = 0.0
	_last_bytes = 0
	_stall = 0.0
	var size_mb := float(pack.get("size", 0)) / 1048576.0
	_set_state(State.DOWNLOADING, "Downloading v%s  (%.1f MB)" % [_manifest.get("version", "?"), size_mb],
			"Updating from v%s" % _installed.get("version", "?") if _has_game() else "First download")
	if _http.request(url) != OK:
		_fetch = Fetch.NONE
		_fail_download("Could not start the download.")


func _on_pack_downloaded() -> void:
	var pack: Dictionary = _manifest.packs[_platform]
	var size := 0
	var f := FileAccess.open(PART_PATH, FileAccess.READ)
	if f != null:
		size = f.get_length()
		f.close()
	var want_size := int(pack.get("size", -1))
	var want_hash := String(pack.get("sha256", "")).to_lower()
	if size != want_size or FileAccess.get_sha256(PART_PATH) != want_hash:
		DirAccess.remove_absolute(PART_PATH)
		_fail_download("The download was damaged (size or checksum did not match). Try again.")
		return
	DirAccess.remove_absolute(PACK_PATH)
	if DirAccess.rename_absolute(PART_PATH, PACK_PATH) != OK:
		_fail_download("Could not save the game files.")
		return
	_write_installed(_manifest)
	_set_state(State.READY, "Updated to v%s" % _installed.get("version", "?"), "")


func _write_installed(manifest: Dictionary) -> void:
	_installed = manifest.duplicate(true)
	_installed.erase("packs")
	var out := FileAccess.open(INSTALLED_PATH, FileAccess.WRITE)
	if out != null:
		out.store_string(JSON.stringify(_installed, "\t"))
		out.close()


## Installs the build shipped inside the launcher when no game is installed
## or the shipped one is newer, checked against its manifest like a download.
func _install_bundled() -> void:
	if not FileAccess.file_exists(BUNDLED_MANIFEST):
		return
	var manifest := _read_json(BUNDLED_MANIFEST)
	var pack: Dictionary = (manifest.get("packs", {}) as Dictionary).get(_platform, {})
	if pack.is_empty() or (_has_game() and int(_installed.get("build", -1)) >= int(manifest.get("build", 0))):
		return
	var src := FileAccess.open(BUNDLED_PACK, FileAccess.READ)
	var dst := FileAccess.open(PART_PATH, FileAccess.WRITE)
	if src == null or dst == null:
		print("LAUNCHER: the bundled game could not be read")
		return
	while src.get_position() < src.get_length():
		dst.store_buffer(src.get_buffer(1 << 20))
	src.close()
	dst.close()
	if FileAccess.get_sha256(PART_PATH) != String(pack.get("sha256", "")).to_lower():
		DirAccess.remove_absolute(PART_PATH)
		print("LAUNCHER: the bundled game is damaged")
		return
	DirAccess.remove_absolute(PACK_PATH)
	if DirAccess.rename_absolute(PART_PATH, PACK_PATH) == OK:
		_write_installed(manifest)
		print("LAUNCHER: installed the bundled game v%s (build %d)" % [manifest.get("version", "?"),
				int(manifest.get("build", 0))])


func _fail_download(message: String) -> void:
	if _has_game():
		_set_state(State.READY, message, "Playing the version you have: v%s." % _installed.get("version", "?"))
	else:
		_set_state(State.FAILED, message, "")


func _offline(message: String) -> void:
	if _has_game():
		_set_state(State.OFFLINE, "Offline: playing v%s" % _installed.get("version", "?"), message)
	else:
		_set_state(State.NO_GAME, message, "The game is downloaded the first time you start with a connection.")


## The server answered but has no release yet: not the same as offline.
func _no_release() -> void:
	if _has_game():
		_set_state(State.READY, "v%s - no newer version published yet" % _installed.get("version", "?"), "")
	else:
		_set_state(State.NO_GAME, "No game has been published yet.", "Check again later.")


## The installer for this platform, straight from the update branch (a
## browser downloads it), or the folder that holds them.
func _open_new_launcher() -> void:
	var files: Dictionary = _manifest.get("launcher_files", {})
	var file := String(files.get(_platform, ""))
	OS.shell_open(_base + file if not file.is_empty() else LAUNCHER_PAGE)


func _has_game() -> bool:
	return not _installed.is_empty() and FileAccess.file_exists(PACK_PATH)


func _start_game() -> void:
	if not _has_game() or _state == State.STARTING:
		return
	_set_state(State.STARTING, "Starting...", "")
	_play.disabled = true
	# Let the "Starting" frame draw before the pack loads.
	await get_tree().process_frame
	await get_tree().process_frame
	if not ProjectSettings.load_resource_pack(PACK_PATH):
		_installed = {}
		DirAccess.remove_absolute(PACK_PATH)
		DirAccess.remove_absolute(INSTALLED_PATH)
		_set_state(State.FAILED, "The game files could not be opened.", "Tap CHECK AGAIN to download them again.")
		return
	ProjectSettings.set_setting("application/config/version", String(_installed.get("version", "")))
	# The game's autoloads, in their order, before its first scene.
	for entry: Variant in _installed.get("autoloads", []):
		var pair := entry as Array
		var res: Resource = load(String(pair[1]))
		var node: Node = null
		if res is PackedScene:
			node = (res as PackedScene).instantiate()
		elif res is Script:
			node = (res as Script).new() as Node
		if node == null:
			_set_state(State.FAILED, "The game files are incomplete (%s)." % pair[0], "")
			return
		node.name = String(pair[0])
		get_tree().root.add_child(node)
	get_tree().change_scene_to_file(String(_installed.get("main_scene", "")))


func _process(delta: float) -> void:
	if _fetch != Fetch.PACK:
		return
	var total := int(_manifest.packs[_platform].get("size", 0))
	var got := _http.get_downloaded_bytes()
	_bar.value = clampf(float(got) / maxf(float(total), 1.0), 0.0, 1.0) * 100.0
	if got != _last_bytes:
		_last_bytes = got
		_stall = 0.0
		return
	_stall += delta
	if _stall > STALL_TIMEOUT:
		_http.cancel_request()
		_fetch = Fetch.NONE
		DirAccess.remove_absolute(PART_PATH)
		_fail_download("The download stopped (no data for %d s)." % int(STALL_TIMEOUT))


# ------------------------------------------------------------------ UI

func _set_state(state: State, status: String, detail: String) -> void:
	_state = state
	print("LAUNCHER: %s | %s | %s" % [State.keys()[state], status, detail])
	_status.text = status
	_status.add_theme_color_override("font_color", ACCENT if state == State.FAILED or state == State.NO_GAME else TEXT)
	_detail.text = detail
	_bar.visible = state == State.DOWNLOADING or state == State.CHECKING
	_bar.indeterminate = state == State.CHECKING
	if state == State.DOWNLOADING:
		_bar.value = 0.0
	_play.visible = _has_game() and state != State.CHECKING and state != State.DOWNLOADING
	_play.disabled = state == State.STARTING
	_retry.visible = state == State.READY or state == State.OFFLINE or state == State.NO_GAME or state == State.FAILED
	_get_launcher.visible = _need_launcher or _newer_launcher
	var notes := String(_manifest.get("notes", "")) if not _manifest.is_empty() else String(_installed.get("notes", ""))
	var shown_version := String(_manifest.get("version", _installed.get("version", "")))
	_notes.text = ("What's new in v%s\n%s" % [shown_version, notes]) if not notes.is_empty() else ""
	_footer.text = "Launcher %d  |  Game %s  |  %s" % [LAUNCHER_VERSION,
			("v%s (build %d)" % [_installed.get("version", "?"), int(_installed.get("build", 0))]) if _has_game() else "not installed",
			OS.get_name()]
	if _autoplay and state == State.READY or _autoplay and state == State.OFFLINE:
		_start_game.call_deferred()


func _build_ui() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var bg := TextureRect.new()
	var grad := Gradient.new()
	grad.set_color(0, BG_TOP)
	grad.set_color(1, BG_BOTTOM)
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.fill_from = Vector2(0.5, 0.0)
	tex.fill_to = Vector2(0.5, 1.0)
	bg.texture = tex
	bg.stretch_mode = TextureRect.STRETCH_SCALE
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	# Optional key art, drawn over the gradient when the launcher ships one.
	if ResourceLoader.exists("res://background.png"):
		var art := TextureRect.new()
		art.texture = load("res://background.png") as Texture2D
		art.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		art.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		art.set_anchors_preset(Control.PRESET_FULL_RECT)
		art.modulate = Color(1, 1, 1, 0.55)
		add_child(art)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side: String in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 64)
	for side: String in ["top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 40)
	add_child(margin)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	margin.add_child(col)

	var title := _label("AIRCRAFT CRASH LAB", 54, TEXT)
	col.add_child(title)
	var line := ColorRect.new()
	line.color = ACCENT
	line.custom_minimum_size = Vector2(220.0, 5.0)
	line.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	col.add_child(line)
	col.add_child(_spacer(10.0))
	_status = _label("", 30, TEXT)
	col.add_child(_status)
	_detail = _label("", 20, DIM)
	_detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	col.add_child(_detail)
	_bar = ProgressBar.new()
	_bar.custom_minimum_size = Vector2(0.0, 22.0)
	_bar.show_percentage = false
	var fill := StyleBoxFlat.new()
	fill.bg_color = ACCENT
	fill.set_corner_radius_all(6)
	var under := StyleBoxFlat.new()
	under.bg_color = Color(1, 1, 1, 0.1)
	under.set_corner_radius_all(6)
	_bar.add_theme_stylebox_override("fill", fill)
	_bar.add_theme_stylebox_override("background", under)
	col.add_child(_bar)
	_notes = _label("", 19, DIM)
	_notes.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_notes.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_notes.clip_text = true
	col.add_child(_notes)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 16)
	col.add_child(buttons)
	_play = _button("PLAY", ACCENT, 360.0)
	_play.pressed.connect(_start_game)
	buttons.add_child(_play)
	_retry = _button("CHECK AGAIN", Color(0.2, 0.25, 0.32), 260.0)
	_retry.pressed.connect(_check)
	buttons.add_child(_retry)
	_get_launcher = _button("GET NEW LAUNCHER", Color(0.2, 0.25, 0.32), 330.0)
	_get_launcher.pressed.connect(_open_new_launcher)
	buttons.add_child(_get_launcher)
	_footer = _label("", 16, DIM)
	col.add_child(_footer)


func _label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


func _spacer(height: float) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0.0, height)
	return c


func _button(text: String, color: Color, width: float) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(width, 84.0)
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 30)
	for state: String in ["normal", "hover", "pressed", "disabled"]:
		var box := StyleBoxFlat.new()
		box.bg_color = color.lightened(0.12) if state == "hover" else (color.darkened(0.2) if state == "pressed" else color)
		if state == "disabled":
			box.bg_color = color.darkened(0.5)
		box.set_corner_radius_all(12)
		box.set_content_margin_all(12.0)
		b.add_theme_stylebox_override(state, box)
	b.add_theme_color_override("font_color", TEXT)
	b.add_theme_color_override("font_hover_color", TEXT)
	b.add_theme_color_override("font_pressed_color", TEXT)
	return b


static func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed as Dictionary if parsed is Dictionary else {}


static func _describe(result: int, code: int) -> String:
	if result != HTTPRequest.RESULT_SUCCESS:
		match result:
			HTTPRequest.RESULT_CANT_CONNECT, HTTPRequest.RESULT_CANT_RESOLVE:
				return "no connection"
			HTTPRequest.RESULT_TIMEOUT:
				return "timed out"
			HTTPRequest.RESULT_TLS_HANDSHAKE_ERROR:
				return "secure connection failed"
			_:
				return "error %d" % result
	return "HTTP %d" % code
