import AppKit
@testable import RunnerKit
@testable import RunnerUI
import RunnerWire
import SwiftUI

// What the app needs of the Mac.

/// Opens and closes the panel, visits every page, and measures each.
func measure() async throws {
    let model = model([Machine(route: .thisMac)])
    let item = StatusItem(model: model)
    try await Task.sleep(for: .seconds(1))
    addWidgets(model, varied: true)
    try await report("menu bar only")
    item.openPanel()
    try await report("panel open")
    model.closePanel()
    try await report("panel closed")
    for _ in 0..<10 {
        item.openPanel()
        try await Task.sleep(for: .seconds(0.3))
        model.closePanel()
        try await Task.sleep(for: .seconds(0.3))
    }
    try await report("panel closed 11 times, \(app.windows.count { $0 is PanelWindow }) of its windows left")
    let window = MainWindow(model: model)
    window.show()
    try await report("window open")
    for page in Page.allCases {
        model.go(Place(page))
        try await Task.sleep(for: .seconds(0.7))
    }
    try await report("every page seen")
}

/// Prints the memory and the share of one CPU core of the next seconds.
func report(_ what: String) async throws {
    try await Task.sleep(for: .seconds(2))
    let (cpu, start) = (cpuSeconds(), Date.now)
    try await Task.sleep(for: .seconds(8))
    let share = (cpuSeconds() - cpu) / Date.now.timeIntervalSince(start)
    print("\(what): \(megabytes()) MB, \((share * 10_000).rounded() / 100) % of a core")
}

/// What Activity Monitor calls the memory of the app.
func megabytes() -> Int {
    var info = task_vm_info_data_t()
    var size = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    _ = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &size) }
    }
    return Int(info.phys_footprint >> 20)
}

/// The seconds of CPU this process has used.
func cpuSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000 }
    return seconds(usage.ru_utime) + seconds(usage.ru_stime)
}

/// A window that counts as seen, also while the display sleeps.
final class SeenWindow: NSWindow {
    override var occlusionState: OcclusionState { .visible }
}

/// The clock of a job reaches ten minutes and needs room for one digit more.
func checkClock() async throws {
    let clock = NSHostingView(rootView: JobClock(start: .now.addingTimeInterval(-598)))
    let window = SeenWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 40), styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = clock
    window.orderFrontRegardless()
    let before = clock.fittingSize
    try await Task.sleep(for: .seconds(3))
    let after = clock.fittingSize
    window.orderOut(nil)
    guard after.width > before.width, after.height == before.height else { throw WrongSize(name: "clock", size: after) }
}

/// What the cup of coffee costs, first at rest and then with its steam.
func measureCoffee() async throws {
    let cup = CoffeeView(size: 13)
    let window = SeenWindow(contentRect: CGRect(origin: .zero, size: cup.intrinsicContentSize), styleMask: .borderless, backing: .buffered, defer: false)
    cup.isStill = true
    window.contentView = cup
    window.orderFrontRegardless()
    try await report("cup at rest")
    cup.isStill = false
    try await report("cup with steam")
}
