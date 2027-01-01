import Foundation
import Observation
import MoulineCore

@MainActor @Observable
final class Model {
    let history: History
    /// One reading per minute over the last 24 hours.
    private(set) var readings: [Reading] = []
    /// The reading shown by the panel: the hovered one, else the latest.
    var hovered: Reading?
    private(set) var failure: String?
    /// The readings of the open panel over the shortest period, never saved.
    private var live: [Reading] = []

    /// The periods of the curves, in seconds.
    static let periods: [TimeInterval] = [300, 1800, 3600, 21_600, 43_200, 86_400]

    private nonisolated static let day: TimeInterval = 86_400

    init(history: History) {
        self.history = history
    }

    var current: Reading? { [readings.last, live.last].compactMap { $0 }.max { $0.date < $1.date } }

    /// What the curves show. The live readings only fit in the shortest period: in the others, they would pile up at the end.
    func readings(over period: TimeInterval) -> ArraySlice<Reading> {
        recent(period > Self.periods[0] ? readings : merge(readings, live), over: period)
    }

    func load() async {
        let history = history
        readings = await Task.detached { history.readings(since: .now - Self.day) }.value
    }

    /// Saves one reading per minute, as long as the app is open.
    func record() async {
        await load()
        history.writeGuide(command: Bundle.main.executablePath ?? CommandLine.arguments[0])
        // Without this, macOS spaces out the readings of an app that has no window.
        let activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "One reading per minute")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let reader = Reader(), history = history
        while let reading = try? await reader.read() {
            readings.removeAll { $0.date < reading.date - Self.day }
            readings.append(reading)
            do {
                try await Task.detached { try history.append(reading) }.value
                failure = nil
            } catch {
                failure = error.localizedDescription
            }
            for _ in 1..<6 {
                try? await Task.sleep(for: .seconds(10))
                await reader.lookAround()
            }
            try? await Task.sleep(for: .seconds(10))
        }
    }

    /// Refreshes the figures every 5 seconds, as long as the panel is open.
    func watch() async {
        hovered = nil
        let reader = Reader()
        while let reading = try? await reader.read() {
            live.removeAll { $0.date < reading.date - Self.periods[0] }
            live.append(reading)
            try? await Task.sleep(for: .seconds(5))
        }
    }
}
