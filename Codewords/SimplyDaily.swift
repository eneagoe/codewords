import Foundation
import ImageIO
import UniformTypeIdentifiers

enum SimplyDaily {
    static let pageURL = URL(string: "https://simplydailypuzzles.com/daily-codeword/")!

    static func publicationDate(for date: Date = .now, daysAgo: Int = 0) -> String {
        let uk = TimeZone(identifier: "Europe/London")!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = uk
        let day = calendar.date(byAdding: .day, value: -daysAgo, to: date) ?? date
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = uk
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: day)
    }

    static func puzzleImage(for date: String, previousDate: String) async throws -> Data {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 20
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }

        if let image = try await download(for: date, using: session) { return image }
        let previousExists = (try? await download(for: previousDate, using: session)) != nil
        throw ImportFailure.notPublished(date, previousExists ? previousDate : nil)
    }

    private static func download(for date: String, using session: URLSession) async throws -> Data? {
        // The printer-friendly puzzle embeds this PNG. The separate answer page is never loaded.
        let url = pageURL.appending(path: "puzzles")
            .appending(path: String(date.prefix(7)))
            .appending(path: "cb1-\(date).png")
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse else { throw ImportFailure.invalidImage }
        if http.statusCode == 404 || http.statusCode == 410 { return nil }
        guard http.statusCode == 200,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              CGImageSourceCreateImageAtIndex(source, 0, nil) != nil
        else { throw ImportFailure.invalidImage }
        return data
    }

    private enum ImportFailure: LocalizedError {
        case invalidImage
        case notPublished(String, String?)

        var errorDescription: String? {
            switch self {
            case .invalidImage:
                return "Simply Daily Puzzles did not return a usable printable grid."
            case let .notPublished(date, previous):
                let message = "Simply Daily Puzzles hasn’t published the printable grid for \(date) (UK date). Try again later."
                return previous.map { message + " The grid for \($0) is available on the site." } ?? message
            }
        }
    }
}
