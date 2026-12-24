import Darwin
import Foundation

struct AppUsage: Identifiable {
    /// The app bundle or executable, which also identifies its icon.
    let path: String
    let name: String
    /// Percent of one core, as in Activity Monitor, so it can exceed 100.
    let cpuPercent: Double
    let memoryBytes: UInt64
    /// Average CPU power. Nil on Macs that do not report energy per process.
    let watts: Double?

    var id: String { path }
}

/// Totals CPU and memory per app, counting helper processes with the app that
/// contains them. Without admin rights macOS only reports the user's own processes.
final class ProcessMonitor {
    private struct Previous {
        let startTime: UInt64
        let cpuTime: UInt64
        let energy: UInt64
    }

    private static let secondsPerTick: Double = {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        return Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000
    }()

    private var previous: [pid_t: Previous] = [:]
    private var previousTime: UInt64?
    private var paths: [pid_t: (startTime: UInt64, path: String)] = [:]

    /// Forgets the baseline, so the next reading does not average over the time
    /// nobody was looking.
    func reset() {
        previous = [:]
        previousTime = nil
        paths = [:]
    }

    /// Returns nil for the first reading after a reset, which only sets the baseline.
    func sample() -> [AppUsage]? {
        // rusage CPU times use the same units as mach_absolute_time.
        let now = mach_absolute_time()
        var current: [pid_t: Previous] = [:]
        var currentPaths: [pid_t: (startTime: UInt64, path: String)] = [:]
        var totals: [String: (cpu: UInt64, memory: UInt64, energy: UInt64)] = [:]

        for pid in allProcessIDs() {
            guard let usage = resourceUsage(of: pid) else {
                continue
            }

            let startTime = usage.ri_proc_start_abstime
            let cpuTime = usage.ri_user_time + usage.ri_system_time
            current[pid] = Previous(startTime: startTime, cpuTime: cpuTime, energy: usage.ri_energy_nj)

            let path: String
            if let known = paths[pid], known.startTime == startTime {
                path = known.path
            } else if let found = Self.executablePath(of: pid) {
                path = Self.owningApp(ofExecutable: found)
            } else {
                continue
            }
            currentPaths[pid] = (startTime, path)

            // Process IDs are reused, so the start time has to match too.
            var cpuDelta: UInt64 = 0
            var energyDelta: UInt64 = 0
            if let old = previous[pid], old.startTime == startTime {
                cpuDelta = cpuTime >= old.cpuTime ? cpuTime - old.cpuTime : 0
                energyDelta = usage.ri_energy_nj >= old.energy ? usage.ri_energy_nj - old.energy : 0
            }

            let total = totals[path] ?? (0, 0, 0)
            totals[path] = (total.cpu + cpuDelta, total.memory + usage.ri_phys_footprint, total.energy + energyDelta)
        }

        let baseline = previousTime
        previous = current
        previousTime = now
        paths = currentPaths

        guard let baseline, now > baseline else {
            return nil
        }

        let elapsed = Double(now - baseline)
        let seconds = elapsed * Self.secondsPerTick
        let reportsEnergy = totals.values.contains { $0.energy > 0 }
        return totals.map { path, total in
            AppUsage(
                path: path,
                name: Self.displayName(for: path),
                cpuPercent: Double(total.cpu) / elapsed * 100,
                memoryBytes: total.memory,
                watts: reportsEnergy ? Double(total.energy) / 1_000_000_000 / seconds : nil
            )
        }
    }

    private func allProcessIDs() -> [pid_t] {
        let expected = proc_listallpids(nil, 0)
        guard expected > 0 else {
            return []
        }

        // Room for processes that start between the two calls.
        var pids = [pid_t](repeating: 0, count: Int(expected) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        return pids.prefix(max(0, Int(count))).filter { $0 > 0 }
    }

    private func resourceUsage(of pid: pid_t) -> rusage_info_v6? {
        var info = rusage_info_v6()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V6, $0)
            }
        }
        return result == 0 ? info : nil
    }

    private static func executablePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
    }

    /// The outermost app bundle, so "Claude Helper.app" inside "Claude.app"
    /// counts as Claude. Falls back to the executable itself.
    static func owningApp(ofExecutable path: String) -> String {
        guard let range = path.range(of: ".app/") else {
            return path
        }
        return String(path[..<range.lowerBound]) + ".app"
    }

    static func displayName(for path: String) -> String {
        let name = (path as NSString).lastPathComponent
        if name.hasSuffix(".app") {
            return String(name.dropLast(4))
        }
        return name.hasPrefix("com.apple.WebKit.WebContent") ? "Web pages (WebKit)" : name
    }
}
