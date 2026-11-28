import Foundation

/// 视频输出参数：既保留 800×384 默认配置，也支持按车机/仪表协商动态调整分辨率、帧率与码率。
public enum InstrumentVideoProfile {
    public struct Target: Equatable {
        public let width: Int
        public let height: Int
        public let maximumFPS: Int
        public let bitrate: Int

        public init(width: Int, height: Int, maximumFPS: Int = InstrumentVideoProfile.maximumFPS, bitrate: Int? = nil) {
            let safeWidth = max(16, min(4096, width & ~1))
            let safeHeight = max(16, min(4096, height & ~1))
            self.width = safeWidth
            self.height = safeHeight
            self.maximumFPS = max(15, min(60, maximumFPS))
            if let bitrate, bitrate > 0 {
                self.bitrate = max(1_000_000, min(20_000_000, bitrate))
            } else {
                self.bitrate = InstrumentVideoProfile.recommendedBitrate(width: safeWidth, height: safeHeight)
            }
        }
    }

    public static let width = 800
    public static let height = 384
    public static let maximumFPS = 30
    public static let bitrate = 4_194_304
    public static let pullFrameRate = 0
    public static let defaultTarget = Target(width: width, height: height, maximumFPS: maximumFPS, bitrate: bitrate)

    /// 按输出像素规模推荐 H.264 码率：800×384 维持 4 Mbps，2016×756 蒙迪欧半屏使用 8 Mbps。
    public static func recommendedBitrate(width: Int, height: Int) -> Int {
        let pixels = width * height
        if pixels <= 400_000 { return bitrate }
        if pixels <= 1_000_000 { return 6_000_000 }
        if pixels <= 1_800_000 { return 8_000_000 }
        return 10_000_000
    }
}
