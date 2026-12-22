import DeckCore
import Foundation

@main
struct Checks {
    static func main() async {
        do {
            try SetupChecks.run()
            print("PASS  설치 분기, 승인 일치, 로그인 환경")
            try SelectionChecks.run()
            print("PASS  프로젝트 경계와 첨부 파일 재검증")
        } catch {
            print("FAIL  \(error)")
            exit(1)
        }
    }
}
