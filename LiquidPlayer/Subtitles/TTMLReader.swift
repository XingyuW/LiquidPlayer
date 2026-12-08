import Foundation

/// Timed Text (TTML, DFXP): each <p> with a begin and an end (or a
/// duration) is a cue. <span> styling for italic, bold, underline and
/// colour is kept, and <br/> starts a new line.
final class TTMLReader: NSObject, XMLParserDelegate {
    static func parse(_ text: String) -> [SubtitleCue] {
        guard let data = text.data(using: .utf8) else { return [] }
        let reader = TTMLReader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = reader
        parser.parse()
        return reader.cues
    }

    private var cues: [SubtitleCue] = []
    private var frameRate = 30.0
    private var subFrameRate = 1.0
    private var tickRate = 1.0

    /// The paragraph being read: its timing, runs and the styles in effect.
    private var paragraph: (start: Double, end: Double)?
    private var runs: [SubtitleCue.Run] = []
    private var styles: [SubtitleCue.Run] = []
    /// Elements opened inside the paragraph that pushed a style.
    private var styleDepths: [Bool] = []

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        let name = element.lowercased()
        let attribute = { (key: String) -> String? in
            attributes.first { $0.key.lowercased() == key || $0.key.lowercased().hasSuffix(":" + key) }?.value
        }
        switch name {
        case "tt":
            if let rate = attribute("framerate").flatMap(Double.init), rate > 0 { frameRate = rate }
            if let rate = attribute("subframerate").flatMap(Double.init), rate > 0 { subFrameRate = rate }
            if let rate = attribute("tickrate").flatMap(Double.init), rate > 0 { tickRate = rate }
        case "p":
            guard let start = attribute("begin").flatMap(time) else { return }
            let end = attribute("end").flatMap(time) ?? attribute("dur").flatMap(time).map { start + $0 } ?? start + 4
            paragraph = (start, end)
            runs = []
            styles = [style(from: attribute, base: SubtitleCue.Run(text: ""))]
            styleDepths = []
        case "br":
            if paragraph != nil { append("\n") }
        case "span":
            guard paragraph != nil else { return }
            styles.append(style(from: attribute, base: styles.last ?? SubtitleCue.Run(text: "")))
            styleDepths.append(true)
        default:
            if paragraph != nil { styleDepths.append(false) }
        }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        let name = element.lowercased()
        guard paragraph != nil else { return }
        if name == "p", let timing = paragraph {
            cues.append(SubtitleCue(start: timing.start, end: timing.end, runs: runs))
            paragraph = nil
        } else if name != "br", let pushed = styleDepths.popLast(), pushed {
            _ = styles.popLast()
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard paragraph != nil else { return }
        // XML whitespace between elements is layout, not text.
        let collapsed = string.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        if runs.isEmpty || runs.last?.text.hasSuffix("\n") == true {
            let trimmed = collapsed.drop { $0 == " " }
            if !trimmed.isEmpty { append(String(trimmed)) }
        } else {
            append(collapsed)
        }
    }

    private func append(_ text: String) {
        var run = styles.last ?? SubtitleCue.Run(text: "")
        run.text = text
        if let last = runs.last, last.isItalic == run.isItalic, last.isBold == run.isBold,
           last.isUnderlined == run.isUnderlined, last.color == run.color {
            runs[runs.count - 1].text += text
        } else {
            runs.append(run)
        }
    }

    private func style(from attribute: (String) -> String?, base: SubtitleCue.Run) -> SubtitleCue.Run {
        var run = base
        if let value = attribute("fontstyle") { run.isItalic = value.lowercased() == "italic" || value.lowercased() == "oblique" }
        if let value = attribute("fontweight") { run.isBold = value.lowercased() == "bold" }
        if let value = attribute("textdecoration") { run.isUnderlined = value.lowercased().contains("underline") }
        if let value = attribute("color") { run.color = MarkupReader.color(value) ?? run.color }
        return run
    }

    /// A TTML time expression: "00:00:01.500", "00:00:01:12" (frames),
    /// or an offset such as "1.5s", "1500ms", "36f" or "15000000t".
    private func time(_ value: String) -> Double? {
        let value = value.trimmingCharacters(in: .whitespaces)
        if let range = value.range(of: #"^\d+(\.\d+)?(h|ms|m|s|f|t)$"#, options: .regularExpression), range == value.startIndex..<value.endIndex {
            let unit = value.drop { $0.isNumber || $0 == "." }
            guard let number = Double(value.dropLast(unit.count)) else { return nil }
            switch unit {
            case "h": return number * 3600
            case "m": return number * 60
            case "s": return number
            case "ms": return number / 1000
            case "f": return number / frameRate
            case "t": return number / tickRate
            default: return nil
            }
        }
        let parts = value.split(separator: ":")
        guard parts.count == 3 || parts.count == 4,
              let hours = Double(parts[0]), let minutes = Double(parts[1]), let seconds = Double(parts[2]) else { return nil }
        var total = hours * 3600 + minutes * 60 + seconds
        if parts.count == 4 {
            let frames = parts[3].split(separator: ".")
            total += (Double(frames.first ?? "") ?? 0) / frameRate
            if frames.count > 1 { total += (Double(frames[1]) ?? 0) / (frameRate * subFrameRate) }
        }
        return total
    }
}
