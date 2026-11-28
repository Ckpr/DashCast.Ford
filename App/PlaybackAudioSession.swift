import Foundation
#if os(iOS)
import AVFoundation
#endif

/// 音频流和真实 PiP 共享媒体会话，任何一方结束都不能停用其他使用者。
final class PlaybackAudioSession {
    enum Owner: Equatable { case pictureInPicture, playback, microphone, silentKeepAlive, mediaButtonTest }
    struct Configuration: Equatable {
        let pictureInPicture: Bool
        let microphone: Bool
        var exclusiveMediaTest: Bool = false
    }
    static let shared = PlaybackAudioSession(apply: { configuration in
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if let configuration {
            // 本机接收时音乐源也在同一 iPhone；独占激活会打断 Music 并让源进度停止。
            var options: AVAudioSession.CategoryOptions = configuration.exclusiveMediaTest ? [] : [.mixWithOthers]
            if configuration.microphone { options.insert(.defaultToSpeaker) }
            try session.setCategory(configuration.microphone ? .playAndRecord : .playback,
                mode: configuration.pictureInPicture && !configuration.microphone ? .moviePlayback : .default, options: options)
            try session.setActive(true)
        } else { try session.setActive(false, options: .notifyOthersOnDeactivation) }
        #endif
    }, onEvent: { RuntimeDiagnostics.shared.record("音频会话 " + $0) })
    private let lock = NSLock()
    private var owners: [UUID: Owner] = [:]
    private var applied: Configuration?
    private let apply: (Configuration?) throws -> Void
    private let onEvent: ((String) -> Void)?
    init(apply: @escaping (Configuration?) throws -> Void, onEvent: ((String) -> Void)? = nil) {
        self.apply = apply; self.onEvent = onEvent
    }
    func acquire(_ token: UUID, owner: Owner) throws {
        lock.lock(); defer { lock.unlock() }
        var candidate = owners; candidate[token] = owner
        let config = Configuration(pictureInPicture: candidate.values.contains(.pictureInPicture), microphone: candidate.values.contains(.microphone), exclusiveMediaTest: candidate.values.contains(.mediaButtonTest))
        let changed = config != applied
        do { if changed { try apply(config); applied = config } }
        catch { onEvent?("申请失败 owner=\(owner) error=\(error)"); throw error }
        owners = candidate
        onEvent?("申请成功 owner=\(owner) 系统配置更新=\(changed) \(summaryOnLock())")
    }
    func release(_ token: UUID) throws {
        lock.lock(); defer { lock.unlock() }
        guard let owner = owners[token] else { return }
        var candidate = owners; candidate.removeValue(forKey: token)
        let config = candidate.isEmpty ? nil : Configuration(pictureInPicture: candidate.values.contains(.pictureInPicture), microphone: candidate.values.contains(.microphone), exclusiveMediaTest: candidate.values.contains(.mediaButtonTest))
        let changed = config != applied
        do { if changed { try apply(config); applied = config } }
        catch { onEvent?("释放失败 owner=\(owner) error=\(error)"); throw error }
        owners = candidate
        onEvent?("释放成功 owner=\(owner) 系统配置更新=\(changed) \(summaryOnLock())")
    }
    /// 系统中断后不保留“已激活”的假设，后续明确恢复时重新申请。
    func invalidate() { lock.lock(); defer { lock.unlock() }; applied = nil; onEvent?("系统配置已失效 \(summaryOnLock())") }
    func diagnosticSummary() -> String {
        lock.lock(); defer { lock.unlock() }; return summaryOnLock()
    }
    private func summaryOnLock() -> String {
        return "owners=[\(owners.values.map { String(describing: $0) }.sorted().joined(separator: ","))] 配置缓存=\(applied != nil)（不代表系统持续激活）"
    }
}
