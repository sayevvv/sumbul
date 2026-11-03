import SwiftUI

public struct NotesTabView: View {
    @ObservedObject var notesService = NotesService.shared
    @State private var searchQuery: String = ""
    @State private var copied: Bool = false

    // The editor is the cream note card of Home carried over; list rows and inputs sit on the glass as graphite
    private let paperStyle = NotchCardStyle.cream
    private let rowStyle = NotchCardStyle.graphite

    public init() {}

    private let sidebarWidth: CGFloat = 118

    public var body: some View {
        HStack(spacing: 6) {
            sidebar
                .frame(width: sidebarWidth)

            editor
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        let style = rowStyle

        return VStack(spacing: 6) {
            HStack(spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 9.5))
                        .foregroundStyle(style.foregroundMuted)

                    TextField("Search", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 10.5))
                        .foregroundStyle(style.foreground)

                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 9.5))
                                .foregroundStyle(style.foregroundMuted)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3.5)
                .notchCard(style, cornerRadius: 8, edge: 0)

                Button {
                    searchQuery = ""
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        notesService.createNote()
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(NotchCardStyle.saffron.foreground)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(NotchCardStyle.saffron.surface))
                }
                .buttonStyle(.plain)
                .help("New Note")
            }

            let visibleNotes = notesService.filteredNotes(query: searchQuery)
            if visibleNotes.isEmpty {
                Spacer()
                Text("No notes")
                    .font(.system(size: 11))
                    .foregroundStyle(style.foregroundMuted)
                Spacer()
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(visibleNotes) { note in
                            NoteSidebarRow(
                                note: note,
                                isSelected: notesService.selectedNote?.id == note.id
                            )
                        }
                    }
                    .padding(.bottom, 2)
                }
            }
        }
    }

    // MARK: - Editor

    @ViewBuilder
    private var editor: some View {
        if let activeNote = notesService.selectedNote {
            VStack(spacing: 6) {
                editorToolbar(for: activeNote)

                TextEditor(
                    text: Binding(
                        get: { activeNote.content },
                        set: { notesService.updateNote(id: activeNote.id, content: $0) }
                    )
                )
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(paperStyle.foreground)
                .tint(paperStyle.label)
                .scrollContentBackground(.hidden)
                .padding(6)
                .notchCard(paperStyle, cornerRadius: 10)
                .overlay(alignment: .bottom) {
                    if notesService.recentlyDeleted != nil {
                        undoBanner
                            .padding(6)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.86), value: notesService.recentlyDeleted == nil)
        } else {
            Spacer()
        }
    }

    private func editorToolbar(for note: NoteItem) -> some View {
        let style = rowStyle

        return HStack(spacing: 5) {
            TextField(
                "Untitled",
                text: Binding(
                    get: { note.title },
                    set: { notesService.updateNote(id: note.id, title: $0) }
                )
            )
            .textFieldStyle(.plain)
            .font(NotchFont.pixel(11, weight: 700))
            .foregroundStyle(style.foreground)

            Menu {
                ForEach(NoteColor.allCases) { color in
                    Button {
                        notesService.setColor(id: note.id, color)
                    } label: {
                        Label(color.title, systemImage: note.noteColor == color ? "checkmark.circle.fill" : "circle.fill")
                    }
                }
            } label: {
                Circle()
                    .fill(note.noteColor.color)
                    .frame(width: 8, height: 8)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(style.surface))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Color")

            if note.floating != nil {
                toolbarButton(icon: "macwindow", help: "Bring to front") {
                    FloatingNotesController.shared.bringToFront(noteID: note.id)
                }
                toolbarButton(icon: "arrow.down.to.line", help: "Dock") {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        notesService.dock(id: note.id)
                    }
                }
            } else {
                toolbarButton(icon: "macwindow.badge.plus", help: "Pop out as sticky note") {
                    FloatingNotesController.shared.popOut(noteID: note.id)
                }
            }

            toolbarButton(icon: copied ? "checkmark" : "doc.on.doc", help: "Copy Note") {
                notesService.copyNoteToClipboard(id: note.id)
                copied = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    copied = false
                }
            }

            toolbarButton(icon: "trash", help: "Delete Note", dimmed: true) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    notesService.deleteNote(id: note.id)
                }
            }
        }
    }

    private func toolbarButton(icon: String, help: String, dimmed: Bool = false, action: @escaping () -> Void) -> some View {
        let style = rowStyle

        return Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 10))
                .foregroundStyle(dimmed ? style.foregroundMuted : style.foreground)
                .frame(width: 20, height: 20)
                .background(Circle().fill(style.surface))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var undoBanner: some View {
        let style = NotchCardStyle.red

        return HStack(spacing: 6) {
            Text("Note deleted")
                .font(.system(size: 10.5))
                .foregroundStyle(style.foreground)

            Spacer()

            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    notesService.undoDelete()
                }
            } label: {
                Text("Undo")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(style.onChip)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(style.chip))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .notchCard(style, cornerRadius: 8, edge: 1.5)
    }
}

/// One note in the sidebar. A tap selects it; dragging it out of the notch turns it into a sticky window.
private struct NoteSidebarRow: View {
    let note: NoteItem
    let isSelected: Bool
    @ObservedObject private var notesService = NotesService.shared

    var body: some View {
        let style = isSelected ? NotchCardStyle.cream : NotchCardStyle.graphite

        HStack(spacing: 5) {
            Circle()
                .fill(note.noteColor.color)
                .frame(width: 6, height: 6)

            Text(note.title.isEmpty ? "Untitled" : note.title)
                .font(.system(size: 11, weight: isSelected ? .medium : .regular))
                .foregroundStyle(style.foreground)
                .lineLimit(1)

            Spacer(minLength: 0)

            if note.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(style.foregroundMuted)
            }
            if note.floating != nil {
                Image(systemName: "macwindow")
                    .font(.system(size: 9))
                    .foregroundStyle(style.foregroundMuted)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        // Only the open note is a card; the others are plain cream text divided by lines
        .background {
            if isSelected {
                Color.clear.notchCard(style, cornerRadius: 8, edge: 1.5)
            }
        }
        .overlay(alignment: .bottom) {
            if !isSelected {
                NotchHairline()
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            notesService.selectNote(note.id)
        }
        .gesture(
            DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .onChanged { _ in
                    FloatingNotesController.shared.rowDragChanged(noteID: note.id)
                }
                .onEnded { _ in
                    FloatingNotesController.shared.rowDragEnded()
                }
        )
        .contextMenu {
            Button(note.isPinned ? "Unpin" : "Pin to Top") {
                notesService.togglePin(id: note.id)
            }

            Menu("Color") {
                ForEach(NoteColor.allCases) { color in
                    Button {
                        notesService.setColor(id: note.id, color)
                    } label: {
                        Label(color.title, systemImage: note.noteColor == color ? "checkmark.circle.fill" : "circle.fill")
                    }
                }
            }

            if note.floating != nil {
                Button("Dock") {
                    notesService.dock(id: note.id)
                }
            } else {
                Button("Pop Out") {
                    FloatingNotesController.shared.popOut(noteID: note.id)
                }
            }

            Button("Copy") {
                notesService.copyNoteToClipboard(id: note.id)
            }

            Divider()

            Button("Delete", role: .destructive) {
                notesService.deleteNote(id: note.id)
            }
        }
    }
}
