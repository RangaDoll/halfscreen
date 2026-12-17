#!/usr/bin/swift
import Cocoa

let args = CommandLine.arguments.dropFirst()
let checkOnly = args.contains("--check")
let selection = args.filter { $0 != "--check" }
let listOnly = selection == ["--list"]
guard listOnly || selection.isEmpty || (selection.count == 2 && selection[0] == "--display") else {
    print("Usage: halfscreen --list | halfscreen [--display NUMBER] [--check]")
    exit(2)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)

func displayID(_ screen: NSScreen) -> CGDirectDisplayID {
    (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber).uint32Value
}

let screens = NSScreen.screens.filter {
    let id = displayID($0)
    return CGDisplayIsBuiltin(id) == 0 && CGDisplayIsInMirrorSet(id) == 0
}
guard !screens.isEmpty else {
    print("No external displays available. Connect a monitor and set it to Extended Display.")
    exit(1)
}

var choice = selection.last ?? "1"
if listOnly || (selection.isEmpty && screens.count > 1) {
    for (index, screen) in screens.enumerated() {
        let frame = CGDisplayBounds(displayID(screen))
        print("\(index + 1). \(screen.localizedName)  \(Int(frame.width)) × \(Int(frame.height))")
    }
    if listOnly { exit(0) }

    // With curl | swift -, standard input contained the script itself.
    if CommandLine.arguments[0] == "-" && freopen("/dev/tty", "r", stdin) == nil {
        print("Use --display NUMBER to select a display.")
        exit(2)
    }
    print("Select a display [1]: ", terminator: "")
    fflush(stdout)
    guard let line = readLine() else { exit(2) }
    choice = line.trimmingCharacters(in: .whitespaces)
    if choice.isEmpty { choice = "1" }
}
guard let number = Int(choice), (1...screens.count).contains(number) else {
    print("Invalid display number. Run with --list to see available displays.")
    exit(2)
}
let screen = screens[number - 1]

// Mouse and Accessibility coordinates start at the top left. AppKit uses the bottom left.
let display = displayID(screen)
let bounds = CGDisplayBounds(display)
let left = CGRect(x: bounds.minX, y: bounds.minY, width: floor(bounds.width / 2), height: bounds.height)
let right = CGRect(x: left.maxX, y: bounds.minY, width: bounds.width - left.width, height: bounds.height)
let layout = NSScreen.screens.map { CGDisplayBounds(displayID($0)) }
let neighbors = layout.filter { $0.minX == bounds.maxX }

@Sendable func cursorTarget(_ point: CGPoint) -> CGPoint {
    guard right.contains(point) else { return point }
    // Preserve horizontal motion across the gap and clamp the height to the adjacent screen.
    if point.x < right.midX {
        guard let next = neighbors.first(where: { point.y >= $0.minY && point.y < $0.maxY }) ?? neighbors.first else {
            return CGPoint(x: left.maxX - 1, y: point.y)
        }
        return CGPoint(x: min(next.maxX - 1, point.x + right.width),
                       y: min(next.maxY - 1, max(next.minY, point.y)))
    }
    return CGPoint(x: max(left.minX, point.x - right.width), y: point.y)
}

@Sendable func fitted(_ frame: CGRect) -> CGRect? {
    guard right.intersects(frame), bounds.contains(CGPoint(x: frame.midX, y: frame.midY)) else { return nil }
    var result = frame
    result.size.width = min(frame.width, left.width)
    result.origin.x = max(left.minX, min(frame.minX, left.maxX - result.width))
    return result
}

@Sendable func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(element, name as CFString, &value)
    return value
}

@Sendable func windowFrame(_ window: AXUIElement) -> CGRect? {
    var rect = CGRect.zero
    guard let position = attribute(window, kAXPositionAttribute),
          let size = attribute(window, kAXSizeAttribute),
          AXValueGetValue(position as! AXValue, .cgPoint, &rect.origin),
          AXValueGetValue(size as! AXValue, .cgSize, &rect.size) else { return nil }
    return rect
}

@Sendable func move(_ window: AXUIElement, from old: CGRect, to new: CGRect) {
    var frame = new
    if old.size != new.size {
        AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &frame.size)!)
    }
    if old.origin != new.origin {
        AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &frame.origin)!)
    }
}

// Only fit visible windows that overlap the mask. Wait for a drag to finish first.
var skipped = [AXUIElement: CGRect]()
func fitWindows() {
    guard checkOnly || NSEvent.pressedMouseButtons == 0,
          let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                               kCGNullWindowID) as? [[String: Any]] else { return }
    var candidates = [pid_t: [CGRect]]()
    for info in list where info[kCGWindowLayer as String] as? Int == 0 {
        guard let pid = info[kCGWindowOwnerPID as String] as? pid_t,
              let frame = CGRect(dictionaryRepresentation: info[kCGWindowBounds as String] as! CFDictionary),
              fitted(frame) != nil else { continue }
        candidates[pid, default: []].append(frame)
    }
    var unchanged = [AXUIElement: CGRect]()
    for (pid, frames) in candidates {
        let owner = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(owner, 0.25)
        guard let windows = attribute(owner, kAXWindowsAttribute) as? [AXUIElement] else { continue }
        for window in windows {
            guard attribute(window, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
                  attribute(window, "AXFullScreen") as? Bool != true,
                  attribute(window, kAXMinimizedAttribute) as? Bool != true,
                  let frame = windowFrame(window), frames.contains(frame),
                  let target = fitted(frame) else { continue }
            if checkOnly {
                print("Would adjust \(frame) → \(target)")
            } else if skipped[window] == frame {
                unchanged[window] = frame
            } else if NSEvent.pressedMouseButtons == 0 {
                move(window, from: frame, to: target)
                // Avoid repeated resize attempts when an app enforces a minimum width.
                if let actual = windowFrame(window), actual != target { unchanged[window] = actual }
            }
        }
    }
    skipped = unchanged
}

print("HalfScreen · \(screen.localizedName) · Left half \(Int(left.width)) × \(Int(left.height))")
let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: !checkOnly]
guard AXIsProcessTrustedWithOptions(options as CFDictionary) else {
    print("Allow your terminal app in System Settings → Privacy & Security → Accessibility. Quit and reopen the app, then run HalfScreen again.")
    exit(1)
}
if checkOnly {
    fitWindows()
    print("Check complete. No desktop changes were made.")
    exit(0)
}

// Accept mouse input immediately after a jump to avoid a quarter-second pause.
let eventSource = CGEventSource(stateID: .combinedSessionState)!
eventSource.localEventsSuppressionInterval = 0
let mouseEvents: [CGEventType] = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
let mouseMask = mouseEvents.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
let mouseTap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap,
                                options: .defaultTap, eventsOfInterest: mouseMask,
                                callback: routeMouse, userInfo: nil)
guard let activeTap = mouseTap else {
    print("HalfScreen could not access mouse events. Check Accessibility permissions for your terminal app.")
    exit(1)
}

func routeMouse(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent,
                _ context: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    if type == .tapDisabledByTimeout, let mouseTap = mouseTap {
        CGEvent.tapEnable(tap: mouseTap, enable: true)
    } else if type != .tapDisabledByUserInput && right.contains(event.location) {
        // Update both positions so the next relative movement starts on the destination screen.
        let target = cursorTarget(event.location)
        CGWarpMouseCursorPosition(target)
        event.location = target
    }
    return Unmanaged.passUnretained(event)
}

// Keep the pointer responsive while window queries block the main thread.
Thread.detachNewThread {
    Thread.current.qualityOfService = .userInteractive
    let source = CFMachPortCreateRunLoopSource(nil, activeTap, 0)
    CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
    CFRunLoopRun()
}

let mask = NSPanel(contentRect: CGRect(x: screen.frame.minX + left.width, y: screen.frame.minY,
                                      width: right.width, height: right.height),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
mask.backgroundColor = .black
mask.isOpaque = true
mask.hasShadow = false
mask.hidesOnDeactivate = false
mask.ignoresMouseEvents = true
mask.level = .screenSaver
mask.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
mask.orderFrontRegardless()

NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                        object: nil, queue: .main) { _ in
    if CGDisplayIsActive(display) == 0 || CGDisplayIsInMirrorSet(display) != 0 ||
       CGDisplayBounds(display) != bounds || NSScreen.screens.map({ CGDisplayBounds(displayID($0)) }) != layout {
        print("HalfScreen stopped because the display layout changed. Run it again to use the new layout.")
        exit(0)
    }
}
print("HalfScreen is running. Press Control-C here to remove the mask and stop arranging windows.")
if let point = CGEvent(source: nil)?.location, right.contains(point) {
    CGWarpMouseCursorPosition(cursorTarget(point))
}
fitWindows()
Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { _ in
    MainActor.assumeIsolated {
        fitWindows()
    }
}
app.run()
