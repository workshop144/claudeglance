import AppKit
import CoreGraphics

// MARK: - Multi-monitor window placement (pure, testable)

/// Full display bounds plus usable area (excluding menu bar and Dock).
struct ScreenGeometry: Equatable {
    let frame: CGRect
    let visibleFrame: CGRect
}

/// Choose which display's visible frame should host a window opened from the
/// menu bar:
/// 1. The display containing the mouse pointer (matched against the full
///    display `frame`, which includes the menu-bar strip where clicks start).
///    On macOS with "Displays have separate Spaces", `statusItem.button?.window?.screen`
///    can lag behind or stay pinned to the primary display, while the cursor is
///    always on the monitor the user just clicked.
/// 2. Otherwise the display containing `statusItemFrame`.
/// 3. Otherwise the primary / first available display.
func preferredVisibleFrame(
    statusItemFrame: CGRect?,
    mouseLocation: CGPoint,
    screens: [ScreenGeometry]
) -> CGRect? {
    if let cursorScreen = screens.first(where: { $0.frame.contains(mouseLocation) }) {
        return cursorScreen.visibleFrame
    }
    if let statusItemFrame {
        let center = CGPoint(x: statusItemFrame.midX, y: statusItemFrame.midY)
        if let statusScreen = screens.first(where: { $0.frame.contains(center) }) {
            return statusScreen.visibleFrame
        }
        if let horizontalMatch = screens.first(where: {
            center.x >= $0.frame.minX && center.x <= $0.frame.maxX
        }) {
            return horizontalMatch.visibleFrame
        }
    }
    return screens.first?.visibleFrame
}

/// Compute a clean centered origin for a window of `windowSize` inside
/// `visibleFrame`, clamped so the title bar and edges never fall off-screen
/// even on small laptop displays.
func centeredWindowOrigin(windowSize: CGSize, in visibleFrame: CGRect) -> CGPoint {
    let clampedW = min(windowSize.width, visibleFrame.width)
    let clampedH = min(windowSize.height, visibleFrame.height)
    let x = visibleFrame.minX + (visibleFrame.width - clampedW) / 2.0
    // Slight upward visual bias (~55% from bottom) matching macOS window sheets.
    let rawY = visibleFrame.minY + (visibleFrame.height - clampedH) * 0.55
    let minY = visibleFrame.minY
    let maxY = max(visibleFrame.minY, visibleFrame.maxY - clampedH)
    let y = min(maxY, max(minY, rawY))
    return CGPoint(x: floor(x), y: floor(y))
}

/// Whether a window frame is reasonably reachable on at least one connected
/// display (title bar inside a display's visible frame and at least 35% of the
/// window area visible). Prevents windows autosaved on a disconnected monitor
/// from opening off-screen.
func isWindowFrameOnScreen(_ frame: CGRect, visibleFrames: [CGRect]) -> Bool {
    let area = frame.width * frame.height
    guard area > 0 else { return false }
    let titleBarHeight = min(36.0, frame.height)
    let titleBar = CGRect(
        x: frame.minX,
        y: frame.maxY - titleBarHeight,
        width: frame.width,
        height: titleBarHeight
    )
    for screen in visibleFrames {
        let intersection = frame.intersection(screen)
        guard !intersection.isNull else { continue }
        let visibleRatio = (intersection.width * intersection.height) / area
        let titleBarVisible = !titleBar.intersection(screen).isNull
        if visibleRatio >= 0.35 && titleBarVisible {
            return true
        }
    }
    return false
}

/// Resolve a window's frame against currently connected displays.
/// - When `respectExisting` is true and `currentFrame` is reachable on a
///   connected screen, returns `currentFrame` unchanged (preserving user-moved
///   or autosaved positions).
/// - Otherwise centers the window on `preferredScreen` (clamping size if the
///   display is smaller than the window).
func resolvedWindowFrame(
    currentFrame: CGRect,
    visibleFrames: [CGRect],
    preferredScreen: CGRect,
    respectExisting: Bool
) -> CGRect {
    if respectExisting && isWindowFrameOnScreen(currentFrame, visibleFrames: visibleFrames) {
        return currentFrame
    }
    let width = min(currentFrame.width, preferredScreen.width)
    let height = min(currentFrame.height, preferredScreen.height)
    let size = CGSize(width: width, height: height)
    let origin = centeredWindowOrigin(windowSize: size, in: preferredScreen)
    return CGRect(origin: origin, size: size)
}

// MARK: - AppKit helpers

/// Active display's visible frame for opening menu-bar-triggered windows on
/// the same monitor where the user clicked.
func activeTargetVisibleFrame(statusItemFrame: CGRect?) -> NSRect? {
    let geometries = NSScreen.screens.map {
        ScreenGeometry(frame: $0.frame, visibleFrame: $0.visibleFrame)
    }
    return preferredVisibleFrame(
        statusItemFrame: statusItemFrame,
        mouseLocation: NSEvent.mouseLocation,
        screens: geometries
    ) ?? NSScreen.main?.visibleFrame
}

/// Place a window on the active display (or rescue it if off-screen after a
/// monitor disconnect). When `respectExisting` is true, an on-screen window
/// keeps its user-chosen or autosaved position.
func placeWindow(_ window: NSWindow, statusItemFrame: CGRect?, respectExisting: Bool) {
    let visibleFrames = NSScreen.screens.map(\.visibleFrame)
    guard let preferred = activeTargetVisibleFrame(statusItemFrame: statusItemFrame) ?? visibleFrames.first else {
        return
    }
    let target = resolvedWindowFrame(
        currentFrame: window.frame,
        visibleFrames: visibleFrames,
        preferredScreen: preferred,
        respectExisting: respectExisting
    )
    if target != window.frame {
        window.setFrame(target, display: true)
    }
}
