import Foundation

/// Length-prefixed framing for the TCP transport: 4-byte big-endian payload
/// length + the message's JSON encoding. MC delivers whole datagrams so it
/// doesn't need this; TCP is a byte stream, so reads can split or coalesce
/// messages arbitrarily.
public enum MessageFraming {
    /// Sanity cap so a desynced stream fails fast instead of buffering forever.
    public static let maxFrameSize = 4 * 1024 * 1024

    public static func frame(_ message: RemoteMessage) throws -> Data {
        let payload = try message.encoded()
        var data = Data(capacity: 4 + payload.count)
        let length = UInt32(payload.count)
        data.append(UInt8((length >> 24) & 0xff))
        data.append(UInt8((length >> 16) & 0xff))
        data.append(UInt8((length >> 8) & 0xff))
        data.append(UInt8(length & 0xff))
        data.append(payload)
        return data
    }
}

/// Incremental decode side of the framing: feed bytes as they arrive, get
/// back every message that completed. Throws on a corrupt length prefix —
/// the stream can't recover from that, so the caller drops the connection.
public struct FrameParser {
    public enum FramingError: Error {
        case frameTooLarge(Int)
    }

    private var buffer = Data()

    public init() {}

    public var bufferedByteCount: Int { buffer.count }

    public mutating func append(_ data: Data) throws -> [RemoteMessage] {
        buffer.append(data)
        var messages: [RemoteMessage] = []
        while buffer.count >= 4 {
            let length = Int(buffer[buffer.startIndex]) << 24
                | Int(buffer[buffer.startIndex + 1]) << 16
                | Int(buffer[buffer.startIndex + 2]) << 8
                | Int(buffer[buffer.startIndex + 3])
            guard length <= MessageFraming.maxFrameSize else {
                throw FramingError.frameTooLarge(length)
            }
            guard buffer.count >= 4 + length else { break }
            messages.append(try RemoteMessage.decoded(from: buffer.subdata(in: buffer.startIndex + 4 ..< buffer.startIndex + 4 + length)))
            buffer.removeFirst(4 + length)
        }
        return messages
    }
}
