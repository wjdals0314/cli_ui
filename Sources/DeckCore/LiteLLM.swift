import Darwin
import Foundation

public struct LiteLLMRuntime: Sendable {
    public static let version = "1.114.2"
    let paths: DeckPaths
    private var name: String { "LiteLLM-" + Self.version }

    public init(paths: DeckPaths) { self.paths = paths }

    private var root: URL { paths.root.appendingPathComponent(name, isDirectory: true) }
    private var python: URL { root.appendingPathComponent("venv/bin/python") }
    private var proxy: URL { root.appendingPathComponent("venv/bin/litellm") }

    public var installed: Bool {
        FileManager.default.isExecutableFile(atPath: python.path)
            && FileManager.default.isExecutableFile(atPath: proxy.path)
            && FileManager.default.fileExists(atPath: root.appendingPathComponent("ready").path)
    }

    public var hasLocalPython: Bool { Self.frameworkPython != nil }

    // Only known installer paths; don't launch an executable supplied by PATH or a project.
    private static var frameworkPython: URL? {
        ["3.12", "3.11"].map {
            URL(fileURLWithPath: "/Library/Frameworks/Python.framework/Versions/\($0)/bin/python\($0)")
        }.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    public func install(using installation: Installation) async throws {
        guard !installed else { return }
        _ = try installation.executable()
        let brew = installation.brew.flatMap {
            ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].contains($0.path) ? $0 : nil
        }
        let brewPython = brew?.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("opt/python@3.12/bin/python3.12")
        let existing = brewPython.flatMap { FileManager.default.isExecutableFile(atPath: $0.path) ? $0 : nil }
            ?? Self.frameworkPython
        guard let interpreter = existing ?? brewPython else { throw DeckError.liteLLMPrerequisite }
        let folder = try paths.directory(name)
        let runner = ProcessRunner()
        var env = try DeckPaths(root: folder).environment()
        env["PIP_CONFIG_FILE"] = "/dev/null"
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        env["HOMEBREW_NO_ANALYTICS"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        if existing == nil, let brew {
            var brewEnv = env
            brewEnv["HOME"] = FileManager.default.homeDirectoryForCurrentUser.path
            brewEnv["USER"] = NSUserName()
            _ = try await runner.run(executable: brew, arguments: ["install", "python@3.12"],
                                     environment: brewEnv, directory: folder, input: Data(), timeout: 900)
        }
        _ = try await runner.run(executable: interpreter, arguments: ["-I", "-m", "venv", folder.appendingPathComponent("venv").path],
                                 environment: env, directory: folder, input: Data(), timeout: 120)
        _ = try await runner.run(executable: python, arguments: ["-I", "-m", "pip", "--isolated", "install",
            "--quiet", "--no-input", "--only-binary=:all:", "--disable-pip-version-check", "--index-url",
            "https://pypi.org/simple", "litellm[proxy]==" + Self.version],
            environment: env, directory: folder, input: Data(), timeout: 600)
        let check = try await runner.run(executable: python, arguments: ["-I", "-c",
            "from importlib.metadata import version; import litellm.proxy.proxy_cli; print(version('litellm'))"],
            environment: env, directory: folder, input: Data(), timeout: 60)
        guard String(decoding: check, as: UTF8.self).split(whereSeparator: \.isNewline).last == Substring(Self.version),
              FileManager.default.isExecutableFile(atPath: proxy.path) else { throw DeckError.liteLLMInstall }
        try Data(Self.version.utf8).write(to: folder.appendingPathComponent("ready"), options: .atomic)
    }

    // The CLI's own effort takes priority over a deployment default. Normalize
    // its Messages request at the authenticated local gateway before translation.
    private static let reasoningHook = #"""
from os import environ
from litellm.integrations.custom_logger import CustomLogger

class DeckReasoning(CustomLogger):
    async def async_pre_call_hook(self, user_api_key_dict, cache, data, call_type):
        if call_type == "anthropic_messages":
            effort = environ["DECK_REASONING_EFFORT"]
            output = dict(data.get("output_config") or {})
            if effort == "none":
                data["thinking"] = {"type": "disabled"}
                output.pop("effort", None)
            else:
                data["thinking"] = {"type": "adaptive", "display": "omitted"}
                output["effort"] = effort
            data["output_config"] = output
        return data

handler = DeckReasoning()
"""#

    package func withGateway(model: String, reasoning: OpenAIReasoning? = nil, key: String,
                     run: (String, String) async throws -> String) async throws -> String {
        guard installed, OpenAIKey.acceptsModel(model) else { throw DeckError.liteLLMInstall }
        _ = try paths.directory(name)
        let runtime = DeckPaths(root: try paths.directory("OpenAI"))
        let work = DeckPaths(root: try runtime.directory("Gateway-" + UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: work.root) }
        var env = try work.environment()
        let token = "sk-" + UUID().uuidString + UUID().uuidString
        env["OPENAI_API_KEY"] = key
        env["DECK_LITELLM_TOKEN"] = token
        env["LITELLM_LOCAL_MODEL_COST_MAP"] = "True"
        env["LITELLM_LOG"] = "ERROR"
        env["UI_DISABLED"] = "True"
        // JSON is valid YAML. Secrets are passed in a fresh child environment, never in the config.
        var route: [String: Any] = [
            "model": "openai/" + model, "api_key": "os.environ/OPENAI_API_KEY",
            "api_base": "https://api.openai.com/v1", "num_retries": 0
        ]
        var gatewaySettings: [String: Any] = ["drop_params": true, "telemetry": false, "num_retries": 0,
                                              "set_verbose": false, "request_timeout": 145]
        var deployment: [String: Any] = ["model_name": model]
        if let reasoning {
            guard let preset = OpenAIModel.preset(model), preset.efforts.contains(reasoning)
            else { throw DeckError.invalidInput }
            deployment["model_info"] = [
                "mode": "responses", "supports_reasoning": true, "supports_function_calling": true,
                "reasoning_effort_levels": preset.efforts.map(\.rawValue),
                "supports_none_reasoning_effort": preset.allowsNone,
                "supports_low_reasoning_effort": true,
                "supports_medium_reasoning_effort": true,
                "supports_high_reasoning_effort": true,
                "supports_xhigh_reasoning_effort": true,
                "supports_max_reasoning_effort": true
            ]
            route["reasoning_effort"] = reasoning.rawValue
            env["DECK_REASONING_EFFORT"] = reasoning.rawValue
            try Data(Self.reasoningHook.utf8).write(to: work.root.appendingPathComponent("deck_reasoning.py"),
                                                    options: .withoutOverwriting)
            gatewaySettings["callbacks"] = ["deck_reasoning.handler"]
        }
        deployment["litellm_params"] = route
        let config: [String: Any] = [
            "model_list": [deployment],
            "general_settings": ["master_key": "os.environ/DECK_LITELLM_TOKEN", "disable_spend_logs": true,
                                  "disable_error_logs": true, "disable_reset_budget": true],
            "litellm_settings": gatewaySettings
        ]
        let configPath = work.root.appendingPathComponent("proxy.yaml")
        try JSONSerialization.data(withJSONObject: config).write(to: configPath, options: .withoutOverwriting)
        let port = try Self.loopbackPort()
        let base = "http://127.0.0.1:\(port)"
        let child = Process()
        child.executableURL = proxy
        child.arguments = ["--config", configPath.path, "--host", "127.0.0.1", "--port", String(port), "--num_workers", "1"]
        child.environment = env
        child.currentDirectoryURL = work.root
        child.standardInput = FileHandle.nullDevice
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        do { try child.run() } catch { throw DeckError.liteLLMStart }
        defer {
            if child.isRunning {
                child.terminate()
                for _ in 0..<30 where child.isRunning { usleep(10_000) }
                if child.isRunning { kill(child.processIdentifier, SIGKILL) }
            }
            child.waitUntilExit()
        }
        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.timeoutIntervalForRequest = 1
        sessionConfig.timeoutIntervalForResource = 1
        let session = URLSession(configuration: sessionConfig, delegate: NoGatewayRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: URL(string: base + "/v1/models")!)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        let deadline = DispatchTime.now() + 30
        while DispatchTime.now() < deadline && child.isRunning {
            try Task.checkCancellation()
            if let (data, response) = try? await session.data(for: request),
               (response as? HTTPURLResponse)?.statusCode == 200,
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let items = obj["data"] as? [[String: Any]],
               items.contains(where: { $0["id"] as? String == model }), child.isRunning {
                return try await run(base, token)
            }
            try await Task.sleep(nanoseconds: 150_000_000)
        }
        throw DeckError.liteLLMStart
    }

    private static func loopbackPort() throws -> UInt16 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw DeckError.liteLLMStart }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let status = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                guard bind(fd, $0, length) == 0 else { return Int32(-1) }
                return getsockname(fd, $0, &length)
            }
        }
        guard status == 0 else { throw DeckError.liteLLMStart }
        return UInt16(bigEndian: addr.sin_port)
    }
}

private final class NoGatewayRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
