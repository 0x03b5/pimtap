<img align="right" src="docs/PimTap.png" alt="White rabbit leaping toward a star on a blue background" width="104" height="104">

# PimTap

[简体中文](README.md) · **English**

PimTap is a macOS menu bar launcher. Press a shortcut to find apps by name, pinyin, or initials, search local files, or return to a recent project or browser tab. Everyday searches work offline without an account or plugins.

[Get started](#get-started) · [Search examples](#search-examples) · [Shortcuts](#shortcuts) · [Finder Actions](#finder-actions) · [Translation and chat](#translation-ocr-and-ai-chat) · [Plugins](#features-and-plugin-center) · [Privacy](#data-and-permissions)

## Get started

Requires **macOS 14 or later**. Drag **PimTap.app** to **Applications** and open it from there, or [build from source](#build-from-source). Running a second copy from a disk image or build folder can cause macOS to reopen a different version after an update or permission change.

1. Choose a shortcut such as **⌥⇧Space** and click **保存并试用** (Save & Try). For menu bar access only, choose **仅用菜单栏**, then click the rabbit and choose **显示启动器** (Show Launcher).
2. Type `Calculator` or `jsq` to find Calculator and press Return to open it. Press ⌘/ for Quick Start.
3. Click the rabbit in the menu bar and choose **设置…** (Settings), or press **⌘,** in the main launcher. In **通用** (General), enable Launch at Login or click the current **全局快捷键** (Global Shortcut) to change the launcher shortcut. PimTap starts in Simplified Chinese. Choose **English** under **界面语言** (Language), then choose **Quit and Reopen** in the menu bar. Plugins follow the app language.

**Update PimTap** in **Settings → About → Software Update**. Choose **Stable** for stable releases only, or **Beta** for early builds and newer stable releases. Click **Check for Updates…** or **Check for Beta Updates…**, then confirm to download, install, and restart. Switching back to Stable won’t downgrade your copy. Daily checks are off by default. Checks contact GitHub and its download service. If the Beta feed fails to download, PimTap tries once more using the corresponding GitHub release.

On 0.6.x, choose Check for Updates… to upgrade to 0.7.0. If your build has no update command, download the installer from [Releases](https://github.com/0x03b5/pimtap/releases). See [update instructions](docs/Updates.md#用户操作) (Chinese).

## Search examples

| Input | What to do |
| --- | --- |
| `pdf 报告`, `,项目`, `'预算` | Find files by extension and name, limit the search to folders, or search file contents. Results depend on Spotlight indexing and permissions. |
| `/`, `~/`, `~/Doc` | Browse the local root or your home folder, or filter this level by a partial name. A trailing `/` is optional. Press Return or → to enter a selected folder, ⌘↑ to go up, or Esc to go back. |
| `prj` or `tool` | Press Tab to search recent projects. `prj` covers JetBrains IDEs, Zed, VS Code, and Cursor. `tool` limits results to Toolbox. |
| `gh` | Press Return to open GitHub. Press Tab, type a query, then press Return to search repositories. |
| `bmk` or `tabs` | Press Tab to search bookmarks or open tabs. Select a tab and press Return to switch to its window. |
| `calc` | Press Return to open the calculator, enter `128 × 3.5`, and press Return again to copy `448`. |
| `clip` or `snippet` | Press ⌥V in a text field to open Clipboard & Snippets. Double-click an entry or select it and press Return to paste text or an image. Press ⌘C to copy only, ⌘N to create a snippet, or ⌘S to save a history entry as a snippet. |
| `> pwd` | Review the command and press Return to run it. Ghostty is the default. To use Terminal, go to **Settings → Features → Terminal Settings**. |
| `kill` | Press Return to list running apps. Choose an instance by name or PID and confirm before quitting. Force Quit can discard unsaved changes. |

**Pasting into WeChat.** Press ⌥V in the chat input and select text, a link, or an image. When the action reads **Paste**, PimTap can verify only the window. Check the conversation before double-clicking the item or pressing Return. PimTap requests a single paste. Press ⌘C to copy only.

**Settings → Files → Search home folder** is on by default and includes Desktop, Documents, Downloads, Pictures, Music and Movies. Add Library separately. macOS may request access. Review permissions in **System Settings → Privacy & Security → Files & Folders**.

Type a path to browse local folders outside your search scope. Exclusions and macOS permissions still apply. If a path is unavailable, you can browse the nearest accessible parent. Direct browsing leaves your search folders, recent items and ranking history unchanged.

**Web search.** Type `tela studio` in the main field and press Option-Return or choose **Search with Google** from **All Sources**. When there are no matches, you can also click the search button in the window. Return still runs the selected action. Under **Settings → Browsers**, choose a browser and a web search engine. PimTap defaults to Google and the system browser. You can select Bing, Baidu, DuckDuckGo, a website shortcut with a search template, or Off. No bookmark or tab access is required. Only an explicit web search sends your query to the browser, which may record it in its history.

**Website shortcuts.** In **Settings → Browsers → Website Shortcuts**, add, edit, or delete sites. Enter a name, an alias, and an HTTPS URL. To enable search, add a template such as `https://github.com/search?q={{query}}&type=repositories`. Use `{{query}}` exactly once as the entire value of a named query parameter. With keyboard navigation enabled, press ⌃Tab to enter. Press Esc to return. Shortcuts stay on this Mac and require no bookmark or tab access. URLs are previewed locally. Your browser may record submitted URLs in its history. [Usage and limitations](docs/WebsiteShortcuts.md)

Open **Settings → Browsers**, choose a browser from the list, and enable bookmarks and tabs independently. Press ⌘F to filter browsers and Esc to return to the same row. Both start off. Choose **Global Search** to find matches by title or part of a domain such as `gitlab.` in the main search field. Press Return on an open tab to switch to it. With **Command Only**, use `bmk` or `sq` followed by Tab for bookmarks, or `tabs` followed by Tab for tabs. With keyboard navigation enabled, press ⌃Tab instead. You can also use the sources menu. Chrome and Edge support tabs in regular windows. Safari supports bookmarks only. Select `Bookmarks.plist` manually.

Try this in the [offline demo](docs/prototype/index.html#daily).

**Limit tab search.** Set Chrome tabs to **Command Only** in Browsers. Search `atlas 评审` at the root to find work bookmarks. Enter Open Tabs from the source menu to find the original window. See [launching, pins, and sources](docs/Interaction.md#唤起固定与来源设置).

## Shortcuts

| Keys | Action |
| --- | --- |
| ↑ ↓ / ← → / ↩ | Select a result, choose an action, and run it. While editing text, press ↓ to return to the list. |
| Tab / ⇧Tab | Enter or leave a search scope. With Tab keyboard navigation enabled, use ⌃Tab to enter and Esc to go back. |
| ⌘D / ⌘Y | Pin or unpin a local item / preview a file with Quick Look. |
| ⌘O | Choose an app to open the selected file once. Select **Also set as the default app** to use it for all files of this type after the file opens successfully. macOS may ask for confirmation. |
| ⌥↩ | Search the web for the current query in the main field or All Sources. |
| ⌘↩ / ⌘C | Reveal a file in Finder / copy a path or URL. Selected text takes priority when copying. |
| ⌘R / Esc | Refresh results / go back or close the panel. |

Assign aliases or global shortcuts to frequently used results and manage them in **Settings → Features → App Aliases & Shortcuts**. File, folder, and bookmark bindings appear below the apps.

## Screenshots and pins

Choose Screenshot in the menu bar or search for `shot` or `截图` and press Return. In Settings → Features, click Configure next to Screenshot to set a global shortcut such as ⌃⇧S and change or reset the save folder. Screenshot is enabled by default with no shortcut assigned. Turning it off hides the menu and search commands, releases the shortcut and closes the pinned image. Saved files and settings are preserved. Allow screen recording when prompted and reopen PimTap if needed.

- Press the screenshot shortcut while the PimTap menu or a submenu is open to capture it. Click a highlighted menu to select it, double-click to copy, or drag across both menus. The shortcut also captures Settings, the launcher, software update windows, and the Open With dialog, including its expanded app menu. You can use it without pinning the launcher. Choosing Screenshot from the menu or running `shot` still hides the menu and any unpinned launcher. Finish recording a shortcut, composing text or handling other settings dialogs first.
- Click the highlighted window or drag on one display to select an area. Turn off **Automatically detect windows** in Screenshot settings to start with manual selection. Window and Screen remain available. The toolbar follows the selection and moves above it when space below is limited. Overlapping objects may appear in a window capture. Resize before adding rectangles, ellipses, arrows, pen strokes, text or solid redactions. ⌘Z undoes and Esc backs out one step.
- Double-click inside the selection or press Return or ⌘C to copy a PNG. After annotating, press Esc to return to Move before double-clicking. ⌘P pins it above other apps. Drag to move, scroll to zoom, double-click to restore scale and use the slider for opacity. Close sensitive pins promptly. Locking, sleeping or switching users clears the session.
- ⌘S saves to `~/Pictures/截图` and numbers duplicate names. ⇧⌘S chooses a location and name for one export, including after a failed save. Images are processed locally. With clipboard recording on, copying a screenshot, pinned image or scrolling screenshot adds it to local history. Saving or sharing alone does not. If the image exceeds history limits, PimTap still copies it and tells you it was not recorded.
- Click **AirDrop** next to **Save As** and choose a device in the system window. Share the annotated selection, a pinned image, a finished scrolling capture or an animated GIF without saving first. Cancel to return to editing or previewing. If the system window closes without restoring your screenshot, press the screenshot shortcut again.
- Before annotating, choose scrolling capture and scroll down slowly with overlap. Avoid sticky headers, animated or repeated content. If alignment fails, scroll back slightly and check the preview before finishing. Alternatively choose GIF at 10, 15 or 24 fps. Return starts or stops and Space pauses or resumes. GIFs are silent and limited to 15 seconds. Large selections are downscaled.

## Finder Actions

In **Settings → Features → Finder Actions**, click **Manage Extensions…** and enable **PimTap** in System Settings. In a narrow window, the Features tab is labeled **Tools**. For the development build, enable **PimTap Dev**. Return to Settings to check the status. In Finder, right-click a file, a folder, or the window background and open the corresponding PimTap menu.

- **Copy Absolute Path** preserves spaces, quotes, and non-Latin characters. With multiple items selected, this is the only action. It copies one path per line in Finder’s order. PimTap excludes these copies from its clipboard history.
- **New File** creates a text, Markdown, Word, Excel, PowerPoint, or shell file (`.txt`, `.md`, `.docx`, `.xlsx`, `.pptx`, `.sh`). Right-click the background to create it in the current folder, a folder to create it inside, or a file to create it alongside. Name conflicts get a number. Press Return in Finder to rename the new file. Blank Office templates are bundled. Scripts start without execute permission.
- **Open In** lists installed, verified apps that can handle the selection. Supported apps include VS Code, Cursor, Zed, Sublime Text, Xcode, JetBrains IDEs, Terminal, Ghostty, and iTerm2. Editors open folders or suitable text and source files. Terminals receive a folder or the selected file’s parent directory and never run the selected file. On first use or after installing an app, reopen the menu to see refreshed results.

The extension and its bundled service work locally. macOS may request access to protected locations. If a save panel appears, confirm the filename in the original folder or cancel to stop. Creation is unavailable on read-only volumes, on links, and inside packages. Disable the extension in the same system panel at any time. File search remains available. The development and release builds have separate switches. If the menu disappears after a rebuild, check the switch again. [Scope and verification](docs/FinderAssistant.md)

## Translation, OCR and AI chat

Click the PimTap menu bar icon to see enabled actions and their shortcuts or keywords. Under **Settings → Features**, open **Screen OCR**, **Translate** or **AI Chat** to launch each action or record its own shortcut. Shortcuts start unassigned. Screen OCR requires screenshots. Screenshot translation also requires translation.

| Command | Usage |
| --- | --- |
| `translate` or `fy` | Start typing as soon as the panel opens. Return translates and Shift+Return inserts a line. Input method candidates take priority. Chinese defaults to English and English to Simplified Chinese. You can override either language. After submitting, use ↑↓ to select a translation and Return to copy it. |
| `seltr` | Select text in an editor, browser or other app and press the Translate Selection shortcut. Select new text and press it again to refresh. Requires system permission. |
| `ocr` or `jtocr` | Drag to select a screen region and release to run Vision locally. Review, select, copy, translate or ask AI about the text. |
| `jtfy` | Release the selection to run local OCR and translate with all enabled providers. Press Esc once to close the results or click “Review Text” to review the recognized text. Capture requires Screen Recording. In a regular screenshot (`shot`), you can apply solid masks first, then choose OCR or Translate from the toolbar or by right-clicking the selection. Return still copies the image. |
| `chat` or `ask` | Open a conversation. ⌘↩ sends ordinary questions immediately, including the first message. Esc stops and ⌘N starts a new chat. When the legacy AI Quick Chat plugin is enabled it retains `ask`. Use `chat` or disable that plugin. |

- Allow the current app in **System Settings → Privacy & Security → System & App Protection Override**. This is called **Accessibility** on macOS 26 and earlier. The development build needs its own permission and may need to be added again if its signing identity changes. Choose **Quit and Reopen** in the menu bar to restart the app. If the app does not expose the selection, PimTap tries sending ⌘C once to the original window, reads only the new copy for translation and attempts to restore the previous clipboard. This may require paste permission. Other clipboard managers may record the copy. Type manually for secure or copy-restricted fields.
- Click the speaker beside the original text or next to a translation’s Copy button to hear it in the corresponding language. Click again or press Esc to stop. Playback uses macOS voices and requires no model setup.
- Enable and order providers in **Settings → Features → Translate → Translation Settings**. After typing or editing, press Return or click Translate to submit the text to all enabled providers in parallel. Selection and screenshot translation still start automatically. Google and AI receive the source text and required parameters automatically and may retain text or charge fees. Images stay local. Apple Translation requires macOS 15 or later and installed languages. Google Cloud Translation needs a separate key.
- All pages support screenshots by default. AI chat, history, translation, OCR, model settings and confirmations stay visible when focus changes. Capturing never submits or confirms a request. Secret fields stay masked. Close any private pages before sharing your screen. Shortcut recording and a capture already in progress take priority.
- Add connections in **Settings → Models** and select them separately in translation and chat settings. Each AI feature requires a configured model. Screen OCR, Apple and Google work without one.
- In the question field, use ⌘V to paste or open the clipboard shortcut (⌥V by default), select a history item or snippet and press Return to insert it. Use ⌘A to select all, ⌘C to copy and ⌘X to cut. Pasting leaves the draft unsent.
- Enable **Multimodal model (image input)** in **Settings → Models** and save. Existing connections default to off. Choose **Add Image** or paste a screenshot. Each question can contain one image, with or without text. Press ⌘↩ to review the image, question and destination before confirming. Only the selected model receives the image and its provider may retain it or charge fees. Chat history, follow-ups and web search exclude the image.
- Enter a name, protocol, base URL and actual model ID. For example, use `http://127.0.0.1:8000/v1` with your deployment’s port. Chat Completions appends `/chat/completions` and Responses appends `/responses`. Only `127.0.0.1` and `[::1]` allow HTTP and optional authentication. A loopback service may relay requests. Other hosts require HTTPS and an API key. Assign connections per feature. Keys stay in Keychain.
- In **Settings → Features → AI Chat → AI Chat Settings → Web Search**, choose Tavily or Brave Search and enter its API key. Keys are stored separately in Keychain. Alternatively, enter the address of a JSON-enabled SearXNG instance. The /search suffix is optional. Only loopback hosts can use HTTP. **Ask with Search** previews the current question and provider, then previews the model request with context and up to five search results. Search providers may log or charge for queries. Source titles and URLs stay with the answer. Excerpts are excluded from subsequent requests. **Send** skips search. Messages with OCR or translation quotes and recovered questions still open a review.
- Chats clear on close by default. Optional encrypted local history lasts 1, 7, 30 or 90 days from the last completed exchange. Reopen within 30 minutes to resume a saved chat. More than 30 minutes after the last completed reply, sending starts a new chat without prior context, even if the window stayed open or you opened an earlier chat from history. Optionally keep unsent drafts of saved chats for 30 seconds. Up to 8 recent complete exchanges fit within a character budget. Uncheck context to send only this question. External quotes start a new chat. Temporary chats stay in memory. Stopping or deleting local history cannot recall requests. Settings exports exclude connections and chats.

[Design and verification](docs/LanguageTools.md)

## Features and Plugin Center

Toggle Calculator, Terminal, and Screenshot under **Settings → Features**. Open **Clipboard & Snippets** to toggle each feature separately, set the shared panel shortcut, or manage history and snippets. In **Plugin Center → Marketplace**, review permissions and install a plugin. Enable it under **Installed**, then type its command and press Return. You can also import signed `.pimtapplugin` files.

| Command | Plugin | Data use |
| --- | --- | --- |
| `ask` | AI Quick Chat | Supply an HTTPS endpoint, model, and key. In version 3 or later, check **Multimodal model** to paste images. Confirm before sending. Providers may retain content or charge fees. |
| `json` | JSON Formatter | Validate, indent, or compact JSON offline. |
| `fx` | Currency Converter | Fetch public rates from `api.frankfurter.dev` on demand. Amounts stay on your Mac. Rates are for reference only. |

[Plugin market and downloads](https://github.com/0x03b5/pimtap-plugins/blob/main/README.en.md) · [Develop and publish plugins](Plugins/README.en.md)

## Keep Awake and cleaning

- `wake 4h` keeps your Mac awake for four hours. Use `wake off` to stop early. Closing the lid still puts your Mac to sleep.
- `lid 4h` requires a supported Mac on external power and a signed, notarized background service approved by an administrator. It temporarily changes system-wide sleep settings. Keep the Mac ventilated and stop protection before packing it away. [Lid protection and recovery](docs/LidService.md)
- `screen` turns off the display. `kb` pauses keyboard input for five minutes. Wait for **Ready to clean**, avoid the power and Touch ID keys, and click **End** to stop early.

## Data and permissions

- **Search queries** stay on your Mac. Settings and ranking data live in `~/Library/Application Support/PimTap/`. Pause or clear learning in **Ranking & Privacy**.
- Grant **permissions** as needed in **System Settings → Privacy & Security**. Browser and terminal control use Automation. Selection translation, automatic paste and keyboard cleaning need **System & App Protection Override** (**Accessibility** on older systems). If bookmarks are inaccessible, grant access to the browser folder first. Full Disk Access is optional.
- **Clipboard history** is off by default. Press ⌥V and open **… → History Settings…** in the upper right. Default filters skip some password apps and marked sensitive items but can miss unmarked passwords. Select **Record copies without filtering** and save to ignore sensitive, temporary and autogenerated flags, secure input state and app exclusions when recording. Passwords, keys and codes may remain in plain text on this Mac even after the source app clears the clipboard. Turning filtering back on leaves earlier entries in history until you delete them or they expire.
- **Recording limits** apply only to new copies while recording is on. System clipboard permissions still apply. History supports single text, link and image items. It does not read file contents or record history pastes again. Text is limited to 512 KiB, images to 6 MiB and 24 megapixels, and history to 24 MiB in total. Automatic paste safety checks stay in place.
- **Terminal history** search is on by default and reads Bash or Zsh history only in command mode. Turn it off in Terminal Settings.
- Export **settings** manually or enable automatic backups to iCloud Drive. Paths and aliases are stored in plain text. Back up snippets separately and review logs before sharing. [Backup and restore](docs/Architecture.md#配置备份与恢复) · [Troubleshooting](docs/Diagnostics.md)

## Build from source

Install the Command Line Tools with Swift 6, then run these commands from the project root.

~~~sh
./scripts/package.sh
open "build/PimTap Dev.app"
~~~

By default, the script builds **PimTap Dev** (`org.pimtap.app.dev`). Its settings, clipboard history, plugins and logs are separate from the installed release. It does not check for app updates. Choose different global shortcuts if you run both copies.

For repeated development on one Mac, run [`./scripts/setup-dev-signing.swift`](scripts/setup-dev-signing.swift) once, then continue using `./scripts/package.sh`. Setup creates a local self-signed certificate with a non-exportable private key in the login keychain. The app, Finder extension and XPC service each pin their own identifier and the same certificate fingerprint. macOS may ask for permission again at the first switch. Keep the certificate and local fingerprint file. Packaging stops if the configured identity is unavailable. See [local development signing](docs/Updates.md#本机开发签名).

Use `./scripts/package.sh --release` to build `build/PimTap.app` with the release identity and both update channels. The first release build downloads and verifies Sparkle. Set `PIMTAP_UPDATE_REPOSITORY=off` to omit the updater. Install the release in Applications before launching it.

Starting with 0.7.0-beta.5, official betas use a fixed self-signed certificate. macOS may ask you to grant screen recording or other permissions again when you first switch. No certificate installation is required. Local builds default to ad hoc signing until configured. Neither build is notarized by Apple. By default, PimTap downloads verified plugins from GitHub on demand. Both Apple silicon and Intel builds include a signed catalog snapshot for their architecture. No separate plugin folder is needed. See [local market testing](Plugins/README.en.md#try-a-local-market).

### Tests and documentation

~~~sh
swift test --no-parallel --disable-xctest
swift run NativeSmoke --offscreen
~~~

[Requirements](docs/PRD.md) · [Interaction design](docs/Interaction.md) · [Architecture](docs/Architecture.md) · [Offline demo](docs/prototype/index.html#daily) · [Native validation](docs/NativeValidation.md) · [Updates](docs/Updates.md) · [CI](.github/workflows/ci.yml)

## License

[GNU GPL version 3](LICENSE) (GPL-3.0-only). When distributing the app, retain the license and provide the complete corresponding source as required by the license.
