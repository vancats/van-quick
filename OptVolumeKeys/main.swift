import AppKit
import Carbon
import Foundation

// shortcut: uses AppleScript Standard Additions for volume control; switch to CoreAudio HAL if sub-10ms latency is ever needed
func runAppleScript(_ source: String) {
    var error: NSDictionary?
    NSAppleScript(source: source)?.executeAndReturnError(&error)
    if let error {
        fputs("AppleScript error: \(error)\n", stderr)
    }
}

func handleHotKey(id: UInt32) {
    switch id {
    case 1: // Option + F10: toggle mute
        runAppleScript("""
        set v to get volume settings
        if output muted of v then
            set volume output muted false
            beep
        else
            set volume output muted true
        end if
        """)
    case 2: // Option + F11: volume -10%
        runAppleScript("""
        set v to output volume of (get volume settings)
        set volume output volume (v - 10)
        beep
        """)
    case 3: // Option + F12: volume +10%
        runAppleScript("""
        set s to get volume settings
        if output muted of s then set volume output muted false
        set volume output volume ((output volume of s) + 10)
        beep
        """)
    default:
        break
    }
}

var eventType = EventTypeSpec(
    eventClass: OSType(kEventClassKeyboard),
    eventKind: UInt32(kEventHotKeyPressed)
)

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

let handlerStatus = InstallEventHandler(
    GetApplicationEventTarget(),
    { _, event, _ -> OSStatus in
        var hotKeyID = EventHotKeyID()
        let err = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )
        if err == noErr {
            handleHotKey(id: hotKeyID.id)
        }
        return noErr
    },
    1,
    &eventType,
    nil,
    nil
)

guard handlerStatus == noErr else {
    fputs("Failed to install event handler: \(handlerStatus)\n", stderr)
    exit(1)
}

let sig: OSType = 0x564F4C4B // 'VOLK'
let bindings: [(UInt32, UInt32, String)] = [
    (1, UInt32(kVK_F10), "Option+F10 (Mute)"),
    (2, UInt32(kVK_F11), "Option+F11 (Vol -10%)"),
    (3, UInt32(kVK_F12), "Option+F12 (Vol +10%)"),
]

var hotKeyRefs: [EventHotKeyRef?] = []
for (id, keyCode, label) in bindings {
    var ref: EventHotKeyRef?
    let status = RegisterEventHotKey(
        keyCode,
        UInt32(optionKey),
        EventHotKeyID(signature: sig, id: id),
        GetApplicationEventTarget(),
        0,
        &ref
    )
    guard status == noErr else {
        fputs("Failed to register \(label): \(status)\n", stderr)
        exit(1)
    }
    hotKeyRefs.append(ref)
    print("Registered \(label)")
}
fflush(stdout)

app.run()
