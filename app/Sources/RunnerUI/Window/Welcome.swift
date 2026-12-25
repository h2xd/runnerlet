import RunnerKit
import SwiftUI

/// The first thing a new user sees: run jobs here, or watch another Mac.
struct Welcome: View {
    let model: AppModel
    @State private var isAdding = false
    @State private var asksToStartFresh = false

    var body: some View {
        let engine = model.engine
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 8) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 88, height: 88).accessibilityHidden(true)
                    Text("Welcome to Runnerlet").font(.largeTitle.weight(.semibold))
                    Text(engine.work == nil ? "What should this Mac do?" : "\(engine.title) \(model.engineDetail)").font(.title3).foregroundStyle(.secondary)
                }
                GlassEffectContainer(spacing: 10) {
                    VStack(spacing: 10) {
                        here.disabled(engine.work != nil)
                        Choice(icon: .watch, title: "Watch another Mac", detail: "See the jobs and the usage of a Mac that runs Runnerlet, over SSH.") { isAdding = true }
                    }
                }
                if let problem = engine.problem { NoteRow(note: Note(text: problem.sentence, isProblem: true)) { OpenLogButton() } }
                if model.showsTool { MissingToolCard(model: model) }
            }
            .frame(maxWidth: 520)
            .padding(32)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .sheet(isPresented: $isAdding) { MacSheet(model: model) }
        .asksToStartFresh($asksToStartFresh, model: model)
    }

    @ViewBuilder private var here: some View {
        let work = model.engine.work
        switch model.engine.state {
        case .absent:
            Choice(icon: .mac, title: "Run jobs on this Mac", detail: "GitHub Actions jobs run here, each in its own small VM.", isWorking: work != nil) {
                Task { await model.runJobsHere() }
            }
        case .older(let install):
            Choice(icon: .prompt, title: "Start fresh", detail: "Add your token and repositories yourself, step by step.", isWorking: work == .clearing) {
                asksToStartFresh = true
            }
            Choice(icon: .install, title: "Move over from the older version", detail: "Its repositories, tokens, settings and history come along.", isWorking: work == .moving) {
                Task { await model.moveOver(from: install) }
            }
        case .off:
            Choice(icon: .power, title: "Start the runner on this Mac", detail: "It is off. Its repositories, settings and history are still here.", isWorking: work != nil) {
                Task { await model.startAgain() }
            }
        case .on:
            Choice(icon: .mac, title: "Show this Mac", detail: "Its runner works, the app just does not show it at the moment.") { model.showThisMac() }
        }
    }
}

private struct Choice: View {
    var icon: Icon
    var title: String
    var detail: String
    var isWorking = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                if isWorking { ProgressView().controlSize(.small).frame(width: 40, height: 40) } else { IconTile(icon: icon, size: 40) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text(detail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(16)
            .contentShape(.rect(cornerRadius: 20))
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20, style: .continuous))
    }
}
