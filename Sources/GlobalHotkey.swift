import AppKit
import Carbon

// MARK: - Global keyboard shortcuts (Carbon RegisterEventHotKey)
//
// Uses Carbon's `RegisterEventHotKey`, which works globally on macOS without
// requiring Accessibility permission and remains compatible with App Sandbox.

/// Pure helper: cycle through active providers (`Claude -> Secondary -> Third -> Claude`).
/// Always stays on `.claude` when no fallbacks are active.
func nextCycledProvider(current: ProviderID, activeFallbacks: [ProviderID]) -> ProviderID {
    let ring = [.claude] + activeFallbacks
    guard ring.count > 1 else { return .claude }
    guard let idx = ring.firstIndex(of: current) else { return .claude }
    return ring[(idx + 1) % ring.count]
}

/// Pure helper: menu-bar text tinting when opt-in threshold coloring is enabled.
/// Default (disabled) returns neutral `.labelColor` to keep the monochrome glance.
func menuBarUsageColor(
    peakUtilization: Int,
    warningThreshold: Double,
    criticalThreshold: Double,
    enabled: Bool
) -> NSColor {
    guard enabled else { return .labelColor }
    if peakUtilization >= Int(criticalThreshold) { return .systemRed }
    if peakUtilization >= Int(warningThreshold) { return .systemOrange }
    return .labelColor
}

/// Manages opt-in global shortcuts:
/// - `⌃⌥G` (Control + Option + G): open the ClaudeGlance menu bar dropdown
/// - `⌃⌥P` (Control + Option + P): cycle active provider (Claude ↔ fallback)
final class GlobalHotkeyManager {
    static let shared = GlobalHotkeyManager()

    private let signature: OSType = 0x43474C43 // "CGLC"
    private let openMenuID: UInt32 = 1
    private let cycleProviderID: UInt32 = 2

    private var eventHandlerRef: EventHandlerRef?
    private var openMenuHotKeyRef: EventHotKeyRef?
    private var cycleProviderHotKeyRef: EventHotKeyRef?

    var onOpenMenu: (() -> Void)?
    var onCycleProvider: (() -> Void)?

    private(set) var isRegistered = false

    private init() {}

    func setEnabled(_ enabled: Bool) {
        // Never register system-wide hotkeys inside an XCTest host.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return
        }
        if enabled {
            register()
        } else {
            unregister()
        }
    }

    private func register() {
        guard !isRegistered else { return }

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData -> OSStatus in
                guard let eventRef, let userData else { return noErr }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr else { return err }
                let manager = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                manager.handleHotKey(id: hotKeyID.id)
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &eventHandlerRef
        )
        guard status == noErr else { return }

        let modifiers = UInt32(controlKey | optionKey)
        // ANSI keycodes: G = 5, P = 35
        let openID = EventHotKeyID(signature: signature, id: openMenuID)
        RegisterEventHotKey(UInt32(kVK_ANSI_G), modifiers, openID, GetApplicationEventTarget(), 0, &openMenuHotKeyRef)

        let cycleID = EventHotKeyID(signature: signature, id: cycleProviderID)
        RegisterEventHotKey(UInt32(kVK_ANSI_P), modifiers, cycleID, GetApplicationEventTarget(), 0, &cycleProviderHotKeyRef)

        isRegistered = true
    }

    func unregister() {
        if let ref = openMenuHotKeyRef {
            UnregisterEventHotKey(ref)
            openMenuHotKeyRef = nil
        }
        if let ref = cycleProviderHotKeyRef {
            UnregisterEventHotKey(ref)
            cycleProviderHotKeyRef = nil
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
        isRegistered = false
    }

    private func handleHotKey(id: UInt32) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch id {
            case self.openMenuID:
                self.onOpenMenu?()
            case self.cycleProviderID:
                self.onCycleProvider?()
            default:
                break
            }
        }
    }
}
