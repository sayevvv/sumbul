import AppKit
import SwiftUI
import Testing
@testable import MyNotch

/// Renders the Agents tab and the notch pill with known agents to PNGs, so the layout can be looked at
/// without a notch on screen. Set SUMBUL_RENDER_DIR to keep the images.
@MainActor
@Suite("Agents tab rendering")
struct AgentsTabRenderTests {
    private func session(_ kind: AgentKind, _ activity: AgentActivity, title: String? = nil, workspace: String, host: String, minutesAgo: Double) -> AgentSession {
        AgentSession(id: "\(kind)-\(workspace)-\(activity)", kind: kind, name: kind.displayName, title: title, workspace: workspace,
                     host: host, hostBundlePath: nil, pid: 1, activity: activity, source: .process,
                     since: Date().addingTimeInterval(-minutesAgo * 60))
    }

    private func render<V: View>(_ view: V, size: CGSize, name: String) throws -> NSImage {
        let framed = view
            .frame(width: size.width, height: size.height)
            .background(Color(red: 0.14, green: 0.13, blue: 0.13))
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: framed)
        renderer.scale = 2
        let image = try #require(renderer.nsImage)
        if let dir = ProcessInfo.processInfo.environment["SUMBUL_RENDER_DIR"],
           let tiff = image.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
        return image
    }

    @Test func tabWithManyAgents() throws {
        AgentMonitorService.shared.injectForTesting([
            session(.cursor, .waiting, title: "Run npm install?", workspace: "web", host: "Cursor", minutesAgo: 0.5),
            session(.claudeCode, .working, title: "AI agent detection", workspace: "mynotch", host: "Claude app", minutesAgo: 22),
            session(.codex, .working, workspace: "api", host: "Ghostty", minutesAgo: 3),
            session(.antigravity, .idle, workspace: "SQUAD", host: "Antigravity", minutesAgo: 40),
            session(.copilot, .idle, workspace: "SUPERAPP", host: "VS Code", minutesAgo: 5),
            session(.gemini, .idle, workspace: "~", host: "Terminal", minutesAgo: 9)
        ])
        let device = DeviceNotchManager.shared
        // Content area of the expanded notch: full width minus the 14pt gutters, height minus the nav bar
        let size = CGSize(width: device.expandedSize.width - 28, height: device.expandedHeight(for: .agents) - 76)
        let image = try render(AgentsTabView().padding(.horizontal, 0), size: size, name: "agents-tab")
        #expect(image.size.width > 0)
    }

    @Test func emptyTab() throws {
        AgentMonitorService.shared.injectForTesting([])
        let image = try render(AgentsTabView(), size: CGSize(width: 416, height: 218), name: "agents-empty")
        #expect(image.size.width > 0)
    }

    @Test func pills() throws {
        let claude = session(.claudeCode, .working, workspace: "mynotch", host: "Claude app", minutesAgo: 1)
        let codex = session(.codex, .working, workspace: "api", host: "Ghostty", minutesAgo: 1)
        AgentMonitorService.shared.injectForTesting([claude, codex])
        _ = try render(AgentNotchPill(), size: CGSize(width: AgentNotchPill.width, height: 24), name: "pill-working")
        AgentMonitorService.shared.injectForTesting([session(.cursor, .waiting, workspace: "web", host: "Cursor", minutesAgo: 1), claude])
        _ = try render(AgentNotchPill(), size: CGSize(width: AgentNotchPill.width, height: 24), name: "pill-waiting")
        var done = codex
        done.activity = .idle
        AgentMonitorService.shared.injectForTesting([claude], finished: done)
        #expect(AgentMonitorService.shared.pillSession?.kind == .codex)
        _ = try render(AgentNotchPill(), size: CGSize(width: AgentNotchPill.width, height: 24), name: "pill-done")
    }
}
