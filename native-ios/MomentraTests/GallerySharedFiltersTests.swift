import Foundation
import XCTest
@testable import Momentra

final class GallerySharedFiltersTests: XCTestCase {
    func testUnavailableProfileAndAccountAreReportedWithoutChangingSelection() throws {
        let selected = UUID()
        XCTAssertTrue(GalleryFilterAvailability.profile(selected: selected, scope: "local", historicalScope: nil,
            local: [selected], organizations: [], historical: []))
        XCTAssertFalse(GalleryFilterAvailability.profile(selected: selected, scope: "organization", historicalScope: nil,
            local: [selected], organizations: [], historical: []))
        let account = try XCTUnwrap(CloudDeliveryPlan.Destination(provider: .googleDrive, accountHash: String(repeating: "a", count: 64)))
        XCTAssertFalse(GalleryFilterAvailability.destination(account, connected: []))
        XCTAssertTrue(GalleryFilterAvailability.destination(account, connected: [account]))
    }

    func testCompactDateRangeUsesLocalDaysAndKeepsTodayLabel() throws {
        let calendar = try calendar()
        let first = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 27)))
        let last = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 28)))
        XCTAssertEqual(GalleryFilterAvailability.dateLabel(.init(start: first, end: last), now: last, calendar: calendar),
                       "27/12/26 – 28/12/26")
        XCTAssertEqual(GalleryFilterAvailability.dateLabel(.today(now: last, calendar: calendar), now: last, calendar: calendar), "Hoje")
        XCTAssertEqual(GalleryFilterAvailability.dateLabel(nil, now: last, calendar: calendar), "Data")
    }

    private func calendar() throws -> Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Sao_Paulo"))
        return result
    }

    func testSavedSelectionRoundTripsWithProfileAndAccount() throws {
        let calendar = try calendar()
        let first = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 24)))
        let last = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 27)))
        let destination = try XCTUnwrap(CloudDeliveryPlan.Destination(provider: .googleDrive, accountHash: String(repeating: "a", count: 64)))
        let original = GallerySharedFilters(date: .init(start: first, end: last), followsToday: false,
            origin: "google", destination: destination, upload: "Disponível na nuvem",
            profile: UUID(), profileScope: "organization", historicalScope: nil)
        let data = try XCTUnwrap(original.encoded())
        let restored = try XCTUnwrap(GallerySharedFilters.decode(data))
        XCTAssertEqual(restored, original)
        XCTAssertEqual(restored.resolvedDate(now: last.addingTimeInterval(86400), calendar: calendar), original.date)
        XCTAssertTrue(restored.resolvedDate(calendar: calendar)?.includes(last, calendar: calendar) == true)
    }

    func testClearedSelectionRemainsClearedAfterReopening() throws {
        let cleared = GallerySharedFilters(date: nil, followsToday: false, origin: nil, destination: nil,
            upload: "Todos os envios", profile: nil, profileScope: nil, historicalScope: nil)
        let data = try XCTUnwrap(cleared.encoded())
        let reopened = try XCTUnwrap(GallerySharedFilters.decode(data))
        XCTAssertNil(reopened.resolvedDate())
        XCTAssertNil(reopened.profile)
        XCTAssertNil(reopened.origin)
        XCTAssertEqual(reopened.upload, "Todos os envios")
    }

    func testTodayRemainsRelativeWhileAChosenDayStaysFixed() throws {
        let calendar = try calendar()
        let late = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-28T02:59:00Z"))
        let nextDay = late.addingTimeInterval(120)
        let day = GalleryDateFilter.today(now: late, calendar: calendar)
        let today = GallerySharedFilters(date: day, followsToday: true, origin: nil, destination: nil,
            upload: "Todos os envios", profile: nil, profileScope: nil, historicalScope: nil)
        let fixed = GallerySharedFilters(date: day, followsToday: false, origin: nil, destination: nil,
            upload: "Todos os envios", profile: nil, profileScope: nil, historicalScope: nil)
        XCTAssertTrue(try XCTUnwrap(GallerySharedFilters.decode(XCTUnwrap(today.encoded())))
            .resolvedDate(now: nextDay, calendar: calendar)!.includes(nextDay, calendar: calendar))
        XCTAssertTrue(try XCTUnwrap(GallerySharedFilters.decode(XCTUnwrap(fixed.encoded())))
            .resolvedDate(now: nextDay, calendar: calendar)!.includes(late, calendar: calendar))
        XCTAssertFalse(try XCTUnwrap(GallerySharedFilters.decode(XCTUnwrap(fixed.encoded())))
            .resolvedDate(now: nextDay, calendar: calendar)!.includes(nextDay, calendar: calendar))
    }

    func testAccountAndProfileScopeCannotBeReinterpretedOnRestore() throws {
        let id = UUID()
        let personal = GallerySharedFilters(date: nil, followsToday: false, origin: nil, destination: nil,
            upload: "Todos os envios", profile: id, profileScope: "local", historicalScope: nil)
        let company = GallerySharedFilters(date: nil, followsToday: false, origin: nil, destination: nil,
            upload: "Todos os envios", profile: id, profileScope: "organization", historicalScope: nil)
        XCTAssertNotEqual(try XCTUnwrap(personal.encoded()), try XCTUnwrap(company.encoded()))
        XCTAssertEqual(GallerySharedFilters.decode(try XCTUnwrap(company.encoded()))?.profileScope, "organization")
        let destination = try XCTUnwrap(CloudDeliveryPlan.Destination(provider: .oneDrive, accountHash: String(repeating: "b", count: 64)))
        var invalid = company
        invalid.origin = "google"
        invalid.destination = destination
        XCTAssertNil(invalid.encoded())
        invalid = company
        invalid.profileScope = "local"
        invalid.historicalScope = "local"
        XCTAssertNil(invalid.encoded())
        invalid = company
        invalid.profileScope = nil
        XCTAssertNil(invalid.encoded())
        XCTAssertNil(GallerySharedFilters.decode(Data("broken".utf8)))
    }
}
