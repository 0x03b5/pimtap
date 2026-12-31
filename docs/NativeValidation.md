# PimTap · 原生验收记录

2026-12-25 · [启动与配置](../README.md) · [原型试验](Validation.md) · [产品验收条件](PRD.md)

## 翻译、识字与连续对话

**2026-12-31 · 输入与退出**　macOS 27.3（26C62），2×。用 `swift run NativeSmoke --language-tools --translation-input` 分别运行简体中文浅色和英文深色，各五轮。原文框首次打开和再次唤起均获得焦点。输入后停顿半秒不提交，合成组字优先处理回车和 Esc，Shift + 回车换行，回车提交整段，改稿立即撤销旧结果。对照下方截图翻译结果，输入态保留原文和语言选择区，底部操作为「翻译」。窄窗提示初次换行拆散了按键组合，改为每行一项，复测两种语言均完整可见。

用完整的 `--language-tools` 流程框选合成样例，Vision 识字后 Apple 自动返回译文，按一次 Esc 即关闭窗口。测试调用原生面板的聚焦入口，未在其他应用里实按全局快捷键，未用真实输入法候选窗或 VoiceOver 复核。

0.9.0 Beta 2 · macOS 27.3 · 2×。中英文均使用独立偏好、合成登机场景与原生内容视图。拖选过程中不翻译，松手后 Vision 只识别选中的第一行，Apple 自动返回中文。普通截图可从工具栏和选区右键菜单识字或翻译。窄屏的三个主要操作保持在同一行。合成对话与多来源结果用于核对布局，截图翻译使用本机实际译文。

| 场景 | 简体中文 | English |
| --- | --- | --- |
| 原文待提交 | [854 × 550](screenshots/language/zh-Hans-input.png) · [538 × 475](screenshots/language/zh-Hans-input-narrow.png) | [854 × 550](screenshots/language/en-input.png) · [538 × 475](screenshots/language/en-input-narrow.png) |
| 普通截图 | [浅色](screenshots/language/zh-Hans-capture-actions.png) | [Dark](screenshots/language/en-capture-actions.png) |
| 窄屏截图 | [浅色](screenshots/language/zh-Hans-capture-compact.png) | [Dark](screenshots/language/en-capture-compact.png) |
| 自动翻译 | [浅色](screenshots/language/zh-Hans-capture-translated.png) | [Dark](screenshots/language/en-capture-translated.png) |
| 多来源翻译 | [浅色](screenshots/language/zh-Hans-translate.png) | [Dark](screenshots/language/en-translate.png) |
| 朗读原文 · 854 × 550 pt | [原文播放中](screenshots/language/zh-Hans-speak-original.png) | [Reading original](screenshots/language/en-speak-original.png) |
| 朗读译文 · 538 × 475 pt | [译文播放中](screenshots/language/zh-Hans-speak-result.png) | [Reading translation](screenshots/language/en-speak-result.png) |
| 连续对话 | [浅色](screenshots/language/zh-Hans-chat.png) | [Dark](screenshots/language/en-chat.png) |

**翻译朗读**　以 854 × 550 pt 三来源窗口为基准，核对原文输入区、语言选择、结果行分隔和底部回车目标。原文右侧和各条译文的复制按钮旁增加扬声器。切换为停止图标时按钮位置固定。538 × 475 pt 下核对长来源名与操作按钮，末行仍可滚动到达。播放态截图用演示播放器保持状态。中英文均执行 `swift run NativeSmoke --language-tools --speech-checks`，另用系统语音将固定例句渲染到内存，验证 en-US、zh-CN、zh-TW 有非静音音频。系统播放器使用零音量例句检查快速切换、迟到回调、自动复位和再次点击停止。按 Esc 只停止当前朗读。未试听实际扬声器音质，未在 macOS 14、26 或 VoiceOver、真实中文组字下复测。

用 [NativeSmoke](../Tests/NativeSmoke/LanguageChecks.swift) 的 --language-tools 模式检查菜单、独立快捷键录制、失焦与截图期间的草稿。未覆盖所有编辑器、系统权限组合、VoiceOver 和中文输入法。详见[功能与限制](LanguageTools.md)。

## 快捷键设置分组

2026-12-28 · macOS 27.3（26C62）· 2×。以原生设置窗口和用户提供的菜单截图为基准。[测试程序](../Tests/NativeSmoke/SettingsImages.swift)使用隔离偏好、示例别名和保存目录。检查简体中文与英文的 738 × 650 pt 浅色侧栏、544 × 510 pt 深色顶部页签。下列截图选取两种布局各一组。测试程序没有打包访达扩展，因此其管理按钮显示为禁用。

| 页面 | 简体中文 · 浅色 | English · 深色窄屏 |
| --- | --- | --- |
| 通用 | [侧栏](screenshots/shortcuts/zh-Hans-general.png) | [顶部页签](screenshots/shortcuts/en-general-narrow-dark.png) |
| 全局快捷键 | [侧栏](screenshots/shortcuts/zh-Hans-launcherShortcut.png) | [顶部页签](screenshots/shortcuts/en-launcherShortcut-narrow-dark.png) |
| 功能管理 | [侧栏](screenshots/shortcuts/zh-Hans-features.png) | [顶部页签](screenshots/shortcuts/en-features-narrow-dark.png) |
| 截图 | [侧栏](screenshots/shortcuts/zh-Hans-capture.png) | [顶部页签](screenshots/shortcuts/en-capture-narrow-dark.png) |
| 剪贴板与片段 | [侧栏](screenshots/shortcuts/zh-Hans-clips.png) | [顶部页签](screenshots/shortcuts/en-clips-narrow-dark.png) |
| 应用别名与快捷键 | [侧栏](screenshots/shortcuts/zh-Hans-bindings.png) | [顶部页签](screenshots/shortcuts/en-bindings-narrow-dark.png) |

**外观复验**　侧栏保留八个入口，详情页高亮所属分类。首轮复核后收紧通用页第一行的下方间距，让末行在默认高度完整显示。应用绑定入口改用键盘图标。重新构建后核对了标题、按钮、返回入口、选中与禁用状态。

**功能复验**　运行中英文原生测试的 `--capture-features`、`--offscreen` 和 `--websites --website-images`。核对首次设键和取消、截图与面板快捷键分别保存及清除、冲突保留原键、停用后丢弃草稿、别名编辑和逐层返回时恢复焦点。浏览器设置截图已按八项导航更新。未实测 VoiceOver 朗读、真实中文候选窗、大字设置、复杂桌面背景及 macOS 14、26。

## 浏览器设置导航

2026-12-28 · macOS 27.3（26C62）· 2×。对照用户提供的选中行截图，「浏览器」使用系统指南针图标，保留原字号、强调色和圆角底色，移除设置侧栏所有选中行右侧的勾。页面标题与导航统一使用「浏览器」和 Browsers。实窗检查中英文的 738 pt 浅色侧栏和 544 pt 深色顶部页签，文字完整显示。[自动化检查](../Tests/NativeSmoke/WebsiteChecks.swift)验证切换布局后仍选中原页、保留键盘焦点，辅助功能名称和选中状态正确。尚未实测 VoiceOver 朗读和 macOS 14、26。

[中文侧栏](screenshots/websites/zh-Hans-web-settings.png) · [中文窄屏](screenshots/websites/zh-Hans-web-settings-narrow.png) · [English sidebar](screenshots/websites/en-web-settings.png) · [English narrow layout](screenshots/websites/en-web-settings-narrow.png)

## 网页搜索

2026-12-27 · macOS 27.3（26C62）· 2×。以用户提供的 `tela studio` 深色空结果截图为基准，使用[隔离测试窗口](../Tests/NativeSmoke/WebsiteChecks.swift)复核。854 × 550 pt 主窗保留原输入基线、分栏、清词和底部提示。右栏新增接收主机、浏览器和搜索按钮，空结果的排序入口改为网页搜索设置。首轮复核后对齐了两栏标题、说明与按钮，并在 620 pt 窄窗补上接收方。系统材质亮度随窗口背景变化。

| 语言 | 深色空结果 | 更改引擎和浏览器 | 浅色结果 | 窄屏与增强对比度 |
| --- | --- | --- | --- | --- |
| 简体中文 | [默认](screenshots/websites/zh-Hans-web-search.png) | [设置](screenshots/websites/zh-Hans-web-settings.png) | [更改后](screenshots/websites/zh-Hans-web-light.png) | [窄屏](screenshots/websites/zh-Hans-web-narrow.png) |
| English | [Default](screenshots/websites/en-web-search.png) | [Settings](screenshots/websites/en-web-settings.png) | [Updated](screenshots/websites/en-web-light.png) | [Narrow](screenshots/websites/en-web-narrow.png) |

复用下方网址快捷方式的双语测试命令。模拟接收器核对 URL 和指定浏览器路径，覆盖本地命中、空结果、普通回车、⌥回车、模拟组字、关闭、确认时更改配置和失败重试。未向真实搜索服务发送查询。真实输入法候选、VoiceOver、复杂桌面背景和 macOS 14、26 尚未实测。

## 网址快捷方式

2026-12-26 · Apple Silicon · macOS 27.3（26C62）· 2×。以[已确认的原型 v1](prototype/website-shortcuts.html)为基准，用[原生测试程序](../Tests/NativeSmoke/WebsiteChecks.swift)截取自身窗口。主窗 854 × 550 pt，设置 738 × 650 pt。使用临时偏好，不读取个人浏览器数据。

| 语言 | 选行 | 站内搜索 | 深色搜索 | 管理 | 编辑 |
| --- | --- | --- | --- | --- | --- |
| 简体中文 | [打开](screenshots/websites/zh-Hans-open.png) | [搜索](screenshots/websites/zh-Hans-query.png) | [深色](screenshots/websites/zh-Hans-dark.png) | [列表](screenshots/websites/zh-Hans-directory.png) | [表单](screenshots/websites/zh-Hans-editor.png) |
| English | [Open](screenshots/websites/en-open.png) | [Search](screenshots/websites/en-query.png) | [Dark](screenshots/websites/en-dark.png) | [List](screenshots/websites/en-directory.png) | [Edit](screenshots/websites/en-editor.png) |

**外观复验**　按逻辑尺寸并排对照选行、查询与编辑。首轮发现单个动作铺满底部、首页预览偏低、深色网址对比度偏低。收窄并居中动作，调整图标位置，强化网址和替换片段，再构建并复拍。原生版沿用主窗工具组，选行时「管理网址」在列表上方，进入范围后放在工具组。设置页保留侧栏、系统焦点环与固定底部反馈。原型的示意背景、键帽和颜色由原生材质、快捷键提示、系统强调色替代。

**功能复验**　运行 `swift test --no-parallel --disable-xctest` 和 `swift run NativeSmoke --websites --website-images -AppleLanguages '(zh-Hans)'`，英文改用 `'(en)'`。核对首页与查询地址、Tab 与 ⌃Tab、⇧Tab 返回、未提交组合串、空查询、别名冲突、插入占位符、保存回填、删除默认取消、主机确认、目标失效和浏览器失败。另测 620 pt 窄屏详情、长网址滚动、模拟大字和辅助显示设置。浏览器投递用测试接收器比对完整 URL。未访问真实网站，未实测 VoiceOver、真实中文候选窗、macOS 14 和 26 的材质及跨系统辅助功能组合。

## 更新通道

2026-12-24 · 0.7.0-beta.1（构建 28）· Apple Silicon · macOS 27.3 · SDK 27.3 · 2×。按[通道交互](Interaction.md#更新通道)复核使用独立应用标识的原生设置窗口，载入实际 Sparkle 控制器。以下截图使用测试副本，检查按钮未发起联网请求。

| 语言 | 浅色 738 × 650 pt | 深色 544 × 490 pt |
| --- | --- | --- |
| 简体中文 | [测试版](screenshots/updates/zh-Hans-light-beta.png) | [稳定版](screenshots/updates/zh-Hans-narrow-dark-stable.png) |
| English | [Beta](screenshots/updates/en-light-beta.png) | [Stable](screenshots/updates/en-narrow-dark-stable.png) |

**视觉复核**　选项沿用设置页分段控件。检查通道标题、键盘焦点线、双语说明、开关和检查按钮。切换通道后说明和按钮原位更新。窄窗需滚动表单，选项与检查按钮可以同时看到，标题和底部反馈固定。

**功能复核**　中英文分别验证左右键、鼠标切换、焦点和辅助功能名称。测试安装包验证两个通道的默认值、保存的选择、实际清单地址与允许的版本类型。签名测试用一次性密钥核验清单和下载包，移除测试通道标记或改动包体后均拒绝。尚未覆盖 VoiceOver 朗读、系统中文组字、大字及辅助显示选项、macOS 14 和覆盖安装后的系统授权。

## 访达右键助手

2026-12-24 · 0.6.4（构建 27）本地开发包 · Apple Silicon · macOS 27.3 · SDK 27.3 · 2×。按[交互约定](Interaction.md#访达右键助手)和[右键行为](FinderAssistant.md#右键行为)分别复核界面与操作。

| 语言 | 设置实窗，浅色 738 × 650 pt | 设置实窗，深色 544 × 490 pt | 系统菜单样例 |
| --- | --- | --- | --- |
| 简体中文 | [未启用](screenshots/finder/zh-Hans-settings-light.png) | [已启用](screenshots/finder/zh-Hans-settings-narrow-dark.png) | [单文件](screenshots/finder/zh-Hans-actions.png) · [新建](screenshots/finder/zh-Hans-files.png) · [应用](screenshots/finder/zh-Hans-apps.png) |
| English | [Off](screenshots/finder/en-settings-light.png) | [On](screenshots/finder/en-settings-narrow-dark.png) | [File](screenshots/finder/en-actions.png) · [New File](screenshots/finder/en-files.png) · [Open In](screenshots/finder/en-apps.png) |

**视觉复核**　设置使用编译后的原生窗口，测试提供开关状态和管理回调。图标、标题、状态、管理按钮沿用功能页行距，两种语言均可读，窄窗保留操作入口。英文侧栏显示 Features，窄窗标签为 Tools。菜单取自同一份 NSMenu 构建代码，使用合成 Markdown 文件和本机已安装的应用，分别挂到测试程序自己的菜单栏拍摄。简中用浅色，英文用深色。复核后将编辑器短名改为完整的 Visual Studio Code。系统决定菜单图标、材质和分组标题的显示方式。图片保留系统截取的透明边缘。访达实际承载菜单时的视觉验收尚未完成。

**功能复核**　Debug 和 Release 各发现 205 项 Swift 测试。Debug 通过 201 项，跳过三项性能与一项联网市场测试。Release 打开性能测试后通过 204 项，只有联网市场测试未运行。两种语言各通过 349 项 AppKit 离屏检查。独立剪贴板验证多选逐行复制和历史排除。测试包含同名文件、目录和失效链接、12 路并发创建、目录替换、授权落点、过期及重复请求。设置页验证聚焦后回车只触发管理动作，模拟系统设置返回时保留焦点和滚动位置。

**系统与文件**　开发版、正式版经隔离打包与更新回归，检查标识、语言资源、模板和嵌套签名。系统可查到开发版扩展的注册记录。签名沙盒测试程序通过开发包随附的 XPC 服务在临时目录创建六种文件，拒绝冒用编辑器标识的目录。用一次性偏好域验证英文与未匹配语言回退到简体中文。Office 模板逐项检查 XML、部件引用和空白内容，使用 python-docx、openpyxl 和 python-pptx 编辑、另存再读回，系统 textutil 也能识别 Word 格式。

**应用投递**　签名沙盒测试程序首次构建菜单时即可选择系统终端，后台查询完成后再次构建时显示六个应用。本机发现并通过完整签名验证的应用有 Visual Studio Code、Zed、Sublime Text、IntelliJ IDEA、系统终端和 Ghostty。测试接收程序收到包含中文、空格和特殊字符的指定目录与文件。首次复核发现系统会将 /var 规范化为 /private/var，修正应用路径比较后重测通过。测试未把样例交给用户正在使用的 IDE 或终端。

**空白处进入 Ghostty 回归验证**　2026-12-24，基于 0.7.0-beta.1（构建 28）的本机修复。用原生菜单模拟访达在执行动作时丢失目标，原版拒绝了操作。修复后，空白处使用右键时记录的目录，忽略残留选区和后续目标变化。选中子目录时只打开该子目录。选区丢失或同名目录替换会取消对应动作。签名沙盒测试程序通过原生菜单和随包服务向 Ghostty 1.4.0 投递目录，两次新建终端的工作目录分别为 `Sample` 和 `Sample/Child`。安装后核对了系统加载的扩展文件，中英文各通过 353 项离屏检查（含安装包和市场样例）。

**访达后台菜单回调**　2026-12-25，macOS 27.3、Apple Silicon，基于 0.7.0-beta.2（构建 29）和开发版的本机修复。访达可以在 XPC 后台队列调用菜单动作。原实现把 Objective-C 入口标为 `@MainActor`，导致扩展在读取菜单项前触发线程断言并退出。前一次验证从主线程发送动作，未覆盖该入口。修复后，入口先切换到主线程，同步读取菜单项并核对目标，打开应用和新建文件仍异步执行。

在访达列表视图的同一测试目录内，先从空白处通过 PimTap 连续两次打开 Ghostty，再通过 PimTap Dev 打开一次。三个新终端的工作目录都为 `Sample`。右键选中子目录后，通过 PimTap 打开的终端位于 `Sample/Child`。执行后再次右键，两个菜单及其 Ghostty 入口仍可用。两份扩展的进程编号保持不变，无新增崩溃记录。另用签名沙盒中的后台 XPC 连接复核连续三次投递和重复回调，未多开终端。[扩展入口测试](../Tests/PimTapTests/FinderCallbackTests.swift)在 Debug 和 Release 下均通过，中英文各通过 352 项离屏检查。

**待实机复核**　仍需在访达窗口验证新建后选中、系统授权和拒绝、真实编辑器和其他终端收到的对象，以及 Microsoft Office 本体打开与保存。未覆盖 VoiceOver 实际朗读、系统完整键盘导航、中文输入法候选、放大字体与辅助显示选项、云盘和外接或网络卷、macOS 14 与 26 及升级后的启用状态。临时签名构建未做 Developer ID 公证验证。

## 之前的验收记录

本轮在两台 Apple Silicon Mac 上执行。本机为 macOS 27.3、Swift 6.4.4，第二台为 macOS 27.0.1、Swift 6.4.2。两台均使用 Chrome 159 和本地临时签名。部署目标为 macOS 14，尚未在最低版本和 Intel Mac 上实测。

## 跨版本验收

本次兼容性检查在同一台 Apple Silicon Mac（macOS 27.3、Swift 6.4.4）上完成，分别使用 macOS 26.5 和 27.3 SDK 构建。[打包脚本](../scripts/package.sh)先比对 SwiftPM 和应用声明的最低系统版本，再检查主程序实际写入的最低版本和链接 SDK。临时将 SwiftPM 目标改为 15.0、保留应用声明 14.0 时，打包在编译前中止。

[外观测试](../Tests/PimTapTests/SearchAppearanceTests.swift)检查按钮命中后是否位于玻璃容器内，切换实色、增强对比度和减少动态效果时输入内容、编辑器与按钮位置是否保持不变，以及设置侧栏是否关闭按压反馈。另以合成点击检查开关边缘和拖出取消。[离屏检查](../Tests/NativeSmoke/PluginChecks.swift)用回车切换功能和插件，检查列表重建后的焦点和状态。[剪贴板测试](../Tests/PimTapTests/ClipTests.swift)用独立粘贴板模拟首次读取后转为询问、拒绝和恢复授权，核对读取次数、已有记录时的提醒以及恢复后只收录新复制的内容。

两套 SDK 的 Swift 测试各有 151 项，其中 148 项通过，3 项可选性能测试未启用。每套 SDK 使用临时签名的插件市场，简体中文和英文各通过 261 项 AppKit 离屏检查。浅色和深色下的对话插件检查使用合成内容，覆盖取消、失焦遮盖和恢复。两份隔离构建的 Release 应用均通过严格签名校验，最低系统均为 14.0，链接 SDK 分别为 26.5 和 27.3。

### 发布前实机检查

[CI](../.github/workflows/ci.yml) 在 macOS 15、26 和 27 上分别校验系统与 SDK 主版本，运行 Swift 测试、插件构建、含临时市场的 AppKit 离屏检查和应用打包。15 要求 Xcode 16.4，缺失时直接失败。27 的完整测试和发布任务默认使用 `xcode-27`，可用仓库变量 `PIMTAP_MACOS_27_RUNNER` 指定其他 27 运行器。远程任务尚未执行。

在各系统上使用同一份新 SDK 打包的应用，按 [A25–A30 和 E20](PRD.md) 复核。换 SDK 编译无法复现旧系统的窗口合成、真实权限弹窗与输入法行为。

| 系统 | 重点核对 |
| --- | --- |
| 14、15.0–15.3 | 主窗保持系统模糊，工具组使用标准底色。关闭或开启剪贴板记录时不依赖新版授权查询接口 |
| 15.4 及以上 | 首次授权、询问、拒绝与始终允许。暂停期间不重复触发提示，恢复后只收录新复制的内容 |
| 26 | 来源、置顶和设置使用常规玻璃。核对开关边缘点击、菜单栏、弹窗取消和快捷键录制 |
| 27 | 按压来源、置顶和设置时反馈限于工具组。侧栏空白处无反馈。降低透明度或增强对比度时工具组为实色，减少动态效果时无交互动画 |

各版本还需在浅色、深色、复杂背景和大字下核对焦点、对比度、末行及详情返回。用中文输入法、VoiceOver、全局快捷键和快速查看复核目标与动作。使用合成内容逐帧检查敏感面板失焦。macOS 14、15、26 的运行结果及 Intel 机器验证仍待补充。

本地复测时在隔离副本的项目根目录运行，避免临时市场覆盖已有产物。指定另一套已安装的 SDK 时，在加载脚本前设置 `SDKROOT`。脚本让测试程序与发布包使用相同的链接参数。

```sh
source scripts/macos-sdk.sh
verify_macos_target
swift test "${macos_flags[@]}" --no-parallel --disable-xctest
PIMTAP_MARKET_PRIVATE_KEY='' ./scripts/plugins.sh
for lang in zh-Hans en; do
    PIMTAP_TEST_MARKET="$PWD/build/PluginMarket" swift run "${macos_flags[@]}" NativeSmoke --offscreen -AppleLanguages "($lang)"
done
```

## 0.5.0 · 双机复核与标签刷新（构建 9）

在第二台 Mac 的两套临时 Chrome 配置中复现了同址标签漏列。进入设置后关闭工作标签，再用同址打开新页。返回时，两份配置仍连接，旧的加载通知与新快照交错，只剩个人标签。修复后有冲突的配置会单独重读一次。新页可见，原选中行与复制动作保持清空。原页未变化时仍能恢复目标和动作。

- [本机管道回归](../Tests/PimTapTests/BridgeTests.swift)固定通知与回包顺序，在修复前复现失败。另测连续冲突、过期回包、撤销后再启用和无关标签失效。[网址回归](../Tests/PimTapTests/BrowserTests.swift)检查部分结果不能证明目标唯一。
- [原生按键检查](../Tests/NativeSmoke/main.swift)覆盖等候其他配置、只有一项的部分结果、重复 ⌘1 和撤销后回车。[双配置集成](../Tests/ChromeIntegration/main.swift)逐项核对网址、标签类型和两个不同的 Chrome 会话。
- 两台 Mac 均通过 64 项 Release 测试（含 3 项性能测试）和 7 组双配置集成。在曾复现漏列的第二台 Mac 上，复用同一测试程序、每轮重新创建两套临时配置，连续 5 轮全部通过。
- 本机另通过 72 项离屏检查、66 项按键与 Spotlight 检查、60 项打包检查、14 项扩展单测和 15 组离线原型回归。各组有交叉覆盖。严格签名检查通过，运行中的单个后台实例与打包签名一致，设置文件的身份、权限、大小和修改时间未变。
- 测试使用隔离配置、专用粘贴板和临时项目历史。未复制真实偏好、书签、浏览器配置或项目数据。锁屏期间没有验证前台焦点、真实输入法候选窗、系统文件选择器的手动操作或重新登录。

## 0.5.0 · 提交前复核（构建 8）

从待提交文件单独导出到空目录，重新编译并执行 62 项 Release 测试（含 3 项性能测试）。主工程与独立目录的 `build/PimTap.app` 都通过严格签名检查，扩展资源与源码相同。

- 新增 [PyCharm 与后缀冲突回归](../Tests/PimTapTests/EditorScopeTests.swift)。修复前，`py` 只列出 Python 文件。修复后可在主框选中 PyCharm 进入项目，同时保留文件命中。已核对精确别名、文件范围及 `py 关键词`。使用临时应用包和文件。
- 离屏 72 项、键盘与 Spotlight 61 项、打包启动与合成项目交接 60 项检查均通过。离屏新增 6 项，覆盖导入与导出文件面板等待显示时的撤销、菜单唤起、切页和 Esc。使用未显示的系统面板，未操作真实文件选择器。桌面锁定期间，未重测真实焦点与中文输入法候选窗。
- [离线原型](Validation.md) 15 组、扩展单测 14 项、隔离 Chrome 双配置集成 7 组全部通过。各组覆盖有重叠。

## 0.5.0 · 多编辑器项目和本机偏好（构建 7）

从项目根目录生成 `build/PimTap.app`，标识 `org.pimtap.app`。严格签名检查通过，包内扩展与源码一致。运行签名与打包结果一致，只有一个菜单栏实例，设置文件的权限、大小与修改时间均未改变。本轮各组有交叉覆盖，分别计数。

| 检查 | 本轮结果 |
| --- | --- |
| Release Swift Testing | 61 项通过，含 3 项性能测试。覆盖编辑器目录、误选、重新安装、撤权、偏好文件过滤、导入回滚、计算精度、回填与会话返回 |
| `NativeSmoke --offscreen --project-open` | 66 项通过。检查原生界面、按键、取消与确认、连续刷新保留动作、快捷键和别名独立编辑、项目身份变更及单次分发 |
| `NativeSmoke --routes --require-spotlight --installed-editors` | 61 项通过。实际 Spotlight 查询限定在项目文档。AppKit 输入控件接收合成按键、全角算式与组字事件。检查本机 Toolbox、Zed、VS Code 的 Tab、⇧Tab 和预览入口 |
| `NativeSmoke --packaged-startup --project-open --installed-editors` | 60 项通过。隔离副本验证初次引导和静默启动、项目选择及临时签名接收应用。系统登录项状态使用模拟服务 |
| 浏览器 | 14 项扩展单测与 7 组真实 Chrome 双配置集成通过。使用临时配置和离线响应，包含设置前后同址目标恢复、同址替换后清选和撤权 |

另用 `--installed-projects` 只读验证 JetBrains。`tool` 首选本机 Toolbox，复查目标身份通过。未启动这些项目。其余编辑器历史用合成数据库，Cursor 与 VS Code Insiders 的实际安装环境尚未验证。

本次 [Release 性能样本](../Tests/PimTapTests/PerformanceTests.swift) 中，1,000 个合成项目各运行 25 次，空词、首字母、同名和编辑器组合检索的 P95 分别为 1.86、1.33、1.79 和 2.58 毫秒。包含匹配、排序、选择保护和生成路径提示，不含初次读取或绘制。10,000 条合成书签初次加载 690 毫秒，100 次特定查询 P95 为 19.38 毫秒，执行前核验 P95 为 2.12 毫秒。

**验证边界**　本轮桌面锁定，常规前台冒烟停在首次设置窗获取系统焦点的检查。上述离屏和控件事件测试验证应用内逻辑。真实中文候选窗、全屏 Space、前台应用焦点归还、手动选目录、系统重新登录、第二台 Mac 均未在本轮实测。未操作真实剪贴板、登录项、个人浏览器配置或 IDE 项目。

## 应用启动与签名验证

- 从干净缓存打包后，应用通过严格签名校验，包内扩展与源码一致。静默启动后只有一个菜单栏实例，进程与应用包签名一致，设置文件修改时间未变。
- 在独立主目录中验证首次引导、静默启动、项目交接，以及 Toolbox 和 Zed 的 Tab 操作。登录项测试使用模拟服务。
- 在解锁桌面验证真实 Spotlight 检索和系统计算器启动。连续 100 次唤起均保留首字符，P95 为 19.75 毫秒。PimTap Bridge 的 14 项扩展单测和 7 组双配置 Chrome 集成测试均通过。

## 编辑器与项目验收

这轮验证菜单栏单实例和 Zed 的最近项目入口。复测时使用 macOS 的系统 SQLite 和本机安装的 Toolbox、IntelliJ IDEA、Zed。项目名、路径和历史变动的界面用例全部使用临时数据。

| 检查 | 本机结果 |
| --- | --- |
| 工程测试 | Release 39 项 Swift 测试全部通过，含两项性能测试。扩展单测 14 项通过。本轮没有重跑 Chrome 双配置集成 |
| 打包 | 严格签名验证、Info.plist 及包内扩展比对通过。12 项打包与项目交接检查通过，覆盖未配置时的首次引导、后台静默启动、登录开关注入、两种宽度和合成目录交接 |
| AppKit | 完整 197 项原生检查通过。以实际安装的应用索引验证 `tool` 和 `zed` 的选中与 Tab 进入、筛选、⇧Tab 返回和点击展开。另以临时历史验证 ⌃Tab 与系统文件夹选择器取消后的焦点。连续 100 次唤起均收到首字符，P95 为 19.87 毫秒 |
| JetBrains | 验证兼容 IDE、可用项目及跳过逻辑。执行前复核身份通过，没有启动真实 IDE |
| Zed | 测试稳定版 1.32.0 缺少默认历史库的情况。合成 SQLite 覆盖已关闭库、活跃 WAL、未提交事务、撤销、渠道隔离、同名目录、路径和拼音过滤、远程及多根工作区排除、损坏数据。未对真实 Zed 工作区执行打开或写入 |

复测项目按键时，在已安装 Toolbox 与 Zed 的机器上运行 `swift run NativeSmoke --require-spotlight --installed-editors --project-open --cycles --launch`。历史格式参考 Zed 1.32.0 的[工作区查询](https://github.com/zed-industries/zed/blob/v1.32.0/crates/workspace/src/persistence.rs#L1934-L1941)和[路径序列化](https://github.com/zed-industries/zed/blob/v1.32.0/crates/util/src/path_list.rs)。

## 0.3.0 增量验收

本机构建新增登录项开关和 JetBrains 最近项目。以下结果与后文的 0.2.0 基线分开记录。

| 检查 | 本机结果 |
| --- | --- |
| Swift 与扩展 | 从暂存区导出的干净目录运行 Release 全部 36 项，含两项性能测试，全部通过。扩展单测 14 项和双配置 Chrome 集成检查 7 组均通过 |
| 书签和扩展安装 | 临时截断的 HTML 和结构损坏的 JSON 会暂停相关操作，保留原有绑定。重新读取有效书签后才清除已消失的目标绑定。扩展准备可重复执行，遇到无关文件、其他扩展清单、重定向目录或失效链接时保留原件 |
| 登录项 | 已签名的临时应用只读查询 macOS 时返回 `.notFound`。已覆盖首次登记、失败复位、待批准、从系统设置返回、关闭和登录启动事件。登记和注销使用注入的服务，没有修改真实登录项或注销用户 |
| 打包与启动 | 严格签名校验和包内扩展比对通过。另在带中文和空格的干净目录验证首次构建与覆盖更新，两次均通过签名和资源校验。使用临时标识和临时用户目录启动重签副本，未配置时出现 1 个设置窗口，已配置时出现 0 个窗口，均正常退出 |
| JetBrains | 本机只读验证 `tool` 在应用内首位。只输出计数及校验结果，未启动真实 IDE 或打开个人项目 |
| 原生交互 | 此前受锁屏影响的焦点检查已在解锁后复测。最终 152 项原生检查全部通过，覆盖真实 Spotlight、Quick Look、系统计算器、项目预览、Tab、拼音、分组、复制及刷新。连续唤起 100 次均保留首字符，P95 为 35.88 毫秒 |
| 项目交接 | 独立的 11 项打包与离屏检查全部通过，覆盖 620 和 854 点宽度、两个 IDE 的同名项目分发，以及通过 LaunchServices 将合成项目目录送达专用临时接收应用 |

在项目根目录执行以下命令可复测打包启动、项目交接和完整原生交互。最后一条需要解锁的桌面、已索引的项目文档，并会打开或激活系统计算器。可选的 `swift run NativeSmoke --installed-projects` 会只读检查本机实际的安装及可见最近记录，需要已安装 Toolbox、受支持的 IDE 和至少一条可见记录。

```sh
./scripts/package.sh
swift run NativeSmoke --packaged-startup --project-open
swift run NativeSmoke --require-spotlight --project-open --cycles --launch
```

## 0.2.0 基线结果

| 检查 | 通过情况 |
| --- | --- |
| Swift Testing | 24 项常规测试和 2 项性能测试分别通过。最终从干净目录用 Release 连续运行全部 26 项，全部通过，无跳过 |
| 浏览器扩展 | 14 项单元测试、7 组双配置 Chrome 集成检查通过 |
| 原生面板 | 完整运行通过 112 项检查，包含连续唤起、Spotlight、Quick Look 和实际启动计算器 |
| 最终应用包 | arm64，约 2.85 MiB。签名和资源校验通过。LaunchServices 独立启动后正常退出。包内扩展在临时 Chrome 配置中成功连接该版本的本机进程 |

界面测试需要已解锁且可获取焦点的桌面。完整运行后，另一轮不含连续唤起的独立复核通过 111 项。随后单独复跑连续唤起时，首次设置窗口未取得焦点，检查时系统处于锁屏状态。该轮在循环前停止，未计入成功次数。桌面恢复后使用同一命令复测，首次设置正常取得焦点，不含启动计算器的 111 项检查全部通过。

## 跑通的操作

| 操作 | 本机观察 |
| --- | --- |
| 在含空格、中文的干净目录重新打包，将应用单独移到别处 | 包含图标和扩展，签名校验通过。空白配置下完成首次启动并正常退出，未保存候选热键 |
| 首次录制、失焦、冲突、保存失败、移除 | 未保存的候选不会注册。失败时保留旧键，选择仅用菜单栏后释放注册 |
| 搜 `jsq` 后回车 | 计算器成为前台应用。输入 `bwl`、`yy`、`xtsz` 时备忘录、音乐、系统设置分别排第一 |
| 固定第 3 行选第 2 个动作，进入设置再返回 | 恢复同一对象和动作。移除目标后空选，回车不执行。异步文件结果也按原对象恢复 |
| 在项目文档内查 `md prd`、`,prototype`、`'长按` | 实际 Spotlight 分别找到 PRD、目录和含该词的文档。排除路径生效，连续改词后旧结果未回流 |
| 本层枚举 1,300 个合成文件并加载更多 | 第一批 1,000 项的顺序和已选动作保留。目录换成同名目录后清空，原目录恢复也不会自动执行 |
| 两份同名 PDF 快速切行，随后替换选中的文件 | Quick Look 缩略图和路径都指向后一份。独立的同名替换用例拦截了复制，保持查询和临时粘贴板原值 |
| 开启置顶后复制，再关闭面板重新唤起 | 复制后窗口让出键盘焦点，保留结果。重新唤起回到空框，不能撤销回上一轮输入 |
| 加入、变更和关闭合成书签来源 | 新配置不清除其他配置的偏好。临时损坏的来源不可执行，成功重读确认删除后才释放绑定。关闭后迟到结果不能回流 |
| 将 Chrome 标签设为“仅命令搜索”，输入 `tabs`，按 Tab 再按 ⇧Tab | 主框没有标签数据。进入范围可以看到两份配置的同址标签。返回后恢复原查询并清空标签 |
| 两份隔离 Chrome 配置同时打开同一网址 | 空选回车不执行，⌘数字只选行。确认后只切到选中配置。关闭原页并同址重开，替代页不会继承旧选中状态 |
| 选择工作窗口的“复制网址”，打开设置后返回 | 原页仍在时，恢复相同配置、标签和动作。设置期间同址重开则旧选择和动作一起失效，回车不切换窗口 |

普通搜索与身份验证使用真实原生模块。测试数据来自系统应用、本项目文档和临时夹具。测试不需要登录网站，也不需要导入个人书签。

## 检索耗时

在同一台 Mac 上，用最终 Release 构建运行[性能样本](../Tests/PimTapTests/PerformanceTests.swift)。关闭个人目录搜索，载入 10,000 条合成书签用时 706 毫秒。下表的每项测量各有 100 个样本，P95 取升序第 95 个。

| 测量范围 | P95 |
| --- | ---: |
| 输入特定查询时，主线程同步处理到函数返回 | 2.86 毫秒 |
| 输入拼音首字母和编号，到该次检索结束，含同步部分 | 20.64 毫秒 |
| 输入全部书签都能匹配的中文词，到该次检索结束 | 9.36 毫秒 |
| 对已选书签执行前重新核对来源和目标 | 2.23 毫秒 |

另在含 1,000 个合成本地文件的目录内连续检索六次。首次读取和筛选用时 133 毫秒，后五次复用同一目录清单，最长约 1 毫秒。两组样本均不含窗口唤起、列表绘制、全盘 Spotlight 查询或启动目标应用的时间。

原生面板另在调试构建下热唤起 100 次，每次确认根范围和输入框已清空，再通过 AppKit 交替提交“计”和“j”。完整运行和独立复测均为 100 次全部保留首字符。从触发显示到接收已提交首字符的 P95 分别为 43.95 和 34.71 毫秒，不含实体按键传递、输入法候选处理或屏幕显示延迟。

```sh
PIMTAP_BENCHMARK=1 swift test -c release --no-parallel --disable-xctest -Xswiftc -warnings-as-errors
```

## 复测

在项目根目录运行。基础构建和 Swift 测试使用 macOS 命令行工具。扩展单元测试需要 Node.js。

本次独立构建使用 Swift 编译参数 `-Xswiftc -warnings-as-errors`。命令行工具的链接器报告两个不存在的搜索目录，分别是工具链下的 `Developer/usr/lib` 和 `Developer/Library/Frameworks`。Swift 编译、链接、签名检查和本机启动均成功。

```sh
swift test
node --test Tests/BrowserExtension/*.mjs
./scripts/package.sh
codesign --verify --deep --strict build/PimTap.app
```

[原生交互检查](../Tests/NativeSmoke/main.swift)会短暂显示 AppKit 窗口、注册并释放测试组合键。它使用独立设置目录和专用粘贴板，视图快照写入 `.build/Smoke/`。

```sh
swift run NativeSmoke
swift run NativeSmoke --require-spotlight --cycles --launch
```

第二条命令要求 Spotlight 已索引本项目的 `docs/`，会连续唤起 100 次并实际打开或激活系统计算器。若项目位于索引排除目录，可先用第一条验证其他路径。运行时不要与其他界面测试争抢焦点。输入法测试用 AppKit 的标记文本和面板事件，仍需人工验证日常中文输入法、全屏 Space、多显示器和 VoiceOver。

## 可选的双配置 Chrome 测试

[测试入口](../Tests/ChromeIntegration/run.mjs)临时编译[原生驱动](../Tests/ChromeIntegration/main.swift)，使用项目自身的 `PimTapDelegate`、搜索面板、扩展和 Native Messaging。测试会短暂显示面板。两套无头浏览器配置和连接清单都在新建的临时目录中。浏览器离线，`.invalid` 测试页由测试进程直接应答。完成后清理目录。

此项需要桌面会话、本机 Google Chrome 和支持 `Extensions.loadUnpacked` 的 Playwright Core。构建 9 使用 Node.js 24 和 Playwright Core 1.62.1。若已有依赖，可直接执行最后一条命令并把 `NODE_PATH` 指向对应的 `node_modules`。以下安装命令只向临时目录添加测试库，需要访问 npm。

```sh
qa_dir="$(mktemp -d)"
npm install --prefix "$qa_dir" --ignore-scripts --no-audit --no-fund playwright-core@1.62.1
NODE_PATH="$qa_dir/node_modules" node Tests/ChromeIntegration/run.mjs
```

测试通过 Playwright 本地管道启用扩展调试，只在新建的临时配置中加载。日常使用请按 [README](../README.md) 手动授权，勿给常用浏览器添加测试启动参数。

**验收边界**　Chrome 已验证普通窗口中的切回、撤销和断开。扩展单元测试另覆盖隐私窗口、未知状态、标签移动和并发导航。配置标识无法证明网站登录身份。Edge 的书签使用合成文件，未在 Edge 内验收标签切换。Safari 仅验证了书签文件解析。共享网盘、云端文件下载和可选插件未列入这轮原生验收。
