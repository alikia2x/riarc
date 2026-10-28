struct TabSelection {
    static func afterClosing(_ closed: Int, active: Int?, remaining: Int) -> Int? {
        guard remaining > 0, let active else { return nil }
        if closed == active { return min(closed, remaining - 1) }
        return closed < active ? active - 1 : active
    }
}
