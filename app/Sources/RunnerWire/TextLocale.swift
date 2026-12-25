import Foundation

extension Locale {
    /// For every text of the app and the runner. They are in English, with
    /// the dates and the clock that the user has.
    public static let ofTexts = english(for: .current)

    static func english(for user: Locale) -> Locale {
        let isEnglish = user.language.languageCode == .english
        let english = isEnglish ? user : Locale(languageCode: .english, languageRegion: user.region)
        // Some regions put a dot behind the day, which looks odd in English:
        // "3. January".
        guard Date.now.formatted(.dateTime.day().month(.wide).year().locale(english)).contains(".") else { return english }
        let home = isEnglish && user.language.region != user.region ? user.language.region : nil
        var parts = Locale.Components(languageCode: .english, languageRegion: home ?? .unitedKingdom)
        (parts.hourCycle, parts.firstDayOfWeek) = (user.hourCycle, user.firstDayOfWeek)
        return Locale(components: parts)
    }
}
