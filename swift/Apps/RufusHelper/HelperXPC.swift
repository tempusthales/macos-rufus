#if os(macOS)
import Foundation
import RufusCore

final class HelperXPCDelegate: NSObject, NSXPCListenerDelegate {
    let service = HelperService()

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        // Require the peer to be our signed app once Team ID is filled in.
        newConnection.exportedInterface = NSXPCInterface(with: RufusHelperXPCProtocol.self)
        newConnection.exportedObject = service
        newConnection.resume()
        return true
    }
}

final class HelperService: NSObject, RufusHelperXPCProtocol {
    private let lock = NSLock()
    private var progressLines: [String] = []
    private var workItem: DispatchWorkItem?

    func startFlash(requestJSON: Data, reply: @escaping (Bool, String?) -> Void) {
        let request: FlashRequest
        do {
            request = try JSONDecoder().decode(FlashRequest.self, from: requestJSON)
        } catch {
            reply(false, "Invalid flash request: \(error)")
            return
        }

        lock.lock()
        progressLines = []
        lock.unlock()

        // Reply immediately once the request is accepted so the app can poll
        // progress while the privileged work runs (XPC replies are one-shot).
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let emit: (ProgressEvent) -> Void = { [weak self] event in
                self?.emit(event)
            }
            do {
                try FlashEngine(emit: emit).run(request)
            } catch {
                emit(.error(String(describing: error)))
            }
        }
        workItem = item
        DispatchQueue.global(qos: .userInitiated).async(execute: item)
        reply(true, nil)
    }

    func fetchProgress(reply: @escaping (Data?) -> Void) {
        lock.lock()
        let text = progressLines.joined(separator: "\n")
        lock.unlock()
        reply(text.data(using: .utf8))
    }

    func cancelFlash(reply: @escaping () -> Void) {
        workItem?.cancel()
        reply()
    }

    private func emit(_ event: ProgressEvent) {
        guard let line = try? ProgressCodec.encodeLine(event) else { return }
        lock.lock()
        progressLines.append(line)
        lock.unlock()
    }
}
#endif
