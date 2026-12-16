import SwiftUI
import NotchCompressorCore

struct MusicSourcePicker: View {
    @ObservedObject var widgets: NotchWidgetsController
    @State private var choosing = false

    var body: some View {
        LabeledContent(L10n.text(widgets.connection.connected ? "music.startSource" : "music.library")) {
            Group {
                switch widgets.connection {
                case .ready, .playing, .paused:
                    Button {
                        choosing.toggle()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: widgets.startSource.symbol).foregroundStyle(.pink)
                            Text(widgets.startSource.title).lineLimit(1).truncationMode(.middle)
                            Image(systemName: "chevron.up.chevron.down").font(.caption2.bold()).foregroundStyle(
                                .secondary)
                        }.padding(.horizontal, 4)
                    }
                    .help(widgets.startSource.title)
                    .popover(isPresented: $choosing) { MusicLibraryPicker(widgets: widgets) }
                case .checking:
                    ProgressView().controlSize(.small)
                case .closed:
                    Button(L10n.text("music.openApp")) { widgets.openMusic() }
                case .denied:
                    Button(L10n.text("music.openPermissions")) { widgets.openMusicPermissionSettings() }
                case .permissionNeeded:
                    Button(L10n.text("music.allow")) { widgets.connect() }
                case .unavailable:
                    Button(L10n.text("music.recheck")) { widgets.connect() }
                }
            }.capsuleControl().controlSize(.large).modifier(PointingHandCursor())
        }
    }
}

private extension MusicStart {
    var symbol: String {
        switch self {
        case .random: "shuffle"
        case .playlist: "music.note.list"
        case .album: "opticaldisc"
        }
    }
}

private struct MusicLibraryPicker: View {
    @ObservedObject var widgets: NotchWidgetsController
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var albums: Bool
    @State private var sources: [MusicStart]?
    @State private var failed = false
    @State private var hovered: MusicStart?

    init(widgets: NotchWidgetsController) {
        self.widgets = widgets
        if case .album = widgets.startSource {
            _albums = State(initialValue: true)
        } else {
            _albums = State(initialValue: false)
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            row(.random)
            Picker(L10n.text("music.startSource"), selection: $albums) {
                Label(L10n.text("music.playlists"), systemImage: "music.note.list").tag(false)
                Label(L10n.text("music.albums"), systemImage: "opticaldisc").tag(true)
            }.pickerStyle(.segmented).labelsHidden().controlSize(.large)
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(L10n.text("music.search"), text: $query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel(L10n.text("music.clear"))
                }
            }.padding(.horizontal, 12).frame(height: 32).background(.quaternary, in: Capsule())
            if let sources {
                let matches =
                    query.isEmpty ? sources : sources.filter { $0.title.localizedCaseInsensitiveContains(query) }
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(matches, id: \.self) { source in row(source) }
                    }
                }.overlay {
                    if matches.isEmpty { Text(L10n.text("music.noMatches")).foregroundStyle(.secondary) }
                }.id(albums)
            } else {
                ProgressView().controlSize(.small).frame(maxHeight: .infinity)
            }
        }
        .padding(16).frame(width: 368, height: 400)
        .multilineTextAlignment(.leading)
        .foregroundStyle(.primary)
        .background(.background.opacity(0.86))
        .task(id: albums) {
            sources = nil
            query = ""
            do {
                let result = try await widgets.musicSources(albums: albums)
                if !Task.isCancelled { sources = result }
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
        .alert(L10n.text("music.loadError"), isPresented: $failed) {
            Button("OK") { dismiss() }
        }
    }

    private func row(_ source: MusicStart) -> some View {
        let selected = source == widgets.startSource
        return Button {
            widgets.startSource = source
            dismiss()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: source.symbol).font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white).frame(width: 32, height: 32)
                    .background(Color.pink.gradient, in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    if case .album(let name, let artist) = source {
                        Text(name).fontWeight(.medium)
                        if !artist.isEmpty { Text(artist).font(.caption).foregroundStyle(.secondary) }
                    } else {
                        Text(source.title).fontWeight(.medium)
                    }
                }.lineLimit(1)
                Spacer()
                if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(.pink) }
            }
            .padding(8).contentShape(Rectangle())
            .background(
                selected ? Color.pink.opacity(0.12) : hovered == source ? Color.primary.opacity(0.07) : .clear,
                in: RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain).onHover { inside in
            if inside { hovered = source } else if hovered == source { hovered = nil }
        }.modifier(PointingHandCursor()).accessibilityAddTraits(selected ? .isSelected : [])
    }
}
