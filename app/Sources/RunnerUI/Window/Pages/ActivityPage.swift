import RunnerKit
import RunnerWire
import SwiftUI

/// What the runner did, by day.
struct ActivityPage: View {
    let link: MachineLink
    /// Nil shows them all.
    @State private var group: EventGroup?
    @State private var older: [EventsPage.Event] = []
    @State private var hasMore = false

    private var emptyWords: String {
        switch group {
        case nil: "What the runner does shows up here."
        case .jobs: "A line shows up here when a job starts or ends."
        case .images: "Builds of the runner images show up here."
        case .setup: "Changes of repositories, tokens and settings show up here."
        case .runner: "A line shows up here when the runner starts or stops."
        }
    }

    var body: some View {
        CardPage {
            Picker("Kind", selection: $group) {
                Text("All").tag(EventGroup?.none)
                ForEach(EventGroup.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(Optional($0)) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            FromRunner(link: link, call: .events(EventQuery(group: group)), topics: [.events]) { page in
                let all = page.events + older.filter { event in !page.events.contains { $0.id == event.id } }
                let events = all.withoutOldStarts
                VStack(spacing: 26) {
                    if events.isEmpty {
                        EmptyPage(title: "Nothing happened yet", detail: emptyWords) {
                            IconTile(icon: .clock, size: 56)
                        } actions: {
                            if group != nil { Button("Show Everything") { group = nil } }
                        }
                        .frame(minHeight: 340)
                    }
                    ForEach(days(events), id: \.0) { day, events in
                        Titled(day) {
                            Rows(indent: 32) { ForEach(events, content: row) }
                        }
                    }
                    if older.isEmpty ? page.more : hasMore, let last = all.last {
                        ActionButton(title: "Show Older") {
                            let asked = group
                            do {
                                let page = try await link.ask(.events(EventQuery(group: asked, after: last.id)))
                                // The user may look at others by now.
                                if group == asked { (older, hasMore) = (all + page.events, page.more) }
                            } catch RequestError.refused {
                                // The last one is no longer in the list, so it starts over.
                                older = []
                            }
                            return nil
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .onChange(of: group) { older = [] }
    }

    private func row(_ event: EventsPage.Event) -> some View {
        HStack(spacing: 12) {
            EventSign(event: event).frame(width: 20)
            Text(event.sentence).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Spacer(minLength: 16)
            Text(Format.time(event.at)).foregroundStyle(.secondary).monospacedDigit()
        }
        .rowRoom(8)
    }

    private func days(_ events: [EventsPage.Event]) -> [(String, [EventsPage.Event])] {
        let calendar = Calendar.current
        return Dictionary(grouping: events) { calendar.startOfDay(for: $0.at) }.sorted { $0.key > $1.key }.map { day, events in
            let title = calendar.isDateInToday(day) ? "Today" : calendar.isDateInYesterday(day) ? "Yesterday"
                : day.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Format.locale))
            return (title, events)
        }
    }
}

/// How a job went, or what the line is about.
private struct EventSign: View {
    let event: EventsPage.Event

    var body: some View {
        if let result = event.jobResult, result != .running {
            ResultIcon(result: result).font(.system(size: 15))
        } else {
            Image(systemName: icon.symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(color).accessibilityHidden(true)
        }
    }

    private var icon: Icon {
        switch event.kind {
        case .vm: .job
        case .imageUpdated: .images
        case .vmFailed, .buildFailed: .warning
        case .setup: .gear
        case .token: .key
        case .lifecycle: .power
        }
    }

    private var color: Color {
        switch event.kind {
        case .vm, .imageUpdated: .running
        case .vmFailed, .buildFailed: .failed
        case .setup, .token, .lifecycle: .secondary
        }
    }
}
