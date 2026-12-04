import Darwin
import Foundation
import Observation
import UIKit

/// 进程资源采样：内存占用、CPU 时间增量、热状态、电量、图片缓存。
/// WKWebView 的渲染进程（WebContent）是独立进程，它的内存不计入这里；
/// 隐藏 WebView 的影响通过「休眠 / 唤醒」和页面加载次数间接观察。
@Observable
final class ResourceMonitor {
    struct Sample: Identifiable {
        let id = UUID()
        let date: Date
        let footprintMB: Double
        let cpuPercent: Double
    }

    private(set) var samples: [Sample] = []
    private(set) var footprintMB: Double = 0
    private(set) var cpuPercent: Double = 0
    private(set) var thermalText = "正常"
    private(set) var batteryLevel: Double = -1
    private(set) var batteryStateText = "未知"
    private(set) var diskCacheCount = 0
    private(set) var diskCacheMB: Double = 0
    private(set) var memoryCacheLimitMB: Double = 0

    private var timer: Timer?
    private var lastCPUTime: Double = 0
    private var lastSampleAt = Date()

    func start(interval: TimeInterval = 2) {
        stop()
        UIDevice.current.isBatteryMonitoringEnabled = true
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.sample()
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func sample() {
        let now = Date()
        footprintMB = Double(Self.footprintBytes()) / 1_048_576

        let cpu = Self.processCPUTime()
        let wall = now.timeIntervalSince(lastSampleAt)
        if wall > 0, lastCPUTime > 0 {
            cpuPercent = max(0, (cpu - lastCPUTime) / wall * 100)
        }
        lastCPUTime = cpu
        lastSampleAt = now

        thermalText = Self.thermalText(ProcessInfo.processInfo.thermalState)
        batteryLevel = Double(UIDevice.current.batteryLevel)
        batteryStateText = Self.batteryStateText(UIDevice.current.batteryState)

        samples.append(Sample(date: now, footprintMB: footprintMB, cpuPercent: cpuPercent))
        if samples.count > 60 { samples.removeFirst(samples.count - 60) }

        Task { await refreshCacheStats() }
    }

    func refreshCacheStats() async {
        let stats = await ImageLoader.shared.stats()
        diskCacheCount = stats.diskCount
        diskCacheMB = Double(stats.diskBytes) / 1_048_576
        memoryCacheLimitMB = Double(stats.memoryLimit) / 1_048_576
    }

    private static func footprintBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result: kern_return_t = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return UInt64(info.phys_footprint)
    }

    private static func processCPUTime() -> Double {
        var ts = timespec()
        guard clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &ts) == 0 else { return 0 }
        return Double(ts.tv_sec) + Double(ts.tv_nsec) / 1_000_000_000
    }

    private static func thermalText(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "正常"
        case .fair: return "偏热"
        case .serious: return "过热"
        case .critical: return "严重过热"
        @unknown default: return "未知"
        }
    }

    private static func batteryStateText(_ state: UIDevice.BatteryState) -> String {
        switch state {
        case .unknown: return "未知"
        case .unplugged: return "未充电"
        case .charging: return "充电中"
        case .full: return "已充满"
        @unknown default: return "未知"
        }
    }
}
