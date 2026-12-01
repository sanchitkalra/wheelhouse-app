import Foundation
import Darwin

public struct IPCError: Error, CustomStringConvertible {
    public let description: String
    init(_ d: String) { description = d }
}

func makeAddr(_ path: String) throws -> sockaddr_un {
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(path.utf8CString)
    guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else { throw IPCError("socket path too long: \(path)") }
    withUnsafeMutableBytes(of: &addr.sun_path) { buf in
        bytes.withUnsafeBytes { buf.copyMemory(from: $0) }
    }
    return addr
}

func newSocket() throws -> Int32 {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { throw IPCError("socket: \(String(cString: strerror(errno)))") }
    var one: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    return fd
}

/// Newline-delimited JSON over a connected socket. One reader thread at a time; send is thread-safe.
public final class Connection: @unchecked Sendable {
    let fd: Int32
    private let writeLock = NSLock()
    private var buffer = [UInt8]()
    private let closeLock = NSLock()
    private var closed = false
    public let id = UUID().uuidString
    static let maxLine = 1 << 20

    init(fd: Int32) { self.fd = fd }
    deinit { close() }

    @discardableResult
    public func send(_ m: Message) -> Bool {
        guard var data = try? JSONEncoder().encode(m) else { return false }
        data.append(10)
        writeLock.lock(); defer { writeLock.unlock() }
        return data.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = write(fd, raw.baseAddress! + off, raw.count - off)
                if n < 0 { if errno == EINTR { continue }; return false }
                off += n
            }
            return true
        }
    }

    /// Next message, or nil on EOF / error / timeout. Malformed lines are skipped.
    public func receive(timeout: TimeInterval? = nil) -> Message? {
        let deadline = timeout.map { Date().addingTimeInterval($0) }
        while true {
            if let nl = buffer.firstIndex(of: 10) {
                let line = Data(buffer[..<nl]); buffer.removeSubrange(...nl)
                if let m = try? JSONDecoder().decode(Message.self, from: line) { return m }
                // N10: an approvalRequest we cannot decode: answer now instead of leaving the hook to wait out its deadline.
                if (try? JSONSerialization.jsonObject(with: line) as? [String: Any])?["type"] as? String == "approvalRequest" {
                    send(Message(type: .approvalDecision, decision: .fallThrough))
                }
                continue
            }
            var wait: Int32 = -1
            if let d = deadline {
                wait = Int32(max(0, min(d.timeIntervalSinceNow * 1000, Double(Int32.max))))
                if wait == 0 && d.timeIntervalSinceNow <= 0 { return nil }
            }
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let r = poll(&p, 1, wait)
            if r < 0 { if errno == EINTR { continue }; return nil }
            if r == 0 { return nil }
            var chunk = [UInt8](repeating: 0, count: 65536)
            let n = read(fd, &chunk, chunk.count)
            if n < 0 { if errno == EINTR { continue }; return nil }
            if n == 0 { return nil }
            buffer.append(contentsOf: chunk[..<n])
            if buffer.count > Self.maxLine, !buffer.contains(10) { close(); return nil }   // unterminated flood: drop the peer
        }
    }

    public func close() {
        closeLock.lock(); defer { closeLock.unlock() }
        guard !closed else { return }
        closed = true
        shutdown(fd, SHUT_RDWR)
        Darwin.close(fd)
    }
}

public enum Client {
    public static func connect(path: String = IPC.socketPath()) throws -> Connection {
        let fd = try newSocket()
        var addr = try makeAddr(path)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard rc == 0 else { let e = String(cString: strerror(errno)); Darwin.close(fd); throw IPCError("connect \(path): \(e)") }
        return Connection(fd: fd)
    }
}
