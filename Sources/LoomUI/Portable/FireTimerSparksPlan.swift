public enum LoomFireTimerSparksPlan {
    public static func shouldDraw(atStartupClamp: Bool, wasAtStartupClamp: Bool, isBlank: Bool) -> Bool {
        !atStartupClamp || !wasAtStartupClamp || isBlank
    }
}
