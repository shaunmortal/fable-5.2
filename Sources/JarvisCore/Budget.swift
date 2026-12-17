import Foundation
import Synchronization

/// What may be spent on a service in all, kept in a file that holds nothing but the dollars spent so far.
/// A request is counted at the most it can cost before it goes out, and corrected once the true cost is known.
public final class Budget: Sendable {
    public let limit: Double
    let file: URL
    private let turn = Mutex(())

    public init(limit: Double, file: URL) {
        self.limit = limit
        self.file = file
    }

    /// A file that cannot be read counts as everything spent, which is the safe side.
    public var spent: Double {
        do {
            let saved = Double(try String(contentsOf: file, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))
            return saved.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil } ?? limit
        }
        catch CocoaError.fileReadNoSuchFile { return 0 }
        catch { return limit }
    }

    /// Returns false, and counts nothing, when this would pass the limit or cannot be written down.
    @discardableResult func add(_ dollars: Double) -> Bool {
        turn.withLock { _ in
            let total = spent + dollars
            guard dollars <= 0 || total <= limit else { return false }
            do {
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(String(format: "%.6f", max(total, 0)).utf8).write(to: file, options: .atomic)
                return true
            } catch {
                return false
            }
        }
    }
}
