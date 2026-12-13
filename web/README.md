# Pocket Circuit web shell

In the Web preset’s `[preset.N.options]` in `export_presets.cfg`:
`html/custom_html_shell="res://web/shell.html"`

Godot substitutes `$GODOT_PROJECT_NAME`, `$GODOT_HEAD_INCLUDE`, `$GODOT_URL`, and
`$GODOT_CONFIG` during export. The shell downloads the engine and pack and
initializes the engine before enabling Start. Start launches the game within a
browser user activation; after that, the game handles gamepad input and focus.

The shell owns CSS sizing and leaves the canvas drawing buffer at 1280 × 720.
Keep the version label in `shell.html` in sync with `application/config/version`
in `project.godot`.

See the [Godot custom HTML shell guide](https://docs.godotengine.org/en/stable/tutorials/platform/web/customizing_html5_shell.html) and the [Web export JavaScript reference](https://docs.godotengine.org/en/stable/tutorials/platform/web/html5_shell_classref.html).
