enum MotionPolicy {
    static func allowsAnimations(userEnabled: Bool, reduceMotion: Bool) -> Bool {
        userEnabled && !reduceMotion
    }
}
