import Foundation

public enum SetupStep: String, Identifiable, CaseIterable {
    case homebrew, claude, console
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .homebrew: return "Homebrew 설치"
        case .claude: return "Claude Code 설치"
        case .console: return "Claude Console 인증"
        }
    }
    public var source: URL {
        switch self {
        case .homebrew: return URL(string: "https://brew.sh/")!
        case .claude: return URL(string: "https://code.claude.com/docs/en/setup")!
        case .console: return URL(string: "https://code.claude.com/docs/en/authentication")!
        }
    }
    public var changes: String {
        switch self {
        case .homebrew:
            return "공식 설치 스크립트를 받아 Homebrew와 필요한 개발 도구를 설치합니다. /opt/homebrew 또는 /usr/local이 바뀔 수 있습니다."
        case .claude:
            return "설치된 Homebrew로 공식 claude-code 캐스크를 설치합니다. Homebrew 저장소를 갱신하고 실행 파일 링크를 만들 수 있습니다."
        case .console:
            return "공식 CLI가 브라우저에서 Console 인증을 진행합니다. 이 앱 전용 프로필을 사용하며 실제 대화에는 API 요금이 발생할 수 있습니다."
        }
    }

    public func available(_ state: Installation) -> Bool {
        switch self {
        case .homebrew: return state.brew == nil
        case .claude: return state.brew != nil && state.claude == nil && !state.rejected
        case .console: return state.claude != nil && !state.managed && !state.rejected
        }
    }
}

public struct SetupPlan: Identifiable {
    public let id = UUID()
    public let step: SetupStep
    public let script: String
    private let snapshot: Installation

    public init(_ step: SetupStep, installed: Installation, paths: DeckPaths) throws {
        guard step.available(installed) else { throw DeckError.setupChanged }
        self.step = step
        snapshot = installed
        let prefix = "#!/bin/bash -p\nset -eu\ncd /\n"
        let clean = #"/usr/bin/env -i HOME="$HOME" USER="$(/usr/bin/id -un)" PATH=/usr/bin:/bin:/usr/sbin:/sbin LANG=en_US.UTF-8"#
        switch step {
        case .homebrew:
            let source = "https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh"
            script = prefix + "installer=$(/usr/bin/curl -q --proto '=https' --proto-redir '=https' -fsSL \(source))\n"
                + "exec \(clean) /bin/bash -c \"$installer\"\n"
        case .claude:
            guard let path = installed.brew?.path, ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].contains(path)
            else { throw DeckError.setupChanged }
            script = prefix + "exec \(clean) \(path) install --cask claude-code\n"
        case .console:
            let cli = try installed.executable()
            let env = try paths.environment().sorted { $0.key < $1.key }.map { $0.key + "=" + Self.quote($0.value) }
            let cwd = try paths.directory("Login")
            script = prefix + "cd \(Self.quote(cwd.path))\nexec /usr/bin/env -i \(env.joined(separator: " ")) "
                + Self.quote(cli.path) + " auth login --console\n"
        }
    }

    // Only the confirmation button can pass the previously displayed plan to this method.
    public func approvedCommand(paths: DeckPaths, current: Installation) throws -> URL {
        guard current == snapshot, step.available(current),
              try SetupPlan(step, installed: current, paths: paths).script == script else { throw DeckError.setupChanged }
        let url = try paths.directory("Setup").appendingPathComponent("\(step.rawValue)-\(id).command")
        try Data(script.utf8).write(to: url, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }

    private static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
