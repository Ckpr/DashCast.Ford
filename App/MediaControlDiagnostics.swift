import Foundation
import UIKit
import AVFoundation
import MediaPlayer

/// 记录音量、路由及投递到本应用的媒体命令；不主动取得 Now Playing，不改变音频会话或系统音量。
final class MediaControlDiagnostics {
    private var started = false
    private var trace = MediaControlTrace()
    private var volumeObserver: NSKeyValueObservation?
    private var observers: [NSObjectProtocol] = []
    private var commandTargets: [(MPRemoteCommand, Any)] = []

    func start() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !started else { return }; started = true
        observeVolume()
        let center = MPRemoteCommandCenter.shared()
        let commands: [(MediaControlTrace.Command, MPRemoteCommand)] = [(.play, center.playCommand), (.pause, center.pauseCommand),
            (.togglePlayPause, center.togglePlayPauseCommand), (.stop, center.stopCommand), (.nextTrack, center.nextTrackCommand),
            (.previousTrack, center.previousTrackCommand), (.seekForward, center.seekForwardCommand), (.seekBackward, center.seekBackwardCommand)]
        for (name, command) in commands {
            // 不修改 isEnabled，不设置 Now Playing 元数据，不将记录冒充已执行的播放操作。
            let target = command.addTarget { [weak self] event in
                let seeking = (event as? MPSeekCommandEvent).map { $0.type == .beginSeeking }
                let timestamp = event.timestamp
                DispatchQueue.main.async {
                    guard let self, self.started else { return }
                    self.record(self.trace.command(name, seekBeginning: seeking, timestamp: timestamp,
                        learning: InstrumentButtonLearning.shared.isLearning))
                    self.snapshot(reason: "媒体命令回调")
                }
                return .noActionableNowPlayingItem
            }
            commandTargets.append((command, target))
        }
        for (notification, label) in [(AVAudioSession.routeChangeNotification, "音频路由变化"),
                                       (UIApplication.didBecomeActiveNotification, "恢复前台"),
                                       (UIApplication.didEnterBackgroundNotification, "进入后台")] {
            observers.append(NotificationCenter.default.addObserver(forName: notification, object: nil, queue: .main) { [weak self] _ in
                guard let self, self.started else { return }; self.snapshot(reason: label)
            })
        }
        observers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.started else { return }; self.observeVolume(); self.snapshot(reason: "媒体服务重置")
        })
        record("媒体诊断已启用：音量 KVO、路由和本 App 媒体命令回调；不请求播放器归属、不改变音量/路由、不启用被禁用的命令。其他音乐 App 的媒体指令未必投递到这里。")
        snapshot(reason: "启动")
    }
    private func observeVolume() {
        volumeObserver?.invalidate()
        volumeObserver = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.initial, .old, .new]) { [weak self] _, change in
            let old = change.oldValue, new = change.newValue
            let uptime = ProcessInfo.processInfo.systemUptime
            DispatchQueue.main.async {
                guard let self, self.started, let new,
                      let message = self.trace.volume(old: old, new: new, learning: InstrumentButtonLearning.shared.isLearning) else { return }
                self.record(message + " 源uptime=\(uptime)")
                self.snapshot(reason: "音量观测回调")
            }
        }
    }
    private func record(_ message: String) { RuntimeDiagnostics.shared.record(message) }
    private func snapshot(reason: String) {
        let session = AVAudioSession.sharedInstance()
        // 仅记录端口类型，不写设备名称、蓝牙地址、歌曲标题或其他应用的信息。
        let routes = session.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ",")
        let bluetooth = session.currentRoute.outputs.contains { [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains($0.portType) }
        record("媒体诊断快照：\(reason) app=\(UIApplication.shared.applicationState.rawValue) 输出类型=[\(routes)] 蓝牙音频路由=\(bluetooth) category=\(session.category.rawValue) 音量变化=\(trace.volumeChanges) 媒体事件=\(trace.mediaEvents)；路由不代表 HID 状态，回调快照不证明事件来源。")
    }
    var diagnosticSummary: String { "媒体诊断 音量变化=\(trace.volumeChanges) 媒体事件=\(trace.mediaEvents)" }
    func stop() {
        started = false
        volumeObserver?.invalidate(); volumeObserver = nil
        observers.forEach { NotificationCenter.default.removeObserver($0) }; observers = []
        // 只移除本类注册的目标，保留其它模块的媒体处理。
        for (command, target) in commandTargets { command.removeTarget(target) }
        commandTargets = []
    }
    deinit { stop() }
}
