import RunnerKit
import RunnerWire
import SwiftUI

/// The part of a Mac that says what it is doing right now.
struct MachineState: Equatable {
    var words: String
    var symbol: String
    var color: Color
    var isBusy = false

    init(_ link: MachineLink, engine: EngineService) {
        guard let now = link.snapshot, link.isOnline else {
            self = switch link.status {
            case .offline(let failure):
                { MachineState($0.title, $0.symbol, .secondary) }(Outage(failure, of: link, engine: engine))
            default: MachineState("Connecting…", "network", .secondary)
            }
            return
        }
        self = switch now.activity {
        case .stopping(let busy): MachineState(busy == 0 ? "Stopping" : "Stopping after \(Format.jobs(busy))", "hourglass", .attention, isBusy: busy > 0)
        case .working(let busy): MachineState("\(Format.jobs(busy)) running", "play.fill", .running, isBusy: true)
        case .building: MachineState("Building a runner image", "hammer.fill", .running, isBusy: true)
        case .paused: MachineState(now.pause?.state() ?? "Paused", "pause.fill", .attention)
        case .needs(let need): MachineState(need.title, "exclamationmark", .attention)
        case .blocked: MachineState("Cannot start jobs", "exclamationmark", .attention)
        case .resting: MachineState(now.isNew ? "Ready for the first job" : "No job running", "cup.and.saucer.fill", .passed)
        }
    }

    private init(_ words: String, _ symbol: String, _ color: Color, isBusy: Bool = false) {
        (self.words, self.symbol, self.color, self.isBusy) = (words, symbol, color, isBusy)
    }

}
