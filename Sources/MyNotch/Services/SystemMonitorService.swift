import Combine
import Darwin
import Foundation
import IOKit

public struct CoreLoadItem: Identifiable, Equatable {
    public let id: Int
    public let label: String
    public let isEfficiency: Bool
    public let usage: Double // 0.0 ... 1.0
}

@MainActor
public final class SystemMonitorService: ObservableObject {
    public static let shared = SystemMonitorService()

    // MARK: - CPU Telemetry (E-Cluster, P-Cluster, Per-Core)
    @Published public private(set) var totalCPUUsage: Double = 0
    @Published public private(set) var eClusterUsage: Double = 0
    @Published public private(set) var pClusterUsage: Double = 0
    @Published public private(set) var coreLoads: [CoreLoadItem] = []
    @Published public private(set) var cpuHistory: [Double] = []

    // MARK: - GPU Telemetry (IOAccelerator / AGX)
    @Published public private(set) var gpuDeviceUsage: Double = 0
    @Published public private(set) var gpuRendererUsage: Double = 0
    @Published public private(set) var gpuTilerUsage: Double = 0
    @Published public private(set) var gpuInUseMemoryMB: Double = 0
    @Published public private(set) var gpuAllocMemoryMB: Double = 0
    @Published public private(set) var gpuHistory: [Double] = []

    // MARK: - Memory & Swap Telemetry
    @Published public private(set) var ramUsedGB: Double = 0
    @Published public private(set) var ramTotalGB: Double = 16
    @Published public private(set) var ramUsageRatio: Double = 0
    @Published public private(set) var ramWiredGB: Double = 0
    @Published public private(set) var ramCompressedGB: Double = 0
    @Published public private(set) var swapUsedMB: Double = 0
    @Published public private(set) var ramHistory: [Double] = []

    // MARK: - Power, Thermal & Battery Telemetry (macmon style)
    @Published public private(set) var socPowerWatts: Double = 0
    @Published public private(set) var systemLoadWatts: Double = 0
    @Published public private(set) var wallPowerWatts: Double = 0
    @Published public private(set) var temperatureCelsius: Double = 30.0
    @Published public private(set) var thermalLabel: String = "Nominal"
    @Published public private(set) var batteryPercent: Int = 100
    @Published public private(set) var isPluggedIn: Bool = true
    @Published public private(set) var adapterWatts: Int = 0
    @Published public private(set) var cycleCount: Int = 0
    @Published public private(set) var powerHistory: [Double] = []

    // MARK: - Network & Disk Telemetry
    @Published public private(set) var netDownBytesPerSec: Double = 0
    @Published public private(set) var netUpBytesPerSec: Double = 0
    @Published public private(set) var diskUsedGB: Double = 0
    @Published public private(set) var diskTotalGB: Double = 512

    // MARK: - Hardware Topology Constants
    public let totalCores: Int
    public let eCoreCount: Int
    public let pCoreCount: Int

    private var previousCoreTicks: [(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32)] = []
    private var previousNetBytes: (rx: UInt64, tx: UInt64, timestamp: TimeInterval)?
    private var sampleTimer: Timer?
    private var isModuleEnabled: Bool = true
    private var isTabActive: Bool = false
    private let maxHistorySamples = 22

    private init() {
        let ncpu = Self.sysctlInt("hw.ncpu") ?? ProcessInfo.processInfo.processorCount
        let pCores = Self.sysctlInt("hw.perflevel0.logicalcpu") ?? max(1, ncpu - 2)
        let eCores = Self.sysctlInt("hw.perflevel1.logicalcpu") ?? max(0, ncpu - pCores)
        self.totalCores = ncpu
        self.pCoreCount = pCores
        self.eCoreCount = eCores
        self.ramTotalGB = Double(ProcessInfo.processInfo.physicalMemory) / (1024.0 * 1024.0 * 1024.0)
    }

    // MARK: - Zero-RAM Lifecycle Management

    public func applyLifecycleState(isModuleEnabled: Bool, isTabActive: Bool) {
        self.isModuleEnabled = isModuleEnabled
        self.isTabActive = isTabActive

        guard isModuleEnabled && isTabActive else {
            sampleTimer?.invalidate()
            sampleTimer = nil
            // Release all history buffers & arrays from RAM when Monitor tab is not active
            if !coreLoads.isEmpty { coreLoads.removeAll(keepingCapacity: false) }
            if !cpuHistory.isEmpty { cpuHistory.removeAll(keepingCapacity: false) }
            if !gpuHistory.isEmpty { gpuHistory.removeAll(keepingCapacity: false) }
            if !ramHistory.isEmpty { ramHistory.removeAll(keepingCapacity: false) }
            if !powerHistory.isEmpty { powerHistory.removeAll(keepingCapacity: false) }
            if !previousCoreTicks.isEmpty { previousCoreTicks.removeAll(keepingCapacity: false) }
            previousNetBytes = nil
            return
        }

        // Immediate initial sample so UI is populated right away
        sampleAllTelemetry()

        guard sampleTimer == nil else { return }
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sampleAllTelemetry()
            }
        }
        timer.tolerance = 0.2
        sampleTimer = timer
    }

    public func sampleAllTelemetry() {
        guard isModuleEnabled && isTabActive else { return }
        sampleCPULoad()
        sampleGPULoad()
        sampleMemoryAndSwap()
        samplePowerAndThermal()
        sampleNetworkAndDisk()
    }

    // MARK: - 1. Mach Per-Core CPU Sampling (E-CPU & P-CPU)

    private func sampleCPULoad() {
        var numCPUsU: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let result = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUsU,
            &cpuInfo,
            &numCPUInfo
        )
        guard result == KERN_SUCCESS, let info = cpuInfo else { return }
        defer {
            let size = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }

        let count = Int(numCPUsU)
        var currentTicks: [(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32)] = []
        currentTicks.reserveCapacity(count)

        var newCoreLoads: [CoreLoadItem] = []
        newCoreLoads.reserveCapacity(count)

        var eSum: Double = 0
        var eIncluded: Int = 0
        var pSum: Double = 0
        var pIncluded: Int = 0

        for i in 0..<count {
            let base = Int(CPU_STATE_MAX) * i
            let u = UInt32(bitPattern: info[base + Int(CPU_STATE_USER)])
            let s = UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)])
            let idle = UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)])
            let nice = UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
            currentTicks.append((u, s, idle, nice))

            var coreRatio: Double = 0
            if i < previousCoreTicks.count {
                let prev = previousCoreTicks[i]
                let du = u &- prev.user
                let ds = s &- prev.system
                let didle = idle &- prev.idle
                let dnice = nice &- prev.nice
                let total = du &+ ds &+ didle &+ dnice
                if total > 0 {
                    coreRatio = Double(du &+ ds &+ dnice) / Double(total)
                }
            }
            coreRatio = max(0, min(1, coreRatio))

            let isECore = i < eCoreCount
            let label = isECore ? "E\(i)" : "P\(i - eCoreCount)"
            newCoreLoads.append(CoreLoadItem(id: i, label: label, isEfficiency: isECore, usage: coreRatio))

            if isECore {
                eSum += coreRatio
                eIncluded += 1
            } else {
                pSum += coreRatio
                pIncluded += 1
            }
        }

        previousCoreTicks = currentTicks
        coreLoads = newCoreLoads

        let eAvg = eIncluded > 0 ? (eSum / Double(eIncluded)) : 0
        let pAvg = pIncluded > 0 ? (pSum / Double(pIncluded)) : 0
        let totalAvg = count > 0 ? ((eSum + pSum) / Double(count)) : 0

        eClusterUsage = eAvg
        pClusterUsage = pAvg
        totalCPUUsage = totalAvg
        appendHistory(&cpuHistory, value: totalAvg)
    }

    // MARK: - 2. IOKit GPU Sampling (IOAccelerator PerformanceStatistics)

    private func sampleGPULoad() {
        let match = IOServiceMatching("IOAccelerator")
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, match, &iter) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iter) }

        var entry = IOIteratorNext(iter)
        while entry != 0 {
            defer {
                IOObjectRelease(entry)
                entry = IOIteratorNext(iter)
            }
            guard let cfProp = IORegistryEntryCreateCFProperty(
                entry,
                "PerformanceStatistics" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? [String: Any] else {
                continue
            }

            let devUtil = Self.doubleValue(cfProp["Device Utilization %"]) ?? 0
            let rendUtil = Self.doubleValue(cfProp["Renderer Utilization %"]) ?? devUtil
            let tilerUtil = Self.doubleValue(cfProp["Tiler Utilization %"]) ?? 0
            let inUseBytes = Self.doubleValue(cfProp["In use system memory"]) ?? 0
            let allocBytes = Self.doubleValue(cfProp["Alloc system memory"]) ?? 0

            let normalizedDev = max(0, min(1, devUtil / 100.0))
            gpuDeviceUsage = normalizedDev
            gpuRendererUsage = max(0, min(1, rendUtil / 100.0))
            gpuTilerUsage = max(0, min(1, tilerUtil / 100.0))
            gpuInUseMemoryMB = inUseBytes / (1024.0 * 1024.0)
            gpuAllocMemoryMB = allocBytes / (1024.0 * 1024.0)
            appendHistory(&gpuHistory, value: normalizedDev)
            break
        }
    }

    // MARK: - 3. Mach VM Memory & Swap Sampling

    private func sampleMemoryAndSwap() {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }

        if result == KERN_SUCCESS {
            let pageSize = Double(vm_kernel_page_size)
            let active = Double(stats.active_count) * pageSize
            let wired = Double(stats.wire_count) * pageSize
            let compressed = Double(stats.compressor_page_count) * pageSize
            let usedBytes = active + wired + compressed
            let gb = 1024.0 * 1024.0 * 1024.0

            ramUsedGB = usedBytes / gb
            ramWiredGB = wired / gb
            ramCompressedGB = compressed / gb
            let ratio = max(0, min(1, ramUsedGB / max(1, ramTotalGB)))
            ramUsageRatio = ratio
            appendHistory(&ramHistory, value: ratio)
        }

        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
            swapUsedMB = Double(swap.xsu_used) / (1024.0 * 1024.0)
        }
    }

    // MARK: - 4. IOKit AppleSmartBattery Power & Thermal Telemetry

    private func samplePowerAndThermal() {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: thermalLabel = "Nominal"
        case .fair: thermalLabel = "Fair"
        case .serious: thermalLabel = "Serious"
        case .critical: thermalLabel = "Critical"
        @unknown default: thermalLabel = "Nominal"
        }

        let match = IOServiceMatching("AppleSmartBattery")
        var iter: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, match, &iter) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(iter) }

        let entry = IOIteratorNext(iter)
        guard entry != 0 else { return }
        defer { IOObjectRelease(entry) }

        var dictRef: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(entry, &dictRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = dictRef?.takeRetainedValue() as? [String: Any] else {
            return
        }

        if let curCap = Self.doubleValue(dict["CurrentCapacity"]),
           let maxCap = Self.doubleValue(dict["MaxCapacity"]), maxCap > 0 {
            if curCap <= 100 && maxCap == 100 {
                batteryPercent = Int(curCap)
            } else {
                batteryPercent = Int(min(100, max(0, (curCap / maxCap) * 100.0)))
            }
        }

        if let ext = dict["ExternalConnected"] as? Bool {
            isPluggedIn = ext
        }
        if let cycles = Self.doubleValue(dict["CycleCount"]) {
            cycleCount = Int(cycles)
        }
        if let rawTemp = Self.doubleValue(dict["Temperature"]) {
            // AppleSmartBattery reports temperature in centi-Celsius (e.g. 3047 = 30.47°C)
            temperatureCelsius = rawTemp > 1000 ? (rawTemp / 100.0) : rawTemp
        }
        if let adapter = dict["AdapterDetails"] as? [String: Any],
           let watts = Self.doubleValue(adapter["Watts"]) {
            adapterWatts = Int(watts)
        }

        if let ptd = dict["PowerTelemetryData"] as? [String: Any] {
            let sysEnergyMW = Self.doubleValue(ptd["SystemEnergyConsumed"]) ?? 0
            let sysLoadMW = Self.doubleValue(ptd["SystemLoad"]) ?? Self.doubleValue(ptd["SystemPowerIn"]) ?? 0
            let wallMW = Self.doubleValue(ptd["WallEnergyEstimate"]) ?? sysLoadMW

            socPowerWatts = max(0, sysEnergyMW / 1000.0)
            systemLoadWatts = max(0, sysLoadMW / 1000.0)
            wallPowerWatts = max(0, wallMW / 1000.0)

            let displayWatts = socPowerWatts > 0.1 ? socPowerWatts : systemLoadWatts
            let normPower = max(0, min(1, displayWatts / 45.0))
            appendHistory(&powerHistory, value: normPower)
        }
    }

    // MARK: - 5. Network Throughput & Disk Free/Used

    private func sampleNetworkAndDisk() {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr {
            defer { freeifaddrs(ifaddr) }
            var totalRX: UInt64 = 0
            var totalTX: UInt64 = 0

            var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
            while let current = ptr {
                let name = String(cString: current.pointee.ifa_name)
                if name.hasPrefix("en") || name.hasPrefix("utun") || name.hasPrefix("pdp_ip") {
                    if let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
                       let data = current.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) {
                        totalRX &+= UInt64(data.pointee.ifi_ibytes)
                        totalTX &+= UInt64(data.pointee.ifi_obytes)
                    }
                }
                ptr = current.pointee.ifa_next
            }

            let now = ProcessInfo.processInfo.systemUptime
            if let prev = previousNetBytes {
                let dt = max(0.1, now - prev.timestamp)
                let dRX = totalRX >= prev.rx ? (totalRX - prev.rx) : 0
                let dTX = totalTX >= prev.tx ? (totalTX - prev.tx) : 0
                netDownBytesPerSec = Double(dRX) / dt
                netUpBytesPerSec = Double(dTX) / dt
            }
            previousNetBytes = (totalRX, totalTX, now)
        }

        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: "/"),
           let totalBytes = (attrs[.systemSize] as? NSNumber)?.doubleValue,
           let freeBytes = (attrs[.systemFreeSize] as? NSNumber)?.doubleValue {
            let gb = 1024.0 * 1024.0 * 1024.0
            diskTotalGB = totalBytes / gb
            diskUsedGB = max(0, (totalBytes - freeBytes) / gb)
        }
    }

    // MARK: - Helpers

    private func appendHistory(_ array: inout [Double], value: Double) {
        array.append(value)
        if array.count > maxHistorySamples {
            array.removeFirst(array.count - maxHistorySamples)
        }
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let n = any as? NSNumber { return n.doubleValue }
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        return nil
    }

    private static func sysctlInt(_ key: String) -> Int? {
        var val: Int = 0
        var size = MemoryLayout<Int>.size
        guard sysctlbyname(key, &val, &size, nil, 0) == 0 else { return nil }
        return val
    }

    public static func formatRate(_ bytesPerSec: Double) -> String {
        if bytesPerSec >= 1024 * 1024 {
            return String(format: "%.1f MB/s", bytesPerSec / (1024 * 1024))
        } else if bytesPerSec >= 1024 {
            return String(format: "%.0f KB/s", bytesPerSec / 1024)
        }
        return String(format: "%.0f B/s", bytesPerSec)
    }
}
