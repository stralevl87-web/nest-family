import Foundation

/// A complete JSON object, not a re-encoded NestItem: the web client has fields
/// that the native read-only projection does not know about.
public struct NestWriteRequest: Sendable {
    public let id: String
    public let base: Int
    public let nonce: UUID
    private let payload: Data

    public init(id: String, base: Int, nonce: UUID = UUID(), payload: Data) throws {
        guard UUID(uuidString: id) != nil, base >= 0, Int64(base) <= 9_007_199_254_740_991,
              payload.count <= 23_000,
              let object = try JSONSerialization.jsonObject(with: payload) as? [String: Any],
              object["id"] as? String == id,
              let type = object["type"] as? String,
              ["task", "event", "list", "entry"].contains(type),
              let title = object["title"] as? String,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { throw NestCloudError.invalidResponse }
        self.id = id
        self.base = base
        self.nonce = nonce
        self.payload = payload
    }

    /// Preserve the original JSON object bytes, including unknown fields and
    /// numeric representations. Only the outer RPC envelope is constructed here.
    public func rpcBody() throws -> Data {
        let idJSON = try JSONEncoder().encode(id)
        let nonceJSON = try JSONEncoder().encode(nonce.uuidString.lowercased())
        var result = Data("{\"p_id\":".utf8)
        result.append(idJSON)
        result.append(Data(",\"p_base\":\(base),\"p_data\":".utf8))
        result.append(payload)
        result.append(Data(",\"p_nonce\":".utf8))
        result.append(nonceJSON)
        result.append(Data("}".utf8))
        return result
    }

    public var originalPayload: Data { payload }
}

/// An acknowledged write or a conflict. Keep the original server response
/// bytes, so the caller can preserve fields not known to the native model.
public enum NestWriteResult: Sendable {
    case accepted(revision: Int)
    case conflict(revision: Int, rawResponse: Data)

    public static func decode(_ data: Data, for request: NestWriteRequest) throws -> Self {
        struct Reply: Decodable {
            let conflict: Bool
            let rev: Int
            let item: NestItem?
        }
        guard data.count <= 48_000 else { throw NestCloudError.invalidResponse }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        guard reply.rev >= 0, Int64(reply.rev) <= 9_007_199_254_740_991 else {
            throw NestCloudError.invalidResponse
        }
        if !reply.conflict {
            // Deployed nest_write increments exactly once, including nonce replay.
            guard Int64(reply.rev) == Int64(request.base) + 1 else { throw NestCloudError.invalidResponse }
            return .accepted(revision: reply.rev)
        }
        guard reply.rev != request.base else { throw NestCloudError.invalidResponse }
        if reply.rev == 0 {
            guard reply.item == nil else { throw NestCloudError.invalidResponse }
        } else {
            guard let item = reply.item, item.id == request.id,
                  ["task", "event", "list", "entry"].contains(item.type)
            else { throw NestCloudError.invalidResponse }
        }
        return .conflict(revision: reply.rev, rawResponse: data)
    }
}
