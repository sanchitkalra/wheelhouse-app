import Foundation

public enum WebMessage: Codable, Equatable, Sendable {
    case ready(proto: Int, markdownIt: String, highlightJS: String)   // library versions, asserted against vendor.lock
    case rendered(tabId: String, ms: Double, lines: Int)
    case outline(tabId: String, items: [OutlineItem])
    case scroll(tabId: String, y: Double, fraction: Double)
    case openLink(tabId: String, href: String)
    case imageFailed(tabId: String)
    case error(tabId: String, code: String)                           // `renderFailed`, never text
    // RESERVED, not implemented in M6: `anchorActivated(tabId, side, line)` JS -> Swift; `decorate(tabId, items)` Swift -> JS.

    enum Keys: String, CodingKey { case proto, markdownIt, highlightJS, tabId, ms, lines, items, y, fraction, href, code }

    public var type: String {
        switch self {
        case .ready: "ready"; case .rendered: "rendered"; case .outline: "outline"; case .scroll: "scroll"
        case .openLink: "openLink"; case .imageFailed: "imageFailed"; case .error: "error"
        }
    }
    public func encode(to encoder: Encoder) throws {
        var e = encoder.container(keyedBy: BridgeEnvelope.Keys.self)
        try e.encode(BridgeEnvelope.version, forKey: .v); try e.encode(BridgeEnvelope.channel, forKey: .ch); try e.encode(type, forKey: .type)
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .ready(let p, let m, let h): try c.encode(p, forKey: .proto); try c.encode(m, forKey: .markdownIt); try c.encode(h, forKey: .highlightJS)
        case .rendered(let t, let ms, let n): try c.encode(t, forKey: .tabId); try c.encode(ms, forKey: .ms); try c.encode(n, forKey: .lines)
        case .outline(let t, let items): try c.encode(t, forKey: .tabId); try c.encode(items, forKey: .items)
        case .scroll(let t, let y, let f): try c.encode(t, forKey: .tabId); try c.encode(y, forKey: .y); try c.encode(f, forKey: .fraction)
        case .openLink(let t, let h): try c.encode(t, forKey: .tabId); try c.encode(h, forKey: .href)
        case .imageFailed(let t): try c.encode(t, forKey: .tabId)
        case .error(let t, let code): try c.encode(t, forKey: .tabId); try c.encode(code, forKey: .code)
        }
    }
    public init(from decoder: Decoder) throws {
        let e = try decoder.container(keyedBy: BridgeEnvelope.Keys.self)
        guard try e.decode(String.self, forKey: .ch) == BridgeEnvelope.channel else { throw BridgeError.unknownChannel }
        guard try e.decode(Int.self, forKey: .v) <= BridgeEnvelope.version else { throw BridgeError.newerVersion }
        let c = try decoder.container(keyedBy: Keys.self)
        switch try e.decode(String.self, forKey: .type) {
        case "ready": self = .ready(proto: try c.decode(Int.self, forKey: .proto), markdownIt: try c.decode(String.self, forKey: .markdownIt), highlightJS: try c.decode(String.self, forKey: .highlightJS))
        case "rendered": self = .rendered(tabId: try c.decode(String.self, forKey: .tabId), ms: try c.decode(Double.self, forKey: .ms), lines: try c.decode(Int.self, forKey: .lines))
        case "outline": self = .outline(tabId: try c.decode(String.self, forKey: .tabId), items: try c.decode([OutlineItem].self, forKey: .items))
        case "scroll": self = .scroll(tabId: try c.decode(String.self, forKey: .tabId), y: try c.decode(Double.self, forKey: .y), fraction: try c.decode(Double.self, forKey: .fraction))
        case "openLink": self = .openLink(tabId: try c.decode(String.self, forKey: .tabId), href: try c.decode(String.self, forKey: .href))
        case "imageFailed": self = .imageFailed(tabId: try c.decode(String.self, forKey: .tabId))
        case "error": self = .error(tabId: try c.decode(String.self, forKey: .tabId), code: try c.decode(String.self, forKey: .code))
        default: throw BridgeError.unknownType
        }
    }
}

public enum BridgeCodec {
    /// JS -> Swift frame. Unknown `ch`/`type`, newer `v`, malformed or > 64 KiB frames return nil (ignored); extra fields are ignored.
    public static func decodeWeb(_ json: String) -> WebMessage? {
        guard json.utf8.count <= BridgeEnvelope.maxPayloadBytes else { return nil }
        guard let m = try? JSONDecoder().decode(WebMessage.self, from: Data(json.utf8)) else { return nil }
        if case .openLink(_, let h) = m, h.utf8.count > BridgeEnvelope.maxHrefBytes { return nil }
        return m
    }
    /// Untrusted-message rules (contract 6.1): `tabId` must be the tab last shown (`ready` is exempt), `href` <= 4096 bytes.
    public static func accept(_ m: WebMessage, activeTab: String?) -> Bool {
        switch m {
        case .ready: return true
        case .rendered(let t, _, _), .outline(let t, _), .scroll(let t, _, _), .imageFailed(let t), .error(let t, _): return t == activeTab
        case .openLink(let t, let h): return t == activeTab && h.utf8.count <= BridgeEnvelope.maxHrefBytes
        }
    }
    /// Swift -> JS frame.
    public static func encode(_ m: HostMessage) -> Data? { try? JSONEncoder().encode(m) }
}
