import Foundation

/// The Quad's own USB serial port (its settings terminal and XModem import/export), e.g. /dev/cu.usbmodem14301.
/// Not the radio's ports. Raw 8N1, no flow control, DTR on (the Quad only talks once DTR is set).
public final class QuadSerialPort: XModemPort {
    public let path: String
    private var fd: Int32 = -1
    private let lock = NSLock()
    private var _cancelled = false

    /// Makes the next read or write throw `QuadPortError.cancelled`, ending a transfer that's waiting
    /// for the Quad (from another thread; reads wait at most 0.2 s at a time).
    public func cancel() {
        lock.lock(); _cancelled = true; lock.unlock()
    }

    private var cancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return _cancelled
    }

    public init(path: String) throws {
        self.path = path
        fd = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else {
            let why = errno == EBUSY ? "it's in use by another program (minicom, screen, a running export?)"
                                     : String(cString: strerror(errno))
            throw QuadPortError.open(path, why)
        }
        var t = termios()
        tcgetattr(fd, &t)
        cfmakeraw(&t)
        t.c_cflag |= tcflag_t(CLOCAL | CREAD)
        t.c_cflag &= ~tcflag_t(CRTSCTS | HUPCL)
        t.c_iflag &= ~tcflag_t(IXON | IXOFF | IXANY)
        cfsetspeed(&t, speed_t(B115200))
        tcsetattr(fd, TCSANOW, &t)
        var dtr: Int32 = TIOCM_DTR
        _ = ioctl(fd, TIOCMBIS, &dtr)
    }

    deinit { if fd >= 0 { close(fd) } }

    public func read(max: Int, timeout: TimeInterval) throws -> [UInt8] {
        if cancelled { throw QuadPortError.cancelled }
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let ready = poll(&p, 1, Int32(timeout * 1000))
        guard ready > 0 else { return [] }
        var buf = [UInt8](repeating: 0, count: max)
        let n = Darwin.read(fd, &buf, max)
        if n < 0 {
            if errno == EAGAIN { return [] }
            throw QuadPortError.io(String(cString: strerror(errno)))
        }
        if n == 0 { throw QuadPortError.io("the Quad disconnected") }
        return Array(buf[0..<n])
    }

    public func write(_ bytes: [UInt8]) throws {
        if cancelled { throw QuadPortError.cancelled }
        var sent = 0
        while sent < bytes.count {
            let n = bytes[sent...].withUnsafeBufferPointer { Darwin.write(fd, $0.baseAddress, $0.count) }
            if n < 0 {
                if errno == EAGAIN { usleep(1000); continue }
                throw QuadPortError.io(String(cString: strerror(errno)))
            }
            sent += n
        }
    }
}

public enum QuadPortError: Error, LocalizedError {
    case open(String, String)
    case io(String)
    case cancelled
    public var errorDescription: String? {
        switch self {
        case .cancelled: return "Cancelled"
        case .open(let p, let why): return "Could not open \(p): \(why)"
        case .io(let why): return "Serial error: \(why)"
        }
    }
}
