import Foundation
import Darwin

public enum ProcessFailure: LocalizedError {
    case launch, timeout, failed, oversized

    public var errorDescription: String? {
        switch self {
        case .launch: return "공식 CLI를 시작하지 못했어요. 설치 상태를 다시 확인해 주세요."
        case .timeout: return "응답 제한 시간을 넘겨 CLI를 중지했어요."
        case .failed: return "CLI가 요청을 완료하지 못했어요. 최신 버전, Console 인증과 세션 상태를 확인해 주세요."
        case .oversized: return "CLI 출력이 너무 커서 중지했어요."
        }
    }
}

private final class Cancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.withLock { cancelled = true } }
    var requested: Bool { lock.withLock { cancelled } }
}

public struct ProcessRunner: Sendable {
    public init() {}

    public func run(executable: URL, arguments: [String], environment: [String: String], directory: URL,
                    input: Data, timeout: TimeInterval) async throws -> Data {
        let cancellation = Cancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result {
                        if cancellation.requested { throw CancellationError() }
                        let child = Process()
                        child.executableURL = executable
                        child.arguments = arguments
                        child.environment = environment
                        child.currentDirectoryURL = directory
                        return try communicate(child, input: input, timeout: timeout, cancellation: cancellation)
                    })
                }
            }
        } onCancel: { cancellation.cancel() }
    }

    // Drain and write concurrently, with neither side able to fill a pipe and block the other.
    private func communicate(_ child: Process, input: Data, timeout: TimeInterval,
                             cancellation: Cancellation) throws -> Data {
        let stdin = Pipe(), stdout = Pipe()
        child.standardInput = stdin
        child.standardOutput = stdout
        child.standardError = FileHandle.nullDevice
        let writer = stdin.fileHandleForWriting, reader = stdout.fileHandleForReading
        let w = writer.fileDescriptor, r = reader.fileDescriptor
        defer { try? writer.close(); try? reader.close() }
        guard fcntl(w, F_SETFL, O_NONBLOCK) != -1, fcntl(r, F_SETFL, O_NONBLOCK) != -1,
              fcntl(w, F_SETNOSIGPIPE, 1) != -1 else { throw ProcessFailure.launch }
        do { try child.run() } catch { throw ProcessFailure.launch }
        defer {
            if child.isRunning {
                child.terminate()
                for _ in 0..<20 where child.isRunning { usleep(10_000) }
                if child.isRunning { kill(child.processIdentifier, SIGKILL) }
            }
            child.waitUntilExit()
        }
        let deadline = DispatchTime.now() + timeout
        var sent = 0, output = Data(), buffer = [UInt8](repeating: 0, count: 32_768)
        var closed = false, eof = false
        while !eof || child.isRunning {
            if cancellation.requested { throw CancellationError() }
            guard DispatchTime.now() < deadline else { throw ProcessFailure.timeout }
            var progressed = false
            if !closed {
                if sent < input.count {
                    let size = input.withUnsafeBytes { bytes in
                        Darwin.write(w, bytes.baseAddress!.advanced(by: sent), min(16_384, bytes.count - sent))
                    }
                    if size > 0 { sent += size; progressed = true }
                    else if size < 0 && errno != EAGAIN && errno != EINTR { throw ProcessFailure.failed }
                }
                if sent == input.count { try? writer.close(); closed = true }
            }
            if !eof {
                let count = Darwin.read(r, &buffer, buffer.count)
                if count > 0 {
                    guard output.count + count <= 4 * 1024 * 1024 else { throw ProcessFailure.oversized }
                    output.append(contentsOf: buffer.prefix(count))
                    progressed = true
                } else if count == 0 { eof = true }
                else if errno != EAGAIN && errno != EINTR { throw ProcessFailure.failed }
            }
            if !progressed { usleep(10_000) }
        }
        guard child.terminationStatus == 0, sent == input.count else { throw ProcessFailure.failed }
        return output
    }
}
