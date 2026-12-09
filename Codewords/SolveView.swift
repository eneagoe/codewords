import SwiftUI

struct SolveView: View {
    let puzzle: Puzzle
    @ObservedObject var library: Library
    let edit: () -> Void
    @State private var activeIndex: Int?
    @FocusState private var keyboardFocus: Bool

    private var activeCode: Int? {
        guard let activeIndex, puzzle.cells.indices.contains(activeIndex) else { return nil }
        return puzzle.cells[activeIndex].number
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(puzzle.title).font(.title2.bold())
                    Label(puzzle.isFilled ? "Grid filled" : "Grid incomplete",
                          systemImage: puzzle.isFilled ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(puzzle.isFilled ? Color.green : .secondary)
                }
                Spacer()
                Button("Edit Imported Grid…", action: edit)
            }
            HStack(alignment: .top, spacing: 18) {
                GeometryReader { proxy in
                    let size = max(16, floor(min((proxy.size.width - 2) / Double(puzzle.region.columns) - 1,
                                                  (proxy.size.height - 2) / Double(puzzle.region.rows) - 1)))
                    ScrollViewReader { reader in
                        ScrollView([.horizontal, .vertical]) {
                            PuzzleBoard(cells: puzzle.cells, columns: puzzle.region.columns, size: size,
                                        selected: activeIndex, highlighted: activeCode,
                                        letter: puzzle.letter, isStarter: { puzzle.starters[$0] != nil },
                                        select: select)
                        }
                        .onChange(of: activeIndex) { _, value in
                            if let value { reader.scrollTo(value) }
                        }
                    }
                }
                frequencies
                    .frame(width: 310)
            }
            HStack {
                if let activeCode {
                    Text("Code \(activeCode)" + (puzzle.starters[activeCode] == nil ? "" : " · Fixed starter letter"))
                } else {
                    Text("Select a code and type a letter.")
                }
                Spacer()
                Button("Clear Guess", systemImage: "delete.left") { assign(nil) }
                    .disabled(activeCode.flatMap { puzzle.guesses[$0] } == nil)
                Button("Undo", systemImage: "arrow.uturn.backward") { library.step(puzzle.id, redo: false) }
                    .disabled(!library.canUndo(puzzle.id))
                Button("Redo", systemImage: "arrow.uturn.forward") { library.step(puzzle.id, redo: true) }
                    .disabled(!library.canRedo(puzzle.id))
            }
            .foregroundStyle(.secondary)
        }
        .padding(16)
        .focusable()
        .focusEffectDisabled()
        .focused($keyboardFocus)
        .onChange(of: puzzle.cells) { activeIndex = nil }
        .onKeyPress(.leftArrow) { move(row: 0, column: -1); return .handled }
        .onKeyPress(.rightArrow) { move(row: 0, column: 1); return .handled }
        .onKeyPress(.upArrow) { move(row: -1, column: 0); return .handled }
        .onKeyPress(.downArrow) { move(row: 1, column: 0); return .handled }
        .onDeleteCommand { assign(nil) }
        .onKeyPress(keys: [.delete, .deleteForward]) { _ in assign(nil); return .handled }
        .onKeyPress(characters: .letters) { press in
            guard press.modifiers.intersection([.command, .control, .option]).isEmpty,
                  let letter = asciiLetter(press.characters), activeCode != nil else { return .ignored }
            assign(letter)
            return .handled
        }
    }

    private var frequencies: some View {
        let codes = puzzle.codes.sorted { a, b in a.value == b.value ? a.key < b.key : a.value > b.value }
        let total = max(1, codes.reduce(0) { $0 + $1.value })
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Puzzle codes").fontWeight(.semibold)
                ScrollView {
                    VStack(spacing: 3) {
                        ForEach(codes, id: \.key) { code in
                            Button {
                                if let index = puzzle.cells.firstIndex(where: { $0.number == code.key }) { select(index) }
                            } label: {
                                HStack(spacing: 6) {
                                    Text("\(code.key)").frame(width: 26, alignment: .trailing)
                                    Text(puzzle.letter(for: code.key) ?? "·").fontWeight(.semibold)
                                    Spacer(minLength: 0)
                                    Text(Double(code.value) / Double(total), format: .percent.precision(.fractionLength(1)))
                                }
                                .padding(4)
                                .background(code.key == activeCode ? Color.accentColor.opacity(0.18) : .clear,
                                            in: RoundedRectangle(cornerRadius: 4))
                            }
                            .buttonStyle(.plain)
                            .help("\(code.value) cells")
                        }
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("English letters").fontWeight(.semibold)
                ScrollView {
                    VStack(spacing: 3) {
                        ForEach(EnglishFrequency.entries, id: \.0) { entry in
                            let owner = codes.first(where: { puzzle.letter(for: $0.key) == entry.0 })?.key
                            let assigned = owner != nil
                            Button {
                                assign(entry.0)
                            } label: {
                                HStack(spacing: 3) {
                                    Text(entry.0).fontWeight(.semibold)
                                    Text(owner.map { "· \($0)" } ?? "")
                                    Spacer(minLength: 0)
                                    Text(entry.1 / 100, format: .percent.precision(.fractionLength(2)))
                                }
                                .padding(4)
                                .foregroundStyle(assigned ? Color(red: 0.07, green: 0.27, blue: 0.18) : .primary)
                                .background(assigned ? Color(red: 0.72, green: 0.91, blue: 0.79) : .clear,
                                            in: RoundedRectangle(cornerRadius: 4))
                            }
                            .buttonStyle(EnglishLetterButtonStyle())
                            .disabled(activeCode == nil || activeCode.flatMap { puzzle.starters[$0] } != nil
                                      || puzzle.starters.values.contains(entry.0))
                        }
                    }
                }
                Link("Source: Cornell", destination: EnglishFrequency.source).font(.caption)
            }
        }
        .monospacedDigit()
        .font(.system(size: 17))
    }

    private func select(_ index: Int) {
        activeIndex = index
        keyboardFocus = true
    }

    private func assign(_ letter: String?) {
        guard let activeCode, puzzle.starters[activeCode] == nil else { return }
        library.assign(letter, to: activeCode, in: puzzle.id)
        keyboardFocus = true
    }

    private func move(row: Int, column: Int) {
        guard let activeIndex else {
            if let first = puzzle.cells.firstIndex(where: { !$0.blocked }) { select(first) }
            return
        }
        let columns = puzzle.region.columns
        var r = activeIndex / columns + row
        var c = activeIndex % columns + column
        while (0..<puzzle.region.rows).contains(r) && (0..<columns).contains(c) {
            let index = r * columns + c
            if !puzzle.cells[index].blocked { select(index); return }
            r += row
            c += column
        }
    }
}

private struct EnglishLetterButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct PuzzleBoard: View {
    let cells: [Cell]
    let columns: Int
    let size: Double
    var selected: Int?
    var highlighted: Int?
    var reviewing = false
    var letter: (Int) -> String? = { _ in nil }
    var isStarter: (Int) -> Bool = { _ in false }
    let select: (Int) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(size), spacing: 1), count: columns), spacing: 1) {
            ForEach(cells.indices, id: \.self) { index in
                let cell = cells[index]
                let value = cell.number.flatMap(letter)
                let given = cell.number.map(isStarter) ?? false
                Button {
                    select(index)
                } label: {
                    ZStack(alignment: .topLeading) {
                        Rectangle().fill(background(cell, given: given))
                        if !cell.blocked {
                            Text(value ?? "").font(.system(size: size * 0.53, weight: given ? .bold : .medium))
                                .frame(maxWidth: .infinity, maxHeight: .infinity,
                                       alignment: reviewing ? .bottom : .center)
                                .offset(y: reviewing ? 0 : size * 0.09)
                            Text(cell.number.map(String.init) ?? "?")
                                .font(.system(size: reviewing ? size * 0.38 : max(7, size * 0.26),
                                              weight: .medium, design: .monospaced))
                                .padding(.leading, 2).padding(.top, 1)
                        }
                        if selected == index {
                            Rectangle().strokeBorder(Color.accentColor, lineWidth: 2)
                        }
                    }
                    .foregroundStyle(Color(white: 0.12))
                    .frame(width: size, height: size)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(cell.blocked && !reviewing)
                .accessibilityLabel(cell.blocked ? "Blocked cell" : "Code \(cell.number.map(String.init) ?? "unreadable")")
                .accessibilityValue(value ?? "")
                .accessibilityHint(given ? "Fixed starter letter" : "")
                .id(index)
            }
        }
        .padding(1)
        .background(Color(nsColor: .separatorColor))
        .frame(width: Double(columns) * (size + 1) + 1)
    }

    private func background(_ cell: Cell, given: Bool) -> Color {
        if cell.blocked { return .black }
        if reviewing && (cell.number == nil || cell.uncertain) {
            return Color(red: 1, green: 0.83, blue: 0.58)
        }
        if given {
            return cell.number == highlighted
                ? Color(red: 0.69, green: 0.86, blue: 0.74)
                : Color(red: 0.84, green: 0.93, blue: 0.86)
        }
        if let highlighted, cell.number == highlighted {
            return Color(red: 0.78, green: 0.88, blue: 1)
        }
        return Color(white: 0.95)
    }
}

func asciiLetter(_ text: String) -> String? {
    let value = text.uppercased()
    guard value.utf8.count == 1, let byte = value.utf8.first, (65...90).contains(byte) else { return nil }
    return value
}
