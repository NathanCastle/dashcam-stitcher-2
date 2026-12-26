import DashcamCore
import SwiftUI

/// Everything said in the footage. Choosing a line goes to it.
struct TranscriptView: View {
    @Environment(EditorModel.self) private var editor
    @State private var query = ""
    @FocusState private var isSearching: Bool

    var body: some View {
        let entries = editor.project.transcript(from: editor.transcript.spoken)
        let search = query.trimmingCharacters(in: .whitespaces)
        let shown = search.isEmpty ? entries : entries.filter { $0.text.localizedStandardContains(search) }
        VStack(spacing: 0) {
            searchField
            Divider()
            if shown.isEmpty {
                TranscriptPlaceholder(isSearching: !search.isEmpty && !entries.isEmpty, query: search)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                TranscriptLines(entries: entries, shown: shown, search: search) { entry in
                    // Lets the space bar play straight away.
                    isSearching = false
                    editor.move(to: entry.timelineFrame)
                }
                TranscriptFooter()
            }
        }
        .onChange(of: isSearching) { editor.isSearching = isSearching }
        .onDisappear { editor.isSearching = false }
        .onChange(of: editor.transcript.wantsSearch, initial: true) {
            guard editor.transcript.wantsSearch else { return }
            isSearching = true
            editor.transcript.wantsSearch = false
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search Transcript", text: $query)
                .textFieldStyle(.plain)
                .focused($isSearching)
            if !query.isEmpty {
                Button("Clear Search", systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8))
        .padding(10)
        #if os(macOS)
        .onExitCommand {
            query = ""
            isSearching = false
        }
        #endif
    }
}

private struct TranscriptLines: View {
    let entries: [TranscriptEntry]
    /// The ones that match the search.
    let shown: [TranscriptEntry]
    let search: String
    let onChoose: (TranscriptEntry) -> Void
    @Environment(EditorModel.self) private var editor
    @State private var current: TranscriptEntry.ID?

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(shown) { entry in
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Button { onChoose(entry) } label: { TranscriptRow(entry: entry, search: search, isCurrent: entry.id == current) }
                            MuteButton(entry: entry)
                        }
                        .buttonStyle(.plain)
                        .background(
                            entry.id == current ? AnyShapeStyle(.tint.opacity(0.15)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6))
                        #if os(macOS)
                        .contextMenu {
                            Button(entry.isMuted ? "Unmute Line" : "Mute Line") { editor.toggleSound(of: entry) }
                            Button("Copy") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(entry.text, forType: .string)
                            }
                        }
                        #endif
                    }
                }
                .padding(6)
            }
            .background { CurrentLineFollower(entries: entries, current: $current) }
            .onChange(of: current) {
                guard editor.isPlaying, let current else { return }
                withAnimation { scroller.scrollTo(current, anchor: .center) }
            }
        }
    }
}

/// Silences one line, and brings it back.
private struct MuteButton: View {
    let entry: TranscriptEntry
    @Environment(EditorModel.self) private var editor
    @State private var isHovering = false

    var body: some View {
        let name = entry.isMuted ? "Unmute Line" : "Mute Line"
        Button(name, systemImage: entry.isMuted ? "speaker.slash.fill" : "speaker.wave.2") { editor.toggleSound(of: entry) }
            .labelStyle(.iconOnly)
            .font(.caption)
            .foregroundStyle(entry.isMuted ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .frame(width: 24, height: 22)
            .background(.quaternary.opacity(isHovering ? 1 : 0), in: .rect(cornerRadius: 5))
            .contentShape(.rect)
            .onHover { isHovering = $0 }
            .padding(.trailing, 4)
            .help(entry.isMuted ? "Bring back this line’s sound" : "Silence this line in the video")
    }
}

private struct TranscriptRow: View {
    let entry: TranscriptEntry
    let search: String
    let isCurrent: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(timecode(entry.timelineFrame))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(minWidth: 38, alignment: .trailing)
            Text(highlighted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            if entry.isHidden {
                Image(systemName: "eye.slash").font(.caption).foregroundStyle(.secondary)
                    .accessibilityLabel("Hidden from the video")
            }
        }
        .opacity(entry.isHidden || entry.isMuted ? 0.5 : 1)
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .contentShape(.rect)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private var highlighted: AttributedString {
        var text = AttributedString(entry.text)
        guard !search.isEmpty else { return text }
        var rest = entry.text.startIndex..<entry.text.endIndex
        while let match = entry.text.range(
            of: search, options: [.caseInsensitive, .diacriticInsensitive], range: rest, locale: .current) {
            if let range = Range(match, in: text) {
                text[range].backgroundColor = .yellow.opacity(0.45)
                text[range].font = .body.bold()
            }
            rest = match.upperBound..<entry.text.endIndex
        }
        return text
    }
}

/// Finds the line at the playhead. Separate so only this updates each frame.
private struct CurrentLineFollower: View {
    let entries: [TranscriptEntry]
    @Binding var current: TranscriptEntry.ID?
    @Environment(EditorModel.self) private var editor

    var body: some View {
        let id = entries.last { $0.timelineFrame <= editor.playhead }?.id
        Color.clear.onChange(of: id, initial: true) { current = id }
    }
}

/// What to show when there are no lines.
private struct TranscriptPlaceholder: View {
    let isSearching: Bool
    let query: String
    @Environment(EditorModel.self) private var editor

    var body: some View {
        if isSearching {
            ContentUnavailableView.search(text: query)
        } else {
            switch editor.transcript.status {
            case .needsDownload:
                ContentUnavailableView {
                    Label("Search What Was Said", systemImage: "text.bubble")
                } description: {
                    Text("This needs a one-time download from Apple. Your footage never leaves this device.")
                } actions: {
                    Button("Download") { editor.transcript.download() }
                }
            case .downloadFailed:
                ContentUnavailableView {
                    Label("Download Didn’t Finish", systemImage: "text.bubble")
                } description: {
                    Text("Check your internet connection.")
                } actions: {
                    Button("Try Again") { editor.transcript.download() }
                }
            case .downloading:
                ProgressView("Downloading…")
            case .checking, .unsupported:
                Color.clear
            case .listening(let done, let total):
                ProgressView(value: Double(done), total: Double(total)) { Text("Listening for speech…") }
                    .padding(24)
            case .finished(let failed):
                ContentUnavailableView {
                    Label("No Speech Found", systemImage: "text.bubble")
                } description: {
                    if failed > 0 { Text(failureMessage(failed)) }
                } actions: {
                    if failed > 0 { Button("Try Again") { editor.transcript.tryAgain() } }
                }
            }
        }
    }
}

/// Progress, while there are already lines to read.
private struct TranscriptFooter: View {
    @Environment(EditorModel.self) private var editor

    var body: some View {
        switch editor.transcript.status {
        case .listening(let done, let total):
            footer { ProgressView(value: Double(done), total: Double(total)).controlSize(.small) }
        case .finished(let failed) where failed > 0:
            footer {
                Text(failureMessage(failed)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Try Again") { editor.transcript.tryAgain() }
            }
        default:
            EmptyView()
        }
    }

    private func footer(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack { content() }.font(.caption).padding(10)
        }
    }
}

private func failureMessage(_ count: Int) -> String {
    "\(count) \(count == 1 ? "clip" : "clips") couldn’t be read."
}
