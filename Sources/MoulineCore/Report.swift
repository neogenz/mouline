import Foundation

/// What a period cost and who computed, as text: for an AI agent, or for a person in a terminal.
public enum Report {
    /// `2026`, `2026-12`, `2026-12-31` or `2026-12-31T14:00`; one word is a whole period, two are its ends. Nothing: the last 24 hours.
    public static func period(_ words: [String], now: Date = .now) -> DateInterval? {
        guard let first = words.first else { return DateInterval(start: now - 86_400, end: now) }
        guard let from = moment(first), let to = words.count > 1 ? moment(words[1]) : from else { return nil }
        let end = min(words.count == 1 && from.duration == 0 ? now : to.end, now)
        return end > from.start ? DateInterval(start: from.start, end: end) : nil
    }

    private static func moment(_ text: String) -> DateInterval? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        for (pattern, length) in [("yyyy-MM-dd'T'HH:mm:ss", nil), ("yyyy-MM-dd'T'HH:mm", nil), ("yyyy-MM-dd", .day), ("yyyy-MM", .month), ("yyyy", .year)] as [(String, Calendar.Component?)] {
            format.dateFormat = pattern
            guard let date = format.date(from: text) else { continue }
            return length.flatMap { Calendar.current.dateInterval(of: $0, for: date) } ?? DateInterval(start: date, duration: 0)
        }
        return nil
    }

    public static func text(_ history: History, _ period: DateInterval) async -> String {
        let days = period.duration / 86_400
        let slot: (name: String, length: Calendar.Component) = days <= 2 ? ("Hour", .hour) : days <= 70 ? ("Day", .day) : ("Month", .month)
        let slots = await withTaskGroup(of: [Date: Totals].self) { group in
            for day in history.days(since: period.start, until: period.end) {
                group.addTask {
                    history.readings(of: day).filter { $0.date >= period.start && $0.date < period.end }.reduce(into: [:]) {
                        $0[Calendar.current.dateInterval(of: slot.length, for: $1.date)!.start, default: Totals()].add(Totals($1))
                    }
                }
            }
            return await group.reduce(into: [Date: Totals]()) { $0.merge($1) { $0.adding($1) } }
        }
        let all = slots.values.reduce(Totals()) { $0.adding($1) }
        guard all.seconds > 0 else { return "Nothing recorded from \(stamp(period.start)) to \(stamp(period.end)).\n" }

        let restarts = restarts(all.bootDates, since: period.start)
        var lines = [
            "# Mac activity from \(stamp(period.start)) to \(stamp(period.end))", "",
            "- Recorded: \(duration(all.seconds)) of \(duration(period.duration))\(holes(all.covered, period))",
            "- States: \(all.stateList)", "- Average: \(all.speed) GHz, \(all.busyCores) busy cores",
            "- Restarts: \(restarts.isEmpty ? "none" : restarts.map(stamp).joined(separator: ", "))", "",
            "## Who computed, in core-hours (one core busy for one hour) and share of all the computing", "",
        ]
        let shares = all.shares.values.sorted { $0.coreSeconds > $1.coreSeconds }
        for (index, share) in shares.prefix(15).enumerated() {
            let percent = Int((100 * share.coreSeconds / max(1, all.busyCoreSeconds)).rounded())
            lines.append(
                "\(index + 1). \(share.name): \(hours(share.coreSeconds)) (\(percent) %), up to \(number(share.peakMemoryGB)) GB, seen from \(stamp(share.first)) to \(stamp(share.last))"
            )
            if let conversation = share.conversation { lines.append("   Claude Code conversation \(conversation), opened in \(share.folder ?? "?")") }
            lines += share.programs.sorted { $0.value > $1.value }.prefix(6).filter { $0.value >= 0.01 * share.coreSeconds }.map { "   - \($0.key): \(hours($0.value))" }
        }
        if shares.count > 15 { lines.append("And \(shares.count - 15) others: \(hours(shares.dropFirst(15).reduce(0) { $0 + $1.coreSeconds }))") }
        lines += [
            "", "## By \(slot.name.lowercased())", "", "| \(slot.name) | Recorded | GHz | Busy cores | States | Top three, in core-hours |", "|---|---|---|---|---|---|",
        ]
        lines += slots.sorted { $0.key < $1.key }.map { start, totals in
            let top = totals.shares.values.sorted { $0.coreSeconds > $1.coreSeconds }.prefix(3).map { "\($0.name) \(hours($0.coreSeconds))" }
            return
                "| \(stamp(start)) | \(duration(totals.seconds)) | \(totals.speed) | \(totals.busyCores) | \(totals.stateList) | \(top.joined(separator: "; ")) |"
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func holes(_ covered: [DateInterval], _ period: DateInterval) -> String {
        var holes: [DateInterval] = []
        var end = period.start
        for interval in covered.sorted(by: { $0.start < $1.start }) + [DateInterval(start: period.end, duration: 0)] {
            if interval.start.timeIntervalSince(end) > Totals.joint { holes.append(DateInterval(start: end, end: interval.start)) }
            end = max(end, interval.end)
        }
        guard !holes.isEmpty else { return "" }
        let longest = holes.sorted { $0.duration > $1.duration }.prefix(5).map { "\(stamp($0.start)) to \(stamp($0.end))" }
        return "\n- Not recorded (Mac asleep or off, or Mouline closed): \(longest.joined(separator: "; "))"
            + (holes.count > 5 ? "; and \(holes.count - 5) shorter holes" : "")
    }

    fileprivate static func number(_ value: Double) -> String { String(format: "%.1f", value) }
    private static func hours(_ coreSeconds: Double) -> String { String(format: "%.2f", coreSeconds / 3600) }
    fileprivate static func duration(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes < 60 ? "\(minutes) min" : "\(minutes / 60) h \(minutes % 60) min"
    }
    private static func stamp(_ date: Date) -> String {
        date.formatted(Date.VerbatimFormatStyle(
            format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
            timeZone: .current, calendar: .current))
    }
}

/// Sums over some readings.
private struct Totals: Sendable {
    struct Share: Sendable {
        var name: String
        var conversation: String?
        var folder: String?
        var coreSeconds: Double
        var peakMemoryGB: Double
        var first: Date
        var last: Date
        var programs: [String: Double]

        static func sum(_ old: Share, _ new: Share) -> Share {
            var sum = new.last > old.last ? new : old
            sum.coreSeconds = old.coreSeconds + new.coreSeconds
            sum.peakMemoryGB = max(old.peakMemoryGB, new.peakMemoryGB)
            sum.first = min(old.first, new.first)
            sum.programs = old.programs.merging(new.programs, uniquingKeysWith: +)
            return sum
        }
    }

    /// Two readings are normally a minute apart.
    static let joint: TimeInterval = 120

    var seconds = 0.0
    var covered: [DateInterval] = []
    var busyCoreSeconds = 0.0
    var speedSum = 0.0
    var speedSeconds = 0.0
    var states: [Verdict: Double] = [:]
    var bootDates: Set<Date> = []
    /// By conversation, since its name can change; by name for the others.
    var shares: [String: Share] = [:]

    init() {}

    init(_ reading: Reading) {
        seconds = reading.seconds
        covered = [DateInterval(start: reading.date - reading.seconds, end: reading.date)]
        busyCoreSeconds = reading.busyCores * reading.seconds
        if let speed = reading.speedGHz { (speedSum, speedSeconds) = (speed * reading.seconds, reading.seconds) }
        states = [reading.verdict: reading.seconds]
        bootDates = [reading.bootDate]
        for consumer in reading.consumers {
            let programs = consumer.programs.map { program in
                (program.folder.map { "\(program.name) in \($0)" } ?? program.name, program.cores * reading.seconds)
            }
            let share = Share(
                name: consumer.name, conversation: consumer.conversation, folder: consumer.folder, coreSeconds: consumer.cores * reading.seconds,
                peakMemoryGB: consumer.memoryGB, first: reading.date, last: reading.date, programs: Dictionary(programs, uniquingKeysWith: +))
            // Two tools can share a name in two folders, and a conversation can change its name within the minute.
            shares.merge([consumer.conversation ?? consumer.name: share], uniquingKeysWith: Share.sum)
        }
    }

    mutating func add(_ other: Totals) {
        seconds += other.seconds
        for interval in other.covered {
            if let last = covered.last, abs(interval.start.timeIntervalSince(last.end)) < Self.joint {
                covered[covered.count - 1].end = max(last.end, interval.end)
            } else {
                covered.append(interval)
            }
        }
        busyCoreSeconds += other.busyCoreSeconds
        speedSum += other.speedSum
        speedSeconds += other.speedSeconds
        states.merge(other.states, uniquingKeysWith: +)
        bootDates.formUnion(other.bootDates)
        shares.merge(other.shares, uniquingKeysWith: Share.sum)
    }

    func adding(_ other: Totals) -> Totals {
        var sum = self
        sum.add(other)
        return sum
    }

    var speed: String { speedSeconds > 0 ? Report.number(speedSum / speedSeconds) : "?" }
    var busyCores: String { Report.number(busyCoreSeconds / max(1, seconds)) }
    var stateList: String { states.sorted { ($0.value, $1.key.rawValue) > ($1.value, $0.key.rawValue) }.map { "\($0.key.rawValue) \(Report.duration($0.value))" }.joined(separator: ", ") }
}
