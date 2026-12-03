import AppKit
import SwiftUI

/// Temporary File Shelf / Tray tab inside Sumbul's Ember Glass notch.
/// Default mode is strictly one-by-one; click `Select` to enter explicit multi-select mode
/// (single click toggles, ⇧-click selects range, ⌘A selects all, `Done`/`Esc` exits).
/// Also hosts the 3-zone drop overlay (`Shelf`, `Convert`, `AirDrop`) and Sumbul's native
/// in-Notch Ember Glass file converter panel.
public struct ShelfTabView: View {
    @ObservedObject var shelf = FileShelfService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let enableNativeDragOverlays: Bool

    public init(enableNativeDragOverlays: Bool = true) {
        self.enableNativeDragOverlays = enableNativeDragOverlays
    }

    public var body: some View {
        ZStack {
            if shelf.isReceivingExternalDrop {
                ShelfDropOverlayView(activeTarget: shelf.activeDropTarget)
                    .transition(.opacity.combined(with: .scale(scale: 0.97)))
            } else if shelf.isConvertPanelActive {
                NotchConvertPanelView(shelf: shelf)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            } else {
                VStack(spacing: 7) {
                    headerToolbar

                    if shelf.items.isEmpty {
                        emptyDropZone
                    } else {
                        shelfTileStrip
                    }
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.85), value: shelf.isReceivingExternalDrop)
        .animation(reduceMotion ? nil : .spring(response: 0.18, dampingFraction: 0.85), value: shelf.activeDropTarget)
        .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.86), value: shelf.isConvertPanelActive)
        .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: shelf.isSelectionMode)
        .onAppear {
            shelf.ensureLoaded()
            shelf.reconcileExistingFiles()
        }
    }

    // MARK: - Header Toolbar (Default One-by-One vs Explicit Select Mode)

    private var headerToolbar: some View {
        let selecting = shelf.isSelectionMode
        let selectedCount = shelf.selectedIDs.count
        let hasSel = shelf.hasSelection

        return HStack(spacing: 5) {
            // Left: Status feedback / Selection badge / Shelf title
            HStack(spacing: 5) {
                if let status = shelf.statusMessage {
                    Text(status)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(NotchTheme.Palette.cream)
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(NotchCardStyle.teal.surface, in: .capsule)
                        .transition(.opacity)
                } else if selecting {
                    Text(hasSel ? "\(selectedCount) SELECTED" : "SELECT ITEMS")
                        .font(NotchFont.pixel(9.5, weight: 600))
                        .foregroundStyle(hasSel ? NotchCardStyle.saffron.foreground : NotchTheme.Palette.saffron)
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            hasSel ? NotchCardStyle.saffron.surface : NotchCardStyle.graphite.surface,
                            in: .capsule
                        )

                    Button {
                        withAnimation(.snappy(duration: 0.16)) {
                            shelf.toggleSelectAll()
                        }
                    } label: {
                        Text(shelf.isAllSelected ? "None" : "All")
                            .font(NotchFont.pixel(9, weight: 600))
                            .foregroundStyle(NotchTheme.Palette.cream)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 3.5)
                            .background(NotchCardStyle.graphite.surface, in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .help(shelf.isAllSelected ? "Clear selection" : "Select all items (⌘A)")
                } else {
                    Text("SHELF")
                        .font(NotchFont.pixel(10, weight: 600))
                        .foregroundStyle(NotchTheme.Palette.saffron)
                        .tracking(0.5)

                    if !shelf.items.isEmpty {
                        Text("\(shelf.items.count) · \(FileByteFormatter.string(fromByteCount: shelf.totalCachedBytes))")
                            .font(.system(size: 9.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(NotchTheme.Palette.creamDim)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 4)

            if !shelf.items.isEmpty {
                if selecting {
                    // Explicit Selection Mode Controls
                    let dragStyle: NotchCardStyle = hasSel ? .saffron : .graphite
                    HStack(spacing: 4) {
                        Image(systemName: "hand.draw.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                        Text(hasSel ? "Drag \(selectedCount)" : "Drag")
                            .font(NotchFont.pixel(9.5, weight: 600))
                    }
                    .foregroundStyle(hasSel ? dragStyle.foreground : NotchTheme.Palette.creamDim)
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 4)
                    .notchCard(dragStyle, cornerRadius: 7, edge: 1.5)
                    .opacity(hasSel ? 1.0 : 0.45)
                    .overlay {
                        if enableNativeDragOverlays && hasSel {
                            ShelfDragSourceOverlay(
                                urlsProvider: { FileShelfService.shared.selectedURLs },
                                previewImageProvider: {
                                    let source = FileShelfService.shared
                                    return source.selectedItems.first.map { source.thumbnail(for: $0) }
                                },
                                onDragBegan: {
                                    NotchViewModel.shared.beginShelfDragOut()
                                },
                                onDragEnded: { _ in
                                    NotchViewModel.shared.endShelfDragOut()
                                }
                            )
                        }
                    }
                    .help(hasSel ? "Drag \(selectedCount) selected files into any app or folder" : "Select files to drag together")

                    toolbarIconButton(
                        symbol: "airplayaudio",
                        label: "AirDrop \(selectedCount) selected",
                        disabled: !hasSel
                    ) {
                        shelf.airDrop(urls: shelf.selectedURLs)
                    }

                    toolbarIconButton(
                        symbol: "doc.zipper",
                        label: "Zip \(selectedCount) selected",
                        disabled: !hasSel
                    ) {
                        shelf.zipItems(urls: shelf.selectedURLs)
                    }

                    toolbarIconButton(
                        symbol: "doc.on.doc",
                        label: "Copy \(selectedCount) selected files",
                        disabled: !hasSel
                    ) {
                        shelf.copyFiles(urls: shelf.selectedURLs)
                    }

                    toolbarIconButton(
                        symbol: "trash",
                        label: "Remove \(selectedCount) selected from shelf",
                        tint: Color(red: 1.0, green: 0.72, blue: 0.72),
                        disabled: !hasSel
                    ) {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                            shelf.removeSelected()
                        }
                    }

                    Button {
                        withAnimation(.snappy(duration: 0.16)) {
                            shelf.exitSelectionMode()
                        }
                    } label: {
                        Text("Done")
                            .font(NotchFont.pixel(9.5, weight: 600))
                            .foregroundStyle(NotchCardStyle.cream.foreground)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .notchCard(.cream, cornerRadius: 7, edge: 1.5)
                    }
                    .buttonStyle(.plain)
                    .help("Exit selection mode (Esc)")
                } else {
                    // Default One-by-One Mode Controls (with explicit Select toggle button)
                    Button {
                        withAnimation(.snappy(duration: 0.16)) {
                            shelf.enterSelectionMode()
                        }
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: "checkmark.circle")
                                .font(.system(size: 9, weight: .semibold))
                            Text("Select")
                                .font(NotchFont.pixel(9.5, weight: 600))
                        }
                        .foregroundStyle(NotchTheme.Palette.cream)
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 4)
                        .notchCard(.graphite, cornerRadius: 7, edge: 1.5)
                    }
                    .buttonStyle(.plain)
                    .help("Select multiple files (⌘A)")

                    HStack(spacing: 4) {
                        Image(systemName: "hand.draw.fill")
                            .font(.system(size: 9, weight: .semibold))
                        Text("Drag All")
                            .font(NotchFont.pixel(9.5, weight: 600))
                    }
                    .foregroundStyle(NotchCardStyle.saffron.foreground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .notchCard(.saffron, cornerRadius: 7, edge: 1.5)
                    .overlay {
                        if enableNativeDragOverlays {
                            ShelfDragSourceOverlay(
                                urlsProvider: { FileShelfService.shared.validItemURLs },
                                previewImageProvider: {
                                    let source = FileShelfService.shared
                                    return source.items.first.map { source.thumbnail(for: $0) }
                                },
                                onDragBegan: {
                                    NotchViewModel.shared.beginShelfDragOut()
                                },
                                onDragEnded: { _ in
                                    NotchViewModel.shared.endShelfDragOut()
                                }
                            )
                        }
                    }
                    .help("Drag all parked files into any app or folder")

                    toolbarIconButton(
                        symbol: "airplayaudio",
                        label: "AirDrop all shelf files"
                    ) {
                        shelf.airDrop(urls: shelf.validItemURLs)
                    }

                    toolbarIconButton(
                        symbol: "doc.zipper",
                        label: "Zip all shelf files"
                    ) {
                        shelf.zipItems(urls: shelf.validItemURLs)
                    }

                    toolbarIconButton(symbol: "plus", label: "Add files to shelf") {
                        shelf.presentAddFilesPanel()
                    }

                    toolbarIconButton(
                        symbol: "trash",
                        label: "Clear unpinned shelf references",
                        tint: NotchTheme.Palette.creamDim
                    ) {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                            shelf.clearUnpinned()
                        }
                    }
                }
            } else {
                toolbarIconButton(symbol: "plus", label: "Add files to shelf") {
                    shelf.presentAddFilesPanel()
                }
            }
        }
        .frame(height: 24)
    }

    private func toolbarIconButton(
        symbol: String,
        label: String,
        tint: Color = NotchTheme.Palette.cream,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 22, height: 22)
                .background(NotchCardStyle.graphite.surface, in: .rect(cornerRadius: 6, style: .continuous))
                .opacity(disabled ? 0.38 : 1.0)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(label)
        .help(label)
    }

    // MARK: - Empty Drop Zone

    private var emptyDropZone: some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(NotchCardStyle.graphite.surface)
                    .frame(width: 34, height: 34)
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(NotchTheme.Palette.saffron)
            }

            VStack(spacing: 2) {
                Text("DROP FILES TO PARK OR CONVERT")
                    .font(NotchFont.pixel(11, weight: 600))
                    .foregroundStyle(NotchTheme.Palette.cream)
                    .tracking(0.4)

                Text("Drag files onto the notch to park across Spaces, convert offline, or send via AirDrop.")
                    .font(.system(size: 9.5))
                    .foregroundStyle(NotchTheme.Palette.creamDim)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }

            Button {
                shelf.presentAddFilesPanel()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(.system(size: 9, weight: .bold))
                    Text("Add Files")
                        .font(NotchFont.pixel(9.5, weight: 600))
                }
                .foregroundStyle(NotchCardStyle.cream.foreground)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .notchCard(.cream, cornerRadius: 8, edge: 1.5)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.black.opacity(0.18))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            NotchTheme.Palette.cream.opacity(0.22),
                            style: StrokeStyle(lineWidth: 1, dash: [5, 4])
                        )
                }
        }
    }

    // MARK: - Shelf Tile Strip

    @ViewBuilder
    private var shelfTileStrip: some View {
        let strip = HStack(spacing: 8) {
            ForEach(shelf.items) { item in
                let isSelected = shelf.isSelected(item.id)
                let batchURLs = (shelf.isSelectionMode && isSelected && shelf.selectedIDs.count > 1)
                    ? shelf.selectedURLs
                    : [item.url]
                let batchCount = batchURLs.count

                ShelfItemTile(
                    item: item,
                    thumbnail: shelf.thumbnail(for: item),
                    isSelectionMode: shelf.isSelectionMode,
                    isSelected: isSelected,
                    selectedBatchCount: isSelected ? shelf.selectedIDs.count : 0,
                    enableNativeDragOverlay: enableNativeDragOverlays,
                    dragURLsProvider: {
                        FileShelfService.shared.dragURLs(startingFrom: item)
                    },
                    onAppearRequestThumb: {
                        shelf.requestThumbnailIfNeeded(for: item)
                    },
                    onClickSelect: { shiftHeld in
                        guard shelf.isSelectionMode else { return }
                        withAnimation(.snappy(duration: 0.14)) {
                            shelf.handleTileClick(id: item.id, shiftHeld: shiftHeld)
                        }
                    },
                    onTogglePin: {
                        withAnimation(.spring(response: 0.22, dampingFraction: 0.84)) {
                            shelf.togglePin(id: item.id)
                        }
                    },
                    onConvert: {
                        shelf.beginInlineConvert(urls: batchURLs)
                    },
                    onAirDrop: {
                        shelf.airDrop(urls: batchURLs)
                    },
                    onZip: {
                        shelf.zipItems(urls: batchURLs)
                    },
                    onQuickLook: {
                        shelf.quickLook(urls: batchURLs)
                    },
                    onCopyFile: {
                        shelf.copyFiles(urls: batchURLs)
                    },
                    onCopyPath: {
                        shelf.copyPaths(urls: batchURLs)
                    },
                    onReveal: {
                        shelf.revealInFinder(urls: batchURLs)
                    },
                    onRemove: {
                        withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                            if shelf.isSelectionMode && isSelected && batchCount > 1 {
                                shelf.removeSelected()
                            } else {
                                shelf.remove(id: item.id)
                            }
                        }
                    }
                )
            }
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 1)

        if shelf.items.count <= 4 {
            strip
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                strip
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Single Shelf Item Tile (One-by-One Default, Selectable Only in Select Mode)

private struct ShelfItemTile: View {
    let item: ShelfItem
    let thumbnail: NSImage
    let isSelectionMode: Bool
    let isSelected: Bool
    let selectedBatchCount: Int
    let enableNativeDragOverlay: Bool
    let dragURLsProvider: () -> [URL]
    let onAppearRequestThumb: () -> Void
    let onClickSelect: (Bool) -> Void
    let onTogglePin: () -> Void
    let onConvert: () -> Void
    let onAirDrop: () -> Void
    let onZip: () -> Void
    let onQuickLook: () -> Void
    let onCopyFile: () -> Void
    let onCopyPath: () -> Void
    let onReveal: () -> Void
    let onRemove: () -> Void

    @State private var isHovered = false

    private let tileStyle = NotchCardStyle.graphite

    var body: some View {
        let isBatchContext = isSelectionMode && isSelected && selectedBatchCount > 1

        ZStack {
            // Draggable tile body
            VStack(spacing: 5) {
                ZStack(alignment: .bottomTrailing) {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 48, height: 48)
                        .clipShape(.rect(cornerRadius: 9, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(
                                    isSelected ? NotchTheme.Palette.saffron.opacity(0.65) : NotchTheme.Palette.cream.opacity(0.16),
                                    lineWidth: isSelected ? 1.1 : 0.8
                                )
                        }

                    // Compact extension tag
                    Text(item.fileExtension)
                        .font(NotchFont.pixel(7.5, weight: 600))
                        .foregroundStyle(NotchCardStyle.cream.foreground)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1.5)
                        .background(NotchCardStyle.cream.surface, in: .rect(cornerRadius: 4, style: .continuous))
                        .offset(x: 4, y: 3)
                }
                .padding(.top, 10)

                VStack(spacing: 1) {
                    Text(item.fileName)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(tileStyle.foreground)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text(item.formattedSize)
                        .font(.system(size: 8.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(tileStyle.foregroundMuted)
                        .lineLimit(1)
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 7)
            }
            .frame(width: 96, height: 112)
            .notchCard(tileStyle, cornerRadius: 11, edge: 1.5)
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isSelected ? NotchTheme.Palette.saffron.opacity(0.12) : Color.clear)
                    .allowsHitTesting(false)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? NotchTheme.Palette.saffron
                            : (isHovered ? NotchTheme.Palette.cream.opacity(0.45) : (item.isPinned ? NotchTheme.Palette.saffron.opacity(0.35) : Color.clear)),
                        lineWidth: isSelected ? 1.6 : (isHovered ? 1.1 : 0.9)
                    )
            }
            .overlay {
                // Native AppKit drag-out + optional click selection when in Select mode
                if enableNativeDragOverlay {
                    ShelfDragSourceOverlay(
                        urlsProvider: dragURLsProvider,
                        previewImageProvider: { thumbnail },
                        onClick: isSelectionMode ? { modifiers in
                            onClickSelect(modifiers.contains(.shift))
                        } : nil,
                        onDoubleClick: onQuickLook,
                        onDragBegan: {
                            NotchViewModel.shared.beginShelfDragOut()
                        },
                        onDragEnded: { _ in
                            NotchViewModel.shared.endShelfDragOut()
                        }
                    )
                }
            }

            // Top overlay row: Left = selection ring/check ONLY in Select mode; Right = Pin / Remove hover controls
            VStack {
                HStack(alignment: .top) {
                    if isSelectionMode {
                        if isSelected {
                            Button {
                                onClickSelect(false)
                            } label: {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 8.5, weight: .black))
                                    .foregroundStyle(NotchCardStyle.saffron.foreground)
                                    .frame(width: 17, height: 17)
                                    .background(NotchCardStyle.saffron.surface, in: .circle)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Deselect \(item.fileName)")
                        } else {
                            Button {
                                onClickSelect(false)
                            } label: {
                                Circle()
                                    .strokeBorder(NotchTheme.Palette.cream.opacity(0.75), lineWidth: 1.2)
                                    .background(Circle().fill(Color.black.opacity(0.55)))
                                    .frame(width: 16, height: 16)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Select \(item.fileName)")
                        }
                    }

                    Spacer(minLength: 2)

                    if isHovered {
                        HStack(spacing: 3) {
                            miniActionButton(
                                symbol: item.isPinned ? "pin.fill" : "pin",
                                active: item.isPinned,
                                label: item.isPinned ? "Unpin item" : "Pin item",
                                action: onTogglePin
                            )
                            miniActionButton(
                                symbol: "xmark",
                                active: false,
                                label: "Remove \(item.fileName) from shelf",
                                action: onRemove
                            )
                        }
                        .transition(.opacity)
                    } else if item.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(NotchCardStyle.saffron.foreground)
                            .frame(width: 16, height: 16)
                            .background(NotchCardStyle.saffron.surface, in: .circle)
                    }
                }
                .padding(5)

                Spacer()
            }
        }
        .frame(width: 96, height: 112)
        .onHover { hovering in
            isHovered = hovering
        }
        .onAppear(perform: onAppearRequestThumb)
        .contextMenu {
            Button(isBatchContext ? "Convert \(selectedBatchCount) Items…" : "Convert…", systemImage: "arrow.triangle.2.circlepath", action: onConvert)
            Button(isBatchContext ? "AirDrop \(selectedBatchCount) Items" : "Share via AirDrop", systemImage: "airplayaudio", action: onAirDrop)
            Button(isBatchContext ? "Zip \(selectedBatchCount) Items" : "Compress to ZIP", systemImage: "doc.zipper", action: onZip)
            Button("Quick Look", systemImage: "eye", action: onQuickLook)
            Divider()
            Button(isBatchContext ? "Copy \(selectedBatchCount) Files" : "Copy File", systemImage: "doc.on.doc", action: onCopyFile)
            Button(isBatchContext ? "Copy \(selectedBatchCount) Paths" : "Copy Path", systemImage: "link", action: onCopyPath)
            Button("Reveal in Finder", systemImage: "folder", action: onReveal)
            Divider()
            Button(item.isPinned ? "Unpin" : "Pin to Shelf", systemImage: item.isPinned ? "pin.slash" : "pin", action: onTogglePin)
            Button(
                isBatchContext ? "Remove \(selectedBatchCount) from Shelf" : "Remove from Shelf",
                systemImage: "xmark.circle",
                role: .destructive,
                action: onRemove
            )
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.fileName), \(item.formattedSize)\(isSelected ? ", selected" : "")")
        .accessibilityHint(isSelectionMode ? "Click to select, Shift-click for range, or drag out" : "Drag out to another app or double-click for Quick Look")
    }

    private func miniActionButton(
        symbol: String,
        active: Bool,
        label: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(active ? NotchCardStyle.saffron.foreground : NotchTheme.Palette.cream)
                .frame(width: 17, height: 17)
                .background(
                    active ? NotchCardStyle.saffron.surface : Color.black.opacity(0.72),
                    in: .circle
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }
}

// MARK: - 3-Zone Live Notch Drop Overlay (Shelf, Convert, AirDrop)

/// 3-zone Ember Glass drop overlay displayed automatically whenever files are dragged onto the notch.
public struct ShelfDropOverlayView: View {
    public let activeTarget: ShelfDropTarget?

    public init(activeTarget: ShelfDropTarget?) {
        self.activeTarget = activeTarget
    }

    public var body: some View {
        HStack(spacing: 8) {
            // Left / Main Zone (~62%): Park on File Shelf
            mainDropPad(
                title: "DROP TO SHELF",
                subtitle: "Park across Spaces",
                symbol: "tray.and.arrow.down.fill",
                isActive: activeTarget == .shelf,
                activeStyle: .saffron
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Right Column (~38%): Convert (top) + AirDrop (bottom)
            VStack(spacing: 8) {
                compactDropPad(
                    title: "CONVERT",
                    subtitle: "Choose format",
                    symbol: "arrow.triangle.2.circlepath",
                    isActive: activeTarget == .convert,
                    activeStyle: .cream
                )

                compactDropPad(
                    title: "AIRDROP",
                    subtitle: "Send nearby",
                    symbol: "airplayaudio",
                    isActive: activeTarget == .airDrop,
                    activeStyle: .teal
                )
            }
            .frame(width: 148)
            .frame(maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func mainDropPad(
        title: String,
        subtitle: String,
        symbol: String,
        isActive: Bool,
        activeStyle: NotchCardStyle
    ) -> some View {
        let style: NotchCardStyle = isActive ? activeStyle : .graphite
        return VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(isActive ? style.foreground : NotchTheme.Palette.saffron)

            Text(title)
                .font(NotchFont.pixel(11.5, weight: 600))
                .foregroundStyle(style.foreground)
                .tracking(0.4)

            Text(subtitle)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(style.foregroundMuted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .notchCard(style, cornerRadius: 12, edge: isActive ? 2 : 1.5)
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isActive ? NotchTheme.Palette.cream.opacity(0.75) : NotchTheme.Palette.cream.opacity(0.20),
                    style: isActive ? StrokeStyle(lineWidth: 1.4) : StrokeStyle(lineWidth: 1, dash: [4, 3])
                )
        }
        .scaleEffect(isActive ? 1.02 : 1.0)
    }

    private func compactDropPad(
        title: String,
        subtitle: String,
        symbol: String,
        isActive: Bool,
        activeStyle: NotchCardStyle
    ) -> some View {
        let style: NotchCardStyle = isActive ? activeStyle : .graphite
        return HStack(spacing: 9) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isActive ? style.foreground : NotchTheme.Palette.saffron)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(NotchFont.pixel(10.5, weight: 600))
                    .foregroundStyle(style.foreground)
                    .tracking(0.3)

                Text(subtitle)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(style.foregroundMuted)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .notchCard(style, cornerRadius: 11, edge: isActive ? 2 : 1.5)
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(
                    isActive ? NotchTheme.Palette.cream.opacity(0.75) : NotchTheme.Palette.cream.opacity(0.20),
                    style: isActive ? StrokeStyle(lineWidth: 1.4) : StrokeStyle(lineWidth: 1, dash: [4, 3])
                )
        }
        .scaleEffect(isActive ? 1.02 : 1.0)
    }
}

// MARK: - Native In-Notch Ember Glass File Converter Panel

/// Sumbul's native in-Notch offline file converter panel (replaces the old floating wheel cleanly).
public struct NotchConvertPanelView: View {
    @ObservedObject var shelf: FileShelfService

    @MainActor
    public init(shelf: FileShelfService? = nil) {
        _shelf = ObservedObject(wrappedValue: shelf ?? .shared)
    }

    private var sourceTitle: String {
        if shelf.convertURLs.count > 1 {
            return "\(shelf.convertURLs.count) files"
        }
        return shelf.convertURLs.first?.lastPathComponent ?? "File"
    }

    private var sourceSizeLabel: String {
        FileByteFormatter.string(fromByteCount: shelf.convertTotalInputBytes)
    }

    public var body: some View {
        VStack(spacing: 7) {
            topHeaderBar

            if shelf.isConverting {
                convertingView
            } else if let result = shelf.latestConvertResult {
                resultCardView(result)
            } else {
                targetGridView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Header Bar

    private var topHeaderBar: some View {
        HStack(spacing: 6) {
            Button {
                shelf.dismissInlineConvert()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(NotchTheme.Palette.cream)
                    .frame(width: 22, height: 22)
                    .background(NotchCardStyle.graphite.surface, in: .rect(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(shelf.isConverting)
            .opacity(shelf.isConverting ? 0.45 : 1.0)
            .accessibilityLabel("Back to Shelf")
            .help("Back to Shelf (Esc)")

            if let thumb = shelf.convertPreviewThumbnail {
                Image(nsImage: thumb)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: 20, height: 20)
                    .clipShape(.rect(cornerRadius: 5, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(NotchTheme.Palette.cream.opacity(0.22), lineWidth: 0.7)
                    }
            }

            HStack(spacing: 4) {
                Text(sourceTitle)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(NotchTheme.Palette.cream)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Text("· \(sourceSizeLabel)")
                    .font(.system(size: 9.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(NotchTheme.Palette.creamDim)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if !shelf.isConverting && shelf.latestConvertResult == nil {
                modeSwitcher
            } else if shelf.latestConvertResult != nil {
                Button {
                    shelf.dismissInlineConvert()
                } label: {
                    Text("Done")
                        .font(NotchFont.pixel(9.5, weight: 600))
                        .foregroundStyle(NotchCardStyle.cream.foreground)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .notchCard(.cream, cornerRadius: 7, edge: 1.5)
                }
                .buttonStyle(.plain)
                .help("Back to Shelf (Esc)")
            }
        }
        .frame(height: 24)
    }

    private var modeSwitcher: some View {
        HStack(spacing: 2) {
            modePill(.convert, title: "Convert")
            modePill(.tools, title: "Tools")
        }
        .padding(2)
        .background(Color.black.opacity(0.32), in: .capsule)
    }

    private func modePill(_ mode: WheelMode, title: String) -> some View {
        let active = shelf.convertMode == mode
        return Button {
            withAnimation(.snappy(duration: 0.16)) {
                shelf.convertMode = mode
            }
        } label: {
            Text(title)
                .font(NotchFont.pixel(9, weight: 600))
                .foregroundStyle(active ? NotchCardStyle.cream.foreground : NotchTheme.Palette.creamDim)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(active ? NotchCardStyle.cream.surface : Color.clear, in: .capsule)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Target Format / Tools Grid

    private var targetGridView: some View {
        let slices = shelf.convertSlices
        let columnCount = slices.count <= 6 ? 3 : 4
        let columns = Array(repeating: GridItem(.flexible(), spacing: 7), count: columnCount)

        return LazyVGrid(columns: columns, spacing: 7) {
            ForEach(slices) { slice in
                NotchConvertTargetCard(
                    slice: slice,
                    isToolMode: shelf.convertMode == .tools
                ) {
                    shelf.triggerInlineConvert(slice: slice)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    // MARK: - Active Conversion Progress

    private var convertingView: some View {
        VStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .tint(NotchTheme.Palette.saffron)

            Text("CONVERTING TO \(shelf.activeConvertTargetTitle ?? "FILE")…")
                .font(NotchFont.pixel(11, weight: 600))
                .foregroundStyle(NotchTheme.Palette.cream)
                .tracking(0.4)

            Text("Running 100% offline on your Mac")
                .font(.system(size: 9.5))
                .foregroundStyle(NotchTheme.Palette.creamDim)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .notchCard(.graphite, cornerRadius: 12, edge: 1.5)
    }

    // MARK: - Inline Conversion Result Card

    private func resultCardView(_ result: ConversionJobResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(result.isSuccess ? NotchCardStyle.teal.surface : NotchCardStyle.red.surface)
                        .frame(width: 34, height: 34)
                    Image(systemName: result.isSuccess ? "checkmark" : "exclamationmark.triangle.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(NotchTheme.Palette.cream)
                }

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(result.isSuccess ? (result.primaryOutputName ?? result.summaryMessage) : "CONVERSION FAILED")
                        .font(NotchFont.pixel(11, weight: 600))
                        .foregroundStyle(NotchTheme.Palette.cream)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if result.isSuccess {
                        HStack(spacing: 5) {
                            if result.totalInputBytes > 0 && result.totalOutputBytes > 0 {
                                Text("\(FileByteFormatter.string(fromByteCount: result.totalInputBytes)) → \(FileByteFormatter.string(fromByteCount: result.totalOutputBytes))")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(NotchTheme.Palette.creamDim)
                            } else {
                                Text(result.summaryMessage)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(NotchTheme.Palette.creamDim)
                                    .lineLimit(1)
                            }

                            if let delta = result.sizeDeltaPercent {
                                let smaller = delta <= 0
                                Text(smaller ? "\(delta)%" : "+\(delta)%")
                                    .font(.system(size: 9, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(smaller ? NotchTheme.Palette.cream : NotchCardStyle.saffron.foreground)
                                    .padding(.horizontal, 5.5)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        smaller ? NotchCardStyle.teal.surface : NotchCardStyle.saffron.surface,
                                        in: .capsule
                                    )
                            }

                            Text(String(format: "%.1fs", max(0.1, result.durationSeconds)))
                                .font(.system(size: 9))
                                .monospacedDigit()
                                .foregroundStyle(NotchTheme.Palette.creamDim.opacity(0.75))
                        }
                    } else {
                        Text(result.errorMessage ?? "Unable to convert file.")
                            .font(.system(size: 9.5))
                            .foregroundStyle(Color(red: 1.0, green: 0.72, blue: 0.72))
                            .lineLimit(2)
                    }
                }

                Spacer(minLength: 0)
            }

            HStack(spacing: 6) {
                if result.isSuccess && !result.outputURLs.isEmpty {
                    resultActionChip(
                        title: "+ Shelf",
                        symbol: "tray.and.arrow.down.fill",
                        style: .saffron
                    ) {
                        shelf.parkConvertedOutputsOnShelf()
                    }

                    resultActionChip(
                        title: "Reveal",
                        symbol: "folder",
                        style: .cream
                    ) {
                        shelf.revealInFinder(urls: result.outputURLs)
                    }

                    resultActionChip(
                        title: "Copy",
                        symbol: "doc.on.doc",
                        style: .graphite,
                        outlined: true
                    ) {
                        shelf.copyFiles(urls: result.outputURLs)
                        shelf.flashStatus(result.outputURLs.count == 1 ? "Copied file" : "Copied \(result.outputURLs.count) files")
                    }
                }

                resultActionChip(
                    title: result.isSuccess ? "Again" : "Retry",
                    symbol: "arrow.counterclockwise",
                    style: .graphite,
                    outlined: true
                ) {
                    shelf.resetInlineConvertResult()
                }

                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .notchCard(.graphite, cornerRadius: 12, edge: 1.5)
    }

    private func resultActionChip(
        title: String,
        symbol: String,
        style: NotchCardStyle,
        outlined: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 9, weight: .semibold))
                Text(title)
                    .font(NotchFont.pixel(9.5, weight: 600))
            }
            .foregroundStyle(style.foreground)
            .padding(.horizontal, 9)
            .padding(.vertical, 5.5)
            .notchCard(style, cornerRadius: 8, edge: 1.5)
            .overlay {
                if outlined {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(NotchTheme.Palette.cream.opacity(0.20), lineWidth: 0.8)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Single Ember Glass Target Button inside NotchConvertPanelView

private struct NotchConvertTargetCard: View {
    let slice: WheelSliceItem
    let isToolMode: Bool
    let action: () -> Void

    @State private var isHovered = false

    private var activeStyle: NotchCardStyle {
        isToolMode ? .teal : .saffron
    }

    private var descriptor: String {
        switch slice.action {
        case .convertImage(let fmt):
            switch fmt {
            case .jpg: return "Photo"
            case .png: return "Lossless"
            case .webp: return "Web"
            case .heic: return "Apple"
            case .tiff: return "Print"
            case .avif: return "Compact"
            case .bmp: return "Bitmap"
            case .gif: return "Graphic"
            case .ico: return "Icon"
            case .pdf: return "Document"
            case .docx: return "Word"
            }
        case .convertPDF(let fmt):
            switch fmt {
            case .png, .jpg, .heic, .webp, .tiff: return "Pages"
            case .txt, .rtf, .html: return "Text"
            }
        case .convertDocument:
            return "Document"
        case .convertStructuredData:
            return "Data"
        case .convertAudio:
            return "Audio"
        case .convertVideo(let fmt):
            switch fmt {
            case .m4a, .wav: return "Extract"
            case .png: return "Frame"
            case .gif: return "Clip"
            default: return "Video"
            }
        case .extractArchive:
            return "Unpack"
        case .createArchive:
            return "Archive"
        case .encodeBase64File:
            return "Encode"
        case .checksumSHA256:
            return "Hash"
        default:
            return ""
        }
    }

    var body: some View {
        let style: NotchCardStyle = isHovered ? activeStyle : .graphite
        Button(action: action) {
            VStack(spacing: 3) {
                if let symbol = slice.symbolName {
                    Image(systemName: symbol)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(isHovered ? style.foreground : NotchTheme.Palette.saffron)

                    Text(slice.title)
                        .font(NotchFont.pixel(9, weight: 600))
                        .foregroundStyle(style.foreground)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                } else {
                    Text(slice.title)
                        .font(NotchFont.pixel(12, weight: 600))
                        .foregroundStyle(style.foreground)
                        .tracking(0.3)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    if !descriptor.isEmpty {
                        Text(descriptor)
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(style.foregroundMuted)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .frame(height: 55)
            .notchCard(style, cornerRadius: 9, edge: isHovered ? 2 : 1.5)
            .overlay {
                if isHovered {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(NotchTheme.Palette.cream.opacity(0.65), lineWidth: 1)
                }
            }
            .scaleEffect(isHovered ? 1.02 : 1.0)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.snappy(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .accessibilityLabel(slice.title)
    }
}
