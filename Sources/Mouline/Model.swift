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
    private var live: Reading?

    private nonisolated static let day: TimeInterval = 86_400

    init(history: History) {
        self.history = history
    }

    var current: Reading? { [readings.last, live].compactMap { $0 }.max { $0.date < $1.date } }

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
            live = reading
            try? await Task.sleep(for: .seconds(5))
        }
    }
}
