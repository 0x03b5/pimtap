<img align="right" src="docs/PimTap.png" alt="White rabbit leaping toward a star on a blue background" width="104" height="104">

# PimTap

[简体中文](README.md) · **English**

PimTap is a macOS menu bar launcher. Press a shortcut to find apps by name, pinyin, or initials, search local files, or return to a recent project or browser tab. Everyday searches work offline without an account or plugins.

[Get started](#get-started) · [Search examples](#search-examples) · [Shortcuts](#shortcuts) · [Plugins](#features-and-plugin-center) · [Privacy](#data-and-permissions)

## Get started

Requires **macOS 14 or later**. Double-click **PimTap.app** or [build from source](#build-from-source).

1. Choose a shortcut such as **⌥⇧Space** and click **保存并试用** (Save & Try). For menu bar access only, choose **仅用菜单栏**, then click the rabbit and choose **显示启动器** (Show Launcher).
2. Type `Calculator` or `jsq` to find Calculator and press Return to open it. Press ⌘/ for Quick Start.
3. Press **⌘,** to open **设置 → 通用** (Settings → General). You can enable Launch at Login here. PimTap starts in Simplified Chinese. Choose **English** under **界面语言** (Language), then quit and reopen PimTap. Plugins follow the app language.

## Search examples

| Input | What to do |
| --- | --- |
| `pdf 报告`, `,项目`, `'预算` | Find files by extension and name, limit the search to folders, or search file contents. Results depend on Spotlight indexing and permissions. |
| `prj` or `tool` | Press Tab to search recent projects. `prj` covers JetBrains IDEs, Zed, VS Code, and Cursor. `tool` limits results to Toolbox. |
| `bmk` or `tabs` | Press Tab to search bookmarks or open tabs. Select a tab and press Return to switch to its window. |
| `calc` | Press Return to open the calculator, enter `128 × 3.5`, and press Return again to copy `448`. |
| `clip` or `snippet` | Open Clipboard & Snippets. You can also press ⌥V. Use ⌘N to create a snippet or ⌘S to save a history entry as a snippet. |
| `> pwd` | Review the command and press Return to run it. Ghostty is the default. To use Terminal, go to **Settings → Features → Terminal Settings**. |
| `kill` | Press Return to list running apps. Choose an instance by name or PID and confirm before quitting. Force Quit can discard unsaved changes. |

Missing files? Check **Settings → Files**. Add Desktop, Documents, Downloads, and other excluded folders individually.

In **Settings → Web Sources**, enable bookmarks and tabs separately for each browser. Both start off. Search directly in the main field or limit access to commands and the sources menu. Chrome and Edge support tabs in regular windows. Safari supports bookmarks only. Select `Bookmarks.plist` manually.

## Shortcuts

| Keys | Action |
| --- | --- |
| ↑ ↓ / ← → / ↩ | Select a result, choose an action, and run it. While editing text, press ↓ to return to the list. |
| Tab / ⇧Tab | Enter or leave a search scope. With Tab keyboard navigation enabled, use ⌃Tab to enter and Esc to go back. |
| ⌘D / ⌘Y | Pin or unpin a local item / preview a file with Quick Look. |
| ⌘↩ / ⌘C | Reveal a file in Finder / copy a path or URL. Selected text takes priority when copying. |
| ⌘R / Esc | Refresh results / go back or close the panel. |

Assign aliases or global shortcuts to frequently used results and manage them in **Settings → Shortcuts**.

## Features and Plugin Center

Toggle Calculator, Terminal, Clipboard, and Snippets separately under **Settings → Features**. In **Plugin Center → Plugin Market**, review permissions and install a plugin. Enable it under **Installed**, then type its command and press Return. You can also import signed `.pimtapplugin` files.

| Command | Plugin | Data use |
| --- | --- | --- |
| `ask` | AI Quick Chat | Supply an HTTPS endpoint, model, and key. Confirm before sending. Providers may retain content or charge fees. |
| `json` | JSON Formatter | Validate, indent, or compact JSON offline. |
| `fx` | Currency Converter | Fetch public rates from `api.frankfurter.dev` on demand. Amounts stay on your Mac. Rates are for reference only. |

[Plugin market and downloads](https://github.com/0x03b5/pimtap-plugins/blob/main/README.en.md) · [Develop and publish plugins](Plugins/README.en.md)

## Keep Awake and cleaning

- `wake 4h` keeps your Mac awake for four hours. Use `wake off` to stop early. Closing the lid still puts your Mac to sleep.
- `lid 4h` requires a supported Mac on external power and a signed, notarized background service approved by an administrator. It temporarily changes system-wide sleep settings. Keep the Mac ventilated and stop protection before packing it away. [Lid protection and recovery](docs/LidService.md)
- `screen` turns off the display. `kb` pauses keyboard input for five minutes. Wait for **Ready to clean**, avoid the power and Touch ID keys, and click **End** to stop early.

## Data and permissions

- **Search queries** stay on your Mac. Settings and ranking data live in `~/Library/Application Support/PimTap/`. Pause or clear learning in **Ranking & Privacy**.
- Grant **permissions** as needed in **System Settings → Privacy & Security**. Browser and terminal control use Automation. Automatic paste and keyboard cleaning need Accessibility. If bookmarks are inaccessible, grant access to the browser folder first. Full Disk Access is optional.
- **Background clipboard recording** is off by default. It can capture unmarked passwords, so pause it before handling secrets. Terminal history search is on by default and reads Bash or Zsh history only in command mode. Turn it off in Terminal Settings.
- Export **settings** manually or enable automatic backups to iCloud Drive. Paths and aliases are stored in plain text. Back up snippets separately and review logs before sharing. [Backup and restore](docs/Architecture.md#配置备份与恢复) · [Troubleshooting](docs/Diagnostics.md)

## Build from source

Install the Command Line Tools with Swift 6, then run these commands from the project root.

~~~sh
./scripts/plugins.sh  # Optional local plugin market
./scripts/package.sh
open build/PimTap.app
~~~

Local builds use an ad hoc signature and are not notarized by Apple. To install plugins from the public market, follow the [market setup guide](Plugins/README.en.md#host-on-github) before packaging.

### Tests and documentation

~~~sh
swift test --no-parallel --disable-xctest
swift run NativeSmoke --offscreen
~~~

[Requirements](docs/PRD.md) · [Interaction design](docs/Interaction.md) · [Architecture](docs/Architecture.md) · [Offline demo](docs/prototype/index.html#daily) · [Native validation](docs/NativeValidation.md) · [Updates](docs/Updates.md) · [CI](.github/workflows/ci.yml)

## License

[GNU GPL version 3](LICENSE) (GPL-3.0-only). When distributing the app, retain the license and provide the complete corresponding source as required by the license.
