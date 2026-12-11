import Foundation
import Combine

struct Puzzle: Codable, Identifiable {
    var id = UUID()
    var title: String
    var source: Data
    var region: GridRegion
    var cells: [Cell]
    var starters: [Int: String]
    var guesses: [Int: String] = [:]
    var simplyDailyDate: String?

    var codes: [Int: Int] {
        Dictionary(grouping: cells.compactMap { $0.blocked ? nil : $0.number }, by: { $0 }).mapValues(\.count)
    }

    var isFilled: Bool {
        !codes.isEmpty && codes.keys.allSatisfy { letter(for: $0) != nil }
    }

    func letter(for number: Int) -> String? { starters[number] ?? guesses[number] }

    mutating func assign(_ letter: String?, to number: Int) {
        guard starters[number] == nil else { return }
        if let letter {
            guard !starters.values.contains(letter) else { return }
            if let previous = guesses.first(where: { $0.value == letter })?.key {
                guesses.removeValue(forKey: previous)
            }
        }
        guesses[number] = letter
    }
}

@MainActor
final class Library: ObservableObject {
    @Published private(set) var puzzles: [Puzzle] = []
    @Published private var undo: [UUID: [[Int: String]]] = [:]
    @Published private var redo: [UUID: [[Int: String]]] = [:]
    private let directory: URL
    @Published var error: String?

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "Codewords", directoryHint: .isDirectory)) {
        self.directory = directory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            for url in files where url.pathExtension == "json" {
                do {
                    let puzzle = try JSONDecoder().decode(Puzzle.self, from: Data(contentsOf: url))
                    puzzles.append(puzzle)
                } catch {
                    self.error = "A saved puzzle could not be opened. Its file is still in the puzzle library."
                }
            }
            puzzles.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        } catch { self.error = error.localizedDescription }
    }

    func puzzle(_ id: UUID?) -> Puzzle? { puzzles.first { $0.id == id } }

    @discardableResult
    func save(_ puzzle: Puzzle) -> Bool {
        do {
            let url = fileURL(for: puzzle.id)
            try JSONEncoder().encode(puzzle).write(to: url, options: .atomic)
            if let index = puzzles.firstIndex(where: { $0.id == puzzle.id }) {
                puzzles[index] = puzzle
            } else {
                puzzles.append(puzzle)
                puzzles.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            }
            return true
        } catch {
            self.error = "Could not save this puzzle. " + error.localizedDescription
            return false
        }
    }

    @discardableResult
    func remove(_ id: UUID) -> Bool {
        guard let index = puzzles.firstIndex(where: { $0.id == id }) else { return false }
        do {
            try FileManager.default.trashItem(at: fileURL(for: id), resultingItemURL: nil)
            puzzles.remove(at: index)
            forgetHistory(id)
            return true
        } catch {
            self.error = "Could not move this puzzle to the Trash. " + error.localizedDescription
            return false
        }
    }

    private func fileURL(for id: UUID) -> URL {
        directory.appending(path: id.uuidString).appendingPathExtension("json")
    }

    func assign(_ letter: String?, to number: Int, in id: UUID) {
        guard var puzzle = puzzle(id) else { return }
        let previous = puzzle.guesses
        puzzle.assign(letter, to: number)
        guard previous != puzzle.guesses, save(puzzle) else { return }
        undo[id, default: []].append(previous)
        redo[id] = nil
    }

    func canUndo(_ id: UUID) -> Bool { !(undo[id] ?? []).isEmpty }
    func canRedo(_ id: UUID) -> Bool { !(redo[id] ?? []).isEmpty }

    func step(_ id: UUID, redo forward: Bool) {
        guard var puzzle = puzzle(id),
              let target = (forward ? redo[id] : undo[id])?.last else { return }
        let previous = puzzle.guesses
        puzzle.guesses = target
        guard save(puzzle) else { return }
        if forward {
            redo[id]?.removeLast()
            undo[id, default: []].append(previous)
        } else {
            undo[id]?.removeLast()
            redo[id, default: []].append(previous)
        }
    }

    func forgetHistory(_ id: UUID) {
        undo[id] = nil
        redo[id] = nil
    }
}

enum EnglishFrequency {
    // Cornell University’s English letter frequency table, based on a 40,000-word sample.
    static let source = URL(string: "https://pi.math.cornell.edu/~mec/2003-2004/cryptography/subs/frequencies.html")!
    static let entries: [(String, Double)] = [
        ("E", 12.02), ("T", 9.10), ("A", 8.12), ("O", 7.68), ("I", 7.31), ("N", 6.95),
        ("S", 6.28), ("R", 6.02), ("H", 5.92), ("D", 4.32), ("L", 3.98), ("U", 2.88),
        ("C", 2.71), ("M", 2.61), ("F", 2.30), ("Y", 2.11), ("W", 2.09), ("G", 2.03),
        ("P", 1.82), ("B", 1.49), ("V", 1.11), ("K", 0.69), ("X", 0.17), ("Q", 0.11),
        ("J", 0.10), ("Z", 0.07)
    ]
}
