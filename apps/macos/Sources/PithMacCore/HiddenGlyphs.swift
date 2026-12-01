import AppKit

public final class HiddenGlyphs: NSObject, NSLayoutManagerDelegate {
    public func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
        characterIndexes: UnsafePointer<Int>,
        font: NSFont,
        forGlyphRange glyphRange: NSRange
    ) -> Int {
        guard let storage = layoutManager.textStorage else { return 0 }
        var adjusted = Array(UnsafeBufferPointer(start: properties, count: glyphRange.length))
        var changed = false
        for index in adjusted.indices where storage.attribute(.pithHidden, at: characterIndexes[index], effectiveRange: nil) != nil {
            adjusted[index].insert(.controlCharacter)
            changed = true
        }
        guard changed else { return 0 }
        adjusted.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            layoutManager.setGlyphs(glyphs, properties: base, characterIndexes: characterIndexes, font: font, forGlyphRange: glyphRange)
        }
        return glyphRange.length
    }

    public func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldUse action: NSLayoutManager.ControlCharacterAction,
        forControlCharacterAt charIndex: Int
    ) -> NSLayoutManager.ControlCharacterAction {
        guard let storage = layoutManager.textStorage,
              charIndex < storage.length,
              storage.attribute(.pithHidden, at: charIndex, effectiveRange: nil) != nil else { return action }
        return .zeroAdvancement
    }
}
