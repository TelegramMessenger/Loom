struct FlatPictureQueue<Job> {
    static var repaintLimit: Int { 4 }

    private var depth = 0
    private var hasDrawnText = false
    private var frame: [Job] = []
    private var repaints: [Job] = []
    private var batch: [Job] = []

    mutating func beginFrame() { depth += 1 }

    mutating func add(_ job: Job, async: Bool, repaint: Bool) -> Bool {
        if repaint {
            repaints.append(job)
        } else if async {
            batch.append(job)
        } else if depth > 0 {
            frame.append(job)
        } else {
            return false
        }
        return true
    }

    mutating func endFrame(hasText: (Job) -> Bool) -> (first: Job?, rest: [Job])? {
        depth -= 1
        guard depth == 0, !frame.isEmpty else { return nil }
        var jobs: [Job] = []
        swap(&jobs, &frame)
        guard !hasDrawnText, let index = jobs.firstIndex(where: hasText) else { return (nil, jobs) }
        hasDrawnText = true
        let first = jobs.remove(at: index)
        return (first, jobs)
    }

    mutating func takeRepaints() -> [Job] {
        guard !repaints.isEmpty else { return [] }
        var jobs: [Job] = []
        swap(&jobs, &repaints)
        if jobs.count <= Self.repaintLimit { return jobs }
        batch += jobs
        return []
    }

    mutating func takeBatch() -> [Job] {
        var jobs: [Job] = []
        swap(&jobs, &batch)
        return jobs
    }
}
