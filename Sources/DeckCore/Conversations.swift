import Foundation
import Darwin

public enum ChatProvider: String, Codable, Sendable, CaseIterable, Identifiable {
    case console, openRouter, openAI

    public var id: String { rawValue }
    public var title: String {
        switch self { case .console: return "Claude Console"; case .openRouter: return "OpenRouter"; case .openAI: return "OpenAI" }
    }
    public var model: String {
        switch self { case .console: return "default"; case .openRouter: return RouterModel.defaultModel.id; case .openAI: return OpenAIModel.recommended.id }
    }

    public func reasoningOptions(for model: String) -> [OpenAIReasoning] {
        if self == .openAI { return OpenAIModel.preset(model)?.efforts ?? [] }
        return OpenAIReasoning.allCases.filter { $0 != .none }
    }

    public func defaultReasoning(for model: String) -> OpenAIReasoning? {
        guard !reasoningOptions(for: model).isEmpty else { return nil }
        return .high
    }

    func accepts(model: String) -> Bool {
        switch self {
        case .console: return model == self.model
        case .openRouter: return RouterModel(model) != nil
        case .openAI: return OpenAIKey.acceptsModel(model)
        }
    }
}

public enum OpenAIReasoning: String, Codable, CaseIterable, Identifiable, Sendable {
    case none, low, medium, high, xhigh, max

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .none: return "Off"
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        case .xhigh: return "XHigh"
        case .max: return "Max"
        }
    }
}

public struct OpenAIModel: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let allowsNone: Bool
    public var efforts: [OpenAIReasoning] { OpenAIReasoning.allCases.filter { allowsNone || $0 != .none } }

    public static let presets: [Self] = [
        .init(id: "gpt-6.3-astra", title: "GPT-6.3 Astra", allowsNone: false),
        .init(id: "gpt-6.2-sol", title: "GPT-6.2 Sol", allowsNone: false),
        .init(id: "gpt-6.1-terra", title: "GPT-6.1 Terra", allowsNone: true),
        .init(id: "gpt-6-luna", title: "GPT-6 Luna", allowsNone: true)
    ]
    public static let recommended = presets[1]
    public static func preset(_ id: String) -> Self? { presets.first { $0.id == id } }
}

public struct RouterModel: Equatable, Sendable {
    public let id: String
    public static let defaultModel = RouterModel(knownID: "anthropic/claude-sonnet-5[1m]")

    private init(knownID: String) { id = knownID }

    public init?(_ id: String) {
        // Accept an OpenRouter slug, an optional routing variant and Claude Code's 1M modifier.
        let pattern = #"\A[a-z0-9][a-z0-9._-]*/[a-z0-9][a-z0-9._-]*(?::[a-z0-9][a-z0-9._-]*)?(?:\[1m\])?\z"#
        guard id.utf8.count <= 160, !RouterKey.resemblesKey(id),
              id.range(of: pattern, options: .regularExpression) != nil else { return nil }
        self.id = id
    }
}

public struct Turn: Codable, Identifiable, Sendable {
    public enum Role: String, Codable, Sendable { case user, assistant }
    public let id: UUID
    public let role: Role
    public let text: String
    public let files: [String]
    public fileprivate(set) var model: String?
    public fileprivate(set) var appliedFile: String?

    public init(_ role: Role, text: String, files: [String] = []) {
        id = UUID()
        self.role = role
        self.text = text
        self.files = files
    }

    public init(proposal: EditProposal) {
        id = proposal.id
        role = .assistant
        text = "수정안 · " + proposal.summary
        files = []
    }
}

public struct Conversation: Codable, Identifiable, Sendable {
    // The app chooses a new CLI UUID before the first request and never reassigns it.
    public let id: UUID
    public let project: ProjectFolder
    public let provider: ChatProvider
    public private(set) var model: String
    public private(set) var reasoning: OpenAIReasoning?
    public private(set) var turns: [Turn] = []
    public private(set) var updated = Date()
    public var title: String {
        guard let first = turns.first else { return "새 대화" }
        return String(first.text.prefix(44)).components(separatedBy: .newlines).first ?? "새 대화"
    }
    public var interrupted: Bool { turns.last?.role == .user }

    public init(project: ProjectFolder, provider: ChatProvider = .console, routerModel: RouterModel = .defaultModel, openAIModel: String? = nil, reasoning: OpenAIReasoning? = nil) {
        id = UUID()
        self.project = project
        self.provider = provider
        switch provider {
        case .console: model = provider.model
        case .openRouter: model = routerModel.id
        case .openAI: model = openAIModel.flatMap { OpenAIKey.acceptsModel($0) ? $0 : nil } ?? provider.model
        }
        if provider == .openAI, let preset = OpenAIModel.preset(model) {
            self.reasoning = reasoning.flatMap { preset.efforts.contains($0) ? $0 : nil }
        } else {
            self.reasoning = reasoning.flatMap { provider.reasoningOptions(for: model).contains($0) ? $0 : nil }
        }
    }

    private enum CodingKeys: String, CodingKey { case id, project, provider, model, reasoning, turns, updated }

    public init(from decoder: Decoder) throws {
        let record = try decoder.container(keyedBy: CodingKeys.self)
        id = try record.decode(UUID.self, forKey: .id)
        project = try record.decode(ProjectFolder.self, forKey: .project)
        turns = try record.decode([Turn].self, forKey: .turns)
        updated = try record.decode(Date.self, forKey: .updated)
        // Only the original v1 schema lacks both fields. Never repair a partial route by guessing.
        if !record.contains(.provider) && !record.contains(.model) {
            provider = .console
            model = provider.model
        } else {
            provider = try record.decode(ChatProvider.self, forKey: .provider)
            model = try record.decode(String.self, forKey: .model)
            guard provider.accepts(model: model) else { throw DeckError.archive }
        }
        // Older archives had one model per conversation. Freeze it before any model switch.
        for index in turns.indices {
            if let saved = turns[index].model {
                guard provider.accepts(model: saved) else { throw DeckError.archive }
            } else {
                turns[index].model = model
            }
        }
        reasoning = try record.decodeIfPresent(OpenAIReasoning.self, forKey: .reasoning)
        if let reasoning {
            guard provider.reasoningOptions(for: model).contains(reasoning)
            else { throw DeckError.archive }
        }
    }

    @discardableResult
    public mutating func setOpenAIModel(_ id: String) -> Bool {
        guard provider == .openAI, let preset = OpenAIModel.preset(id) else { return false }
        model = id
        if let reasoning, !preset.efforts.contains(reasoning) { self.reasoning = nil }
        return true
    }

    @discardableResult
    public mutating func setReasoning(_ value: OpenAIReasoning?) -> Bool {
        let options = provider.reasoningOptions(for: model)
        guard !options.isEmpty, value.map({ options.contains($0) }) ?? true else { return false }
        reasoning = value
        return true
    }

    public mutating func record(_ turn: Turn) {
        var turn = turn
        turn.model = model
        turns.append(turn)
        updated = Date()
    }

    public mutating func applyEdit(_ proposal: EditProposal) throws {
        guard id == proposal.sessionID, let index = turns.indices.last,
              turns[index].id == proposal.id, turns[index].role == .assistant,
              turns[index].appliedFile == nil else { throw DeckError.invalidEdit }
        try proposal.apply(in: project)
        turns[index].appliedFile = proposal.original.path
    }
}

public struct History: Sendable {
    let paths: DeckPaths

    public init(paths: DeckPaths) { self.paths = paths }

    private func url() throws -> URL {
        try paths.directory().appendingPathComponent("conversations.json")
    }

    public func load() throws -> [Conversation] {
        let path = try url()
        let fd = open(path.path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        if fd < 0 && errno == ENOENT { return [] }
        guard fd >= 0 else { throw DeckError.archive }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_nlink == 1,
              info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o077 == 0,
              info.st_size <= 32 * 1024 * 1024 else { throw DeckError.archive }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try handle.read(upToCount: Int(info.st_size) + 1), data.count == info.st_size,
              let saved = try? JSONDecoder().decode([Conversation].self, from: data),
              Set(saved.map(\.id)).count == saved.count else { throw DeckError.archive }
        return saved.sorted { $0.updated > $1.updated }
    }

    public func save(_ chats: [Conversation]) throws {
        let path = try url()
        let data = try JSONEncoder().encode(chats)
        guard data.count <= 32 * 1024 * 1024,
              !RouterKey.resemblesKey(String(decoding: data, as: UTF8.self)) else { throw DeckError.archive }
        let tmp = path.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        let fd = open(tmp.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC | O_NOFOLLOW_ANY, 0o600)
        guard fd >= 0 else { throw DeckError.archive }
        defer { close(fd); unlink(tmp.path) }
        try FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: data)
        guard fsync(fd) == 0, rename(tmp.path, path.path) == 0 else { throw DeckError.archive }
    }
}
