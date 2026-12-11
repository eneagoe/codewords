import SwiftUI
import UniformTypeIdentifiers
import AppKit

@main
struct CodewordsApp: App {
    @NSApplicationDelegateAdaptor(CodewordsAppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @StateObject private var library = Library()
    @State private var selected: UUID?
    @State private var review: ReviewInput?
    @State private var pdf: PDFChoice?
    @State private var opening = false
    @State private var loading = false
    @State private var dailyImportError: String?
    @State private var pendingRemoval: UUID?

    var body: some Scene {
        Window("Codewords", id: "library") {
            NavigationSplitView {
                List(selection: $selected) {
                    ForEach(library.puzzles) { puzzle in
                        Label {
                            Text(puzzle.title)
                        } icon: {
                            Image(systemName: puzzle.isFilled ? "checkmark.square" : "square.grid.3x3")
                                .foregroundStyle(puzzle.isFilled ? Color.green : Color.cyan)
                        }
                        .accessibilityValue(puzzle.isFilled ? "Solved" : "In progress")
                        .tag(puzzle.id)
                        .contextMenu {
                            Button("Remove Puzzle…", role: .destructive) { pendingRemoval = puzzle.id }
                        }
                    }
                }
                .onDeleteCommand(perform: canManageSelectedPuzzle ? requestSelectedRemoval : nil)
                .onKeyPress(keys: [.delete, .deleteForward]) { _ in
                    guard canManageSelectedPuzzle, pendingRemoval == nil else { return .ignored }
                    requestSelectedRemoval()
                    return .handled
                }
                .navigationTitle("Puzzles")
                .navigationSplitViewColumnWidth(min: 155, ideal: 190)
            } detail: {
                if let puzzle = library.puzzle(selected) {
                    SolveView(puzzle: puzzle, library: library) { review = ReviewInput(puzzle: puzzle) }
                        .id(puzzle.id)
                } else {
                    ContentUnavailableView {
                        Label("Open a codeword", systemImage: "square.grid.3x3")
                    } description: {
                        Text("Import a screenshot or PDF to start solving.")
                    } actions: {
                        Button("Import Puzzle…") { opening = true }
                        Button("Import Daily Codeword", action: importDaily)
                            .disabled(!canImport)
                    }
                }
            }
            .frame(minWidth: 880, minHeight: 610)
            .toolbar {
                Button("Import Puzzle", systemImage: "square.and.arrow.down") { opening = true }
                    .disabled(!canImport)
                Button("Import Daily Codeword", systemImage: "calendar", action: importDaily)
                    .disabled(!canImport)
                if loading { ProgressView().controlSize(.small) }
            }
            .fileImporter(isPresented: $opening, allowedContentTypes: [.image, .pdf]) { result in
                do { choose(try result.get()) } catch { library.error = error.localizedDescription }
            }
            .sheet(item: $pdf) { choice in
                PDFPagePicker(choice: choice) { page in
                    pdf = nil
                    load(choice.url, page: page, title: "\(choice.url.deletingPathExtension().lastPathComponent) – Page \(page + 1)")
                }
            }
            .disabled(review != nil)
            .alert("Remove puzzle?", isPresented: Binding(get: { pendingRemoval != nil }, set: {
                if !$0 { pendingRemoval = nil }
            }), presenting: library.puzzle(pendingRemoval)) { puzzle in
                Button("Cancel", role: .cancel) {}
                Button("Move to Trash", role: .destructive) {
                    if library.remove(puzzle.id), selected == puzzle.id { selected = nil }
                }
            } message: { puzzle in
                Text(puzzle.isFilled
                     ? "“\(puzzle.title)” will be moved to the Trash."
                     : "“\(puzzle.title)” is unfinished. Moving it to the Trash removes it and its saved progress from the library.")
            }
            .onChange(of: review?.id) { _, id in
                if id != nil {
                    openWindow(id: "review")
                } else {
                    dismissWindow(id: "review")
                }
            }
            .alert("Codewords", isPresented: errorPresented(inReview: false)) {
                Button("OK") { library.error = nil }
            } message: { Text(library.error ?? "") }
            .alert("Couldn’t import the daily codeword", isPresented: Binding(get: { dailyImportError != nil }, set: {
                if !$0 { dailyImportError = nil }
            })) {
                Button("Open in Browser") { NSWorkspace.shared.open(SimplyDaily.pageURL) }
                Button("OK", role: .cancel) {}
            } message: { Text(dailyImportError ?? "") }
        }
        .defaultSize(width: 1140, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Import Puzzle…") { opening = true }.keyboardShortcut("o")
                    .disabled(!canImport)
                Button("Import Daily Codeword", action: importDaily)
                    .disabled(!canImport)
            }
            CommandGroup(replacing: .printItem) {
                Button("Print Grid…") {
                    if let puzzle = library.puzzle(selected) { PuzzlePrintView.printGrid(puzzle) }
                }
                .keyboardShortcut("p")
                .disabled(!canManageSelectedPuzzle)
                Button("Export Grid as PDF…") {
                    if let puzzle = library.puzzle(selected) { exportGrid(puzzle) }
                }
                .disabled(!canManageSelectedPuzzle)
                Button("Export Unfilled Grid as PDF…") {
                    if let puzzle = library.puzzle(selected) { exportGrid(puzzle, includeGuesses: false) }
                }
                .disabled(!canManageSelectedPuzzle)
                Divider()
                Button("Remove Puzzle…", role: .destructive) { pendingRemoval = selected }
                    .disabled(!canManageSelectedPuzzle)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo Guess") {
                    if let selected { library.step(selected, redo: false) }
                }
                .keyboardShortcut("z")
                .disabled(review != nil || pdf != nil || !(selected.map { library.canUndo($0) } ?? false))
                Button("Redo Guess") {
                    if let selected { library.step(selected, redo: true) }
                }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(review != nil || pdf != nil || !(selected.map { library.canRedo($0) } ?? false))
            }
        }
        Window("Review Puzzle", id: "review") {
            if let input = review {
                ReviewView(input: input, cancel: { review = nil }) { puzzle in
                    guard library.save(puzzle) else { return }
                    if input.puzzle != nil { library.forgetHistory(puzzle.id) }
                    selected = puzzle.id
                    review = nil
                }
                .onDisappear {
                    if review?.id == input.id { review = nil }
                }
                .alert("Codewords", isPresented: errorPresented(inReview: true)) {
                    Button("OK") { library.error = nil }
                } message: { Text(library.error ?? "") }
            }
        }
        .defaultWindowPlacement { _, context in
            let frame = context.defaultDisplay.visibleRect
            return WindowPlacement(frame.origin, size: frame.size)
        }
        .restorationBehavior(.disabled)
        .commandsRemoved()
    }

    private var canManageSelectedPuzzle: Bool {
        review == nil && pdf == nil && !opening && !loading && library.puzzle(selected) != nil
    }

    private var canImport: Bool {
        review == nil && pdf == nil && !opening && !loading && pendingRemoval == nil && dailyImportError == nil
    }

    private func importDaily() {
        guard canImport else { return }
        let now = Date()
        let date = SimplyDaily.publicationDate(for: now)
        if let saved = library.puzzles.first(where: { $0.simplyDailyDate == date }) {
            selected = saved.id
            return
        }

        loading = true
        Task {
            defer { loading = false }
            do {
                let data = try await SimplyDaily.puzzleImage(for: date, previousDate: SimplyDaily.publicationDate(for: now, daysAgo: 1))
                review = ReviewInput(title: "Simply Daily Codeword – \(date)", data: data, simplyDailyDate: date)
            } catch {
                dailyImportError = error.localizedDescription
            }
        }
    }

    private func requestSelectedRemoval() {
        if pendingRemoval == nil { pendingRemoval = selected }
    }

    private func exportGrid(_ puzzle: Puzzle, includeGuesses: Bool = true) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        let filename = puzzle.title.replacingOccurrences(of: "/", with: "-")
        panel.nameFieldStringValue = filename + (includeGuesses ? ".pdf" : " - Unfilled.pdf")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try PuzzlePrintView.pdfData(for: puzzle, includeGuesses: includeGuesses).write(to: url, options: .atomic)
        } catch {
            library.error = "Could not export this grid. " + error.localizedDescription
        }
    }

    private func errorPresented(inReview: Bool) -> Binding<Bool> {
        Binding(get: { (review != nil) == inReview && library.error != nil }, set: {
            if !$0 { library.error = nil }
        })
    }

    private func choose(_ url: URL) {
        let title = url.deletingPathExtension().lastPathComponent
        guard url.pathExtension.lowercased() == "pdf" else {
            load(url, page: nil, title: title)
            return
        }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let count = try PuzzleImporter.pageCount(url)
            if count > 1 { pdf = PDFChoice(url: url, count: count) }
            else { load(url, page: 0, title: title) }
        } catch { library.error = error.localizedDescription }
    }

    private func load(_ url: URL, page: Int?, title: String) {
        loading = true
        Task {
            defer { loading = false }
            do {
                let data = try await withSecurityScope(url) { try PuzzleImporter.load(url, page: page) }
                review = ReviewInput(title: title, data: data)
            } catch { library.error = error.localizedDescription }
        }
    }
}

final class CodewordsAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let iconName = Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String else { return }
        let filename = (iconName as NSString).deletingPathExtension
        guard let url = Bundle.main.url(forResource: filename, withExtension: "icns"),
              let icon = NSImage(contentsOf: url) else { return }
        NSApp.applicationIconImage = icon
    }
}

struct PDFChoice: Identifiable {
    let url: URL
    let count: Int
    var id: URL { url }
}

struct PDFPagePicker: View {
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    @State private var preview: NSImage?
    let choice: PDFChoice
    let accept: (Int) -> Void

    var body: some View {
        VStack(spacing: 16) {
            Text("Choose a PDF page").font(.title2)
            Picker("Page", selection: $page) {
                ForEach(0..<choice.count, id: \.self) { Text("Page \($0 + 1)").tag($0) }
            }
            if let preview { Image(nsImage: preview).resizable().scaledToFit().frame(height: 340) }
            else { Color.clear.frame(height: 340) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Import Page") { accept(page) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(24).frame(width: 440)
        .task(id: page) {
            preview = nil
            let index = page
            if let data = try? await withSecurityScope(choice.url, operation: {
                try PuzzleImporter.load(choice.url, page: index)
            }), !Task.isCancelled { preview = NSImage(data: data) }
        }
    }
}

func withSecurityScope<T: Sendable>(_ url: URL, operation: @escaping @Sendable () throws -> T) async throws -> T {
    try await Task.detached {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        return try operation()
    }.value
}
