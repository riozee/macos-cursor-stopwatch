import Cocoa
import QuartzCore
import ApplicationServices

// MARK: - Configuration Namespace
enum Config {
    enum UI {
        static let windowSize = CGSize(width: 120, height: 50)
        static let mouseOffset = CGPoint(x: 20, y: 0)
        static let screenPadding: CGFloat = 8.0 // Prevents off-screen OS suspension
        
        static let labelFrame = CGRect(x: -45, y: 10, width: 210, height: 35)
        static let barFrame = CGRect(x: 10, y: 5, width: 100, height: 3)
        static let barCornerRadius: CGFloat = 1.5
    }
    
    enum Styling {
        static let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        static let textColor = NSColor.white
        static let textShadowColor = NSColor.black
        static let textShadowRadius: CGFloat = 7.0
        
        static let barBgColor = NSColor.black.withAlphaComponent(0.6).cgColor
        static let barFillBaseColor = NSColor.white.cgColor
        static let barShadowColor = NSColor.black.cgColor
        static let barShadowOpacity: Float = 1.0
        static let barShadowRadius: CGFloat = 3.0
    }
    
    enum Physics {
        static let smoothingFactor: CGFloat = 0.10
        static let idleDimTime: TimeInterval = 3.0
        static let idleHideTime: TimeInterval = 8.0
        static let dimAlpha: CGFloat = 0.3
        static let doubleClickDelay: TimeInterval = 0.22
    }
    
    enum Timing {
        static let maxProgressTime: TimeInterval = 1800.0 // 30 Minutes
        static let displayRefreshRate: TimeInterval = 0.1
    }
    
    enum Strings {
        static let timeFormat = "HH:mm"
        static let iconRunning = "timer"
        static let iconPaused = "pause.circle"
        static let statePlay = "▶"
        static let statePause = "⏸"
    }
}

// MARK: - Main Application Delegate
class AppDelegate: NSObject, NSApplicationDelegate {
    private var overlayWindow: NSWindow!
    private var textLabel: NSTextField!
    private var statusItem: NSStatusItem!
    
    private var progressBackground: CALayer!
    private var progressBar: CALayer!
    
    private var isRunning = true
    private var totalElapsedTime: TimeInterval = 0
    private var lastStartTime = Date()
    
    private var isUserHidden = false
    private var currentPosition: NSPoint = .zero
    private var lastMouseLocation: NSPoint = .zero
    private var lastMoveTime = Date()
    private var lastPulseTime = Date()
    private var targetAlpha: CGFloat = 1.0
    
    private var displayLink: CADisplayLink?
    private var displayTimer: Timer?
    private var globalEventMonitor: Any?
    
    // Cached Allocations
    private let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = Config.Strings.timeFormat
        return formatter
    }()
    
    private lazy var textAttributes: [NSAttributedString.Key: Any] = {
        let shadow = NSShadow()
        shadow.shadowColor = Config.Styling.textShadowColor
        shadow.shadowOffset = .zero
        shadow.shadowBlurRadius = Config.Styling.textShadowRadius
        
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = .center
        
        return [
            .font: Config.Styling.font,
            .foregroundColor: Config.Styling.textColor,
            .shadow: shadow,
            .paragraphStyle: paragraphStyle
        ]
    }()
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        setupWindow()
        setupMenuBar()
        setupInputMonitoring()
        setupEngines()
    }
    
    func applicationWillTerminate(_ notification: Notification) {
        if let monitor = globalEventMonitor {
            NSEvent.removeMonitor(monitor)
        }
        displayLink?.invalidate()
        displayTimer?.invalidate()
    }
    
    // MARK: - Core Initialization
    
    private func setupWindow() {
        overlayWindow = NSWindow(
            contentRect: CGRect(origin: .zero, size: Config.UI.windowSize),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        
        overlayWindow.isOpaque = false
        overlayWindow.backgroundColor = .clear
        overlayWindow.level = .screenSaver
        overlayWindow.ignoresMouseEvents = true
        overlayWindow.hasShadow = false
        overlayWindow.contentView?.wantsLayer = true
        
        setupTextLabel()
        setupProgressBars()
        // setupWindowBorder()
        
        overlayWindow.makeKeyAndOrderFront(nil)
        
        lastMouseLocation = NSEvent.mouseLocation
        currentPosition = NSPoint(
            x: lastMouseLocation.x + Config.UI.mouseOffset.x,
            y: lastMouseLocation.y + Config.UI.mouseOffset.y - overlayWindow.frame.height
        )
        overlayWindow.setFrameOrigin(currentPosition)
    }
    
    private func setupTextLabel() {
        textLabel = NSTextField(frame: Config.UI.labelFrame)
        textLabel.isEditable = false
        textLabel.isBordered = false
        textLabel.backgroundColor = .clear
        overlayWindow.contentView?.addSubview(textLabel)
    }
    
    private func setupProgressBars() {
        progressBackground = CALayer()
        progressBackground.frame = Config.UI.barFrame
        progressBackground.backgroundColor = Config.Styling.barBgColor
        progressBackground.cornerRadius = Config.UI.barCornerRadius
        overlayWindow.contentView?.layer?.addSublayer(progressBackground)
        
        progressBar = CALayer()
        progressBar.frame = CGRect(x: Config.UI.barFrame.minX, y: Config.UI.barFrame.minY, width: 0, height: Config.UI.barFrame.height)
        progressBar.backgroundColor = Config.Styling.barFillBaseColor
        progressBar.cornerRadius = Config.UI.barCornerRadius
        
        progressBar.shadowColor = Config.Styling.barShadowColor
        progressBar.shadowOffset = .zero
        progressBar.shadowOpacity = Config.Styling.barShadowOpacity
        progressBar.shadowRadius = Config.Styling.barShadowRadius
        
        overlayWindow.contentView?.layer?.addSublayer(progressBar)
    }
    
    // private func setupWindowBorder() {
    //     overlayWindow.contentView?.layer?.borderWidth = 1.0
    //     overlayWindow.contentView?.layer?.borderColor = NSColor.white.cgColor
    //     overlayWindow.contentView?.layer?.cornerRadius = 4.0
    // }
    
    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(handleMenuClick)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        updateMenuIcon()
    }
    
    private func setupInputMonitoring() {
        // Fast-path global monitor for immediate wake on hardware clicks and scrolls.
        // Purposely omits `.keyDown` so the utility requires ZERO Accessibility OS permissions.
        globalEventMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .scrollWheel]) { [weak self] _ in
            self?.wakeEngine()
        }
    }
    
    private func setupEngines() {
        // Run the pulse timer at 10Hz to handle both the stopwatch and the idle input polling
        let timer = Timer(timeInterval: Config.Timing.displayRefreshRate, repeats: true) { [weak self] _ in
            self?.tickPulse()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.displayTimer = timer
        
        if #available(macOS 14.0, *) {
            let link = overlayWindow.displayLink(target: self, selector: #selector(displayLinkTick(_:)))
            link.add(to: .main, forMode: .common)
            self.displayLink = link
        }
    }
    
    // MARK: - Engine Pulse & Wake Mechanics
    
    private func tickPulse() {
        let now = Date()
        let actualTimeSinceLastPulse = now.timeIntervalSince(lastPulseTime)
        lastPulseTime = now
        
        if !isUserHidden {
            let anyInput = CGEventType(rawValue: ~0)!
            let systemIdle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
            let currentMouse = NSEvent.mouseLocation
            
            // Dynamic check: If the system idle time is less than the actual time 
            // since we last checked (plus a 50ms buffer for thread scheduling micro-delays)
            if systemIdle <= (actualTimeSinceLastPulse + 0.05) || currentMouse != lastMouseLocation {
                wakeEngine()
            }
        }
        
        if !isUserHidden && overlayWindow.alphaValue > 0 {
            updateDisplay()
        }
    }
    
    private func wakeEngine() {
        if isUserHidden { return }
        lastMoveTime = Date()
        targetAlpha = 1.0
        
        // OS Scheduler Rescue: Bumps alpha above absolute zero to re-engage hardware VSync
        if overlayWindow.alphaValue == 0.0 {
            overlayWindow.alphaValue = 0.01
        }
        
        if let link = displayLink, link.isPaused {
            link.isPaused = false
        }
    }
    
    // MARK: - User Interactions
    
    private func updateMenuIcon() {
        let symbolName = isRunning ? Config.Strings.iconRunning : Config.Strings.iconPaused
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
            image.isTemplate = true
            let config = NSImage.SymbolConfiguration(textStyle: .body, scale: .medium)
            statusItem.button?.image = image.withSymbolConfiguration(config)
        }
    }
    
    @objc private func handleMenuClick() {
        guard let event = NSApp.currentEvent else { return }
        
        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu()
        } else if event.type == .leftMouseUp {
            if event.clickCount == 2 {
                NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(toggleStopwatch), object: nil)
                resetStopwatch()
            } else if event.clickCount == 1 {
                perform(#selector(toggleStopwatch), with: nil, afterDelay: Config.Physics.doubleClickDelay)
            }
        }
    }
    
    @objc private func toggleStopwatch() {
        if isRunning {
            totalElapsedTime += Date().timeIntervalSince(lastStartTime)
        } else {
            lastStartTime = Date()
        }
        isRunning.toggle()
        updateMenuIcon()
        updateDisplay()
    }
    
    @objc private func resetStopwatch() {
        totalElapsedTime = 0
        lastStartTime = Date()
        updateDisplay()
    }
    
    private func showContextMenu() {
        let menu = NSMenu()
        let toggleTitle = isUserHidden ? "Show Tracker" : "Hide Tracker"
        menu.addItem(NSMenuItem(title: toggleTitle, action: #selector(toggleVisibility), keyEquivalent: ""))
        menu.addItem(NSMenuItem.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "q"))
        
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }
    
    @objc private func toggleVisibility() {
        isUserHidden.toggle()
        if isUserHidden {
            overlayWindow.alphaValue = 0
            displayLink?.isPaused = true
        } else {
            wakeEngine()
        }
    }
    
    @objc private func quitApp() {
        NSApplication.shared.terminate(self)
    }
    
    // MARK: - Render Loop & Physics
    
    private func updateDisplay() {
        let now = Date()
        let timeString = timeFormatter.string(from: now)
        
        var currentElapsed = totalElapsedTime
        if isRunning {
            currentElapsed += now.timeIntervalSince(lastStartTime)
        }
        
        let hours = Int(currentElapsed) / 3600
        let minutes = Int(currentElapsed) / 60 % 60
        let seconds = Int(currentElapsed) % 60
        let stopwatchString = String(format: "%02i:%02i:%02i", hours, minutes, seconds)
        
        let stateIcon = isRunning ? Config.Strings.statePlay : Config.Strings.statePause
        let displayString = "\(timeString)\n\(stateIcon) \(stopwatchString)"
        
        textLabel.attributedStringValue = NSAttributedString(string: displayString, attributes: textAttributes)
        updateProgressBar(elapsed: currentElapsed)
    }
    
    private func updateProgressBar(elapsed: TimeInterval) {
        let fraction = CGFloat(min(elapsed / Config.Timing.maxProgressTime, 1.0))
        let newWidth = Config.UI.barFrame.width * fraction
        
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        
        let frameRect = CGRect(
            x: Config.UI.barFrame.minX,
            y: Config.UI.barFrame.minY,
            width: newWidth,
            height: Config.UI.barFrame.height
        )
        progressBar.frame = frameRect
        
        progressBar.shadowPath = CGPath(
            roundedRect: CGRect(origin: .zero, size: frameRect.size),
            cornerWidth: Config.UI.barCornerRadius,
            cornerHeight: Config.UI.barCornerRadius,
            transform: nil
        )
        
        let shiftVal = 1.0 - fraction
        progressBar.backgroundColor = NSColor(calibratedRed: 1.0, green: shiftVal, blue: shiftVal, alpha: 1.0).cgColor
        
        CATransaction.commit()
    }
    
    @objc private func displayLinkTick(_ sender: CADisplayLink) {
        applyPhysicsAndFading()
    }
    
    private func applyPhysicsAndFading() {
        if isUserHidden { return }
        
        let mouseLocation = NSEvent.mouseLocation
        
        if mouseLocation != lastMouseLocation {
            lastMoveTime = Date()
            lastMouseLocation = mouseLocation
            targetAlpha = 1.0
        } else {
            let idleTime = Date().timeIntervalSince(lastMoveTime)
            if idleTime > Config.Physics.idleHideTime {
                targetAlpha = 0.0
            } else if idleTime > Config.Physics.idleDimTime {
                targetAlpha = Config.Physics.dimAlpha
            }
        }
        
        let currentAlpha = overlayWindow.alphaValue
        if abs(currentAlpha - targetAlpha) > 0.01 {
            overlayWindow.alphaValue = currentAlpha + ((targetAlpha - currentAlpha) * 0.1)
        } else {
            overlayWindow.alphaValue = targetAlpha
        }
        
        if overlayWindow.alphaValue == 0 && targetAlpha == 0 {
            displayLink?.isPaused = true
            return
        }
        
        var targetX = mouseLocation.x + Config.UI.mouseOffset.x
        var targetY = mouseLocation.y + Config.UI.mouseOffset.y - overlayWindow.frame.height
        
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? overlayWindow.screen ?? NSScreen.main {
            let safeBounds = screen.visibleFrame
            
            targetX = max(safeBounds.minX + Config.UI.screenPadding, 
                          min(targetX, safeBounds.maxX - overlayWindow.frame.width - Config.UI.screenPadding))
            
            targetY = max(safeBounds.minY + Config.UI.screenPadding, 
                          min(targetY, safeBounds.maxY - overlayWindow.frame.height - Config.UI.screenPadding))
        }
        
        currentPosition.x += (targetX - currentPosition.x) * Config.Physics.smoothingFactor
        currentPosition.y += (targetY - currentPosition.y) * Config.Physics.smoothingFactor
        
        if abs(targetX - currentPosition.x) < 0.5 && abs(targetY - currentPosition.y) < 0.5 {
            currentPosition.x = targetX
            currentPosition.y = targetY
        }
        
        overlayWindow.setFrameOrigin(currentPosition)
    }
}

// Application Initialization
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()