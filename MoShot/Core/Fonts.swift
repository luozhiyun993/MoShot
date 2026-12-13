import AppKit
import os

/// System fonts for the text the app draws itself, and the attributes to draw it with.
///
/// AppKit declares its system font lookups as never returning nil. A copy that had been running for a
/// week crashed in a way that is reproduced exactly by `monospacedSystemFont` returning nil anyway:
/// Swift carries the nil into the attributes dictionary, and Core Text throws when it lays the text
/// out, which takes the whole app down. Why the lookup failed is not known.
///
/// A lookup made through here that comes back empty falls back to the next closest font and is
/// logged. If no font can be had at all, `attributes` leaves the font out and Core Text draws with
/// its default one.
enum Fonts {
    static func system(ofSize size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont? {
        firstAvailable("system", size: size, [
            { NSFont.systemFont(ofSize: size, weight: weight) },
        ] + common(size))
    }

    /// The system font with digits of equal width, for numbers that change in place.
    static func monospacedDigits(ofSize size: CGFloat, weight: NSFont.Weight) -> NSFont? {
        firstAvailable("monospaced digits", size: size, [
            { NSFont.monospacedDigitSystemFont(ofSize: size, weight: weight) },
            { NSFont.systemFont(ofSize: size, weight: weight) },
        ] + common(size))
    }

    static func monospaced(ofSize size: CGFloat, weight: NSFont.Weight) -> NSFont? {
        firstAvailable("monospaced", size: size, [
            { NSFont.monospacedSystemFont(ofSize: size, weight: weight) },
            { NSFont.monospacedSystemFont(ofSize: size, weight: .regular) },
            { NSFont.userFixedPitchFont(ofSize: size) },
            { NSFont(name: "Menlo", size: size) },
        ] + common(size))
    }

    /// Attributes for drawing or measuring text. A font or colour that is missing is left out rather
    /// than stored as nil, so the dictionary is always safe to hand to Core Text.
    static func attributes(_ font: NSFont?, color: NSColor? = nil) -> [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [:]
        if let font { attributes[.font] = font }
        if let color { attributes[.foregroundColor] = color }
        return attributes
    }

    /// The font from the first lookup that gives one, or nil if none does. Each lookup is typed as
    /// optional so that a nil from a call declared non-optional is seen here rather than passed on.
    static func firstAvailable(_ name: String, size: CGFloat, _ lookups: [() -> NSFont?]) -> NSFont? {
        for (index, lookup) in lookups.enumerated() {
            guard let font = lookup() else { continue }
            if index == 0 {
                if let count = tally.withLock({ $0.recovered(name) }) {
                    Log.info(.app, "the \(name) font lookup works again after failing \(count == 1 ? "once" : "\(count) times")")
                }
            } else {
                report(name, size: size, fallback: font.fontName)
            }
            return font
        }
        report(name, size: size, fallback: "no font attribute")
        return nil
    }

    /// Tried after the lookups of each kind, least particular last.
    private static func common(_ size: CGFloat) -> [() -> NSFont?] {
        [
            { NSFont.systemFont(ofSize: size) },
            { NSFont(name: "Helvetica Neue", size: size) },
            { NSFont(name: "Helvetica", size: size) },
            { CTFontCreateWithName("Helvetica" as CFString, size, nil) as NSFont },
        ]
    }

    private static let tally = OSAllocatedUnfairLock(initialState: FailureTally())

    private static func report(_ name: String, size: CGFloat, fallback: String) {
        guard let count = tally.withLock({ $0.failed(name, fallback: fallback) }) else { return }
        Log.warning(
            .app,
            "the \(name) font lookup returned nothing at \(String(format: "%g", Double(size))) pt "
                + "(failure \(count) in a row); drawing with \(fallback) instead"
        )
    }
}

/// Decides which failed font lookups are worth a line in the log. Text is drawn on every mouse move,
/// so a lookup that keeps failing is logged the 1st, 10th, 100th… time and whenever what it falls
/// back to changes; that still shows whether the failure passed or stayed, and how often it happened.
struct FailureTally {
    private var failures: [String: (count: Int, fallback: String)] = [:]

    /// Counts a failed lookup. Returns the count so far when this failure should be logged.
    mutating func failed(_ name: String, fallback: String) -> Int? {
        let previous = failures[name]
        let count = (previous?.count ?? 0) + 1
        failures[name] = (count, fallback)
        return previous?.fallback != fallback || Self.isPowerOfTen(count) ? count : nil
    }

    /// Call when the lookup works. Returns how often it had failed, if it had.
    mutating func recovered(_ name: String) -> Int? {
        failures.removeValue(forKey: name)?.count
    }

    private static func isPowerOfTen(_ value: Int) -> Bool {
        var value = value
        while value >= 10, value % 10 == 0 { value /= 10 }
        return value == 1
    }
}
