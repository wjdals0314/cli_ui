# ClaudeDeck

Claude Code CLI로 선택한 소스 파일을 검토하고 승인 후 수정하는 macOS용 SwiftUI 앱입니다. Claude Console, OpenRouter, OpenAI 중 하나를 선택할 수 있습니다. 프로젝트별로 질문과 답변을 저장하고 원하는 대화의 세션을 이어갑니다. 개인이 만든 독립 프로젝트입니다.

![두 대화를 만든 뒤 첫 번째 예제 세션을 다시 연 모습](Docs/chat.png)

## 시작하기

**앱으로 실행** — 로컬에서 만든 `ClaudeDeck.dmg`를 열고 `ClaudeDeck.app`을 응용 프로그램 폴더로 옮겨 실행하세요. 새로 설치할 도구는 첫 실행 때 각각 확인합니다. DMG에 Homebrew나 Claude Code가 포함되지는 않습니다.


**소스에서 실행** — macOS 14 이상과 Swift 5.9 이상을 제공하는 Xcode 또는 Command Line Tools가 필요합니다. Homebrew를 새로 설치한다면 [공식 지원 조건](https://docs.brew.sh/Installation#macos-requirements)에 맞는 macOS 15 이상을 권장합니다.

```sh
git clone https://github.com/wjdals0314/cli_ui.git
cd cli_ui
swift run ClaudeDeck
```


## 실제 채팅 준비

![Homebrew와 Claude Code가 없는 경우의 시작 설정](Docs/setup.png)

1. **시작 설정**에서 설치 상태를 확인합니다. 공식 서명을 확인한 네이티브 Claude Code가 이미 있으면 Homebrew 없이도 사용할 수 있습니다.
2. 도구가 모두 없으면 **Homebrew → 설치 안내**에서 출처와 변경 사항, 실제 명령을 검토하세요. **승인하고 터미널에서 진행**을 누르면 [공식 Homebrew 설치기](https://brew.sh/)가 열립니다. 설치기가 안내하는 확인, 개발 도구 설치, macOS 인증은 직접 진행합니다. 앱은 암호를 받거나 관리자 권한을 자동 승인하지 않습니다.
3. 설치가 끝나면 **다시 확인**을 누르세요. Claude Code가 없으면 같은 절차로 [공식 캐스크](https://formulae.brew.sh/cask/claude-code)를 설치한 뒤 다시 확인합니다. 앱이 실행할 명령은 `brew install --cask claude-code`입니다. 설치 상태가 미리보기와 다르면 승인을 무효화합니다.
4. 설정 상단에서 사용할 공급자를 선택하세요. 세 공급자 모두 서명을 확인한 Claude Code CLI가 필요합니다.
5. 설정을 닫고 **프로젝트 선택 → 코드 첨부 → 질문 입력 → 보내기** 순서로 사용합니다. Enter로 전송하고 Shift+Enter로 줄을 바꿉니다. ⌘↩ 전송과 같은 폴더에서 새 대화(⌘N)도 지원합니다. 질문만 보낼 수도 있습니다. 전송 시 선택한 파일 전체와 질문이 공식 CLI를 통해 화면에 표시된 공급자로 전달됩니다. 답변이 끝나면 앱 안에 표시됩니다.

### OpenRouter로 연결하기

![모의 OpenRouter 설정 화면](Docs/openrouter.png)

1. **시작 설정 → OpenRouter**를 선택합니다. Claude 계정 로그인은 필요하지 않습니다. [OpenRouter에서 발급한 키](https://openrouter.ai/settings/keys)를 보안 입력란에 넣고 **연결**을 누르세요. 이미 저장한 키는 화면에 다시 표시하지 않습니다.
2. **키 저장됨**은 이 Mac의 Apple 키체인에 저장됐다는 의미입니다. 별도의 유료 시험 요청은 보내지 않습니다. 실제 키 유효성, 크레딧 및 모델 사용 권한은 첫 질문을 전송할 때 확인됩니다. OpenRouter 사용료가 발생할 수 있습니다.
3. 키를 바꾸려면 새 값을 입력하고 **키 교체**를 누르세요. **키 삭제**는 확인 후 이 앱의 키체인 항목만 지웁니다. OpenRouter에서 발급한 키 자체를 폐기하려면 발급 페이지를 사용하세요. 키 교체·삭제 시 새 대화가 열립니다.

[OpenRouter 공식 가이드](https://openrouter.ai/docs/cookbook/coding-agents/claude-code-integration)에 따라 기본값은 `anthropic/claude-sonnet-5[1m]`입니다. **시작 설정 → OpenRouter → OpenRouter 모델 ID**에서 [OpenRouter 모델 목록](https://openrouter.ai/models)의 `제공자/모델` ID를 복사하고 **모델 저장**을 누르면, 선택한 모델로 새 대화를 시작합니다. 기존 대화의 모델은 바뀌지 않습니다. 저장 시에는 ID 형식만 검사하며 실제 호환성과 접근 권한은 첫 전송 결과로 확인할 수 있습니다. OpenRouter는 Anthropic이 직접 제공하는 경로에서만 Claude Code 호환성을 보장합니다. `/model`은 앱이 저장된 요청 모델 ID를 오프라인에서 보여주는 명령입니다. “너 무슨 모델이야?” 같은 일반 문장은 다른 메시지처럼 Claude Code CLI로 보내고 응답을 채팅에 표시합니다. 앱은 선택한 모델 ID를 CLI에 직접 넘기며, 답변에 쓰이는 세션 정보는 요청 모델을 뜻하고 실제 제공업체를 독립적으로 검증하는 값은 아닙니다. OpenRouter 내부의 추론 제공업체 선택과 장애 시 라우팅은 [OpenRouter의 설정](https://openrouter.ai/settings/privacy)에 따릅니다. 새 OpenRouter 대화는 Claude 기본 프롬프트 대신 앱의 읽기 전용 안내를 사용합니다. 기존 대화의 CLI 세션에는 처음 시작할 때의 프롬프트가 남을 수 있습니다. Anthropic만 사용해야 한다면 OpenRouter에서 해당 경로만 허용하세요.

- OpenRouter 요청을 보낼 때만 전용 키체인 항목의 값을 가져옵니다. 자식 프로세스 환경에 `ANTHROPIC_AUTH_TOKEN`을 전달하고 `ANTHROPIC_API_KEY`는 명시적으로 비웁니다. `ANTHROPIC_BASE_URL`은 `https://openrouter.ai/api`로 고정합니다. CLI가 `/v1/messages`를 붙여 직접 호출하며 별도 프록시는 필요하지 않습니다.
- 키는 셸 설정, CLI 인수, 설치 스크립트, 대화 기록에 넣지 않습니다. 키처럼 보이는 내용은 전송과 답변 저장 단계에서 차단합니다. 질문, 파일, 오류 보고서에 키를 붙여 넣지 마세요.
- 인증이나 요청이 실패해도 앱은 다른 계정이나 공급자로 자동 재전송하지 않습니다. 키와 크레딧, 모델 접근 권한을 확인하고 필요하면 **새 대화**에서 직접 다시 보내세요.

### Claude Console로 연결하기

**Claude Console → 인증 안내**를 검토하고 승인한 후 공식 CLI의 `claude auth login --console`과 브라우저 안내를 따르세요. 기존 Console 전용 프로필과 CLI 기본 모델을 사용하며 계정 상태는 조회하지 않습니다. 인증 후에도 인증 안내 버튼이 남습니다. Console 사용량에 따라 별도 API 비용이 발생할 수 있습니다. OpenRouter 사용을 위해 Console에서 로그아웃하거나 기존 인증 정보를 지울 필요가 없습니다.

### CLI 요구 사항

도구는 Homebrew 기본 위치인 `/opt/homebrew/bin`, `/usr/local/bin`과 Claude Code의 `~/.local/bin/claude`에서 확인합니다. 경로 별칭, 임의 래퍼, 서명을 확인할 수 없는 실행 파일은 지원하지 않습니다. 최신 [공식 네이티브 CLI](https://code.claude.com/docs/en/setup)를 사용하세요. `--restricted`는 2.1.248 이상에서 제공되며 다른 필수 옵션도 모두 지원해야 합니다. 실행이 실패하면 제한 옵션을 제거해 재시도하지 않습니다.

## 프로젝트 접근 범위

- 기본은 검토 모드입니다. **코드 수정**을 켜고 프로젝트 안의 기존 소스 파일 한 개를 첨부한 뒤 수정 내용을 보내면 원본과 변경안을 나란히 보여 줍니다. **이 파일에 적용**을 직접 눌러야 쓰기가 이루어집니다. 검토 중 바뀐 파일은 덮어쓰지 않습니다.
- 앱은 승인한 한 파일만 수정합니다. CLI에 쓰기나 셸 실행 권한을 주지 않으며, 전체 프로젝트 검색, 파일 생성·삭제, 자동 테스트 실행은 제공하지 않습니다.
- 사용자가 고른 UTF-8 소스 파일과 문서만 읽습니다. 한 번에 최대 5개, 파일당 64 KiB, 합계 128 KiB입니다. 허용 확장자와 차단 패턴은 [Selection.swift](Sources/DeckCore/Selection.swift)에 있습니다. 전송 전 폴더와 파일의 식별자, 경로, 변경 시각, 내용을 다시 확인합니다. 바뀐 파일은 다시 선택해야 합니다.
- 폴더 밖 경로, 심볼릭 링크, 여러 이름으로 연결된 파일, 숨김 파일, 주요 설정과 알려진 비밀 값 패턴을 차단합니다. 모든 비밀 값을 검출할 수는 없으니 질문과 첨부 파일을 직접 확인하세요.
- CLI는 대화별 전용 폴더에서 실행합니다. 환경 변수를 허용 목록으로 제한하고 전용 HOME과 프로필을 사용합니다. 프로젝트의 설정이나 셸 환경을 가져오지 않습니다. 질문과 파일은 실행 인자에 끼워 넣지 않고 JSON 표준 입력으로 전달합니다.
- [CLI 제한 옵션](https://code.claude.com/docs/en/cli-reference)을 함께 사용합니다. 안전 모드와 제한 모드, 빈 도구 목록, 빈 MCP 설정, 훅·플러그인·슬래시 명령 비활성화, 권한 요청 거부를 적용합니다. 알려진 관리형 설정 경로가 감지되면 실행을 중단합니다. 이 격리는 CLI 설정에 기반하며 macOS 전역 정책이나 독립된 가상 머신 수준의 격리를 보장하지 않습니다.

## OpenAI 연결

1. **시작 설정 → OpenAI**에서 OpenAI API 키를 붙여 넣고 **저장 및 준비**를 선택합니다.
2. 처음 한 번 앱 안에서 LiteLLM 설치를 승인합니다. Claude Code가 먼저 준비되어 있어야 합니다. 호환 Python이 없으면 Homebrew로 Python 3.12를 설치하고, PyPI에서 LiteLLM과 의존성을 받아 앱 전용 환경을 만듭니다. 별도의 터미널 명령은 필요하지 않습니다.
3. 프로젝트 폴더를 선택하고 채팅창의 보내기 버튼 왼쪽에서 **GPT-6.3 Astra, GPT-6.2 Sol(기본), GPT-6.1 Terra, GPT-6 Luna** 중 하나를 고릅니다. 선택한 모델은 다음 질문과 새 대화에 적용됩니다. 초안과 첨부를 유지하고 같은 CLI 세션을 재개합니다. 기존 답변에는 요청 당시 모델이 표시됩니다.
4. 모델 옆에서 추론 강도를 **Low, Medium, High, XHigh, Max** 중 하나로 설정합니다. Terra와 Luna에는 **Off**도 있습니다. 모델을 바꿀 때 지원되는 강도는 유지하고, 지원되지 않으면 **High (Default)**로 돌아갑니다. Claude Console과 OpenRouter도 기본값은 High이며, 공식 CLI의 `--effort`로 요청합니다. 실제 지원 여부와 API 요금은 모델과 공급자에 따릅니다.

키는 OpenRouter와 별도의 macOS 키체인 항목에 저장됩니다. Claude Code에는 매 요청마다 새로 만든 로컬 토큰만 전달합니다. LiteLLM이 이 Mac 안의 루프백에서 필요한 동안만 실행되며 OpenAI에 요청합니다. OpenAI에서 오류가 나도 다른 공급자로 다시 보내지 않습니다. 파일 수정은 모델이 아니라 앱의 확인 화면을 통해 적용합니다.

## 저장과 재개

- 세 공급자 모두 `/model`을 입력하면 앱에 설정된 요청 모델을 로컬에서 확인합니다. 첨부가 있어도 요청을 보내지 않고 첨부 선택을 유지합니다. Claude Console은 CLI 기본 모델로 표시됩니다.
- 최근 대화 오른쪽의 휴지통을 누르고 확인하면 해당 대화의 앱 기록이 삭제됩니다. 현재 대화를 삭제하면 같은 프로젝트에서 빈 대화로 돌아갑니다. CLI 자체 기록이나 다른 대화는 삭제하지 않습니다.

- 공급자는 **시작 설정**에서 변경합니다. 변경하면 같은 프로젝트에서 빈 세션을 시작합니다. **최근 대화**를 열어도 현재 공급자는 바뀌지 않습니다.
- 다른 공급자의 대화를 열면 기존 기록과 요청 당시 모델을 화면에 표시합니다. 예를 들어 OpenAI를 선택하고 OpenRouter 기록을 열면, 다음 질문은 OpenAI의 별도 대화에 저장됩니다. 기존 세션이나 질문·답변·첨부를 넘기지 않으며 새로 입력한 질문과 직접 첨부한 파일만 전송합니다. 원래 세션을 이어가려면 설정에서 원래 공급자를 선택한 뒤 해당 대화를 다시 여세요.
- Console의 기존 홈과 프로필은 유지하고 OpenRouter와 OpenAI는 앱 저장 폴더의 `OpenRouter/`와 `OpenAI/` 아래에 각각 별도 홈, 프로필, 임시 디렉터리와 세션을 둡니다. 앱 환경설정에는 선택한 공급자와 대화 식별자를 따로 저장합니다. 원래 v1 기록은 Console의 CLI 기본 모델로 복원합니다.

- 첫 요청에서 대화별 UUID를 로컬에 먼저 저장하고 `--session-id`로 실행합니다. 같은 공급자의 대화에서 추가 질문을 보내면 같은 폴더와 `--resume <UUID>`를 사용합니다. 응답의 세션 ID가 다르면 표시하지 않습니다.
- `~/Library/Application Support/ClaudeDeck/`에 기록과 CLI 전용 환경을 둡니다. `conversations.json`에는 공급자와 모델, 질문과 답변, 시각, 프로젝트 절대 경로와 식별자, 첨부 상대 경로를 평문으로 보관합니다. 별도 암호화는 제공하지 않습니다. 앱의 기록 파일에는 첨부 원문을 별도로 복사하지 않지만 답변이나 CLI의 자체 세션 기록에는 코드가 남을 수 있습니다.
- 같은 위치의 `Home`, `Profile`, `Temp`, 대화 UUID 폴더는 공식 CLI가 사용합니다. 승인한 설치 및 인증 명령은 `Setup`에 저장됩니다. 설정을 초기화하거나 세션 기록을 지우면 기존 대화를 계속할 수 없을 수 있습니다.
- 전송 전 기록을 저장할 수 없으면 질문과 첨부를 입력창에 유지하고 요청을 보내지 않습니다. 답변을 받은 뒤 저장에 실패하면 앱을 닫기 전에 **다시 저장**을 누르세요. 이 동작은 API에 요청을 다시 보내지 않습니다. 시작할 때 읽을 수 없는 기록은 덮어쓰지 않습니다.
- 응답 중에도 다른 대화나 새 대화를 열어 초안을 작성하고 파일을 첨부할 수 있습니다. 전송은 한 번에 하나만 가능하며, 진행 표시를 눌러 원래 대화로 돌아가 중지할 수 있습니다. 전송 전 새 대화는 다른 대화로 이동하면 **작성 중인 초안**으로 표시됩니다. 대화별 초안·첨부·미승인 수정안은 앱을 닫기 전까지만 메모리에 유지됩니다.
- 요청은 180초, CLI 출력은 4 MiB, 전체 앱 대화 기록은 32 MiB로 제한합니다. 요청을 중지하거나 응답에 실패하면 원래 대화의 입력창에 질문과 첨부를 복원합니다. 자동으로 재전송하지 않습니다. 이미 전송한 요청은 처리됐을 수 있습니다. 세션이 없거나 첫 요청이 실패하면 **새 대화**를 이용하세요. 다른 최근 세션으로 자동 연결하지 않습니다.

## 검증 및 로컬 패키징

```sh
swift build
swift run DeckChecks
swift run ClaudeDeck --check-demo
bash Scripts/package.sh
```

- `DeckChecks`는 외부 테스트 패키지가 필요 없는 실행형 테스트입니다. 일회용 파일과 모의 CLI로 경로·링크·민감 파일, 설치 순서와 승인 일치, 저장·복원, 세션 불일치, 큰 입력·출력, 시간 초과와 취소를 검사합니다.
- `--check-demo`는 앱 진입점에서 SwiftUI 화면과 모의 설정, 지연 응답 중 전환·중지, 초안·첨부·수정안 분리, OpenAI 모델·강도 변경과 세션 재개를 검사합니다. OpenRouter 기록을 열고 OpenAI로 전송할 때 CLI 인수와 입력 JSON에 이전 기록이 포함되지 않는지도 확인합니다. 설치 스크립트나 실제 Claude Code를 실행하지 않으며 실사용 키체인을 조회하지 않습니다.
- 별도 통합 검사는 `python3 Tests/litellm_integration.py <Claude 실행 파일> <LiteLLM 실행 파일> gpt-6.3-astra xhigh gpt-6.1-terra`로 실행합니다. 실제 CLI와 LiteLLM을 임시 프로필 및 로컬 모의 서버에 연결해 모델 변경 후 세션 ID와 요청 모델·강도를 확인합니다.
- 패키징은 빌드한 Mac의 아키텍처용 `dist/ClaudeDeck.app`과 `dist/ClaudeDeck.dmg`를 생성합니다. 이미지 체크섬을 확인한 뒤 읽기 전용으로 마운트해 내부 앱의 임시 서명, 실행 파일 일치 여부와 응용 프로그램 폴더 링크를 검사합니다. 기존 결과물이 있으면 `bash Scripts/package.sh --output-dir dist/next`처럼 비어 있는 다른 경로를 지정하세요. Developer ID 서명, Apple 공증, 자동 업데이트 및 공개 바이너리 배포는 제공하지 않습니다.
- 깨끗한 Mac에서의 설치, 관리자 인증, 브라우저 로그인, 실제 키체인 권한과 유료 API 응답은 모의 검증 범위에 포함되지 않습니다. 공개 배포 시에는 별도로 각 서비스와 CLI의 사용·배포 조건을 확인해야 합니다.

[공식 인증 안내](https://code.claude.com/docs/en/authentication) · [Claude Code 사용 조건](https://code.claude.com/docs/en/legal-and-compliance)
