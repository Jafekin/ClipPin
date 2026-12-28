import Testing
@testable import ClipPinApp

struct UpdateActivityTests {
    @Test func idleRestartWaitsForInteractionToEnd() {
        let recent = UpdateActivity(pinCount: 0, capturing: false, panelOpen: false, idleSeconds: 29)
        let openPanel = UpdateActivity(pinCount: 0, capturing: false, panelOpen: true, idleSeconds: 300)
        let idle = UpdateActivity(pinCount: 0, capturing: false, panelOpen: false, idleSeconds: 30)
        #expect(!recent.canRestartAutomatically)
        #expect(!openPanel.canRestartAutomatically)
        #expect(idle.canRestartAutomatically)
    }

    @Test func unfinishedCapturesAndHiddenPinsBlockRelaunchEvenAfterLongIdle() {
        let hiddenPin = UpdateActivity(pinCount: 1, capturing: false, panelOpen: false, idleSeconds: 3600)
        let capture = UpdateActivity(pinCount: 0, capturing: true, panelOpen: false, idleSeconds: 3600)
        for activity in [hiddenPin, capture] {
            #expect(activity.hasUnfinishedWork)
            #expect(!activity.canRestartAutomatically)
        }
    }
}
