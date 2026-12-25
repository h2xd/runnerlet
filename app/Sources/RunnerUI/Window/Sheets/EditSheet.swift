import SwiftUI

/// The top of every sheet: a picture, what it does, and what that means.
struct SheetHeader: View {
    var icon: Icon
    var title: String
    var detail: String?

    var body: some View {
        HStack(spacing: 12) {
            IconTile(icon: icon, size: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 14)
    }
}

/// A form that is as high as its rows, for a sheet.
struct SheetForm<Fields: View>: View {
    @ViewBuilder var fields: Fields

    var body: some View {
        Form { fields }.formStyle(.grouped).scrollDisabled(true).scrollContentBackground(.hidden).fixedSize(horizontal: false, vertical: true)
            // The form brings the same room around its rows as a page has.
            .padding(.horizontal, -20).padding(.vertical, -20)
    }
}

/// Another way than to delete something.
struct Instead {
    var title: String
    var act: () async throws -> Void
}

/// A sheet that changes something, with Cancel, Save and Delete.
struct EditSheet<Fields: View>: View {
    static var width: CGFloat { 560 }

    var icon: Icon
    var title: String
    var detail: String?
    var canSave: Bool
    var saveTitle = "Save"
    var save: () async throws -> Void
    var delete: (() async throws -> Void)?
    var deleteWord = "Delete"
    var deleteQuestion: String
    var deleteDetail: String?
    /// What the question offers instead, when it does less harm.
    var instead: Instead?
    @ViewBuilder var fields: Fields
    @Environment(\.dismiss) private var dismiss
    @State private var problem: Note?
    @State private var work: Task<Void, Never>?
    @State private var asksToDelete = false

    private var isWorking: Bool { work != nil }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(icon: icon, title: title, detail: detail)
            VStack(spacing: 14) {
                fields
                if let problem { ProblemBox(problem) }
            }
            .padding(.horizontal, 20).padding(.bottom, 18)
            Divider()
            HStack(spacing: 8) {
                if delete != nil { RiskyButton("\(deleteWord)…") { asksToDelete = true }.disabled(isWorking) }
                Spacer()
                if isWorking { ProgressView().controlSize(.small).padding(.trailing, 4) }
                Button("Cancel", role: .cancel) {
                    work?.cancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(saveTitle) { run(save) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!canSave || isWorking)
            }
            .controlSize(.large).padding(.horizontal, 20).padding(.vertical, 14)
        }
        .frame(width: Self.width)
        .buttonBorderShape(.capsule)
        .confirmationDialog(deleteQuestion, isPresented: $asksToDelete) {
            if let instead { Button(instead.title) { run(instead.act) } }
            if let delete { Button(deleteWord, role: .destructive) { run(delete) } }
        } message: {
            if let deleteDetail { Text(deleteDetail) }
        }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        work = Task {
            do {
                try await action()
                if !Task.isCancelled { dismiss() }
            } catch {
                problem = Note(error)
            }
            work = nil
        }
    }
}
