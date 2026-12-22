import Foundation
import DeckCore

enum SetupChecks {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private static func check(_ ok: Bool, _ label: String) throws {
        guard ok else { throw Failure(description: label) }
    }

    private static func denied<T>(_ action: @autoclosure () throws -> T, _ label: String) throws {
        do { _ = try action() } catch { return }
        throw Failure(description: label)
    }

    static func run() throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: temp) }
        let paths = DeckPaths(root: temp.appendingPathComponent("Deck's $(example)"))
        let brew = URL(fileURLWithPath: "/opt/homebrew/bin/brew", isDirectory: false)
        let cli = temp.appendingPathComponent("Claude's $(example)")
        let fresh = Installation(brew: nil, claude: nil)
        let partial = Installation(brew: brew, claude: nil)
        let installed = Installation(brew: brew, claude: cli)
        let existing = Installation(brew: nil, claude: cli)
        let rejected = Installation(brew: brew, claude: nil, rejected: true)
        let managed = Installation(brew: brew, claude: cli, managed: true)
        try check(SetupStep.allCases.filter { $0.available(fresh) } == [.homebrew], "최초 설치 순서")
        try check(SetupStep.allCases.filter { $0.available(partial) } == [.claude], "기존 Homebrew 재사용")
        try check(SetupStep.allCases.filter { $0.available(installed) } == [.console], "중복 설치 금지")
        try check(try existing.executable() == cli && SetupStep.console.available(existing), "기존 CLI 재사용")
        try denied(rejected.executable(), "검증 실패한 CLI 실행")
        try denied(managed.executable(), "관리형 CLI 실행")
        try denied(SetupPlan(.claude, installed: rejected, paths: paths), "기존 CLI 덮어쓰기")
        try denied(SetupPlan(.console, installed: managed, paths: paths), "관리형 인증")
        try denied(SetupPlan(.claude, installed: Installation(brew: cli, claude: nil), paths: paths), "임의 설치 경로")

        let first = try SetupPlan(.homebrew, installed: fresh, paths: paths)
        let second = try SetupPlan(.claude, installed: partial, paths: paths)
        try check(first.script.contains("https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh")
                  && second.script.contains("/opt/homebrew/bin/brew install --cask claude-code"), "공식 설치 경로")
        for plan in [first, second] {
            try check(!plan.script.contains("sudo") && !plan.script.contains("NONINTERACTIVE"), "자동 승인 금지")
        }
        try denied(first.approvedCommand(paths: paths, current: partial), "설치 상태 변경 후 이전 승인")
        try check(!fm.fileExists(atPath: paths.root.path), "승인 전 설치 파일 생성 금지")

        let login = try SetupPlan(.console, installed: installed, paths: paths)
        let quoted = "'" + cli.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        try check(login.script.contains("exec /usr/bin/env -i ") && login.script.contains("Deck'\\''s $(example)")
                  && login.script.hasSuffix(quoted + " auth login --console\n"), "로그인 경로 인용")
        try denied(login.approvedCommand(paths: paths, current: existing), "설치 상태 재확인")
        try check(!fm.fileExists(atPath: paths.root.appendingPathComponent("Setup").path), "승인 전 명령 파일 생성 금지")
        let env = try paths.environment()
        let allowed: Set<String> = [
            "HOME", "CLAUDE_CONFIG_DIR", "TMPDIR", "PATH", "LANG", "TERM",
            "CLAUDE_CODE_SAFE_MODE", "CLAUDE_CODE_RESTRICTED", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC",
            "CLAUDE_CODE_DISABLE_BACKGROUND_TASKS", "CLAUDE_CODE_DISABLE_AUTO_MEMORY",
            "GIT_CONFIG_NOSYSTEM", "GIT_CONFIG_GLOBAL", "GIT_TERMINAL_PROMPT"
        ]
        try check(Set(env.keys) == allowed && env["PATH"] == "/usr/bin:/bin:/usr/sbin:/sbin"
                  && env["CLAUDE_CODE_RESTRICTED"] == "1" && env["CLAUDE_CODE_SAFE_MODE"] == "1"
                  && env["GIT_CONFIG_GLOBAL"] == "/dev/null", "환경 변수 허용 목록")
        for key in ["HOME", "CLAUDE_CONFIG_DIR", "TMPDIR"] {
            try check(env[key]?.hasPrefix(paths.root.path + "/") == true, "앱 전용 환경 경로")
        }

        // Inspect the file only. No Terminal or child process is launched.
        let command = try second.approvedCommand(paths: paths, current: partial)
        try check(try Data(contentsOf: command) == Data(second.script.utf8), "미리보기와 승인한 명령 일치")
        let mode = try fm.attributesOfItem(atPath: command.path)[.posixPermissions] as? NSNumber
        try check(mode?.intValue == 0o700, "명령 파일 권한")
        try denied(second.approvedCommand(paths: paths, current: partial), "중복 명령 생성")
    }
}
