import Foundation

public enum JSON: Codable, Equatable, Sendable, ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    case null, bool(Bool), number(Double), string(String), array([JSON]), object([String: JSON])

    public init(stringLiteral value: String) { self = .string(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(arrayLiteral elements: JSON...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSON)...) { self = .object(Dictionary(elements) { $1 }) }

    public init(from decoder: Decoder) throws {
        let box = try decoder.singleValueContainer()
        if box.decodeNil() { self = .null }
        else if let value = try? box.decode(Bool.self) { self = .bool(value) }
        else if let value = try? box.decode(Double.self) { self = .number(value) }
        else if let value = try? box.decode(String.self) { self = .string(value) }
        else if let value = try? box.decode([JSON].self) { self = .array(value) }
        else { self = .object(try box.decode([String: JSON].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        switch self {
        case .null: try box.encodeNil()
        case .bool(let value): try box.encode(value)
        case .number(let value): if let whole = Int(exactly: value) { try box.encode(whole) } else { try box.encode(value) }
        case .string(let value): try box.encode(value)
        case .array(let value): try box.encode(value)
        case .object(let value): try box.encode(value)
        }
    }

    public init?(_ data: Data) { guard let value = try? JSONDecoder().decode(JSON.self, from: data) else { return nil }; self = value }
    /// On one line.
    public var line: Data { let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]; return (try! encoder.encode(self)) + Data([10]) }

    public subscript(_ key: String) -> JSON { if case .object(let all) = self { all[key] ?? .null } else { .null } }
    public var string: String? { if case .string(let value) = self { value } else { nil } }
    public var int: Int? { if case .number(let value) = self { Int(exactly: value.rounded()) } else { nil } }
    public var bool: Bool? { if case .bool(let value) = self { value } else { nil } }
    public var array: [JSON]? { if case .array(let value) = self { value } else { nil } }
}

/// Reads whole lines from a socket or pipe.
public final class Lines {
    private let fd: Int32
    private var rest = Data()
    public init(_ fd: Int32) { self.fd = fd }

    public func next() -> Data? {
        while true {
            if let end = rest.firstIndex(of: 10) {
                let line = Data(rest[rest.startIndex..<end])
                rest = Data(rest[(end + 1)...])
                return line
            }
            guard rest.count < 4 << 20 else { return nil }
            var buffer = [UInt8](repeating: 0, count: 65536)
            let count = read(fd, &buffer, buffer.count)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return nil }
            rest.append(contentsOf: buffer[0..<count])
        }
    }
}

/// Writes whole lines, from any thread.
public final class LineWriter: @unchecked Sendable {
    private let fd: Int32
    private let lock = NSLock()
    private var isOver = false
    public init(_ fd: Int32) { self.fd = fd; Launch.letPipesBreak() }

    /// Before its connection is closed, as that number may go to another one.
    func stop() { lock.withLock { isOver = true } }

    /// Ends the connection. Whoever reads from it then closes it.
    func hangUp() { lock.withLock { if !isOver { shutdown(fd, Int32(SHUT_RDWR)) } } }

    @discardableResult public func write(_ line: Data) -> Bool {
        lock.withLock {
            if isOver { return false }
            return line.withUnsafeBytes { bytes in
                var sent = 0
                while sent < bytes.count {
                    let count = Foundation.write(fd, bytes.baseAddress! + sent, bytes.count - sent)
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { return false }
                    sent += count
                }
                return true
            }
        }
    }
}
