import AppKit
import ApplicationServices
import Cocoa
import CoreGraphics
import CoreImage
import CoreMedia
import Foundation
import IOKit
import ImageIO
import Network
import ScreenCaptureKit
import UniformTypeIdentifiers

// MARK: - Logging

private func logInfo(_ message: String) {
    NSLog("[ClassroomAgent] %@", message)
}

// MARK: - Configuration

struct AgentConfig: Decodable {
    let psk: String
    let seatLabel: String?
    let fallbackHost: String
    let fallbackPort: UInt16
    let wsPath: String
    let preferStaticFallback: Bool
    let thumbnailMaxWidth: Int
    let thumbnailMaxHeight: Int
    let thumbnailFps: Double
    let thumbnailJpegQuality: Double
    let inspectMaxWidth: Int
    let inspectMaxHeight: Int
    let inspectFps: Double
    let inspectJpegQuality: Double
    let heartbeatIntervalSeconds: Double
    let disconnectUnlockSeconds: Double
    let frameDiffThreshold: Double
    let keyframeIntervalSeconds: Double
    let emergencyUnlockCode: String?

    enum CodingKeys: String, CodingKey {
        case psk
        case seatLabel = "seat_label"
        case fallbackHost = "fallback_host"
        case fallbackPort = "fallback_port"
        case wsPath = "ws_path"
        case preferStaticFallback = "prefer_static_fallback"
        case thumbnailMaxWidth = "thumbnail_max_width"
        case thumbnailMaxHeight = "thumbnail_max_height"
        case thumbnailFps = "thumbnail_fps"
        case thumbnailJpegQuality = "thumbnail_jpeg_quality"
        case inspectMaxWidth = "inspect_max_width"
        case inspectMaxHeight = "inspect_max_height"
        case inspectFps = "inspect_fps"
        case inspectJpegQuality = "inspect_jpeg_quality"
        case heartbeatIntervalSeconds = "heartbeat_interval_seconds"
        case disconnectUnlockSeconds = "disconnect_unlock_seconds"
        case frameDiffThreshold = "frame_diff_threshold"
        case keyframeIntervalSeconds = "keyframe_interval_seconds"
        case emergencyUnlockCode = "emergency_unlock_code"
    }

    init(
        psk: String,
        seatLabel: String?,
        fallbackHost: String,
        fallbackPort: UInt16,
        wsPath: String,
        preferStaticFallback: Bool,
        thumbnailMaxWidth: Int,
        thumbnailMaxHeight: Int,
        thumbnailFps: Double,
        thumbnailJpegQuality: Double,
        inspectMaxWidth: Int,
        inspectMaxHeight: Int,
        inspectFps: Double,
        inspectJpegQuality: Double,
        heartbeatIntervalSeconds: Double,
        disconnectUnlockSeconds: Double,
        frameDiffThreshold: Double,
        keyframeIntervalSeconds: Double,
        emergencyUnlockCode: String?
    ) {
        self.psk = psk
        self.seatLabel = seatLabel
        self.fallbackHost = fallbackHost
        self.fallbackPort = fallbackPort
        self.wsPath = wsPath
        self.preferStaticFallback = preferStaticFallback
        self.thumbnailMaxWidth = thumbnailMaxWidth
        self.thumbnailMaxHeight = thumbnailMaxHeight
        self.thumbnailFps = thumbnailFps
        self.thumbnailJpegQuality = thumbnailJpegQuality
        self.inspectMaxWidth = inspectMaxWidth
        self.inspectMaxHeight = inspectMaxHeight
        self.inspectFps = inspectFps
        self.inspectJpegQuality = inspectJpegQuality
        self.heartbeatIntervalSeconds = heartbeatIntervalSeconds
        self.disconnectUnlockSeconds = disconnectUnlockSeconds
        self.frameDiffThreshold = frameDiffThreshold
        self.keyframeIntervalSeconds = keyframeIntervalSeconds
        self.emergencyUnlockCode = emergencyUnlockCode
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        psk = try c.decodeIfPresent(String.self, forKey: .psk) ?? "CHANGE_ME_PRE_SHARED_KEY"
        seatLabel = try c.decodeIfPresent(String.self, forKey: .seatLabel)
        fallbackHost = try c.decodeIfPresent(String.self, forKey: .fallbackHost) ?? "127.0.0.1"
        fallbackPort = try c.decodeIfPresent(UInt16.self, forKey: .fallbackPort) ?? 8000
        wsPath = try c.decodeIfPresent(String.self, forKey: .wsPath) ?? "/ws/student"
        preferStaticFallback = try c.decodeIfPresent(Bool.self, forKey: .preferStaticFallback) ?? false
        thumbnailMaxWidth = try c.decodeIfPresent(Int.self, forKey: .thumbnailMaxWidth) ?? 480
        thumbnailMaxHeight = try c.decodeIfPresent(Int.self, forKey: .thumbnailMaxHeight) ?? 270
        thumbnailFps = try c.decodeIfPresent(Double.self, forKey: .thumbnailFps) ?? 0.33
        thumbnailJpegQuality = try c.decodeIfPresent(Double.self, forKey: .thumbnailJpegQuality) ?? 0.40
        inspectMaxWidth = try c.decodeIfPresent(Int.self, forKey: .inspectMaxWidth) ?? 960
        inspectMaxHeight = try c.decodeIfPresent(Int.self, forKey: .inspectMaxHeight) ?? 540
        inspectFps = try c.decodeIfPresent(Double.self, forKey: .inspectFps) ?? 2.0
        inspectJpegQuality = try c.decodeIfPresent(Double.self, forKey: .inspectJpegQuality) ?? 0.60
        heartbeatIntervalSeconds = try c.decodeIfPresent(Double.self, forKey: .heartbeatIntervalSeconds) ?? 5.0
        disconnectUnlockSeconds = try c.decodeIfPresent(Double.self, forKey: .disconnectUnlockSeconds) ?? 20.0
        frameDiffThreshold = try c.decodeIfPresent(Double.self, forKey: .frameDiffThreshold) ?? 2.5
        keyframeIntervalSeconds = try c.decodeIfPresent(Double.self, forKey: .keyframeIntervalSeconds) ?? 20.0
        emergencyUnlockCode = try c.decodeIfPresent(String.self, forKey: .emergencyUnlockCode)
    }

    static func load() -> AgentConfig {
        let paths = [
            "/Library/Application Support/ClassroomAgent/config.json",
            NSHomeDirectory() + "/Library/Application Support/ClassroomAgent/config.json",
            Bundle.main.bundlePath + "/Contents/Resources/config.json"
        ]
        for path in paths {
            if FileManager.default.fileExists(atPath: path),
               let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
               let parsed = try? JSONDecoder().decode(AgentConfig.self, from: data) {
                logInfo("Loaded configuration from \(path)")
                return parsed
            }
        }
        let env = ProcessInfo.processInfo.environment
        return AgentConfig(
            psk: env["CLASSROOM_PSK"] ?? "CHANGE_ME_PRE_SHARED_KEY",
            seatLabel: env["CLASSROOM_SEAT_LABEL"],
            fallbackHost: env["CLASSROOM_HOST"] ?? "127.0.0.1",
            fallbackPort: UInt16(env["CLASSROOM_PORT"] ?? "8000") ?? 8000,
            wsPath: env["CLASSROOM_WS_PATH"] ?? "/ws/student",
            preferStaticFallback: false,
            thumbnailMaxWidth: 480,
            thumbnailMaxHeight: 270,
            thumbnailFps: 0.33,
            thumbnailJpegQuality: 0.40,
            inspectMaxWidth: 960,
            inspectMaxHeight: 540,
            inspectFps: 2.0,
            inspectJpegQuality: 0.60,
            heartbeatIntervalSeconds: 5.0,
            disconnectUnlockSeconds: 20.0,
            frameDiffThreshold: 2.5,
            keyframeIntervalSeconds: 20.0,
            emergencyUnlockCode: env["CLASSROOM_EMERGENCY_UNLOCK"]
        )
    }
}

// MARK: - Hardware Identity

private func hardwareUUID() -> String {
    let matching = IOServiceMatching("IOPlatformExpertDevice")
    let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
    if service != 0 {
        defer { IOObjectRelease(service) }
        if let prop = IORegistryEntryCreateCFProperty(service, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String {
            return prop
        }
    }
    return Host.current().localizedName ?? ProcessInfo.processInfo.hostName
}

// MARK: - Bonjour / mDNS Discovery (NWBrowser)

final class ServiceDiscoverer {
    private var browser: NWBrowser?
    private var probeConnection: NWConnection?
    private var fallbackWorkItem: DispatchWorkItem?
    private let queue = DispatchQueue(label: "com.school.classroomagent.mdns")
    private let config: AgentConfig
    private let onResolved: (URL) -> Void
    private var hasDelivered = false

    init(config: AgentConfig, onResolved: @escaping (URL) -> Void) {
        self.config = config
        self.onResolved = onResolved
    }

    func start() {
        stop()
        hasDelivered = false

        if config.preferStaticFallback {
            deliverFallback()
            return
        }

        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(type: "_classroom._tcp", domain: "local.")
        let browser = NWBrowser(for: descriptor, using: params)
        self.browser = browser

        browser.stateUpdateHandler = { [weak self] state in
            if case .failed(let err) = state {
                logInfo("NWBrowser failed: \(err.localizedDescription); using fallback")
                self?.deliverFallback()
            }
        }

        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self = self, !self.hasDelivered else { return }
            guard let first = results.first else { return }

            var wsPath = self.config.wsPath
            if case .bonjour(let txtRecord) = first.metadata,
               let pathValue = txtRecord.dictionary["ws_path"], !pathValue.isEmpty {
                wsPath = pathValue
            }
            self.resolveEndpoint(first.endpoint, wsPath: wsPath)
        }

        browser.start(queue: queue)

        let timer = DispatchWorkItem { [weak self] in
            guard let self = self, !self.hasDelivered else { return }
            logInfo("mDNS discovery timed out after 5s; falling back to \(self.config.fallbackHost):\(self.config.fallbackPort)")
            self.deliverFallback()
        }
        fallbackWorkItem = timer
        queue.asyncAfter(deadline: .now() + 5.0, execute: timer)
    }

    func stop() {
        fallbackWorkItem?.cancel()
        fallbackWorkItem = nil
        probeConnection?.cancel()
        probeConnection = nil
        browser?.cancel()
        browser = nil
    }

    private func resolveEndpoint(_ endpoint: NWEndpoint, wsPath: String) {
        probeConnection?.cancel()
        let params = NWParameters.tcp
        if let ipOpts = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ipOpts.version = .v4
        }
        let conn = NWConnection(to: endpoint, using: params)
        probeConnection = conn

        conn.stateUpdateHandler = { [weak self] state in
            guard let self = self, !self.hasDelivered else { return }
            switch state {
            case .ready:
                if case .hostPort(let host, let port) = conn.currentPath?.remoteEndpoint,
                   let hostStr = self.ipv4String(from: host) {
                    let cleanPath = wsPath.hasPrefix("/") ? wsPath : "/\(wsPath)"
                    if let url = URL(string: "ws://\(hostStr):\(port.rawValue)\(cleanPath)") {
                        self.hasDelivered = true
                        self.stop()
                        logInfo("mDNS resolved teacher console -> \(url.absoluteString)")
                        self.onResolved(url)
                    }
                }
            case .failed:
                self.deliverFallback()
            default:
                break
            }
        }
        conn.start(queue: queue)
    }

    private func ipv4String(from host: NWEndpoint.Host) -> String? {
        switch host {
        case .ipv4(let addr):
            let raw = addr.rawValue
            guard raw.count >= 4 else { return nil }
            return "\(raw[0]).\(raw[1]).\(raw[2]).\(raw[3])"
        case .name(let name, _):
            return name
        default:
            return nil
        }
    }

    private func deliverFallback() {
        guard !hasDelivered else { return }
        hasDelivered = true
        stop()
        let cleanPath = config.wsPath.hasPrefix("/") ? config.wsPath : "/\(config.wsPath)"
        if let url = URL(string: "ws://\(config.fallbackHost):\(config.fallbackPort)\(cleanPath)") {
            onResolved(url)
        }
    }
}

// MARK: - Kiosk Lock Controller

final class LockOverlayWindow: NSWindow {
    var allowInputForEmergencyPrompt = false
    var onToggleEmergencyPrompt: (() -> Void)?
    var onCancelEmergencyPrompt: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    private func isEmergencyChord(_ event: NSEvent) -> Bool {
        let required: NSEvent.ModifierFlags = [.command, .option, .control, .shift]
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        return mods.contains(required) && event.charactersIgnoringModifiers?.lowercased() == "u"
    }

    override func keyDown(with event: NSEvent) {
        if isEmergencyChord(event) {
            onToggleEmergencyPrompt?()
            return
        }
        if allowInputForEmergencyPrompt {
            if event.keyCode == 53 { // Escape
                onCancelEmergencyPrompt?()
                return
            }
            super.keyDown(with: event)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if isEmergencyChord(event) {
            onToggleEmergencyPrompt?()
            return true
        }
        if allowInputForEmergencyPrompt {
            if event.keyCode == 53 { // Escape
                onCancelEmergencyPrompt?()
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

final class KioskLockController: NSObject {
    private var windows: [LockOverlayWindow] = []
    private var warningLabels: [NSTextField] = []
    private var emergencyContainer: NSStackView?
    private var emergencyField: NSSecureTextField?
    private var emergencyErrorLabel: NSTextField?
    private(set) var isLocked = false
    private var currentMessage = "Attention Please — Look at the front"
    private var currentWarning: String?
    private let seatLabel: String
    private let emergencySecret: String
    private let onLocalEmergencyUnlock: (() -> Void)?
    private var screenObserver: NSObjectProtocol?
    private var appObserver: NSObjectProtocol?

    init(seatLabel: String, emergencySecret: String, onLocalEmergencyUnlock: (() -> Void)? = nil) {
        self.seatLabel = seatLabel
        self.emergencySecret = emergencySecret
        self.onLocalEmergencyUnlock = onLocalEmergencyUnlock
        super.init()
    }

    func lock(message: String) {
        DispatchQueue.main.async {
            self.currentMessage = message.isEmpty ? "Attention Please — Look at the front" : message
            self.currentWarning = nil
            self.isLocked = true
            self.applyPresentationOptions(locked: true)
            self.rebuildOverlayWindows()
            self.installObservers()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func unlock() {
        DispatchQueue.main.async {
            self.isLocked = false
            self.currentWarning = nil
            self.removeObservers()
            for win in self.windows {
                win.orderOut(nil)
                win.close()
            }
            self.windows.removeAll()
            self.warningLabels.removeAll()
            self.emergencyContainer = nil
            self.emergencyField = nil
            self.emergencyErrorLabel = nil
            self.applyPresentationOptions(locked: false)
        }
    }

    func setConnectionWarning(_ text: String?) {
        DispatchQueue.main.async {
            self.currentWarning = text
            for label in self.warningLabels {
                if let text = text, !text.isEmpty {
                    label.stringValue = text
                    label.isHidden = false
                } else {
                    label.stringValue = ""
                    label.isHidden = true
                }
            }
        }
    }

    func lockToLoginWindow() {
        let frameworkPath = "/System/Library/PrivateFrameworks/login.framework/Versions/Current/login"
        guard let handle = dlopen(frameworkPath, RTLD_LAZY) else {
            logInfo("Unable to open login.framework")
            return
        }
        defer { dlclose(handle) }
        typealias SACLockFn = @convention(c) () -> Void
        if let sym = dlsym(handle, "SACLockScreenImmediate") {
            let fn = unsafeBitCast(sym, to: SACLockFn.self)
            fn()
        } else {
            logInfo("SACLockScreenImmediate symbol not found")
        }
    }

    private func applyPresentationOptions(locked: Bool) {
        if locked {
            NSApp.presentationOptions = [
                .hideDock,
                .hideMenuBar,
                .disableProcessSwitching,
                .disableForceQuit,
                .disableSessionTermination,
                .disableHideApplication
            ]
        } else {
            NSApp.presentationOptions = []
        }
    }

    private func rebuildOverlayWindows() {
        for win in windows {
            win.orderOut(nil)
            win.close()
        }
        windows.removeAll()
        warningLabels.removeAll()
        emergencyContainer = nil
        emergencyField = nil
        emergencyErrorLabel = nil

        let shieldLevel = NSWindow.Level(rawValue: Int(CGShieldingWindowLevel()))
        for (index, screen) in NSScreen.screens.enumerated() {
            let isPrimary = (index == 0)
            let win = LockOverlayWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false,
                screen: screen
            )
            win.level = shieldLevel
            win.backgroundColor = NSColor(calibratedRed: 0.04, green: 0.07, blue: 0.14, alpha: 1.0)
            win.isOpaque = true
            win.hasShadow = false
            win.ignoresMouseEvents = false
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            win.contentView = buildContentView(frame: screen.frame, includeEmergencyPrompt: isPrimary)
            if isPrimary {
                win.onToggleEmergencyPrompt = { [weak self] in
                    self?.toggleEmergencyPrompt()
                }
                win.onCancelEmergencyPrompt = { [weak self] in
                    self?.setEmergencyPromptVisible(false)
                }
            }
            win.makeKeyAndOrderFront(nil)
            windows.append(win)
        }
    }

    private func buildContentView(frame: NSRect, includeEmergencyPrompt: Bool) -> NSView {
        let root = NSView(frame: NSRect(origin: .zero, size: frame.size))
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor(calibratedRed: 0.04, green: 0.07, blue: 0.14, alpha: 1.0).cgColor

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false

        if let lockImg = NSImage(systemSymbolName: "lock.shield.fill", accessibilityDescription: "Locked") {
            let imgView = NSImageView(image: lockImg)
            imgView.contentTintColor = NSColor.systemOrange
            imgView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 72, weight: .semibold)
            stack.addArrangedSubview(imgView)
        }

        let title = NSTextField(labelWithString: currentMessage)
        title.font = NSFont.systemFont(ofSize: 38, weight: .bold)
        title.textColor = .white
        title.alignment = .center
        title.lineBreakMode = .byWordWrapping
        title.maximumNumberOfLines = 4
        title.preferredMaxLayoutWidth = max(480, frame.width * 0.72)
        stack.addArrangedSubview(title)

        let subtitle = NSTextField(labelWithString: "Screen locked by Teacher Console • \(seatLabel)")
        subtitle.font = NSFont.systemFont(ofSize: 18, weight: .medium)
        subtitle.textColor = NSColor(calibratedWhite: 0.72, alpha: 1.0)
        subtitle.alignment = .center
        stack.addArrangedSubview(subtitle)

        let warningLabel = NSTextField(labelWithString: currentWarning ?? "")
        warningLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 16, weight: .semibold)
        warningLabel.textColor = NSColor.systemOrange
        warningLabel.alignment = .center
        warningLabel.isHidden = (currentWarning == nil || currentWarning?.isEmpty == true)
        stack.addArrangedSubview(warningLabel)
        warningLabels.append(warningLabel)

        if includeEmergencyPrompt {
            let promptStack = NSStackView()
            promptStack.orientation = .vertical
            promptStack.alignment = .centerX
            promptStack.spacing = 8
            promptStack.isHidden = true

            let promptHint = NSTextField(labelWithString: "Teacher Override: Enter PSK or emergency unlock code")
            promptHint.font = NSFont.systemFont(ofSize: 13, weight: .medium)
            promptHint.textColor = NSColor(calibratedWhite: 0.78, alpha: 1.0)
            promptStack.addArrangedSubview(promptHint)

            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8

            let field = NSSecureTextField()
            field.placeholderString = "Override code / PSK"
            field.target = self
            field.action = #selector(submitEmergencyUnlock)
            field.translatesAutoresizingMaskIntoConstraints = false
            field.widthAnchor.constraint(equalToConstant: 240).isActive = true
            row.addArrangedSubview(field)

            let unlockBtn = NSButton(title: "Unlock", target: self, action: #selector(submitEmergencyUnlock))
            unlockBtn.bezelStyle = .rounded
            row.addArrangedSubview(unlockBtn)

            let cancelBtn = NSButton(title: "Cancel", target: self, action: #selector(cancelEmergencyUnlock))
            cancelBtn.bezelStyle = .rounded
            row.addArrangedSubview(cancelBtn)

            promptStack.addArrangedSubview(row)

            let errLabel = NSTextField(labelWithString: "")
            errLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            errLabel.textColor = NSColor.systemRed
            errLabel.isHidden = true
            promptStack.addArrangedSubview(errLabel)

            stack.addArrangedSubview(promptStack)
            self.emergencyContainer = promptStack
            self.emergencyField = field
            self.emergencyErrorLabel = errLabel
        }

        root.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: root.centerYAnchor)
        ])
        return root
    }

    private func toggleEmergencyPrompt() {
        let shouldShow = emergencyContainer?.isHidden ?? true
        setEmergencyPromptVisible(shouldShow)
    }

    private func setEmergencyPromptVisible(_ visible: Bool) {
        DispatchQueue.main.async {
            self.emergencyContainer?.isHidden = !visible
            self.emergencyErrorLabel?.isHidden = true
            self.emergencyErrorLabel?.stringValue = ""
            if let primary = self.windows.first {
                primary.allowInputForEmergencyPrompt = visible
                if visible {
                    primary.makeKeyAndOrderFront(nil)
                    if let field = self.emergencyField {
                        field.stringValue = ""
                        primary.makeFirstResponder(field)
                    }
                } else {
                    primary.makeFirstResponder(nil)
                }
            }
        }
    }

    @objc private func cancelEmergencyUnlock() {
        setEmergencyPromptVisible(false)
    }

    @objc private func submitEmergencyUnlock() {
        let entered = emergencyField?.stringValue ?? ""
        guard !emergencySecret.isEmpty, entered == emergencySecret else {
            emergencyErrorLabel?.stringValue = "Invalid override code"
            emergencyErrorLabel?.isHidden = false
            return
        }
        logInfo("Local teacher emergency unlock accepted")
        unlock()
        onLocalEmergencyUnlock?()
    }

    private func installObservers() {
        if screenObserver == nil {
            screenObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self = self, self.isLocked else { return }
                self.rebuildOverlayWindows()
            }
        }
        if appObserver == nil {
            appObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self = self, self.isLocked else { return }
                NSApp.activate(ignoringOtherApps: true)
                self.windows.first?.makeKeyAndOrderFront(nil)
            }
        }
    }

    private func removeObservers() {
        if let obs = screenObserver {
            NotificationCenter.default.removeObserver(obs)
            screenObserver = nil
        }
        if let obs = appObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(obs)
            appObserver = nil
        }
    }
}

// MARK: - Screen Capture (ScreenCaptureKit + CGDisplayCreateImage Fallback)

final class ScreenCaptureManager: NSObject, SCStreamOutput {
    struct Profile {
        let maxWidth: Int
        let maxHeight: Int
        let fps: Double
        let jpegQuality: Double
        let isInspect: Bool
    }

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let captureQueue = DispatchQueue(label: "com.school.classroomagent.capture")
    private var stream: SCStream?
    private var fallbackTimer: DispatchSourceTimer?
    private var staggerWorkItem: DispatchWorkItem?
    private var currentProfile: Profile
    private let frameDiffThreshold: Double
    private let keyframeIntervalSeconds: Double
    private var lastSentTime: CFAbsoluteTime = 0
    private var lastFingerprint: [UInt8]?
    private var isPaused = false
    private var isLockedHint = false
    private let onFrame: (Data, Int, Int, Bool) -> Void

    init(
        initialProfile: Profile,
        frameDiffThreshold: Double,
        keyframeIntervalSeconds: Double,
        onFrame: @escaping (Data, Int, Int, Bool) -> Void
    ) {
        self.currentProfile = initialProfile
        self.frameDiffThreshold = max(0.0, frameDiffThreshold)
        self.keyframeIntervalSeconds = max(5.0, keyframeIntervalSeconds)
        self.onFrame = onFrame
        super.init()
    }

    func start(staggerSeconds: Double = 0) {
        captureQueue.async {
            self.isPaused = false
            self.lastFingerprint = nil
            self.scheduleStart(staggerSeconds: staggerSeconds)
        }
    }

    func stop() {
        captureQueue.async {
            self.stopInternal()
        }
    }

    func pause() {
        captureQueue.async {
            self.isPaused = true
            self.stopInternal()
        }
    }

    func resume(with profile: Profile, staggerSeconds: Double = 0) {
        captureQueue.async {
            let wasPaused = self.isPaused
            self.isPaused = false
            self.currentProfile = profile
            self.lastFingerprint = nil
            if wasPaused || (self.stream == nil && self.fallbackTimer == nil) {
                self.scheduleStart(staggerSeconds: staggerSeconds)
            } else if let stream = self.stream {
                let cfg = self.makeSCConfig(for: profile)
                stream.updateConfiguration(cfg) { err in
                    if let err = err {
                        logInfo("SCStream updateConfiguration failed: \(err.localizedDescription)")
                    }
                }
            } else if self.fallbackTimer != nil {
                self.startCGDisplayFallback()
            }
        }
    }

    func setLockedHint(_ locked: Bool) {
        captureQueue.async {
            self.isLockedHint = locked
            self.lastFingerprint = nil
        }
    }

    func updateProfile(_ profile: Profile) {
        resume(with: profile, staggerSeconds: 0)
    }

    private func scheduleStart(staggerSeconds: Double) {
        staggerWorkItem?.cancel()
        staggerWorkItem = nil
        if staggerSeconds > 0.05 {
            let item = DispatchWorkItem { [weak self] in
                guard let self = self, !self.isPaused else { return }
                self.startScreenCaptureKit()
            }
            staggerWorkItem = item
            captureQueue.asyncAfter(deadline: .now() + staggerSeconds, execute: item)
        } else {
            startScreenCaptureKit()
        }
    }

    private func stopInternal() {
        staggerWorkItem?.cancel()
        staggerWorkItem = nil
        fallbackTimer?.cancel()
        fallbackTimer = nil
        if let stream = stream {
            stream.stopCapture { _ in }
            self.stream = nil
        }
    }

    private func makeSCConfig(for profile: Profile) -> SCStreamConfiguration {
        let cfg = SCStreamConfiguration()
        cfg.width = profile.maxWidth
        cfg.height = profile.maxHeight
        let safeFps = max(0.1, profile.fps)
        cfg.minimumFrameInterval = CMTime(seconds: 1.0 / safeFps, preferredTimescale: 600)
        cfg.queueDepth = 2
        cfg.showsCursor = true
        cfg.pixelFormat = kCVPixelFormatType_32BGRA
        return cfg
    }

    private func startScreenCaptureKit() {
        guard !isPaused else { return }
        guard CGPreflightScreenCaptureAccess() else {
            logInfo("Screen Recording permission not yet granted; using CGDisplay fallback timer")
            startCGDisplayFallback()
            return
        }

        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { [weak self] content, error in
            guard let self = self, !self.isPaused else { return }
            if let error = error {
                logInfo("SCShareableContent error: \(error.localizedDescription); falling back to CGDisplayCreateImage")
                self.startCGDisplayFallback()
                return
            }
            guard let display = content?.displays.first else {
                logInfo("No displays found via SCShareableContent; falling back to CGDisplayCreateImage")
                self.startCGDisplayFallback()
                return
            }

            let filter = SCContentFilter(display: display, excludingWindows: [])
            let cfg = self.makeSCConfig(for: self.currentProfile)
            let stream = SCStream(filter: filter, configuration: cfg, delegate: nil)
            do {
                try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: self.captureQueue)
                stream.startCapture { [weak self] err in
                    guard let self = self else { return }
                    if self.isPaused {
                        stream.stopCapture { _ in }
                        return
                    }
                    if let err = err {
                        logInfo("SCStream startCapture failed: \(err.localizedDescription); falling back")
                        self.startCGDisplayFallback()
                    } else {
                        logInfo("ScreenCaptureKit stream started")
                        self.stream = stream
                    }
                }
            } catch {
                logInfo("SCStream addStreamOutput error: \(error.localizedDescription)")
                self.startCGDisplayFallback()
            }
        }
    }

    private func startCGDisplayFallback() {
        guard !isPaused else { return }
        fallbackTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: captureQueue)
        let interval = max(0.25, 1.0 / max(0.1, currentProfile.fps))
        timer.schedule(deadline: .now(), repeating: interval)
        timer.setEventHandler { [weak self] in
            guard let self = self, !self.isPaused else { return }
            guard let cgImage = CGDisplayCreateImage(CGMainDisplayID()) else { return }
            let ciImage = CIImage(cgImage: cgImage)
            self.encodeAndEmit(ciImage: ciImage)
        }
        fallbackTimer = timer
        timer.resume()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of outputType: SCStreamOutputType) {
        guard outputType == .screen, !isPaused else { return }
        let now = CFAbsoluteTimeGetCurrent()
        let minDelta = 0.85 / max(0.1, currentProfile.fps)
        if now - lastSentTime < minDelta { return }
        guard let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let ciImage = CIImage(cvImageBuffer: imageBuffer)
        encodeAndEmit(ciImage: ciImage)
    }

    private func computeFingerprint(cgImage: CGImage) -> [UInt8]? {
        let w = 32
        let h = 18
        var buffer = [UInt8](repeating: 0, count: w * h)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: &buffer,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .low
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buffer
    }

    private func meanAbsoluteDiff(_ a: [UInt8], _ b: [UInt8]) -> Double {
        let count = min(a.count, b.count)
        guard count > 0 else { return 255.0 }
        var sum = 0
        for i in 0..<count {
            sum += abs(Int(a[i]) - Int(b[i]))
        }
        return Double(sum) / Double(count)
    }

    private func encodeAndEmit(ciImage: CIImage) {
        guard !isPaused else { return }
        let extent = ciImage.extent
        guard extent.width > 0 && extent.height > 0 else { return }

        let targetW = CGFloat(currentProfile.maxWidth)
        let targetH = CGFloat(currentProfile.maxHeight)
        let scale = min(1.0, min(targetW / extent.width, targetH / extent.height))
        let scaled = scale < 0.99
            ? ciImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            : ciImage

        let outW = Int(scaled.extent.width.rounded())
        let outH = Int(scaled.extent.height.rounded())
        guard let cgOut = ciContext.createCGImage(scaled, from: scaled.extent) else { return }

        let now = CFAbsoluteTimeGetCurrent()
        let fingerprint = computeFingerprint(cgImage: cgOut)
        let effectiveKeyframe = isLockedHint ? 30.0 : (currentProfile.isInspect ? 5.0 : keyframeIntervalSeconds)
        if let fp = fingerprint, let prev = lastFingerprint, frameDiffThreshold > 0 {
            let mad = meanAbsoluteDiff(fp, prev)
            if mad < frameDiffThreshold && (now - lastSentTime) < effectiveKeyframe {
                return
            }
        }

        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            return
        }
        let opts: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: currentProfile.jpegQuality]
        CGImageDestinationAddImage(dest, cgOut, opts as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return }

        lastFingerprint = fingerprint
        lastSentTime = CFAbsoluteTimeGetCurrent()
        onFrame(mutableData as Data, outW, outH, currentProfile.isInspect)
    }
}

// MARK: - WebSocket Client & Reconnect Loop

final class ClassroomClient: NSObject, URLSessionWebSocketDelegate {
    private let config: AgentConfig
    private let studentID: String
    private let seatLabel: String
    private let hostname: String
    private lazy var lockController: KioskLockController = {
        let override = (config.emergencyUnlockCode?.isEmpty == false) ? config.emergencyUnlockCode! : config.psk
        return KioskLockController(seatLabel: self.seatLabel, emergencySecret: override) { [weak self] in
            guard let self = self else { return }
            self.stateQueue.async {
                self.cancelDisconnectUnlockFailsafe()
            }
            self.captureManager.setLockedHint(false)
            self.sendHeartbeat()
        }
    }()
    private lazy var discoverer = ServiceDiscoverer(config: config) { [weak self] url in
        self?.connect(to: url)
    }
    private lazy var captureManager: ScreenCaptureManager = {
        let initial = ScreenCaptureManager.Profile(
            maxWidth: config.thumbnailMaxWidth,
            maxHeight: config.thumbnailMaxHeight,
            fps: config.thumbnailFps,
            jpegQuality: config.thumbnailJpegQuality,
            isInspect: false
        )
        return ScreenCaptureManager(
            initialProfile: initial,
            frameDiffThreshold: config.frameDiffThreshold,
            keyframeIntervalSeconds: config.keyframeIntervalSeconds
        ) { [weak self] jpeg, w, h, isInspect in
            self?.sendBinaryFrame(jpeg: jpeg, width: w, height: h, isInspect: isInspect)
        }
    }()

    private lazy var urlSession = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
    private var webSocketTask: URLSessionWebSocketTask?
    private var heartbeatTimer: DispatchSourceTimer?
    private var disconnectUnlockTimer: DispatchSourceTimer?
    private var disconnectUnlockDeadline: CFAbsoluteTime?
    private var reconnectAttempts = 0
    private var isAuthenticated = false
    private var pendingPong = false
    private var consecutivePingFailures = 0
    private var isSendingFrame = false
    private var currentURL: URL?
    private var isStopping = false
    private let stateQueue = DispatchQueue(label: "com.school.classroomagent.ws")

    init(config: AgentConfig) {
        self.config = config
        self.studentID = hardwareUUID()
        self.hostname = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        self.seatLabel = (config.seatLabel?.isEmpty == false) ? config.seatLabel! : self.hostname
        super.init()
        _ = self.lockController

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.sendHeartbeat()
        }

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.sendCleanShutdown()
        }
    }

    func start() {
        logInfo("Starting ClassroomAgent (student_id=\(studentID), seat=\(seatLabel))")
        discoverer.start()
    }

    func stop() {
        isStopping = true
        stateQueue.async {
            self.cancelDisconnectUnlockFailsafe()
        }
        lockController.unlock()
        captureManager.setLockedHint(false)
        sendCleanShutdown()
        discoverer.stop()
        captureManager.stop()
        heartbeatTimer?.cancel()
        webSocketTask?.cancel(with: .goingAway, reason: nil)
    }

    private func connect(to url: URL) {
        stateQueue.async {
            guard !self.isStopping else { return }
            self.currentURL = url
            self.isAuthenticated = false
            self.pendingPong = false
            self.consecutivePingFailures = 0
            self.isSendingFrame = false
            self.webSocketTask?.cancel(with: .goingAway, reason: nil)

            let task = self.urlSession.webSocketTask(with: url)
            self.webSocketTask = task
            task.resume()
            self.receiveLoop(for: task)
        }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        logInfo("WebSocket connected; sending AUTH")
        sendJSON([
            "type": "AUTH",
            "token": config.psk,
            "student_id": studentID,
            "hostname": hostname,
            "seat_label": seatLabel,
            "username": NSUserName(),
            "os_version": ProcessInfo.processInfo.operatingSystemVersionString,
            "agent_version": "1.1.0"
        ])
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didCloseWith closeCode: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        handleDisconnect(reason: "WebSocket closed (\(closeCode.rawValue))")
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error = error {
            handleDisconnect(reason: error.localizedDescription)
        }
    }

    private func receiveLoop(for task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success(let message):
                if case .string(let text) = message {
                    self.handleServerText(text)
                }
                self.receiveLoop(for: task)
            case .failure(let error):
                self.handleDisconnect(reason: error.localizedDescription)
            }
        }
    }

    private func makeThumbnailProfile(from dict: [String: Any]? = nil) -> ScreenCaptureManager.Profile {
        let maxW = (dict?["max_width"] as? Int) ?? config.thumbnailMaxWidth
        let maxH = (dict?["max_height"] as? Int) ?? Int(Double(maxW) * 9.0 / 16.0)
        let fps = (dict?["fps"] as? Double) ?? config.thumbnailFps
        let quality = (dict?["jpeg_quality"] as? Double) ?? config.thumbnailJpegQuality
        return ScreenCaptureManager.Profile(
            maxWidth: maxW,
            maxHeight: maxH,
            fps: fps,
            jpegQuality: quality,
            isInspect: false
        )
    }

    private func applyStreamMode(_ dict: [String: Any]) {
        let mode = (dict["mode"] as? String) ?? "thumbnail"
        switch mode {
        case "paused":
            captureManager.pause()
        case "inspect":
            let maxW = (dict["max_width"] as? Int) ?? config.inspectMaxWidth
            let maxH = (dict["max_height"] as? Int) ?? Int(Double(maxW) * 9.0 / 16.0)
            let profile = ScreenCaptureManager.Profile(
                maxWidth: maxW,
                maxHeight: maxH,
                fps: (dict["fps"] as? Double) ?? config.inspectFps,
                jpegQuality: (dict["jpeg_quality"] as? Double) ?? config.inspectJpegQuality,
                isInspect: true
            )
            captureManager.resume(with: profile, staggerSeconds: 0)
        default:
            let profile = makeThumbnailProfile(from: dict)
            let stagger = Double.random(in: 0.2...2.5)
            captureManager.resume(with: profile, staggerSeconds: stagger)
        }
    }

    private func handleServerText(_ text: String) {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = json["type"] as? String else { return }

        switch type {
        case "AUTH_OK":
            let serverLocked = (json["locked"] as? Bool) ?? false
            let streamMode = json["stream_mode"] as? [String: Any]
            stateQueue.async {
                self.isAuthenticated = true
                self.reconnectAttempts = 0
                self.pendingPong = false
                self.consecutivePingFailures = 0
                self.cancelDisconnectUnlockFailsafe()
                self.startHeartbeatTimer()
                if !serverLocked && self.lockController.isLocked {
                    logInfo("Server reports unlocked on reconnect; clearing local kiosk lock")
                    self.lockController.unlock()
                    self.captureManager.setLockedHint(false)
                } else {
                    self.lockController.setConnectionWarning(nil)
                }
                if let streamMode = streamMode {
                    self.applyStreamMode(streamMode)
                } else {
                    self.captureManager.start(staggerSeconds: Double.random(in: 0.2...2.5))
                }
            }
            sendHeartbeat()
        case "AUTH_ERROR":
            logInfo("AUTH_ERROR from server: \(json["reason"] ?? "unknown")")
        case "LOCK":
            let mode = (json["mode"] as? String) ?? "kiosk"
            let message = (json["message"] as? String) ?? "Attention Please — Look at the front"
            stateQueue.async {
                self.cancelDisconnectUnlockFailsafe()
            }
            if mode == "login_window" {
                lockController.lockToLoginWindow()
            } else {
                lockController.lock(message: message)
                captureManager.setLockedHint(true)
            }
            sendHeartbeat()
        case "UNLOCK":
            stateQueue.async {
                self.cancelDisconnectUnlockFailsafe()
            }
            lockController.unlock()
            captureManager.setLockedHint(false)
            sendHeartbeat()
        case "STREAM_MODE":
            applyStreamMode(json)
        case "INSPECT":
            let enabled = (json["enabled"] as? Bool) ?? false
            if enabled {
                let maxW = (json["max_width"] as? Int) ?? config.inspectMaxWidth
                let profile = ScreenCaptureManager.Profile(
                    maxWidth: maxW,
                    maxHeight: (json["max_height"] as? Int) ?? Int(Double(maxW) * 9.0 / 16.0),
                    fps: (json["fps"] as? Double) ?? config.inspectFps,
                    jpegQuality: (json["jpeg_quality"] as? Double) ?? config.inspectJpegQuality,
                    isInspect: true
                )
                captureManager.resume(with: profile, staggerSeconds: 0)
            } else {
                let profile = makeThumbnailProfile()
                captureManager.resume(with: profile, staggerSeconds: Double.random(in: 0.2...1.5))
            }
        default:
            break
        }
    }

    private func startHeartbeatTimer() {
        heartbeatTimer?.cancel()
        let interval = max(2.0, config.heartbeatIntervalSeconds)
        let timer = DispatchSource.makeTimerSource(queue: stateQueue)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler { [weak self] in
            guard let self = self, self.isAuthenticated, let task = self.webSocketTask else { return }
            if self.pendingPong {
                self.consecutivePingFailures += 1
                if self.consecutivePingFailures >= 2 {
                    self.handleDisconnect(reason: "WebSocket ping timeout")
                    return
                }
            }
            self.pendingPong = true
            task.sendPing { [weak self] error in
                guard let self = self else { return }
                self.stateQueue.async {
                    if let error = error {
                        self.handleDisconnect(reason: "Ping failed: \(error.localizedDescription)")
                    } else {
                        self.pendingPong = false
                        self.consecutivePingFailures = 0
                    }
                }
            }
            self.sendHeartbeat()
        }
        heartbeatTimer = timer
        timer.resume()
    }

    private func sendHeartbeat() {
        DispatchQueue.main.async {
            let frontApp = NSWorkspace.shared.frontmostApplication
            let appName = frontApp?.localizedName ?? "Finder"
            let bundleId = frontApp?.bundleIdentifier ?? ""
            let payload: [String: Any] = [
                "type": "HEARTBEAT",
                "student_id": self.studentID,
                "username": NSUserName(),
                "active_app": appName,
                "bundle_id": bundleId,
                "locked": self.lockController.isLocked,
                "screen_recording_granted": CGPreflightScreenCaptureAccess(),
                "accessibility_granted": AXIsProcessTrusted(),
                "ts": Int64(Date().timeIntervalSince1970 * 1000)
            ]
            self.sendJSON(payload)
        }
    }

    private func sendCleanShutdown() {
        sendJSON([
            "type": "SHUTDOWN",
            "student_id": studentID,
            "reason": "system_power_off",
            "ts": Int64(Date().timeIntervalSince1970 * 1000)
        ])
    }

    private func sendBinaryFrame(jpeg: Data, width: Int, height: Int, isInspect: Bool) {
        stateQueue.async {
            guard self.isAuthenticated, let task = self.webSocketTask else { return }
            guard !self.isSendingFrame else { return }
            self.isSendingFrame = true

            var packet = Data(capacity: 14 + jpeg.count)
            packet.append(0x46) // Magic 'F'
            packet.append(isInspect ? 0x01 : 0x00)
            var wBE = UInt16(clamping: width).bigEndian
            var hBE = UInt16(clamping: height).bigEndian
            var tsBE = UInt64(Date().timeIntervalSince1970 * 1000).bigEndian
            withUnsafeBytes(of: &wBE) { packet.append(contentsOf: $0) }
            withUnsafeBytes(of: &hBE) { packet.append(contentsOf: $0) }
            withUnsafeBytes(of: &tsBE) { packet.append(contentsOf: $0) }
            packet.append(jpeg)
            task.send(.data(packet)) { [weak self] error in
                guard let self = self else { return }
                self.stateQueue.async {
                    self.isSendingFrame = false
                    if let error = error {
                        self.handleDisconnect(reason: "Frame send failed: \(error.localizedDescription)")
                    }
                }
            }
        }
    }

    private func sendJSON(_ dict: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let text = String(data: data, encoding: .utf8) else { return }
        stateQueue.async {
            self.webSocketTask?.send(.string(text)) { _ in }
        }
    }

    private func startDisconnectUnlockFailsafe() {
        guard config.disconnectUnlockSeconds > 0, lockController.isLocked else { return }
        guard disconnectUnlockTimer == nil else { return }

        let deadline = CFAbsoluteTimeGetCurrent() + config.disconnectUnlockSeconds
        disconnectUnlockDeadline = deadline

        let timer = DispatchSource.makeTimerSource(queue: stateQueue)
        timer.schedule(deadline: .now(), repeating: 1.0)
        timer.setEventHandler { [weak self] in
            guard let self = self else { return }
            if !self.lockController.isLocked {
                self.cancelDisconnectUnlockFailsafe()
                return
            }
            let remaining = Int(ceil((self.disconnectUnlockDeadline ?? 0) - CFAbsoluteTimeGetCurrent()))
            if remaining <= 0 {
                logInfo("Disconnect failsafe elapsed (\(Int(self.config.disconnectUnlockSeconds))s); auto-unlocking kiosk screen")
                self.cancelDisconnectUnlockFailsafe()
                self.lockController.unlock()
                self.captureManager.setLockedHint(false)
            } else {
                self.lockController.setConnectionWarning("Connection lost — auto-unlocking in \(remaining)s...")
            }
        }
        disconnectUnlockTimer = timer
        timer.resume()
    }

    private func cancelDisconnectUnlockFailsafe() {
        disconnectUnlockTimer?.cancel()
        disconnectUnlockTimer = nil
        disconnectUnlockDeadline = nil
        lockController.setConnectionWarning(nil)
    }

    private func handleDisconnect(reason: String) {
        stateQueue.async {
            guard !self.isStopping else { return }
            guard let task = self.webSocketTask else { return }
            task.cancel(with: .goingAway, reason: nil)
            self.webSocketTask = nil
            self.isAuthenticated = false
            self.pendingPong = false
            self.consecutivePingFailures = 0
            self.isSendingFrame = false
            self.heartbeatTimer?.cancel()
            self.heartbeatTimer = nil
            self.captureManager.stop()

            if self.lockController.isLocked && self.config.disconnectUnlockSeconds > 0 {
                self.startDisconnectUnlockFailsafe()
            }

            self.reconnectAttempts += 1
            let baseDelay = min(30.0, pow(2.0, Double(min(self.reconnectAttempts - 1, 5))))
            let jitter = baseDelay * Double.random(in: -0.25...0.25)
            let delay = max(1.0, baseDelay + jitter)
            logInfo("Disconnected (\(reason)). Reconnecting in \(String(format: "%.1f", delay))s (attempt \(self.reconnectAttempts))")

            self.stateQueue.asyncAfter(deadline: .now() + delay) {
                guard !self.isStopping else { return }
                if self.reconnectAttempts >= 3 || self.currentURL == nil {
                    self.discoverer.start()
                } else if let url = self.currentURL {
                    self.connect(to: url)
                }
            }
        }
    }
}

// MARK: - App Delegate Entry Point

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var client: ClassroomClient?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let config = AgentConfig.load()
        let client = ClassroomClient(config: config)
        self.client = client
        client.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        client?.stop()
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
