import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum NestAttachmentKind: String, Codable, Sendable {
    case pdf = "application/pdf", jpeg = "image/jpeg", png = "image/png"
    public var suffix: String {
        switch self { case .pdf: return "pdf"; case .jpeg: return "jpg"; case .png: return "png" }
    }
    public static func detect(_ data: Data) -> Self? {
        if data.starts(with: [0x25,0x50,0x44,0x46,0x2d]) { return .pdf }
        if data.starts(with: [0xff,0xd8,0xff]) { return .jpeg }
        if data.starts(with: [0x89,0x50,0x4e,0x47,0x0d,0x0a,0x1a,0x0a]) { return .png }
        return nil
    }
}
public struct NestAttachment: Codable, Identifiable, Equatable, Sendable {
    public static let maxBytes = 10 * 1024 * 1024
    public let id: UUID
    public let entryID: UUID
    public let filename: String
    public let mime: NestAttachmentKind
    public let bytes: Int
    public let path: String
    public let hidden: Bool

    public static func objectPath(family: UUID, entry: UUID, id: UUID, kind: NestAttachmentKind) -> String {
        [family,entry,id].map { $0.uuidString.lowercased() }.joined(separator: "/") + "." + kind.suffix
    }
    public static func validName(_ filename: String) -> Bool {
        let name = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name.utf16.count <= 180 && name == filename &&
            !name.contains("/") && !name.contains("\\") &&
            !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }
    public func validate(family: UUID, entry: UUID) throws {
        guard entryID == entry, Self.validName(filename), (1...Self.maxBytes).contains(bytes),
              path == Self.objectPath(family: family, entry: entry, id: id, kind: mime)
        else { throw NestCloudError.invalidResponse }
    }
    public static func validateFile(_ data: Data, filename: String) throws -> NestAttachmentKind {
        guard validName(filename), (1...maxBytes).contains(data.count),
              let kind = NestAttachmentKind.detect(data) else { throw NestCloudError.invalidResponse }
        return kind
    }
}

/// Authenticated, ephemeral storage transport. No public URLs, signed URLs,
/// persistent disk caches or tokens in attachment metadata.
public actor NestAttachmentTransport {
    private let project: URL
    private let key: String
    private let token: String
    private let family: UUID
    private let bucket = "nest-family-files-v1"

    public init(project: URL, key: String, family: UUID, account: UUID, session: NestSession) throws {
        guard let c = URLComponents(url: project, resolvingAgainstBaseURL: false),
              c.scheme == "https", let host = c.host, host.hasSuffix(".supabase.co"),
              c.user == nil, c.password == nil, c.port == nil, c.query == nil, c.fragment == nil,
              c.path.isEmpty || c.path == "/", !key.isEmpty, !session.accessToken.isEmpty,
              session.user.flatMap({ UUID(uuidString: $0.id) }) == account else { throw NestCloudError.unauthorized }
        self.project = project; self.key = key; self.family = family; token = session.accessToken
    }

    private func request(_ route: [String], method: String, body: Data? = nil, mime: String? = nil) async throws -> Data {
        let url = route.reduce(project) { $0.appendingPathComponent($1) }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        req.httpMethod = method
        req.setValue(key, forHTTPHeaderField: "apikey")
        req.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let mime { req.setValue(mime, forHTTPHeaderField: "Content-Type") }
        if method == "POST" && route.first == "storage" { req.setValue("false", forHTTPHeaderField: "x-upsert") }
        req.httpBody = body
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.urlCache = nil
        let client = URLSession(configuration: config, delegate: NestExpenseNoRedirect(), delegateQueue: nil)
        defer { client.finishTasksAndInvalidate() }
        let (data, response) = try await client.data(for: req)
        guard let http = response as? HTTPURLResponse, http.url?.host == project.host,
              http.url?.scheme == "https" else { throw NestCloudError.invalidResponse }
        if http.statusCode == 401 || http.statusCode == 403 { throw NestCloudError.unauthorized }
        guard (200..<300).contains(http.statusCode) else { throw NestCloudError.http(http.statusCode) }
        guard data.count <= NestAttachment.maxBytes else { throw NestCloudError.invalidResponse }
        return data
    }

    private func rpc(_ name: String, _ body: [String: Any]) async throws -> Data {
        try await request(["rest","v1","rpc",name], method: "POST",
            body: JSONSerialization.data(withJSONObject: body), mime: "application/json")
    }
    private func fields(entry: UUID) -> [String: Any] {
        ["p_family":family.uuidString.lowercased(),"p_entry":entry.uuidString.lowercased()]
    }

    public func list(entry: UUID) async throws -> [NestAttachment] {
        let data = try await rpc("nest_attachment_list_v1", fields(entry: entry))
        let rows = try JSONDecoder().decode([NestAttachment].self, from: data)
        guard Set(rows.map(\.id)).count == rows.count else { throw NestCloudError.duplicateIDs }
        for row in rows { try row.validate(family: family, entry: entry) }
        return rows
    }

    public func upload(entry: UUID, id: UUID, filename: String, data: Data) async throws {
        let kind = try NestAttachment.validateFile(data, filename: filename)
        var body = fields(entry: entry)
        body["p_id"] = id.uuidString.lowercased(); body["p_filename"] = filename
        body["p_mime"] = kind.rawValue; body["p_bytes"] = data.count
        let reply = try await rpc("nest_attachment_reserve_v1", body)
        let path = try JSONDecoder().decode(String.self, from: reply)
        guard path == NestAttachment.objectPath(family: family, entry: entry, id: id, kind: kind)
        else { throw NestCloudError.invalidResponse }
        let parts = path.split(separator: "/").map(String.init)
        do {
            _ = try await request(["storage","v1","object",bucket] + parts, method: "POST", body: data, mime: kind.rawValue)
        } catch {
            // An upload can succeed even if its response is lost. The same
            // immutable reservation ID allows a safe retry without overwriting.
            if let rows = try? await list(entry: entry),
               rows.contains(where: { $0.id == id && !$0.hidden && $0.bytes == data.count && $0.mime == kind }) { return }
            throw error
        }
    }

    public func download(_ attachment: NestAttachment) async throws -> Data {
        try attachment.validate(family: family, entry: attachment.entryID)
        guard !attachment.hidden else { throw NestCloudError.unauthorized }
        let data = try await request(["storage","v1","object","authenticated",bucket] + attachment.path.split(separator: "/").map(String.init), method: "GET")
        guard data.count == attachment.bytes, NestAttachmentKind.detect(data) == attachment.mime else { throw NestCloudError.invalidResponse }
        return data
    }

    public func setHidden(_ attachment: NestAttachment, hidden: Bool) async throws {
        try attachment.validate(family: family, entry: attachment.entryID)
        var body = fields(entry: attachment.entryID)
        body["p_id"] = attachment.id.uuidString.lowercased(); body["p_hidden"] = hidden
        let data = try await rpc("nest_attachment_hide_v1", body)
        guard try JSONDecoder().decode(Bool.self, from: data) else { throw NestCloudError.invalidResponse }
    }
}


extension NestAttachmentTransport {
    public func inventory() async throws -> [NestAttachment] {
        let data = try await rpc("nest_storage_index_v3", ["p_family":family.uuidString])
        let files = try JSONDecoder().decode([NestAttachment].self, from: data)
        guard Set(files.map(\.id)).count == files.count else { throw NestCloudError.duplicateIDs }
        for file in files { try file.validate(family: family, entry: file.entryID) }
        return files
    }
    public func changeMarker() async throws -> String {
        let data = try await rpc("nest_changes_v3", ["p_family":family.uuidString])
        let marker = try JSONDecoder().decode(String.self, from: data)
        guard marker.count == 32 else { throw NestCloudError.invalidResponse }
        return marker
    }
    public func purge(_ file: NestAttachment) async throws {
        try file.validate(family: family, entry: file.entryID)
        guard file.hidden else { throw NestCloudError.invalidResponse }
        let data = try await rpc("nest_storage_claim_v3", ["p_family":family.uuidString,"p_id":file.id.uuidString])
        guard try JSONDecoder().decode(String.self, from: data) == file.path else { throw NestCloudError.invalidResponse }
        _ = try await request(["storage","v1","object",bucket], method: "DELETE",
            body: JSONEncoder().encode(["prefixes":[file.path]]), mime: "application/json")
        let remaining = try await inventory()
        guard !remaining.contains(where: { $0.id == file.id }) else { throw NestCloudError.invalidResponse }
    }
}
