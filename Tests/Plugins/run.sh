#!/bin/zsh
set -euo pipefail
cd -P "$(dirname "$0")/../.."
mkdir -p .build
stage=$(mktemp -d "$PWD/.build/plugin-checks.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
kit=Sources/PimTapKit
sources=(Plugins/SDK/PluginPanel.swift Plugins/Chat/MainPanel.swift Plugins/Logic/Chat.swift
    $kit/Language/ChatImage.swift $kit/UI/{Panel,Controls,Dialogs,SettingsControls}.swift $kit/Plugins/PluginHTTP.swift)
swift scripts/embed-localization.swift $sources > "$stage/EmbeddedStrings.swift"
swiftc Sources/PimTapLocalization/Localization.swift "$stage/EmbeddedStrings.swift" -swift-version 6 -parse-as-library -D PIMTAP_PLUGIN Tests/Plugins/ChatPanelChecks.swift \
    $sources -o "$stage/check"
unset PIMTAP_LANGUAGE
"$stage/check"
for language in en zh-Hans fr; do
    PIMTAP_LANGUAGE=$language "$stage/check"
done
