import XCTest
@testable import TransitKit

final class BuiltInKeysTests: XCTestCase {
    func testEmptyValuesAreNoKeys() {
        let keys = BuiltInKeys.decode(Data(#"{"dbClientId":" id \n","dbApiKey":""}"#.utf8))
        XCTAssertEqual(keys.dbClientId, "id")
        XCTAssertNil(keys.dbApiKey)
        XCTAssertNil(keys.cloudToken)
        XCTAssertEqual(BuiltInKeys.decode(Data("nonsense".utf8)), BuiltInKeys())
    }

    func testTheSecretGoesOnlyToItsOwnServer() {
        let keys = BuiltInKeys.decode(Data(#"{"pushServer":"https://push.example.org","pushSecret":"s"}"#.utf8))
        XCTAssertEqual(keys.secret(forServer: "push.example.org/"), "s")
        XCTAssertNil(keys.secret(forServer: "https://other.example.org"))
        XCTAssertNil(keys.secret(forServer: ""))
    }
}
