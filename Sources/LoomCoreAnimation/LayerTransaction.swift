package struct LoomTransactionScope {
    private let open: () -> Void
    private let disableActions: () -> Void
    private let commit: () -> Void

    package init(begin: @escaping () -> Void, disableActions: @escaping () -> Void, commit: @escaping () -> Void) {
        open = begin
        self.disableActions = disableActions
        self.commit = commit
    }

    package func begin(animated: Bool) {
        open()
        if !animated { disableActions() }
    }

    package func still(_ changes: () -> Void) {
        begin(animated: false)
        defer { commit() }
        changes()
    }
}
