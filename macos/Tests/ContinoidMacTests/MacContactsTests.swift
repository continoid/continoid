import Foundation
import XCTest
@testable import ContinoidMac

/// Contacts saved on this Mac: the pure search and the rows the Calls window builds from them.
/// Nothing here touches Contacts.app, so no permission prompt is needed.
final class MacContactsTests: XCTestCase {
    private func contact(_ id: String, _ name: String, _ numbers: [String]) -> MacContact {
        MacContact(id: id, name: name, numbers: numbers.map { MacContactNumber(address: $0, label: nil) })
    }

    private func recent(_ id: Int, _ address: String, _ name: String?) -> RecentCall {
        RecentCall(id: id, address: address, name: name, type: .outgoing, date: 1_700_000_000_000, duration: 60, subId: nil)
    }

    func testNameAndNumberMatching() {
        let anna = contact("mac-1", "Anna Kapoor", ["+91 98765 43210"])
        XCTAssertTrue(macContactMatches(anna, query: "ann"))
        XCTAssertTrue(macContactMatches(anna, query: "kap"))
        XCTAssertTrue(macContactMatches(anna, query: "98765"))
        XCTAssertTrue(macContactMatches(anna, query: "+91 98765"))
        XCTAssertFalse(macContactMatches(anna, query: "rohan"))
    }

    func testMatchingWithNoQueryReturnsThePrefix() {
        let anna = contact("mac-1", "Anna Kapoor", ["+91 98765 43210"])
        let rohan = contact("mac-2", "Rohan Mehta", ["+91 7946 0000"])
        XCTAssertEqual(MacContactsStore.matching([anna, rohan], query: "").map(\.id), ["mac-1", "mac-2"])
        XCTAssertEqual(MacContactsStore.matching([anna, rohan], query: "roh").map(\.id), ["mac-2"])
        XCTAssertEqual(MacContactsStore.matching([anna, rohan], query: "ann", limit: 1).count, 1)
    }

    func testHistoryAndMacContactsHaveSeparateTabsAndLimits() {
        let anna = contact("mac-1", "Anna Kapoor", ["+91 98765 43210"])
        let rohan = contact("mac-2", "Rohan", ["+91 7946 0000"])
        let history = [recent(3, "+91 7946 0000", "Rohan"), recent(2, "987654", "Bob")]
        func rows(_ tab: CallsTab, query: String = "") -> [String] {
            callsRows(query: query, contacts: [], localContacts: [anna, rohan],
                      recents: history, limit: 1, tab: tab).map(\.id)
        }
        XCTAssertEqual(rows(.recent), ["r:3"])
        XCTAssertEqual(rows(.contacts), ["l:mac-1", "l:mac-2"])
        XCTAssertEqual(rows(.recent, query: "a"), rows(.contacts, query: "a"))
        XCTAssertTrue(callsRows(query: "", contacts: [], localContacts: [anna],
                                recents: [], limit: 20, tab: .recent).isEmpty)
    }

    func testANumberOnThePhoneIsNotListedTwice() {
        let anna = contact("mac-1", "Anna Kapoor", ["+91 98765 43210"])
        let phone = DialerContact(id: 7, name: "Anna Kapoor",
                                  numbers: [DialerNumber(address: "+91 98765 43210", label: "mobile")])
        let rows = callsRows(query: "ann", contacts: [phone], localContacts: [anna], recents: [], limit: 20)
        XCTAssertEqual(rows.map(\.id), ["c:7"])
    }

    func testATypedNumberComesFirst() {
        let anna = contact("mac-1", "Anna Kapoor", ["+91 98765 43210"])
        let rows = callsRows(query: "98765", contacts: [], localContacts: [anna], recents: [], limit: 20)
        XCTAssertEqual(rows.map(\.id), ["n:98765", "l:mac-1"])
    }

    func testMacContactRowsCarryTheirFirstNumber() {
        let anna = contact("mac-1", "Anna Kapoor", ["+91 98765 43210", "+91 98765 43211"])
        let rows = callsRows(query: "ann", contacts: [], localContacts: [anna], recents: [], limit: 20)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].number, "+91 98765 43210")
    }

    func testEmptyQueryKeepsTheLimit() {
        let anna = contact("mac-1", "Anna Kapoor", ["+91 98765 43210"])
        let rows = callsRows(query: "", contacts: [], localContacts: [anna],
                             recents: [recent(3, "+91 7946 0000", "Rohan")], limit: 1)
        XCTAssertEqual(rows.map(\.id), ["r:3"])
    }

    func testARecentNumberIsNotListedAgainAsAMacContact() {
        let anna = contact("mac-1", "Anna Kapoor", ["+91 98765 43210"])
        let rows = callsRows(query: "", contacts: [], localContacts: [anna],
                             recents: [recent(3, "+91 98765 43210", "Anna")], limit: 20)
        XCTAssertEqual(rows.map(\.id), ["r:3"])
    }

    func testRecipientsListEveryNumberOnce() {
        let anna = MacContact(id: "mac-1", name: "Anna Kapoor", numbers: [
            MacContactNumber(address: "+91 98765 43210", label: "mobile"),
            MacContactNumber(address: "+91 98765 43211", label: "work"),
        ])
        let sameNumber = MacContact(id: "mac-2", name: "Anna Kapoor", numbers: [
            MacContactNumber(address: "+91 98765 43210", label: nil),
        ])
        let found = MacContactsStore.recipients([anna, sameNumber], query: "ann")
        XCTAssertEqual(found.map(\.number), ["+91 98765 43210", "+91 98765 43211"])
        XCTAssertEqual(found.map(\.name), ["Anna Kapoor", "Anna Kapoor"])
    }

    func testRecipientsWithNoQueryKeepTheContactLimit() {
        let anna = contact("mac-1", "Anna Kapoor", ["+91 98765 43210"])
        let rohan = contact("mac-2", "Rohan Mehta", ["+91 7946 0000"])
        let found = MacContactsStore.recipients([anna, rohan], query: "", limit: 1)
        XCTAssertEqual(found.map(\.number), ["+91 98765 43210"])
    }
}
