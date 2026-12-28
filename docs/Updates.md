# PimTap 在线更新

## 用户操作

在「设置 → 关于 → 软件更新」里选择「更新通道」。使用鼠标或左右方向键切换，选择保存在这台 Mac 上。切换通道不发起安装。

- **稳定版**只检查标为 Latest 的正式发布。点「检查更新…」查看。测试版切回稳定版后，当前安装保留，等正式版构建号更高才会提示更新。
- **测试版**提前体验新功能，也可能遇到不稳定的情况。点「检查测试版更新…」查看。通道也提供构建号更高的稳定版。建议先备份设置，两个版本共用同一份应用数据。

未选择过通道时，正式安装包默认稳定版，测试安装包默认测试版。已选通道优先。无论选择哪个通道，都可以点菜单栏里的「检查更新…」按所选通道检查。若有正在进行的更新，请先完成或关闭当前更新窗口再切换。发现新版后，确认即可在应用内下载、安装并重启。开始安装前请保存工作。

「每天自动检查更新」默认关闭，开启后按所选通道检查。发现新版本时，「关于」和菜单栏会显示可用版本，点开后再决定是否安装。检查会访问 GitHub 及其下载服务，服务端可见 IP 地址和请求头中的应用版本等信息。PimTap 不附带搜索词、剪贴板、项目、书签、终端历史或配置备份。自动检查偏好和通道只保存在本机，不随备份迁移。

0.6.x 只接收正式版。点「检查更新…」升级到 0.7.0 后即可选择通道。也可从[发布页](https://github.com/0x03b5/pimtap/releases)下载安装包，退出旧应用，将 DMG 中的 PimTap 拖入「应用程序」再启动。离线构建和 PimTap Dev 不提供通道选择。

更新签名用于验证发布者，与 macOS 的 Developer ID 签名和公证分开。从 0.7.0-beta.5 开始，官方发行流程在发布机上使用固定自签名证书。主程序、访达扩展与 XPC 服务各自的代码身份同时绑定应用标识和证书。首次从临时签名升级可能需要重新授权。无需安装或信任证书，系统仍可能提醒用户确认权限。

## 本机开发签名

在长期使用的开发机上，先运行一次 [`./scripts/setup-dev-signing.swift`](../scripts/setup-dev-signing.swift)。本机登录钥匙串保存专用的 `PimTap Dev Local Signing` 自签名证书和不可导出的私钥。证书有效期 3650 天，仅用于代码签名。初始化将系统 `/usr/bin/codesign` 加入这把私钥的访问列表，不修改系统信任。公开指纹位于 `~/Library/Developer/PimTap/DevSigning/identity.sha1`，文件只用于选择及核对身份。重复配置复用原证书。

正常打包继续使用 `./scripts/package.sh`。[签名脚本](../scripts/package-signing.sh)从内到外校验 XPC、访达扩展和主程序的标识及证书指纹。已配置的证书、指纹或签名要求不可用时，保留原包并检查登录钥匙串是否已解锁。请勿删除证书、私钥或指纹文件来绕过报错。新机器、钥匙串重建或证书更换需要重新授权。未配置的全新开发环境仍可使用临时签名。正式打包不使用此开发身份。

签名切换后先复核选字翻译和截图权限。macOS 27 的选字权限位于「隐私与安全性 → 系统与 App 保护覆盖」，较早系统称为「辅助功能」。进入 AI 对话时系统也可能要求允许读取原有历史密钥。只在确认请求来自自己的开发包时授权。无需重置系统权限或清空本机历史。

构建后运行 [`./Tests/Updates/dev-signing.sh`](../Tests/Updates/dev-signing.sh) 可在隔离副本上改变资源、重新签名，验证新内容仍满足原签名要求。系统是否延续既有授权需要单独实测。

## 更新来源与签名

日常执行 `./scripts/package.sh` 生成 `build/PimTap Dev.app`。开发版使用 `org.pimtap.app.dev`，单独存储在 `~/Library/Application Support/PimTap Dev/`，不迁移旧设置，也不嵌入 Sparkle。

正式打包使用 `./scripts/package.sh --release`，默认使用 [PimTap 发布仓库](https://github.com/0x03b5/pimtap/releases)和[固定的公钥](../scripts/update-config.sh)。首次打包下载并校验 Sparkle。Apple Silicon 使用 `appcast.xml`，Intel 使用 `appcast-x86_64.xml`。清单中的 ZIP 始终指向具体发布标签。改变「关于」中的项目主页不会改变更新来源。

- 稳定版从 `https://github.com/OWNER/REPOSITORY/releases/latest/download/清单文件名` 读取。测试版不会替换 Latest 或修改现有正式版附件。
- 测试版从 `https://raw.githubusercontent.com/OWNER/REPOSITORY/updates-beta/清单文件名` 读取。独立分支只存两份已签名清单，每次正式版或测试版发布后一起更新。刚发布时缓存刷新可能需要几分钟。测试包的清单带 `sparkle:channel` 标记 `beta`，仅测试通道允许。稳定包不带通道标记。
- 测试版清单下载失败时，PimTap 通过 GitHub API 读取同一分支的版本号，再从该版本的 Release 附件重试一次。签名验证失败、取消检查或下载更新包失败时均不会触发此重试。
- 两个通道都校验清单签名、应用标识和 ZIP 签名。安装架构决定清单文件名。应用只接受打包配置指定的仓库，不允许从偏好导入任意更新地址。

- 运行 `PIMTAP_UPDATE_REPOSITORY=off ./scripts/package.sh --release` 可打包不含更新组件的版本。单独运行 `swift build` 也不嵌入 Sparkle。
- 独立发行时，设置 `PIMTAP_UPDATE_REPOSITORY` 和 `PIMTAP_UPDATE_PUBLIC_KEY`，使用自己的仓库和独立密钥。首次运行 `./scripts/sparkle.sh` 后，用 `./build/Sparkle/bin/generate_keys --account 账户名` 生成密钥，并在签名脚本中使用对应账户。已有通道必须沿用配对私钥，换公钥会导致旧客户端无法验证更新。
- 官方签名私钥保存在发布设备的登录钥匙串中，账户为 `org.pimtap.app`。请安全备份，禁止写入代码、命令参数和日志。官方代码签名证书与更新密钥分别保管。独立仓库若使用标签自动发布，先保护正式版标签和工作流，再通过安全途径将配对私钥配置为 GitHub Actions Secret `PIMTAP_UPDATE_PRIVATE_KEY`。官方仓库无须再配置公钥变量。其他仓库通过仓库变量 `PIMTAP_UPDATE_PUBLIC_KEY` 启用更新，未配置时其 CI 产出离线版。

## 通过标签构建与发布

1. 修改 [应用属性](../Resources/Info.plist) 中的 `CFBundleShortVersionString` 和 `CFBundleVersion`。展示版本采用三段数字，**每次发布都要增加构建号**。更新器按构建号判断新旧，同一构建号不会再次提示升级。测试版把 `PimTapPrerelease` 设为 `beta.1`、`beta.2` 等，正式版移除此键。
2. 确认待发布提交已在 GitHub 公开，且包含[发布工作流](../.github/workflows/ci.yml)。在该公开提交上创建标签并推送到 GitHub。正式版使用 `v` 加展示版本，例如 `v0.5.0`，测试版可使用 `v0.5.0-beta.1`。标签必须与应用版本一致。仅推送分支、提交拉取请求或手动运行工作流都不会公开发布。
3. 等待兼容性和完整测试通过。macOS 26 构建 Intel 版，macOS 27 构建 Apple Silicon 版。两个 DMG 均会挂载并检查签名和「应用程序」链接。官方仓库始终停在构建阶段，发布机完成代码签名并复核标签指向和 SHA-256 后创建 Release，正式版标记为 Latest，测试版标记为 Pre-release。已发布的版本不会被覆盖。
4. 两个通道都核对 ZIP 中的架构、版本、构建号、公钥和清单地址。未在 Actions 配置签名私钥时，工作流保留两种架构的产物供本机签名，跳过自动发布。每次发布都包含两个 DMG、源码 ZIP、两个更新 ZIP、两份签名清单及 `SHA256SUMS`。下载全部附件后可执行 `shasum -a 256 -c SHA256SUMS` 核对。
5. [发布脚本](../scripts/release.sh)先校验清单和构建号，创建 Release 后再按 GitHub 返回的下载地址及 SHA-256 核对在线更新附件。[清单发布脚本](../scripts/publish-beta-feed.py)用单次提交更新 `updates-beta`，拒绝回退或以不同内容替换同一构建号。首次发布创建独立根提交，需要仓库内容写入权限。若 Release 已发布但清单同步中断，在同一份 `build/dist` 中执行 `python3 ../../scripts/publish-beta-feed.py OWNER/REPOSITORY 标签 --publish` 重试，勿重新签名或覆盖附件。
6. 用上一版的测试副本分别检查两种通道，确认版本正确、取消后旧版可用、同意后安装并重启、再检查显示已是最新版。已升级的客户端需要更高构建号的修复版。

发布构建的符号保存与恢复见[调试符号归档](Diagnostics.md#调试符号归档)。

## 本机打包与签名

运行 `./scripts/package.sh --release` 后，可执行 `./scripts/dmg.sh build/PimTap.app build/PimTap.dmg` 生成本机架构的安装镜像。双击打开 DMG，将 PimTap 拖至「应用程序」。脚本会拒绝覆盖已有文件。

独立仓库在本机为当前架构生成签名更新包时，先配置自己的仓库和更新公钥，核对发布提交、构建号和打包来源。以下命令从钥匙串读取已有密钥，不上传任何文件。

```sh
./scripts/package.sh --release
version=$(plutil -extract CFBundleShortVersionString raw build/PimTap.app/Contents/Info.plist)
suffix=$(plutil -extract PimTapPrerelease raw build/PimTap.app/Contents/Info.plist 2>/dev/null) || suffix=''
version="$version${suffix:+-$suffix}"
arch=$(lipo -archs build/PimTap.app/Contents/MacOS/PimTap)
mkdir -p build/dist
zip="build/dist/PimTap-$version-$arch-update.zip"
ditto -c -k --keepParent build/PimTap.app "$zip"
./scripts/update-feed.sh "v$version" "$zip"
```

官方发布时，将同一公开标签的原始构建产物放入 `build/unsigned`，先核对 CI 归档摘要、原始 `SHA256SUMS`、源码、两个架构的签名、更新公钥和应用标识。使用已解锁的发布钥匙串，可用 `PIMTAP_RELEASE_KEYCHAIN` 指定其路径。密钥与加密备份均在仓库外保管，禁止上传到 CI。证书指纹固定在签名脚本中，缺少匹配身份时停止发布。更换证书会改变代码身份。

在标签对应的公开源码目录运行以下命令。签名脚本从内到外签署自有组件，保留访达扩展权限及更新框架原始签名，在新的 `build/dist` 目录生成两个 DMG 和两份 ZIP。随后对最终 ZIP 和清单签名。最后一行会校验两种安装方式的代码身份及内容一致性并公开发布，要求本机的 `github-main`、标签和远程提交一致。

```sh
tag=v0.7.0
./scripts/sparkle.sh
./scripts/release-sign.sh prepare "$tag"
for arch in arm64 x86_64; do
    ./scripts/update-feed.sh "$tag" "build/dist/PimTap-${tag#v}-$arch-update.zip"
done
(cd build/dist && shasum -a 256 PimTap-* appcast*.xml > SHA256SUMS)
./scripts/release.sh --local "$tag"
```

## 验证范围

执行 `./Tests/Updates/release.sh` 可离线验证附件选择、首次发布、重复提交、拒绝回退与错误清单。执行 `./Tests/Updates/run.sh` 可在临时目录验证更新服务启动、默认联网策略、签名清单和 ZIP、错误公钥、测试版标签以及篡改后的拒绝路径。首次执行需要联网获取框架，测试不向发布仓库发送请求，也不替换已安装应用。Sparkle 的许可和第三方声明随启用更新的应用保存在 `Contents/Resources/Sparkle-LICENSE`。
