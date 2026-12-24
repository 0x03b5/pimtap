# PimTap 在线更新

## 用户操作

在「设置 → 关于 → 软件更新」中点击「检查更新…」，也可以点菜单栏兔子 →「检查更新…」。支持更新的安装包会显示检查结果，有新版本时可以选择安装并重新启动。开始安装前请保存正在进行的工作。

「每天自动检查更新」默认关闭，可在「关于」页的「软件更新」中开启。后台发现新版后，「关于」页和菜单栏的「检查更新…」都会显示可用版本。点击后再决定是否下载、安装和重启。

更新只跟踪发布仓库中标记为 **Latest** 的正式版。检查会访问 GitHub 及其下载服务，服务端可见 IP 地址和请求头中的应用版本等信息。PimTap 不会附带搜索词、剪贴板、项目、书签、终端历史或配置备份。自动检查偏好保存在本机，不随备份迁移。

旧版如果提示未配置在线更新，需要手动安装一次带更新公钥的版本。请将应用从 DMG 拖到「应用程序」再启动。首次发布带签名清单的正式版之前，检查可能提示无法获取更新信息。

更新签名用于验证发布者，与 macOS 的 Developer ID 签名和公证分开。当前打包脚本使用本机临时签名，外部分发仍需验证系统放行、应用所在目录的写入权限以及升级后系统授权的保留情况。

## 更新来源与签名

日常执行 `./scripts/package.sh` 生成 `build/PimTap Dev.app`。开发版使用 `org.pimtap.app.dev`，单独存储在 `~/Library/Application Support/PimTap Dev/`，不迁移旧设置，也不嵌入 Sparkle。

正式打包使用 `./scripts/package.sh --release`，默认使用 [PimTap 发布仓库](https://github.com/0x03b5/pimtap/releases)和[固定的公钥](../scripts/update-config.sh)。首次打包下载并校验 Sparkle。Apple Silicon 使用 `appcast.xml`，Intel 使用 `appcast-x86_64.xml`。清单地址为 `https://github.com/OWNER/REPOSITORY/releases/latest/download/清单文件名`，ZIP 指向具体正式版标签。改变「关于」中的项目主页不会改变更新来源。

- 运行 `PIMTAP_UPDATE_REPOSITORY=off ./scripts/package.sh --release` 可打包不含更新组件的版本。单独运行 `swift build` 也不嵌入 Sparkle。
- 独立发行时，设置 `PIMTAP_UPDATE_REPOSITORY` 和 `PIMTAP_UPDATE_PUBLIC_KEY`，使用自己的仓库和独立密钥。首次运行 `./scripts/sparkle.sh` 后，用 `./build/Sparkle/bin/generate_keys --account 账户名` 生成密钥，并在签名脚本中使用对应账户。已有通道必须沿用配对私钥，换公钥会导致旧客户端无法验证更新。
- 官方签名私钥保存在发布设备的登录钥匙串中，账户为 `org.pimtap.app`。请安全备份，禁止写入代码、命令参数和日志。可在本机签名。若使用标签自动发布，先保护正式版标签和工作流，再通过安全途径将配对私钥配置为 GitHub Actions Secret `PIMTAP_UPDATE_PRIVATE_KEY`。官方仓库无须再配置公钥变量。其他仓库通过仓库变量 `PIMTAP_UPDATE_PUBLIC_KEY` 启用更新，未配置时其 CI 产出离线版。

## 通过标签自动发布

1. 修改 [应用属性](../Resources/Info.plist) 中的 `CFBundleShortVersionString` 和 `CFBundleVersion`。展示版本采用三段数字，**每次发布都要增加构建号**。更新器按构建号判断新旧，同一构建号不会再次提示升级。预发布版也需要使用独立构建号。
2. 确认待发布提交已在 GitHub 公开，且包含[发布工作流](../.github/workflows/ci.yml)。在该公开提交上创建标签并推送到 GitHub。正式版使用 `v` 加展示版本，例如 `v0.5.0`，测试版可使用 `v0.5.0-beta.1`。标签必须与应用版本一致。仅推送分支、提交拉取请求或手动运行工作流都不会公开发布。
3. 等待兼容性和完整测试通过。macOS 26 构建 Intel 版，macOS 27 构建 Apple Silicon 版。两个 DMG 均会挂载并检查签名和「应用程序」链接。发布任务复核标签指向和 SHA-256 后自动创建 Release，正式版标记为 Latest，测试版标记为 Pre-release。已发布的版本不会被覆盖。
4. 正式版签名步骤核对两个 ZIP 中的架构、版本、构建号、公钥和清单地址。未在 Actions 配置签名私钥时，工作流保留两种架构的产物供本机签名，跳过自动发布。缺少任一更新附件时停止发布。测试版不提供更新清单，也不会替换 Latest。正式版应包含两个 DMG、源码 ZIP、两个更新 ZIP、两份签名清单及 `SHA256SUMS`。下载全部附件后可执行 `shasum -a 256 -c SHA256SUMS` 核对。
5. 用上一版的测试副本手动检查，确认显示预期版本、取消后旧版可用、同意后安装并重启、再检查显示已是最新版。发布失败时可将 Latest 指回上一份完整的正式版，已升级的客户端需要更高构建号的修复版。

发布构建的符号保存与恢复见[调试符号归档](Diagnostics.md#调试符号归档)。

## 本机打包与签名

运行 `./scripts/package.sh --release` 后，可执行 `./scripts/dmg.sh build/PimTap.app build/PimTap.dmg` 生成本机架构的安装镜像。双击打开 DMG，将 PimTap 拖至「应用程序」。脚本会拒绝覆盖已有文件。

在本机为当前架构生成签名更新包时，先核对发布提交、构建号和打包来源。以下命令从钥匙串读取已有密钥，不上传任何文件。

```sh
./scripts/package.sh --release
version=$(plutil -extract CFBundleShortVersionString raw build/PimTap.app/Contents/Info.plist)
arch=$(lipo -archs build/PimTap.app/Contents/MacOS/PimTap)
mkdir -p build/dist
zip="build/dist/PimTap-$version-$arch-update.zip"
ditto -c -k --keepParent build/PimTap.app "$zip"
./scripts/update-feed.sh "v$version" "$zip"
```

也可手动运行工作流，下载同一提交的两份更新 ZIP 并核对校验值。按上述规则将文件名中的版本改为正式版本号，保持 ZIP 内容不变。在同一提交上对每份 ZIP 分别执行签名脚本。发布时同时附带两份签名清单、对应的 ZIP、安装镜像、源码和重新生成的校验表。

## 验证范围

执行 `./Tests/Updates/run.sh` 可在临时目录验证更新服务启动、默认联网策略、签名清单和 ZIP、错误公钥、测试版标签以及篡改后的拒绝路径。首次执行需要联网获取框架，测试不向发布仓库发送请求，也不替换已安装应用。Sparkle 的许可和第三方声明随启用更新的应用保存在 `Contents/Resources/Sparkle-LICENSE`。
