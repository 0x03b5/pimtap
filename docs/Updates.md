# PimTap 在线更新

## 用户操作

点菜单栏兔子 → **检查更新…**。支持更新的安装包会显示检查结果，有新版本时可以选择安装并重新启动。开始安装前请保存正在进行的工作。自动检查默认关闭，可在“设置 → 排序与隐私 → 软件更新”开启。后台检查发现新版后，菜单中的“检查更新…”会显示可用版本，打开该项再决定是否安装。

更新只跟踪发布仓库中标记为 **Latest** 的正式版。检查会访问 GitHub 及其下载服务，服务端可见 IP 地址和请求头中的应用版本等信息。PimTap 不会附带搜索词、剪贴板、项目、书签、终端历史或配置备份。自动检查偏好保存在本机，不随备份迁移。

没有配置更新来源的构建保持离线。现有离线版本需要手动安装一次带更新公钥的版本。更新签名用于验证发布者，与 macOS 的 Developer ID 签名和公证分开。当前打包脚本使用本机临时签名，外部分发仍需验证系统放行、应用所在目录的写入权限以及升级后系统授权的保留情况。

## 首次启用在线更新

1. 确认用于分发的 GitHub 仓库公开可读。应用无须登录或访问令牌。更新清单固定为 `https://github.com/OWNER/REPOSITORY/releases/latest/download/appcast.xml`，具体 ZIP 固定到对应的版本标签。
2. 在可信的发布设备上运行以下命令。首次运行会下载固定版本的 Sparkle，校验 SHA-256 后解包。密钥生成工具将更新私钥保存在本机钥匙串，重复使用相同账户可读取已有公钥。

    ```sh
    ./scripts/sparkle.sh
    ./build/Sparkle/bin/generate_keys --account org.pimtap.app
    ```

3. 将输出中的公钥值（仅 Base64 内容）设置为 GitHub Actions 仓库变量 `PIMTAP_UPDATE_PUBLIC_KEY`。私钥应安全备份，禁止写入代码、命令参数和日志。公钥随应用发布，同一更新通道应持续使用原密钥对。
4. 在仓库保护正式版本标签并限制修改发布工作流的权限。使用自动签名时，将对应的私钥 Base64 内容通过安全途径保存为 Actions Secret `PIMTAP_UPDATE_PRIVATE_KEY`。只在推送正式标签的签名步骤中使用。也可以在本机使用钥匙串签名，见下文。

工作流从 `GITHUB_REPOSITORY` 自动读取仓库名。未设置公钥变量时产出离线应用。仅设置公钥后可通过手动运行打包供本机签名。此时推送正式标签会因缺少私钥而停止，不会生成未签名清单。每次构建的自动化集成测试使用独立临时密钥，测试包不会进入下载产物。

## 通过标签自动发布

1. 修改 [应用属性](../Resources/Info.plist) 中的 `CFBundleShortVersionString` 和 `CFBundleVersion`。展示版本采用三段数字，**每次发布都要增加构建号**。更新器按构建号判断新旧，同一构建号不会再次提示升级。预发布版也需要使用独立构建号。
2. 确认待发布提交已在 GitHub 公开，且包含[发布工作流](../.github/workflows/ci.yml)。在该公开提交上创建标签并推送到 GitHub。正式版使用 `v` 加展示版本，例如 `v0.5.0`，测试版可使用 `v0.5.0-beta.1`。标签必须与应用版本一致。仅推送分支、提交拉取请求或手动运行工作流都不会公开发布。
3. 等待兼容性和完整测试通过。macOS 26 构建 Intel 版，macOS 27 构建 Apple Silicon 版。两个 DMG 均会挂载并检查签名和「应用程序」链接。发布任务复核标签指向和 SHA-256 后自动创建 Release，正式版标记为 Latest，测试版标记为 Pre-release。已发布的版本不会被覆盖。
4. 在 Releases 核对两个 DMG、对应源码 ZIP 和 `SHA256SUMS`。未配置更新公钥也可以发布 DMG。启用在线更新后，正式版还会附带 Apple Silicon 的 `-arm64-update.zip` 和签名的 `appcast.xml`，Intel 用户需手动安装新版。手动运行可从 Actions 下载构建产物用于演练。下载全部附件后，进入所在目录执行 `shasum -a 256 -c SHA256SUMS`。
5. 若启用了在线更新，用上一版的测试副本手动检查，确认显示预期版本、取消后旧版可用、同意后安装并重启、再检查显示已是最新版。发布失败时可将 Latest 指回上一份完整的正式版，已升级的客户端需要更高构建号的修复版。

发布构建的符号保存与恢复见[调试符号归档](Diagnostics.md#调试符号归档)。

## 本机打包与签名

运行 `./scripts/package.sh` 后，可执行 `./scripts/dmg.sh build/PimTap.app build/PimTap.dmg` 生成本机架构的安装镜像。双击打开 DMG，将 PimTap 拖至「应用程序」。脚本会拒绝覆盖已有文件。

如需为在线更新签名，先替换示例仓库名，确保它与实际正式发布位置一致。以下命令只读取本机钥匙串中的密钥。也可以将手动工作流产出的原始应用 ZIP 放入本机的发布目录，使用同版本、配置相同公钥的本机构建进行签名。

```sh
export PIMTAP_UPDATE_REPOSITORY='OWNER/REPOSITORY'
./scripts/sparkle.sh
export PIMTAP_UPDATE_PUBLIC_KEY="$(./build/Sparkle/bin/generate_keys --account org.pimtap.app -p)"
./scripts/package.sh
version=$(plutil -extract CFBundleShortVersionString raw build/PimTap.app/Contents/Info.plist)
mkdir -p build/dist
ditto -c -k --keepParent build/PimTap.app "build/dist/PimTap-$version.zip"
./scripts/update-feed.sh "v$version" "build/dist/PimTap-$version.zip"
```

用同一源码提交生成源码包，与签名清单和应用 ZIP 一起提供。未指定上述两个构建变量时，常规源码构建不下载更新框架。

## 验证范围

执行 `./Tests/Updates/run.sh` 可在临时目录验证更新服务启动、默认联网策略、签名清单和 ZIP、错误公钥、测试版标签以及篡改后的拒绝路径。首次执行需要联网获取框架，测试不向发布仓库发送请求，也不替换已安装应用。Sparkle 的许可和第三方声明随启用更新的应用保存在 `Contents/Resources/Sparkle-LICENSE`。
