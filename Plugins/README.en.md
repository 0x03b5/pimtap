# Developing and publishing PimTap plugins

[简体中文](README.md) · **English**

Each plugin provides one launcher command and one AppKit panel. PimTap keeps the command metadata, signed receipt, and enabled state on the Mac. The executable installs separately, runs when you invoke the command, and exits when its panel closes. See [JSON Formatter](JSON), [AI Quick Chat](Chat), and [Currency Converter](Currency) for working examples.

Plugins default to Simplified Chinese. When launched from PimTap, they use its interface language. Choose **English** in **Settings → General → Language**, quit and reopen PimTap, then launch the plugin again.

## Try a local market

On macOS with Swift 6 command line tools, run these commands from the project root.

~~~sh
./scripts/plugins.sh
./scripts/package.sh
open build/PimTap.app
~~~

The first command creates packages for the current architecture, the market public key, and a signed catalog in `build/PluginMarket/`. The second embeds the public key and matching catalog snapshot in the app. Plugin programs stay outside the bundle. Quit any older build, open **Plugin Center → Plugin Market**, install a plugin, and turn it on. Enter its command in the launcher and press Return.

Once you have a complete market, run `./scripts/plugins.sh JSON` to rebuild just the JSON plugin and sign a new catalog. The publisher verifies and reuses the other packages. Increment a plugin's manifest version before changing a published release. Users can then select **Refresh** in the market to get the update. Rebuild the full market if another package is missing, its manifest has changed, or you have switched keys.

The first local build creates `~/Library/Application Support/PimTap Publisher/development.key`. Keep it private. CI uses a disposable test key and excludes that key from normal app builds. A standalone app build without a market key supports core features but cannot access the market or import plugins.

## Contribute a plugin

1. Copy the [JSON manifest](JSON/manifest.json) to `Plugins/Name/manifest.json`. Use your own lowercase reverse domain name as the stable `id`, keep `author` consistent across updates, and start the integer `version` at 1. Supply a title, SF Symbol, description, and 1–16 keywords. PimTap shows the first keyword in the launch hint. Check for conflicts with existing commands and built-in search scopes.
2. Add `MainPanel.swift` in that directory. Define `MainPanel` as a [PluginPanel](SDK/PluginPanel.swift) subclass with a no-argument initializer. Put testable logic in `Plugins/Logic/Name.swift`. The SDK manages the window, covers sensitive content on focus loss, closes on Esc, submits on ⌘↩, and cancels requests. Preserve these behaviors and test focus loss, close, cancellation, and failures with synthetic data.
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

The `main` branch of [0x03b5/pimtap-plugins](https://github.com/0x03b5/pimtap-plugins/blob/main/README.en.md) hosts three Apple Silicon plugins, the signed catalog, and corresponding GPLv3 source. PimTap reads the files directly from GitHub Raw. Users do not need a GitHub account. Contributors can open pull requests in the plugin repository. Maintainers review and sign releases. Restrict write access and protect the publication branch.

To connect a build to this market, run the following command from the app project root. It pins the original market public key locally.

~~~sh
PIMTAP_MARKET_URL=github PIMTAP_MARKET_PUBLIC_KEY='TEcynsBBCQYJuVGh+kz4S25U9a7aGdhdwDLONAjypPk=' ./scripts/package.sh
~~~

| Resource | Apple Silicon example |
| --- | --- |
| Repository directory | `arm64/` |
| Signed catalog | `https://raw.githubusercontent.com/0x03b5/pimtap-plugins/main/arm64/catalog.json` |
| Plugin package | `arm64/org.pimtap.json-1-arm64.pimtapplugin` |

1. Configure the release keys in a trusted environment as described below and run `./scripts/plugins.sh`. When updating one plugin, reuse the other signed packages with a command such as `./scripts/plugins.sh JSON`. Keep published filenames and contents immutable.
2. Run `./scripts/plugins.sh --export-github` with only the trusted public key in `PIMTAP_MARKET_PUBLIC_KEY`. The script verifies the catalog and every referenced package, then creates an architecture directory under `build/GitHubMarket.XXXXXXXX/` locally. Keep development keys, the full build directory, app checkout, and private history out of the market repository.
3. Merge the exported `arm64/` into the market repository root, retaining other architectures and older packages still in use. Publish new packages first, check their Raw URLs, and then update `catalog.json`. GitHub caches can delay the visibility of individual files. Use direct downloads without Git LFS pointers or redirects.
4. Set the app repository's Actions variables to `PIMTAP_MARKET_URL=github` and the release public key in `PIMTAP_MARKET_PUBLIC_KEY`. With the public key already set, use `PIMTAP_MARKET_URL=github ./scripts/package.sh` locally. The script selects the build architecture. Intel requires a separate `x86_64/` build and publication. For a different repository or host, supply the full HTTPS directory URL.
5. Select **Refresh** in an app configured for the market. Download, install, and enable a plugin. Future releases using the same key and URL are available on refresh. Unconfigured development builds continue to use the directory next to the app.

### Signing and revocation

1. Use one HTTPS directory per architecture and serve files directly. The build script targets macOS 14 on the local architecture. Development builds use ad hoc signing. Check Developer ID signing, notarization, and Gatekeeper before general distribution.
2. Use a dedicated Ed25519 key pair. Supply `PIMTAP_MARKET_PRIVATE_KEY` and `PIMTAP_MARKET_PUBLIC_KEY` to `./scripts/plugins.sh` through a secret manager in a trusted release environment. Each is a Base64-encoded raw 32-byte key. Never expose release signing credentials to contribution or pull request builds. Manage app update keys separately.
3. App packaging needs only `PIMTAP_MARKET_URL` and `PIMTAP_MARKET_PUBLIC_KEY`. CI reads repository variables with those names. Keep the private key out of app builds. Users without a bundled catalog can select **Refresh** to load it.
4. To revoke a version, add the Base64-encoded SHA-256 digest of its executable to [revoked.json](revoked.json). Remove the plugin from the build list or provide a fixed release, then sign a new catalog. Retain previous revocations. After a successful refresh, users can no longer enable or launch the revoked version. Offline devices know only the last verified revocation list.

## File format and runtime boundaries

[Version 1 of the format](../Sources/PimTapKit/Plugins/PluginFormat.swift) uses a signed JSON catalog. Each binary property list package contains a signed release record and an executable of up to 16 MiB. The record binds the command, author, version, architecture, network declaration, size, and SHA-256 digest. The host verifies the record and contents, then checks the macOS signature, identifier, and sandbox entitlements before launch. The SDK receives only focus and disconnect signals from the host.

PimTap stores local plugins under `Plugins.noindex` in the app data directory. Manual imports and updates require confirmation. If you enable automatic import, PimTap checks `Inbox` on startup and whenever the directory changes. It skips installed IDs and retains successfully imported files with an `.imported` suffix. Enable each new installation and update manually. Removal deletes the local executable and activation record and preserves the original imported package.
