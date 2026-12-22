import Foundation
import Darwin
import Security

public enum DeckError: LocalizedError {
    case unsafeDirectory, unsupported, unavailable, managed, badSession, invalidOutput
    case invalidInput, archive, setupChanged, pastedKey, routerFailed, openAIFailed, liteLLMPrerequisite, liteLLMInstall, liteLLMStart, invalidEdit

    public var errorDescription: String? {
        switch self {
        case .unsafeDirectory: return "앱 전용 폴더의 위치나 권한을 확인해 주세요."
        case .unsupported: return "공식 Claude Code의 서명을 확인할 수 없어요. 설정에서 설치 경로를 확인해 주세요."
        case .unavailable: return "설정에서 Claude Code 설치를 확인해 주세요."
        case .managed: return "관리형 Claude 설정이 감지되어 실행을 중단했어요. 관리자에게 문의해 주세요."
        case .badSession: return "응답의 세션 ID가 일치하지 않아 대화를 중단했어요. 다른 세션으로 전환하지 않아요."
        case .invalidOutput: return "CLI 응답을 확인할 수 없어요. 공식 CLI 버전과 선택한 공급자의 인증 상태를 확인해 주세요."
        case .pastedKey: return "API 키는 설정에만 입력해 주세요. 키가 포함된 질문이나 파일은 보낼 수 없어요."
        case .openAIFailed: return "OpenAI 요청에 실패했어요. 모델 ID와 키 및 API 크레딧을 확인해 주세요. 다른 공급자로 전송하지 않았어요."
        case .liteLLMPrerequisite: return "시작 설정에서 Homebrew와 Claude Code를 먼저 설치해 주세요."
        case .liteLLMInstall: return "LiteLLM 설치를 완료하지 못했어요. 네트워크를 확인하고 설정에서 다시 설치해 주세요."
        case .invalidEdit: return "적용할 수 있는 수정안을 받지 못했어요. 원본은 변경하지 않았습니다."
        case .liteLLMStart: return "이 Mac에서 LiteLLM을 시작하지 못했어요. 앱을 다시 열어 시도해 주세요."
        case .routerFailed: return "OpenRouter 요청에 실패했어요. 모델 ID와 Claude Code 호환성, 키 및 크레딧을 확인해 주세요. Console로 재전송하지 않았어요."
        case .invalidInput: return "질문 길이 또는 첨부 파일을 확인해 주세요."
        case .archive: return "대화 기록을 안전하게 열거나 저장할 수 없어요. 기존 기록은 유지됩니다."
        case .setupChanged: return "설치 상태가 바뀌었어요. 다시 확인한 뒤 진행해 주세요."
        }
    }
}

public struct DeckPaths: Sendable {
    public let root: URL
    public init(root: URL = URL.applicationSupportDirectory.appendingPathComponent("ClaudeDeck", isDirectory: true)) {
        let alias = root.path.hasPrefix("/var/") || root.path.hasPrefix("/tmp/")
        self.root = alias ? URL(fileURLWithPath: "/private" + root.path, isDirectory: true) : root
    }

    @discardableResult
    public func directory(_ name: String = "") throws -> URL {
        guard !name.contains("/"), !name.hasPrefix("."), root.isFileURL else { throw DeckError.unsafeDirectory }
        if !name.isEmpty { try directory() }
        let target = name.isEmpty ? root : root.appendingPathComponent(name, isDirectory: true)
        if mkdir(target.path, 0o700) != 0 && errno != EEXIST { throw DeckError.unsafeDirectory }
        let fd = open(target.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY)
        guard fd >= 0 else { throw DeckError.unsafeDirectory }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o077 == 0
        else { throw DeckError.unsafeDirectory }
        return target
    }

    public func environment() throws -> [String: String] {
        [
            "HOME": try directory("Home").path,
            "CLAUDE_CONFIG_DIR": try directory("Profile").path,
            "TMPDIR": try directory("Temp").path + "/",
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin",
            "LANG": "en_US.UTF-8", "TERM": "dumb",
            "CLAUDE_CODE_SAFE_MODE": "1", "CLAUDE_CODE_RESTRICTED": "1",
            "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC": "1",
            "CLAUDE_CODE_DISABLE_BACKGROUND_TASKS": "1",
            "CLAUDE_CODE_DISABLE_AUTO_MEMORY": "1",
            "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null",
            "GIT_TERMINAL_PROMPT": "0"
        ]
    }
}

public struct Installation: Equatable, Sendable {
    public let brew: URL?
    public let claude: URL?
    public let rejected: Bool
    public let managed: Bool

    public init(brew: URL?, claude: URL?, rejected: Bool = false, managed: Bool = false) {
        self.brew = brew
        self.claude = claude
        self.rejected = rejected
        self.managed = managed
    }

    public static func inspect() -> Self {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        #if arch(arm64)
        let prefixes = ["/opt/homebrew", "/usr/local"]
        #else
        let prefixes = ["/usr/local", "/opt/homebrew"]
        #endif
        let brew = prefixes.map { URL(fileURLWithPath: $0 + "/bin/brew") }.first { candidate in
            let path = candidate.resolvingSymlinksInPath().path
            return ["/opt/homebrew/bin/brew", "/usr/local/Homebrew/bin/brew", "/usr/local/bin/brew"].contains(path)
                && fm.isExecutableFile(atPath: path)
        }
        let candidates = [home.appendingPathComponent(".local/bin/claude")]
            + prefixes.map { URL(fileURLWithPath: $0 + "/bin/claude") }
        let found = candidates.filter { fm.isExecutableFile(atPath: $0.path) }
        let verified = found.map { $0.resolvingSymlinksInPath() }.first(where: signedCLI)
        // Check only for administrative policy locations. Never load their contents.
        let managed = ["/Library/Application Support/ClaudeCode/managed-settings.json",
                       "/Library/Application Support/ClaudeCode/managed-settings.d",
                       "/Library/Application Support/ClaudeCode/managed-mcp.json",
                       "/Library/Managed Preferences/com.anthropic.claudecode.plist"]
            .contains(where: fm.fileExists(atPath:))
        return Self(brew: brew, claude: verified, rejected: verified == nil && !found.isEmpty, managed: managed)
    }

    private static func signedCLI(_ url: URL) -> Bool {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let policy = #"anchor apple generic and identifier "com.anthropic.claude-code" and certificate leaf[subject.OU] = "Q6L2SF6YDW""#
        let flags = SecCSFlags(rawValue: 0)
        return SecStaticCodeCreateWithPath(url as CFURL, flags, &code) == errSecSuccess
            && SecRequirementCreateWithString(policy as CFString, flags, &requirement) == errSecSuccess
            && requirement != nil && code != nil
            && SecStaticCodeCheckValidity(code!, flags, requirement) == errSecSuccess
    }

    public func executable() throws -> URL {
        guard !managed else { throw DeckError.managed }
        guard !rejected else { throw DeckError.unsupported }
        guard let claude else { throw DeckError.unavailable }
        return claude
    }
}
