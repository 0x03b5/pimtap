<img align="right" src="docs/PimTap.png" alt="A white rabbit leaping toward a star on a blue background" width="104" height="104">

# PimTap

**English** · [简体中文](README.zh-CN.md)

PimTap is a macOS menu bar launcher built with Swift 6 and AppKit. Find apps by name, Chinese characters, pinyin, or initials. Search local files with Spotlight, reopen recent projects in JetBrains IDEs, Zed, VS Code, or Cursor, and optionally search bookmarks and open tabs. Everyday searches work offline without an account or plugins.

> This repository contains the source for the **0.5.0 core launcher**. The [separate plugin market](https://github.com/0x03b5/pimtap-plugins) requires a host with plugin support. In this snapshot, Plugin Center and clipboard history are available only in the offline prototype.

**Try it in 0.5.0.** Open the launcher and press ⌘/ for the quick guide, or try the offline project demo in the source tree ([`docs/prototype/index.html#projects`](docs/prototype/index.html#projects)). Type `tool` and press Tab to search recent projects in Toolbox. If you remember only the project name, type `prj` and press Tab to search across editors.

[Get started](#run-the-macos-app) · [Keyboard shortcuts](#everyday-shortcuts) · [Plugin market](https://github.com/0x03b5/pimtap-plugins) · [Privacy](#data-and-permissions) · [Tests](#testing-and-validation) · [Documentation](#documentation)

## Run the macOS app

PimTap requires macOS 14 or later. If you already have a local build, double-click **`build/PimTap.app`** in Finder. To build from source, install the macOS Command Line Tools with Swift 6 and run these commands from the project root.

```sh
./scripts/package.sh
open build/PimTap.app
```

The packaging script builds in Release mode, generates the app icon, and verifies the ad hoc signature before replacing the previous bundle. It also exports a 1024 × 1024 icon to `build/PimTap.png`. The default build needs no external Swift dependencies or full Xcode installation. It was tested on Apple Silicon with macOS 27.3 and Swift 6.4.4. Local builds are for testing and have not been notarized by Apple.

**Check the running version at the top of the menu after updating.** If the old build is still running, choose **Quit PimTap** before opening the new bundle. Rebuilding leaves the old process in memory, and double-clicking can bring it back. Look for a rabbit in the menu bar from build 10 onward. Earlier builds used a magnifying glass.

1. **Choose a shortcut.** Try ⌥⇧Space. PimTap registers it when you select **Save and Try**. You can record a different key combination or choose menu bar access only. If another app or macOS already uses the keys, choose another combination. PimTap preserves the existing binding.
2. **Search for an app.** Type `Finder` and press Return to open it or switch to it. The next invocation starts with an empty field. For Chinese app names, try `jsq` for Calculator, `bwl` for Notes, or `yinyue` for Music.
3. **Find the launcher again.** Click the rabbit and choose **Show Launcher**. The same menu lets you change the shortcut, refresh apps and bookmarks, or quit. The rabbit hops once on hover unless Reduce Motion is on. Moving away or opening the menu stops the animation. PimTap stays out of the Dock. Press **⌘,** in the panel to open settings.

To start quietly from the command line, run `open -g build/PimTap.app --args --background`. Even before shortcut setup, this starts in the menu bar and leaves your settings unchanged.

### Upgrade from an earlier version

Quit Keyaroo or an earlier Launcher build first to avoid shortcut conflicts. If `~/Library/Application Support/PimTap/` does not yet exist, PimTap copies settings and ranking data from the neighboring `Keyaroo/` directory, checking `MacLauncher/` only if Keyaroo is absent. It keeps the sources separate and preserves originals and existing PimTap data.

If old settings are damaged, unreadable, or redirected to another file, PimTap pauses migration and runs read-only. Repair the original settings, quit, and reopen to retry. macOS tracks login items by app identity. Check the status under General after a rename. PimTap leaves registration unchanged.

Chrome and Edge now support macOS Automation. Existing search scopes carry over. You can use Automation without a browser extension, and existing PimTap Bridge connections still work.

### Launch at login

Open **Settings → General → Launch at Login** from the rabbit menu or press ⌘, in the launcher. Registration is off by default. Toggling it registers or removes only PimTap's login item. After login the app stays in the menu bar. Manual launches are also quiet after setup. Use your shortcut, choose **Show Launcher**, or reopen the running app to search.

The switch reflects the registration of the current copy. If macOS requires approval, open **Login Items** from settings, allow the app, then return to refresh the status. Turning it off leaves the current process running. Run the signed `PimTap.app` from its permanent location. The standalone Swift executable cannot register.

**If registration fails after a move or rebuild**, quit the old copy and open the one you intend to keep, such as `/Applications/PimTap.app`. An ad hoc signature may change between builds. Remove stale PimTap entries from **Open at Login** with the minus button and try again. If no entry appears and registration still fails, use the plus button to add the current copy manually.

### Everyday shortcuts

| Task | Keys or input |
| --- | --- |
| Quick guide | Press ⌘/, click the question mark in an empty launcher, or use the menu bar. Select with ↑↓ and press Return. |
| Select a result and action | ↑↓ selects a row. ←→ chooses an action at the bottom. Return runs it. Click the text to move the caret with ←→, then press ↓ to return to the row. |
| Use numbered shortcuts | Hold ⌘ to see numbers on fully visible rows. ⌘ plus a number runs the default action. With no selection or multiple targets for one URL, it only selects. ⌥ plus a number selects an action. |
| Pin and organize | ⌘D toggles a local pin. Press ↓ or ↑ in an empty field to expand Quick Access. ⌘↑ and ⌘↓ reorder pins. General can also show the last five items. |
| Assign from a result | Choose **Set Alias** or click the keyboard icon in the preview. Exact aliases take priority. You can also bind files, folders, and bookmarks here and manage them under Shortcuts. |
| Change scope | Use the source menu next to the field. Tab enters a folder, browser, or editor's recent projects. ⇧Tab returns. With Tab navigation enabled, use ⌃Tab to enter and Esc to go back. |
| Work with files | ⌘Y opens Quick Look. Space or Esc closes it. ⌘O chooses an app once. ⌘↩ reveals the item in Finder. ⌘C copies selected text first, otherwise the path or URL. |
| Refresh or go back | ⌘R refreshes. ⌘↓ jumps to new results. Esc leaves the editor, scope, or panel one level at a time. Confirmation dialogs default to Cancel. Use Tab and Return to confirm. |

Mixed search puts exact aliases and scope commands first, then sorts by cumulative open counts across queries and scopes. Ties favor tabs, bookmarks, apps, folders, then files. After you select or scroll, late results go to the end. General also offers Apps First and Documents First. In either mode, press Space at the empty root to switch temporarily.

During composition the input method handles candidate selection. Opening, revealing, or copying closes the unpinned panel. Canceling or copying can return focus to the original app. Failures keep the query. Clicking away clears an unpinned launcher and leaves focus in the new window. Pin the panel at the top right to retain results. Settings pause search and restore the original item and any still-valid action on return.

### Find recent projects

Search for an app and select a result marked **Recent Projects Tab**. **Press Tab, enter a project keyword, and press Return.** Return on the app row opens or switches to the app. You can also click the Tab button or a project in the preview.

| Query | Scope after Tab |
| --- | --- |
| `tool`, `Toolbox`, `工具箱` | JetBrains Toolbox groups projects by detected local JetBrains IDE. |
| `idea`, `ws`, `py`, `go`, `dg`, etc. | Recent projects for the selected IDE version. |
| `zed` | Local single-folder workspaces for the selected Zed channel. |
| `vscode`, `VS Code`, `cursor` | Each app's recent local folders. VS Code Insiders and Stable stay separate. |
| `prj`, `proj`, `项目`, `xm` | All supported editors. You can also use **All Sources → Recent Projects** or press Return on the command. |

- At the root, `py` can show both PyCharm and Python files. Select PyCharm and press Tab for projects. Use `py keyword` or type `py` in the file scope for Python files only. Exact custom aliases take priority.
- Filter by project name, pinyin, initials, path fragment, or editor name. ↑↓ selects, Return opens in the matching editor, ⌘C copies the path, ⌘↩ reveals it in Finder, and ⌘R rescans editors and reloads recent projects. ⇧Tab or Esc returns to the app. Use **⌃Tab** to enter scopes with Tab navigation enabled.
- Combine editor and project names. If Zed and VS Code both list PimTap, try `pt` and select a row, or narrow it to `zed pt`. Across editors, the initial selection stays empty when the top directory matches multiple editors or equally ranked projects have the same name. Use ↑↓ or ⌘ plus a number, then Return. Parent folders help distinguish duplicates.
- In one editor's preview, click the folder button or press ⌘O in its scope to open a new local folder without adding a search root. Press ⇧⌘O on a project to choose another editor once. In the aggregate list or on a folder result use ⌘O. Check installation paths and recent-use labels. Focus starts on Cancel. Press ↓ or Tab to choose an editor and Return to confirm, or click it directly. System defaults stay unchanged.
- PimTap reads recent projects only when you select the editor, enter its scope, or search across editors. Filtering reuses an in-memory snapshot. Only available projects inside the file search scope appear. Add protected locations or folders excluded from home search under **Settings → Files**. Before opening, PimTap verifies the editor, recent entry, and target again. If they changed, it stops and keeps the query.

JetBrains projects come from `~/Library/Application Support/JetBrains/<version>/options/recentProjects.xml`. Rider also supports `recentSolutions.xml`. Zed uses read-only queries for the latest 500 local single-folder records in `~/Library/Application Support/Zed/db/0-<channel>/db.sqlite`. Stable, Preview, and Nightly stay separate. VS Code, Insiders, and Cursor read up to 500 recent folder entries from `User/globalStorage/state.vscdb` in each standard profile. Entries without timestamps keep their original order. Remote connections, temporary windows, individual files, multi-root workspaces, nonstandard data locations, unsaved records, and unsupported formats may be absent. PimTap leaves editor history untouched and excludes projects from recents and ranking.

### Use the local calculator

Enter `calc`, `计算`, or `jisuan`, press Tab or Return, and try `128 × 3.5`. Return or ⌘C copies `448`. Press `=` to reuse the result, then ⌘Z immediately to undo. Parentheses, decimals, full-width symbols, and the four basic operations are supported. Approximate results indicate rounding and show up to 12 decimal places. Division by zero and incomplete expressions leave the panel open and the clipboard unchanged.

Inline calculation under **Settings → General** is off by default. Only complete expressions produce results. Plain numbers, common dates, ticket numbers, versions, URLs, paths, and exact aliases remain searchable. For example, `12-22` stays a query. Use `12 - 22` or enter the calculator to subtract. After inserting a result with `=`, press ⌘Z immediately to return to the original launcher query. The calculator runs locally without Spotlight, browser access, ranking, history, or recents.

### Back up settings and move to another Mac

Open **Backup & Restore** from the menu bar or settings. Automatic backup is off by default. Manual import and export work without iCloud.

- **Manual export.** Choose **Export Settings…** and select search roots, excluded folders and rules, pins, and app bindings in the preview. Each app's alias and shortcut travel together. The file includes general settings and the launcher shortcut. Store the plaintext JSON in a trusted location.
- **Automatic backup.** Choose **Select Folder and Enable…** and pick a private iCloud Drive folder, such as `PimTap Backups`. The first backup runs immediately. Later changes save after about two seconds. All eligible app bindings are included, even private aliases added later. Before enabling, choose whether to include search roots and pins, and whether to include exclusions. Both options default on for new setups. Upgrades keep previous choices and require you to enable newly introduced options. Changing them leaves old backups intact. Manual selections apply once.
- **Versions.** Choose **Back Up Now** before making changes. Each Mac keeps its latest ten automatic backups from the current activation, named with a UTC timestamp and random ID. Manual exports, other devices' backups, edited files, and cloud-only files are preserved. PimTap shows local write time. Check Finder for upload progress or errors. Disabling backups leaves existing files in place. Disable and reselect to change folders.
- **Restore and undo.** Choose **Restore from iCloud…** or **Import Settings…**, then select the JSON file. Download cloud-only files in Finder first. You can restore on a new Mac without enabling automatic backup. The preview selects confirmed roots and new aliases. Choose other differences individually and confirm to apply them together. Unselected settings and app bindings absent from the file stay intact. Deselect conflicting shortcuts and retry if registration fails. Before quitting, use **Undo Last Import**. Fields edited since import keep their latest values.

| Setting | Restore behavior |
| --- | --- |
| Search mode, initial expansion, pointer screen, Tab navigation, inline calculation, thumbnails, ranking switch | Review and confirm individual settings. |
| Launcher shortcut, app aliases, and app shortcuts | Match apps by identifier. Skip missing or ambiguous copies, invalid identities, and shortcut conflicts. |
| Search roots added in Files | Select the original or replacement folder in the system picker. Unselected roots stay out. |
| Pinned apps, files, and folders | Place selected pins first in backup order, keeping other local pins up to 20 in total. |
| Excluded folders | Select individually. Merge without duplicates and keep existing exclusions. Child paths follow remapped roots. |
| Exclusion rules | Select suffixes and folder names independently. A selected category replaces its local rules. Selecting None clears it. |
| Login items, home search, additional app directories, browser settings and sources, permissions, recents and their switch, file and bookmark bindings, history, ranking data, and keys | Stay on the device, along with automatic backup status, folder, and version history. |

**Move folders and pins.** A backup stores paths, app IDs, and order. Move file contents separately and grant access on the destination Mac. The home directory appears as `~`. Suppose you searched `~/Projects` and pinned `~/Projects/资料/说明.pdf`. Move the files, select the old root during import, choose `~/工作` in the system picker, then select `~/工作/资料/说明.pdf` in the preview. Existing in-scope paths are reused. Missing, excluded, undownloaded, or out-of-scope pins appear as skipped. Check paths carefully when names match.

**Restore exclusions.** After mapping `~/Projects` to `~/工作`, the exclusion `~/Projects/缓存` becomes `~/工作/缓存`. Select exclusions in the preview. If the change would remove local pins, recents, or file and folder bindings, PimTap shows the affected count and asks again. Original files stay intact. If a local rule blocks a pin preview, restore the rules first and import the pin afterward.

Ranking & Privacy can still export the older shared preferences format containing only Quick Access expansion, Tab navigation, and app aliases. PimTap accepts legacy files. Limits are 256 KiB, 256 app bindings, 256 search roots, and 256 excluded folders. Avoid copying `settings.json` directly. See backup design and error handling ([`docs/Architecture.md#配置备份与恢复`](docs/Architecture.md#配置备份与恢复)).

### Local files

- Spotlight searches your home directory by default, excluding Desktop, Documents, Downloads, Pictures, Music, Movies, and Library. Add locations under **Settings → Files → Search Folders**. You can turn off home search, search only selected folders, or exclude paths, suffixes, and folder names. macOS may request permission for protected locations.
- Try `pdf 报告` for a suffix and name, `,项目` for folders, or `'预算` for content. Spotlight results depend on indexing, file types, and permissions. Pinyin matching works on the returned candidates.
- Select a folder and press Tab to search descendants. Press ⌃↩ for the current folder only, where you can filter actual entries by Chinese characters, pinyin, or initials. Press → to enter a child. With an empty field, ← or ⌘↑ goes to an accessible parent. Use **More** to continue a partial listing.
- Enter an allowed absolute path or a path starting with `~/`. Return browses the folder, Tab searches descendants, and ⌘↩ opens a selected folder in Finder in current-folder mode. Start with a dot to filter hidden items. Path browsing stays out of recents and ranking. Press ⌘R to reload.
- Local image and PDF thumbnails load on demand. Disable them in Files settings. PimTap verifies the volume and item before acting. Replacements, symbolic links, cloud placeholders, and network volumes can restrict or stop actions. PimTap never mounts volumes or downloads files automatically. Check executable scripts and installers in Finder first.

### Bookmarks and open tabs

Enable bookmarks and open tabs independently under **Settings → Browser Sources**. Both start off. Choose direct search to enter part of a domain such as `gitlab.` or a title. Press Return on an open tab to switch to it. With scope-only search, use `bmk` or `sq` followed by Tab for bookmarks, or `tabs` followed by Tab for tabs.

**Chrome and Edge tabs.** On first search or when checking Automation permission, macOS asks to let PimTap control the running browser. Allow access without installing an extension or enabling developer mode. If previously denied, allow the browser under **System Settings → Privacy & Security → Automation → PimTap** and press ⌘R. Searching leaves closed browsers closed.

PimTap reads only HTTP(S) tab titles, URLs, and window and tab IDs from regular windows. It excludes private windows, page contents, cookies, and history. Before switching, it verifies the browser process, window, tab, and complete URL. If a window or tab changed, refresh and select again. Automation cannot reliably identify profiles by name, so identical URLs appear separately by window.

**Bookmarks.** PimTap automatically reads `Bookmarks` and `AccountBookmarks` from Chrome and Edge's `Default` and numbered `Profile` directories. Refresh sources after creating a profile. If no web bookmarks load or parsing fails, PimTap also checks the current profile via Automation during search. These fallback bookmarks last only for that search and cannot receive aliases or shortcuts.

If tabs work but the bookmark count is zero, check Browser Sources for restricted folder access. Select **Grant Bookmark Folder Access…**, keep the Chrome or Microsoft Edge directory selected by macOS, and allow reading. PimTap refreshes regular profiles. macOS manages Automation and file access separately. Disabling bookmarks or limiting them to selected files clears the saved directory grant.

If an account is missing, check the loaded count. Use **Choose Bookmarks…** to select an entire profile such as Default or Profile 1, including both local and account bookmarks, or select individual files. Manual selection limits the search to those files. Remove all selections to restore discovery. For Safari, choose `Bookmarks.plist` manually. Exported UTF-8 Netscape bookmark HTML also works. Files are read-only with a 24 MiB limit each. The browser chooses the profile and account when opening a bookmark.

**Open a page.** Return opens the selected bookmark in the system default browser. The preview flags unencrypted HTTP URLs. Pick an installed browser under **Browser Sources → Open Web Pages With** for a PimTap-only preference. Removing it restores the system default. Press ⌘O to choose another browser once.

When a complete HTTP(S) URL matches multiple known targets, select a row before pressing Return. A partial tab list requires manual selection even with one result. Press ⌘R to refresh. If a tab closes and reopens at the same URL while settings are open, select it again. With no exact match, choose an installed browser to open a new page. Your preferred browser comes first.

Bookmarks and open tabs at the same URL appear separately. Visible Chrome and Edge tabs use locally cached favicons with a browser badge, falling back to the browser icon. Only visible rows and previews request icons locally. URLs are never sent to sites or third parties for icons. Safari currently supports bookmarks only because private windows cannot be reliably excluded from tab queries.

### Data and permissions

Queries stay on your Mac. The launcher keeps no clipboard history. Explicit actions such as copying a path or opening a web page can write to the clipboard or pass a target to another app. Only enabled browser sources use Automation. No Accessibility or Screen Recording permission is required.

**Full Disk Access is optional.** If granting a browser folder still leaves data inaccessible, open **Full Disk Access…** in Browser Sources and add the running PimTap copy in System Settings. Use **Show PimTap in Finder** to locate it. This permission also grants access to other protected data. Returning refreshes sources. Quit and reopen if macOS asks. Reading and switching tabs still needs Automation separately.

Local data lives in `~/Library/Application Support/PimTap/`. The `settings.json` file stores explicit preferences, directories, pins, optional recents, shortcuts, aliases, bookmark locations, and optional read-only browser grants. Tab titles and URLs stay in session memory. Ranking is on by default. Successful opens and app activations count even through Quick Access, aliases, or dedicated shortcuts. Tab switch counts stay in memory. The `ranking.json` file holds keyed item digests and cumulative counts. The local `ranking.key` has mode 0600. Someone with both files may infer frequently used items. Inspect or clear individual counts in the ranking explanation, or pause, undo, or clear learning in Ranking & Privacy.

### Testing and validation

GitHub Actions ([`.github/workflows/ci.yml`](.github/workflows/ci.yml)) runs on pushes to `main`, pull requests, `v*` tags, and manual dispatch. It checks the extension, offline prototypes, Swift tests and benchmarks, offscreen native interactions, packaging, and signatures. Run checks requiring a live desktop, permissions, or an index locally.

Tagged and manual runs retain test artifacts for 14 days, including the ad hoc signed app, source at the same commit, and `SHA256SUMS`. Extract them and run `shasum -a 256 -c SHA256SUMS`. Tags must match the app version, such as `v0.5.0` or `v0.5.0-beta.1`. The workflow leaves release publication to maintainers. These builds lack Apple notarization.

```sh
swift test --disable-xctest
node --test Tests/BrowserExtension/tabs.test.mjs
swift run NativeSmoke
swift run NativeSmoke --offscreen --project-open
swift run NativeSmoke --routes --require-spotlight
swift run NativeSmoke --require-spotlight --project-open --cycles --launch
# Run ./scripts/package.sh first
swift run NativeSmoke --packaged-startup --project-open
PIMTAP_BENCHMARK=1 swift test -c release --no-parallel --disable-xctest --filter benchmark
```

Swift tests use Swift Testing. Extension tests require Node.js. With Playwright Core and Google Chrome installed, run `node Tests/Prototype/run.mjs` for offline prototype tests or `node Tests/ChromeIntegration/run.mjs` for legacy extension compatibility. Both use isolated profiles.

Native smoke tests briefly show AppKit windows, register and release shortcuts, and use isolated directories and a dedicated pasteboard. Login switches use simulated system state. Full focus tests require an unlocked desktop.

| Option | What it checks |
| --- | --- |
| `--offscreen` | Native layout and single dispatch. |
| `--routes` | Synthetic keystrokes delivered to real AppKit controls in isolated windows without depending on foreground focus. |
| `--require-spotlight` | Requires Spotlight to have indexed this project's `docs/` folder. |
| `--cycles` and `--launch` | The former opens the panel and commits the first character 100 times. The latter actually opens or activates Calculator. |
| `--project-open` | macOS dispatches a synthetic project folder to a temporary signed receiver. |
| `--packaged-startup` | First setup and quiet launch in a packaged copy with a distinct ID and temporary home. Add `--project-open` for two project-list widths and same-name dispatch. |
| `--installed-projects` | Run `swift run NativeSmoke --installed-projects` for read-only JetBrains checks. Reports matches, counts, and identity checks without project names or launching an IDE. |
| `--installed-editors` | With Toolbox and Zed installed, add this to the full smoke test, `--routes`, or `--packaged-startup`. Checks the real app index, Tab, ⇧Tab, and preview buttons using temporary histories. Includes VS Code and Cursor when installed. |

Builds and regression checks have run on two Apple Silicon Macs. See the native validation record and optional two-profile Chrome tests ([`docs/NativeValidation.md`](docs/NativeValidation.md)). Physical keyboards, live Chinese input candidates, full-screen Spaces, multiple displays, and VoiceOver still need hands-on testing.

## Try the interaction prototypes

The demos use synthetic data. In this version, plugin installation, clipboard history, OCR, translation, and AI chat are simulations.

Open the local daily demo ([`docs/prototype/index.html#daily`](docs/prototype/index.html#daily)) in a browser. Type `wx` and press Return. Use ⌥⇧Space or the relaunch button to search again. Type `设计`, press Tab to enter the folder, search for `纪要`, select the spring edition with ↓, and press ⌘C to simulate copying its path. An unpinned launcher closes after copying. The page leaves the system clipboard untouched.

The daily demo includes the calculator. The standalone Plugin Center ([`docs/prototype/index.html#plugins`](docs/prototype/index.html#plugins)) lets you practice installation from scratch. Use the options at the top right to simulate a slow response, copy failure, or closed tab, or reset the demo. Return to mixed search ([`docs/prototype/index.html`](docs/prototype/index.html)) for individual review scenarios. Each entry uses independent sample data. Reload to reset. No server or installation is needed. See continued use and focus ([`docs/Interaction.md#日常试用与焦点归还`](docs/Interaction.md#日常试用与焦点归还)).

**Try a shortcut conflict.** Open first-run setup ([`docs/prototype/index.html#keys`](docs/prototype/index.html#keys)). The demo reserves ⌥Space. Choose ⌥⇧Space, save it, then try the new shortcut. Alternatively, choose menu bar access only and click **PimTap ▾** at the top left to reach the launcher or settings. The page simulates shortcuts. If your browser intercepts them, click a suggested shortcut and the relaunch button.

### Three everyday tasks

1. **Pin a result.** In Quick Access, reopen the launcher and press ↓ in the empty field. Type `企业雾星` and press ⌘D. Clear the field and press ↑ to select the last pin. Move it with ⌘↑ or open Organize.
2. **Change search priority.** Click the settings button or press **⌘,** and choose Documents First. Type `wx` to see `wx.txt`. Clear the field, press Space, and type `wx` again to see 雾星 first. Reopening restores the default priority. The same settings include recently opened items.
3. **Limit tab search.** Set Chrome tabs to scope-only in Browser Sources. Search `atlas 评审` at the root to find work bookmarks. Enter Open Tabs from the source menu to find the original window. See launching, pins, and sources ([`docs/Interaction.md#唤起固定与来源设置`](docs/Interaction.md#唤起固定与来源设置)).

### More scenarios

- Recent projects ([`docs/prototype/index.html#projects`](docs/prototype/index.html#projects)) starts on Toolbox. Press Tab and type `gateway` to compare two paths with the same name. In the daily demo, try `prj`, Tab, and `pt` for a folder shared by multiple editors.
- In the daily demo ([`docs/prototype/index.html#daily`](docs/prototype/index.html#daily)), press ⌘/ and use the arrow keys to find the calculator. Open Ranking & Privacy to simulate previewing, importing, and undoing preferences. The page leaves actual preference files untouched.
- In batched search ([`docs/prototype/index.html#batches`](docs/prototype/index.html#batches)), select the second row, a Chrome work window, with ↓. Show file results. Two PDFs with the same name appear at the end while the original window stays selected. Press ⌘↓ or use the new-results button to jump to the delivery copy, then ↓ for the spring copy. Try timeout and retry ([`docs/Interaction.md#分批搜索与预览`](docs/Interaction.md#分批搜索与预览)).
- In file preview ([`docs/prototype/index.html#files`](docs/prototype/index.html#files)), select a copy of `评审纪要.pdf`. Click the keyboard icon, check the full path, and assign ⌃⌥K. Move to another row, use the shortcut, and check which copy opens. Press **⌘,** to change or remove the binding ([`docs/Interaction.md#首次设置与快捷键`](docs/Interaction.md#首次设置与快捷键)).
- In URLs and windows ([`docs/prototype/index.html#links`](docs/prototype/index.html#links)), try a URL shared by three windows. ⌘2 selects the personal Chrome window. Return switches to it. Compare a single matching page with a new URL. ⌘C simulates copying the address.
- In file preview ([`docs/prototype/index.html#files`](docs/prototype/index.html#files)), select the spring copy and press ⌘O. Check the path, select an app with ↑↓, and press Return to open once or Esc to cancel. Bookmarks also support a one-time browser choice ([`docs/Interaction.md#完整网址与打开方式`](docs/Interaction.md#完整网址与打开方式)).
- In the browser scenario, simulate closing Chrome work window 1. Press Return to detect the change, then Return again to refresh. Tab limits the list to the Chrome work profile. Press ↓ and Return to switch to window 3. Alternatively, choose a personal window after refresh to review the profile-change confirmation.
- Press ⌘A, type `pdf`, and press ↓ once to select the second report. Type `tabs` and press Tab to inspect the read-only Edge example.
- In mixed search, the first row is `设计资源`. Click the search text, move the caret with ←→, press ↓ to return to the row, and press Tab to enter the folder. Type `pdf 报告`, press ⌘Y to preview, Esc to close, and ⇧Tab to return.
- In file preview ([`docs/prototype/index.html#files`](docs/prototype/index.html#files)), press ↓ to compare two copies of `评审纪要.pdf`. Simulate a missed pinyin result and press ⌃↩ to keep `yanggao` while browsing the current folder. In folder browsing, use → to enter and ← in an empty field to go back. Try NAS disconnection and a replacement volume with the same name. After restoring the original, select again with ⌘1 and press Return to open.
- Choose the sample `wx`, press ↓ and Return for `wx.txt`, then search and choose it again. It moves to the top. Inspect the ranking explanation, forget a match, pause learning, or clear history.
- Search for 雾星 with `wx` or enter bookmarks with `bmk` and Tab. Use ←→ to select an action and Return to run it.
- In Plugin Center ([`docs/prototype/index.html#plugins`](docs/prototype/index.html#plugins)), discover, install, and enable the local calculator. Return to mixed search, type `calc`, press Tab, enter `128*3.5`, and press Return to simulate copying 448. Inline detection has its own switch.
- Enable clipboard history and background recording separately, then hide the launcher entry. Check the recording reminder and try pausing, clearing, and disabling. Under available updates, review new web destinations or retain the old release.
- The standalone clipboard demo ([`docs/prototype/index.html#clipboard`](docs/prototype/index.html#clipboard)) has five fictional entries and leaves plugins unchanged. Select the second, simulate duplicate and new copies, and refresh with ⌘R. Change windows, press Return, then → and Return to try copy-only behavior. Enable clipboard history in Plugin Center for the three entry points ([`docs/Interaction.md#剪贴板历史与独立窗口`](docs/Interaction.md#剪贴板历史与独立窗口)).
- The screenshot translation demo ([`docs/prototype/index.html#translate`](docs/prototype/index.html#translate)) starts with a fictional boarding pass. Correct gate B8 and try a new selection. Press Esc to keep the draft. Redact the booking number, confirm, and inspect the cloud preview. See combined and standalone workflows ([`docs/Interaction.md#截图识字与翻译`](docs/Interaction.md#截图识字与翻译)).
- In the AI chat demo ([`docs/prototype/index.html#ai`](docs/prototype/index.html#ai)), include only the last exchange in a follow-up, enter `再短一点`, and press ⌘↩ to review all three text segments. Return cancels by default. Tab to the simulated send button and press Return. Esc stops generation. See chat controls ([`docs/Interaction.md#ai-快速对话`](docs/Interaction.md#ai-快速对话)) for a blank draft, provider setup, and OCR input.

The prototypes simulate opening, copying, and permissions. Settings stay in page memory. The demos do not read real tabs, files, screens, selections, clipboard contents, or keys. OCR, translation, and chat use fixed samples. Simulated requests stay offline. Verify permissions, focus, and input methods in the native app.

## Documentation

The detailed design and validation documents are in Simplified Chinese. They include proposals for future versions. Use this guide and the native validation record for current capabilities and limits.

| Document | Topics |
| --- | --- |
| [Product requirements](docs/PRD.md) | Goals, release scope, and acceptance criteria |
| [Interface and interactions](docs/Interaction.md) | Launching, scopes, actions, input method priority, and screen states |
| [Architecture](docs/Architecture.md) | Native windows, search pipeline, browser integration, privacy, and persistence |
| [Plugin design](docs/Plugins.md) | Installation, permissions, commands, lifecycle, and isolation |
| [Milestones and validation](docs/Validation.md) | Early technical checks, iteration order, and a two-Mac test template |
| [Native validation](docs/NativeValidation.md) | Test coverage, performance samples, and reproducible two-profile Chrome tests |

## License

PimTap is licensed under the [GNU General Public License, version 3](LICENSE) (SPDX `GPL-3.0-only`). You may use, modify, and distribute it under those terms. When distributing the app, include the license and the complete corresponding source code for that version.

The rabbit illustration in the app icon was created with generative AI. Third-party product names and trademarks belong to their respective owners. They identify compatible software and integrations. PimTap is independent and has no affiliation with or endorsement from those owners.
