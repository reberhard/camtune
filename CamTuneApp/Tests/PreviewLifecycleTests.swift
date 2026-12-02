import Foundation
import Testing
@testable import OjoApp

// 2026-12-02: Ojo restarted the iPhone preview behind a closed popover when the phone
// rejoined on Dec 1, then held the Continuity Camera stream for 19.5 hours after the
// phone dropped. macOS deferred tearing the dead phone down, and Zoom attached to its
// frozen, blurred placeholder. These tests pin the preview to "popover open on the main
// page" with no hardware: the start/stop overrides stand in for the real camera.

@MainActor
private final class PreviewProbe {
    var starts = 0
    var stops = 0
}

@MainActor
private func makeState(camera: String? = "Test iPhone") -> (AppState, PreviewProbe) {
    let state = AppState()
    let probe = PreviewProbe()
    state.iPhoneCameraName = camera
    state.cameraChangeSettle = .milliseconds(20)
    state.cameraRefreshOverride = {}
    state.previewStartOverride = { probe.starts += 1; return true }
    state.previewStopOverride = { probe.stops += 1 }
    return (state, probe)
}

@MainActor @Test func cameraAppearingWhilePopoverClosedDoesNotStartPreview() {
    let (state, probe) = makeState(camera: nil)
    state.iPhoneCameraName = "Test iPhone"
    state.syncPreviewLifecycle()
    state.startPreview()   // even a direct call is refused
    #expect(!state.isPreviewRunning)
    #expect(probe.starts == 0)
}

@MainActor @Test func cameraReconnectWhilePopoverClosedDoesNotStartPreview() async throws {
    let (state, probe) = makeState()
    state.cameraListChanged()
    try await Task.sleep(for: .milliseconds(200))
    #expect(!state.isPreviewRunning)
    #expect(probe.starts == 0)
}

@MainActor @Test func cameraReconnectWhilePopoverOpenRestartsPreview() async throws {
    let (state, probe) = makeState()
    state.setPopoverOpen(true)
    #expect(probe.starts == 1)
    state.cameraListChanged()
    try await Task.sleep(for: .milliseconds(200))
    #expect(probe.stops == 1)
    #expect(probe.starts == 2)
    #expect(state.isPreviewRunning)
}

@MainActor @Test func popoverClosedDuringReconnectSettleDoesNotRestart() async throws {
    let (state, probe) = makeState()
    state.cameraChangeSettle = .milliseconds(100)
    state.setPopoverOpen(true)
    state.cameraListChanged()
    state.setPopoverOpen(false)
    try await Task.sleep(for: .milliseconds(300))
    #expect(!state.isPreviewRunning)
    #expect(probe.starts == 1)
}

@MainActor @Test func popoverOpenAndCloseControlsPreview() {
    let (state, probe) = makeState()
    state.setPopoverOpen(true)
    #expect(state.isPreviewRunning)
    #expect(probe.starts == 1)
    state.setPopoverOpen(false)
    #expect(!state.isPreviewRunning)
    #expect(probe.stops == 1)
}

@MainActor @Test func switchingToMoreToolsStopsPreviewAndReturningRespectsPopoverState() {
    let (state, probe) = makeState()
    state.setPopoverOpen(true)
    state.setMainPageVisible(false)
    #expect(!state.isPreviewRunning)
    state.setMainPageVisible(true)
    #expect(state.isPreviewRunning)
    #expect(probe.starts == 2)

    state.setPopoverOpen(false)
    state.setMainPageVisible(false)
    state.setMainPageVisible(true)
    #expect(!state.isPreviewRunning)
    #expect(probe.starts == 2)
}

@MainActor @Test func closingPopoverDuringActiveOperationDefersStopUntilCompletion() {
    let (state, probe) = makeState()
    state.setPopoverOpen(true)
    state.isChecking = true
    state.setPopoverOpen(false)
    #expect(state.isPreviewRunning)
    #expect(probe.stops == 0)
    state.isChecking = false   // the operation finishing releases the camera by itself
    #expect(!state.isPreviewRunning)
    #expect(probe.stops == 1)
}

@MainActor @Test func everyOperationFlagReleasesTheHeldPreview() {
    let flags: [ReferenceWritableKeyPath<AppState, Bool>] = [
        \.isChecking, \.isOptimizing, \.isCalibrating, \.isDeepRepairing, \.isMeetingReadyRunning,
    ]
    for flag in flags {
        let (state, probe) = makeState()
        state.setPopoverOpen(true)
        state[keyPath: flag] = true
        state.setPopoverOpen(false)
        #expect(state.isPreviewRunning)
        state[keyPath: flag] = false
        #expect(!state.isPreviewRunning)
        #expect(probe.stops == 1)
    }
}

@MainActor @Test func suspendedCameraClearsLiveStateAndStopsWhenClosed() {
    let (state, _) = makeState()
    state.setPopoverOpen(true)
    state.hasLiveResult = true
    state.preCallState = "green"
    state.handleCameraSuspensionChanged(true)
    #expect(state.isCameraSuspended)
    #expect(state.preCallState == "unknown")
    #expect(!state.hasLiveResult)
    #expect(state.preCallReason == "iPhone camera paused or disconnected")
    #expect(state.isPreviewRunning)   // still open: Ryan sees the paused state

    let (closed, closedProbe) = makeState()
    closed.setPopoverOpen(true)
    closed.isChecking = true          // keep it running past the close
    closed.setPopoverOpen(false)
    closed.handleCameraSuspensionChanged(true)
    #expect(!closed.isPreviewRunning)
    #expect(closedProbe.stops == 1)
}

@MainActor @Test func infoPlistDeclaresContinuityCameraDeviceType() throws {
    let plist = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Info.plist")
    let data = try Data(contentsOf: plist)
    let dict = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    #expect(dict?["NSCameraUseContinuityCameraDeviceType"] as? Bool == true)
}
