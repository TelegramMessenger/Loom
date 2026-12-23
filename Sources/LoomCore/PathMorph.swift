public enum LoomPathMorph {
    public static func start<Path: Equatable, Commands: Equatable>(from shown: Path?, to path: Path, commands: (Path) -> Commands) -> Path? {
        guard let shown, shown != path, commands(shown) == commands(path) else { return nil }
        return shown
    }
}
