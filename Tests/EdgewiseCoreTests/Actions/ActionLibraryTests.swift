import Foundation
import Testing

@testable import EdgewiseCore

@Suite struct ActionLibraryTests {
    /// The actions added for the corners: windows, Spaces, system and screenshots.
    let added: [Action] = [
        .fillOrCenterWindow, .minimizeWindow, .toggleFullScreen, .hideApp, .closeWindow, .moveToNextDisplay,
        .previousSpace, .nextSpace, .spotlight, .notificationCenter, .emojiAndSymbols, .sleepDisplay, .screenshotArea,
        .screenshotAreaToClipboard,
    ]

    @Test func theLibraryOffersEveryNewActionOnce() {
        #expect(added.count == 14)
        for action in added { #expect(Action.library.filter { $0 == action }.count == 1) }
        #expect(Set(Action.library).count == Action.library.count)
    }

    @Test func everyActionInTheLibraryHasItsOwnTitleAndASymbol() {
        let titles = Action.library.map(\.title)
        #expect(Set(titles).count == titles.count)
        for action in Action.library {
            #expect(!action.title.isEmpty)
            #expect(!action.symbol.isEmpty)
        }
    }

    @Test func theNewActionsSurviveStorageOnEveryTrigger() {
        for (index, action) in added.enumerated() {
            var settings = Settings()
            let trigger = Trigger.allCases[index % Trigger.allCases.count]
            settings.bindings[trigger] = action
            let back = Settings.decode(settings.encoded())
            #expect(back.bindings[trigger] == action)
            #expect(back.bindings == settings.bindings)
        }
    }

    @Test func theStoredNamesStayAsTheyAre() {
        // Saved settings name each action; renaming a case would quietly reset the user's binding.
        let names: [(String, Action)] = [
            ("fillOrCenterWindow", .fillOrCenterWindow), ("minimizeWindow", .minimizeWindow),
            ("toggleFullScreen", .toggleFullScreen), ("hideApp", .hideApp), ("closeWindow", .closeWindow),
            ("moveToNextDisplay", .moveToNextDisplay), ("previousSpace", .previousSpace), ("nextSpace", .nextSpace),
            ("spotlight", .spotlight), ("notificationCenter", .notificationCenter),
            ("emojiAndSymbols", .emojiAndSymbols), ("sleepDisplay", .sleepDisplay),
            ("screenshotArea", .screenshotArea), ("screenshotAreaToClipboard", .screenshotAreaToClipboard),
        ]
        #expect(names.count == added.count)
        for (name, action) in names {
            let json = #"{"bindings":{"topLeftDoubleTap":{"\#(name)":{}}}}"#
            #expect(Settings.decode(Data(json.utf8)).bindings[.topLeftDoubleTap] == action)
        }
    }

    @Test func anActionFromANewerVersionKeepsTheCornersDefaults() {
        let json = #"{"bindings":{"topLeftDoubleTap":{"warpDrive":{}},"topRightDoubleTap":{"spotlight":{}}}}"#
        let bindings = Settings.decode(Data(json.utf8)).bindings
        #expect(bindings[.topLeftDoubleTap] == .missionControl)
        #expect(bindings[.topRightDoubleTap] == .spotlight)
    }

    @Test func theCornersStillDefaultToMissionControlAndMute() {
        #expect(Bindings()[.topLeftDoubleTap] == .missionControl)
        #expect(Bindings()[.topRightDoubleTap] == .muteToggle)
    }

    @Test func onlyHideAndSleepWorkWithoutAccessibility() {
        let without = added.filter { !$0.needsAccessibility }
        #expect(without == [.hideApp, .sleepDisplay])
        #expect(!Action.missionControl.needsAccessibility)
        #expect(Action.keyboardShortcut(KeyCombo(keyCode: 48, modifiers: 0, display: "⇥")).needsAccessibility)
    }

    @Test func noNewActionIsMedia() {
        #expect(added.allSatisfy { !$0.isMedia })
    }
}

@Suite struct SystemHotKeyTests {
    @Test func theStandardShortcutsAreTheSystemsOwn() {
        let area = SystemHotKey.standard(for: .screenshotArea)!
        #expect(area.id == 30)
        #expect(area.keyCode == 21)
        #expect(area.modifiers == SystemHotKey.shift | SystemHotKey.command)
        #expect(area.display == "⇧⌘4")
        #expect(SystemHotKey.standard(for: .screenshotAreaToClipboard)?.display == "⌃⇧⌘4")
        #expect(SystemHotKey.standard(for: .screenshotAreaToClipboard)?.id == 31)
        #expect(SystemHotKey.standard(for: .spotlight)?.display == "⌘Space")
        #expect(SystemHotKey.standard(for: .spotlight)?.id == 64)
        #expect(SystemHotKey.standard(for: .previousSpace)?.display == "⌃←")
        #expect(SystemHotKey.standard(for: .previousSpace)?.id == 79)
        #expect(SystemHotKey.standard(for: .nextSpace)?.display == "⌃→")
        #expect(SystemHotKey.standard(for: .nextSpace)?.id == 81)
        // The arrows carry the function bit, as the keyboard's own arrow keys do.
        #expect(SystemHotKey.standard(for: .nextSpace)!.modifiers & SystemHotKey.function != 0)
        let emoji = SystemHotKey.standard(for: .emojiAndSymbols)!
        #expect(emoji.id == nil)
        #expect(emoji.display == "⌃⌘Space")
        #expect(SystemHotKey.standard(for: .missionControl) == nil)
        #expect(SystemHotKey.standard(for: .notificationCenter) == nil)
    }

    @Test func aShortcutTheUserMovedIsPressedWhereItIsNow() {
        // Spotlight moved to Option-Space, as when another launcher takes Command-Space.
        let list: [String: Any] = [
            "64": ["enabled": true, "value": ["parameters": [65535, 49, 524_288], "type": "standard"]]
        ]
        let key = SystemHotKey.current(for: .spotlight, in: list)!
        #expect(key.enabled)
        #expect(key.keyCode == 49)
        #expect(key.modifiers == SystemHotKey.option)
        #expect(key.display == "⌥Space")
    }

    @Test func aShortcutTurnedOffIsNotPressed() {
        let off: [String: Any] = [
            "79": ["enabled": false, "value": ["parameters": [65535, 123, 8_650_752], "type": "standard"]],
            "81": ["enabled": 0],
        ]
        #expect(SystemHotKey.current(for: .previousSpace, in: off)?.enabled == false)
        #expect(SystemHotKey.current(for: .nextSpace, in: off)?.enabled == false)
        // An entry with no key at all has nothing to press either.
        let none: [String: Any] = ["30": ["enabled": true, "value": ["parameters": [65535, 65535, 0]]]]
        #expect(SystemHotKey.current(for: .screenshotArea, in: none)?.enabled == false)
    }

    @Test func aMissingOrDamagedEntryKeepsTheStandardShortcut() {
        let standard = SystemHotKey.standard(for: .screenshotArea)
        #expect(SystemHotKey.current(for: .screenshotArea, in: nil) == standard)
        #expect(SystemHotKey.current(for: .screenshotArea, in: [:]) == standard)
        #expect(SystemHotKey.current(for: .screenshotArea, in: ["30": "nonsense"]) == standard)
        #expect(SystemHotKey.current(for: .screenshotArea, in: ["30": ["value": ["parameters": [1]]]]) == standard)
        // Emoji & Symbols is not in the list: whatever the list says, the standard keys.
        #expect(SystemHotKey.current(for: .emojiAndSymbols, in: ["64": ["enabled": false]])?.enabled == true)
    }

    @Test func theListsOwnNumbersReadAsTheyAreWritten() {
        // As the preferences hold them: NSNumbers, the arrows' modifiers with the function bit.
        let list: [String: Any] = [
            "81": [
                "enabled": NSNumber(value: true),
                "value": ["parameters": [NSNumber(value: 65535), NSNumber(value: 124), NSNumber(value: 8_650_752)]],
            ],
            "31": ["enabled": NSNumber(value: 1), "value": ["parameters": [52, 21, 1_441_792]]],
        ]
        #expect(SystemHotKey.current(for: .nextSpace, in: list) == SystemHotKey.standard(for: .nextSpace))
        #expect(SystemHotKey.current(for: .screenshotAreaToClipboard, in: list)?.display == "⌃⇧⌘4")
    }
}
