import AppKit

struct FinderWindowTitleProvider {
    struct Window {
        let title: String
        let frame: CGRect
    }

    func windows() -> [Window] {
        let source = """
        tell application "Finder"
            set output to ""
            repeat with finderWindow in Finder windows
                set windowBounds to bounds of finderWindow
                set output to output & (name of finderWindow as text) & tab & (item 1 of windowBounds as text) & tab & (item 2 of windowBounds as text) & tab & (item 3 of windowBounds as text) & tab & (item 4 of windowBounds as text) & linefeed
            end repeat
            return output
        end tell
        """

        guard let script = NSAppleScript(source: source) else {
            return []
        }

        var error: NSDictionary?
        let descriptor = script.executeAndReturnError(&error)

        guard error == nil,
              let output = descriptor.stringValue else {
            return []
        }

        return output
            .split(separator: "\n")
            .compactMap(window(from:))
    }

    private func window(from line: Substring) -> Window? {
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false)

        guard fields.count == 5,
              let x = Double(fields[1]),
              let y = Double(fields[2]),
              let maxX = Double(fields[3]),
              let maxY = Double(fields[4]) else {
            return nil
        }

        let title = String(fields[0]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            return nil
        }

        return Window(
            title: title,
            frame: CGRect(
                x: x,
                y: y,
                width: maxX - x,
                height: maxY - y
            )
        )
    }
}
