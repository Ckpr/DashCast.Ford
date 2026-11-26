import Foundation
import AVFoundation

/// 调整 iPhone 当前媒体输出；静音只影响媒体音量，不切换路由或改变铃声开关。
final class LocalMediaVolume {
    private var mutedVolume: Float?
    private var mutedRoute: String?
    private var request = UUID()
    var onLog: ((String) -> Void)?

    func perform(_ action: InstrumentButtonAction) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard [.volumeUp, .volumeDown, .mute].contains(action) else { return }
        do {
            var before: Float = 0
            try LocalAudioControl.readVolume(&before)
            let route = AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.uid }.joined(separator: "|")
            let target: Float
            if action == .mute {
                if before > 0.0001 {
                    target = 0
                } else {
                    guard mutedRoute == route, let previous = mutedVolume else {
                        onLog?("本机媒体已为静音，当前输出没有可恢复的历史音量；可先使用音量＋。"); return
                    }
                    target = previous
                }
            } else { target = min(1, max(0, before + (action == .volumeUp ? 1.0 / 16 : -1.0 / 16))) }
            try LocalAudioControl.setVolume(target)
            if action == .mute && before > 0.0001 { mutedVolume = before; mutedRoute = route }
            else { mutedVolume = nil; mutedRoute = nil }
            let token = UUID(); request = token
            onLog?(String(format: "本机媒体音量请求：%@ %.3f → %.3f，系统已接受请求，等待读取实际值。", action.title, before, target))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self, self.request == token else { return }
                do {
                    var actual: Float = 0; try LocalAudioControl.readVolume(&actual)
                    self.onLog?(String(format: "本机媒体音量实际值：%.3f，目标 %.3f，输出=%@。", actual, target,
                        AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ",")))
                } catch { self.onLog?("媒体音量回读失败：\(error.localizedDescription)") }
            }
        } catch { onLog?("本机媒体音量操作失败：\(error.localizedDescription)") }
    }
}
