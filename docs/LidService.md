# Closed-lid builds and recovery

**English** · [简体中文](LidService.zh-CN.md) · [Commands](../README.en.md#keep-awake-and-cleaning)

Standard builds use an idle sleep assertion that macOS releases on exit. They never install a daemon. Keep the lid open. The screen can sleep and the Mac can still lock. **No closed-lid configuration has been certified by this change.**

## Maintainer validation

The opt-in service uses the undocumented system-wide `pmset disablesleep` setting. It can interfere with manual sleep and other power utilities. Never enable it alongside another sleep manager. Starting with sleep already disabled or an unknown value is rejected. A concurrent write of the same value by another utility cannot be distinguished.

For an isolated test build, set `PIMTAP_LID_HOST` to a single hardware and OS tuple such as `Mac15,3@15.6.0` (format example only) and `PIMTAP_SIGN_IDENTITY` to a Developer ID Application signing identity before running `./scripts/package.sh --release`. Signatures on the app and helper must share a team. Notarize and staple the app separately. Install it in Applications. Use the closed-lid option in the wake picker to request administrator approval in Login Items, then reopen the picker. The signed host checks the exact OS patch version. Revalidate after updates.

Before distributing a build, verify all seven durations on that specific Mac. Test on AC with no external display. Check locking, closing the lid, remote reconnection, screen refresh, pointer and keyboard input, and normal display sleep. Test disconnecting power, service interruption, app crashes, reboot and restore failure on a supervised test Mac. Check the original setting after every case. Never pack an awake Mac. Reverting the setting may not immediately put an already closed Mac to sleep.

## Recovery

The helper records a pending change in a root-owned journal before writing. It checks power and temperature, requires a renewal every 30 seconds, and attempts recovery on disconnect or restart. Power loss, removal of the app or disabling the helper can prevent recovery. Stop closed-lid mode before updating or removing the app. If the rabbit menu offers recovery, keep the lid open, re-enable the service and retry. Check `pmset -g` for `SleepDisabled`. Only if the original value was 0, the helper is stopped and no other utility owns the setting, an administrator can restore it with `sudo /usr/bin/pmset -a disablesleep 0` and verify again. If unsure, contact the Mac administrator.
