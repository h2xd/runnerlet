import RunnerWire

/// What there is to look at.
enum Scene: String, CaseIterable {
    case live, tour, many, calm, paused, picky, attention, broken, down, new, empty

    var about: String {
        switch self {
        case .live: "jobs start and end all the time, and an image is built"
        case .tour: "two jobs run and all is well, as in the pictures of the README"
        case .many: "24 small slots, most of them in use"
        case .calm: "all is well and no job runs"
        case .paused: "three jobs run, and two wait for the end of a pause, because they match its pattern"
        case .picky: "a job is not for this Mac, and another one waits behind it"
        case .attention: "all is well, but a token expires soon and a repository is public"
        case .broken: "no job can start, for every reason that can come together"
        case .down: "Apple’s container service does not answer"
        case .new: "set up, but no job came yet"
        case .empty: "nothing is set up"
        }
    }

    var limits: RunSettings {
        switch self {
        case .live: RunSettings(maxVms: 3, memory: "4g", pollSeconds: 5)
        case .many: RunSettings(maxVms: 24, memory: "512m", cpus: 1)
        case .picky: RunSettings(maxVms: 3, memory: "4g", jobPattern: "e2e|^release/")
        default: RunSettings(maxVms: 3, memory: "4g")
        }
    }
}
