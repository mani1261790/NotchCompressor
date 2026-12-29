import XCTest
@testable import NotchCompressorCore

final class NotchIdleTests: XCTestCase {
    func testStationaryHoverNeedsTicksOnlyUntilExpansionOrExit() {
        var state = NotchHoverState()
        XCTAssertFalse(state.awaitingExpansion)
        state.update(insideTrigger: true, insidePanel: false, now: 1)
        XCTAssertTrue(state.awaitingExpansion)
        state.update(insideTrigger: false, insidePanel: false, now: 1.1)
        XCTAssertFalse(state.awaitingExpansion)
        state.update(insideTrigger: true, insidePanel: false, now: 2)
        XCTAssertTrue(state.awaitingExpansion)
        state.update(insideTrigger: true, insidePanel: false, now: 2.19)
        XCTAssertTrue(state.expanded)
        XCTAssertFalse(state.awaitingExpansion)
        state.reset()
        XCTAssertFalse(state.awaitingExpansion)
        XCTAssertFalse(state.expanded)
    }

    func testDelayedProviderSurvivesExitAndReentryUntilRelease() {
        var files = FileDragState(changeCount: 10)
        var destination = NativeDropSession()
        files.update(changeCount: 11, leftButtonDown: true, hasFiles: false)
        XCTAssertFalse(files.active)
        files.update(changeCount: 11, leftButtonDown: true, hasFiles: true)
        XCTAssertTrue(files.active)
        destination.entered()
        destination.ended()
        XCTAssertFalse(destination.holdsPanelOpen(leftButtonDown: true, now: 1))
        XCTAssertTrue(files.active)
        destination.entered()
        files.end()
        XCTAssertTrue(destination.holdsPanelOpen(leftButtonDown: false, now: 1.01))
        destination.ended()
        XCTAssertFalse(destination.holdsPanelOpen(leftButtonDown: false, now: 1.02))
        files.update(changeCount: 11, leftButtonDown: true, hasFiles: true)
        XCTAssertFalse(files.active)
        files.update(changeCount: 12, leftButtonDown: true, hasFiles: true)
        XCTAssertTrue(files.active)
    }

    func testCancelBeforeURLResolutionDoesNotRearmOnClick() {
        var files = FileDragState(changeCount: 2)
        files.update(changeCount: 3, leftButtonDown: true, hasFiles: false)
        files.end()
        files.update(changeCount: 3, leftButtonDown: true, hasFiles: true)
        XCTAssertFalse(files.active)
    }
}
