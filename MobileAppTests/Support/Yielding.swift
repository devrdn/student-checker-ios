import Testing

/// Yields to the other tasks on the main actor until `condition` holds, up to 10,000 times; records an issue if it
/// never does.
@MainActor
func yieldUntil(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
    for _ in 0..<10_000 {
        if condition() { return }
        await Task.yield()
    }
    Issue.record("The condition never held", sourceLocation: sourceLocation)
}
