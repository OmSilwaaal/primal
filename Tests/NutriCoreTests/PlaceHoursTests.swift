import XCTest
@testable import NutriCore

final class PlaceHoursTests: XCTestCase {
    private typealias Span = PlaceHours.Span
    private let zone = TimeZone(identifier: "America/New_York")!
    /// 2026-10-<day> in New York; the 5th is a Monday.
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0, month: Int = 10) -> Date {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        return cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }
    private func ld(_ json: String) -> String { "<html><script type=\"application/ld+json\">\(json)</script></html>" }

    func testReadsHoursMadeForSearchEngines() throws {
        let h = try XCTUnwrap(PlaceHours.read(html: ld(#"{"@type":"Store","openingHoursSpecification":[{"dayOfWeek":["Monday","Tuesday","Wednesday"],"opens":"09:00","closes":"18:00"},{"dayOfWeek":"https://schema.org/Saturday","opens":"10:00:00","closes":"16:00:00"}]}"#)))
        XCTAssertEqual(h.days[2], [Span(open: 540, close: 1080)])
        XCTAssertEqual(h.days[7], [Span(open: 600, close: 960)])
        XCTAssertEqual(h.days[1], [], "a day left out is closed")
        let s = try XCTUnwrap(PlaceHours.read(html: ld(#"{"openingHours":["Mo-Fr 08:00-17:00","Sa 09:00-13:00"]}"#)))
        XCTAssertEqual(s.days[6], [Span(open: 480, close: 1020)])
        XCTAssertEqual(s.days[1], [])
    }

    func testReadsHoursWrittenOut() throws {
        let h = try XCTUnwrap(PlaceHours.read(html: "<p>Tues&ndash;Sat: 9am - 6:30 pm</p><p>Sunday 10&#8211;4pm</p><p>Monday: Closed</p>"))
        XCTAssertEqual(h.days[3], [Span(open: 540, close: 1110)])
        XCTAssertEqual(h.days[1], [Span(open: 600, close: 960)])
        XCTAssertEqual(h.days[2], [])
        XCTAssertEqual(PlaceHours.read(html: "Open daily 8am to 8pm")?.days.count, 7)
        XCTAssertEqual(PlaceHours.read(html: "Saturdays 8am-1pm", fewDays: true)?.days, [7: [Span(open: 480, close: 780)]])
    }

    func testStaysSilentWhenUnsure() {
        for page in ["Mon-Fri 9am-5pm ... Mon-Fri 10am-7pm", "Mon-Fri 9-5", "Happy hour Mon-Fri 4pm-6pm", "Saturdays, April 10 through November 13 6am-1pm",
                     "Summer hours: Mon-Sat 8am-8pm", "Dinner Mon-Sun 5pm-10pm", "Saturday tasting 11am-2pm", "Call for an appointment", ""] {
            XCTAssertNil(PlaceHours.read(html: page), page)
        }
        let two = #"[{"address":{"streetAddress":"12 Oak St"},"openingHours":"Mo-Fr 08:00-17:00"},{"address":{"streetAddress":"90 Elm St"},"openingHours":"Mo-Fr 10:00-20:00"}]"#
        XCTAssertNil(PlaceHours.read(html: ld(two)), "which branch?")
        XCTAssertEqual(PlaceHours.read(html: ld(two), street: "90")?.days[2], [Span(open: 600, close: 1200)])
        XCTAssertNil(PlaceHours.read(html: ld(#"{"openingHours":"Mo-Su 00:00-23:59"}"#)), "nobody filled it in")
    }

    func testOpenAndClosed() {
        let shop = PlaceHours(days: [1: [], 2: [Span(open: 540, close: 1080)], 3: [Span(open: 540, close: 1080)], 4: [], 5: [], 6: [], 7: []])
        XCTAssertEqual(shop.status(at: at(5, 10), in: zone), .open(until: at(5, 18)))
        XCTAssertEqual(shop.status(at: at(5, 18), in: zone), .closed(opens: at(6, 9)))
        XCTAssertEqual(shop.status(at: at(7, 12), in: zone), .closed(opens: at(12, 9)))
        let late = PlaceHours(days: [6: [Span(open: 1080, close: 1560)], 7: []])
        XCTAssertEqual(late.status(at: at(10, 1), in: zone), .open(until: at(10, 2)), "still Friday night")
        XCTAssertEqual(late.status(at: at(5, 12), in: zone), .unknown, "Monday wasn't mentioned")
        XCTAssertEqual(PlaceHours(days: Dictionary(uniqueKeysWithValues: (1...7).map { ($0, [Span(open: 540, close: 1080)]) }))
            .status(at: at(25, 12, month: 12), in: zone), .unknown, "Christmas Day")
    }

    func testWhichPagesAreRead() {
        let home = URL(string: "https://shop.example/")!
        XCTAssertEqual(PlaceHoursLoader.hoursPage(in: #"<a href="/contact-us">c</a><a href="/visit/hours">h</a><a href="https://other.example/hours">x</a>"#, of: home)?.path(), "/visit/hours")
        XCTAssertNil(PlaceHoursLoader.hoursPage(in: #"<a href="/hours.pdf">h</a>"#, of: home))
        XCTAssertEqual(PlaceHoursLoader.site(URL(string: "http://shop.example/a")!)?.scheme, "https")
        XCTAssertNil(PlaceHoursLoader.site(URL(string: "https://www.facebook.com/shop")!))
    }
}
