import AppKit

@MainActor
final class PuzzlePrintView: NSView {
    private let puzzle: Puzzle
    private let contentInset: CGFloat

    private init(puzzle: Puzzle, size: CGSize, contentInset: CGFloat = 0) {
        self.puzzle = puzzle
        self.contentInset = contentInset
        super.init(frame: CGRect(origin: .zero, size: size))
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    static func printGrid(_ puzzle: Puzzle) {
        guard let info = NSPrintInfo.shared.copy() as? NSPrintInfo else { return }
        let printable = info.imageablePageBounds
        info.leftMargin = max(info.leftMargin, printable.minX)
        info.rightMargin = max(info.rightMargin, info.paperSize.width - printable.maxX)
        info.bottomMargin = max(info.bottomMargin, printable.minY)
        info.topMargin = max(info.topMargin, info.paperSize.height - printable.maxY)
        info.scalingFactor = 1
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        let size = CGSize(width: floor(info.paperSize.width - info.leftMargin - info.rightMargin),
                          height: floor(info.paperSize.height - info.topMargin - info.bottomMargin))
        let view = PuzzlePrintView(puzzle: puzzle, size: size)
        NSPrintOperation(view: view, printInfo: info).run()
    }

    static func pdfData(for puzzle: Puzzle, includeGuesses: Bool = true) -> Data {
        var puzzle = puzzle
        if !includeGuesses { puzzle.guesses.removeAll() }
        let view = PuzzlePrintView(puzzle: puzzle, size: NSPrintInfo.shared.paperSize, contentInset: 36)
        return view.dataWithPDF(inside: view.bounds)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        bounds.fill()

        let page = bounds.insetBy(dx: contentInset, dy: contentInset)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        paragraph.alignment = .center
        (puzzle.title as NSString).draw(in: CGRect(x: page.minX, y: page.minY, width: page.width, height: 24),
                                       withAttributes: [.font: NSFont.boldSystemFont(ofSize: 17),
                                                        .foregroundColor: NSColor.black, .paragraphStyle: paragraph])

        let rows = puzzle.region.rows
        let columns = puzzle.region.columns
        guard rows > 0, columns > 0 else { return }
        let side = min((page.width - 1) / CGFloat(columns), (page.height - 33) / CGFloat(rows))
        guard side > 0 else { return }
        let origin = CGPoint(x: page.midX - CGFloat(columns) * side / 2, y: page.minY + 32)
        let numberFont = NSFont.monospacedDigitSystemFont(ofSize: side * 0.27, weight: .medium)
        let letterFont = NSFont.systemFont(ofSize: side * 0.52, weight: .semibold)
        let gridLines = NSBezierPath()
        gridLines.lineWidth = 0.5

        for (index, cell) in puzzle.cells.prefix(rows * columns).enumerated() {
            let rect = CGRect(x: origin.x + CGFloat(index % columns) * side,
                              y: origin.y + CGFloat(index / columns) * side, width: side, height: side)
            if cell.blocked {
                NSColor.black.setFill()
                rect.fill()
            } else {
                let number = cell.number.map(String.init) ?? "?"
                (number as NSString).draw(at: CGPoint(x: rect.minX + side * 0.08, y: rect.minY + side * 0.03),
                                          withAttributes: [.font: numberFont, .foregroundColor: NSColor.black])
                if let letter = cell.number.flatMap(puzzle.letter(for:)) {
                    let attributes: [NSAttributedString.Key: Any] = [.font: letterFont, .foregroundColor: NSColor.black]
                    let text = letter as NSString
                    let size = text.size(withAttributes: attributes)
                    text.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.maxY - size.height - side * 0.02),
                              withAttributes: attributes)
                }
            }
        }

        for column in 0...columns {
            let x = origin.x + CGFloat(column) * side
            gridLines.move(to: CGPoint(x: x, y: origin.y))
            gridLines.line(to: CGPoint(x: x, y: origin.y + CGFloat(rows) * side))
        }
        for row in 0...rows {
            let y = origin.y + CGFloat(row) * side
            gridLines.move(to: CGPoint(x: origin.x, y: y))
            gridLines.line(to: CGPoint(x: origin.x + CGFloat(columns) * side, y: y))
        }
        NSColor.black.setStroke()
        gridLines.stroke()
    }
}
