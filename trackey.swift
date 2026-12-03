import Foundation
import CoreGraphics
import ApplicationServices
import AppKit
import ServiceManagement

func envDouble(_ name: String, _ fallback: Double) -> Double {
    guard let raw = ProcessInfo.processInfo.environment[name], let value = Double(raw) else {
        return fallback
    }
    return value
}

let keyPositions: [UInt16: CGPoint] = [
    18: CGPoint(x: 0, y: 0),
    19: CGPoint(x: 1, y: 0),
    20: CGPoint(x: 2, y: 0),
    21: CGPoint(x: 3, y: 0),
    23: CGPoint(x: 4, y: 0),
    22: CGPoint(x: 5, y: 0),
    26: CGPoint(x: 6, y: 0),
    28: CGPoint(x: 7, y: 0),
    25: CGPoint(x: 8, y: 0),
    29: CGPoint(x: 9, y: 0),
    27: CGPoint(x: 10, y: 0),
    24: CGPoint(x: 11, y: 0),
    12: CGPoint(x: 0.5, y: 1),
    13: CGPoint(x: 1.5, y: 1),
    14: CGPoint(x: 2.5, y: 1),
    15: CGPoint(x: 3.5, y: 1),
    17: CGPoint(x: 4.5, y: 1),
    16: CGPoint(x: 5.5, y: 1),
    32: CGPoint(x: 6.5, y: 1),
    34: CGPoint(x: 7.5, y: 1),
    31: CGPoint(x: 8.5, y: 1),
    35: CGPoint(x: 9.5, y: 1),
    33: CGPoint(x: 10.5, y: 1),
    30: CGPoint(x: 11.5, y: 1),
    42: CGPoint(x: 12.5, y: 1),
    0: CGPoint(x: 0.75, y: 2),
    1: CGPoint(x: 1.75, y: 2),
    2: CGPoint(x: 2.75, y: 2),
    3: CGPoint(x: 3.75, y: 2),
    5: CGPoint(x: 4.75, y: 2),
    4: CGPoint(x: 5.75, y: 2),
    38: CGPoint(x: 6.75, y: 2),
    40: CGPoint(x: 7.75, y: 2),
    37: CGPoint(x: 8.75, y: 2),
    41: CGPoint(x: 9.75, y: 2),
    39: CGPoint(x: 10.75, y: 2),
    6: CGPoint(x: 1.25, y: 3),
    7: CGPoint(x: 2.25, y: 3),
    8: CGPoint(x: 3.25, y: 3),
    9: CGPoint(x: 4.25, y: 3),
    11: CGPoint(x: 5.25, y: 3),
    45: CGPoint(x: 6.25, y: 3),
    46: CGPoint(x: 7.25, y: 3),
    43: CGPoint(x: 8.25, y: 3),
    47: CGPoint(x: 9.25, y: 3),
    44: CGPoint(x: 10.25, y: 3),
]

let swipeThreshold = CGFloat(envDouble("TRACKEY_SWIPE_THRESHOLD", 0.8))
let swipeRearmPause = envDouble("TRACKEY_SWIPE_REARM", 0.6)
let releaseTau = envDouble("TRACKEY_TAU", 0.08)
let tickInterval = envDouble("TRACKEY_TICK", 0.008)
let releaseDecay = CGFloat(exp(-tickInterval / releaseTau))
let pressRamp: CGFloat = 0.5
let maxClusterJump: CGFloat = 2.5
let joyBaseSpeed = CGFloat(envDouble("TRACKEY_JOY_BASE", 140))
let joyMaxSpeed = CGFloat(envDouble("TRACKEY_JOY_MAX", 2200))
let joyRampTau = envDouble("TRACKEY_JOY_RAMP", 0.6)
let joySmooth = CGFloat(envDouble("TRACKEY_JOY_SMOOTH", 0.2))
let arrowKeys: Set<UInt16> = [123, 124, 125, 126]

var tap: CFMachPort?
var modeActive = false
var suppressAll = false
var held = Set<UInt16>()
var weights: [UInt16: CGFloat] = [:]
var anchorCentroid: CGPoint?
var lastSwipeTime: CFAbsoluteTime = 0
var swipeLocked = false
var lastKeyActivity: CFAbsoluteTime = 0
var position = CGPoint.zero
var velocity = CGPoint.zero
var lastPosted = CGPoint.zero
var heldArrows = Set<UInt16>()
var joyStartTime: CFAbsoluteTime = 0
var leftShiftDown = false
var rightShiftDown = false
var leftButtonDown = false
let syntheticMarker: Int64 = 0x54524B59
let eventSource = CGEventSource(stateID: .hidSystemState)

typealias SLSMainConnectionIDFn = @convention(c) () -> Int32
typealias SLSCopyManagedDisplaySpacesFn = @convention(c) (Int32) -> Unmanaged<CFArray>?
typealias SLSCopyBestManagedDisplayForPointFn = @convention(c) (Int32, CGPoint) -> Unmanaged<CFString>?
typealias SLSManagedDisplaySetCurrentSpaceFn = @convention(c) (Int32, CFString, UInt64) -> Int32

let skyLightHandle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_NOW)

func loadSkyLight<T>(_ name: String, _ type: T.Type) -> T? {
    guard let handle = skyLightHandle, let symbol = dlsym(handle, name) else { return nil }
    return unsafeBitCast(symbol, to: T.self)
}

let slsMainConnectionID = loadSkyLight("SLSMainConnectionID", SLSMainConnectionIDFn.self)
let slsCopyManagedDisplaySpaces = loadSkyLight("SLSCopyManagedDisplaySpaces", SLSCopyManagedDisplaySpacesFn.self)
let slsCopyBestManagedDisplayForPoint = loadSkyLight("SLSCopyBestManagedDisplayForPoint", SLSCopyBestManagedDisplayForPointFn.self)
let slsManagedDisplaySetCurrentSpace = loadSkyLight("SLSManagedDisplaySetCurrentSpace", SLSManagedDisplaySetCurrentSpaceFn.self)

func weightedCentroid() -> CGPoint? {
    var sumX: CGFloat = 0
    var sumY: CGFloat = 0
    var sumW: CGFloat = 0
    for (code, weight) in weights {
        guard weight > 0.001, let p = keyPositions[code] else { continue }
        sumX += p.x * weight
        sumY += p.y * weight
        sumW += weight
    }
    guard sumW > 0.001 else { return nil }
    return CGPoint(x: sumX / sumW, y: sumY / sumW)
}

func cursorLocation() -> CGPoint {
    return CGEvent(source: nil)?.location ?? .zero
}

func screenBounds() -> CGRect {
    var count: UInt32 = 0
    CGGetActiveDisplayList(0, nil, &count)
    guard count > 0 else { return .zero }
    var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
    CGGetActiveDisplayList(count, &ids, &count)
    var rect = CGRect.null
    for id in ids {
        rect = rect.union(CGDisplayBounds(id))
    }
    return rect
}

func postMouseMove(to p: CGPoint) {
    let type: CGEventType = leftButtonDown ? .leftMouseDragged : .mouseMoved
    guard let event = CGEvent(mouseEventSource: eventSource, mouseType: type, mouseCursorPosition: p, mouseButton: .left) else { return }
    event.flags = CGEventFlags()
    event.post(tap: .cghidEventTap)
}

func postMouseDown(button: CGMouseButton) {
    let loc = cursorLocation()
    let type: CGEventType = button == .left ? .leftMouseDown : .rightMouseDown
    guard let event = CGEvent(mouseEventSource: eventSource, mouseType: type, mouseCursorPosition: loc, mouseButton: button) else { return }
    event.flags = CGEventFlags()
    event.setIntegerValueField(.mouseEventClickState, value: 1)
    event.post(tap: .cghidEventTap)
}

func postMouseUp(button: CGMouseButton) {
    let loc = cursorLocation()
    let type: CGEventType = button == .left ? .leftMouseUp : .rightMouseUp
    guard let event = CGEvent(mouseEventSource: eventSource, mouseType: type, mouseCursorPosition: loc, mouseButton: button) else { return }
    event.flags = CGEventFlags()
    event.setIntegerValueField(.mouseEventClickState, value: 1)
    event.post(tap: .cghidEventTap)
}

func postClick(button: CGMouseButton) {
    postMouseDown(button: button)
    postMouseUp(button: button)
}

func postCopy() {
    guard let down = CGEvent(keyboardEventSource: eventSource, virtualKey: 8, keyDown: true),
          let up = CGEvent(keyboardEventSource: eventSource, virtualKey: 8, keyDown: false) else { return }
    down.flags = .maskCommand
    up.flags = .maskCommand
    down.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
    up.setIntegerValueField(.eventSourceUserData, value: syntheticMarker)
    down.post(tap: .cghidEventTap)
    up.post(tap: .cghidEventTap)
}

func resetGesture() {
    held.removeAll()
    weights.removeAll()
    heldArrows.removeAll()
    anchorCentroid = nil
    swipeLocked = false
    velocity = .zero
}

func decayWeights() {
    let codes = Array(weights.keys)
    for code in codes {
        var weight = weights[code] ?? 0
        if held.contains(code) {
            weight += (1 - weight) * pressRamp
        } else {
            weight *= releaseDecay
        }
        if weight < 0.01 {
            weights.removeValue(forKey: code)
        } else {
            weights[code] = weight
        }
    }
}

func tick() {
    guard modeActive else { return }
    decayWeights()
    if heldArrows.isEmpty {
        swipeTick()
    } else {
        joystickTick()
    }
}

func postSpaceSwitch(toRight: Bool) {
    guard let mainConnectionID = slsMainConnectionID,
          let copySpaces = slsCopyManagedDisplaySpaces,
          let bestDisplay = slsCopyBestManagedDisplayForPoint,
          let setCurrentSpace = slsManagedDisplaySetCurrentSpace else { return }
    let cid = mainConnectionID()
    let mouse = cursorLocation()
    guard let uuidRef = bestDisplay(cid, mouse) else { return }
    let uuid = uuidRef.takeRetainedValue() as String
    guard let displaysRef = copySpaces(cid) else { return }
    guard let displays = (displaysRef.takeRetainedValue() as NSArray) as? [[String: Any]] else { return }
    guard let display = displays.first(where: { ($0["Display Identifier"] as? String) == uuid }),
          let spaces = display["Spaces"] as? [[String: Any]],
          let current = (display["Current Space"] as? [String: Any])?["id64"] as? NSNumber else { return }
    let ids = spaces.compactMap { ($0["id64"] as? NSNumber)?.uint64Value }
    guard let index = ids.firstIndex(of: current.uint64Value) else { return }
    let targetIndex = toRight ? index + 1 : index - 1
    guard targetIndex >= 0, targetIndex < ids.count else { return }
    let _ = setCurrentSpace(cid, uuid as CFString, ids[targetIndex])
}

func swipeTick() {
    let now = CFAbsoluteTimeGetCurrent()
    guard let centroid = weightedCentroid(), !held.isEmpty else {
        anchorCentroid = nil
        swipeLocked = false
        return
    }
    if swipeLocked {
        if now - lastKeyActivity >= swipeRearmPause {
            swipeLocked = false
            anchorCentroid = centroid
        }
        return
    }
    if anchorCentroid == nil {
        anchorCentroid = centroid
        return
    }
    guard let anchor = anchorCentroid else { return }
    let dx = centroid.x - anchor.x
    guard abs(dx) >= swipeThreshold else { return }
    swipeLocked = true
    lastSwipeTime = now
    anchorCentroid = centroid
    postSpaceSwitch(toRight: dx > 0)
    print("[trackey] swipe \(dx > 0 ? "right" : "left")")
}

func joystickTick() {
    var dx: CGFloat = 0
    var dy: CGFloat = 0
    if heldArrows.contains(124) { dx += 1 }
    if heldArrows.contains(123) { dx -= 1 }
    if heldArrows.contains(125) { dy += 1 }
    if heldArrows.contains(126) { dy -= 1 }
    let length = sqrt(dx * dx + dy * dy)
    var targetVelocity = CGPoint.zero
    if length > 0 {
        let hold = CFAbsoluteTimeGetCurrent() - joyStartTime
        let ramp = CGFloat(1 - exp(-hold / joyRampTau))
        let speed = joyBaseSpeed + (joyMaxSpeed - joyBaseSpeed) * ramp
        targetVelocity = CGPoint(x: dx / length * speed, y: dy / length * speed)
    }
    velocity.x += (targetVelocity.x - velocity.x) * joySmooth
    velocity.y += (targetVelocity.y - velocity.y) * joySmooth
    if targetVelocity == .zero && abs(velocity.x) < 1 && abs(velocity.y) < 1 {
        velocity = .zero
        return
    }
    position.x += velocity.x * CGFloat(tickInterval)
    position.y += velocity.y * CGFloat(tickInterval)

    let bounds = screenBounds()
    let clampedX = min(max(position.x, bounds.minX), bounds.maxX - 1)
    let clampedY = min(max(position.y, bounds.minY), bounds.maxY - 1)
    if clampedX != position.x { velocity.x = 0 }
    if clampedY != position.y { velocity.y = 0 }
    position.x = clampedX
    position.y = clampedY

    if abs(position.x - lastPosted.x) < 0.05 && abs(position.y - lastPosted.y) < 0.05 {
        return
    }
    postMouseMove(to: position)
    lastPosted = position
}

func anyChordModifierHeld(_ flags: CGEventFlags) -> Bool {
    return flags.contains(.maskControl) || flags.contains(.maskAlternate) || flags.contains(.maskCommand)
}

func handleFlags(_ flags: CGEventFlags, code: UInt16) {
    let chordDown = flags.contains(.maskControl) && flags.contains(.maskAlternate) && flags.contains(.maskCommand)
    let shiftNow = flags.contains(.maskShift)
    if chordDown && !modeActive {
        modeActive = true
        suppressAll = true
        resetGesture()
        leftShiftDown = shiftNow
        rightShiftDown = shiftNow
        appDelegate?.setModeIndicator(true)
        print("[trackey] mode ON")
    } else if !chordDown && modeActive {
        modeActive = false
        if leftButtonDown {
            leftButtonDown = false
            postMouseUp(button: .left)
        }
        leftShiftDown = shiftNow
        rightShiftDown = shiftNow
        resetGesture()
        suppressAll = anyChordModifierHeld(flags)
        appDelegate?.setModeIndicator(false)
        print("[trackey] mode OFF")
    } else if !modeActive && suppressAll {
        suppressAll = anyChordModifierHeld(flags)
        if !suppressAll { print("[trackey] restored") }
    }

    if modeActive {
        if code == 56 {
            if shiftNow && !leftShiftDown {
                leftShiftDown = true
                if !leftButtonDown {
                    leftButtonDown = true
                    postMouseDown(button: .left)
                }
            } else if !shiftNow && leftShiftDown {
                leftShiftDown = false
                if leftButtonDown {
                    leftButtonDown = false
                    postMouseUp(button: .left)
                    postCopy()
                }
            }
        } else if code == 60 {
            if shiftNow && !rightShiftDown {
                postClick(button: .right)
            }
            rightShiftDown = shiftNow
        }
    }
}

func handleKeyDown(_ event: CGEvent) {
    let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
    guard !isRepeat else { return }
    let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))

    if arrowKeys.contains(code) {
        if heldArrows.isEmpty {
            anchorCentroid = nil
            held.removeAll()
            weights.removeAll()
            position = cursorLocation()
            lastPosted = position
            velocity = .zero
            joyStartTime = CFAbsoluteTimeGetCurrent()
        }
        heldArrows.insert(code)
        return
    }

    if code == 36 || code == 76 {
        if !leftButtonDown {
            postClick(button: .left)
        }
        return
    }

    guard heldArrows.isEmpty else { return }
    guard let keyPos = keyPositions[code] else { return }
    if let centroid = weightedCentroid() {
        let dx = keyPos.x - centroid.x
        let dy = keyPos.y - centroid.y
        guard dx * dx + dy * dy <= maxClusterJump * maxClusterJump else { return }
    }
    held.insert(code)
    if weights[code] == nil {
        weights[code] = 0
    }
    lastKeyActivity = CFAbsoluteTimeGetCurrent()
}

func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
    if event.getIntegerValueField(.eventSourceUserData) == syntheticMarker {
        return Unmanaged.passUnretained(event)
    }
    switch type {
    case .flagsChanged:
        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        handleFlags(event.flags, code: code)
        return suppressAll ? nil : Unmanaged.passUnretained(event)
    case .keyDown:
        if suppressAll {
            if modeActive { handleKeyDown(event) }
            return nil
        }
        return Unmanaged.passUnretained(event)
    case .keyUp:
        if suppressAll {
            if modeActive {
                let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
                if arrowKeys.contains(code) {
                    heldArrows.remove(code)
                } else {
                    held.remove(code)
                    lastKeyActivity = CFAbsoluteTimeGetCurrent()
                }
            }
            return nil
        }
        return Unmanaged.passUnretained(event)
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: true)
        }
        return Unmanaged.passUnretained(event)
    default:
        return Unmanaged.passUnretained(event)
    }
}

let tapCallback: CGEventTapCallBack = { _, type, event, _ in
    return handleEvent(type: type, event: event)
}

func setupTap() -> Bool {
    let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue)
        | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        | (CGEventMask(1) << CGEventType.flagsChanged.rawValue)

    guard let created = CGEvent.tapCreate(
        tap: .cghidEventTap,
        place: .headInsertEventTap,
        options: .defaultTap,
        eventsOfInterest: CGEventMask(mask),
        callback: tapCallback,
        userInfo: nil
    ) else {
        return false
    }

    tap = created
    guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0) else {
        return false
    }
    CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
    CGEvent.tapEnable(tap: created, enable: true)
    return true
}

func startTimer() {
    guard let timer = CFRunLoopTimerCreateWithHandler(
        kCFAllocatorDefault,
        CFAbsoluteTimeGetCurrent() + tickInterval,
        tickInterval,
        0,
        0,
        { _ in tick() }
    ) else { return }
    CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .commonModes)
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var modeMenuItem: NSMenuItem?
    private var loginMenuItem: NSMenuItem?
    private var started = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu(title: "Trackey")
        appMenu.addItem(withTitle: "Quit Trackey", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        NSApp.mainMenu = mainMenu

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "Trackey")
        }

        let menu = NSMenu()
        let modeItem = NSMenuItem(title: "Mode: off", action: nil, keyEquivalent: "")
        modeItem.isEnabled = false
        modeMenuItem = modeItem
        menu.addItem(modeItem)
        menu.addItem(.separator())

        let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        loginMenuItem = loginItem
        menu.addItem(loginItem)

        let accessItem = NSMenuItem(title: "Open Accessibility Settings…", action: #selector(openAccessibilitySettings), keyEquivalent: "")
        accessItem.target = self
        menu.addItem(accessItem)
        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit Trackey", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        statusItem.menu = menu

        let promptOptions = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(promptOptions)
        attemptStart()
    }

    private func attemptStart() {
        guard !started else { return }
        if setupTap() {
            started = true
            startTimer()
            print("[trackey] running")
            print("[trackey] hold ctrl+opt+cmd, then:")
            print("[trackey]   roll fingers on letter keys  -> swipe desktop left/right")
            print("[trackey]   hold arrow keys             -> move mouse (speed ramps up while held)")
            print("[trackey]   enter                       -> left click")
            print("[trackey]   hold left shift + arrows    -> drag select + copy")
            print("[trackey]   right shift                 -> right click")
            if slsManagedDisplaySetCurrentSpace == nil {
                print("[trackey] warning: SkyLight space-switch API unavailable on this system; swipes will do nothing")
            }
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                self?.attemptStart()
            }
        }
    }

    func setModeIndicator(_ active: Bool) {
        modeMenuItem?.title = active ? "Mode: ON" : "Mode: off"
        let symbol = active ? "keyboard.fill" : "keyboard"
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Trackey")
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
                loginMenuItem?.state = .off
            } else {
                try SMAppService.mainApp.register()
                loginMenuItem?.state = .on
            }
        } catch {
            loginMenuItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
            let alert = NSAlert()
            alert.messageText = "Could not update the login item"
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    @objc private func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

var appDelegate: AppDelegate?

func runCLI() {
    setlinebuf(stdout)
    let promptOptions = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    _ = AXIsProcessTrustedWithOptions(promptOptions)

    guard setupTap() else {
        print("[trackey] could not create event tap — grant Accessibility to your terminal, then rerun")
        exit(1)
    }
    startTimer()

    print("[trackey] running (cli)")
    print("[trackey] hold ctrl+opt+cmd, then:")
    print("[trackey]   roll fingers on letter keys  -> swipe desktop left/right")
    print("[trackey]   hold arrow keys             -> move mouse (speed ramps up while held)")
    print("[trackey]   enter                       -> left click")
    print("[trackey]   hold left shift + arrows    -> drag select + copy")
    print("[trackey]   right shift                 -> right click")
    print("[trackey] swipe tuning: TRACKEY_SWIPE_THRESHOLD (0.8), TRACKEY_SWIPE_REARM (0.6), TRACKEY_TAU (0.08), TRACKEY_TICK (0.008)")
    print("[trackey] joystick tuning: TRACKEY_JOY_BASE (140), TRACKEY_JOY_MAX (2200), TRACKEY_JOY_RAMP (0.6), TRACKEY_JOY_SMOOTH (0.2)")
    print("[trackey] ctrl+c to quit")
    if slsManagedDisplaySetCurrentSpace == nil {
        print("[trackey] warning: SkyLight space-switch API unavailable; swipes will do nothing")
    }

    CFRunLoopRun()
}

func runApp() {
    let application = NSApplication.shared
    let delegate = AppDelegate()
    appDelegate = delegate
    application.delegate = delegate
    application.setActivationPolicy(.regular)
    application.run()
}

let cliMode = CommandLine.arguments.contains("--cli") || !Bundle.main.bundlePath.hasSuffix(".app")
if cliMode {
    runCLI()
} else {
    runApp()
}
