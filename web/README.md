# Pocket Circuit web shell

In the Web preset’s `[preset.N.options]` in `export_presets.cfg`:
`html/custom_html_shell="res://web/shell.html"`

Godot substitutes `$GODOT_PROJECT_NAME`, `$GODOT_HEAD_INCLUDE`, `$GODOT_URL`, and
`$GODOT_CONFIG` during export. The shell downloads the engine and pack and
initializes the engine before enabling Start. Start launches the game within a
browser user activation; after that, the game handles gamepad input and focus.

Both web presets use Adaptive canvas sizing. Godot sizes the drawing buffer to
the browser viewport in device pixels and letterboxes the 1280 × 720 layout
inside it using the project's `canvas_items` stretch mode. The fullscreen
control stays on the right edge during play; Alt+Enter also toggles fullscreen.

To check the canvas backing size and loader against a freshly exported
`build/web` (requires Node.js, Playwright and its Chromium browser):

```sh
POCKET_CIRCUIT_WEB_DIR=build/web node --test tests/web_loader_test.cjs
```

The test starts its own loopback HTTP server, checks both known and unknown
download sizes on slow 3G, stalls a transfer, and clicks Reload to recover.
Set `CHROMIUM_EXECUTABLE` to use a system Chromium instead.

Keep the version label in `shell.html` in sync with `application/config/version`
in `project.godot`.

See the [Godot custom HTML shell guide](https://docs.godotengine.org/en/stable/tutorials/platform/web/customizing_html5_shell.html) and the [Web export JavaScript reference](https://docs.godotengine.org/en/stable/tutorials/platform/web/html5_shell_classref.html).
