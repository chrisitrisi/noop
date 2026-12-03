import XCTest
@testable import Strand

/// Pins the configurable iPhone tab bar's stored layout: the default reproduces the bar as it shipped,
/// a screen can never occupy two slots, and the Coach slot still follows the AI master switch.
final class TabBarSlotsTests: XCTestCase {

    func testDefaultIsTheShippedBar() {
        XCTAssertEqual(TabBarSlots.decode(TabBarSlots.defaultCSV), [.trends, .sleep, .coach])
    }

    func testUnreadableEntriesFallBackPerSlot() {
        XCTAssertEqual(TabBarSlots.decode(""), [.trends, .sleep, .coach])
        XCTAssertEqual(TabBarSlots.decode("analysis,bogus"), [.analysis, .sleep, .coach])
    }

    func testDuplicateKeepsFirstSlot() {
        XCTAssertEqual(TabBarSlots.decode("sleep,sleep,hydration"), [.sleep, .none, .hydration])
    }

    func testNoneMayRepeat() {
        XCTAssertEqual(TabBarSlots.decode("none,none,workouts"), [.none, .none, .workouts])
    }

    func testAssigningAPlacedScreenSwapsSlots() {
        let csv = TabBarSlots.assign(.coach, toSlot: 0, in: TabBarSlots.defaultCSV)
        XCTAssertEqual(TabBarSlots.decode(csv), [.coach, .sleep, .trends])
    }

    func testAssigningANewScreenReplacesTheSlot() {
        let csv = TabBarSlots.assign(.hydration, toSlot: 1, in: TabBarSlots.defaultCSV)
        XCTAssertEqual(TabBarSlots.decode(csv), [.trends, .hydration, .coach])
    }

    func testCoachHiddenWhileTheAIIsOff() {
        let slots: [TabBarChoice] = [.coach, .none, .analysis]
        XCTAssertEqual(TabBarSlots.visible(slots, coachEnabled: false), [nil, nil, .analysis])
        XCTAssertEqual(TabBarSlots.visible(slots, coachEnabled: true), [.coach, nil, .analysis])
    }
}
