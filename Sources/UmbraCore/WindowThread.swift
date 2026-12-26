import Foundation

/// Getting onto the window's thread. GTK runs its own loop, so each app says how.
public enum Main {
    nonisolated(unsafe) public static var post: @Sendable (@escaping @Sendable () -> Void) -> Void = { work in DispatchQueue.main.async(execute: work) }

    public static func run(_ work: @escaping @MainActor @Sendable () -> Void) {
        post { MainActor.assumeIsolated(work) }
    }

    /// From a background thread only: waits for the answer.
    public static func wait<T: Sendable>(_ work: @escaping @MainActor @Sendable () -> T) -> T {
        let box = Box<T>()
        let done = DispatchSemaphore(value: 0)
        run { box.value = work(); done.signal() }
        done.wait()
        return box.value!
    }

    private final class Box<T>: @unchecked Sendable { var value: T? }

    public static func after(_ seconds: Double, _ work: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { run(work) }
    }

    /// Slow work off the window's thread, then its result on it.
    public static func background<T: Sendable>(_ work: @escaping @Sendable () throws -> T, then: @escaping @MainActor @Sendable (Result<T, Error>) -> Void) {
        Thread.detachNewThread {
            let result = Result { try work() }
            run { then(result) }
        }
    }
}

public struct Problem: LocalizedError, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}
