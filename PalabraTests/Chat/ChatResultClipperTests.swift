import XCTest
@testable import Palabra

final class ChatResultClipperTests: XCTestCase {
    private func items(_ count: Int) -> JSONValue {
        .array((0..<count).map { .object(["id": .string("id-\($0)"), "spanish": .string("palabra \($0)")]) })
    }

    func testAResultThatFitsIsUntouched() {
        let value = items(3)
        XCTAssertEqual(ChatResultClipper.clip(value, limit: 10_000), value.jsonString)
    }

    func testAListIsCutAtAnItemAndSaysHowMuchWasLeftOut() throws {
        let value = items(200)
        let text = ChatResultClipper.clip(value, limit: 2_000)
        XCTAssertLessThanOrEqual(text.count, 2_000)
        let wrapper = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        let shown = try XCTUnwrap(wrapper["shown"]?.intValue)
        XCTAssertGreaterThan(shown, 10)
        XCTAssertLessThan(shown, 200)
        XCTAssertEqual(wrapper["total"]?.intValue, 200)
        XCTAssertEqual(wrapper["items"]?.arrayValue?.count, shown)
        XCTAssertNotNil(wrapper["note"]?.stringValue)
    }

    func testAnObjectTooLongIsCutAndMarked() {
        let value = JSONValue.object(["text": .string(String(repeating: "x", count: 5_000))])
        let text = ChatResultClipper.clip(value, limit: 1_000)
        XCTAssertLessThanOrEqual(text.count, 1_100)
        XCTAssertTrue(text.hasSuffix("too long]"))
    }

    func testTheDefaultRoomHoldsAFullPageOfCompactWords() {
        let value = items(100)
        XCTAssertEqual(ChatResultClipper.clip(value), value.jsonString)
    }
}
