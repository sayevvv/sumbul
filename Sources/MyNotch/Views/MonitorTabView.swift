import AppKit
import SwiftUI

public struct MonitorTabView: View {
    @ObservedObject var mon = SystemMonitorService.shared
    @ObservedObject var device = DeviceNotchManager.shared

    // One bold color per reading: compute is teal, graphics red, memory saffron, power cream
    private let cpuStyle = NotchCardStyle.teal
    private let gpuStyle = NotchCardStyle.red
    private let memoryStyle = NotchCardStyle.saffron
    private let powerStyle = NotchCardStyle.cream
    private let stripStyle = NotchCardStyle.graphite

    public init() {}

    public var body: some View {
        GeometryReader { geo in
            let colSpacing: CGFloat = 7
            let halfWidth = max(120, (geo.size.width - colSpacing) / 2.0)

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 7) {
                    // 1. Top Hardware & Power Telemetry Strip
                    topTelemetryHeaderStrip

                    // 2. Row 1: CPU (E-Cluster / P-Cluster) + GPU (AGX Accelerator)
                    HStack(spacing: colSpacing) {
                        cpuClusterCard
                            .frame(width: halfWidth)

                        gpuAcceleratorCard
                            .frame(width: halfWidth)
                    }

                    // 3. Row 2: Memory (RAM + Swap) + Power / Thermal / Battery
                    HStack(spacing: colSpacing) {
                        memorySwapCard
                            .frame(width: halfWidth)

                        powerThermalCard
                            .frame(width: halfWidth)
                    }

                    // 4. Row 3: Per-Core Load Matrix (E-Cores & P-Cores) + Disk/Network
                    perCoreMatrixCard
                }
                .padding(.bottom, 4)
            }
            .scrollIndicators(.hidden)
        }
    }

    // MARK: - 1. Top Hardware & Live Power/Temp/Net Strip

    private var topTelemetryHeaderStrip: some View {
        let style = stripStyle

        return HStack(spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "cpu")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(style.label)
                Text("\(device.chipName.replacingOccurrences(of: "Apple ", with: "")) · \(mon.eCoreCount)E+\(mon.pCoreCount)P")
                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(style.foreground)
                    .lineLimit(1)
            }

            Spacer(minLength: 2)

            HStack(spacing: 7) {
                Text(String(format: "⚡ %.1fW", mon.socPowerWatts > 0.1 ? mon.socPowerWatts : mon.systemLoadWatts))
                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(style.foreground)
                    .lineLimit(1)

                Text(String(format: "%.1f°C", mon.temperatureCelsius))
                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(style.foreground)
                    .lineLimit(1)

                Text("↓\(SystemMonitorService.formatRate(mon.netDownBytesPerSec))")
                    .font(.system(size: 8, weight: .regular, design: .monospaced))
                    .foregroundStyle(style.foregroundMuted)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
        .notchCard(style, cornerRadius: 8, edge: 1.5)
    }

    // MARK: - 2A. CPU Card (E-CPU & P-CPU + Sparkline)

    private var cpuClusterCard: some View {
        let style = cpuStyle

        return VStack(alignment: .leading, spacing: 4.5) {
            HStack {
                Text("CPU LOAD")
                    .font(NotchFont.pixel(9, weight: 700))
                    .tracking(0.4)
                    .foregroundStyle(style.label)
                Spacer()
                Text(String(format: "%.0f%%", mon.totalCPUUsage * 100))
                    .font(NotchFont.pixel(12, weight: 700))
                    .foregroundStyle(style.foreground)
            }

            MacmonSparklineBarView(samples: mon.cpuHistory, tint: style.foreground)
                .frame(height: 18)

            // E-CPU & P-CPU Cluster Bars
            VStack(spacing: 3) {
                clusterMeterRow(label: "E-CPU", ratio: mon.eClusterUsage, style: style)
                clusterMeterRow(label: "P-CPU", ratio: mon.pClusterUsage, style: style)
            }
        }
        .padding(8)
        .notchCard(style, cornerRadius: 10)
    }

    // MARK: - 2B. GPU Card (IOAccelerator + Sparkline + VRAM)

    private var gpuAcceleratorCard: some View {
        let style = gpuStyle

        return VStack(alignment: .leading, spacing: 4.5) {
            HStack {
                Text("GPU · AGX")
                    .font(NotchFont.pixel(9, weight: 700))
                    .tracking(0.4)
                    .foregroundStyle(style.label)
                Spacer()
                Text(String(format: "%.0f%%", mon.gpuDeviceUsage * 100))
                    .font(NotchFont.pixel(12, weight: 700))
                    .foregroundStyle(style.foreground)
            }

            MacmonSparklineBarView(samples: mon.gpuHistory, tint: style.foreground)
                .frame(height: 18)

            VStack(spacing: 3) {
                clusterMeterRow(label: "REND", ratio: mon.gpuRendererUsage, style: style)
                HStack {
                    Text("VRAM")
                        .font(.system(size: 7.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(style.foregroundMuted)
                    Spacer()
                    Text(String(format: "%.0f MB / %.1f GB", mon.gpuInUseMemoryMB, mon.gpuAllocMemoryMB / 1024.0))
                        .font(.system(size: 7.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(style.foreground)
                        .lineLimit(1)
                }
            }
        }
        .padding(8)
        .notchCard(style, cornerRadius: 10)
    }

    // MARK: - 3A. Memory & Swap Card

    private var memorySwapCard: some View {
        let style = memoryStyle

        return VStack(alignment: .leading, spacing: 4.5) {
            HStack {
                Text("MEMORY")
                    .font(NotchFont.pixel(9, weight: 700))
                    .tracking(0.4)
                    .foregroundStyle(style.label)
                Spacer()
                Text(String(format: "%.1f/%.0fG", mon.ramUsedGB, mon.ramTotalGB))
                    .font(NotchFont.pixel(11, weight: 700))
                    .foregroundStyle(style.foreground)
            }

            MacmonSparklineBarView(samples: mon.ramHistory, tint: style.foreground)
                .frame(height: 16)

            HStack(spacing: 6) {
                Text(String(format: "W:%.1fG", mon.ramWiredGB))
                Text(String(format: "C:%.1fG", mon.ramCompressedGB))
                Spacer(minLength: 0)
                Text(String(format: "Swp:%.0fM", mon.swapUsedMB))
            }
            .font(.system(size: 7.5, weight: .regular, design: .monospaced))
            .foregroundStyle(style.foregroundMuted)
            .lineLimit(1)
        }
        .padding(8)
        .notchCard(style, cornerRadius: 10)
    }

    // MARK: - 3B. Power, Thermal & Battery Card

    private var powerThermalCard: some View {
        let style = powerStyle
        let primaryWatts = mon.socPowerWatts > 0.1 ? mon.socPowerWatts : mon.systemLoadWatts

        return VStack(alignment: .leading, spacing: 4.5) {
            HStack {
                Text("POWER · SOC")
                    .font(NotchFont.pixel(9, weight: 700))
                    .tracking(0.4)
                    .foregroundStyle(style.label)
                Spacer()
                Text(String(format: "%.1fW (Sys %.0fW)", primaryWatts, mon.systemLoadWatts))
                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(style.foreground)
                    .lineLimit(1)
            }

            MacmonSparklineBarView(samples: mon.powerHistory, tint: style.foreground)
                .frame(height: 16)

            HStack(spacing: 5) {
                Text("Bat:\(mon.batteryPercent)%")
                Text(mon.isPluggedIn ? (mon.adapterWatts > 0 ? "AC:\(mon.adapterWatts)W" : "AC") : "Batt")
                Spacer(minLength: 0)
                Text(mon.thermalLabel)
            }
            .font(.system(size: 7.5, weight: .regular, design: .monospaced))
            .foregroundStyle(style.foregroundMuted)
            .lineLimit(1)
        }
        .padding(8)
        .notchCard(style, cornerRadius: 10)
    }

    // MARK: - 4. Per-Core CPU Matrix (E0..E1, P0..P7) + Disk & Net Uplink

    private var perCoreMatrixCard: some View {
        let style = stripStyle

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("PER-CORE UTILIZATION (\(mon.eCoreCount) EFFICIENCY · \(mon.pCoreCount) PERFORMANCE)")
                    .font(.system(size: 7.5, weight: .semibold))
                    .tracking(0.4)
                    .foregroundStyle(style.foregroundMuted)
                    .lineLimit(1)
                Spacer()
                Text(String(format: "SSD %.0f/%.0f GB · ↑%@", mon.diskUsedGB, mon.diskTotalGB, SystemMonitorService.formatRate(mon.netUpBytesPerSec)))
                    .font(.system(size: 7.5, weight: .regular, design: .monospaced))
                    .foregroundStyle(style.foregroundMuted)
                    .lineLimit(1)
            }

            HStack(alignment: .bottom, spacing: 4) {
                ForEach(mon.coreLoads) { core in
                    let clampedUsage = max(0.08, min(1.0, core.usage))
                    VStack(spacing: 2) {
                        Canvas { context, size in
                            let bgRect = CGRect(origin: .zero, size: size)
                            context.fill(Path(roundedRect: bgRect, cornerRadius: 2.5), with: .color(style.edge))
                            let fillHeight = max(2, size.height * clampedUsage)
                            let fgRect = CGRect(x: 0, y: size.height - fillHeight, width: size.width, height: fillHeight)
                            let barColor = core.isEfficiency ? style.foreground.opacity(0.65) : style.label
                            context.fill(Path(roundedRect: fgRect, cornerRadius: 2.5), with: .color(barColor))
                        }
                        .frame(height: 22)

                        Text(core.label)
                            .font(.system(size: 7, weight: .medium, design: .monospaced))
                            .foregroundStyle(core.isEfficiency ? style.foregroundMuted : style.foreground)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(8)
        .notchCard(style, cornerRadius: 10)
    }

    // MARK: - Reusable Subcomponents

    private func clusterMeterRow(label: String, ratio: Double, style: NotchCardStyle) -> some View {
        let clampedRatio = max(0, min(1, ratio))
        return HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 7.5, weight: .medium, design: .monospaced))
                .foregroundStyle(style.foregroundMuted)
                .frame(width: 30, alignment: .leading)

            Canvas { context, size in
                let radius = size.height / 2
                context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: radius), with: .color(style.edge))
                let fillWidth = max(2, size.width * clampedRatio)
                context.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: fillWidth, height: size.height), cornerRadius: radius), with: .color(style.chip))
            }
            .frame(height: 3.5)

            Text(String(format: "%2.0f%%", ratio * 100))
                .font(.system(size: 7.5, weight: .medium, design: .monospaced))
                .foregroundStyle(style.foreground)
                .frame(width: 24, alignment: .trailing)
        }
    }
}

/// Vertical bar sparkline matching `macmon`, drawn in a single lightweight `Canvas` to eliminate
/// per-bar SwiftUI view diffing and nested `GeometryReader` layout passes on every telemetry tick.
private struct MacmonSparklineBarView: View, Equatable {
    let samples: [Double]
    let tint: Color
    private let maxCount = 22

    var body: some View {
        Canvas { context, size in
            let spacing: CGFloat = 1.5
            let totalSpacing = spacing * CGFloat(maxCount - 1)
            let barWidth = max(1, (size.width - totalSpacing) / CGFloat(maxCount))
            let tailCount = min(samples.count, maxCount)
            let padCount = maxCount - tailCount
            let startOffset = samples.count - tailCount

            for idx in 0..<maxCount {
                let rawValue = idx < padCount ? 0.0 : samples[startOffset + (idx - padCount)]
                let clamped = max(0.04, min(1.0, rawValue))
                let isLatest = idx == maxCount - 1
                let alpha = isLatest ? 1.0 : (0.30 + 0.55 * clamped)
                let barHeight = max(2, size.height * CGFloat(clamped))
                let x = CGFloat(idx) * (barWidth + spacing)
                let rect = CGRect(x: x, y: size.height - barHeight, width: barWidth, height: barHeight)
                context.fill(Path(roundedRect: rect, cornerRadius: 1.2), with: .color(tint.opacity(alpha)))
            }
        }
    }
}
