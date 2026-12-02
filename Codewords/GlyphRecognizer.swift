import CoreGraphics
import CoreText
import Foundation

/// A fallback for isolated printed characters when Vision returns no usable result.
struct GlyphRecognizer {
    private static let columns = 18
    private static let rows = 24
    private static let fonts = [
        "Arial", "Arial-BoldMT", "Helvetica", "Helvetica-Bold", "Verdana", "Verdana-Bold",
        "Tahoma", "Menlo-Regular", "CourierNewPSMT", "CourierNewPS-BoldMT",
        "TimesNewRomanPSMT", "TimesNewRomanPS-BoldMT", "Georgia", "AvenirNext-Regular",
        "DINAlternate-Bold", "DejaVuSans", "Monaco", "SFMono-Regular"
    ]
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ").map(String.init)
    private static let digits = (0...9).map(String.init)
    private static let templateDigits = makeTemplates(digits)
    private static let templateLetters = makeTemplates(alphabet)
    private static let templatePairs = makeTemplates((10...26).map(String.init))

    struct Mark {
        let aspect: Double
        let ink: Set<Int>
        let nearby: Set<Int>
        let surrounding: Set<Int>

        init?(_ pixels: [UInt8], width: Int, height: Int) {
            var left = width, right = -1, top = height, bottom = -1
            for y in 0..<height {
                for x in 0..<width where pixels[y * width + x] < 155 {
                    left = min(left, x)
                    right = max(right, x)
                    top = min(top, y)
                    bottom = max(bottom, y)
                }
            }
            guard right >= left, bottom - top >= 2 else { return nil }
            let w = right - left + 1
            let h = bottom - top + 1
            aspect = Double(w) / Double(h)
            var ink: Set<Int> = []
            let columns = GlyphRecognizer.columns
            let rows = GlyphRecognizer.rows
            for y in 0..<rows {
                let sy = top + min(h - 1, (2 * y + 1) * h / (2 * rows))
                for x in 0..<columns {
                    let sx = left + min(w - 1, (2 * x + 1) * w / (2 * columns))
                    if pixels[sy * width + sx] < 155 { ink.insert(y * columns + x) }
                }
            }
            self.ink = ink
            nearby = Self.expand(ink, radius: 1)
            surrounding = Self.expand(ink, radius: 2)
        }

        // An open lower loop distinguishes a printed 5 from a 6 even at screenshot size.
        var openLowerLeft: Bool {
            let columns = GlyphRecognizer.columns
            let rows = GlyphRecognizer.rows
            return (rows * 11 / 20...rows * 3 / 4).contains { row in
                let base = row * columns
                return !(0..<(columns / 2)).contains { ink.contains(base + $0) }
                    && (columns / 2..<columns).contains { ink.contains(base + $0) }
            }
        }

        private static func expand(_ ink: Set<Int>, radius: Int) -> Set<Int> {
            let columns = GlyphRecognizer.columns
            let rows = GlyphRecognizer.rows
            var expanded = ink
            for index in ink {
                let x = index % columns
                let y = index / columns
                for a in max(0, y - radius)...min(rows - 1, y + radius) {
                    for b in max(0, x - radius)...min(columns - 1, x + radius) {
                        expanded.insert(a * columns + b)
                    }
                }
            }
            return expanded
        }

        func distance(to other: Mark) -> Double {
            let near = ink.subtracting(other.nearby).count + other.ink.subtracting(nearby).count
            let far = ink.subtracting(other.surrounding).count + other.ink.subtracting(surrounding).count
            return Double(near + 2 * far) / Double(ink.count + other.ink.count)
                + 0.24 * abs(log(aspect / other.aspect))
        }
    }

    private struct Template {
        let value: String
        let mark: Mark
    }

    static func number(_ bitmap: [UInt8], width: Int, height: Int) -> String? {
        let occupied = (0..<width).filter { x in
            (0..<height).contains { bitmap[$0 * width + x] < 155 }
        }
        guard let first = occupied.first, let last = occupied.last else { return nil }
        var segments: [ClosedRange<Int>] = []
        var start = first
        var end = first
        for x in occupied.dropFirst() {
            if x > end + 1 {
                segments.append(start...end)
                start = x
            }
            end = x
        }
        segments.append(start...last)
        guard segments.count <= 2 else { return nil }
        if segments.count == 1, Double(width) / Double(height) > 1.08,
           let mark = Mark(bitmap, width: width, height: height) {
            return bestMatch(mark, templates: templatePairs, cutoff: 0.34)
        }
        var value = ""
        for segment in segments {
            let pixels = (0..<height).flatMap { y in segment.map { bitmap[y * width + $0] } }
            guard let mark = Mark(pixels, width: segment.count, height: height),
                  let match = bestMatch(mark, templates: templateDigits, cutoff: 0.34)
            else { return nil }
            if match == "6", mark.openLowerLeft,
               bestMatch(mark, templates: templateDigits.filter { $0.value == "5" }, cutoff: 0.38) != nil {
                value += "5"
            } else {
                value += match
            }
        }
        guard let number = Int(value), (1...26).contains(number), String(number) == value else { return nil }
        return value
    }

    static func letter(_ bitmap: [UInt8], width: Int, height: Int) -> String? {
        guard let mark = Mark(bitmap, width: width, height: height) else { return nil }
        return bestMatch(mark, templates: templateLetters, cutoff: 0.28)
    }

    private static func bestMatch(_ mark: Mark, templates: [Template], cutoff: Double) -> String? {
        var best: String?
        var lowest = cutoff
        for template in templates {
            let score = mark.distance(to: template.mark)
            if score < lowest {
                lowest = score
                best = template.value
            }
        }
        return best
    }

    private static func makeTemplates(_ values: [String]) -> [Template] {
        let size = 72
        return fonts.flatMap { name in
            let font = CTFontCreateWithName(name as CFString, 44, nil)
            return values.compactMap { value -> Template? in
                let characters = Array(value.utf16)
                var glyphs = Array(repeating: CGGlyph(), count: characters.count)
                guard CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count) else { return nil }
                var advances = Array(repeating: CGSize.zero, count: glyphs.count)
                CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, &advances, glyphs.count)
                var x: CGFloat = 7
                let positions = advances.map { advance in
                    let point = CGPoint(x: x, y: 15)
                    x += advance.width
                    return point
                }
                var pixels = [UInt8](repeating: 255, count: size * size)
                let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
                    guard let context = CGContext(data: raw.baseAddress, width: size, height: size,
                                                  bitsPerComponent: 8, bytesPerRow: size,
                                                  space: CGColorSpaceCreateDeviceGray(),
                                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                    context.setFillColor(gray: 0, alpha: 1)
                    CTFontDrawGlyphs(font, glyphs, positions, glyphs.count, context)
                    return true
                }
                guard drawn, let mark = Mark(pixels, width: size, height: size) else { return nil }
                return Template(value: value, mark: mark)
            }
        }
    }
}
