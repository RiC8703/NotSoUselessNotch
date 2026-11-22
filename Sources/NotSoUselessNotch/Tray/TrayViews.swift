import SwiftUI
import AppKit

/// A horizontal row of tray items with a header.
struct TrayRow: View {
    @ObservedObject var tray: TrayStore

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("\(tray.items.count) in tray", systemImage: "tray.full.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                Spacer()
                Text("Clear")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.white.opacity(0.1)))
                    .onPress { withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { tray.clear() } }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(tray.items) { item in
                        TrayTile(tray: tray, item: item)
                            .transition(.scale(scale: 0.6).combined(with: .opacity))
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.72), value: tray.items)
    }
}

private struct TrayTile: View {
    @ObservedObject var tray: TrayStore
    let item: TrayItem

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                if let thumb = tray.thumbnails[item.id] {
                    Image(nsImage: thumb).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "doc").font(.system(size: 24)).foregroundStyle(.white.opacity(0.6))
                }
            }
            .frame(width: 46, height: 46)
            Text(item.name)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(width: 64)
        }
        .frame(width: 64, height: 66)
        // AppKit handles drag-out, double-click and the right-click menu.
        .overlay(TrayDragSource(tray: tray, item: item))
        .overlay(alignment: .topTrailing) {
            Image(systemName: "xmark")
                .font(.system(size: 7.5, weight: .heavy))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 15, height: 15)
                .background(Circle().fill(Color(white: 0.28)))
                .offset(x: 2, y: -2)
                .onPress { tray.remove(item) }
        }
    }
}

/// Transparent AppKit view over a tile: starts the drag out (as the real file URL), opens on
/// double-click, and shows a context menu. Removes the item after a successful drop unless ⌥ is held.
private struct TrayDragSource: NSViewRepresentable {
    let tray: TrayStore
    let item: TrayItem

    func makeNSView(context: Context) -> DragSourceView {
        let view = DragSourceView()
        view.tray = tray
        view.item = item
        return view
    }

    func updateNSView(_ view: DragSourceView, context: Context) {
        view.tray = tray
        view.item = item
    }

    final class DragSourceView: NSView, NSDraggingSource {
        weak var tray: TrayStore?
        var item: TrayItem?
        private var mouseDownEvent: NSEvent?

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            mouseDownEvent = event
            if event.clickCount == 2, let item, let url = tray?.url(for: item) {
                NSWorkspace.shared.open(url)
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let item, let tray, let url = tray.url(for: item), let down = mouseDownEvent else { return }
            mouseDownEvent = nil // one session per press
            let dragItem = NSDraggingItem(pasteboardWriter: url as NSURL)
            let image = tray.thumbnails[item.id] ?? NSWorkspace.shared.icon(forFile: url.path)
            dragItem.setDraggingFrame(bounds, contents: image)
            tray.isDraggingOut = true
            beginDraggingSession(with: [dragItem], event: down, source: self)
        }

        // Copy only: dropping in Finder copies; the original stays where it is.
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .outsideApplication ? [.copy, .generic] : []
        }

        func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
            guard let tray else { return }
            tray.isDraggingOut = false
            let keep = NSEvent.modifierFlags.contains(.option)
            if operation != [], !keep, let item {
                Log.write("tray: dragged out \(item.name)")
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { tray.remove(item) }
            }
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            let menu = NSMenu()
            menu.addItem(withTitle: "Open", action: #selector(openItem), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Show in Finder", action: #selector(revealItem), keyEquivalent: "").target = self
            menu.addItem(.separator())
            menu.addItem(withTitle: "Remove from Tray", action: #selector(removeItem), keyEquivalent: "").target = self
            return menu
        }

        @objc private func openItem() {
            if let item, let url = tray?.url(for: item) { NSWorkspace.shared.open(url) }
        }

        @objc private func revealItem() {
            if let item, let url = tray?.url(for: item) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }

        @objc private func removeItem() {
            if let item { tray?.remove(item) }
        }
    }
}

/// The drop zone shown while a file is dragged near the notch.
struct TrayDropZone: View {
    let isTargeted: Bool
    let count: Int

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "tray.and.arrow.down.fill")
                .font(.system(size: 24, weight: .semibold))
                .symbolEffect(.bounce, value: isTargeted)
            Text(isTargeted ? "Release to hold it here" : "Drop to hold in the notch")
                .font(.system(size: 13, weight: .semibold))
            if count > 0 {
                Text("\(count) already in tray")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
            }
        }
        .foregroundStyle(.white.opacity(isTargeted ? 1 : 0.75))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(isTargeted ? 0.7 : 0.3), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white.opacity(isTargeted ? 0.1 : 0.04)))
        )
        .scaleEffect(isTargeted ? 1.02 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: isTargeted)
    }
}
