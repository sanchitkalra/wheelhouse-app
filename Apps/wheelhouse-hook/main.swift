// wheelhouse-hook: Darwin-only on purpose (no Foundation) to keep startup well under 15 ms.
// Wire format: docs/contracts/ipc.md. Never auto-approves: any failure prints nothing, exit 0.
import Darwin

func env(_ k: String) -> String? { getenv(k).map { String(cString: $0) } }
func quit() -> Never { exit(0) }
func has(_ hay: [UInt8], _ needle: String) -> Bool {
    let n = Array(needle.utf8)
    guard hay.count >= n.count else { return false }
    for i in 0...(hay.count - n.count) where hay[i] == n[0] && Array(hay[i..<(i + n.count)]) == n { return true }
    return false
}
func jsonString(_ b: [UInt8]) -> [UInt8] {
    var o: [UInt8] = [34]
    let hex = Array("0123456789abcdef".utf8)
    for c in b {
        switch c {
        case 34: o += [92, 34]
        case 92: o += [92, 92]
        case 0..<32: o += Array("\\u00".utf8) + [hex[Int(c >> 4)], hex[Int(c & 15)]]
        default: o.append(c)
        }
    }
    return o + [34]
}
/// True if the payload's top-level hook_event_name is PermissionRequest (whitespace tolerant).
func isPermissionRequest(_ b: [UInt8]) -> Bool {
    let key = Array("\"hook_event_name\"".utf8)
    guard b.count > key.count else { return false }
    for i in 0...(b.count - key.count) where b[i] == 34 && Array(b[i..<(i + key.count)]) == key {
        var j = i + key.count
        func skip() { while j < b.count, b[j] == 32 || b[j] == 9 || b[j] == 10 || b[j] == 13 { j += 1 } }
        skip(); guard j < b.count, b[j] == 58 else { continue }; j += 1; skip()
        let v = Array("\"PermissionRequest\"".utf8)
        return j + v.count <= b.count && Array(b[j..<(j + v.count)]) == v
    }
    return false
}

signal(SIGPIPE, SIG_IGN)
// Foreign (non-Wheelhouse) sessions: do nothing, never interfere.
guard let sid = env("WHEELHOUSE_SESSION_ID"), !sid.isEmpty else { quit() }

var input = [UInt8]()
var chunk = [UInt8](repeating: 0, count: 65536)
while true {
    let n = read(0, &chunk, chunk.count)
    if n <= 0 { break }
    input += chunk[..<n]
}
guard !input.isEmpty else { quit() }
let approval = isPermissionRequest(input)

let path: String = {
    if let p = env("WHEELHOUSE_SOCKET"), !p.isEmpty { return p }
    return (env("HOME") ?? "") + "/Library/Application Support/Wheelhouse/wheelhoused.sock"
}()
let fd = socket(AF_UNIX, SOCK_STREAM, 0)
guard fd >= 0 else { quit() }
var one: Int32 = 1
setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
var tv = timeval(tv_sec: 1, tv_usec: 0) // never hang on a wedged daemon while sending
setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
var addr = sockaddr_un()
addr.sun_family = sa_family_t(AF_UNIX)
let pb = Array(path.utf8CString)
guard pb.count <= MemoryLayout.size(ofValue: addr.sun_path) else { quit() }
withUnsafeMutableBytes(of: &addr.sun_path) { buf in pb.withUnsafeBytes { buf.copyMemory(from: $0) } }
let rc = withUnsafePointer(to: &addr) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
}
guard rc == 0 else { quit() }

var line = Array("{\"type\":\"\(approval ? "approvalRequest" : "event")\",\"sessionId\":".utf8)
line += jsonString(Array(sid.utf8)) + Array(",\"payload\":".utf8) + jsonString(input) + [125, 10]
var off = 0
while off < line.count {
    let n = line.withUnsafeBytes { write(fd, $0.baseAddress! + off, line.count - off) }
    if n < 0 { if errno == EINTR { continue }; quit() }
    off += n
}
guard approval else { quit() }

func now() -> Double { var t = timespec(); clock_gettime(CLOCK_MONOTONIC, &t); return Double(t.tv_sec) + Double(t.tv_nsec) / 1e9 }
// I5: wait = clamp(WHEELHOUSE_APPROVAL_TIMEOUT, 0.1...35), default 30 (unparseable = default). Deadline counts from the first read.
let timeout: Double = {
    guard let raw = env("WHEELHOUSE_APPROVAL_TIMEOUT") else { return 30 }
    var end: UnsafeMutablePointer<CChar>?
    let v = raw.withCString { p -> Double in let d = strtod(p, &end); return end == UnsafeMutablePointer(mutating: p) || (end?.pointee ?? 0) != 0 ? .nan : d }
    return v.isNaN ? 30 : min(max(v, 0.1), 35)
}()
let deadline = now() + timeout
var reply = [UInt8]()
while !reply.contains(10) {
    let left = deadline - now()
    if left <= 0 { quit() }
    var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
    let r = poll(&p, 1, Int32(min(left * 1000 + 1, 2_000_000_000)))
    if r < 0 { if errno == EINTR { continue }; quit() }
    if r == 0 { continue }
    let n = read(fd, &chunk, chunk.count)
    if n <= 0 { quit() } // daemon went away
    reply += chunk[..<n]
}
if let nl = reply.firstIndex(of: 10) { reply = Array(reply[..<nl]) }   // only the first line decides
// Only a complete line (it ended at "\n"), shaped like an approvalDecision with decision allow, prints.
// Strict enough without a JSON parser: ONE flat object (exactly one "{" and one "}", at the ends), the type once, the decision once.
func occurrences(_ hay: [UInt8], _ needle: String) -> Int {
    let n = Array(needle.utf8); var c = 0, i = 0
    while i + n.count <= hay.count { if Array(hay[i..<(i + n.count)]) == n { c += 1; i += n.count } else { i += 1 } }
    return c
}
let flat = reply.first == 123 && reply.last == 125 && reply.filter { $0 == 123 }.count == 1 && reply.filter { $0 == 125 }.count == 1
if flat, occurrences(reply, "\"type\":\"approvalDecision\"") == 1, occurrences(reply, "\"decision\":") == 1, has(reply, "\"decision\":\"allow\"") {
    print("{\"hookSpecificOutput\":{\"hookEventName\":\"PermissionRequest\",\"decision\":{\"behavior\":\"allow\"}}}")
}
quit()
