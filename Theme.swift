import SwiftUI
import AppKit

extension Color {
    static let ink = Color(red: 0.92, green: 0.91, blue: 0.87)
    static let muted = Color(red: 0.60, green: 0.60, blue: 0.56)
    static let accentInk = Color(red: 0.79, green: 0.76, blue: 0.65)
}

@MainActor func agentGlyph(waiting: Bool) -> NSImage {
    let size = NSSize(width: 16, height: 16)
    let image = NSImage(size: size, flipped: false) { _ in
        NSColor.black.set()

        let ringRect = NSRect(x: 1.75, y: 1.75, width: 12.5, height: 12.5)
        let ring = NSBezierPath(ovalIn: ringRect)
        ring.lineWidth = 1.25
        ring.stroke()

        if waiting {
            let stemRect = NSRect(x: 7.2, y: 7.1, width: 1.6, height: 4.6)
            NSBezierPath(roundedRect: stemRect, xRadius: 0.8, yRadius: 0.8).fill()
            let dotRect = NSRect(x: 7.1, y: 4.2, width: 1.8, height: 1.8)
            NSBezierPath(ovalIn: dotRect).fill()
        } else {
            let coreRect = NSRect(x: 5.25, y: 5.25, width: 5.5, height: 5.5)
            NSBezierPath(ovalIn: coreRect).fill()
        }
        return true
    }
    image.isTemplate = true
    image.accessibilityDescription = waiting ? "Agent, waiting" : "Agent"
    return image
}
