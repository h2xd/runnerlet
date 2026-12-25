import Foundation

public enum ThisMac {
    /// For a report of a problem, such as "Apple M4, 16 GB, macOS 26.5".
    public static var summary: String {
        let process = ProcessInfo.processInfo, system = process.operatingSystemVersion
        return summary(chip: chip, memory: process.physicalMemory, system: (system.majorVersion, system.minorVersion, system.patchVersion))
    }

    static func summary(chip: String?, memory: UInt64, system: (major: Int, minor: Int, patch: Int)) -> String {
        let patch = system.patch == 0 ? "" : ".\(system.patch)"
        return [chip, "\(memory >> 30) GB", "macOS \(system.major).\(system.minor)\(patch)"].compactMap(\.self).joined(separator: ", ")
    }

    private static var chip: String? {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 1 else { return nil }
        var name = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0) == 0 else { return nil }
        return String(decoding: name.prefix { $0 != 0 }, as: UTF8.self)
    }
}
