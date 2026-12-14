import AppKit
@preconcurrency import AVKit
import SwiftUI

/// The library window: clips and screenshots on the left, the selected one on the right.
@MainActor
final class LibraryWindow: NSObject, NSWindowDelegate {
    static let shared = LibraryWindow()
    private var window: NSWindow?

    /// Opens the library, selecting `url` when given (the "saved" confirmation).
    func show(select url: URL? = nil) {
        let library = ClipLibrary.shared
        library.watch()
        if let url {
            library.filter = .all
            library.selection = [url]
        }
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 980, height: 600),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
            )
            window.title = L("Library")
            window.isReleasedWhenClosed = false
            window.minSize = NSSize(width: 760, height: 440)
            let host = NSHostingView(rootView: LibraryView().environmentObject(library).hfpsTheme())
            host.sizingOptions = [] // the window keeps its own size whatever the picture's size
            window.contentView = host
            window.delegate = self
            if !window.setFrameUsingName("Library") { window.center() }
            window.setFrameAutosaveName("Library")
            self.window = window
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    /// Closing stops playback (the player goes with the selection).
    func windowWillClose(_: Notification) {
        ClipLibrary.shared.selection = []
    }
}

struct LibraryView: View {
    @EnvironmentObject private var library: ClipLibrary
    @State private var trashing: Set<URL> = []

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Eyebrow(L("Library"))
                Picker(L("Show"), selection: $library.filter) {
                    ForEach(LibraryFilter.allCases, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Text(String(format: L("%d items, %@"), library.visible.count, bytes(library.visible.reduce(0) { $0 + $1.bytes })))
                    .font(Theme.Fonts.caption.monospacedDigit())
                    .foregroundStyle(Theme.mutedForeground)
                List(selection: $library.selection) {
                    ForEach(library.visible) { ClipRow(clip: $0).tag($0.url) }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                .contextMenu(forSelectionType: URL.self) { urls in
                    ClipActions(urls: urls, trashing: $trashing)
                }
                .onDeleteCommand { trashing = library.selection }
                .padding(.top, 8)
            }
            .padding(.top, 16)
            .padding(.horizontal, 12)
            .frame(width: 360)

            Hairline(axis: .vertical)

            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(16)
        }
        .background(Theme.background)
        .confirmationDialog(
            trashing.count == 1 ? L("Move this item to the Trash?") : String(format: L("Move %d items to the Trash?"), trashing.count),
            isPresented: Binding(get: { !trashing.isEmpty }, set: { if !$0 { trashing = [] } })
        ) {
            Button(L("Move to Trash"), role: .destructive) {
                let failed = library.trash(trashing)
                if !failed.isEmpty { Toast.show(String(format: L("Could not move to the Trash: %@"), failed.joined(separator: ", "))) }
                trashing = []
            }
            Button(L("Cancel"), role: .cancel) { trashing = [] }
        } message: {
            Text(L("You can put items back from the Trash."))
        }
    }

    @ViewBuilder private var detail: some View {
        let selected = library.visible.filter { library.selection.contains($0.url) }
        if library.visible.isEmpty {
            EmptyState(text: library.filter == .screenshots
                ? L("No screenshots yet. Take one with the Screenshot button or its shortcut.")
                : L("Nothing here yet. Turn on the replay buffer and save a clip, or take a screenshot."))
        } else if selected.count == 1, let clip = selected.first {
            ClipDetail(clip: clip, trashing: $trashing)
        } else if selected.count > 1 {
            VStack(alignment: .leading, spacing: 12) {
                Text(String(format: L("%d items selected, %@"), selected.count, bytes(selected.reduce(0) { $0 + $1.bytes })))
                    .font(Theme.Fonts.headline)
                HStack { ClipActions(urls: library.selection, trashing: $trashing) }
                    .buttonStyle(SecondaryButtonStyle(compact: true))
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.card))
            .frame(maxHeight: .infinity, alignment: .top)
        } else {
            EmptyState(text: L("Select a clip to play it or a screenshot to see it."))
        }
    }
}

/// Keep, Show in Finder and Move to Trash for one or more clips: buttons and the context menu.
private struct ClipActions: View {
    @EnvironmentObject private var library: ClipLibrary
    let urls: Set<URL>
    @Binding var trashing: Set<URL>

    var body: some View {
        let clips = library.clips.filter { urls.contains($0.url) && $0.savedByLume }
        if !clips.isEmpty {
            let keep = clips.contains { !$0.keep }
            Button { library.setKeep(Set(clips.map(\.url)), keep) } label: {
                Label { Text(keep ? L("Keep") : L("Don't keep")) } icon: {
                    (keep ? PhosphorIcon.pushPin : PhosphorIcon.pushPinSlash).image(16)
                }
            }
            .accessibilityLabel(keep ? L("Keep") : L("Don't keep"))
            .help(L("Kept items are never deleted by the automatic cleanup"))
        }
        Button { library.reveal(urls) } label: {
            Label { Text(L("Show in Finder")) } icon: { PhosphorIcon.folderOpen.image(16) }
        }
        .accessibilityLabel(L("Show in Finder"))
        Button { trashing = urls } label: {
            Label { Text(L("Move to Trash…")) } icon: { PhosphorIcon.trash.image(16) }
        }
        .accessibilityLabel(L("Move to Trash…"))
    }
}

private struct ClipRow: View {
    @EnvironmentObject private var library: ClipLibrary
    let clip: Clip
    @State private var thumbnail: NSImage?

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Color.black
                if let thumbnail { Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fit) }
            }
            .frame(width: 96, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(clip.date.formatted(date: .abbreviated, time: .standard)).font(Theme.Fonts.bodyMedium)
                Text(details).font(Theme.Fonts.caption.monospacedDigit()).foregroundStyle(Theme.mutedForeground)
                if !clip.savedByLume {
                    Text(L("Not marked as a Lume file")).font(Theme.Fonts.caption).foregroundStyle(Theme.mutedForeground)
                }
            }
            Spacer(minLength: 0)
            if clip.keep {
                PhosphorIcon.pushPin.image(14).foregroundStyle(Theme.primary)
                    .accessibilityLabel(L("Kept"))
            }
        }
        .padding(.vertical, 4)
        .task(id: clip.url) { thumbnail = await library.thumbnail(for: clip.url) }
    }

    private var details: String {
        if clip.isImage { return bytes(clip.bytes) }
        let duration = library.durations[clip.url].map { Replay.duration($0) } ?? "-:--"
        return "\(duration), \(bytes(clip.bytes))"
    }
}

private struct ClipDetail: View {
    @EnvironmentObject private var library: ClipLibrary
    let clip: Clip
    @Binding var trashing: Set<URL>

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
                if clip.isImage {
                    ScreenshotImage(url: clip.url)
                } else {
                    Player(url: clip.url)
                        .id(clip.url)
                        .aspectRatio(16 / 9, contentMode: .fit)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(clip.date.formatted(date: .long, time: .standard)).font(Theme.Fonts.headline)
                Text("\(clip.url.lastPathComponent), \(clip.isImage ? "" : (library.durations[clip.url].map { Replay.duration($0) } ?? "-:--") + ", ")\(bytes(clip.bytes))")
                    .font(Theme.Fonts.caption.monospacedDigit())
                    .foregroundStyle(Theme.mutedForeground)
                    .textSelection(.enabled)
                Text(clip.isImage ? L("Screenshots are never deleted by the automatic cleanup.")
                    : clip.savedByLume
                    ? (clip.keep ? L("Kept: the automatic cleanup never deletes it.") : L("The automatic cleanup may delete it, if it is on."))
                    : L("Not marked as a Lume clip (added by hand, or saved by an earlier version): the automatic cleanup never touches it."))
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.mutedForeground)
            }
            HStack { ClipActions(urls: [clip.url], trashing: $trashing) }
                .buttonStyle(SecondaryButtonStyle(compact: true))
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.card))
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct ScreenshotImage: View {
    let url: URL

    var body: some View {
        if let image = NSImage(contentsOf: url) {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).id(url)
        }
    }
}

/// AVKit's player view (scrubbing, volume, full screen) for one file; paused when it goes away.
private struct Player: NSViewRepresentable {
    let url: URL

    func makeNSView(context _: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.player = AVPlayer(url: url)
        return view
    }

    func updateNSView(_: AVPlayerView, context _: Context) {}

    static func dismantleNSView(_ view: AVPlayerView, coordinator _: ()) {
        view.player?.pause()
        view.player = nil
    }
}

private struct EmptyState: View {
    let text: String

    var body: some View {
        VStack(spacing: 12) {
            PhosphorIcon.filmStrip.image(44).foregroundStyle(Theme.mutedForeground)
            Text(text).multilineTextAlignment(.center).foregroundStyle(Theme.mutedForeground).frame(maxWidth: 360)
        }
    }
}

private func bytes(_ count: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
}
