# PimTap 在线更新

## 用户操作

点菜单栏兔子 → **检查更新…**。支持更新的安装包会显示检查结果，有新版本时可以选择安装并重新启动。开始安装前请保存正在进行的工作。自动检查默认关闭，可在“设置 → 排序与隐私 → 软件更新”开启。后台检查发现新版后，菜单中的“检查更新…”会显示可用版本，打开该项再决定是否安装。

更新只跟踪发布仓库中标记为 **Latest** 的正式版。检查会访问 GitHub 及其下载服务，服务端可见 IP 地址和请求头中的应用版本等信息。PimTap 不会附带搜索词、剪贴板、项目、书签、终端历史或配置备份。自动检查偏好保存在本机，不随备份迁移。

没有配置更新来源的构建保持离线。现有离线版本需要手动安装一次带更新公钥的版本。更新签名用于验证发布者，与 macOS 的 Developer ID 签名和公证分开。当前打包脚本使用本机临时签名，外部分发仍需验证系统放行、应用所在目录的写入权限以及升级后系统授权的保留情况。

## 首次启用

1. 确认用于分发的 GitHub 仓库公开可读。应用无须登录或访问令牌。更新清单固定为 `https://github.com/OWNER/REPOSITORY/releases/latest/download/appcast.xml`，具体 ZIP 固定到对应的版本标签。
2. 在可信的发布设备上运行以下命令。首次运行会下载固定版本的 Sparkle，校验 SHA-256 后解包。密钥生成工具将更新私钥保存在本机钥匙串，重复使用相同账户可读取已有公钥。

    ```sh
    ./scripts/sparkle.sh
    ./build/Sparkle/bin/generate_keys --account org.pimtap.app
    ```

3. 将输出中的公钥值（仅 Base64 内容）设置为 GitHub Actions 仓库变量 `PIMTAP_UPDATE_PUBLIC_KEY`。私钥应安全备份，禁止写入代码、命令参数和日志。公钥随应用发布，同一更新通道应持续使用原密钥对。
4. 在仓库保护正式版本标签并限制修改发布工作流的权限。使用自动签名时，将对应的私钥 Base64 内容通过安全途径保存为 Actions Secret `PIMTAP_UPDATE_PRIVATE_KEY`。只在推送正式标签的签名步骤中使用。也可以在本机使用钥匙串签名，见下文。

工作流从 `GITHUB_REPOSITORY` 自动读取仓库名。未设置公钥变量时产出离线应用。仅设置公钥后可通过手动运行打包供本机签名。此时推送正式标签会因缺少私钥而停止，不会生成未签名清单。每次构建的自动化集成测试使用独立临时密钥，测试包不会进入下载产物。

## 发布正式更新

1. 修改 [应用属性](../Resources/Info.plist) 中的 `CFBundleShortVersionString` 和 `CFBundleVersion`。展示版本采用三段数字，**每次发布都要增加构建号**。更新器按构建号判断新旧，同一构建号不会再次提示升级。预发布版也需要使用独立构建号。
2. 推送匹配的正式版本标签，例如 `v0.5.0`。工作流在检查通过后生成包含应用 ZIP、对应源码 ZIP、`appcast.xml` 和 `SHA256SUMS` 的 Actions 产物。手动运行和预发布标签不生成正式更新清单。
3. 下载并解开外层产物，执行 `shasum -a 256 -c SHA256SUMS`。核对清单中的应用标识、版本、最低系统、架构与下载 URL。保留应用 ZIP 的原名和内容，清单也不可重新编辑。将四个文件分别附在该标签的 GitHub Release 上。请勿把外层 Actions 产物直接作为更新包。
4. 发布并标记为 Latest。测试版请勾选 Pre-release，避免接管正式更新路径。工作流只生成产物，不会代为公开发布。正式版应长期保留对应的下载资源和源码。
5. 用上一版的测试副本手动检查，确认显示预期版本、取消后旧版可用、同意后安装并重启、再检查显示已是最新版。发布失败时可将 Latest 指回上一份完整的正式版，已升级的客户端需要更高构建号的修复版。

发布构建的符号保存与恢复见[调试符号归档](Diagnostics.md#调试符号归档)。

## 本机打包与签名

先替换示例仓库名，确保它与实际正式发布位置一致。以下命令只读取本机钥匙串中的密钥。也可以将手动工作流产出的原始应用 ZIP 放入本机的发布目录，使用同版本、配置相同公钥的本机构建进行签名。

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
