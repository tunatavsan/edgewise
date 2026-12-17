import CoreGraphics
import Testing

@testable import EdgewiseCore

@Suite("Replacement dock")
struct ReplacementDockTests {
    @Test func theWindowAtRestMeansHiddenAndGrownMeansShown() {
        // Measured: 198 pt hidden, 640 pt shown, on a 1169 pt tall screen.
        #expect(!ReplacementDock.shows(windowHeight: 198, restHeight: 198, screenHeight: 1169))
        #expect(ReplacementDock.shows(windowHeight: 640, restHeight: 198, screenHeight: 1169))
        // Read first while it shows: its rest is not known yet, but a window that tall can only be the shown dock.
        #expect(ReplacementDock.shows(windowHeight: 640, restHeight: 640, screenHeight: 1169))
        #expect(!ReplacementDock.shows(windowHeight: 0, restHeight: 198, screenHeight: 1169))
    }

    @Test func theDocksReachComesFromItsIcons() {
        #expect(ReplacementDock.reach(iconSize: 64.6) == 89)
        #expect(ReplacementDock.reach(iconSize: nil) == 88)
        #expect(ReplacementDock.reach(iconSize: 400) == 160)
    }

    @Test func itsSettingsAreReadFromTheStoredText() {
        let settings = ReplacementDock.Settings(
            dockSettings: #"{"iconSize":64.6,"dockPosition":"bottom","autoHides":true,"widgets":[]}"#)
        #expect(settings == ReplacementDock.Settings(iconSize: 64.6, bottom: true, hides: true))
        let left = ReplacementDock.Settings(dockSettings: #"{"dockPosition":"left","autoHides":false}"#)
        #expect(left == ReplacementDock.Settings(iconSize: nil, bottom: false, hides: false))
        #expect(ReplacementDock.Settings(dockSettings: "not json") == nil)
    }
}
