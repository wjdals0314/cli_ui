# ClaudeDeck

Claude Code CLI로 선택한 소스 파일을 검토하는 macOS용 SwiftUI 앱입니다. 프로젝트별로 질문과 답변을 저장하고 원하는 대화의 세션을 이어갑니다. 개인이 만든 독립 프로젝트입니다.

![두 대화를 만든 뒤 첫 번째 예제 세션을 다시 연 모습](Docs/chat.png)

## 시작하기

**앱으로 실행** — 로컬에서 만든 `ClaudeDeck.dmg`를 열고 `ClaudeDeck.app`을 응용 프로그램 폴더로 옮겨 실행하세요. 새로 설치할 도구는 첫 실행 때 각각 확인합니다. DMG에 Homebrew나 Claude Code가 포함되지는 않습니다.

**설치나 결제 없이 체험** — 시작 설정에서 **오프라인 예제 열기**를 누르고 미리 첨부된 `Greeting.swift`와 질문을 전송하세요. 모의 응답과 두 번째 질문을 확인한 뒤 **예제 종료**로 돌아올 수 있습니다. 예제는 새 임시 폴더를 사용하고 실제 프로젝트와 대화 기록에 접근하지 않습니다. 예제에는 개인 정보를 입력하지 마세요.

**소스에서 실행** — macOS 14 이상과 Swift 5.9 이상을 제공하는 Xcode 또는 Command Line Tools가 필요합니다. Homebrew를 새로 설치한다면 [공식 지원 조건](https://docs.brew.sh/Installation#macos-requirements)에 맞는 macOS 15 이상을 권장합니다. 현재 구현은 작업 브랜치에 있습니다.

```sh
git clone --branch feat/claude-deck https://github.com/wjdals0314/cli_ui.git
cd cli_ui
swift run ClaudeDeck
```

처음부터 오프라인 예제로만 실행하려면 `swift run ClaudeDeck --demo`를 사용하세요. 이 모드에서는 설치와 인증을 실행할 수 없습니다.

## 실제 채팅 준비

![Homebrew와 Claude Code가 없는 경우의 시작 설정](Docs/setup.png)

1. **시작 설정**에서 설치 상태를 확인합니다. 공식 서명을 확인한 네이티브 Claude Code가 이미 있으면 Homebrew 없이도 사용할 수 있습니다.
2. 도구가 모두 없으면 **Homebrew → 설치 안내**에서 출처와 변경 사항, 실제 명령을 검토하세요. **승인하고 터미널에서 진행**을 누르면 [공식 Homebrew 설치기](https://brew.sh/)가 열립니다. 설치기가 안내하는 확인, 개발 도구 설치, macOS 인증은 직접 진행합니다. 앱은 암호를 받거나 관리자 권한을 자동 승인하지 않습니다.
3. 설치가 끝나면 **다시 확인**을 누르세요. Claude Code가 없으면 같은 절차로 [공식 캐스크](https://formulae.brew.sh/cask/claude-code)를 설치한 뒤 다시 확인합니다. 앱이 실행할 명령은 `brew install --cask claude-code`입니다. 설치 상태가 미리보기와 다르면 승인을 무효화합니다.
4. **Claude Console → 인증 안내**를 검토하고 승인한 후 공식 CLI의 `claude auth login --console`과 브라우저 안내를 따르세요. 앱 전용 프로필을 사용합니다. 앱은 기존 개인 설정, 키, 계정 상태를 조회하지 않으므로 인증 후에도 인증 안내 버튼이 남습니다. **실제 질문은 Console 사용량에 따라 별도 API 비용이 발생할 수 있습니다.** Claude.ai 개인 구독 로그인을 앱에 연결하지 않습니다.
5. 설정을 닫고 **프로젝트 선택 → 코드 첨부 → 질문 입력 → 보내기** 순서로 사용합니다. 전송 단축키는 ⌘↩, 같은 폴더에서 새 대화는 ⌘N입니다. 질문만 보낼 수도 있습니다. 전송하면 선택한 파일 전체와 질문이 공식 CLI를 통해 Anthropic으로 전달됩니다. 답변이 끝나면 앱 안에 표시됩니다.

도구는 Homebrew 기본 위치인 `/opt/homebrew/bin`, `/usr/local/bin`과 Claude Code의 `~/.local/bin/claude`에서 확인합니다. 경로 별칭, 임의 래퍼, 서명을 확인할 수 없는 실행 파일은 지원하지 않습니다. 최신 [공식 네이티브 CLI](https://code.claude.com/docs/en/setup)를 사용하세요. `--restricted`는 2.1.248 이상에서 제공되며 다른 필수 옵션도 모두 지원해야 합니다. 실행이 실패하면 제한 옵션을 제거해 재시도하지 않습니다.

## 프로젝트 접근 범위

- v1은 **읽기 전용**입니다. 폴더 선택은 첨부 범위만 정합니다. 전체 프로젝트를 검색하지 않고, 파일 작성·수정·삭제, 패치 적용, 셸 실행과 명령 승인은 제공하지 않습니다. 모델이 출력한 명령과 코드는 텍스트로만 표시합니다.
- 사용자가 고른 UTF-8 소스 파일과 문서만 읽습니다. 한 번에 최대 5개, 파일당 64 KiB, 합계 128 KiB입니다. 허용 확장자와 차단 패턴은 [Selection.swift](Sources/DeckCore/Selection.swift)에 있습니다. 전송 전 폴더와 파일의 식별자, 경로, 변경 시각, 내용을 다시 확인합니다. 바뀐 파일은 다시 선택해야 합니다.
- 폴더 밖 경로, 심볼릭 링크, 여러 이름으로 연결된 파일, 숨김 파일, 주요 설정과 알려진 비밀 값 패턴을 차단합니다. 모든 비밀 값을 검출할 수는 없으니 질문과 첨부 파일을 직접 확인하세요.
- CLI는 대화별 전용 폴더에서 실행합니다. 환경 변수를 허용 목록으로 제한하고 전용 HOME과 프로필을 사용합니다. 프로젝트의 설정이나 셸 환경을 가져오지 않습니다. 질문과 파일은 실행 인자에 끼워 넣지 않고 JSON 표준 입력으로 전달합니다.
- [CLI 제한 옵션](https://code.claude.com/docs/en/cli-reference)을 함께 사용합니다. 안전 모드와 제한 모드, 빈 도구 목록, 빈 MCP 설정, 훅·플러그인·슬래시 명령 비활성화, 권한 요청 거부를 적용합니다. 알려진 관리형 설정 경로가 감지되면 실행을 중단합니다. 이 격리는 CLI 설정에 기반하며 macOS 전역 정책이나 독립된 가상 머신 수준의 격리를 보장하지 않습니다.

## 저장과 재개

- 첫 요청에서 대화별 UUID를 생성해 로컬에 먼저 저장하고 `--session-id`로 실행합니다. **최근 대화**에서 선택한 뒤 추가 질문을 보내면 같은 폴더와 `--resume <UUID>`를 사용합니다. 응답의 세션 ID가 다르면 표시하지 않습니다.
- `~/Library/Application Support/ClaudeDeck/`에 기록과 CLI 전용 환경을 둡니다. `conversations.json`에는 질문과 답변, 시각, 프로젝트 절대 경로와 식별자, 첨부 상대 경로를 평문으로 보관합니다. 별도 암호화는 제공하지 않습니다. 앱의 기록 파일에는 첨부 원문을 별도로 복사하지 않지만 답변이나 CLI의 자체 세션 기록에는 코드가 남을 수 있습니다.
- 같은 위치의 `Home`, `Profile`, `Temp`, 대화 UUID 폴더는 공식 CLI가 사용합니다. 승인한 설치 및 인증 명령은 `Setup`에 저장됩니다. 설정을 초기화하거나 세션 기록을 지우면 기존 대화를 계속할 수 없을 수 있습니다.
- 요청은 180초, CLI 출력은 4 MiB, 전체 앱 대화 기록은 32 MiB로 제한합니다. 사용자가 중지해도 이미 전송한 요청이 처리됐을 수 있습니다. 세션이 없거나 첫 요청이 실패하면 **새 대화**를 이용하세요. 다른 최근 세션으로 자동 연결하지 않습니다.

## 검증 및 로컬 패키징

```sh
swift build
swift run DeckChecks
swift run ClaudeDeck --check-demo
bash Scripts/package.sh
```

- `DeckChecks`는 외부 테스트 패키지가 필요 없는 실행형 테스트입니다. 일회용 파일과 모의 CLI로 경로·링크·민감 파일, 설치 순서와 승인 일치, 저장·복원, 세션 불일치, 큰 입력·출력, 시간 초과와 취소를 검사합니다.
- `--check-demo`는 앱 실행 파일에서 설치 미리보기와 취소를 검사하고 모의 대화 두 개를 만든 뒤 첫 번째 대화를 복원합니다. SwiftUI 화면도 렌더링합니다. 설치 스크립트나 실제 Claude Code를 실행하지 않습니다.
- 패키징은 빌드한 Mac의 아키텍처용 `dist/ClaudeDeck.app`과 `dist/ClaudeDeck.dmg`를 생성하고 로컬 임시 서명과 디스크 이미지를 검사합니다. 기존 결과물이 있으면 `bash Scripts/package.sh --output-dir dist/next`처럼 비어 있는 다른 경로를 지정하세요. Developer ID 서명, Apple 공증, 자동 업데이트 및 공개 바이너리 배포는 제공하지 않습니다.
- 깨끗한 Mac에서의 설치, 관리자 인증, 브라우저 로그인과 실제 유료 응답은 모의 검증 범위에 포함되지 않습니다. OpenAI, OpenRouter, LiteLLM 연동도 v1 범위에 포함되지 않습니다.

[공식 인증 안내](https://code.claude.com/docs/en/authentication) · [Claude Code 사용 조건](https://code.claude.com/docs/en/legal-and-compliance)
