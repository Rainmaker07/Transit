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

    func testAutomaticKeepsAskingTheKnownServerAndProbesTheUnknownOne() {
        let servers = TimetableServers()
        servers.record(bvg, seconds: 4, at: now)
        // The server not asked yet never holds up a search; it is tried in the background.
        XCTAssertEqual(servers.order(for: .automatic, now: now), [bvg, vbb])
        XCTAssertEqual(servers.serverToProbe(now: now), vbb)
        XCTAssertNil(servers.serverToProbe(now: now.addingTimeInterval(30)))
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
        XCTAssertNil(servers.serverToProbe(now: now.addingTimeInterval(60)))
        // It stays last until it has answered; after a while it is asked in the background, one probe at a time.
        let later = now.addingTimeInterval(400)
        XCTAssertEqual(servers.order(for: .automatic, now: later), [vbb, bvg])
        XCTAssertEqual(servers.serverToProbe(now: later), bvg)
        XCTAssertNil(servers.serverToProbe(now: later))
        // An answer clears the failure.
        servers.record(bvg, seconds: 1, at: later)
        XCTAssertEqual(servers.order(for: .automatic, now: later), [bvg, vbb])
    }

    func testTheSlowerServerIsRecheckedInTheBackgroundAfterAWhile() {
        let servers = TimetableServers()
        servers.record(bvg, seconds: 1, at: now)
        servers.record(vbb, seconds: 3, at: now)
        XCTAssertEqual(servers.order(for: .automatic, now: now.addingTimeInterval(60)), [bvg, vbb])
        XCTAssertNil(servers.serverToProbe(now: now.addingTimeInterval(60)))
        // Later, a search still asks the quicker server first; the slower one is probed on the side.
        XCTAssertEqual(servers.order(for: .automatic, now: now.addingTimeInterval(700)), [bvg, vbb])
        XCTAssertEqual(servers.serverToProbe(now: now.addingTimeInterval(700)), vbb)
    }

    func testFailOverOnlyForServerTroubleOrTokens() {
        XCTAssertTrue(TimetableServers.shouldFailOver(after: URLError(.timedOut), path: "/journeys"))
        XCTAssertTrue(TimetableServers.shouldFailOver(after: BVGError.http(status: 503, message: nil), path: "/locations"))
        XCTAssertFalse(TimetableServers.shouldFailOver(after: BVGError.http(status: 400, message: "H9220"), path: "/journeys"))
        XCTAssertTrue(TimetableServers.shouldFailOver(after: BVGError.http(status: 404, message: nil), path: "/journeys/abc"))
        XCTAssertTrue(TimetableServers.shouldFailOver(after: BVGError.http(status: 400, message: "LOCATION: location/stop not found"), path: "/journeys"))
        XCTAssertFalse(TimetableServers.shouldFailOver(after: URLError(.cancelled), path: "/journeys"))
    }
}
