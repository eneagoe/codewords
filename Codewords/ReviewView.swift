import SwiftUI
import AppKit

struct ReviewInput: Identifiable {
    let id = UUID()
    let title: String
    let data: Data
    let simplyDailyDate: String?
    var puzzle: Puzzle?

    init(title: String, data: Data, simplyDailyDate: String? = nil) {
        self.title = title
        self.data = data
        self.simplyDailyDate = simplyDailyDate
    }

    init(puzzle: Puzzle) {
        title = puzzle.title
        data = puzzle.source
        simplyDailyDate = puzzle.simplyDailyDate
        self.puzzle = puzzle
    }
}

struct ReviewView: View {
    let input: ReviewInput
    let cancel: () -> Void
    let commit: (Puzzle) -> Void
    @State private var region: GridRegion?
    @State private var scannedRegion: GridRegion?
    @State private var zoomToGrid = false
    @State private var rows = 15
    @State private var columns = 15
    @State private var cells: [Cell] = []
    @State private var starters: [Starter] = []
    @State private var selected: Int?
    @State private var cellNumber = ""
    @State private var scanning = false
    @State private var message: String?
    @State private var prepared: Puzzle?
    @State private var discarded: [Int] = []
    @State private var confirming = false
    @State private var confirmingRescan = false
    @State private var worker: Task<ImportResult, Error>?
    @State private var job: Task<Void, Never>?
    @FocusState private var cellNumberFocused: Bool

    private var missing: Int {
        cells.filter { cell in !cell.blocked && !(cell.number.map { (1...26).contains($0) } ?? false) }.count
    }

    private var starterMap: [Int: String]? {
        var mapping: [Int: String] = [:]
        for starter in starters {
            guard let code = starter.number, (1...26).contains(code), let letter = asciiLetter(starter.letter),
                  mapping[code] == nil || mapping[code] == letter,
                  !mapping.contains(where: { $0.key != code && $0.value == letter })
            else { return nil }
            mapping[code] = letter
        }
        return mapping
    }

    private var ready: Bool {
        guard let region, region == scannedRegion, rows == region.rows, columns == region.columns else { return false }
        return !scanning && cells.contains(where: { !$0.blocked }) && missing == 0 && starterMap != nil
    }

    var body: some View {
        GeometryReader { window in
            reviewContent(sourceWidth: min(520, window.size.width * 0.36))
        }
        .frame(minWidth: 860, idealWidth: 1100, minHeight: 610, idealHeight: 760)
    }

    private func reviewContent(sourceWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Review \(input.title)").font(.title2.bold())
                    Text("Compare the grid and starter letters with the source.").foregroundStyle(.secondary)
                }
                Spacer()
                if scanning { ProgressView().controlSize(.small); Text("Reading grid…") }
            }
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Source").font(.headline)
                        Spacer()
                        Button(zoomToGrid ? "Show Full Page" : "Zoom to Puzzle") {
                            zoomToGrid.toggle()
                        }
                        .disabled(scannedRegion == nil)
                    }
                    SourcePreview(data: input.data, region: region, focus: zoomToGrid ? scannedRegion : nil) { box in
                        region = box
                    }
                    .allowsHitTesting(!scanning)
                    HStack {
                        Stepper("Rows \(rows)", value: $rows, in: 2...40)
                        Stepper("Columns \(columns)", value: $columns, in: 2...40)
                        Spacer()
                        Button("Rerun OCR") {
                            if scannedRegion == nil { rescan() }
                            else { confirmingRescan = true }
                        }
                        .disabled(scanning || region == nil)
                    }
                    .disabled(scanning)
                    Text("Drag around the grid to adjust its bounds.").font(.caption).foregroundStyle(.secondary)
                    starterEditor
                        .disabled(scanning)
                }
                .frame(width: sourceWidth)
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Detected grid").font(.headline)
                    if let scannedRegion {
                        GeometryReader { proxy in
                            let size = max(1, floor(min((proxy.size.width - 1) / Double(scannedRegion.columns),
                                                       (proxy.size.height - 1) / Double(scannedRegion.rows))) - 1)
                            PuzzleBoard(cells: cells, columns: scannedRegion.columns, size: size, selected: selected,
                                        reviewing: true, letter: { starterMap?[$0] }) { index in
                                selected = index
                                cellNumber = cells[index].number.map(String.init) ?? ""
                                cellNumberFocused = !cells[index].blocked
                            }
                        }
                        cellEditor
                        Text("Orange cells need a closer look.").font(.caption).foregroundStyle(.secondary)
                    } else {
                        ContentUnavailableView("Grid preview", systemImage: "square.grid.3x3")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .disabled(scanning)
            }
            if let message {
                HStack {
                    Label(message, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                    if input.simplyDailyDate != nil {
                        Link("Open in Browser", destination: SimplyDaily.pageURL)
                    }
                }
            } else if scannedRegion != nil, !cells.contains(where: { !$0.blocked }) {
                Text("No playable cells were detected. Adjust the bounds and rerun OCR.").foregroundStyle(.orange)
            } else if missing * 2 > cells.filter({ !$0.blocked }).count {
                Text("Most grid cells could not be read. Try a clearer source or adjust the bounds and rerun OCR.")
                    .foregroundStyle(.orange)
            } else if missing > 0 {
                Text("\(missing) playable cells need a number from 1 to 26.").foregroundStyle(.orange)
            }
            HStack {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button(input.puzzle == nil ? "Start Solving" : "Apply Corrections", action: prepare)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!ready)
            }
        }
        .padding(20)
        .onAppear {
            if let puzzle = input.puzzle {
                region = puzzle.region
                scannedRegion = puzzle.region
                rows = puzzle.region.rows
                columns = puzzle.region.columns
                cells = puzzle.cells
                starters = puzzle.starters.sorted(by: { $0.key < $1.key }).map { Starter(number: $0.key, letter: $0.value) }
            } else {
                scan(nil)
            }
        }
        .onDisappear {
            job?.cancel()
            worker?.cancel()
        }
        .confirmationDialog("Clear affected guesses?", isPresented: $confirming) {
            Button("Apply Corrections", role: .destructive) {
                if let prepared { commit(prepared) }
            }
        } message: {
            Text("The saved guesses for codes \(discarded.map(String.init).joined(separator: ", ")) will be cleared or replaced by starter letters.")
        }
        .alert("Replace the current review draft?", isPresented: $confirmingRescan) {
            Button("Cancel", role: .cancel) {}
            Button("Rerun OCR") { rescan() }
        } message: {
            Text("A successful scan replaces the current draft with new readings from the source.")
        }
    }

    private var cellEditor: some View {
        HStack {
            if let selected, let grid = scannedRegion {
                Text("Row \(selected / grid.columns + 1), column \(selected % grid.columns + 1)")
                Toggle("Blocked", isOn: Binding(get: { cells[selected].blocked }, set: { blocked in
                    cells[selected] = Cell(blocked: blocked, number: blocked ? nil : Int(cellNumber))
                    if !blocked { cellNumberFocused = true }
                }))
                if !cells[selected].blocked {
                    TextField("Code", text: Binding(get: { cellNumber }, set: { value in
                            cellNumber = value
                            let number = Int(value).flatMap { (1...26).contains($0) ? $0 : nil }
                            cells[selected].number = number
                            cells[selected].uncertain = number == nil
                        }))
                        .frame(width: 55)
                        .focused($cellNumberFocused)
                }
            } else {
                Text("Select a cell to correct it.").foregroundStyle(.secondary)
            }
        }
        .frame(height: 25)
    }

    private var starterEditor: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Starter letters").font(.headline)
                Spacer()
                Button("Add Starter", systemImage: "plus") { starters.append(Starter(letter: "")) }
                    .disabled(scannedRegion == nil)
            }
            if starterMap == nil {
                Text("Enter a code from 1 to 26 and one unique letter per code.")
                    .font(.caption).foregroundStyle(.orange)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 154), spacing: 8)], spacing: 4) {
                    ForEach($starters) { $starter in
                        HStack {
                            TextField("Code", value: $starter.number, format: .number)
                                .frame(width: 55)
                            TextField("Letter", text: $starter.letter)
                                .frame(width: 40)
                            if starter.uncertain {
                                Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                                    .help("Check this starter against the source")
                            }
                            Spacer()
                            Button("Remove Starter", systemImage: "minus.circle") {
                                starters.removeAll { $0.id == starter.id }
                            }
                            .labelStyle(.iconOnly)
                        }
                    }
                }
                .padding(2)
            }
            .scrollIndicators(.hidden)
            .frame(height: 86)
        }
    }

    private func scan(_ box: GridRegion?) {
        let data = input.data
        scanning = true
        message = nil
        let scanTask = Task.detached(priority: .userInitiated) { try PuzzleImporter.scan(data, region: box) }
        worker = scanTask
        job = Task {
            defer { scanning = false }
            do {
                let result = try await scanTask.value
                guard !Task.isCancelled else { return }
                region = result.region
                scannedRegion = result.region
                rows = result.region.rows
                columns = result.region.columns
                cells = result.cells
                starters = result.starters
                selected = nil
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
        }
    }

    private func rescan() {
        guard var box = region else { return }
        box.rows = rows
        box.columns = columns
        scan(box)
    }

    private func prepare() {
        guard ready, let region, let starterMap else { return }
        var puzzle = input.puzzle ?? Puzzle(title: input.title, source: input.data, region: region, cells: cells, starters: starterMap)
        puzzle.simplyDailyDate = input.simplyDailyDate
        puzzle.region = region
        puzzle.cells = cells
        puzzle.starters = starterMap
        let validCodes = puzzle.codes
        let removed = puzzle.guesses.filter { code, letter in
            validCodes[code] == nil || starterMap[code] != nil || starterMap.values.contains(letter)
        }
        puzzle.guesses = puzzle.guesses.filter { removed[$0.key] == nil }
        discarded = removed.filter { starterMap[$0.key] != $0.value }.keys.sorted()
        if discarded.isEmpty { commit(puzzle) }
        else { prepared = puzzle; confirming = true }
    }
}

struct SourcePreview: View {
    let data: Data
    let region: GridRegion?
    let focus: GridRegion?
    let update: (GridRegion) -> Void
    @State private var image: NSImage?
    @State private var dragBox: CGRect?

    var body: some View {
        GeometryReader { geometry in
            if let image {
                let fullImage = CGRect(origin: .zero, size: image.size)
                let visibleImage = focus.map { box in
                    let grid = imageRect(box, in: image.size)
                    return grid.insetBy(dx: -grid.width * 0.06, dy: -grid.height * 0.06).intersection(fullImage)
                } ?? fullImage
                let ratio = min(geometry.size.width / visibleImage.width, geometry.size.height / visibleImage.height)
                let size = CGSize(width: visibleImage.width * ratio, height: visibleImage.height * ratio)
                ZStack {
                    Image(nsImage: image).resizable()
                        .frame(width: image.size.width * ratio, height: image.size.height * ratio)
                        .position(x: (image.size.width / 2 - visibleImage.minX) * ratio,
                                  y: (image.size.height / 2 - visibleImage.minY) * ratio)
                    if let rect = dragBox ?? region.map({ box in
                        let grid = imageRect(box, in: image.size)
                        return CGRect(x: (grid.minX - visibleImage.minX) * ratio, y: (grid.minY - visibleImage.minY) * ratio,
                                      width: grid.width * ratio, height: grid.height * ratio)
                    }) {
                        Rectangle().strokeBorder(.blue, lineWidth: 2)
                            .frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                            .allowsHitTesting(false)
                    }
                }
                .frame(width: size.width, height: size.height)
                .clipped()
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 4)
                    .onChanged { dragBox = rectangle(from: $0.startLocation, to: $0.location, inside: size) }
                    .onEnded {
                        let box = rectangle(from: $0.startLocation, to: $0.location, inside: size)
                        dragBox = nil
                        guard box.width > 8, box.height > 8 else { return }
                        update(GridRegion(x: (visibleImage.minX + box.minX / ratio) / image.size.width,
                                          y: (visibleImage.minY + box.minY / ratio) / image.size.height,
                                          width: box.width / ratio / image.size.width,
                                          height: box.height / ratio / image.size.height,
                                          rows: region?.rows ?? 15, columns: region?.columns ?? 15))
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(.quaternary.opacity(0.35))
        .onAppear { image = NSImage(data: data) }
    }

    private func imageRect(_ box: GridRegion, in size: CGSize) -> CGRect {
        CGRect(x: box.x * size.width, y: box.y * size.height, width: box.width * size.width, height: box.height * size.height)
    }

    private func rectangle(from start: CGPoint, to end: CGPoint, inside size: CGSize) -> CGRect {
        let x = min(max(end.x, 0), size.width)
        let y = min(max(end.y, 0), size.height)
        return CGRect(x: min(start.x, x), y: min(start.y, y), width: abs(start.x - x), height: abs(start.y - y))
    }
}
