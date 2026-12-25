import CoreGraphics

/// When things happen in the film. The picture and the sound both read it, so a
/// click is heard at the moment it is seen.
public enum FilmPlan {
    public static let size = CGSize(width: 1920, height: 1080)
    public static let framesPerSecond = 60, seconds = 60.0
    public static var frames: Int { Int(seconds) * framesPerSecond }

    /// The second at which each scene begins. The one before is gone by then.
    public enum Scene {
        public static let mac = 0.2, both = 6.3, limits = 9.8, images = 22.9, menuBar = 27.4, otherMac = 43.3, phone = 47.3, points = 51.6, end = 56.1
    }

    /// The second of a beat of the music. Clicks and moves are on a beat, or on half of one.
    public static func beat(_ n: Double) -> Double { -0.03 + 0.56 * n }

    /// What happens on which beat.
    public enum Beat {
        /// Four jobs land in the Mac.
        public static let landings: [Double] = [4, 5, 6, 7]
        /// The Limits page: one job more, the switch, the field, what is typed into it, and the hint with its three bars.
        public static let moreJobs = 22.5, advanced = 27.0, field = 30.0, digits = [31, 31.5, 32, 32.5], enter = 33.0
        public static let hint = 36.5, better: [Double] = [37, 38, 39]
        /// Each job gets its image.
        public static let images: [Double] = [44, 45, 46]
        /// Four menu bars come, and three leave.
        public static let menuBars = [51, 51.5, 52, 52.5], leave = 59.0
        /// The panel opens, then its settings. A widget is taken and dropped.
        public static let panel = 64.5, settings = 70.0, take = 73.0, drop = 75.0
        /// Two messages on the iPhone.
        public static let messages = [87.5, 89]
        /// The name, the words and the address.
        public static let ending = [101, 101.5, 102, 103]

        /// All with a sound of their own. The band leaves room for them.
        static let all = landings + [moreJobs, advanced, field] + digits + [enter, hint] + better + images + menuBars
            + [panel, settings, take, drop] + messages + ending
    }
}
