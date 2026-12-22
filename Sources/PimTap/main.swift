import AppKit
import PimTapKit

NativeMessaging.serveIfRequested()
let app = NSApplication.shared
let delegate = PimTapDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
