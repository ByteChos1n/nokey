import Foundation

/// A cleaned view of one `omp stats --json` snapshot.
///
/// The user exports the file themselves and picks it in a native open panel.
/// Only `byModel[].provider`, `totalRequests`, `successfulRequests` and
/// `failedRequests` are decoded. Model names, folders, costs, tokens, times and
/// every other field are never decoded or kept. Requests are summed per OMP
/// provider id from the 105 built-in ids; anything else only adds to `ignored`.
///
/// OMP 19.8.1 `omp stats --json` calls `getDashboardStats()` without a range,
/// so a snapshot normally covers the last 24 hours. nokey does not widen
/// that window and never splits a platform total across saved keys.
public struct OMPSnapshot: Codable, Equatable {
    public struct Row: Codable, Equatable {
        /// OMP provider id as written in the snapshot, e.g. `siliconflow-cn`.
        public let omp: String
        /// The catalog entry that lists this OMP id in `Provider.omp`.
        public let provider: String
        public let requests: Int
        public let successful: Int
        public let failed: Int
    }

    public let rows: [Row]
    /// Requests whose provider is not one of OMP's built-in ids.
    public let ignored: Int
    /// Unix seconds when the user imported the file.
    public let imported: Int

    public static let maxBytes = 8 * 1024 * 1024
    public static let maxEntries = 20_000
    static let maxCount = 1_000_000_000
    static let maxTotal = 1_000_000_000_000

    private struct File: Decodable {
        let byModel: [Entry]
    }
    private struct Entry: Decodable {
        let provider: String
        let totalRequests: Int
        let successfulRequests: Int
        let failedRequests: Int
    }

    /// OMP provider id → catalog id, built only from `Provider.omp`.
    static let owners: [String: String] = {
        var map: [String: String] = [:]
        for p in Provider.all { for id in p.omp { map[id] = p.id } }
        return map
    }()

    public static func parse(_ data: Data, now: Date = Date()) throws -> OMPSnapshot {
        guard !data.isEmpty, data.count <= maxBytes else { throw NokeyError.tooLarge }
        let file: File
        do { file = try JSONDecoder().decode(File.self, from: data) } catch { throw NokeyError.unexpected }
        guard file.byModel.count <= maxEntries else { throw NokeyError.tooLarge }
        var totals: [String: (requests: Int, successful: Int, failed: Int)] = [:]
        var ignored = 0
        func add(_ a: Int, _ b: Int) throws -> Int {
            let (sum, overflow) = a.addingReportingOverflow(b)
            guard !overflow, sum <= maxTotal else { throw NokeyError.tooLarge }
            return sum
        }
        for entry in file.byModel {
            let range = 0...maxCount
            guard range.contains(entry.totalRequests), range.contains(entry.successfulRequests),
                range.contains(entry.failedRequests),
                // OMP's rollup defines successfulRequests = totalRequests - failedRequests.
                entry.successfulRequests + entry.failedRequests == entry.totalRequests
            else { throw NokeyError.unexpected }
            guard owners[entry.provider] != nil else {
                ignored = try add(ignored, entry.totalRequests)
                continue
            }
            var row = totals[entry.provider] ?? (0, 0, 0)
            row.requests = try add(row.requests, entry.totalRequests)
            row.successful = try add(row.successful, entry.successfulRequests)
            row.failed = try add(row.failed, entry.failedRequests)
            totals[entry.provider] = row
        }
        let rows = totals.compactMap { id, t -> Row? in
            guard t.requests > 0, let provider = owners[id] else { return nil }
            return Row(omp: id, provider: provider, requests: t.requests, successful: t.successful, failed: t.failed)
        }.sorted { ($0.requests, $1.omp) > ($1.requests, $0.omp) }
        return OMPSnapshot(rows: rows, ignored: ignored, imported: Int(now.timeIntervalSince1970))
    }

    /// Reads a user-picked file: a regular file opened without following a final symlink, size-capped.
    /// Every failure is `invalidSnapshot`, so a bad file is never mistaken for a vault error.
    public static func read(_ url: URL, now: Date = Date()) throws -> OMPSnapshot {
        do { return try load(url, now: now) } catch { throw NokeyError.invalidSnapshot }
    }

    private static func load(_ url: URL, now: Date) throws -> OMPSnapshot {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw NokeyError.storage }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw NokeyError.storage }
        guard info.st_size > 0, info.st_size <= maxBytes else { throw NokeyError.tooLarge }
        guard var data = try file.read(upToCount: maxBytes + 1), data.count == info.st_size else {
            throw NokeyError.tooLarge
        }
        defer { data.resetBytes(in: 0..<data.count) }
        return try parse(data, now: now)
    }
}
