import Foundation
import WheelhouseCore

// M6 contract 6.3. Flat JSON; every frame carries "v": 1, "ch": "reader", "type": "<name>". Owner: B.

public enum BridgeEnvelope {
    public static let version = 1
    public static let channel = "reader"
    /// JS -> Swift payloads larger than this are dropped.
    public static let maxPayloadBytes = 64 * 1024
    public static let maxHrefBytes = 4096
    enum Keys: String, CodingKey { case v, ch, type }
}

public enum RenderKind: String, Codable, Sendable { case markdown, code, diff, image }

public struct Show: Codable, Equatable, Sendable {
    public var tabId: String
    public var render: RenderKind
    public var title: String
    public var text: String?
    public var lang: String?
    public var diff: FileDiff?
    public var assetURL: String?
    public var line: Int?
    public var scrollY: Double?
    public var measure: Double?
    public init(tabId: String, render: RenderKind, title: String, text: String? = nil, lang: String? = nil, diff: FileDiff? = nil,
                assetURL: String? = nil, line: Int? = nil, scrollY: Double? = nil, measure: Double? = nil) {
        self.tabId = tabId; self.render = render; self.title = title; self.text = text; self.lang = lang; self.diff = diff
        self.assetURL = assetURL; self.line = line; self.scrollY = scrollY; self.measure = measure
    }
}

public struct Update: Codable, Equatable, Sendable {
    public var tabId: String
    public var text: String?
    public var diff: FileDiff?
    public init(tabId: String, text: String? = nil, diff: FileDiff? = nil) { self.tabId = tabId; self.text = text; self.diff = diff }
}

public struct ScrollTo: Codable, Equatable, Sendable {
    public var tabId: String
    public var line: Int?
    public var headingId: String?
    public init(tabId: String, line: Int? = nil, headingId: String? = nil) { self.tabId = tabId; self.line = line; self.headingId = headingId }
}

public struct ThemePayload: Codable, Equatable, Sendable {
    public var scheme: String            // "dark" | "light"
    public var vars: [String: String]    // `--bg` ... see ReaderTheme
    public init(scheme: String, vars: [String: String]) { self.scheme = scheme; self.vars = vars }
}

public enum HostMessage: Codable, Equatable, Sendable {
    case show(Show), update(Update), scrollTo(ScrollTo), theme(ThemePayload), clear

    public var type: String {
        switch self { case .show: "show"; case .update: "update"; case .scrollTo: "scrollTo"; case .theme: "theme"; case .clear: "clear" }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: BridgeEnvelope.Keys.self)
        try c.encode(BridgeEnvelope.version, forKey: .v); try c.encode(BridgeEnvelope.channel, forKey: .ch); try c.encode(type, forKey: .type)
        switch self {   // payload fields are flat in the same object
        case .show(let m): try m.encode(to: encoder)
        case .update(let m): try m.encode(to: encoder)
        case .scrollTo(let m): try m.encode(to: encoder)
        case .theme(let m): try m.encode(to: encoder)
        case .clear: break
        }
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: BridgeEnvelope.Keys.self)
        guard try c.decode(String.self, forKey: .ch) == BridgeEnvelope.channel else { throw BridgeError.unknownChannel }
        switch try c.decode(String.self, forKey: .type) {
        case "show": self = .show(try Show(from: decoder))
        case "update": self = .update(try Update(from: decoder))
        case "scrollTo": self = .scrollTo(try ScrollTo(from: decoder))
        case "theme": self = .theme(try ThemePayload(from: decoder))
        case "clear": self = .clear
        default: throw BridgeError.unknownType
        }
    }
}

public enum BridgeError: Error, Equatable, Sendable { case unknownChannel, unknownType, newerVersion, oversize, malformed }
