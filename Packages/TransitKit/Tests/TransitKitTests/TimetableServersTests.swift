import XCTest
@testable import TransitKit

final class TimetableServersTests: XCTestCase {
    private let bvg = TimetableServers.bvg
    private let vbb = TimetableServers.vbb
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testChosenServerIsAskedAlone() {
        let servers = TimetableServers()
        XCTAssertEqual(servers.order(for: .vbb), [vbb])
        XCTAssertEqual(servers.order(for: .bvg), [bvg])
    }

    func testAutomaticTriesTheUnknownServerFirst() {
        let servers = TimetableServers()
        servers.record(bvg, seconds: 4, at: now)
        XCTAssertEqual(servers.order(for: .automatic, now: now), [vbb, bvg])
    }

    func testAutomaticPrefersTheQuickerServer() {
        let servers = TimetableServers()
        servers.record(bvg, seconds: 4, at: now)
        servers.record(vbb, seconds: 1, at: now)
        XCTAssertEqual(servers.order(for: .automatic, now: now), [vbb, bvg])
        for _ in 0..<12 { servers.record(vbb, seconds: 6, at: now) }
        XCTAssertEqual(servers.order(for: .automatic, now: now), [bvg, vbb])
    }

    func testAFailedServerGoesLastForAWhile() {
        let servers = TimetableServers()
        servers.record(bvg, seconds: 1, at: now)
        servers.record(vbb, seconds: 3, at: now)
        servers.recordFailure(bvg, at: now)
        XCTAssertEqual(servers.order(for: .automatic, now: now.addingTimeInterval(60)), [vbb, bvg])
        // Later it is tried first again, and a success clears the failure.
        XCTAssertEqual(servers.order(for: .automatic, now: now.addingTimeInterval(400)), [bvg, vbb])
    }

    func testTheSlowerServerIsRecheckedAfterAWhile() {
        let servers = TimetableServers()
        servers.record(bvg, seconds: 1, at: now)
        servers.record(vbb, seconds: 3, at: now)
        XCTAssertEqual(servers.order(for: .automatic, now: now.addingTimeInterval(60)), [bvg, vbb])
        XCTAssertEqual(servers.order(for: .automatic, now: now.addingTimeInterval(700)), [vbb, bvg])
    }

    func testFailOverOnlyForServerTroubleOrTokens() {
        XCTAssertTrue(TimetableServers.shouldFailOver(after: URLError(.timedOut), path: "/journeys"))
        XCTAssertTrue(TimetableServers.shouldFailOver(after: BVGError.http(status: 503, message: nil), path: "/locations"))
        XCTAssertFalse(TimetableServers.shouldFailOver(after: BVGError.http(status: 400, message: "H9220"), path: "/journeys"))
        XCTAssertTrue(TimetableServers.shouldFailOver(after: BVGError.http(status: 404, message: nil), path: "/journeys/abc"))
        XCTAssertFalse(TimetableServers.shouldFailOver(after: URLError(.cancelled), path: "/journeys"))
    }
}
