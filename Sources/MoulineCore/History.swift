import Foundation

/// One file per day, one JSON line per reading, kept for good.
public struct History: Sendable {
    public let folder: URL

    public init(folder: URL = .applicationSupportDirectory.appending(path: "Mouline")) {
        self.folder = folder
    }

    public func append(_ reading: Reading) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let newLine = Data("\n".utf8), line = try Self.encoder().encode(reading) + newLine
        let path = file(for: reading.date).path
        let isNewDay = !FileManager.default.fileExists(atPath: path)
        let descriptor = open(path, O_RDWR | O_APPEND | O_CREAT, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        let size = try handle.seekToEnd()
        if size > 0 { try handle.seek(toOffset: size - 1) }
        // A line cut short by a crash must not spoil this one.
        let isCut = try size > 0 && handle.read(upToCount: 1) != newLine
        try handle.write(contentsOf: isCut ? newLine + line : line)
        if isNewDay { compressOldDays(before: reading.date) }
    }

    public static func encoder(isPretty: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        // Local time with its offset, like the names of the files.
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var value = encoder.singleValueContainer()
            try value.encode(date.formatted(Date.ISO8601FormatStyle(timeZoneSeparator: .colon, timeZone: .current)))
        }
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        if isPretty { encoder.outputFormatting.insert(.prettyPrinted) }
        return encoder
    }

    public func readings(since start: Date, until end: Date = .now) -> [Reading] {
        days(since: start, until: end).flatMap(readings(of:)).filter { $0.date >= start && $0.date <= end }
    }

    /// The files of a period, and of one more day on each side: after a trip, they keep the dates of the other time zone.
    func days(since start: Date, until end: Date) -> [URL] {
        let first = file(for: start - 86_400).lastPathComponent, last = file(for: end + 86_400).lastPathComponent
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return Set(names.filter { $0.wholeMatch(of: /\d{4}-\d\d-\d\d\.jsonl(\.gz)?/) != nil }.map { $0.replacing(".gz", with: "") })
            .filter { $0 >= first && $0 <= last }.sorted().map { folder.appending(path: $0) }
    }

    func readings(of day: URL) -> [Reading] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let text = (try? Data(contentsOf: day)) ?? (try? output(of: "/usr/bin/gzip", "-dc", day.path + ".gz")) ?? Data()
        let lines = text.split(separator: UInt8(ascii: "\n")), readings = lines.compactMap { try? decoder.decode(Reading.self, from: $0) }
        // If a field is renamed one day, the years before must not vanish without a word.
        if readings.count < lines.count {
            FileHandle.standardError.write(Data("\(day.lastPathComponent): \(lines.count - readings.count) of \(lines.count) lines could not be read.\n".utf8))
        }
        return readings
    }

    /// Makes old days about ten times smaller. Not the last three: travelling can bring yesterday's date back.
    private func compressOldDays(before now: Date) {
        let limit = file(for: now - 3 * 86_400).lastPathComponent
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        where name.wholeMatch(of: /\d{4}-\d\d-\d\d\.jsonl/) != nil && name < limit {
            // `-f`: a power cut during an earlier try may have left half a compressed file next to the whole one.
            _ = try? output(of: "/usr/bin/gzip", "-f", folder.appending(path: name).path)
        }
    }

    /// Explains the files, next to them, to whoever opens the folder.
    public func writeGuide(command: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Guide.text(command: command).write(to: folder.appending(path: "README.md"), atomically: true, encoding: .utf8)
    }

    private func file(for date: Date) -> URL {
        folder.appending(path: date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day()) + ".jsonl")
    }
}

/// A point of the curves: the average of a few minutes.
public struct Point: Equatable, Sendable {
    public let date: Date
    public let speedGHz: Double?
    public let busyCores: Double
    /// Changes after each hole, so that two periods without readings in between are not joined.
    public let segment: Int
}

public func points(_ readings: [Reading], every step: TimeInterval = 300) -> [Point] {
    let groups = Dictionary(grouping: readings) { ($0.date.timeIntervalSince1970 / step).rounded(.down) }
    var segment = 0
    var last: Double?
    return groups.sorted { $0.key < $1.key }.map { slot, group in
        if let last, slot - last > 2 { segment += 1 }
        last = slot
        let speeds = group.compactMap(\.speedGHz)
        return Point(
            date: Date(timeIntervalSince1970: (slot + 0.5) * step),
            speedGHz: speeds.isEmpty ? nil : speeds.reduce(0, +) / Double(speeds.count),
            busyCores: group.map(\.busyCores).reduce(0, +) / Double(group.count), segment: segment)
    }
}

/// The restarts after `start`, from the start dates seen in readings. macOS moves that date by a few seconds on its own: this is not a restart.
public func restarts(_ bootDates: some Sequence<Date>, since start: Date) -> [Date] {
    bootDates.sorted().reduce(into: []) { dates, date in
        if date > start, date.timeIntervalSince(dates.last ?? .distantPast) > 60 { dates.append(date) }
    }
}
