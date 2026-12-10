import XCTest
@testable import Strand

/// Manual sync mode (fork): NOOP connects only when the user asks, drains the strap's banked history, and
/// lets go again. These pin the two pure gates the CoreBluetooth paths consult. No CoreBluetooth seam.
final class ManualSyncModeTests: XCTestCase {
    // MARK: System-initiated connects

    func testDefaultModeAlwaysAllowsSystemConnect() {
        XCTAssertTrue(BLEManager.manualSyncAllowsSystemConnect(manualSyncMode: false, sessionActive: false))
        XCTAssertTrue(BLEManager.manualSyncAllowsSystemConnect(manualSyncMode: false, sessionActive: true))
    }

    func testManualModeHoldsSystemConnectOffWithoutASession() {
        XCTAssertFalse(BLEManager.manualSyncAllowsSystemConnect(manualSyncMode: true, sessionActive: false))
    }

    func testManualModeLetsADroppedSessionReconnect() {
        XCTAssertTrue(BLEManager.manualSyncAllowsSystemConnect(manualSyncMode: true, sessionActive: true))
    }

    // MARK: Letting go of the link

    private func mayRelease(manualSyncMode: Bool = true, connected: Bool = true, handshakeDone: Bool = true,
                            backfilling: Bool = false, liveScreenOpen: Bool = false,
                            syncRequestPending: Bool = false, captureInFlight: Bool = false) -> Bool {
        BLEManager.manualSyncMayRelease(manualSyncMode: manualSyncMode, connected: connected,
                                        handshakeDone: handshakeDone, backfilling: backfilling,
                                        liveScreenOpen: liveScreenOpen, syncRequestPending: syncRequestPending,
                                        captureInFlight: captureInFlight)
    }

    func testIdleLinkIsReleasedInManualMode() {
        XCTAssertTrue(mayRelease())
    }

    func testDefaultModeNeverReleases() {
        XCTAssertFalse(mayRelease(manualSyncMode: false))
    }

    func testNothingToReleaseWhenDisconnected() {
        XCTAssertFalse(mayRelease(connected: false))
    }

    func testNeverReleasesMidOffload() {
        XCTAssertFalse(mayRelease(backfilling: true))
    }

    func testNeverReleasesBeforeTheHandshake() {
        XCTAssertFalse(mayRelease(handshakeDone: false))
    }

    func testLiveScreenHoldsTheLink() {
        XCTAssertFalse(mayRelease(liveScreenOpen: true))
    }

    func testUnconsumedSyncRequestHoldsTheLink() {
        XCTAssertFalse(mayRelease(syncRequestPending: true))
    }

    func testCaptureHoldsTheLink() {
        XCTAssertFalse(mayRelease(captureInFlight: true))
    }
}
