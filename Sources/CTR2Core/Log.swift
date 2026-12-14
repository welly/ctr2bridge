import Foundation

public enum Log {
    public static var verbose = false
    /// Print to stdout (the command line). The app turns this off and uses `sink`.
    public static var printsToStdout = true
    /// Receives every line, with its timestamp. Called under a lock: don't log from inside it.
    public static var sink: ((String) -> Void)?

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
        let line = "\(formatter.string(from: Date()))  \(s)"
        if printsToStdout {
            print(line)
            fflush(stdout)
        }
        sink?(line)
    }
}

extension Array where Element == UInt8 {
    var hex: String { map { String(format: "%02X", $0) }.joined(separator: " ") }
}
