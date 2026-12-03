import AppKit
import SwiftUI

public struct ClipboardTabView: View {
    @ObservedObject var clipboard: ClipboardService
    private let useScrollContainer: Bool

    @State private var copiedFeedbackID: UUID?
    @State private var copiedResetTask: Task<Void, Never>?
    @State private var parkedFeedbackID: UUID?
    @State private var parkedResetTask: Task<Void, Never>?

    // Rows sit cleanly on the glass; the row just copied flashes as a saffron card
    private let rowStyle = NotchCardStyle.graphite
    private let copiedStyle = NotchCardStyle.saffron

    @MainActor
    public init(clipboard: ClipboardService? = nil, useScrollContainer: Bool = true) {
        _clipboard = ObservedObject(wrappedValue: clipboard ?? .shared)
        self.useScrollContainer = useScrollContainer
    }

    public var body: some View {
        let style = rowStyle

        VStack(spacing: 6) {
            // Top Bar: Search + Filter (All | Img | Text) + Clear
            HStack(spacing: 5) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10))
                        .foregroundStyle(style.foregroundMuted)

                    TextField("Search clips…", text: $clipboard.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 10.5))
                        .foregroundStyle(style.foreground)

                    if !clipboard.searchQuery.isEmpty {
                        Button {
                            clipboard.searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(style.foregroundMuted)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear Search")
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .notchCard(style, cornerRadius: 8, edge: 0)

                // Compact Filter Capsule: All / Img / Text
                HStack(spacing: 1.5) {
                    filterChip(.all, label: "All")
                    filterChip(.images, label: "Img")
                    filterChip(.text, label: "Text")
                }
                .padding(2)
                .background(Color.black.opacity(0.32), in: .capsule)

                Button {
                    clipboard.clearUnpinned()
                } label: {
                    Text("Clear")
                        .font(NotchFont.pixel(9.5, weight: 600))
                        .foregroundStyle(style.foreground)
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 4)
                        .notchCard(style, cornerRadius: 7, edge: 1.5)
                }
                .buttonStyle(.plain)
                .help("Clear unpinned clips")
            }
            .frame(height: 24)

            if clipboard.isMonitoringPaused {
                HStack(spacing: 6) {
                    Image(systemName: "pause.circle.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(NotchTheme.Palette.saffron)
                    Text("Clipboard monitoring is paused")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(NotchTheme.Palette.creamDim)
                    Spacer(minLength: 4)
                    Button {
                        clipboard.isMonitoringPaused = false
                    } label: {
                        Text("Resume")
                            .font(NotchFont.pixel(8.5, weight: 700))
                            .foregroundStyle(NotchCardStyle.saffron.foreground)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(NotchCardStyle.saffron.surface))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .notchCard(style, cornerRadius: 8, edge: 1)
            }

            // Rich Clipboard List (Images + Text / URLs / Code)
            if clipboard.filteredItems.isEmpty {
                emptyStateView
            } else if useScrollContainer {
                ScrollView(.vertical) {
                    clipRowsStack
                }
                .scrollIndicators(.hidden)
            } else {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .top) {
                        clipRowsStack
                    }
                    .clipped()
            }
        }
        .onDisappear {
            copiedResetTask?.cancel()
            copiedResetTask = nil
            parkedResetTask?.cancel()
            parkedResetTask = nil
        }
    }

    private func filterChip(_ filter: ClipboardFilter, label: String) -> some View {
        let active = clipboard.activeFilter == filter
        return Button {
            withAnimation(.snappy(duration: 0.14)) {
                clipboard.activeFilter = filter
            }
        } label: {
            Text(label)
                .font(NotchFont.pixel(8.5, weight: 600))
                .foregroundStyle(active ? NotchCardStyle.cream.foreground : NotchTheme.Palette.creamDim)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 3)
                .background(active ? NotchCardStyle.cream.surface : Color.clear, in: .capsule)
        }
        .buttonStyle(.plain)
    }

    private var emptyStateView: some View {
        VStack(spacing: 4) {
            Spacer()
            Image(systemName: clipboard.activeFilter == .images ? "photo.on.rectangle.angled" : "doc.on.clipboard")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(NotchTheme.Palette.saffron.opacity(0.85))
            Text(clipboard.activeFilter == .images ? "No screenshots or images yet" : "Clipboard is empty")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(rowStyle.foregroundMuted)
            if clipboard.activeFilter == .images {
                Text("Press ⌘⌃⇧4 or copy any image — preview & convert right here")
                    .font(.system(size: 9))
                    .foregroundStyle(rowStyle.foregroundMuted.opacity(0.75))
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var clipRowsStack: some View {
        LazyVStack(spacing: 0) {
            ForEach(clipboard.filteredItems) { entry in
                if entry.isImage {
                    imageRow(entry)
                } else {
                    textRow(entry)
                }
            }
        }
        .padding(.bottom, 2)
    }

    // MARK: - Rich Image & Screenshot Row

    private func imageRow(_ entry: ClipboardEntry) -> some View {
        let isCopied = copiedFeedbackID == entry.id
        let isParked = parkedFeedbackID == entry.id
        let rowCard = isCopied ? copiedStyle : rowStyle
        let thumb = clipboard.thumbnail(for: entry)

        return HStack(spacing: 8) {
            // Left: Crisp Rounded Image / Screenshot Preview Thumbnail
            ZStack(alignment: .topTrailing) {
                if let thumb {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 48, height: 34)
                        .clipShape(.rect(cornerRadius: 6, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(
                                    isCopied ? rowCard.edge : NotchTheme.Palette.cream.opacity(0.22),
                                    lineWidth: 0.8
                                )
                        }
                } else {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.black.opacity(0.35))
                        .frame(width: 48, height: 34)
                        .overlay {
                            Image(systemName: "photo")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(NotchTheme.Palette.creamDim)
                        }
                }

                if isCopied {
                    Image(systemName: "checkmark")
                        .font(.system(size: 7.5, weight: .black))
                        .foregroundStyle(NotchTheme.Palette.cream)
                        .frame(width: 14, height: 14)
                        .background(NotchCardStyle.teal.surface, in: .circle)
                        .offset(x: 3, y: -3)
                } else if entry.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(NotchCardStyle.saffron.foreground)
                        .frame(width: 13, height: 13)
                        .background(NotchCardStyle.saffron.surface, in: .circle)
                        .offset(x: 3, y: -3)
                }
            }
            .frame(width: 48, height: 34)

            // Center: Title + Pixel Dimensions & Byte Size
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.text)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(rowCard.foreground)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 4) {
                    Text("PNG")
                        .font(NotchFont.pixel(7.5, weight: 600))
                        .foregroundStyle(isCopied ? NotchCardStyle.cream.foreground : NotchTheme.Palette.saffron)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(
                            isCopied ? NotchCardStyle.cream.surface : Color.black.opacity(0.30),
                            in: .rect(cornerRadius: 3.5, style: .continuous)
                        )

                    Text(imageSubtitle(for: entry))
                        .font(.system(size: 9, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(rowCard.foregroundMuted)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Right: Direct Convert (Ember Glass Notch Converter) + Park to Shelf + Pin + Delete
            HStack(spacing: 5) {
                Button {
                    clipboard.convertImageEntry(entry)
                } label: {
                    let btnStyle: NotchCardStyle = isCopied ? .cream : .saffron
                    HStack(spacing: 3.5) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 8.5, weight: .bold))
                        Text("Convert")
                            .font(NotchFont.pixel(9, weight: 600))
                    }
                    .foregroundStyle(btnStyle.foreground)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .notchCard(btnStyle, cornerRadius: 6.5, edge: 1.5)
                }
                .buttonStyle(.plain)
                .help("Convert image offline (JPG, WEBP, HEIC, PDF, Tools…)")

                Button {
                    if clipboard.parkImageEntryOnShelf(entry) {
                        triggerParkedFeedback(for: entry.id)
                    }
                } label: {
                    Image(systemName: isParked ? "checkmark" : "tray.and.arrow.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(isParked ? NotchTheme.Palette.cream : rowCard.foreground)
                        .frame(width: 21, height: 21)
                        .background(
                            isParked ? NotchCardStyle.teal.surface : Color.black.opacity(0.28),
                            in: .rect(cornerRadius: 6, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Park image on Shelf")
                .help("Park on File Shelf")

                Button {
                    clipboard.togglePin(entry)
                } label: {
                    Image(systemName: entry.isPinned ? "pin.slash" : "pin")
                        .font(.system(size: 9.5))
                        .foregroundStyle(rowCard.foregroundMuted)
                        .frame(width: 16, height: 20)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(entry.isPinned ? "Unpin image clip" : "Pin image clip")

                Button {
                    clipboard.deleteItem(entry)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9))
                        .foregroundStyle(rowCard.foregroundMuted)
                        .frame(width: 16, height: 20)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete image clip")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background {
            if isCopied {
                Color.clear.notchCard(rowCard, cornerRadius: 8, edge: 1.5)
            }
        }
        .overlay(alignment: .bottom) {
            if !isCopied {
                NotchHairline()
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            triggerCopy(entry)
        }
        .onAppear {
            clipboard.requestThumbnailIfNeeded(for: entry)
        }
        .contextMenu {
            Button("Convert Image…", systemImage: "arrow.triangle.2.circlepath") {
                clipboard.convertImageEntry(entry)
            }
            Button("Park on File Shelf", systemImage: "tray.and.arrow.down.fill") {
                if clipboard.parkImageEntryOnShelf(entry) {
                    triggerParkedFeedback(for: entry.id)
                }
            }
            Button("Quick Look", systemImage: "eye") {
                clipboard.quickLookImageEntry(entry)
            }
            Divider()
            Button("Copy Image", systemImage: "doc.on.doc") {
                triggerCopy(entry)
            }
            Button("Reveal in Finder", systemImage: "folder") {
                clipboard.revealImageEntryInFinder(entry)
            }
            Divider()
            Button(entry.isPinned ? "Unpin" : "Pin Clip", systemImage: entry.isPinned ? "pin.slash" : "pin") {
                clipboard.togglePin(entry)
            }
            Button("Delete Clip", systemImage: "trash", role: .destructive) {
                clipboard.deleteItem(entry)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Image clip: \(entry.text), \(imageSubtitle(for: entry))")
        .accessibilityAddTraits(.isButton)
    }

    // MARK: - Text / URL / Code Row

    private func textRow(_ entry: ClipboardEntry) -> some View {
        let isCopied = copiedFeedbackID == entry.id
        let rowCard = isCopied ? copiedStyle : rowStyle

        return HStack(spacing: 8) {
            Image(systemName: textKindIcon(for: entry, isCopied: isCopied))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(isCopied ? rowCard.foreground : (entry.isPinned ? NotchTheme.Palette.saffron : rowCard.foregroundMuted))
                .frame(width: 14)

            Text(entry.text.replacingOccurrences(of: "\n", with: " ↵ "))
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(rowCard.foreground)
                .lineLimit(1)

            Spacer()

            Button {
                clipboard.togglePin(entry)
            } label: {
                Image(systemName: entry.isPinned ? "pin.slash" : "pin")
                    .font(.system(size: 9.5))
                    .foregroundStyle(rowCard.foregroundMuted)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(entry.isPinned ? "Unpin clip" : "Pin clip")

            Button {
                clipboard.deleteItem(entry)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9))
                    .foregroundStyle(rowCard.foregroundMuted)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete clip")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background {
            if isCopied {
                Color.clear.notchCard(rowCard, cornerRadius: 8, edge: 1.5)
            }
        }
        .overlay(alignment: .bottom) {
            if !isCopied {
                NotchHairline()
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            triggerCopy(entry)
        }
        .accessibilityAddTraits(.isButton)
    }

    private func textKindIcon(for entry: ClipboardEntry, isCopied: Bool) -> String {
        if isCopied { return "checkmark" }
        if entry.isPinned { return "pin.fill" }
        switch entry.kind {
        case "url": return "link"
        case "code": return "chevron.left.forwardslash.chevron.right"
        default: return "doc.on.clipboard"
        }
    }

    private func imageSubtitle(for entry: ClipboardEntry) -> String {
        var parts: [String] = []
        if let dims = entry.dimensionsText { parts.append(dims) }
        if let size = entry.formattedByteSize { parts.append(size) }
        return parts.joined(separator: " · ")
    }

    private func triggerCopy(_ entry: ClipboardEntry) {
        clipboard.copyItem(entry)
        copiedFeedbackID = entry.id
        copiedResetTask?.cancel()
        copiedResetTask = Task {
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            if copiedFeedbackID == entry.id {
                copiedFeedbackID = nil
            }
        }
    }

    private func triggerParkedFeedback(for id: UUID) {
        parkedFeedbackID = id
        parkedResetTask?.cancel()
        parkedResetTask = Task {
            try? await Task.sleep(for: .milliseconds(1100))
            guard !Task.isCancelled else { return }
            if parkedFeedbackID == id {
                parkedFeedbackID = nil
            }
        }
    }
}
