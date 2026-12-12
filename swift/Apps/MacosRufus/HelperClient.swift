#if os(macOS)
import Foundation
import RufusCore
import ServiceManagement

/// Talks to the privileged helper over XPC and registers it with SMAppService.
final class HelperClient {
    enum ClientError: Error, LocalizedError {
        case notConnected
        case registrationFailed(String)
        case remote(String)

        var errorDescription: String? {
            switch self {
            case .notConnected: return "Not connected to privileged helper."
            case .registrationFailed(let s): return s
            case .remote(let s): return s
            }
        }
    }

    func register() async throws {
        // SIGNING PLACEHOLDER — plist name must match the embedded LaunchDaemon.
        let service = SMAppService.daemon(plistName: SigningPlaceholders.helperLaunchDaemonPlistName)
        do {
            try service.register()
        } catch {
            throw ClientError.registrationFailed(
                "SMAppService.register failed: \(error.localizedDescription). "
                + "Expected \(SigningPlaceholders.helperLaunchDaemonPlistName) at "
                + "Contents/Library/LaunchDaemons/ (regenerate with xcodegen if missing). "
                + "Replace signing placeholders before distribution."
            )
        }
    }

    func flash(_ request: FlashRequest, onProgress: @escaping (ProgressEvent) -> Void) async throws {
        let connection = NSXPCConnection(machServiceName: SigningPlaceholders.xpcServiceName, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: RufusHelperXPCProtocol.self)
        connection.resume()
        defer { connection.invalidate() }

        let once = OnceResume()
        let rawProxy = connection.remoteObjectProxyWithErrorHandler { error in
            onProgress(.error(error.localizedDescription))
            once.fail(ClientError.remote(error.localizedDescription))
        }
        guard let proxy = rawProxy as? RufusHelperXPCProtocol else {
            throw ClientError.notConnected
        }

        let payload = try JSONEncoder().encode(request)
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            once.attach(cont)
            proxy.startFlash(requestJSON: payload) { ok, errorMessage in
                if ok {
                    once.resumeOK()
                } else {
                    once.fail(ClientError.remote(errorMessage ?? "Flash failed"))
                }
            }
        }
        // Helper replies as soon as work is accepted; poll progress until terminal stage.
        try await pollProgress(proxy: proxy, onProgress: onProgress)
    }

    private func pollProgress(proxy: RufusHelperXPCProtocol, onProgress: @escaping (ProgressEvent) -> Void) async throws {
        for _ in 0..<86_400 {
            let data: Data = try await withCheckedThrowingContinuation { cont in
                proxy.fetchProgress { data in
                    cont.resume(returning: data ?? Data())
                }
            }
            if data.isEmpty {
                try await Task.sleep(nanoseconds: 250_000_000)
                continue
            }
            if let text = String(data: data, encoding: .utf8) {
                let events = try ProgressCodec.decodeLines(text)
                if let last = events.last {
                    onProgress(last)
                    if last.stage == .complete || last.stage == .error {
                        return
                    }
                }
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
    }
}

/// Ensures an XPC continuation is resumed at most once (reply vs. connection error).
private final class OnceResume: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var pendingError: Error?
    private var finished = false

    func attach(_ cont: CheckedContinuation<Void, Error>) {
        lock.lock()
        defer { lock.unlock() }
        if let pendingError {
            finished = true
            cont.resume(throwing: pendingError)
            return
        }
        continuation = cont
    }

    func resumeOK() {
        lock.lock()
        defer { lock.unlock() }
        guard !finished, let cont = continuation else { return }
        finished = true
        continuation = nil
        cont.resume()
    }

    func fail(_ error: Error) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }
        if let cont = continuation {
            finished = true
            continuation = nil
            cont.resume(throwing: error)
        } else {
            pendingError = error
        }
    }
}
#endif
