import SwiftUI

public struct ClipboardTabView: View {
    @ObservedObject var clipboard = ClipboardService.shared
    @State private var copiedFeedbackID: UUID?

    // Rows are plain text on the glass; the row just copied flashes as a saffron card
    private let rowStyle = NotchCardStyle.graphite
    private let copiedStyle = NotchCardStyle.saffron

    public init() {}

    public var body: some View {
        let style = rowStyle

        VStack(spacing: 6) {
            // Minimal Search & Clear Bar
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10))
                        .foregroundStyle(style.foregroundMuted)

                    TextField("Search clipboard…", text: $clipboard.searchQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11))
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
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .notchCard(style, cornerRadius: 8, edge: 0)

                Button {
                    clipboard.clearUnpinned()
                } label: {
                    Text("Clear")
                        .font(NotchFont.pixel(10, weight: 700))
                        .foregroundStyle(style.foreground)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .notchCard(style, cornerRadius: 8, edge: 1.5)
                }
                .buttonStyle(.plain)
            }

            // Compact Clipboard List
            if clipboard.filteredItems.isEmpty {
                Spacer()
                Text("Clipboard is empty")
                    .font(.system(size: 11))
                    .foregroundStyle(style.foregroundMuted)
                Spacer()
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 0) {
                        ForEach(clipboard.filteredItems) { entry in
                            let isCopied = copiedFeedbackID == entry.id
                            let rowCard = isCopied ? copiedStyle : style

                            HStack(spacing: 8) {
                                Image(systemName: isCopied ? "checkmark" : (entry.isPinned ? "pin.fill" : "doc.on.clipboard"))
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(isCopied ? rowCard.foreground : rowCard.foregroundMuted)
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

                                Button {
                                    clipboard.deleteItem(entry)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9))
                                        .foregroundStyle(rowCard.foregroundMuted)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            // Only the row just copied is a card; the others are plain cream text divided by lines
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
                                clipboard.copyItem(entry)
                                copiedFeedbackID = entry.id
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                                    if copiedFeedbackID == entry.id {
                                        copiedFeedbackID = nil
                                    }
                                }
                            }
                        }
                    }
                    .padding(.bottom, 2)
                }
            }
        }
    }
}
