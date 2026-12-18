# Coffee Touring web shell

In the Web preset’s `[preset.N.options]` in `export_presets.cfg`:
`html/custom_html_shell="res://web/shell.html"`

Godot substitutes `$GODOT_PROJECT_NAME`, `$GODOT_HEAD_INCLUDE`, `$GODOT_URL`, and
`$GODOT_CONFIG` during export. The shell downloads the engine and pack and
initializes the engine before enabling Start. Start launches the game within a
browser user activation; after that, the game handles gamepad input and focus.

The shell sizes the drawing buffer in device pixels up to a 2560 × 1440 pixel
budget, or 1.3 million pixels when the game starts in touch-only mode.
A coarse-pointer device with touch and no fine pointer or connected gamepad
starts in touch-only mode and needs landscape. Godot letterboxes the
1280 × 720 layout inside the drawing buffer using the project's
`canvas_items` stretch mode. The fullscreen control stays on the right edge
during play; Alt+Enter also toggles fullscreen.

To check the canvas backing size and loader against a freshly exported
`build/web` (requires Node.js, Playwright and its Chromium browser):

```sh
COFFEE_TOURING_WEB_DIR=build/web node --test tests/web_loader_test.cjs
```

The test starts its own loopback HTTP server. It stalls an unknown-size
download on slow 3G, clicks Reload to recover, and checks a known-size stall
and slow initialization after both downloads finish.
Set `CHROMIUM_EXECUTABLE` to use a system Chromium instead.

Keep the version label in `shell.html` in sync with `application/config/version`
in `project.godot`.

See the [Godot custom HTML shell guide](https://docs.godotengine.org/en/stable/tutorials/platform/web/customizing_html5_shell.html) and the [Web export JavaScript reference](https://docs.godotengine.org/en/stable/tutorials/platform/web/html5_shell_classref.html).
