import XCTest
@testable import NordRemoteKit

final class MessageFramingTests: XCTestCase {
    func testRoundTrip() throws {
        let message = RemoteMessage.activeScene(id: UUID(), loading: true)
        var parser = FrameParser()
        let messages = try parser.append(MessageFraming.frame(message))
        XCTAssertEqual(messages.count, 1)
        guard case .activeScene(let id, let loading) = messages[0] else {
            return XCTFail("wrong case: \(messages[0])")
        }
        XCTAssertEqual(id, { if case .activeScene(let i, _) = message { return i } ; return nil }())
        XCTAssertTrue(loading)
        XCTAssertEqual(parser.bufferedByteCount, 0)
    }

    func testTwoMessagesInOneRead() throws {
        var parser = FrameParser()
        var data = try MessageFraming.frame(.ping(id: 1))
        data.append(try MessageFraming.frame(.pong(id: 2)))
        let messages = try parser.append(data)
        XCTAssertEqual(messages.count, 2)
        guard case .ping(let a) = messages[0], case .pong(let b) = messages[1] else {
            return XCTFail("wrong cases: \(messages)")
        }
        XCTAssertEqual(a, 1)
        XCTAssertEqual(b, 2)
    }

    func testByteByByteDelivery() throws {
        let framed = try MessageFraming.frame(.stepScene(delta: -1))
        var parser = FrameParser()
        var messages: [RemoteMessage] = []
        for i in 0 ..< framed.count {
            messages.append(contentsOf: try parser.append(framed.subdata(in: i ..< i + 1)))
        }
        XCTAssertEqual(messages.count, 1)
        guard case .stepScene(let delta) = messages[0] else {
            return XCTFail("wrong case: \(messages[0])")
        }
        XCTAssertEqual(delta, -1)
    }

    func testOversizedLengthPrefixThrows() throws {
        var parser = FrameParser()
        // Length prefix claiming more than maxFrameSize, no payload needed.
        XCTAssertThrowsError(try parser.append(Data([0xff, 0xff, 0xff, 0xff]))) { error in
            guard case FrameParser.FramingError.frameTooLarge = error else {
                return XCTFail("wrong error: \(error)")
            }
        }
    }
}
