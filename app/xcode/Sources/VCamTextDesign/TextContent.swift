/// The typed text and the colors given to parts of it
public struct TextContent: Hashable, Codable, Sendable {
    /// The color of a part of the text. The range is a UTF-16 location and length
    /// (how Core Text and the platform text views count).
    public struct ColorRun: Hashable, Codable, Sendable {
        public var location: Int
        public var length: Int
        public var color: TextColor

        public init(location: Int, length: Int, color: TextColor) {
            self.location = location
            self.length = length
            self.color = color
        }
    }

    public var string: String
    /// Not overlapping, in the order of their locations
    public var colorRuns: [ColorRun]

    public init(_ string: String = "", colorRuns: [ColorRun] = []) {
        self.string = string
        self.colorRuns = colorRuns
    }

    /// Nothing is drawn for whitespace and line breaks alone
    public var isBlank: Bool {
        string.allSatisfy(\.isWhitespace)
    }

    /// The color ranges moved to follow the text being retyped as `newString`. Ranges before the change stay,
    /// ranges after it shift, and a range over deleted text keeps only what remains. Text typed right after
    /// colored text takes that color, the way standard text input does.
    public func edited(to newString: String) -> TextContent {
        guard newString != string else { return self }
        let change = Change(from: Array(string.utf16), to: Array(newString.utf16))
        let runs = colorRuns.compactMap { run -> ColorRun? in
            let start = change.moved(run.location, isEnd: false)
            let end = change.moved(run.location + run.length, isEnd: true)
            guard end > start else { return nil }
            return ColorRun(location: start, length: end - start, color: run.color)
        }
        return TextContent(newString, colorRuns: runs)
    }

    /// The text with `range` (UTF-16) colored in `color`. Ranges it overlaps give way.
    public func colored(_ range: Range<Int>, with color: TextColor) -> TextContent {
        let others = colorRuns.flatMap { run -> [ColorRun] in
            let runEnd = run.location + run.length
            var pieces: [ColorRun] = []
            if run.location < range.lowerBound {
                let length = min(runEnd, range.lowerBound) - run.location
                pieces.append(ColorRun(location: run.location, length: length, color: run.color))
            }
            if runEnd > range.upperBound {
                let start = max(run.location, range.upperBound)
                pieces.append(ColorRun(location: start, length: runEnd - start, color: run.color))
            }
            return pieces
        }
        let colored = ColorRun(location: range.lowerBound, length: range.count, color: color)
        return TextContent(string, colorRuns: (others + [colored]).sorted { $0.location < $1.location })
    }

    /// A retype that replaced `prefix..<removedEnd` of the old text with `prefix..<insertedEnd` of the new (UTF-16)
    private struct Change {
        let prefix: Int
        let removedEnd: Int
        let insertedEnd: Int

        init(from old: [UInt16], to new: [UInt16]) {
            var prefix = zip(old, new).prefix { $0 == $1 }.count
            // Don't split a surrogate pair
            if prefix > 0, UTF16.isLeadSurrogate(old[prefix - 1]) {
                prefix -= 1
            }
            var suffix = zip(old.reversed(), new.reversed()).prefix { $0 == $1 }.count
            suffix = min(suffix, min(old.count, new.count) - prefix)
            if suffix > 0, UTF16.isTrailSurrogate(old[old.count - suffix]) {
                suffix -= 1
            }
            self.prefix = prefix
            removedEnd = old.count - suffix
            insertedEnd = new.count - suffix
        }

        /// Where the range boundary `position` ends up after the retype. A boundary touching the typed text
        /// stretches the range over it.
        func moved(_ position: Int, isEnd: Bool) -> Int {
            let isInsertion = removedEnd == prefix
            if position == prefix, isInsertion {
                return insertedEnd
            }
            if position <= prefix {
                return position
            }
            if position >= removedEnd {
                return position + insertedEnd - removedEnd
            }
            return isEnd ? prefix : insertedEnd
        }
    }
}
