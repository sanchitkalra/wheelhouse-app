import Foundation
import Darwin

/// Unix-socket server (0600). One thread per connection; fine for the spike's handful of clients.
public final class Server: @unchecked Sendable {
    public typealias Handler = @Sendable (Message, Connection) -> Void
    private let path: String
    private let handler: Handler
    private let onClose: @Sendable (Connection) -> Void
    private var listenFD: Int32 = -1
    private let lock = NSLock()
    private var stopped = false
    private var conns = [String: Connection]()

    public init(path: String, handler: @escaping Handler, onClose: @escaping @Sendable (Connection) -> Void = { _ in }) {
        self.path = path; self.handler = handler; self.onClose = onClose
    }

    public func start() throws {
        let fm = FileManager.default
        try fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                               withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let probe = try? Client.connect(path: path) { probe.close(); throw IPCError("another wheelhoused is listening on \(path)") }
        unlink(path) // stale socket
        let fd = try newSocket()
        var addr = try makeAddr(path)
        let oldMask = umask(0o177)   // never group/world-accessible, not even briefly
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(oldMask)
        guard rc == 0 else { let e = String(cString: strerror(errno)); Darwin.close(fd); throw IPCError("bind \(path): \(e)") }
        chmod(path, 0o600)
        guard listen(fd, 128) == 0 else { Darwin.close(fd); throw IPCError("listen failed") }
        listenFD = fd
        Thread.detachNewThread { [self] in acceptLoop(fd) }
    }

    public func stop() {
        lock.lock(); stopped = true; let all = Array(conns.values); lock.unlock()
        all.forEach { $0.close() }
        unlink(path)
    }

    private var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }

    private func acceptLoop(_ fd: Int32) {
        while !isStopped {
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&p, 1, 100) > 0 else { continue }
            let cfd = accept(fd, nil, nil)
            guard cfd >= 0 else { continue }
            var one: Int32 = 1
            setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            let conn = Connection(fd: cfd)
            lock.lock(); conns[conn.id] = conn; lock.unlock()
            Thread.detachNewThread { [self] in
                while let m = conn.receive() { handler(m, conn) }
                lock.lock(); conns[conn.id] = nil; lock.unlock()
                onClose(conn); conn.close()
            }
        }
        Darwin.close(fd)
    }
}
