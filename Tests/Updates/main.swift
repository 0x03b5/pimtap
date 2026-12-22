import AppKit

_ = NSApplication.shared
let updates = AppUpdates()
updates.start()
precondition(updates.unavailable == nil && !updates.automatic)
precondition(updates.responds(to: NSSelectorFromString("standardUserDriverShouldHandleShowingScheduledUpdate:andInImmediateFocus:")))
precondition(updates.responds(to: NSSelectorFromString("standardUserDriverWillHandleShowingUpdate:forUpdate:state:")))
precondition(updates.setAutomatic(true) && updates.automatic)
precondition(updates.setAutomatic(false) && !updates.automatic)
print("PASS · updater starts offline with manual checks and an opt-in schedule")
