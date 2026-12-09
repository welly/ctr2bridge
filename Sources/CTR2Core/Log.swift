import Foundation

public enum Log {
    public static var verbose = false

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()
    private static let lock = NSLock()

    public static func info(_ message: @autoclosure () -> String) {
        write(message())
    }

    public static func debug(_ message: @autoclosure () -> String) {
        guard verbose else { return }
        write(message())
    }

    public static func error(_ message: @autoclosure () -> String) {
        write("ERROR: " + message())
    }

    private static func write(_ s: String) {
        lock.lock(); defer { lock.unlock() }
        print("\(formatter.string(from: Date()))  \(s)")
        fflush(stdout)
    }
}

extension Array where Element == UInt8 {
    var hex: String { map { String(format: "%02X", $0) }.joined(separator: " ") }
}
