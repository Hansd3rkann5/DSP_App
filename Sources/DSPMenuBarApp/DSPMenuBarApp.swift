import AppKit
import SwiftUI

@main
struct DSPMenuBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate {
    private let eqModel = EqualizerModel()
    private let fftMonitor = FFTAudioMonitor()
    private var statusItem: NSStatusItem?
    private var controlWindow: ControlPanelWindow?
    private var localClickMonitor: Any?
    private var globalClickMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        createStatusItem()
    }

    func applicationWillTerminate(_ notification: Notification) {
        removeClickMonitors()
        fftMonitor.stop()
    }

    private func createStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item

        guard let button = item.button else { return }
        button.image = MenuBarIcon.indigoAudioJackStereo
        button.imagePosition = .imageOnly
        button.target = self
        button.action = #selector(toggleControlWindow)
        button.toolTip = "DSP"
    }

    @objc private func toggleControlWindow() {
        if controlWindow == nil {
            createControlWindow()
        }

        guard let controlWindow else { return }
        if controlWindow.isVisible {
            hideControlWindow()
        } else {
            showControlWindow()
        }
    }

    private func showControlWindow() {
        guard let controlWindow else { return }
        positionControlWindow()
        controlWindow.makeKeyAndOrderFront(nil)
        installClickMonitors()
    }

    private func hideControlWindow() {
        controlWindow?.orderOut(nil)
        removeClickMonitors()
    }

    private func createControlWindow() {
        let windowSize = NSSize(width: 420, height: 620)
        let window = ControlPanelWindow(
            contentRect: NSRect(origin: .zero, size: windowSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false

        let glass = createLiquidGlassContainer(frame: NSRect(origin: .zero, size: windowSize))
        let hostingView = NSHostingView(
            rootView: ContentView()
                .environmentObject(eqModel)
                .environmentObject(fftMonitor)
                .frame(width: windowSize.width, height: windowSize.height)
        )
        hostingView.frame = NSRect(origin: .zero, size: windowSize)
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor

        glass.contentView.addSubview(hostingView)
        window.contentView = glass.container
        controlWindow = window
    }

    private func createLiquidGlassContainer(frame: NSRect) -> (container: NSView, contentView: NSView) {
        let contentView = NSView(frame: NSRect(origin: .zero, size: frame.size))
        contentView.autoresizingMask = [.width, .height]
        contentView.wantsLayer = true
        contentView.layer?.backgroundColor = NSColor.clear.cgColor

        if let glassViewType = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glassView = glassViewType.init(frame: frame)
            glassView.autoresizingMask = [.width, .height]

            let glassObject = glassView as NSObject
            if glassObject.responds(to: NSSelectorFromString("setCornerRadius:")) {
                glassObject.setValue(14, forKey: "cornerRadius")
            }
            if glassObject.responds(to: NSSelectorFromString("setStyle:")) {
                glassObject.setValue(NSNumber(value: 0), forKey: "style")
            }
            if glassObject.responds(to: NSSelectorFromString("setTintColor:")) {
                glassObject.setValue(NSColor.windowBackgroundColor.withAlphaComponent(0.7), forKey: "tintColor")
            }
            if glassObject.responds(to: NSSelectorFromString("setContentView:")) {
                glassObject.setValue(contentView, forKey: "contentView")
            } else {
                glassView.addSubview(contentView)
            }

            return (glassView, contentView)
        }

        let effectView = NSVisualEffectView(frame: frame)
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.alphaValue = 0.7
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 14
        effectView.layer?.masksToBounds = true

        return (effectView, effectView)
    }

    private func positionControlWindow() {
        guard let controlWindow, let button = statusItem?.button, let buttonWindow = button.window else { return }

        let buttonFrameInWindow = button.convert(button.bounds, to: nil)
        let buttonFrameOnScreen = buttonWindow.convertToScreen(buttonFrameInWindow)
        let screen = buttonWindow.screen ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame ?? .zero
        let windowSize = controlWindow.frame.size

        var x = buttonFrameOnScreen.midX - windowSize.width / 2
        x = min(max(x, visibleFrame.minX + 8), visibleFrame.maxX - windowSize.width - 8)
        let y = buttonFrameOnScreen.minY - windowSize.height - 8

        controlWindow.setFrameOrigin(NSPoint(x: x, y: max(y, visibleFrame.minY + 8)))
    }

    private func installClickMonitors() {
        guard localClickMonitor == nil, globalClickMonitor == nil else { return }

        localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            if self.shouldHideControlWindow(for: event) {
                self.hideControlWindow()
            }
            return event
        }

        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in
                self?.hideControlWindow()
            }
        }
    }

    private func removeClickMonitors() {
        if let localClickMonitor {
            NSEvent.removeMonitor(localClickMonitor)
            self.localClickMonitor = nil
        }
        if let globalClickMonitor {
            NSEvent.removeMonitor(globalClickMonitor)
            self.globalClickMonitor = nil
        }
    }

    private func shouldHideControlWindow(for event: NSEvent) -> Bool {
        guard let controlWindow, controlWindow.isVisible else { return false }
        if event.window === controlWindow {
            return false
        }

        if let button = statusItem?.button,
            let buttonWindow = button.window,
            event.window === buttonWindow,
            button.bounds.contains(button.convert(event.locationInWindow, from: nil))
        {
            return false
        }

        return true
    }
}

private final class ControlPanelWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

private enum MenuBarIcon {
    static let indigoAudioJackStereo: NSImage = {
        let imageSize = NSSize(width: 18, height: 18)
        let symbolSize = NSSize(width: 16, height: 16)
        let symbolRect = NSRect(
            x: (imageSize.width - symbolSize.width) / 2,
            y: (imageSize.height - symbolSize.height) / 2,
            width: symbolSize.width,
            height: symbolSize.height
        )

        let image = NSImage(size: imageSize, flipped: false) { _ in
            guard let symbol = NSImage(
                systemSymbolName: "audio.jack.stereo",
                accessibilityDescription: "DSP"
            )?.withSymbolConfiguration(.init(pointSize: 16, weight: .regular)) else {
                return false
            }

            symbol.draw(in: symbolRect, from: .zero, operation: .sourceOver, fraction: 1)
            NSColor.systemIndigo.setFill()
            symbolRect.fill(using: .sourceAtop)
            return true
        }

        image.isTemplate = false
        return image
    }()
}
