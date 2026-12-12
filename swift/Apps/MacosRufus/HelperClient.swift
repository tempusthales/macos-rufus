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
        let service = SMAppService.daemon(plistName: "com.example.macos-rufus.helper.plist")
        do {
            try service.register()
        } catch {
            throw ClientError.registrationFailed(
                "SMAppService.register failed: \(error.localizedDescription). "
                + "Replace signing placeholders and embed the helper LaunchDaemon plist."
            )
        }
    }

    func flash(_ request: FlashRequest, onProgress: @escaping (ProgressEvent) -> Void) async throws {
        let connection = NSXPCConnection(machServiceName: SigningPlaceholders.xpcServiceName, options: .privileged)
        connection.remoteObjectInterface = NSXPCInterface(with: RufusHelperXPCProtocol.self)
        connection.resume()
        defer { connection.invalidate() }

        guard let proxy = connection.remoteObjectProxyWithErrorHandler({ error in
            onProgress(.error(error.localizedDescription))
        }) as? RufusHelperXPCProtocol else {
            throw ClientError.notConnected
        }

        let payload = try JSONEncoder().encode(request)
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            proxy.startFlash(requestJSON: payload) { ok, errorMessage in
                if ok {
                    cont.resume()
                } else {
                    cont.resume(throwing: ClientError.remote(errorMessage ?? "Flash failed"))
                }
            }
        }
        // Progress is pushed via a separate listener exported by the app in a fuller build.
        // For this scaffold, poll a progress endpoint on the helper:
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
#endif
