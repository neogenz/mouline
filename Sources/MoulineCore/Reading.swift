import Foundation

/// The state of the Mac since the previous reading. One line of the history: units are in the names, for whoever reads it in a year.
public struct Reading: Codable, Equatable, Sendable {
    public struct Program: Codable, Equatable, Sendable {
        public var name: String
        public var folder: String?
        public var cores: Double
        public var memoryGB: Double
    }

    /// A Claude Code conversation, an app or a command line tool, with everything it started.
    public struct Consumer: Codable, Equatable, Sendable {
        public var name: String
        /// The session id of a Claude Code conversation; nil for the others.
        public var conversation: String?
        public var folder: String?
        public var cores: Double
        public var memoryGB: Double
        public var programs: [Program]
    }

    public var date: Date
    /// Time covered, sleep excluded.
    public var seconds: Double
    public var bootDate: Date
    public var verdict: Verdict
    /// The scale of macOS: 0 normal, 1 moderate, 2 heavy, 3 and 4 critical.
    public var heatLevel: Int
    /// Real speed of the fast cores, and the one they can reach.
    public var speedGHz: Double?
    public var fullSpeedGHz: Double?
    public var totalCores: Int
    public var allowedCores: Int
    public var busyCores: Double
    public var loadAverage: Double
    /// What macOS allows the processor; the chip says 255 when there is no limit.
    public var powerLimitWatts: Double?
    public var chipCelsius: Double?
    public var fanRPM: Double?
    /// What macOS asks the fans for.
    public var fanTargetRPM: Double?
    /// The scale of macOS: 1 normal, 2 high, 4 critical.
    public var memoryPressure: Int
    public var memoryUsedGB: Double
    public var swapUsedGB: Double
    public var consumers: [Consumer]

    public var isPowerLimited: Bool { powerLimitWatts.map { $0 < 100 } ?? false }
}

/// Two decimals are enough, and keep the history readable.
func rounded(_ value: Double) -> Double { (value * 100).rounded() / 100 }

func gigabytes(_ bytes: Int64) -> Double { rounded(Double(bytes) / 1_073_741_824) }

/// Why the Mac is slow, worst cause first.
public enum Verdict: String, CaseIterable, Codable, Sendable {
    case stuckInSleepMode, hot, memoryFull, busy, normal

    public init(_ reading: Reading, isAwake: Bool = true) {
        self =
            // macOS always starts the fans before it limits the power, unless it is stuck in the mode it uses during sleep.
            // Checked against its own history on an M1 Max: 0 of 2,825 healthy readings, 10,503 of 10,600 once stuck.
            if isAwake, reading.fanTargetRPM == 0, reading.isPowerLimited { .stuckInSleepMode }
            // macOS often announces heat without slowing anything down: the measured speed decides. 85 % is a guess: check it on a Mac that is really hot.
            else if isAwake, reading.heatLevel >= 2, (reading.speedGHz ?? 0) < 0.85 * (reading.fullSpeedGHz ?? .infinity) { .hot }
            else if reading.memoryPressure >= 4 { .memoryFull }
            else if reading.busyCores >= 0.85 * Double(reading.allowedCores) || reading.loadAverage >= 2 * Double(reading.totalCores) { .busy }
            else { .normal }
    }
}
