import DeckCore
import Foundation

@main
struct Checks {
    static func main() async {
        do {
            if CommandLine.arguments.dropFirst() == ["--check-litellm-install"] {
                let root = FileManager.default.temporaryDirectory.appendingPathComponent("DeckLiteLLMCheck-" + UUID().uuidString)
                let paths = DeckPaths(root: root)
                defer { try? FileManager.default.removeItem(at: root) }
                let runtime = LiteLLMRuntime(paths: paths)
                guard runtime.hasLocalPython else { throw DeckError.liteLLMPrerequisite }
                try await runtime.install(using: Installation.inspect())
                let checked = try await runtime.withGateway(model: ChatProvider.openAI.model, key: "fixture-only") { base, token in
                    guard base.hasPrefix("http://127.0.0.1:"), token.hasPrefix("sk-"), token != "fixture-only"
                    else { throw DeckError.liteLLMStart }
                    return base
                }
                guard runtime.installed, URL(string: checked) != nil else { throw DeckError.liteLLMInstall }
                print("PASS  임시 앱 폴더의 LiteLLM 설치, 인증된 준비 상태, 종료")
                return
            }
            if CommandLine.arguments.count > 1 {
                try ProcessChecks.fixture()
                return
            }
            try await ProcessChecks.run()
            print("PASS  모의 CLI 실행, 세션 재개, 출력 제한, 오류와 취소")
            try await RouterChecks.run()
            print("PASS  OpenRouter 키 관리, 공급자 격리, 오류 및 잘못된 재개 차단")
            try SetupChecks.run()
            print("PASS  설치 분기, 승인 일치, 로그인 환경")
            try SessionChecks.run()
            print("PASS  응답 검증, 저장 및 UUID 세션 재개")
            try SelectionChecks.run()
            print("PASS  프로젝트 경계와 첨부 파일 재검증")
        } catch {
            print("FAIL  \(error)")
            exit(1)
        }
    }
}
