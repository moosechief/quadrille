import Foundation

/// Takes requests from the helper the Claude app runs, over a socket only this user can open.
/// Each connection carries one line of JSON in, {"tool": …, "arguments": …}, and one line back.
final class Listener: @unchecked Sendable {
    typealias Handler = @MainActor (String, [String: Any]) -> ClaudeTools.Answer?

    static var standardPath: String {
        ProcessInfo.processInfo.environment["QUADRILLE_SOCKET"]  // for trying out a second copy
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Quadrille/claude.sock").path
    }

    private let socket: Int32
    private let path: String
    private let handler: Handler
    private let source: DispatchSourceRead

    /// Nil if the socket can't be made, or another copy of Quadrille is already listening.
    init?(path: String, handler: @escaping Handler) {
        guard var address = sockaddr_un(path: path) else { return nil }
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        func with(_ call: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
            withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { call($0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        }
        let probe = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        let taken = with { connect(probe, $0, $1) } == 0
        close(probe)
        guard !taken else { return nil }
        unlink(path)  // left behind by a copy that is gone
        let s = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return nil }
        guard with({ bind(s, $0, $1) }) == 0, chmod(path, 0o600) == 0, listen(s, 8) == 0 else { close(s); return nil }
        (self.socket, self.path, self.handler) = (s, path, handler)
        source = DispatchSource.makeReadSource(fileDescriptor: s, queue: .global())
        source.setEventHandler { [weak self] in
            let c = accept(s, nil, nil)
            guard c >= 0 else { return }
            DispatchQueue.global().async { if let self { self.serve(c) } else { close(c) } }
        }
        source.setCancelHandler { close(s) }
        source.resume()
    }

    deinit {
        source.cancel()
        unlink(path)
    }

    private func serve(_ c: Int32) {
        var on: Int32 = 1, wait = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65536)
        while data.last != 10, data.count < 1_000_000 {
            let n = read(c, &buffer, buffer.count)
            guard n > 0 else { break }
            data.append(contentsOf: buffer[..<n])
        }
        guard let request = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let tool = request["tool"] as? String else { close(c); return }
        ask(tool, request["arguments"] as? [String: Any] ?? [:], until: Date().addingTimeInterval(30)) { answer in
            DispatchQueue.global().async {
                let reply = ((try? JSONSerialization.data(withJSONObject: answer.json)) ?? Data()) + [10]
                reply.withUnsafeBytes { p in
                    var sent = 0
                    while sent < p.count {
                        let n = write(c, p.baseAddress! + sent, p.count - sent)
                        guard n > 0 else { break }
                        sent += n
                    }
                }
                close(c)
            }
        }
    }

    /// The handler returns nil while the person is in the middle of something; then this tries again shortly.
    private func ask(_ tool: String, _ arguments: [String: Any], until end: Date, _ done: @escaping (ClaudeTools.Answer) -> Void) {
        DispatchQueue.main.async {
            if let a = MainActor.assumeIsolated({ self.handler(tool, arguments) }) { return done(a) }
            guard Date() < end else { return done(.problem("The person is in the middle of drawing something. Try again in a moment.")) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.ask(tool, arguments, until: end, done) }
        }
    }
}

extension sockaddr_un {
    init?(path: String) {
        self.init()
        sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue: sun_path) else { return nil }
        withUnsafeMutableBytes(of: &sun_path) { $0.copyBytes(from: bytes) }
    }
}
