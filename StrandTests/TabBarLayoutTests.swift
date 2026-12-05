import XCTest
@testable import Strand

/// Pins the customisable iPhone tab bar: the update keeps the old bar, the stored order is honoured, Coach
/// leaves with the AI switch, and the bar never grows past what fits between Today and More.
final class TabBarLayoutTests: XCTestCase {

    func testNeverCustomisedKeepsTheOldBar() {
        XCTAssertEqual(TabBarLayout.resolve(csv: nil, coachEnabled: true, liftTab: true), [.trends, .sleep, .training])
        XCTAssertEqual(TabBarLayout.resolve(csv: nil, coachEnabled: true, liftTab: false), [.trends, .sleep, .coach])
        XCTAssertEqual(TabBarLayout.resolve(csv: nil, coachEnabled: false, liftTab: false), [.trends, .sleep, .drinks])
    }

    func testStoredOrderIsKeptAndJunkSkipped() {
        let items = TabBarLayout.resolve(csv: "training,bogus,drinks,training,sleep",
                                         coachEnabled: true, liftTab: true)
        XCTAssertEqual(items, [.training, .drinks, .sleep])
        XCTAssertEqual(TabBarLayout.decode(TabBarLayout.encode(items)), items)
    }

    func testCoachLeavesWithTheAISwitchAndTheBarCapsAtThree() {
        XCTAssertEqual(TabBarLayout.resolve(csv: "coach,drinks", coachEnabled: false, liftTab: true), [.drinks])
        XCTAssertEqual(TabBarLayout.resolve(csv: "trends,sleep,training,drinks", coachEnabled: true, liftTab: true),
                       [.trends, .sleep, .training])
    }

    func testAnEmptyBarIsAChoiceNotAReset() {
        XCTAssertEqual(TabBarLayout.resolve(csv: "", coachEnabled: true, liftTab: true), [])
    }

    func testTogglingAddsAtTheEndRemovesAndRefusesWhenFull() {
        XCTAssertEqual(TabBarLayout.toggling(.drinks, in: [.training]), [.training, .drinks])
        XCTAssertEqual(TabBarLayout.toggling(.training, in: [.training, .drinks]), [.drinks])
        XCTAssertNil(TabBarLayout.toggling(.coach, in: [.trends, .sleep, .training]))
    }

    func testTagsMatchTheTabViewTags() {
        XCTAssertEqual(TabBarItem.allCases.map(\.tag), [1, 2, 6, 5, 3, 7, 8])
    }
}
