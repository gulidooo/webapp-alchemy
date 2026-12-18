# WebApp Alchemy

> Turn any website into a lightweight, native macOS WebKit app — with menu-bar mode, native multi-tab, warm-white macOS squircle icons, and bidirectional GUI + JSON sync.

把任意网站炼制成轻量的 macOS 原生体验应用（系统 `WKWebView` + 原生多标签页 + 暖白圆角图标 + 顶部菜单栏模式 / 可选 Dock 显示），支持 **GUI 可视化配置** 与 **JSON 配置（适合人与 AI Agent 协作）** 双向同步。

## Features

- **Zero third-party dependencies**: Pure Swift (SwiftUI + AppKit + WebKit), compiles in seconds with macOS Xcode Command Line Tools.
- **Menu-Bar-First (Optional Dock)**: Each generated app can run as a menu-bar-only app (`showInDock: false`) or also appear in the Dock (`showInDock: true`). Closing the window hides it so background audio/video keeps playing; quitting removes the menu bar icon cleanly.
- **Native macOS Multi-Tab**: `⌘T` new tab, `⌘+Click` / `target="_blank"` opens in a new tab, `⌘W` closes tab (or hides last tab), `⇧⌘{` / `⇧⌘}` & `⌃Tab` switch tabs, drag-to-reorder, automatic page title sync.
- **Automatic Icon Alchemy**:
  - Generates standard macOS rounded-square icons with a warm-white subtle gradient (`#FCFBF7` → `#F3EFE6`) and customizable logo scale (default `81%`).
  - Automatically punches out interior white shapes on colored icons (e.g. YouTube play triangle) to produce crisp monochrome adaptive menu bar template icons (`menuStyle: "template"`).
- **GUI + JSON Bidirectional Sync**:
  - Visual manager **`WebApp Alchemy.app`** with drag-and-drop icon upload, URL icon download, live app icon & Light/Dark menu bar preview.
  - Declarative JSON config at `~/.config/webapp-alchemy/apps.json` + headless `./sync-from-json.sh` for CLI / AI Agents.
- **Isolated Persistent Cookies**: Each generated app gets its own `CFBundleIdentifier` (`com.local.menubar-webapp.<id>`), keeping cookies, login state, and window geometry persistent across updates.

## Requirements

- macOS 13+ (tested on Apple Silicon)
- Xcode Command Line Tools (`xcode-select --install`)

## Quick Start

```bash
git clone https://github.com/gulidooo/webapp-alchemy.git
cd webapp-alchemy

# Build and install ~/Applications/WebApp Alchemy.app
./build-studio.sh

# Launch the GUI
open "$HOME/Applications/WebApp Alchemy.app"
```

## JSON Configuration (Human & Agent Friendly)

Config path: `~/.config/webapp-alchemy/apps.json`

```json
{
  "apps": [
    {
      "id": "youtube",
      "name": "YouTube",
      "url": "https://www.youtube.com",
      "iconPath": "~/.config/webapp-alchemy/icons/youtube.png",
      "applyWarmWhite": true,
      "iconRatio": 0.81,
      "menuStyle": "template",
      "showInDock": false,
      "width": 1180,
      "height": 760
    }
  ]
}
```

Sync all apps defined in `apps.json` headlessly (preserves existing cookies & login sessions):

```bash
./sync-from-json.sh
```

Or create a single app directly via CLI:

```bash
./create-webapp.sh \
  --name "YouTube" \
  --url "https://www.youtube.com" \
  --icon /path/to/icon.png \
  --menu-style template
```

## Keyboard Shortcuts (Inside Generated WebApps)

| Shortcut | Action |
|---|---|
| `⌘T` | New tab |
| `⌘ + Click` | Open link in new tab |
| `⌘W` | Close current tab (hides window if last tab, keeping audio playing) |
| `⇧⌘}` / `⇧⌘{` | Next / previous tab |
| `⌘R` | Reload page |
| `⌘[` / `⌘]` | Back / forward |
| `⌘Q` | Quit app (removes menu bar icon) |

## License

[MIT](LICENSE)
