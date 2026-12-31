import Darwin
import Foundation
import Sensors

/// Takes readings; each one covers the time since the previous one.
public actor Reader {
    private var start: (instant: SuspendingClock.Instant, ticks: [(busy: UInt32, total: UInt32)])?
    private var look: (instant: SuspendingClock.Instant, table: ProcessTable)?
    private var shares: ProcessTable.Shares = [:]

    public init() {}

    /// Notes who computed since the last look. Look often between two readings: a command that has ended has no name left.
    public func lookAround() {
        let table = ProcessTable.current(after: look?.table), instant = SuspendingClock.now
        if let look {
            let new = table.shares(
                since: look.table, seconds: max(0.1, (instant - look.instant) / .seconds(1)), conversations: conversations(in: table))
            // Computing adds up, memory is what is held now.
            shares = shares.mapValues { $0.mapValues { ($0.time, 0) } }
            for (owner, programs) in new { shares[owner, default: [:]].merge(programs) { ($0.time + $1.time, $1.memory) } }
        }
        look = (instant, table)
    }

    public func read() async throws -> Reading {
        // Without this, a cancelled loop of readings would spin: its pauses return at once.
        try Task.checkCancellation()
        if start == nil {
            lookAround()
            start = (.now, Machine.ticks())
            try await Task.sleep(for: .seconds(3))
        }
        lookAround()
        let before = start!, now = (instant: SuspendingClock.now, ticks: Machine.ticks())
        let seconds = max(0.1, (now.instant - before.instant) / .seconds(1))
        let busyCores = Machine.busyCores(before.ticks, now.ticks)
        let consumers = ProcessTable.consumers(shares, seconds: seconds, busyCores: busyCores)
        (start, shares) = (now, [:])
        var reading = Reading(
            date: Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded()), seconds: rounded(seconds),
            bootDate: Machine.bootDate, verdict: .normal, heatLevel: Int(heat_level()),
            speedGHz: known(fast_core_speed(Machine.slowCores)), fullSpeedGHz: Machine.fullSpeed.map(rounded),
            totalCores: Machine.cores, allowedCores: Machine.allowedCores, busyCores: rounded(busyCores),
            loadAverage: rounded(Machine.load), powerLimitWatts: sensor("xPPT"), chipCelsius: sensor("TCMz"),
            fanRPM: ["F0Ac", "F1Ac"].compactMap(sensor).max(), fanTargetRPM: ["F0Tg", "F1Tg"].compactMap(sensor).max(),
            memoryPressure: Int(Machine.value("kern.memorystatus_vm_pressure_level", Int32(1))), memoryUsedGB: gigabytes(Machine.memoryUsed),
            swapUsedGB: gigabytes(Int64(Machine.value("vm.swapusage", xsw_usage()).xsu_used)),
            consumers: consumers.filter { ProcessTable.isWorthNaming(cores: $0.cores, memoryGB: $0.memoryGB) })
        reading.verdict = Verdict(reading, isAwake: Machine.isAwake)
        return reading
    }

    private func sensor(_ name: String) -> Double? { known(sensor_value(name)) }

    private func known(_ value: Double) -> Double? { value.isFinite ? rounded(value) : nil }
}
