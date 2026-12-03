import SwiftUI

public struct FloatingNoteView: View {
    let noteID: UUID
    @ObservedObject var notesService = NotesService.shared
    @ObservedObject var device = DeviceNotchManager.shared

    // Same pairing as the Notes tab: the editor is cream paper, the header chips sit on the glass as graphite
    private let paperStyle = NotchCardStyle.cream
    private let chipStyle = NotchCardStyle.graphite
    private let pinnedStyle = NotchCardStyle.saffron

    public init(noteID: UUID) {
        self.noteID = noteID
    }

    /// Follows the Radius slider in Settings, scaled down because a sticky note is much smaller than the notch
    private var cornerRadius: CGFloat {
        max(12, device.cornerRadius * 0.7)
    }

    public var body: some View {
        if let note = notesService.note(id: noteID) {
            let isOnTop = note.floating?.isAlwaysOnTop ?? true

            VStack(spacing: 0) {
                header(for: note, isOnTop: isOnTop)

                TextEditor(
                    text: Binding(
                        get: { note.content },
                        set: { notesService.updateNote(id: noteID, content: $0) }
                    )
                )
                .font(.system(size: 11.5, weight: .regular))
                .foregroundStyle(paperStyle.foreground)
                .tint(paperStyle.label)
                .scrollContentBackground(.hidden)
                .padding(6)
                .notchCard(paperStyle, cornerRadius: 10)
                .padding(.horizontal, 8)
                .padding(.bottom, 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The note's tag color tints the glass behind the paper, never the paper itself
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(note.noteColor.color.opacity(0.10))
            }
            .notchSurface(
                style: device.materialStyle,
                cornerRadius: cornerRadius,
                bottomCornersOnly: false
            )
            .environment(\.colorScheme, .dark)
        }
    }

    private func header(for note: NoteItem, isOnTop: Bool) -> some View {
        let chip = chipStyle

        return HStack(spacing: 6) {
            Circle()
                .fill(note.noteColor.color)
                .frame(width: 6, height: 6)

            Text(note.title.isEmpty ? "Untitled" : note.title)
                .font(NotchFont.pixel(11, weight: 700))
                .foregroundStyle(chip.foreground)
                .lineLimit(1)

            Spacer(minLength: 4)

            Button {
                notesService.setAlwaysOnTop(id: noteID, !isOnTop)
            } label: {
                Image(systemName: isOnTop ? "pin.fill" : "pin")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(isOnTop ? pinnedStyle.foreground : chip.foregroundMuted)
                    .frame(width: 20, height: 20)
                    .background(isOnTop ? pinnedStyle.surface : chip.surface, in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isOnTop ? "Disable always on top" : "Keep note always on top")
            .help(isOnTop ? "Always on top: on" : "Always on top: off")

            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    notesService.dock(id: noteID)
                }
            } label: {
                Image(systemName: "arrow.up.to.line")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(chip.foreground)
                    .frame(width: 20, height: 20)
                    .background(chip.surface, in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dock note back to notch")
            .help("Dock back to notch")
        }
        .padding(.horizontal, max(10, cornerRadius * 0.6))
        .frame(height: 28)
        .background {
            Color.clear
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
        }
    }
}
