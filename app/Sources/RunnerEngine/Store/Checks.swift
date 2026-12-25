import CryptoKit
import Foundation
import RunnerWire

/// A value from the user that the engine does not take. The sentence is for
/// them.
struct Invalid: Error, Equatable {
    var sentence: String
    init(_ sentence: String) { self.sentence = sentence }
}

private func require(_ holds: Bool, _ sentence: @autoclosure () -> String) throws(Invalid) {
    guard holds else { throw Invalid(sentence()) }
}

extension String {
    fileprivate func matches(_ pattern: Regex<Substring>) -> Bool { wholeMatch(of: pattern) != nil }
    fileprivate var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

/// A `JobPattern` as it is stored. An empty text is fine, and means all jobs.
private func pattern(_ text: String) throws(Invalid) -> String {
    let text = text.trimmed
    if text.isEmpty { return text }
    do throws(JobPattern.Flaw) { _ = try JobPattern.checked(text) } catch { throw Invalid(error.sentence) }
    return text
}

// Each `checked()` returns the value as it is stored.

extension RepoSettings {
    static let drainMinutesAllowed = 1...360

    func checked() throws(Invalid) -> RepoSettings {
        var repo = self
        (repo.owner, repo.name, repo.label) = (owner.trimmed, name.trimmed, label.trimmed)
        let githubName = /[A-Za-z0-9_.-]{1,100}/
        try require(repo.owner.matches(githubName), "The owner must be a GitHub user or organisation: letters, digits, - _ and . only.")
        try require(repo.name.matches(githubName), "The repo name may have letters, digits, - _ and . only.")
        try require(repo.label.matches(/[A-Za-z0-9_.-]{1,64}/), "The label may have letters, digits, - _ and . only, at most 64 characters.")
        let allowed = Self.drainMinutesAllowed
        try require(allowed.contains(drainMinutes), "The wait must be from \(allowed.lowerBound) to \(allowed.upperBound) minutes.")
        return repo
    }
}

extension ImageRecipe {
    static let maxPackages = 40

    /// Also guards the build, where these values end up in a shell command.
    func checked() throws(Invalid) -> ImageRecipe {
        var recipe = self
        (recipe.name, recipe.baseImage, recipe.runnerVersion) = (name.trimmed.lowercased(), baseImage.trimmed, runnerVersion.trimmed)
        if recipe.runnerVersion.hasPrefix("v") { recipe.runnerVersion.removeFirst() }

        try require(
            recipe.name.matches(/[a-z0-9][a-z0-9._-]{0,31}/),
            "The name may have small letters, digits, - _ and . only, at most 32 characters.")
        // An optional registry with a port, path parts in small letters, then
        // an optional tag and digest.
        let reference = #/
            [a-z0-9]+ (?: [._-] [a-z0-9]+ )* (?: : [0-9]{1,5} )?
            (?: / [a-z0-9]+ (?: (?: [._] | __ | -+ ) [a-z0-9]+ )* )*
            (?: : [A-Za-z0-9_] [A-Za-z0-9_.-]{0,127} )?
            (?: @sha256: [a-f0-9]{64} )?
            /#
        try require(
            recipe.baseImage.utf8.count <= 255 && recipe.baseImage.matches(reference),
            "The base image must look like ubuntu:24.04 or ghcr.io/owner/image:tag.")
        try require(
            recipe.runnerVersion.isEmpty || recipe.runnerVersion.matches(/[0-9]+\.[0-9]+\.[0-9]+/),
            "The runner version must look like 2.338.2, or be empty for the newest.")
        try require(extraPackages.count <= Self.maxPackages, "An image can have at most \(Self.maxPackages) more packages.")
        for package in extraPackages {
            try require(package.matches(/[a-z0-9][a-z0-9+.-]{0,99}/), "“\(package.prefix(40))” is not the name of an apt package.")
        }
        return recipe
    }
}

extension RunSettings {
    func checked() throws(Invalid) -> RunSettings {
        try require(Self.jobsAtOnce.contains(maxVms), "The number of jobs at once must be from 1 to \(Self.jobsAtOnce.upperBound).")
        try require(memory.matches(/(?:0|[1-9][0-9]{0,14})[kmgKMG]?/), "The RAM must look like 3g or 3584m.")
        try require(memoryMB >= Self.leastMemoryMB, "A job needs at least \(Self.leastMemoryMB) MB of RAM.")
        try require((1...64).contains(cpus), "The number of CPUs must be from 1 to 64.")
        try require((5...3600).contains(pollSeconds), "The time between two looks at GitHub must be from 5 to 3600 seconds.")
        var run = self
        run.jobPattern = try pattern(jobPattern)
        // Without a pattern there is nothing to turn around.
        if run.jobPattern.isEmpty { run.leavesMatches = false }
        return run
    }
}

extension PauseRule {
    func checked() throws(Invalid) -> PauseRule {
        var rule = self
        rule.pattern = try RunnerEngine.pattern(pattern)
        let minutes = 0..<PauseHours.minutesOfADay
        try require(minutes.contains(hours.start) && minutes.contains(hours.end), "The pause hours must be times of a day.")
        let isAlways = hours.start == hours.end && hours.days.count == Weekday.allCases.count
        try require(!usesHours || !isAlways, "These hours never end. Leave some time for the jobs, or pause without an end.")
        return rule
    }
}

extension PhonePass {
    static let maxNameLength = 40

    /// The pass comes from outside, and the engine connects to the address in
    /// it. So this has to be the push service of Apple.
    func checked() throws(Invalid) -> PhonePass {
        var phone = self
        phone.name = name.components(separatedBy: .controlCharacters).joined().trimmed
        try require(!phone.name.isEmpty && phone.name.count <= Self.maxNameLength, "Give the iPhone a name of 1 to \(Self.maxNameLength) characters.")
        let problem = "This is not from the Runnerlet page of an iPhone, or something in it is missing."
        try require(endpoint.isPlainHTTPS && endpoint.host()?.lowercased().hasSuffix(".push.apple.com") == true, problem)
        try require(page.isPlainHTTPS, problem)
        try require(
            Data(base64url: p256dh).flatMap { try? P256.KeyAgreement.PublicKey(x963Representation: $0) } != nil
                && Data(base64url: auth)?.count == 16
                && Data(base64url: key).flatMap { try? P256.Signing.PrivateKey(rawRepresentation: $0) } != nil, problem)
        return phone
    }
}

extension URL {
    fileprivate var isPlainHTTPS: Bool {
        scheme == "https" && host()?.isEmpty == false && user() == nil && port == nil && fragment() == nil && absoluteString.utf8.count <= 1000
    }
}

enum TokenName {
    static let maxLength = 64

    static func checked(_ name: String) throws(Invalid) -> String {
        let name = name.trimmed
        try require(!name.isEmpty && name.count <= maxLength, "Give the token a name of 1 to \(maxLength) characters.")
        return name
    }
}
