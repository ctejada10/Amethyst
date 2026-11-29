//
//  LayoutHUD.swift
//  Amethyst
//

import Cocoa

/// The layout HUD: a small Liquid Glass tile at the bottom of a screen with the layout's glyph and name, shown for about a second by display-current-layout.
final class LayoutHUD {
    /// A layout drawn on a 34 x 22 grid with a top-left origin: the screen's outline, then each window filled. With `overlaps`, each window cuts a gap into the one behind it.
    struct Glyph: Equatable {
        let windows: [CGRect]
        var overlaps = false
    }

    struct Content: Equatable {
        let glyph: Glyph
        let name: String
    }

    private static let knownLayouts: [String: Content] = [
        "center": Content(glyph: Glyph(windows: [CGRect(x: 5, y: 4, width: 24, height: 14)]), name: "Center"),
        "grid": Content(glyph: Glyph(windows: [
            CGRect(x: 4, y: 4, width: 12, height: 6.5), CGRect(x: 18, y: 4, width: 12, height: 6.5),
            CGRect(x: 4, y: 11.5, width: 12, height: 6.5), CGRect(x: 18, y: 11.5, width: 12, height: 6.5)
        ]), name: "Grid"),
        "bsp-left": Content(glyph: Glyph(windows: [
            CGRect(x: 4, y: 4, width: 12, height: 14), CGRect(x: 18, y: 4, width: 12, height: 6.5),
            CGRect(x: 18, y: 11.5, width: 5.5, height: 6.5), CGRect(x: 24.5, y: 11.5, width: 5.5, height: 6.5)
        ]), name: "BSP"),
        "tall-left": Content(glyph: Glyph(windows: [
            CGRect(x: 4, y: 4, width: 14, height: 14), CGRect(x: 20, y: 4, width: 10, height: 4),
            CGRect(x: 20, y: 9, width: 10, height: 4), CGRect(x: 20, y: 14, width: 10, height: 4)
        ]), name: "Tall"),
        "floating": Content(glyph: Glyph(windows: [
            CGRect(x: 5, y: 4, width: 14, height: 9), CGRect(x: 12.5, y: 8.5, width: 16, height: 10)
        ], overlaps: true), name: "Floating")
    ]

    /// The glyph of a layout with no drawing of its own: one window filling the screen.
    static let fallbackGlyph = Glyph(windows: [CGRect(x: 4, y: 4, width: 26, height: 14)])

    /// What the tile shows for the layout `key`: its own glyph and short name when it has a drawing, else the fallback glyph and `layoutName`.
    static func content(forLayoutKey key: String, layoutName: String) -> Content {
        return knownLayouts[key] ?? Content(glyph: fallbackGlyph, name: layoutName)
    }

    private let panel: NSPanel
    private let imageView = NSImageView()
    private let label = NSTextField(labelWithString: "")
    private var hide: DispatchWorkItem?
    // Bumped by every show, so a fade-out only hides its own tile.
    private var generation = 0

    private let minWidth: CGFloat = 72
    private let height: CGFloat = 66
    private let fromBottom: CGFloat = 56

    init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: minWidth, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // A panel hides whenever its app isn't active, and Amethyst never is.
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.alphaValue = 0

        imageView.imageScaling = .scaleNone
        imageView.contentTintColor = .labelColor
        label.font = NSFontManager.shared.font(withFamily: "MonoLisa", traits: [], weight: 5, size: 11)
            ?? .monospacedSystemFont(ofSize: 11, weight: .regular)
        label.textColor = .labelColor
        label.alignment = .center

        let stack = NSStackView(views: [imageView, label])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 8, right: 10)

        if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = 16
            glass.contentView = stack
            panel.contentView = glass
        } else {
            let blur = NSVisualEffectView()
            blur.material = .hudWindow
            blur.blendingMode = .behindWindow
            blur.state = .active
            blur.wantsLayer = true
            blur.layer?.cornerRadius = 16
            blur.layer?.masksToBounds = true
            stack.translatesAutoresizingMaskIntoConstraints = false
            blur.addSubview(stack)
            NSLayoutConstraint.activate([
                stack.leadingAnchor.constraint(equalTo: blur.leadingAnchor),
                stack.trailingAnchor.constraint(equalTo: blur.trailingAnchor),
                stack.topAnchor.constraint(equalTo: blur.topAnchor),
                stack.bottomAnchor.constraint(equalTo: blur.bottomAnchor)
            ])
            panel.contentView = blur
        }
    }

    /// Shows `content` at the bottom of `screen`'s visible frame, then fades it out. Call it on the main thread.
    func show(_ content: Content, on screen: NSScreen) {
        imageView.image = LayoutHUD.image(of: content.glyph)
        label.stringValue = content.name

        let width = max(minWidth, ceil(label.intrinsicContentSize.width) + 20)
        let area = screen.visibleFrame
        panel.setFrame(NSRect(x: round(area.midX - width / 2), y: area.minY + fromBottom, width: width, height: height), display: true)

        hide?.cancel()
        generation += 1
        let shown = generation
        // Shown at once rather than faded in: a fade-in could leave the tile at zero opacity.
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        let work = DispatchWorkItem { [weak self] in
            guard let self else {
                return
            }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.3
                self.panel.animator().alphaValue = 0
            }, completionHandler: { [weak self] in
                // The animator may not have faded a tile that never faded in, so it goes out by hand unless a newer one is showing.
                guard let self, self.generation == shown else {
                    return
                }
                self.panel.orderOut(nil)
                self.panel.alphaValue = 0
            })
        }
        hide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    /// A template image, which AppKit tints with the label colour: black on light glass and white on dark.
    private static func image(of glyph: Glyph) -> NSImage {
        let image = NSImage(size: NSSize(width: 40, height: 26), flipped: true) { bounds in
            let transform = NSAffineTransform()
            transform.scale(by: bounds.width / 34)
            transform.concat()
            let outline = NSBezierPath(roundedRect: NSRect(x: 1, y: 1, width: 32, height: 20), xRadius: 3.5, yRadius: 3.5)
            outline.lineWidth = 1.2
            NSColor.black.withAlphaComponent(0.4).setStroke()
            outline.stroke()
            NSColor.black.setFill()
            for (index, rect) in glyph.windows.enumerated() {
                if glyph.overlaps && index > 0 {
                    NSGraphicsContext.current?.compositingOperation = .clear
                    NSBezierPath(roundedRect: rect.insetBy(dx: -1.2, dy: -1.2), xRadius: 2.6, yRadius: 2.6).fill()
                    NSGraphicsContext.current?.compositingOperation = .sourceOver
                }
                NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}
