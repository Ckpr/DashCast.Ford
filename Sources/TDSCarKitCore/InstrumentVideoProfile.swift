import Foundation

/// 豪爵仪表专用的固定视频输出参数；fps=0 为亿连按需拉帧，内部编码上限为 30 fps。
public enum InstrumentVideoProfile {
    public static let width = 800
    public static let height = 384
    public static let maximumFPS = 30
    public static let bitrate = 4_194_304
    public static let pullFrameRate = 0
}
