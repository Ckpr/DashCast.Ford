import Foundation
import AVFoundation

/// 可选的独立静音播放器；在 CarPlay 会话存续时播放，并与真实音频/PiP 共享会话。
final class SilentAudioKeepAlive: NSObject, AVAudioPlayerDelegate {
    private let token = UUID()
    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var requested = false
    private var interrupted = false
    private var acquired = false
    private var lastFailure = -Double.infinity
    private var recoveries = 0
    private var playedBefore = false
    // [LOCK-FIX-v6] 中断看门狗：中断后周期强制恢复静音播放，防止永久卡在暂停态。
    private var interruptRecovery: Timer?
    var onLog: ((String) -> Void)?

    var diagnosticSummary: String {
        "静音保活=\(requested) 播放=\(player?.isPlaying == true) 中断=\(interrupted) 恢复次数=\(recoveries)"
    }

    func start() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !requested else { resumeIfNeeded(reason: "重复启动检查"); return }
        requested = true; interrupted = false; recoveries = 0; playedBefore = false; lastFailure = -Double.infinity
        #if os(iOS)
        observe(AVAudioSession.interruptionNotification) { [weak self] note in self?.interruption(note) }
        observe(AVAudioSession.routeChangeNotification) { [weak self] _ in self?.resumeIfNeeded(reason: "音频路由变化") }
        observe(AVAudioSession.mediaServicesWereResetNotification) { [weak self] _ in
            guard let self, self.requested else { return }
            self.player?.stop(); self.player = nil
            PlaybackAudioSession.shared.invalidate()
            self.resumeIfNeeded(reason: "媒体服务重置")
        }
        #endif
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.resumeIfNeeded(reason: "播放检查") }
        RunLoop.main.add(timer, forMode: .common); self.timer = timer
        onLog?("静音音频保活已开启；一秒 PCM 静音无限循环，不改变音乐播放状态。")
        resumeIfNeeded(reason: "开启")
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(.main))
        let wasRequested = requested
        requested = false; interrupted = false
        timer?.invalidate(); timer = nil
        interruptRecovery?.invalidate(); interruptRecovery = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }; observers = []
        player?.stop(); player?.delegate = nil; player = nil
        if acquired {
            do { try PlaybackAudioSession.shared.release(token); acquired = false }
            catch { onLog?("静音音频会话释放失败：\(error.localizedDescription)") }
        }
        if wasRequested { onLog?("静音音频保活已停止，恢复次数=\(recoveries)。") }
    }

    /// 只恢复已开启的静音播放器，不启动 CarPlay、不触发音乐播放。
    func resumeIfNeeded(reason: String) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard requested, !interrupted, player?.isPlaying != true else { return }
        do {
            try PlaybackAudioSession.shared.acquire(token, owner: .silentKeepAlive)
            acquired = true
            if player == nil {
                let candidate = try AVAudioPlayer(data: SilentAudioWave.make())
                candidate.numberOfLoops = -1; candidate.volume = 0; candidate.delegate = self
                player = candidate
            }
            guard player?.play() == true else { throw ConfigurationError("系统未启动静音播放器") }
            if playedBefore { recoveries += 1 }
            playedBefore = true
            onLog?("静音播放已启动（\(reason)）；\(diagnosticSummary)")
        } catch {
            if acquired {
                do { try PlaybackAudioSession.shared.release(token); acquired = false }
                catch { reportFailure("释放失败：\(error.localizedDescription)") }
            }
            reportFailure("启动失败（\(reason)）：\(error.localizedDescription)")
        }
    }

    private func reportFailure(_ message: String) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastFailure >= 30 else { return }
        lastFailure = now; onLog?("静音音频保活\(message)；将等待后续播放检查。")
    }

    private func observe(_ name: Notification.Name, handler: @escaping (Notification) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main, using: handler))
    }

    #if os(iOS)
    private func interruption(_ note: Notification) {
        guard requested, let raw = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .began {
            interrupted = true; player?.pause()
            PlaybackAudioSession.shared.invalidate()
            onLog?("静音播放被系统中断，启动强制恢复看门狗。")
            startInterruptRecovery()
        } else {
            let rawOptions = (note.userInfo?[AVAudioSessionInterruptionOptionKey] as? NSNumber)?.uintValue ?? 0
            let canResume = AVAudioSession.InterruptionOptions(rawValue: rawOptions).contains(.shouldResume)
            // [LOCK-FIX-v6] 无论系统是否给出 shouldResume，都清除中断标记并立即尝试恢复。
            // 静音播放器音量为 0，且属于 playback 类别，恢复它不会打断电话/Siri，也不会干扰用户音乐。
            interrupted = false
            stopInterruptRecovery()
            PlaybackAudioSession.shared.invalidate()
            resumeIfNeeded(reason: canResume ? "系统允许中断恢复" : "中断结束强制恢复")
        }
    }

    /// [LOCK-FIX-v6] 某些场景（锁屏 + 蓝牙 HFP/Siri）系统只发 began、迟迟不发 ended，
    /// 或发了 ended 但不给 shouldResume，旧逻辑会永久停在 interrupted=true 而不再播放，
    /// 导致 iOS 认为 App 未在播放音频、收回后台资格并挂起网络 —— 这正是偶发掉线的根因。
    /// 看门狗每 2 秒强制清标记并尝试恢复，直到播放器真正在播为止。
    private func startInterruptRecovery() {
        guard interruptRecovery == nil else { return }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            guard let self, self.requested else { return }
            self.interrupted = false
            self.resumeIfNeeded(reason: "中断看门狗强制恢复")
            if self.player?.isPlaying == true { self.stopInterruptRecovery() }
        }
        RunLoop.main.add(timer, forMode: .common); interruptRecovery = timer
    }
    private func stopInterruptRecovery() {
        interruptRecovery?.invalidate(); interruptRecovery = nil
    }
    #endif

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        DispatchQueue.main.async { [weak self, weak player] in
            guard let self, let player, self.player === player, self.requested else { return }
            self.player?.stop(); self.player = nil
            self.reportFailure("解码失败：\(error?.localizedDescription ?? "未知错误")")
        }
    }

    deinit {
        timer?.invalidate()
        interruptRecovery?.invalidate()
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        player?.stop()
        if acquired { try? PlaybackAudioSession.shared.release(token) }
    }
}
