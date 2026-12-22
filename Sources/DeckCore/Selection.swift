import Darwin
import Foundation

private enum SelectionError: LocalizedError {
    case unsafe, changed, size

    var errorDescription: String? {
        switch self {
        case .unsafe: return "프로젝트 안의 일반 UTF-8 소스 파일만 첨부할 수 있어요. 링크, 설정 파일과 민감한 내용은 제외해 주세요."
        case .changed: return "프로젝트나 첨부 파일이 바뀌었어요. 다시 선택해 주세요."
        case .size: return "파일은 최대 5개, 개별 64KiB, 합계 128KiB까지 첨부할 수 있어요."
        }
    }
}

private struct FileID: Codable, Equatable, Sendable {
    let device: dev_t
    let inode: ino_t

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
    }
}

private func metadata(_ fd: Int32) throws -> stat {
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_flags & UInt32(UF_HIDDEN) == 0 else { throw SelectionError.unsafe }
    return info
}

/// The project identifies the selection boundary. It is never a CLI working directory.
public struct ProjectFolder: Codable, Equatable, Sendable {
    public let url: URL
    private let identity: FileID

    public init(url: URL) throws {
        let path = try Self.localPath(url)
        self.url = URL(fileURLWithPath: path, isDirectory: true)
        self.identity = try Self.openRoot(path) { FileID(try metadata($0)) }
    }

    public func validate() throws {
        try withRoot { _ in () }
    }

    public func select(_ urls: [URL]) throws -> [Attachment] {
        guard (1...5).contains(urls.count) else { throw SelectionError.size }
        let prefix = url.path + "/"
        var files: [Attachment] = []
        var bytes = 0
        for candidate in urls {
            let path = try Self.localPath(candidate)
            guard path.utf8.starts(with: prefix.utf8) else { throw SelectionError.unsafe }
            let relative = String(decoding: path.utf8.dropFirst(prefix.utf8.count), as: UTF8.self)
            let file = try read(relative)
            guard !files.contains(where: { $0.fileID == file.fileID }) else { throw SelectionError.unsafe }
            bytes += file.text.utf8.count
            guard bytes <= 128 * 1024 else { throw SelectionError.size }
            files.append(file)
        }
        return files
    }

    private static func localPath(_ url: URL) throws -> String {
        let path = url.path
        guard url.isFileURL, (url.host ?? "").isEmpty, url.query == nil, url.fragment == nil,
              !url.path(percentEncoded: true).lowercased().contains("%2f"),
              path.hasPrefix("/"), path != "/", !path.utf8.contains(0),
              !path.split(separator: "/").contains(where: { $0.hasPrefix(".") })
        else { throw SelectionError.unsafe }
        // Map only the fixed macOS temporary aliases. Never resolve arbitrary symlinks.
        return path.hasPrefix("/tmp/") || path.hasPrefix("/var/") ? "/private" + path : path
    }

    private static func openRoot<T>(_ path: String, _ body: (Int32) throws -> T) throws -> T {
        guard let name = path.split(separator: "/").last else { throw SelectionError.unsafe }
        try SelectionPolicy.checkName(String(name))
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw SelectionError.unsafe }
        defer { close(fd) }
        return try body(fd)
    }

    private func withRoot<T>(_ body: (Int32) throws -> T) throws -> T {
        try Self.openRoot(Self.localPath(url)) { fd in
            guard FileID(try metadata(fd)) == identity else { throw SelectionError.changed }
            return try body(fd)
        }
    }

    // Pin each parent and open a single name at a time, never following a link.
    fileprivate func read(_ path: String) throws -> Attachment {
        let parts = path.components(separatedBy: "/")
        try parts.forEach(SelectionPolicy.checkName)
        guard let name = parts.last, SelectionPolicy.types.contains((name as NSString).pathExtension.lowercased())
        else { throw SelectionError.unsafe }
        return try withRoot { root in
            var parent = root
            defer { if parent != root { close(parent) } }
            for part in parts.dropLast() {
                let next = openat(parent, part, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard next >= 0 else { throw SelectionError.unsafe }
                if parent != root { close(parent) }
                parent = next
                _ = try metadata(parent)
            }
            let fd = openat(parent, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { throw SelectionError.unsafe }
            defer { close(fd) }
            return try Attachment(path: path, root: identity, fd: fd)
        }
    }
}

public struct Attachment: Identifiable, Sendable {
    public let id = UUID()
    public let path: String
    public let text: String
    private let root: FileID
    fileprivate let fileID: FileID
    private let changedSeconds: Int
    private let changedNanos: Int

    fileprivate init(path: String, root: FileID, fd: Int32) throws {
        let stat = try metadata(fd)
        guard (stat.st_mode & S_IFMT) == S_IFREG, stat.st_nlink == 1 else { throw SelectionError.unsafe }
        guard stat.st_size <= 64 * 1024 else { throw SelectionError.size }
        self.path = path
        self.root = root
        fileID = FileID(stat)
        changedSeconds = stat.st_ctimespec.tv_sec
        changedNanos = stat.st_ctimespec.tv_nsec
        let reader = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        let data = try reader.read(upToCount: 64 * 1024 + 1) ?? Data()
        guard let text = String(data: data, encoding: .utf8), data.elementsEqual(text.utf8),
              text.rangeOfCharacter(from: SelectionPolicy.controls) == nil,
              text.range(of: SelectionPolicy.secrets, options: .regularExpression) == nil
        else { throw SelectionError.unsafe }
        let after = try metadata(fd)
        guard data.count == stat.st_size, after.st_size == stat.st_size, after.st_nlink == 1,
              after.st_ctimespec.tv_sec == changedSeconds, after.st_ctimespec.tv_nsec == changedNanos
        else { throw SelectionError.changed }
        self.text = text
    }

    public func validate(in folder: ProjectFolder) throws {
        let current = try folder.read(path)
        guard current.root == root, current.fileID == fileID, current.changedSeconds == changedSeconds,
              current.changedNanos == changedNanos, current.text.utf8.elementsEqual(text.utf8)
        else { throw SelectionError.changed }
    }
}

private enum SelectionPolicy {
    static let types: Set<String> = [
        "swift", "m", "mm", "h", "c", "cpp", "cc", "hpp", "cs", "go", "rs", "java", "kt", "kts",
        "dart", "py", "rb", "php", "js", "jsx", "mjs", "cjs", "ts", "tsx", "vue", "svelte",
        "html", "css", "scss", "sql", "md", "mdx", "txt"
    ]
    static let controls = CharacterSet.controlCharacters.subtracting(CharacterSet(charactersIn: "\n\r\t"))
    static let secrets = "(?im)" + [
        #"-----BEGIN [^\r\n-]*PRIVATE KEY-----"#,
        #"(?:sk-|github_pat_|gh[pousr]_|xox[baprs]-)[a-z0-9_-]{16,}|(?:AKIA|ASIA)[A-Z0-9]{16}"#,
        #"(?:api[_-]?key|access[_-]?key|secret|password|passwd|token)["']?[ \t]*[:=][ \t]*["'][^"'\r\n]+["']"#,
        #"^[ \t]*(?:export[ \t]+)?[\w.-]*(?:api[_-]?key|access[_-]?key|secret|password|token|passwd)[ \t]*[:=][ \t]*[^\s#]+"#,
        #"authorization[ \t]*:[ \t]*(?:bearer|basic)[ \t]+\S+|\b[a-z]{2,24}://[^\s/:]+:[^@\s]+@"#
    ].joined(separator: "|")
    private static let blocked = [
        #"secret|credential|password|passwd|private[._ -]?key|api[._ -]?key|access[._ -]?key|auth[._ -]?token"#,
        #"(?:^|[._ -])(?:config|settings|tokens?|keys?|env|id_rsa|id_ed25519|id_ecdsa|pem|keystore|netrc)(?:[._ -]|$)"#,
        #"^(?:node_modules|build|dist|target|vendor|deriveddata|claude\.md|agents\.md|hooks|mcp|keychains)$"#
    ].joined(separator: "|")

    static func checkName(_ value: String) throws {
        let name = value.precomposedStringWithCompatibilityMapping.lowercased()
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains("\\"), !name.contains(":"),
              name.rangeOfCharacter(from: .controlCharacters) == nil,
              name.range(of: blocked, options: .regularExpression) == nil else { throw SelectionError.unsafe }
    }
}
