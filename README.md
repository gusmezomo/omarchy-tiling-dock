# Tiling Dock for Omarchy

Tiling Dock is a drop-in replacement for the Omarchy app dock. It shows up on
**every** workspace, tiled or floating, and lays out your apps the way the macOS
Dock does: pinned apps first, a separator, then running apps. It adds an opaque
background, adjustable glass opacity, and theme-tinted or black-and-white icons.

Omarchy 4.5's built-in dock only appeared on floating workspaces, which is why
Tiling Dock was made. Since Omarchy 4.6 the built-in dock shows on tiled
workspaces too; Tiling Dock keeps its own layout, background and icon styles.

![Tiling Dock preview](screenshots/preview.png)

## Features

- **Works in tiling mode.** The dock is shown on every workspace, whatever its
  layout (dwindle, scrolling or floating). It still hides behind fullscreen windows.
- **Pinned apps first, macOS-style.** Your pinned apps always sit on the left, in
  the order you pinned them. Apps that are open but not pinned show up on the
  right, after a separator.
- **Smart auto-hide.** With auto-hide on (`first-app`), the dock stays visible on
  an empty workspace and tucks away only once an app is open there. Push the pointer to
  the screen edge to bring it back.
- **Optional macOS-style background.** Put a frosted-glass or solid panel behind
  the icons, so the dock stays readable on busy wallpapers. The panel takes the
  bar's color, so it follows your theme.
- **Icon colors.** Keep the icons in their own colors, recolor them with any
  color from your theme's palette (with per-theme color, brightness and contrast
  saved automatically), or make them black and white.
- **Running & workspace indicators.** Choose between a dot/pill indicator,
  workspace numbers (`1`, `1·3`, `1·2+`) that morph into a pill when the app is
  focused, or turn indicators off completely.
- **Everything else from the stock dock still works.** You can drag to reorder,
  pin and unpin from the right-click menu, open the app grid, restore minimized
  windows, and use any of the four positions.

## Install

Requires **Omarchy 4.6 or later**. For Omarchy 4.5, use version 1.2.0 (commit `27224e6`).

```bash
omarchy plugin add https://github.com/gusmezomo/omarchy-tiling-dock --enable
```

That's it. Enabling Tiling Dock turns off the built-in `omarchy.dock` for you, so
you won't end up with two docks.

> Plugins run unsandboxed inside the Omarchy shell. As with any plugin, read the
> code before you install it.

## Configure

Tiling Dock reads the same `dock` settings as the built-in dock, so the stock
commands work:

```bash
omarchy dock position bottom      # top | bottom | left | right
omarchy dock visibility first-app # always | first-app | hidden | off
omarchy dock pin org.gnome.Nautilus
omarchy dock unpin org.gnome.Nautilus
```

Or edit `~/.config/omarchy/shell.json` directly:

```json
"dock": {
  "position": "bottom",
  "visibility": "first-app",
  "pinned": ["org.gnome.Nautilus", "chromium", "com.mitchellh.ghostty"]
}
```

Pinned entries are desktop file ids (the `.desktop` file name without the extension).

### Visibility

`visibility` sets when the dock is out, the same setting the built-in dock uses:

| Value | Behavior |
|---|---|
| `always` | Always out |
| `first-app` | Out on an empty workspace, tucked away once it has a window (the default) |
| `hidden` | Tucked away until the pointer reaches the screen edge |
| `off` | No dock |

A maximized window tucks the dock away either way, and a fullscreen window
hides it. The **Auto-hide** switch in the settings strip sets `first-app` (on)
or `always` (off). A `shell.json` from before Omarchy 4.6 that still says
`"autohide": true` is read as `first-app`.

### Settings strip

Right-click the apps button (the Omarchy logo at the start of the dock) to open the
dock's settings: a strip that opens over the dock like a small dock of its own,
with the position, auto-hide, background, icon colors and running indicators side by side. When
**Icons** is set to **Theme**, a centered row of theme color swatches plus
**Brightness** and **Contrast** sliders appears above the main row so the main
buttons stay in place. It stays open while you try options, and closes when you
click outside it or move the dock. Next to a dock on the left or right, the
groups stack instead.

### Background

The panel behind the icons can be one of three styles:

| Value | Look |
|---|---|
| `none` | No panel, the icons sit straight on the wallpaper (the default) |
| `glassy` | A see-through panel that blurs the wallpaper behind it, like the macOS Dock |
| `opaque` | A solid panel in the bar's color |

Pick one under **Background** in the settings strip. You can also set `"background"` in the `dock` section of
`~/.config/omarchy/shell.json`, or use the script that ships with the plugin:

```bash
~/.config/omarchy/plugins/gusmezomo.dock/dock-background glassy   # none | glassy | opaque | cycle
```

#### Glass opacity

`glassOpacity` sets how much of the panel's color shows in glassy mode, from `0`
to `100`. Lower is more see-through; the default is `40`.

```json
"dock": { "background": "glassy", "glassOpacity": 20 }
```

```bash
~/.config/omarchy/plugins/gusmezomo.dock/dock-background opacity 20
```

#### What glassy changes on your system

The dock can draw a see-through panel, but only Hyprland can blur what is behind
it, and it only does that when a layer rule asks for it. So while the dock is
glassy, Tiling Dock keeps this file in Omarchy's toggles folder, next to the one
the Glassy bar uses:

```
~/.local/state/omarchy/toggles/hypr/dock-glassy.lua
```

It is written when you pick glassy and removed when you pick another style, and
Hyprland's config is reloaded each time. The dock checks it whenever it loads, so
a style set by editing `shell.json` gets its blur too. Nothing in
`~/.config/hypr` is changed.

The file does two things:

- **Turns on Hyprland's blur.** Omarchy ships with blur off and only turns it on
  for the Glassy bar or Glassy windows. The dock uses the same blur settings, so
  it looks the same as a glassy bar. Blur strength is one setting for the whole
  system, so the dock can't have a stronger or weaker blur of its own.
- **Blurs behind the dock's panel only.** The rule matches the `omarchy-dock`
  layer, and `ignore_alpha` keeps the fully clear area around the panel
  unblurred, whatever the glass opacity.

If you'd rather manage the blur yourself, add this to your Hyprland config. It
is the same rule the file holds:

```lua
require("default.hypr.glass")()

hl.layer_rule({
  match = { namespace = "^omarchy-dock$" },
  blur = true,
  ignore_alpha = 0.01,
})
```

Without the rule, glassy still draws the see-through panel, just without the
blur.

### Icon colors

The app icons can keep their own colors or be recolored:

| Value | Look |
|---|---|
| `original` | The icons in their own colors (the default) |
| `theme` | The icons recolored with a color from the active Omarchy theme's palette, with adjustable brightness and contrast |
| `mono` | The icons in black and white |

Pick one under **Icons** in the settings strip, set `"iconColors"` in the `dock` section
of `shell.json`, or use the script:

```bash
~/.config/omarchy/plugins/gusmezomo.dock/dock-icons theme   # original | theme | mono | cycle
```

#### Theme color palette, brightness and contrast (saved per theme)

When **Theme** is selected, the settings strip shows color swatches from the active theme's
`colors.toml` (`accent`, `foreground`, `red`, `orange`, `yellow`, `green`, `cyan`, `blue`,
`magenta`), plus **Brightness** and **Contrast** sliders (`0`–`100%`, default `50%`).

Color, brightness, and contrast are all saved **per theme** under `themeIcons` (falling back to
the global defaults `themeColor`, `themeBrightness`, and `themeContrast`), so each theme remembers
its own tuning:

```json
"dock": {
  "iconColors": "theme",
  "themeIcons": {
    "gruvbox": { "color": "foreground", "brightness": 55, "contrast": 60 }
  }
}
```

```bash
~/.config/omarchy/plugins/gusmezomo.dock/dock-icons color foreground       # save for current theme
~/.config/omarchy/plugins/gusmezomo.dock/dock-icons brightness 55          # save for current theme (0-100)
~/.config/omarchy/plugins/gusmezomo.dock/dock-icons contrast 60            # save for current theme (0-100)
~/.config/omarchy/plugins/gusmezomo.dock/dock-icons reset                  # clear current theme overrides
~/.config/omarchy/plugins/gusmezomo.dock/dock-icons color --global accent  # set global fallback
```

### Running indicators

Running apps can show a classic dot/pill indicator, their workspace number(s),
or no indicator at all:

| Value | Look |
|---|---|
| `off` | No running indicators |
| `dot` | A dot for open apps, stretching into a pill for the focused app (the default) |
| `number` | A theme-matched pill showing the app's workspace number(s) (`1`, `1·3`, `1·2+`) in place of the dot, morphing into the focused pill when active |

Pick one under **Indicators** in the settings strip, set `"indicators"` in the
`dock` section of `shell.json`, or use the script:

```bash
~/.config/omarchy/plugins/gusmezomo.dock/dock-indicators number   # off | dot | number | cycle
```

## Update

```bash
omarchy plugin update gusmezomo.dock
omarchy restart shell
```

## Uninstall

```bash
omarchy plugin disable gusmezomo.dock   # switches the built-in dock back on
omarchy plugin remove gusmezomo.dock
```

A removed plugin can't clean up after itself. If you used the glassy background,
switch it off before removing the plugin, or delete the blur rule afterwards:

```bash
rm -f ~/.local/state/omarchy/toggles/hypr/dock-glassy.lua && hyprctl reload
```

## How it works

Tiling Dock started as a copy of the built-in dock made with
`omarchy plugin clone omarchy.dock`. The first commit in this repository is that
unmodified copy, so `git diff <first-commit>` shows every change made on top of
it. The changes are:

- `DockWindow.qml` no longer needs the workspace to be floating to show the dock.
  It follows the `visibility` setting, where `first-app` only tucks the dock
  away when the active workspace has windows. It also draws the Omarchy logo
  apps button, configurable running indicators (`off`, `dot`, or `number` with
  workspace numbers morphing into a focused pill), the separator between pinned
  and running apps, the optional background panel, the settings strip that
  replaces the apps button's menu, and fades idle pinned apps less (85% instead
  of 70%).
- `Dock.qml` always lists pinned apps first, in pin order, and the running apps
  after them. It reads the dock settings straight from `shell.json`, because
  cloned plugins don't get the shell's config object. It also keeps the blur
  rule in step with the background setting through `dock-background`.
- `dock-background` is a new script that sets the background in `shell.json` and
  adds or removes the Hyprland blur rule.
- `dock-icons` is a new script that sets the icon colors (`original`, `theme` or `mono`) and
  per-theme color, brightness, and contrast (`themeIcons`, with global fallbacks) in `shell.json`;
  `DockWindow.qml` draws them with a custom Qt 6 `ShaderEffect` (`shaders/icon-tint.frag` compiled to
  `shaders/icon-tint.qsb` via `/usr/lib/qt6/bin/qsb --qt6 -o shaders/icon-tint.qsb shaders/icon-tint.frag`).
- `dock-indicators` is a new script that sets the running indicator style (`off`, `dot`, or `number`) in `shell.json`.
- `manifest.json` declares the `menu` kind, with a placeholder `Menu.qml`. That
  is what gives a third-party plugin access to the shell's app library, which is
  used to launch apps, load icons and build the app grid.

## Credits

Based on the dock from [Omarchy](https://github.com/omacom/omarchy) (MIT).

## License

[MIT](LICENSE)
