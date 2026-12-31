import Darwin
import Foundation
import IOKit

/// What macOS tells anyone about the machine.
enum Machine {
    static let cores = Int(value("hw.logicalcpu", Int32(0)))
    static let slowCores = value("hw.nperflevels", Int32(1)) > 1 ? value("hw.perflevel1.logicalcpu", Int32(0)) : 0

    /// The highest speed of the fast cores in GHz, from the table macOS drives them with.
    static let fullSpeed: Double? = {
        var services: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleARMIODevice"), &services) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(services) }
        while case let service = IOIteratorNext(services), service != 0 {
            defer { IOObjectRelease(service) }
            guard let table = IORegistryEntryCreateCFProperty(service, "voltage-states5-sram" as CFString, nil, 0)?.takeRetainedValue() as? Data
            else { continue }
            let numbers = table.withUnsafeBytes { Array($0.bindMemory(to: UInt32.self)) }
            // Speeds and voltages alternate. The speeds are in Hz, or in kHz since the M4.
            guard let top = stride(from: 0, to: numbers.count, by: 2).map({ numbers[$0] }).max(), top > 0 else { return nil }
            return Double(top) / (top > 100_000_000 ? 1e9 : 1e6)
        }
        return nil
    }()

    static func value<T: BitwiseCopyable>(_ name: String, _ initial: T) -> T {
        var value = initial
        var size = MemoryLayout<T>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : initial
    }

    /// The cores macOS allows; it takes some away when the Mac heats up.
    static var allowedCores: Int {
        let mask = value("kern.sched_recommended_cores", UInt64(0))
        return mask == 0 ? cores : mask.nonzeroBitCount
    }

    /// False when macOS wakes the Mac for a moment during its sleep, screen off: Apple's own `IOPMIsADarkWake` reads this same bit.
    static var isAwake: Bool {
        let root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        defer { IOObjectRelease(root) }
        let abilities = IORegistryEntryCreateCFProperty(root, "System Capabilities" as CFString, nil, 0)?.takeRetainedValue() as? Int
        return abilities.map { $0 & 2 != 0 } ?? true
    }

    static var bootDate: Date {
        Date(timeIntervalSince1970: Double(value("kern.boottime", timeval()).tv_sec))
    }

    static var load: Double {
        var load = 0.0
        return getloadavg(&load, 1) == 1 ? load : 0
    }

    /// Same as "Memory Used" in Activity Monitor: apps, wired and compressed memory.
    static var memoryUsed: Int64 {
        var info = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(host, HOST_VM_INFO64, $0, &count) }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let pages = Int64(info.internal_page_count) - Int64(info.purgeable_count) + Int64(info.wire_count) + Int64(info.compressor_page_count)
        return pages * Int64(getpagesize())
    }

    /// Ticks of each core since the start: busy ones, and all.
    static func ticks() -> [(busy: UInt32, total: UInt32)] {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var size: mach_msg_type_number_t = 0
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &size) == KERN_SUCCESS, let info else { return [] }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(size) * vm_size_t(MemoryLayout<integer_t>.stride)) }
        return (0..<Int(count)).map { core in
            let states = (0..<Int(CPU_STATE_MAX)).map { UInt32(bitPattern: info[core * Int(CPU_STATE_MAX) + $0]) }
            let total = states.reduce(0, &+)
            return (total &- states[Int(CPU_STATE_IDLE)], total)
        }
    }

    /// How many cores were busy on average between two measures.
    static func busyCores(_ before: [(busy: UInt32, total: UInt32)], _ after: [(busy: UInt32, total: UInt32)]) -> Double {
        zip(before, after).reduce(0) { sum, pair in
            let total = pair.1.total &- pair.0.total
            return total == 0 ? sum : sum + Double(pair.1.busy &- pair.0.busy) / Double(total)
        }
    }
}
