import DashcamCore
import SwiftUI
import UniformTypeIdentifiers

/// One screen for finding footage: pick a card or folder, tick what you want, add it.
struct ImportView: View {
    /// Set when shown over the editor.
    var onDone: (() -> Void)?

    @Environment(EditorModel.self) private var editor
    @Environment(FootageBrowser.self) private var browser
    @State private var isChoosing = false
    @State private var isDropTarget = false
    /// Where the open panel starts, so allowing access to a card takes one click.
    @State private var suggestedFolder: URL?

    var body: some View {
        VStack(spacing: 0) {
            if let source = browser.current {
                header(source)
                Divider()
                content(source).frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                footer(source)
            } else {
                welcome
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if isDropTarget {
                RoundedRectangle(cornerRadius: 12).strokeBorder(.tint, lineWidth: 4).padding(6)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            browser.open(urls)
            return !urls.isEmpty
        } isTargeted: { isDropTarget = $0 }
        .fileImporter(
            isPresented: $isChoosing, allowedContentTypes: [.folder, .volume, .movie],
            allowsMultipleSelection: true
        ) { result in
            if let urls = try? result.get() { browser.open(urls) }
        }
        .onChange(of: editor.wantsFilePicker) {
            guard editor.wantsFilePicker else { return }
            editor.wantsFilePicker = false
            choose()
        }
        .fileDialogDefaultDirectory(suggestedFolder)
        .fileDialogConfirmationLabel("Open")
    }

    private func choose(from folder: URL? = nil) {
        suggestedFolder = folder
        isChoosing = true
    }

    // MARK: Parts

    private var welcome: some View {
        ContentUnavailableView {
            Label("Insert Your Dashcam’s Memory Card", systemImage: "sdcard")
        } description: {
            Text("Or drop a folder of clips here.")
        } actions: {
            Button("Choose Folder…") { choose() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            if let onDone { Button("Cancel", action: onDone).keyboardShortcut(.cancelAction) }
        }
    }

    private func header(_ source: FootageBrowser.Source) -> some View {
        HStack(spacing: 12) {
            if browser.sources.count > 1 {
                Picker("Source", selection: Binding(get: { source.id }, set: { browser.currentID = $0 })) {
                    ForEach(browser.sources) { source in
                        Label(source.name, systemImage: source.isCard ? "sdcard" : "folder").tag(source.id)
                    }
                }
                .labelsHidden()
                .fixedSize()
            } else {
                Label(source.name, systemImage: source.isCard ? "sdcard" : "folder").font(.headline)
            }
            Spacer()
            Button("Choose Folder…") { choose() }
        }
        .padding(12)
    }

    @ViewBuilder
    private func content(_ source: FootageBrowser.Source) -> some View {
        switch source.state {
        case .needsAccess:
            ContentUnavailableView {
                Label(source.name, systemImage: "sdcard")
            } description: {
                Text("Allow access once, and this card will open by itself next time.")
            } actions: {
                Button("Open Card") { choose(from: source.url) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        case .scanning:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed:
            ContentUnavailableView(
                "Can’t Open “\(source.name)”", systemImage: "folder.badge.questionmark",
                description: Text("Try choosing it again."))
        case .ready(let days) where days.isEmpty:
            ContentUnavailableView(
                "No Dashcam Footage Here", systemImage: "film.stack",
                description: Text("Choose the card or folder that holds your clips."))
        case .ready(let days):
            FootageList(days: days, cameras: source.cameras, selected: source.selected).id(source.id)
        }
    }

    private func footer(_ source: FootageBrowser.Source) -> some View {
        let moments = source.selectedMoments
        return HStack(spacing: 12) {
            if let progress = editor.importProgress {
                ProgressView(value: progress).frame(width: 160)
            } else if let notice = editor.notice {
                Text(notice).foregroundStyle(.secondary)
            } else if !source.days.isEmpty {
                Text(moments.isEmpty
                    ? "Nothing selected"
                    : "About \(roughLength(moments.reduce(0) { $0 + $1.estimatedDuration })) selected")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let onDone { Button("Cancel", action: onDone).keyboardShortcut(.cancelAction) }
            Button(onDone == nil ? "Start Editing" : "Add to Timeline") {
                guard let root = source.root else { return }
                Task {
                    await editor.add(moments, from: root)
                    onDone?()
                }
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(moments.isEmpty || editor.importProgress != nil)
        }
        .controlSize(.large)
        .padding(12)
    }
}

/// Days, the drives in each day, and the clips in each drive, all with checkboxes.
private struct FootageList: View {
    let days: [FoundDay]
    let cameras: [Camera]
    let selected: Set<FoundMoment.ID>
    @State private var expanded: Set<Date>

    init(days: [FoundDay], cameras: [Camera], selected: Set<FoundMoment.ID>) {
        self.days = days
        self.cameras = cameras
        self.selected = selected
        // Open the newest day. When it has a single drive, go straight to the clips.
        var open = Set(days.prefix(1).map(\.id))
        if let drives = days.first?.drives, drives.count == 1 { open.insert(Self.key(drives[0])) }
        _expanded = State(initialValue: open)
    }

    var body: some View {
        List {
            ForEach(days) { day in
                DisclosureGroup(isExpanded: isExpanded(day.id)) {
                    ForEach(day.drives) { drive in
                        DisclosureGroup(isExpanded: isExpanded(Self.key(drive))) {
                            ForEach(drive.moments) {
                                MomentRow(moment: $0, cameras: cameras, isSelected: selected.contains($0.id))
                            }
                        } label: {
                            GroupRow(
                                title: driveTitle(drive), moments: drive.moments, selected: selected, font: .body)
                        }
                    }
                } label: {
                    GroupRow(title: CameraTime.day(day.date), moments: day.moments, selected: selected, font: .headline)
                }
            }
        }
        .listStyle(.inset)
    }

    /// Kept distinct from day IDs, which are dates too.
    private static func key(_ drive: FoundDrive) -> Date { drive.id.addingTimeInterval(0.5) }

    private func isExpanded(_ id: Date) -> Binding<Bool> {
        Binding { expanded.contains(id) } set: { if $0 { expanded.insert(id) } else { expanded.remove(id) } }
    }

    private func driveTitle(_ drive: FoundDrive) -> String {
        let start = drive.moments[0].localStart
        let end = start.addingTimeInterval(drive.estimatedDuration)
        return "\(CameraTime.time(start)) – \(CameraTime.time(end))" + (drive.isParking ? ", parked" : "")
    }
}

private struct GroupRow: View {
    let title: String
    let moments: [FoundMoment]
    let selected: Set<FoundMoment.ID>
    let font: Font
    @Environment(FootageBrowser.self) private var browser

    var body: some View {
        let count = moments.count { selected.contains($0.id) }
        Button {
            browser.setSelected(moments, count < moments.count)
        } label: {
            HStack(spacing: 10) {
                Checkmark(state: count == 0 ? .off : count == moments.count ? .on : .mixed)
                Text(title).font(font)
                Spacer()
                Text(roughLength(moments.reduce(0) { $0 + $1.estimatedDuration })).foregroundStyle(.secondary)
            }
            .padding(.vertical, 5)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue(count == 0 ? "Not selected" : count == moments.count ? "Selected" : "Partly selected")
    }
}

private struct MomentRow: View {
    let moment: FoundMoment
    /// Every camera in this footage, so the pictures line up between rows.
    let cameras: [Camera]
    let isSelected: Bool
    @Environment(FootageBrowser.self) private var browser

    var body: some View {
        HStack(spacing: 10) {
            Checkmark(state: isSelected ? .on : .off)
            ForEach(cameras, id: \.self) { camera in
                Group {
                    if let clip = moment.clips[camera] {
                        FoundThumbnail(clip: clip)
                    } else {
                        Rectangle().fill(.quaternary.opacity(0.4))
                    }
                }
                .frame(width: 80, height: 45)
                .clipShape(.rect(cornerRadius: 4))
            }
            Text(CameraTime.time(moment.localStart, seconds: true)).monospacedDigit()
            Spacer()
            if let only = moment.clips.keys.first, moment.clips.count == 1, cameras.count > 1 {
                Text("\(only.name) only").foregroundStyle(.secondary)
            }
        }
        .contentShape(.rect)
        .onTapGesture {
            #if os(macOS)
            if NSEvent.modifierFlags.contains(.shift) { return browser.extendSelection(to: moment) }
            #endif
            browser.setSelected([moment], !isSelected)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A still from footage that isn't part of the edit yet.
private struct FoundThumbnail: View {
    let clip: FoundClip
    @Environment(FootageBrowser.self) private var browser
    @State private var image: CGImage?

    var body: some View {
        Rectangle().fill(.quaternary)
            .overlay {
                if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
            }
            .task(id: clip) { image = await browser.thumbnail(for: clip) }
    }
}

private struct Checkmark: View {
    enum State { case on, off, mixed }
    let state: State

    var body: some View {
        Image(systemName: symbol)
            .font(.title3)
            .foregroundStyle(state == .off ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch state {
        case .on: "checkmark.circle.fill"
        case .mixed: "minus.circle.fill"
        case .off: "circle"
        }
    }
}
