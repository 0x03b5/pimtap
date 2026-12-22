import Carbon.HIToolbox
import Foundation
import Testing
@testable import PimTapKit

@Test func commandGraveIsAValidLauncherShortcut() throws {
    let key = Shortcut(code: UInt32(kVK_ANSI_Grave), modifiers: UInt32(cmdKey))
    #expect(key == .commandGrave)
    #expect(key.problem == nil)
    #expect(key.display == "⌘`")
    let data = try JSONEncoder().encode(key)
    #expect(try JSONDecoder().decode(Shortcut.self, from: data) == key)
}

@Test func commandGraveKeepsOtherShortcutRestrictions() {
    for modifiers in [0, shiftKey] {
        #expect(Shortcut(code: UInt32(kVK_ANSI_Grave), modifiers: UInt32(modifiers)).problem != nil)
    }
    for code in [kVK_ANSI_C, kVK_ANSI_1, kVK_ANSI_Q] {
        #expect(Shortcut(code: UInt32(code), modifiers: UInt32(cmdKey)).problem != nil)
    }
}
