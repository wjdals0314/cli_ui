"""Local smoke test: python3 Tests/litellm_integration.py CLAUDE LITELLM [MODEL EFFORT [RESUME_MODEL]]."""
import json
import re
import socket
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request
import uuid
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path

MODEL = sys.argv[3] if len(sys.argv) > 3 else "gpt-5-mini"
EFFORT = sys.argv[4] if len(sys.argv) > 4 else None
ANSWER = "로컬 OpenAI 모의 응답"
CALLS = []

class Upstream(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_POST(self):
        data = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        CALLS.append((self.path, data.get("model"), self.headers.get("Authorization"),
                      (data.get("reasoning") or {}).get("effort")))
        if self.path != "/v1/responses" or self.headers.get("Authorization") != "Bearer fixture-openai-key":
            self.send_error(400)
            return
        part = {"type": "output_text", "text": ANSWER, "annotations": []}
        item = {"id": "msg_fixture", "type": "message", "status": "completed", "role": "assistant", "content": [part]}
        response = {"id": "resp_fixture", "object": "response", "created_at": 1, "model": MODEL,
                    "status": "completed", "output": [item], "parallel_tool_calls": False,
                    "tool_choice": "auto", "tools": [],
                    "usage": {"input_tokens": 10, "output_tokens": 8, "total_tokens": 18,
                              "input_tokens_details": {"cached_tokens": 0},
                              "output_tokens_details": {"reasoning_tokens": 0}}}
        common = {"item_id": "msg_fixture", "output_index": 0, "content_index": 0}
        events = [
            ("response.created", {"response": dict(response, status="in_progress", output=[], usage=None)}),
            ("response.output_item.added", {"output_index": 0, "item": dict(item, status="in_progress", content=[])}),
            ("response.content_part.added", dict(common, part=dict(part, text=""))),
            ("response.output_text.delta", dict(common, delta=ANSWER, logprobs=[])),
            ("response.output_text.done", dict(common, text=ANSWER, logprobs=[])),
            ("response.content_part.done", dict(common, part=part)),
            ("response.output_item.done", {"output_index": 0, "item": item}),
            ("response.completed", {"response": response}),
        ]
        body = "".join(
            f"event: {event}\ndata: " + json.dumps(dict(payload, type=event, sequence_number=n)) + "\n\n"
            for n, (event, payload) in enumerate(events)
        ).encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

def run(cli, litellm, root, resume=None):
    session = resume or str(uuid.uuid4())
    with HTTPServer(("127.0.0.1", 0), Upstream) as mock:
        threading.Thread(target=mock.serve_forever, daemon=True).start()
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        base = f"http://127.0.0.1:{port}"
        token = "sk-fixture-" + uuid.uuid4().hex
        clean = {"PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": root, "TMPDIR": root + "/",
                 "CLAUDE_CONFIG_DIR": root + "/Profile", "LANG": "en_US.UTF-8"}
        config = {"model_list": [{"model_name": MODEL, "litellm_params": {
            "model": "openai/" + MODEL, "api_key": "os.environ/OPENAI_API_KEY",
            "api_base": f"http://127.0.0.1:{mock.server_port}/v1", "num_retries": 0}}],
            "general_settings": {"master_key": "os.environ/DECK_LITELLM_TOKEN", "disable_spend_logs": True,
                                 "disable_error_logs": True, "disable_reset_budget": True},
            "litellm_settings": {"drop_params": True, "telemetry": False, "num_retries": 0, "set_verbose": False}}
        if EFFORT:
            source = (Path(__file__).resolve().parents[1] / "Sources/DeckCore/LiteLLM.swift").read_text()
            hook = re.search(r'reasoningHook = #"""\n(.*?)\n"""#', source, re.S).group(1)
            (Path(root) / "deck_reasoning.py").write_text(hook)
            levels = ["low", "medium", "high", "xhigh", "max"]
            allows_none = MODEL in ("gpt-6.1-terra", "gpt-6-luna")
            config["model_list"][0]["model_info"] = {
                "mode": "responses", "supports_reasoning": True, "supports_function_calling": True,
                "reasoning_effort_levels": (["none"] if allows_none else []) + levels,
                "supports_none_reasoning_effort": allows_none,
                **{f"supports_{level}_reasoning_effort": True for level in levels},
            }
            config["model_list"][0]["litellm_params"]["reasoning_effort"] = EFFORT
            config["litellm_settings"]["callbacks"] = ["deck_reasoning.handler"]
            clean["DECK_REASONING_EFFORT"] = EFFORT
        path = Path(root) / "proxy.yaml"
        path.write_text(json.dumps(config))
        with open(Path(root) / "proxy.log", "w+") as log:
            server = subprocess.Popen([litellm, "--config", str(path), "--host", "127.0.0.1", "--port", str(port),
                                       "--num_workers", "1"], cwd=root, stdout=log, stderr=log,
                                      env=dict(clean, OPENAI_API_KEY="fixture-openai-key", DECK_LITELLM_TOKEN=token,
                                               LITELLM_LOCAL_MODEL_COST_MAP="True", LITELLM_LOG="ERROR", UI_DISABLED="True"))
            try:
                req = urllib.request.Request(base + "/v1/models", headers={"Authorization": "Bearer " + token})
                for _ in range(100):
                    assert server.poll() is None, "LiteLLM exited before becoming ready"
                    try:
                        with urllib.request.urlopen(req, timeout=1) as res:
                            if MODEL in [m["id"] for m in json.load(res)["data"]]:
                                break
                    except OSError:
                        time.sleep(.2)
                else:
                    raise AssertionError("LiteLLM readiness timed out")
                try:
                    urllib.request.urlopen(base + "/v1/models", timeout=2)
                    raise AssertionError("LiteLLM accepted an unauthorized request")
                except urllib.error.HTTPError as err:
                    assert err.code in (401, 403)
                env = dict(clean, ANTHROPIC_BASE_URL=base, ANTHROPIC_AUTH_TOKEN=token, ANTHROPIC_API_KEY="",
                           DISABLE_TELEMETRY="1", CLAUDE_CODE_PROVIDER_MANAGED_BY_HOST="1",
                           CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC="1", CLAUDE_CODE_DISABLE_NONSTREAMING_FALLBACK="1")
                env.update({"ANTHROPIC_DEFAULT_" + role + "_MODEL": MODEL for role in ("SONNET", "OPUS", "HAIKU")})
                env["CLAUDE_CODE_SUBAGENT_MODEL"] = MODEL
                args = ["-p", "--output-format", "json", "--input-format", "text", "--safe-mode", "--restricted",
                        "--disable-slash-commands", "--permission-mode", "dontAsk", "--permission-prompts", "none",
                        "--tools", "", "--disallowedTools", "mcp__*", "--no-chrome", "--strict-mcp-config",
                        "--mcp-config", '{"mcpServers":{}}', "--setting-sources", "", "--settings",
                        '{"disableAllHooks":true,"enabledPlugins":{},"autoMemoryEnabled":false}',
                        "--system-prompt", "You are a read-only coding assistant.",
                        "--model", MODEL, "--resume" if resume else "--session-id", session]
                result = subprocess.run([cli, *args], env=env, cwd=root, encoding="utf-8", capture_output=True,
                                        input=json.dumps({"question": "안녕하세요", "files": []}), timeout=45)
                assert result.returncode == 0, result.stdout[-1400:]
                reply = json.loads(result.stdout)
                assert reply["result"] == ANSWER and reply["session_id"] == session, result.stdout[-1400:]
                assert any(
                    call[:3] == ("/v1/responses", MODEL, "Bearer fixture-openai-key")
                    and (not EFFORT or call[3] == EFFORT) for call in CALLS
                ), CALLS
                print(f"PASS: Claude Code → LiteLLM → mock Responses SSE ({MODEL}, {EFFORT})")
                return session
            except BaseException:
                log.flush()
                log.seek(0)
                print(log.read()[-6000:])
                raise
            finally:
                if server.poll() is None:
                    server.terminate()
                try:
                    server.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    server.kill()
                    server.wait()

if __name__ == "__main__":
    binaries = [str(Path(p).expanduser().absolute()) for p in sys.argv[1:3]]
    with tempfile.TemporaryDirectory(prefix="deck-proxy-test-") as root:
        session = run(*binaries, root)
        if len(sys.argv) > 5:
            MODEL = sys.argv[5]
            CALLS.clear()
            run(*binaries, root, resume=session)
