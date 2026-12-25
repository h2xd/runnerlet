import Foundation

/// What a job says about its image, read from its labels.
///
/// The label of the repository, like "mac-mini", asks for the image of the
/// repository, and "mac-mini-node" for the image "node". The name is a part
/// of the label and not a second one, because GitHub gives a job to any
/// runner that has at least its labels: a job for "mac-mini" could take the
/// VM that was made for "mac-mini" and "node".
struct ImageRequest: Equatable {
    /// The labels that the runner of the job has to answer to.
    var labels: [String] = []
    /// Nil for the image of the repository.
    var imageName: String?

    /// Nil for a job that is not for this Mac.
    init?(_ jobLabels: [String], repoLabel: String) {
        for label in jobLabels {
            guard let start = label.range(of: repoLabel, options: [.caseInsensitive, .anchored]) else { continue }
            let rest = label[start.upperBound...]
            if rest.isEmpty {
                labels.append(label)
            } else if rest.count > 1, rest.first == "-" {
                labels.append(label)
                imageName = imageName ?? rest.dropFirst().lowercased()
            }
        }
        if labels.isEmpty { return nil }
    }

    func image(from images: [ImageRow], of repo: RepoRow) -> ImageRow? {
        images.first { imageName == nil ? $0.id == repo.imageID : $0.name == imageName }
    }
}
