import Foundation
import Network
import Darwin

/// 等待可路由 IPv4 的 Wi-Fi 路径；不以配置请求成功代替实际网络就绪。
final class InstrumentWiFiWaiter {
    private let host: String
    private let timeout: TimeInterval
    private var monitor: NWPathMonitor?
    private var timer: DispatchSourceTimer?
    private var completion: ((Bool) -> Void)?
    private var deadline = TimeInterval(0)
    private var wifiReady = false

    init(host: String, timeout: TimeInterval = 30) {
        self.host = host; self.timeout = timeout
    }
    /// 完成回调只执行一次；取消不触发回调，避免旧请求重新连接。
    func start(completion: @escaping (Bool) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        cancel()
        self.completion = completion; wifiReady = false
        deadline = ProcessInfo.processInfo.systemUptime + timeout
        let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
        self.monitor = monitor
        monitor.pathUpdateHandler = { [weak self, weak monitor] path in
            guard let self, let monitor, self.monitor === monitor else { return }
            self.wifiReady = path.status == .satisfied && path.supportsIPv4
            self.check()
        }
        monitor.start(queue: .main)
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(500))
        timer.setEventHandler { [weak self, weak monitor] in
            guard let self, let monitor, self.monitor === monitor else { return }
            self.check()
        }
        self.timer = timer; timer.resume()
    }
    func cancel() {
        completion = nil
        monitor?.cancel(); monitor = nil
        timer?.cancel(); timer = nil
    }
    private func check() {
        guard let callback = completion else { return }
        let expired = ProcessInfo.processInfo.systemUptime >= deadline
        let ready = !expired && (wifiReady || Self.hasHotspotRoute(to: host))
        guard ready || expired else { return }
        cancel(); callback(ready)
    }
    /// 保留手机热点场景，仅接受与目标地址同子网的真实活动桥接接口。
    private static func hasHotspotRoute(to host: String) -> Bool {
        #if os(iOS) && !targetEnvironment(macCatalyst)
        var destination = in_addr()
        let hasDestination = !host.isEmpty
        if hasDestination && inet_pton(AF_INET, host, &destination) != 1 { return false }
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return false }
        defer { freeifaddrs(first) }
        var current = first
        while let entry = current {
            defer { current = entry.pointee.ifa_next }
            guard String(cString: entry.pointee.ifa_name).hasPrefix("bridge"),
                  entry.pointee.ifa_flags & UInt32(IFF_UP) != 0,
                  entry.pointee.ifa_flags & UInt32(IFF_LOOPBACK) == 0,
                  let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  let netmask = entry.pointee.ifa_netmask, netmask.pointee.sa_family == UInt8(AF_INET) else { continue }
            let local = UnsafeRawPointer(address).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr.s_addr
            let mask = UnsafeRawPointer(netmask).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr.s_addr
            let value = UInt32(bigEndian: local)
            guard mask != 0, value != 0, value != UInt32.max, value >> 16 != 0xa9fe else { continue }
            if !hasDestination { return true }
            guard local != destination.s_addr else { continue }
            if (local & mask) == (destination.s_addr & mask) { return true }
        }
        return false
        #else
        return false
        #endif
    }
    deinit { monitor?.cancel(); timer?.cancel() }
}
