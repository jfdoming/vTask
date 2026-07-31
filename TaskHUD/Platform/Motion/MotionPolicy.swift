enum MotionPolicy {
    static func allowsAnimations(userEnabled: Bool, reduceMotion: Bool) -> Bool {
        userEnabled && !reduceMotion
    }
}

enum HUDMotion {
    static let expandCollapseDuration = 0.26
    static let expandCollapseControlPoint1 = (x: 0.4, y: 0.0)
    static let expandCollapseControlPoint2 = (x: 0.2, y: 1.0)
}
