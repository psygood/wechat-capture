import AppKit

final class SelectionWindow: NSWindow {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class RegionSelector {
    private var windows: [NSWindow] = []
    private var completion: ((SelectedRegion?) -> Void)?

    func show(completion: @escaping (SelectedRegion?) -> Void) {
        self.completion = completion
        for screen in NSScreen.screens {
            let window = SelectionWindow(contentRect: screen.frame, styleMask: .borderless,
                                         backing: .buffered, defer: false)
            window.level = .screenSaver
            window.backgroundColor = .clear
            window.isOpaque = false
            window.hasShadow = false
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            let view = SelectionView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.finish = { [weak self, weak window] rect in
                guard let self else { return }
                guard let rect, let window,
                      let display = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                    self.finish(nil)
                    return
                }
                let global = rect.offsetBy(dx: window.frame.minX, dy: window.frame.minY)
                let quartz = CaptureGeometry.quartzRect(fromAppKit: global,
                    primaryHeight: NSScreen.screens[0].frame.maxY)
                self.finish(SelectedRegion(rect: quartz, displayID: display.uint32Value))
            }
            window.contentView = view
            window.makeFirstResponder(view)
            windows.append(window)
            window.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func finish(_ region: SelectedRegion?) {
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        let callback = completion
        completion = nil
        callback?(region)
    }
}

final class SelectionView: NSView {
    var finish: ((CGRect?) -> Void)?
    private var start: CGPoint?
    private var selection: CGRect?

    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.4).setFill()
        bounds.fill()
        if let selection {
            NSColor.clear.setFill()
            selection.fill(using: .copy)
            NSColor.systemGreen.setStroke()
            let path = NSBezierPath(rect: selection)
            path.lineWidth = 2
            path.stroke()
        }
        let text = "拖动框选聊天记录区域（排除标题、搜索栏、输入框和滚动条） · Esc 取消"
        (text as NSString).draw(at: CGPoint(x: 28, y: bounds.height - 70), withAttributes: [
            .font: NSFont.systemFont(ofSize: 18, weight: .semibold),
            .foregroundColor: NSColor.white
        ])
    }

    override func mouseDown(with event: NSEvent) {
        start = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start else { return }
        let point = convert(event.locationInWindow, from: nil)
        selection = CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
                           width: abs(point.x - start.x), height: abs(point.y - start.y)).intersection(bounds)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        guard let selection, selection.width >= 160, selection.height >= 160 else {
            NSSound.beep()
            return
        }
        finish?(selection)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { finish?(nil) } else { super.keyDown(with: event) }
    }
}
