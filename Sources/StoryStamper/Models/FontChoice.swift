import AppKit
import SwiftUI

enum FontChoice: String, Codable, CaseIterable, Identifiable, Sendable {
    case bold
    case regular
    case serif
    case monospaced

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .bold: return "Bold"
        case .regular: return "Regular"
        case .serif: return "Serif"
        case .monospaced: return "Monospace"
        }
    }

    func nsFont(size: CGFloat) -> NSFont {
        switch self {
        case .bold:
            return .systemFont(ofSize: size, weight: .heavy)
        case .regular:
            return .systemFont(ofSize: size, weight: .regular)
        case .serif:
            let base = NSFont.systemFont(ofSize: size, weight: .bold)
            if let descriptor = base.fontDescriptor.withDesign(.serif),
               let font = NSFont(descriptor: descriptor, size: size) {
                return font
            }
            return base
        case .monospaced:
            return .monospacedSystemFont(ofSize: size, weight: .medium)
        }
    }
}
