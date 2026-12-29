# Developing and publishing PimTap plugins

[简体中文](README.md) · **English**

Each plugin provides one launcher command and one AppKit panel. PimTap keeps the command metadata, signed receipt, and enabled state on the Mac. The executable installs separately, runs when you invoke the command, and exits when its panel closes. See [JSON Formatter](JSON), [AI Quick Chat](Chat), and [Currency Converter](Currency) for working examples.

Plugins default to Simplified Chinese. When launched from PimTap, they use its interface language. Choose **English** in **Settings → General → Language**, quit and reopen PimTap, then launch the plugin again.

AI Quick Chat version 3 adds a **Multimodal model** checkbox below the model name. It defaults to off and applies to this window. Enable it to paste one image with ⌘V or **Paste Image**. Remove the image or press ⌘↩ to review the image, text and HTTPS destination before confirming. The service may retain content or charge fees. Follow-ups omit previous images. Copy image content because the plugin has no file access.

Press ⌥V (or your custom clipboard shortcut), choose a history item or snippet and press Return to copy it to the system clipboard and insert it into the question. Older plugins support copy only. Press ⌘V back in the question field. ⌘C, ⌘X and ⌘A use standard editing actions.

## Try a local market

On macOS with Swift 6 command line tools, run these commands from the project root.

~~~sh
./scripts/plugins.sh
PIMTAP_MARKET_URL=local ./scripts/package.sh
open "build/PimTap Dev.app"
~~~

The first command creates packages for the current architecture, the market public key, and a signed catalog in `build/PluginMarket/`. The second embeds the public key and matching catalog snapshot in the app. Plugin programs stay outside the bundle. Open **Plugin Center → Plugin Market**, install a plugin, and turn it on. Enter its command in the launcher and press Return.

When moving a local build, keep the `PluginMarket/` folder beside `PimTap Dev.app`. For an app one level below `build/` without an adjacent market, PimTap can also use `build/PluginMarket/` if its catalog matches the bundled snapshot exactly. After a refresh, **Installed** shows **Update** when a newer release is available. An update disables the plugin. Review its permissions before turning it back on.

Once you have a complete market, run `./scripts/plugins.sh JSON` to rebuild just the JSON plugin and sign a new catalog. The publisher verifies and reuses the other packages. Increment a plugin's manifest version before changing a published release. Users can then select **Refresh** in the market to get the update. Rebuild the full market if another package is missing, its manifest has changed, or you have switched keys.

Ordinary builds use GitHub even when a development market exists. Only `PIMTAP_MARKET_URL=local` selects the local directory. The first local plugin build creates `~/Library/Application Support/PimTap Publisher/development.key`. Keep it private. CI uses a disposable test key. After switching from a development build, reinstall plugins from GitHub and enable them again. The release build does not trust development signatures.

## Contribute a plugin

1. Copy the [JSON manifest](JSON/manifest.json) to `Plugins/Name/manifest.json`. Use your own lowercase reverse domain name as the stable `id`, keep `author` consistent across updates, and start the integer `version` at 1. Supply a title, SF Symbol, description, and 1–16 keywords. PimTap shows the first keyword in the launch hint. Check for conflicts with existing commands and built-in search scopes.
2. Add `MainPanel.swift` in that directory. Define `MainPanel` as a [PluginPanel](SDK/PluginPanel.swift) subclass with a no-argument initializer. Put testable logic in `Plugins/Logic/Name.swift`. The SDK manages the window, keeps content and pending confirmations visible for screenshots when focus changes, closes on Esc, submits on ⌘↩, and cancels requests. Keep credentials masked. Preserve these behaviors and test focus loss, close, cancellation, and failures with synthetic data.
3. Default to `network: false`. If your plugin needs network access, document the service, data sent, user action that triggers it, retention, and potential charges. The entitlement allows outbound connections, so reviewers also check destinations and data handling. Never collect launcher queries, monitor users in the background, download and run code, or log user content.
4. For local tests, add the directory name to the `plugins` array in the [build script](../scripts/plugins.sh) and build with your development key. Submit the source, tests, license, and permission rationale. Keep signing keys, compiled executables, and test credentials out of contributions.
5. Maintainers verify authorship and ownership of identifiers, review code and dependencies, and check for command conflicts, sandbox permissions, network behavior, revocation, and cleanup. Only reviewed releases enter the publishing list. The market signature establishes approval.

## Verify a build

~~~sh
swift test --disable-xctest --no-parallel
./Tests/Plugins/run.sh
PIMTAP_TEST_MARKET="$PWD/build/PluginMarket" swift run NativeSmoke --offscreen
PIMTAP_TEST_MARKET="$PWD/build/PluginMarket" swift run NativeSmoke --routes
~~~

The last command executes programs from the specified directory. Use only a market you built and reviewed. Tests read the key from that directory. A packaged app trusts only the key pinned at build time.

## Maintain an online market

### Host on GitHub

The `main` branch of [0x03b5/pimtap-plugins](https://github.com/0x03b5/pimtap-plugins/blob/main/README.en.md) hosts Apple silicon and Intel builds of all three plugins, their signed catalogs, and the corresponding GPLv3 source. PimTap reads the files directly from GitHub Raw. Users do not need a GitHub account. Contributors can open pull requests in the plugin repository. Maintainers review and sign releases. Restrict write access and protect the publication branch.

Normal builds pin the [GitHub URL and public key](../Sources/PimTapKit/Plugins/Market/GitHub.plist). Both architectures support offline browsing with their respective signed catalog snapshots. Installing or updating requires a download or a verified file import. Run this command from the project root.

~~~sh
./scripts/package.sh
~~~

| Resource | Apple Silicon example |
| --- | --- |
| Repository directory | `arm64/` |
| Signed catalog | `https://raw.githubusercontent.com/0x03b5/pimtap-plugins/main/arm64/catalog.json` |
| Plugin package | `arm64/org.pimtap.json-2-arm64.pimtapplugin` |

1. Configure the release keys in a trusted environment as described below and run `./scripts/plugins.sh`. When updating one plugin, reuse the other signed packages with a command such as `./scripts/plugins.sh JSON`. Keep published filenames and contents immutable.
2. Run `./scripts/plugins.sh --export-github` with only the trusted public key in `PIMTAP_MARKET_PUBLIC_KEY`. The script verifies the catalog and every referenced package, then creates an architecture directory under `build/GitHubMarket.XXXXXXXX/` locally. Keep development keys, the full build directory, app checkout, and private history out of the market repository.
3. Merge the exported `arm64/` or `x86_64/` directory into the market repository root, retaining other architectures and older packages still in use. Publish new packages first, check their Raw URLs, and then update `catalog.json`. GitHub caches can delay the visibility of individual files. Use direct downloads without Git LFS pointers or redirects.
4. Copy the verified catalog to `arm64.json` or `x86_64.json` under `Sources/PimTapKit/Plugins/Market/`. The app bundles only the matching signed catalog.
5. Select **Refresh** to load the new catalog. After publishing, run `PIMTAP_TEST_GITHUB_MARKET=1 swift test --disable-xctest --filter githubMarketUpgradeFromFirstRelease` on Apple Silicon to check downloads and upgrades in a temporary directory.

### Signing and revocation

1. Use one HTTPS directory per architecture and serve files directly. The build script targets macOS 14 on the local architecture. Development builds use ad hoc signing. Check Developer ID signing, notarization, and Gatekeeper before general distribution.
2. Use a dedicated Ed25519 key pair. Supply `PIMTAP_MARKET_PRIVATE_KEY` and `PIMTAP_MARKET_PUBLIC_KEY` to `./scripts/plugins.sh` through a secret manager in a trusted release environment. Each is a Base64-encoded raw 32-byte key. Never expose release signing credentials to contribution or pull request builds. Manage app update keys separately.
3. The official market needs no build variables. For another market, supply the full HTTPS directory in `PIMTAP_MARKET_URL` and pin its public key in `PIMTAP_MARKET_PUBLIC_KEY`. Keep signing keys out of app builds. Select **Refresh** to load a custom catalog.
4. To revoke a version, add the Base64-encoded SHA-256 digest of its executable to [revoked.json](revoked.json). Remove the plugin from the build list or provide a fixed release, then sign a new catalog. Retain previous revocations. After a successful refresh, users can no longer enable or launch the revoked version. Offline devices know only the last verified revocation list.

## File format and runtime boundaries

[Version 1 of the format](../Sources/PimTapKit/Plugins/PluginFormat.swift) uses a signed JSON catalog. Each binary property list package contains a signed release record and an executable of up to 16 MiB. The record binds the command, author, version, architecture, network declaration, size, and SHA-256 digest. The host verifies the record and contents, then checks the macOS signature, identifier, and sandbox entitlements before launch. The SDK receives focus and disconnect signals. Only when the user requests a paste into AI Quick Chat version 3 or later does the host also send a paste signal and the clipboard change count. Text, images and credentials stay out of the pipe.

PimTap stores local plugins under `Plugins.noindex` in the app data directory. Manual imports and updates require confirmation. If you enable automatic import, PimTap checks `Inbox` on startup and whenever the directory changes. It skips installed IDs and retains successfully imported files with an `.imported` suffix. Enable each new installation and update manually. Removal deletes the local executable and activation record and preserves the original imported package.
