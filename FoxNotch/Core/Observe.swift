import Observation

/// Calls `onChange` every time the value read by `value` changes.
///
/// A small bridge so non-view code (controllers, services) can react to
/// `@Observable` state, such as settings, without Combine.
@MainActor
func observeChanges<T: Equatable>(_ value: @escaping @MainActor () -> T,
                           onChange: @escaping @MainActor (T) -> Void) {
    var last = value()
    func track() {
        withObservationTracking {
            _ = value()
        } onChange: {
            Task { @MainActor in
                let new = value()
                if new != last {
                    last = new
                    onChange(new)
                }
                track()
            }
        }
    }
    track()
}
