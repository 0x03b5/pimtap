# PimTap 独立插件开发与发布

**简体中文** · [English](README.en.md)

一个插件包提供一条主框命令和一个独立的 AppKit 面板。应用只保存命令元数据、认证记录与启停状态。插件程序单独安装，执行命令时启动，面板关闭后退出。首批示例为 [JSON 格式化](JSON)、[AI 快速对话](Chat) 和[全球汇率转换](Currency)。

插件默认使用简体中文。通过 PimTap 启动时，插件沿用宿主的界面语言。在「设置 → 通用 → 界面语言」选择 English，退出并重新打开 PimTap 后，再启动插件即可。

## 本机试用

在仓库根目录用带 Swift 6 的 macOS 命令行工具运行以下命令。

~~~sh
./scripts/plugins.sh
./scripts/package.sh
open build/PimTap.app
~~~

第一步生成当前架构的独立包、市场公钥和认证目录，输出在 `build/PluginMarket/`。第二步把公钥和匹配的目录快照写入应用，插件程序留在应用外。先前运行的旧版需要退出。打开“插件中心 → 插件市场”，安装一个插件，打开开关后在主框输入命令并回车。

有完整市场后，运行 `./scripts/plugins.sh JSON` 可只重建 JSON 插件并重新签发目录。其他插件沿用已验证的包。修改已发布插件时，先递增清单版本。用户在市场点“刷新”就能获取新目录，无需重打宿主。缺少其他包、换了密钥或另一个清单也有变更时，请重建完整市场。

本机开发密钥由脚本首次创建，存放在用户资源库的 `Application Support/PimTap Publisher/development.key`，切勿上传。普通 CI 使用一次性测试密钥，应用打包步骤不会自动采用 CI 测试公钥。单独构建应用且没有预设市场公钥时，核心功能照常工作，市场和导入不可用。

## 贡献插件

1. 参照 [JSON 清单](JSON/manifest.json) 建立 `Plugins/名称/manifest.json`。用自己的小写反向域名作为稳定的 `id`，`author` 在升级期间保持一致。整数 `version` 从 1 开始。填写标题、系统符号、简述和 1 至 16 个关键词。第一个关键词用于显示启动提示，避免与已有命令或内置范围重名。
2. 在同目录添加 `MainPanel.swift`，定义继承 [PluginPanel](SDK/PluginPanel.swift) 的 `MainPanel` 和无参初始化器。把可单测的处理逻辑放进 `Plugins/Logic/名称.swift`。SDK 提供窗口生命周期、遮盖、Esc 关闭、⌘↩ 提交和取消请求。保留这些行为，使用合成数据测试失焦、关闭、取消和异常路径。
3. 默认将 `network` 设为 `false`。确需联网时注明服务、发出的内容、触发操作、保存期限和潜在费用。联网授权允许出站连接，域名和数据范围仍需代码审核。禁止收集主框搜索词、后台监控、下载执行其他程序或把用户内容写入日志。
4. 本地测试可在 [构建脚本](../scripts/plugins.sh) 的 `plugins` 数组中添加目录名，使用自己的开发密钥生成试用市场。提交源码、测试、许可和权限说明供维护者评审。请勿提交签名私钥、预编译程序或测试凭据。
5. 维护者核对作者、标识归属、代码和依赖，检查命令冲突、沙盒权限、联网行为、撤回与清理，再将通过认证的版本加入正式构建清单。插件自行声明的认证状态不会被采信。贡献者可以独立试用，正式上架由市场维护者签发。

## 验证

~~~sh
swift test --disable-xctest --no-parallel
./Tests/Plugins/run.sh
PIMTAP_TEST_MARKET="$PWD/build/PluginMarket" swift run NativeSmoke --offscreen
PIMTAP_TEST_MARKET="$PWD/build/PluginMarket" swift run NativeSmoke --routes
~~~

最后一条会实际执行目录内的程序，仅用于自己构建和审核过的测试市场。测试密钥从指定目录读取，正常应用只信任打包时固定的公钥。

## 维护线上市场

### 用 GitHub 托管

[0x03b5/pimtap-plugins](https://github.com/0x03b5/pimtap-plugins) 的 `main` 分支提供三个 Apple Silicon 插件、签名目录和 GPLv3 对应源码。应用从 GitHub Raw 直接读取文件，用户无需 GitHub 账号。开发者可在插件仓库提交贡献，维护者审核后签名发布。建议限制托管仓库的写入权限并保护发布分支。

要从源码构建接入该市场的应用，在应用项目根目录运行以下命令。这里固定的是首发市场的公钥，客户端不从网络获取信任密钥。

~~~sh
PIMTAP_MARKET_URL=github PIMTAP_MARKET_PUBLIC_KEY='TEcynsBBCQYJuVGh+kz4S25U9a7aGdhdwDLONAjypPk=' ./scripts/package.sh
~~~

| 对象 | Apple Silicon 示例 |
| --- | --- |
| 仓库内目录 | `arm64/` |
| 认证目录 | `https://raw.githubusercontent.com/0x03b5/pimtap-plugins/main/arm64/catalog.json` |
| 插件包 | `arm64/org.pimtap.json-1-arm64.pimtapplugin` |

1. 在可信环境中按下节配置正式签名密钥并运行 `./scripts/plugins.sh`。后续更新单个插件时可复用其余已经签名的包，例如 `./scripts/plugins.sh JSON`。已发布版本的文件名和内容应保持不变。
2. 在仅配置了可信公钥 `PIMTAP_MARKET_PUBLIC_KEY` 的环境中执行 `./scripts/plugins.sh --export-github`。脚本校验目录和所有被引用的包，在 `build/GitHubMarket.XXXXXXXX/` 下生成独立的架构目录。导出过程完全在本地完成。不要把开发密钥、完整构建目录、应用仓库或私有历史上传到市场仓库。
3. 将导出目录下的 `arm64/` 合并到独立市场仓库根目录，保留其余架构和仍在使用的旧包。先提交新包，确认其 Raw 链接可直接访问，再更新 `catalog.json`。GitHub 缓存可能使各文件的可见时间不同。请不要使用 Git LFS 指针或需要重定向的下载链接。
4. 在应用仓库的 Actions 变量中设置 `PIMTAP_MARKET_URL=github` 和正式公钥 `PIMTAP_MARKET_PUBLIC_KEY`。本地打包也可在设置好公钥后运行 `PIMTAP_MARKET_URL=github ./scripts/package.sh`。脚本按当前构建架构展开地址。Intel 需另行构建并发布 `x86_64/`。其他仓库或自建服务可直接传入完整 HTTPS 目录地址。
5. 首次发布后，在已配置市场的应用里点“刷新”，选择一个插件下载安装并启用。后续发布沿用同一密钥和地址，用户无需升级应用即可刷新获取新版本。普通本机打包未配置线上市场时仍从应用同级目录中读取。

### 签名和撤回

1. 每个架构使用独立的 HTTPS 静态目录，直接提供文件，禁止重定向。当前脚本以本机架构构建，部署目标为 macOS 14。开发产物使用临时代码签名，公开发行前还需验证 Developer ID 签名、公证和 Gatekeeper 行为。
2. 使用独立的 Ed25519 密钥对。仅在受信发布环境中通过密钥管理服务为 `./scripts/plugins.sh` 注入 `PIMTAP_MARKET_PRIVATE_KEY` 和 `PIMTAP_MARKET_PUBLIC_KEY`，分别是 32 字节原始私钥和公钥的 Base64 编码。不要把签名权限交给投稿或拉取请求构建。市场签名与应用更新签名分开管理。
3. 应用打包步骤只需设置 `PIMTAP_MARKET_URL` 和 `PIMTAP_MARKET_PUBLIC_KEY`。CI 从同名仓库变量读取这两项。不要给应用构建步骤提供私钥。用户没有本机快照时可点击“刷新”首次加载。
4. 需要撤回时，把有问题的可执行文件 SHA-256 摘要以 Base64 字符串加入 [revoked.json](revoked.json) 数组，从构建清单移除该插件或提供修正版，再签发更新目录。保留历史撤回项。用户成功刷新后，撤回的版本无法再次启用或运行。离线设备仅知道上一次已验证的撤回记录。

## 文件和运行边界

[协议实现](../Sources/PimTapKit/Plugins/PluginFormat.swift)定义版本 1。目录为签名 JSON。独立包为二进制属性列表，包含签名的发行记录和最多 16 MiB 的可执行文件。发行记录绑定命令、作者、版本、架构、联网声明、大小和 SHA-256 摘要。宿主验证记录及内容，执行前另查 macOS 签名、标识和沙盒权限。SDK 仅接收聚焦和断开信号。

本机插件位于应用数据目录下的 `Plugins.noindex`。手动导入和更新需确认。用户主动启用自动导入后，启动及目录变化时检查 `Inbox`，成功的文件改名保留为 `.imported`。已有标识会跳过。所有新装和更新的插件都需要手动启用。移除操作删除本机程序和启用记录，保留导入的原包。
