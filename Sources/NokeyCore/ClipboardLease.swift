import AppKit
import LocalAuthentication

/// Owned by the desktop app. No general pasteboard reads, no pasteboard
/// history, no attempt to erase data copied by the user after this operation.
@MainActor
public final class ClipboardLease {
    private let clipboard: NSPasteboard
    private var revision: Int?
    private var timer: Timer?
    private var prompt: LAContext?

    public init() { clipboard = .general }
    init(testBoard: NSPasteboard) { clipboard = testBoard }

    func authenticate(_ handle: String) async throws {
        guard prompt == nil else { throw NokeyError.busy }
        clear()
        let auth = LAContext()
        prompt = auth
        defer {
            auth.invalidate()
            prompt = nil
        }
        let reason = "临时复制 \(handle) 的真实密钥，仅限你本人粘贴到可信工具。"
        do {
            let accepted = try await auth.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            guard accepted, prompt === auth else { throw NokeyError.cancelled }
        } catch { throw NokeyError.cancelled }
    }

    func place(_ secret: String, seconds: TimeInterval = 15) throws {
        clear()
        let item = NSPasteboardItem()
        guard item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType")),
            item.setData(Data(), forType: .init("org.nspasteboard.TransientType")),
            item.setString(secret, forType: .string)
        else { throw NokeyError.storage }
        clipboard.prepareForNewContents(with: [.currentHostOnly])
        guard clipboard.writeObjects([item]) else { throw NokeyError.storage }
        revision = clipboard.changeCount
        let expiration = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.clear() }
        }
        timer = expiration
        RunLoop.main.add(expiration, forMode: .common)
    }

    public func clear() {
        prompt?.invalidate()
        prompt = nil
        timer?.invalidate()
        timer = nil
        if let revision, revision == clipboard.changeCount { clipboard.clearContents() }
        revision = nil
    }
}
