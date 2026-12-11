import AppKit
import PDFKit
import Vision
import ImageIO

struct GridRegion: Codable, Equatable, Sendable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var rows: Int
    var columns: Int
}

struct Cell: Codable, Equatable, Sendable {
    var blocked = false
    var number: Int?
    var uncertain = false
}

struct Starter: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var number: Int?
    var letter: String
    var uncertain = false
}

struct ImportResult: Sendable {
    var region: GridRegion
    var cells: [Cell]
    var starters: [Starter]
}

enum ImportError: LocalizedError {
    case unreadable, gridMissing
    var errorDescription: String? {
        switch self {
        case .unreadable: "This file could not be opened as an image or PDF page."
        case .gridMissing: "The grid was too hard to detect. Drag a rectangle around it, enter its dimensions, and retry."
        }
    }
}

enum PuzzleImporter {
    static func pageCount(_ url: URL) throws -> Int {
        guard let pdf = PDFDocument(url: url), pdf.pageCount > 0 else { throw ImportError.unreadable }
        return pdf.pageCount
    }

    static func load(_ url: URL, page index: Int?) throws -> Data {
        if let index {
            guard let page = PDFDocument(url: url)?.page(at: index) else { throw ImportError.unreadable }
            let size = page.bounds(for: .cropBox).size
            let scale = 2000 / max(size.width, size.height)
            let image = page.thumbnail(of: CGSize(width: size.width * scale, height: size.height * scale), for: .cropBox)
            guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let data = rep.representation(using: .png, properties: [:]) else { throw ImportError.unreadable }
            return data
        }
        let input = try Data(contentsOf: url)
        guard let source = CGImageSourceCreateWithData(input as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 4000
              ] as CFDictionary),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw ImportError.unreadable }
        return data
    }

    static func scan(_ data: Data, region manual: GridRegion? = nil) throws -> ImportResult {
        let raster = try Raster(data)
        guard let region = manual ?? raster.grids().first else { throw ImportError.gridMissing }
        guard (2...40).contains(region.rows), (2...40).contains(region.columns),
              region.width * Double(raster.width) / Double(region.columns) >= 8,
              region.height * Double(raster.height) / Double(region.rows) >= 8
        else { throw ImportError.gridMissing }
        var recognizer = CellRecognizer()
        var cells: [Cell] = []
        var starters: [Starter] = []
        let keys = raster.grids(below: region.y + region.height).filter {
            ($0.rows == 2 && $0.columns == 13) || ($0.rows == 1 && $0.columns == 26)
        }
        for key in keys {
            let keyCells = (0..<26).map { raster.cell(key, $0 / key.columns, $0 % key.columns) }
            let labels = keyCells.map { raster.glyph(in: $0, kind: .number) }
            let matches = labels.enumerated().filter { index, glyph in
                guard let glyph else { return false }
                return recognizer.read(glyph, kind: .number)?.value == String(index + 1)
            }.count
            guard matches >= 20 else { continue }
            recognizer.key = labels.enumerated().compactMap { index, glyph in
                guard let glyph, let mark = glyph.mark else { return nil }
                return (String(index + 1), mark)
            }
            for (index, rect) in keyCells.enumerated() {
                if let glyph = raster.glyph(in: rect, kind: .letter),
                   let letter = recognizer.read(glyph, kind: .letter) {
                    starters.append(Starter(number: index + 1, letter: letter.value, uncertain: letter.confidence < 0.65))
                }
            }
            break
        }
        for row in 0..<region.rows {
            try Task.checkCancellation()
            for column in 0..<region.columns {
                let rect = raster.cell(region, row, column)
                if raster.darkFraction(rect.insetBy(dx: rect.width * 0.18, dy: rect.height * 0.18)) > 0.72 {
                    cells.append(Cell(blocked: true))
                    continue
                }
                let number = raster.glyph(in: rect, kind: .number).flatMap { recognizer.read($0, kind: .number) }
                let code = number.flatMap { Int($0.value) }
                cells.append(Cell(number: code, uncertain: (number?.confidence ?? 0) < 0.65))
                if let glyph = raster.glyph(in: rect, kind: .letter),
                   let letter = recognizer.read(glyph, kind: .letter) {
                    starters.append(Starter(number: code, letter: letter.value, uncertain: letter.confidence < 0.65))
                }
            }
        }
        var unique: [Starter] = []
        for starter in starters {
            if let index = unique.firstIndex(where: { $0.number == starter.number && $0.letter == starter.letter }) {
                unique[index].uncertain = unique[index].uncertain && starter.uncertain
            } else {
                unique.append(starter)
            }
        }
        return ImportResult(region: region, cells: cells, starters: unique)
    }
}

private struct Raster {
    let width: Int
    let height: Int
    let pixels: [UInt8]

    init(_ data: Data) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { throw ImportError.unreadable }
        width = image.width
        height = image.height
        let w = image.width
        let h = image.height
        var bytes = [UInt8](repeating: 255, count: w * h)
        let rendered = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h,
                                          bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard rendered else { throw ImportError.unreadable }
        pixels = bytes
    }

    func cell(_ region: GridRegion, _ row: Int, _ column: Int) -> CGRect {
        let dx = region.width * Double(width) / Double(region.columns)
        let dy = region.height * Double(height) / Double(region.rows)
        return CGRect(x: region.x * Double(width) + Double(column) * dx,
                      y: region.y * Double(height) + Double(row) * dy, width: dx, height: dy)
    }

    func darkFraction(_ rect: CGRect) -> Double {
        let bounds = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !bounds.isEmpty else { return 0 }
        var count = 0
        for y in Int(bounds.minY)..<Int(bounds.maxY) {
            for x in Int(bounds.minX)..<Int(bounds.maxX) where pixels[y * width + x] < 145 {
                count += 1
            }
        }
        return Double(count) / (bounds.width * bounds.height)
    }

    private struct LineFamily {
        var left: Int
        var right: Int
        var levels: [Int]
    }

    func grids(below start: Double = 0) -> [GridRegion] {
        let minLength = max(60, width / 8)
        let tolerance = max(2, width / 400)
        let firstRow = min(height, max(0, Int(start * Double(height)) + (start > 0 ? 3 : 0)))
        var families: [LineFamily] = []
        for y in firstRow..<height {
            var x = 0
            while x < width {
                guard pixels[y * width + x] < 200 else { x += 1; continue }
                let left = x
                repeat { x += 1 } while x < width && pixels[y * width + x] < 200
                guard x - left >= minLength else { continue }
                if let index = families.firstIndex(where: {
                    abs($0.left - left) <= tolerance && abs($0.right - x) <= tolerance
                }) {
                    if families[index].levels.last != y { families[index].levels.append(y) }
                } else {
                    families.append(LineFamily(left: left, right: x - 1, levels: [y]))
                }
            }
        }
        var candidates: [GridRegion] = []
        for family in families where family.levels.count >= 2 {
            let horizontal = lineCenters(family.levels)
            guard (2...41).contains(horizontal.count), let top = horizontal.first, let bottom = horizontal.last,
                  bottom - top >= 12 else { continue }
            let rows = horizontal.count - 1
            let rowPitch = Double(bottom - top) / Double(rows)
            guard regular(horizontal, pitch: rowPitch) else { continue }
            let minX = max(0, family.left - tolerance)
            let maxX = min(width - 1, family.right + tolerance)
            let vertical = lineCenters((minX...maxX).filter { x in
                var dark = 0
                for y in top...bottom where pixels[y * width + x] < 205 { dark += 1 }
                return Double(dark) / Double(bottom - top + 1) > 0.83
            })
            guard let left = vertical.first, let right = vertical.last,
                  abs(left - family.left) <= tolerance, abs(right - family.right) <= tolerance
            else { continue }
            guard let columns = columnCount(vertical, left: left, right: right, rowPitch: rowPitch) else { continue }
            candidates.append(GridRegion(x: Double(left) / Double(width), y: Double(top) / Double(height),
                                         width: Double(right - left) / Double(width),
                                         height: Double(bottom - top) / Double(height), rows: rows, columns: columns))
        }
        return candidates.sorted { $0.width * $0.height > $1.width * $1.height }
    }

    private func columnCount(_ lines: [Int], left: Int, right: Int, rowPitch: Double) -> Int? {
        let span = Double(right - left)
        let observed = lines.count - 1
        let observedPitch = span / Double(observed)
        if (2...40).contains(observed), regular(lines, pitch: observedPitch),
           observedPitch / rowPitch > 0.72, observedPitch / rowPitch < 1.4 {
            return observed
        }

        // Aligned blocks and glyphs can look like extra vertical rules. Keep the
        // densest lattice supported by a line at every expected boundary.
        return (2...40).reversed().first { columns in
            let pitch = span / Double(columns)
            guard pitch >= 8, pitch / rowPitch > 0.72, pitch / rowPitch < 1.4 else { return false }
            return (1..<columns).allSatisfy { column in
                let expected = Double(left) + Double(column) * pitch
                return lines.contains { abs(Double($0) - expected) <= max(2, pitch * 0.10) }
            }
        }
    }

    private func lineCenters(_ levels: [Int]) -> [Int] {
        guard var first = levels.first else { return [] }
        var end = first
        var centers: [Int] = []
        for level in levels.dropFirst() {
            if level > end + 1 {
                centers.append((first + end) / 2)
                first = level
            }
            end = level
        }
        centers.append((first + end) / 2)
        return centers
    }

    private func regular(_ positions: [Int], pitch: Double) -> Bool {
        pitch >= 8 && zip(positions, positions.dropFirst()).allSatisfy {
            abs(Double($1 - $0) - pitch) <= max(2, pitch * 0.16)
        }
    }

    enum Kind { case number, letter }

    func glyph(in cell: CGRect, kind: Kind) -> Glyph? {
        let crop: CGRect
        switch kind {
        case .number: crop = cell.part(x: 0.085, y: 0.065, width: 0.61, height: 0.40)
        case .letter: crop = cell.part(x: 0.12, y: 0.32, width: 0.80, height: 0.63)
        }
        let bounds = crop.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !bounds.isEmpty else { return nil }
        let w = Int(bounds.width)
        let h = Int(bounds.height)
        let minX = Int(bounds.minX)
        let minY = Int(bounds.minY)
        let bitmap = (minY..<(minY + h)).flatMap { y in pixels[(y * width + minX)..<(y * width + minX + w)] }
        var seen = [Bool](repeating: false, count: bitmap.count)
        var cleaned = [UInt8](repeating: 255, count: bitmap.count)
        for start in bitmap.indices where bitmap[start] < 155 && !seen[start] {
            var component = [start]
            seen[start] = true
            var head = 0
            var top = start / w
            var bottom = top
            while head < component.count {
                let index = component[head]
                let x = index % w
                let y = index / w
                top = min(top, y)
                bottom = max(bottom, y)
                for v in max(0, y - 1)...min(h - 1, y + 1) {
                    for u in max(0, x - 1)...min(w - 1, x + 1) {
                        let neighbor = v * w + u
                        if !seen[neighbor] && bitmap[neighbor] < 155 {
                            seen[neighbor] = true
                            component.append(neighbor)
                        }
                    }
                }
                head += 1
            }
            let glyphTop = (Double(minY + top) - cell.minY) / cell.height
            let glyphBottom = (Double(minY + bottom) - cell.minY) / cell.height
            let glyphHeight = Double(bottom - top + 1) / cell.height
            let accepted: Bool
            switch kind {
            case .number: accepted = glyphTop < 0.25 && glyphHeight >= 0.10 && bottom - top < h - 1
            case .letter: accepted = glyphBottom > 0.61 && glyphHeight >= 0.19
            }
            if accepted { for index in component { cleaned[index] = bitmap[index] } }
        }
        return Glyph(trimmed: cleaned, width: w, height: h)
    }
}

private struct Glyph {
    let bitmap: [UInt8]
    let width: Int
    let height: Int

    var mark: GlyphRecognizer.Mark? { GlyphRecognizer.Mark(bitmap, width: width, height: height) }

    init?(trimmed pixels: [UInt8], width w: Int, height h: Int) {
        let ink = pixels.indices.filter { pixels[$0] < 155 }
        guard let first = ink.first, let last = ink.last,
              let left = ink.map({ $0 % w }).min(), let right = ink.map({ $0 % w }).max() else { return nil }
        let top = first / w
        let bottom = last / w
        guard bottom - top >= 2 else { return nil }
        width = right - left + 1
        height = bottom - top + 1
        bitmap = (top...bottom).flatMap { y in pixels[(y * w + left)...(y * w + right)] }
    }
}

private struct CellRecognizer {
    private var visionUnavailable = false
    var key: [(String, GlyphRecognizer.Mark)] = []

    mutating func read(_ glyph: Glyph, kind: Raster.Kind) -> (value: String, confidence: VNConfidence)? {
        let bitmap = glyph.bitmap
        let width = glyph.width
        let height = glyph.height
        let vision = visionUnavailable ? nil : readWithVision(bitmap, width: width, height: height, kind: kind)
        if let vision, vision.confidence >= 0.65 { return vision }
        let value: String?
        switch kind {
        case .number:
            value = GlyphRecognizer.number(bitmap, width: width, height: height)
            if let mark = glyph.mark, !key.isEmpty {
                let ranking = key.map { ($0.0, mark.distance(to: $0.1)) }.sorted { $0.1 < $1.1 }
                if let best = ranking.first, best.1 < 0.047, ranking.dropFirst().first.map({ $0.1 - best.1 > 0.035 }) == true {
                    if value == best.0 { return (best.0, 0.72) }
                    if value == nil { return (best.0, 0.5) }
                }
            }
        case .letter: value = GlyphRecognizer.letter(bitmap, width: width, height: height)
        }
        return value.map { ($0, 0.5) } ?? vision
    }

    private mutating func readWithVision(_ bitmap: [UInt8], width: Int, height: Int, kind: Raster.Kind)
        -> (value: String, confidence: VNConfidence)? {
        let scale = max(1, 52 / height)
        let padding = 18
        let w = width * scale + 2 * padding
        let h = height * scale + 2 * padding
        var enlarged = [UInt8](repeating: 255, count: w * h)
        for y in padding..<(h - padding) {
            for x in padding..<(w - padding) {
                enlarged[y * w + x] = bitmap[(y - padding) / scale * width + (x - padding) / scale]
            }
        }
        guard let provider = CGDataProvider(data: Data(enlarged) as CFData),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        do { try VNImageRequestHandler(cgImage: image).perform([request]) } catch { visionUnavailable = true; return nil }
        for observation in request.results ?? [] {
            let candidates = observation.topCandidates(4)
            for (index, candidate) in candidates.enumerated() {
                let value = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                let confidence = index == 0 ? candidate.confidence : min(candidate.confidence, 0.5)
                switch kind {
                case .number:
                    if let number = Int(value), (1...26).contains(number) { return (String(number), confidence) }
                    let substitutions = ["I": "1", "L": "1", "O": "0", "S": "5"]
                    let normalized = value.map { substitutions[String($0)] ?? String($0) }.joined()
                    if normalized != value, let number = Int(normalized), (1...26).contains(number) {
                        return (String(number), min(confidence, 0.5))
                    }
                case .letter:
                    if value.utf8.count == 1, let byte = value.utf8.first, (65...90).contains(byte) {
                        return (value, confidence)
                    }
                    if value == "1" { return ("I", min(confidence, 0.5)) }
                }
            }
        }
        return nil
    }
}

private extension CGRect {
    func part(x: Double, y: Double, width: Double, height: Double) -> CGRect {
        CGRect(x: minX + self.width * x, y: minY + self.height * y,
               width: self.width * width, height: self.height * height)
    }
}
