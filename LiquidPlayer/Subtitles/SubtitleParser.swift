import Foundation

/// The text subtitle formats the app reads and draws itself.
enum SubtitleFormat: String, CaseIterable {
    case srt = "SRT"
    case webVTT = "WebVTT"
    case ass = "ASS"
    case ssa = "SSA"
    case microDVD = "MicroDVD"
    case subViewer = "SubViewer"
    case mpl2 = "MPL2"
    case sami = "SAMI"
    case tmPlayer = "TMPlayer"
    case ttml = "Timed Text"
}

/// Reads text subtitle files into cues.
enum SubtitleParser {
    enum ParseError: Error, Equatable {
        /// Not a text subtitle format the parser knows.
        case unknownFormat
        /// A known format, but no cue could be read.
        case noCues
    }

    struct Document: Equatable {
        var format: SubtitleFormat
        var cues: [SubtitleCue]
    }

    /// MicroDVD counts frames; this rate is used when neither the file nor
    /// the video gives one.
    static let defaultFrameRate = 23.976

    /// Reads `data`, a subtitle file with the extension `fileExtension`.
    /// `frameRate` is the video's, for formats that count frames.
    static func parse(_ data: Data, fileExtension: String = "", frameRate: Double? = nil) throws -> Document {
        let text = decodeText(data)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        guard let format = detect(text, fileExtension: fileExtension) else { throw ParseError.unknownFormat }
        let cues: [SubtitleCue]
        switch format {
        case .srt: cues = parseSRT(text)
        case .webVTT: cues = parseWebVTT(text)
        case .ass, .ssa: cues = parseASS(text, legacy: format == .ssa)
        case .microDVD: cues = parseMicroDVD(text, frameRate: frameRate)
        case .subViewer: cues = parseSubViewer(text)
        case .mpl2: cues = parseMPL2(text)
        case .sami: cues = parseSAMI(text)
        case .tmPlayer: cues = parseTMPlayer(text)
        case .ttml: cues = TTMLReader.parse(text)
        }
        let result = cues.normalized()
        guard !result.isEmpty else { throw ParseError.noCues }
        return Document(format: format, cues: result)
    }

    // MARK: Text encoding

    /// Text in whatever encoding the file uses: a byte-order mark if there is
    /// one, then UTF-8, then the common legacy encodings for subtitles.
    static func decodeText(_ data: Data) -> String {
        let bytes = [UInt8](data.prefix(3))
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) {
            return String(decoding: data.dropFirst(3), as: UTF8.self)
        }
        if bytes.starts(with: [0xFF, 0xFE]), let text = String(data: data.dropFirst(2), encoding: .utf16LittleEndian) {
            return text
        }
        if bytes.starts(with: [0xFE, 0xFF]), let text = String(data: data.dropFirst(2), encoding: .utf16BigEndian) {
            return text
        }
        if let text = String(data: data, encoding: .utf8) { return text }

        var converted: NSString?
        var lossy: ObjCBool = false
        let candidates: [String.Encoding] = [
            .windowsCP1252, .windowsCP1250, .windowsCP1251, .shiftJIS,
            String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))),
            String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue))),
            String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.EUC_KR.rawValue))),
        ]
        let found = NSString.stringEncoding(for: data, encodingOptions: [
            .suggestedEncodingsKey: candidates.map(\.rawValue),
            .allowLossyKey: false,
        ], convertedString: &converted, usedLossyConversion: &lossy)
        if found != 0, let converted { return converted as String }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Format detection

    static func detect(_ text: String, fileExtension: String) -> SubtitleFormat? {
        let trimmed = text.drop { $0.isWhitespace || $0 == "\u{FEFF}" }
        let lower = text.lowercased()
        if trimmed.hasPrefix("WEBVTT") { return .webVTT }
        if lower.contains("[script info]") || lower.contains("[v4+ styles]") || lower.contains("[v4 styles]")
            || lower.contains("\ndialogue:") || trimmed.hasPrefix("Dialogue:") {
            let legacy = lower.contains("[v4 styles]") || lower.contains("scripttype: v4.00\n")
            return legacy ? .ssa : .ass
        }
        if lower.contains("<sami") { return .sami }
        if lower.contains("<tt ") || lower.contains("<tt>") || lower.contains("<tt:tt") { return .ttml }
        if firstMatch(srtTiming, in: text) != nil { return .srt }

        let firstLine = trimmed.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
        if firstMatch(microDVDLine, in: firstLine) != nil { return .microDVD }
        if firstMatch(mpl2Line, in: firstLine) != nil { return .mpl2 }
        if lower.contains("[information]") || firstMatch(subViewerTiming, in: text) != nil { return .subViewer }
        if firstMatch(tmPlayerLine, in: firstLine) != nil { return .tmPlayer }
        // A WebVTT file without its header still reads as WebVTT.
        if fileExtension.lowercased() == "vtt", firstMatch(vttTiming, in: text) != nil { return .webVTT }
        return nil
    }

    // MARK: SubRip

    private static let srtTiming = regex(#"(\d+):(\d{1,2}):(\d{1,2})[,.](\d{1,3})\s*-->\s*(\d+):(\d{1,2}):(\d{1,2})[,.](\d{1,3})"#)

    /// SubRip: numbered blocks of a timing line and text. Missing blank
    /// lines between blocks are tolerated: a block ends at the next timing.
    static func parseSRT(_ text: String) -> [SubtitleCue] {
        let lines = text.components(separatedBy: "\n")
        var cues: [SubtitleCue] = []
        var current: (start: Double, end: Double)?
        var body: [String] = []

        func finish() {
            guard let timing = current else { return }
            while let last = body.last, last.trimmingCharacters(in: .whitespaces).isEmpty { body.removeLast() }
            cues.append(SubtitleCue(start: timing.start, end: timing.end, runs: MarkupReader.runs(body.joined(separator: "\n"))))
            current = nil
            body = []
        }

        for (index, line) in lines.enumerated() {
            if let groups = firstMatch(srtTiming, in: line) {
                // A number just before the timing is the next block's index.
                if let last = body.last, Int(last.trimmingCharacters(in: .whitespaces)) != nil { body.removeLast() }
                finish()
                current = (clock(groups[0], groups[1], groups[2], groups[3]), clock(groups[4], groups[5], groups[6], groups[7]))
                continue
            }
            guard current != nil else { continue }
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                // A blank line ends the block unless more text follows that is
                // not the next block's number and timing.
                let next = lines.dropFirst(index + 1).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                if next == nil || Int(next!.trimmingCharacters(in: .whitespaces)) != nil || firstMatch(srtTiming, in: next!) != nil {
                    finish()
                    continue
                }
            }
            body.append(line)
        }
        finish()
        return cues
    }

    // MARK: WebVTT

    private static let vttTiming = regex(#"^\s*((?:\d+:)?\d{1,2}:\d{2}\.\d{1,3})\s*-->\s*((?:\d+:)?\d{1,2}:\d{2}\.\d{1,3})(.*)$"#)

    /// WebVTT: blocks of an optional identifier, a timing line with
    /// settings, and text. NOTE, STYLE and REGION blocks are skipped.
    static func parseWebVTT(_ text: String) -> [SubtitleCue] {
        var cues: [SubtitleCue] = []
        for block in text.components(separatedBy: "\n\n") {
            var lines = block.components(separatedBy: "\n").filter { !$0.isEmpty }
            guard let timingIndex = lines.firstIndex(where: { firstMatch(vttTiming, in: $0) != nil }),
                  let groups = firstMatch(vttTiming, in: lines[timingIndex]),
                  let start = vttTime(groups[0]), let end = vttTime(groups[1]) else { continue }
            lines.removeFirst(timingIndex + 1)
            cues.append(SubtitleCue(start: start, end: end, runs: MarkupReader.runs(lines.joined(separator: "\n")),
                                    placement: vttPlacement(groups[2] ?? "")))
        }
        return cues
    }

    /// "01:02.500" or "1:01:02.500".
    static func vttTime(_ value: String?) -> Double? {
        guard let parts = value?.split(separator: ":"), parts.count >= 2,
              let seconds = Double(parts[parts.count - 1]), let minutes = Double(parts[parts.count - 2]) else { return nil }
        let hours = parts.count == 3 ? Double(parts[0]) ?? 0 : 0
        return hours * 3600 + minutes * 60 + seconds
    }

    /// A cue whose `line` setting puts it in the upper half shows at the top.
    static func vttPlacement(_ settings: String) -> SubtitleCue.Placement {
        guard let range = settings.range(of: #"line:(-?\d+(?:\.\d+)?)(%?)"#, options: .regularExpression) else { return .bottom }
        let setting = settings[range].dropFirst("line:".count).split(separator: ",").first ?? ""
        if setting.hasSuffix("%") {
            return (Double(setting.dropLast()) ?? 100) < 50 ? .top : .bottom
        }
        guard let line = Double(setting) else { return .bottom }
        return line >= 0 && line < 4 ? .top : .bottom
    }

    // MARK: ASS and SSA

    private struct ASSStyle {
        var color: UInt32?
        var isBold = false
        var isItalic = false
        var isUnderlined = false
        var placement: SubtitleCue.Placement = .bottom
    }

    /// Advanced SubStation Alpha and its predecessor SSA: the style each
    /// line names, then the overrides in its text, give the colour, bold,
    /// italic, underline and whether it sits at the top.
    static func parseASS(_ text: String, legacy: Bool) -> [SubtitleCue] {
        var section = ""
        var styleFields: [String] = []
        var eventFields: [String] = []
        var styles: [String: ASSStyle] = [:]
        var firstStyle: ASSStyle?
        var cues: [SubtitleCue] = []

        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") && line.hasSuffix("]") {
                section = line.lowercased()
                continue
            }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].lowercased()
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)

            if section.contains("styles") {
                if key == "format" {
                    styleFields = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                } else if key == "style", !styleFields.isEmpty {
                    let values = splitFields(value, count: styleFields.count)
                    let field = { (name: String) -> String? in
                        styleFields.firstIndex(of: name).flatMap { $0 < values.count ? values[$0] : nil }
                    }
                    var style = ASSStyle()
                    style.color = field("primarycolour").flatMap(assColor)
                    style.isBold = field("bold").map(assFlag) ?? false
                    style.isItalic = field("italic").map(assFlag) ?? false
                    style.isUnderlined = field("underline").map(assFlag) ?? false
                    if let alignment = field("alignment").flatMap({ Int($0) }) {
                        style.placement = isTopAlignment(alignment, legacy: legacy) ? .top : .bottom
                    }
                    let name = (field("name") ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "* ")).lowercased()
                    styles[name] = style
                    if firstStyle == nil { firstStyle = style }
                }
            } else if section == "[events]" {
                if key == "format" {
                    eventFields = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                } else if key == "dialogue" {
                    let fields = eventFields.isEmpty
                        ? ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"]
                        : eventFields
                    let values = splitFields(value, count: fields.count)
                    let field = { (name: String) -> String? in
                        fields.firstIndex(of: name).flatMap { $0 < values.count ? values[$0] : nil }
                    }
                    guard let start = field("start").flatMap(assTime), let end = field("end").flatMap(assTime),
                          let body = field("text") else { continue }
                    let styleName = (field("style") ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "* ")).lowercased()
                    let style = styles[styleName] ?? styles["default"] ?? firstStyle ?? ASSStyle()
                    if let cue = assCue(body, start: start, end: end, style: style, legacy: legacy) {
                        cues.append(cue)
                    }
                }
            }
        }
        return cues
    }

    /// The text of one Dialogue line, with its override blocks applied.
    private static func assCue(_ body: String, start: Double, end: Double, style base: ASSStyle, legacy: Bool) -> SubtitleCue? {
        var style = base
        var placement = base.placement
        var runs: [SubtitleCue.Run] = []
        var drawing = false
        var text = ""

        func flush() {
            guard !text.isEmpty else { return }
            if !drawing {
                runs.append(SubtitleCue.Run(text: text, isItalic: style.isItalic, isBold: style.isBold,
                                            isUnderlined: style.isUnderlined, color: style.color))
            }
            text = ""
        }

        var index = body.startIndex
        while index < body.endIndex {
            let character = body[index]
            if character == "{", let close = body[index...].firstIndex(of: "}") {
                flush()
                let block = body[body.index(after: index)..<close]
                for tag in block.split(separator: "\\").map({ $0.trimmingCharacters(in: .whitespaces) }) where !tag.isEmpty {
                    applyASSTag(tag, to: &style, base: base, placement: &placement, drawing: &drawing, legacy: legacy)
                }
                index = body.index(after: close)
                continue
            }
            if character == "\\", body.index(after: index) < body.endIndex {
                let next = body[body.index(after: index)]
                if next == "N" || next == "n" || next == "h" {
                    text += next == "N" ? "\n" : (next == "n" ? " " : "\u{00A0}")
                    index = body.index(index, offsetBy: 2)
                    continue
                }
            }
            text.append(character)
            index = body.index(after: index)
        }
        flush()
        guard !runs.isEmpty else { return nil }
        return SubtitleCue(start: start, end: end, runs: runs, placement: placement)
    }

    private static func applyASSTag(_ tag: String, to style: inout ASSStyle, base: ASSStyle,
                                    placement: inout SubtitleCue.Placement, drawing: inout Bool, legacy: Bool) {
        func number(after prefix: String) -> Int? {
            guard tag.hasPrefix(prefix) else { return nil }
            return Int(tag.dropFirst(prefix.count).trimmingCharacters(in: CharacterSet(charactersIn: "()")))
        }
        if tag == "r" || (tag.hasPrefix("r") && !tag.hasPrefix("rnd")) {
            style = base
        } else if let value = number(after: "an") {
            placement = isTopAlignment(value, legacy: false) ? .top : .bottom
        } else if tag.hasPrefix("a"), !tag.hasPrefix("alpha"), let value = number(after: "a") {
            placement = isTopAlignment(value, legacy: true) ? .top : .bottom
        } else if let value = number(after: "i") {
            style.isItalic = value != 0
        } else if let value = number(after: "b"), !tag.hasPrefix("blur"), !tag.hasPrefix("be"), !tag.hasPrefix("bord") {
            style.isBold = value != 0
        } else if let value = number(after: "u") {
            style.isUnderlined = value != 0
        } else if let value = number(after: "p"), !tag.hasPrefix("pos"), !tag.hasPrefix("pbo") {
            drawing = value != 0
        } else if tag.hasPrefix("1c") || (tag.hasPrefix("c") && !tag.hasPrefix("clip")) {
            let value = tag.hasPrefix("1c") ? String(tag.dropFirst(2)) : String(tag.dropFirst())
            style.color = value.isEmpty ? base.color : assColor(value)
        }
    }

    /// Whether an alignment puts the line at the top: ASS numbers them like a
    /// keypad (7 to 9 at the top); SSA adds 4 for the top (5 to 7).
    private static func isTopAlignment(_ alignment: Int, legacy: Bool) -> Bool {
        legacy ? (5...7).contains(alignment) : (7...9).contains(alignment)
    }

    /// "H:MM:SS.cc".
    private static func assTime(_ value: String) -> Double? {
        let parts = value.trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard parts.count == 3, let hours = Double(parts[0]), let minutes = Double(parts[1]),
              let seconds = Double(parts[2]) else { return nil }
        return hours * 3600 + minutes * 60 + seconds
    }

    /// "&H00BBGGRR&", "&HBBGGRR" or a decimal number (SSA), as 0xRRGGBB.
    private static func assColor(_ value: String) -> UInt32? {
        let trimmed = value.trimmingCharacters(in: CharacterSet(charactersIn: "&Hh ")).uppercased()
        let raw: UInt64?
        if value.uppercased().contains("&H") || value.uppercased().hasPrefix("H") {
            raw = UInt64(trimmed, radix: 16)
        } else {
            raw = UInt64(value.trimmingCharacters(in: .whitespaces))
        }
        guard let bgr = raw else { return nil }
        let blue = (bgr >> 16) & 0xFF, green = (bgr >> 8) & 0xFF, red = bgr & 0xFF
        return UInt32((red << 16) | (green << 8) | blue)
    }

    private static func assFlag(_ value: String) -> Bool {
        let number = Int(value.trimmingCharacters(in: .whitespaces)) ?? 0
        return number != 0
    }

    /// Splits on commas into `count` fields, the last keeping its commas.
    private static func splitFields(_ value: String, count: Int) -> [String] {
        value.split(separator: ",", maxSplits: max(count - 1, 0), omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
    }

    // MARK: MicroDVD

    private static let microDVDLine = regex(#"^\{(\d+)\}\{(\d*)\}(.*)$"#)

    /// MicroDVD: "{start frame}{end frame}text", lines split by "|". A first
    /// line of "{1}{1}25" gives the frame rate.
    static func parseMicroDVD(_ text: String, frameRate: Double?) -> [SubtitleCue] {
        var rate = frameRate ?? defaultFrameRate
        var raw: [(start: Int, end: Int?, body: String)] = []
        for line in text.components(separatedBy: "\n") {
            guard let groups = firstMatch(microDVDLine, in: line.trimmingCharacters(in: .whitespaces)),
                  let start = Int(groups[0] ?? "") else { continue }
            let body = groups[2] ?? ""
            if raw.isEmpty, start <= 1, let fps = Double(body.trimmingCharacters(in: .whitespaces)), fps > 1, fps < 200 {
                rate = fps
                continue
            }
            raw.append((start, Int(groups[1] ?? ""), body))
        }
        return raw.enumerated().map { index, entry in
            let start = Double(entry.start) / rate
            let fallbackEnd = index + 1 < raw.count ? Double(raw[index + 1].start) / rate : start + 4
            let end = entry.end.map { Double($0) / rate } ?? min(fallbackEnd, start + 5)
            return SubtitleCue(start: start, end: end, runs: microDVDRuns(entry.body))
        }
    }

    /// MicroDVD's control codes: "{y:i}" (italic for one line), "{Y:i}"
    /// (for all), "{c:$BBGGRR}" (colour); others are dropped.
    private static func microDVDRuns(_ body: String) -> [SubtitleCue.Run] {
        var italicAll = false, boldAll = false, colorAll: UInt32?
        var runs: [SubtitleCue.Run] = []
        for (number, rawLine) in body.components(separatedBy: "|").enumerated() {
            var line = rawLine
            var italic = false, bold = false, color: UInt32?
            while line.hasPrefix("{"), let close = line.firstIndex(of: "}") {
                let code = String(line[line.index(after: line.startIndex)..<close])
                let lower = code.lowercased()
                let all = code.first?.isUppercase ?? false
                if lower.hasPrefix("y:") {
                    let flags = lower.dropFirst(2)
                    if flags.contains("i") { if all { italicAll = true } else { italic = true } }
                    if flags.contains("b") { if all { boldAll = true } else { bold = true } }
                } else if lower.hasPrefix("c:$"), let bgr = UInt32(lower.dropFirst(3), radix: 16) {
                    let rgb = ((bgr & 0xFF) << 16) | (bgr & 0xFF00) | ((bgr >> 16) & 0xFF)
                    if all { colorAll = rgb } else { color = rgb }
                }
                line = String(line[line.index(after: close)...])
            }
            // An MPL2-style "/" also marks italics in many MicroDVD files.
            if line.hasPrefix("/") {
                italic = true
                line.removeFirst()
            }
            runs.append(SubtitleCue.Run(text: (number > 0 ? "\n" : "") + line, isItalic: italic || italicAll,
                                        isBold: bold || boldAll, color: color ?? colorAll))
        }
        return runs
    }

    // MARK: SubViewer

    private static let subViewerTiming = regex(#"^(\d{1,2}):(\d{2}):(\d{2})\.(\d{1,3}),(\d{1,2}):(\d{2}):(\d{2})\.(\d{1,3})\s*$"#)

    /// SubViewer 2: a timing line "00:00:01.00,00:00:03.00" and text, with
    /// "[br]" for a new line.
    static func parseSubViewer(_ text: String) -> [SubtitleCue] {
        var cues: [SubtitleCue] = []
        let lines = text.components(separatedBy: "\n")
        var index = 0
        while index < lines.count {
            guard let groups = firstMatch(subViewerTiming, in: lines[index].trimmingCharacters(in: .whitespaces)) else {
                index += 1
                continue
            }
            var body: [String] = []
            index += 1
            while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                body.append(lines[index])
                index += 1
            }
            let joined = body.joined(separator: "\n").replacingOccurrences(of: "[br]", with: "\n", options: .caseInsensitive)
            cues.append(SubtitleCue(start: clock(groups[0], groups[1], groups[2], groups[3]),
                                    end: clock(groups[4], groups[5], groups[6], groups[7]),
                                    runs: MarkupReader.runs(joined)))
        }
        return cues
    }

    // MARK: MPL2

    private static let mpl2Line = regex(#"^\[(\d+)\]\[(\d*)\](.*)$"#)

    /// MPL2: "[start][end]text" in tenths of a second; "|" starts a new line
    /// and "/" at the start of a line makes it italic.
    static func parseMPL2(_ text: String) -> [SubtitleCue] {
        text.components(separatedBy: "\n").compactMap { line in
            guard let groups = firstMatch(mpl2Line, in: line.trimmingCharacters(in: .whitespaces)),
                  let start = Double(groups[0] ?? "") else { return nil }
            let end = Double(groups[1] ?? "").map { $0 / 10 } ?? start / 10 + 4
            let runs = (groups[2] ?? "").components(separatedBy: "|").enumerated().map { number, part in
                let italic = part.hasPrefix("/")
                return SubtitleCue.Run(text: (number > 0 ? "\n" : "") + (italic ? String(part.dropFirst()) : part),
                                       isItalic: italic)
            }
            return SubtitleCue(start: start / 10, end: end, runs: runs)
        }
    }

    // MARK: SAMI

    private static let samiSync = regex(#"<sync\s+start\s*=\s*"?(-?\d+)"?[^>]*>"#, caseInsensitive: true)

    /// SAMI (.smi): each SYNC starts a caption, shown until the next one.
    /// A file with several languages has a paragraph for each; the first is
    /// used.
    static func parseSAMI(_ text: String) -> [SubtitleCue] {
        let ns = text as NSString
        let matches = samiSync.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var cues: [SubtitleCue] = []
        for (index, match) in matches.enumerated() {
            guard let start = Double(ns.substring(with: match.range(at: 1))) else { continue }
            let bodyStart = match.range.location + match.range.length
            let bodyEnd = index + 1 < matches.count ? matches[index + 1].range.location : ns.length
            var body = ns.substring(with: NSRange(location: bodyStart, length: bodyEnd - bodyStart))
            if let close = body.range(of: "</body", options: .caseInsensitive) {
                body = String(body[..<close.lowerBound])
            }
            // Keep the first paragraph only.
            if let open = body.range(of: "<p", options: .caseInsensitive) {
                var rest = body[open.upperBound...]
                if let end = rest.firstIndex(of: ">") { rest = rest[rest.index(after: end)...] }
                if let next = rest.range(of: "<p", options: .caseInsensitive) { rest = rest[..<next.lowerBound] }
                body = String(rest)
            }
            body = body.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            let end = index + 1 < matches.count
                ? Double(ns.substring(with: matches[index + 1].range(at: 1))) ?? start + 4000
                : start + 4000
            cues.append(SubtitleCue(start: start / 1000, end: end / 1000, runs: MarkupReader.runs(body)))
        }
        return cues
    }

    // MARK: TMPlayer

    private static let tmPlayerLine = regex(#"^(\d{1,2}):(\d{2}):(\d{2})(?:\.\d+)?[:=](.*)$"#)

    /// TMPlayer: "hh:mm:ss:text", shown until the next line (at most 5 s).
    static func parseTMPlayer(_ text: String) -> [SubtitleCue] {
        let entries: [(start: Double, body: String)] = text.components(separatedBy: "\n").compactMap { line in
            guard let groups = firstMatch(tmPlayerLine, in: line.trimmingCharacters(in: .whitespaces)) else { return nil }
            let start = (Double(groups[0] ?? "") ?? 0) * 3600 + (Double(groups[1] ?? "") ?? 0) * 60 + (Double(groups[2] ?? "") ?? 0)
            return (start, (groups[3] ?? "").replacingOccurrences(of: "|", with: "\n"))
        }
        return entries.enumerated().map { index, entry in
            let next = index + 1 < entries.count ? entries[index + 1].start : entry.start + 5
            return SubtitleCue(start: entry.start, end: min(next, entry.start + 5), runs: MarkupReader.runs(entry.body))
        }
    }

    // MARK: Helpers

    static func regex(_ pattern: String, caseInsensitive: Bool = false) -> NSRegularExpression {
        // The patterns are constants, so a failure is a programming error.
        try! NSRegularExpression(pattern: pattern, options: caseInsensitive ? [.caseInsensitive, .anchorsMatchLines] : [.anchorsMatchLines])
    }

    /// The capture groups of the first match, or nil when nothing matches.
    static func firstMatch(_ regex: NSRegularExpression, in text: String) -> [String?]? {
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (1..<match.numberOfRanges).map { index in
            let range = match.range(at: index)
            return range.location == NSNotFound ? nil : ns.substring(with: range)
        }
    }

    /// Hours, minutes, seconds and a decimal fraction ("5" is half a second).
    private static func clock(_ hours: String?, _ minutes: String?, _ seconds: String?, _ fraction: String?) -> Double {
        let h = Double(hours ?? "") ?? 0, m = Double(minutes ?? "") ?? 0, s = Double(seconds ?? "") ?? 0
        let f = Double("0." + (fraction ?? "0")) ?? 0
        return h * 3600 + m * 60 + s + f
    }
}

/// The HTML-like markup of SubRip, WebVTT, SAMI and similar formats: <i>,
/// <b>, <u> and <font color>, plus the "{\i1}" overrides some SubRip files
/// borrow from ASS. Other tags (WebVTT voices and classes, ruby, timestamps)
/// are dropped and their text kept, except ruby annotations.
enum MarkupReader {
    static func runs(_ text: String) -> [SubtitleCue.Run] {
        var runs: [SubtitleCue.Run] = []
        var italic = 0, bold = 0, underline = 0
        var colors: [UInt32?] = []
        var skipping = 0
        var buffer = ""

        func flush() {
            guard !buffer.isEmpty else { return }
            if skipping == 0 {
                let run = SubtitleCue.Run(text: decodeEntities(buffer), isItalic: italic > 0, isBold: bold > 0,
                                          isUnderlined: underline > 0, color: colors.last ?? nil)
                if let last = runs.last, last.isItalic == run.isItalic, last.isBold == run.isBold,
                   last.isUnderlined == run.isUnderlined, last.color == run.color {
                    runs[runs.count - 1].text += run.text
                } else {
                    runs.append(run)
                }
            }
            buffer = ""
        }

        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if character == "<", let close = text[index...].firstIndex(of: ">") {
                let tag = text[text.index(after: index)..<close].trimmingCharacters(in: .whitespaces)
                let closing = tag.hasPrefix("/")
                let name = tag.drop { $0 == "/" }.prefix { $0.isLetter || $0.isNumber }.lowercased()
                if ["i", "b", "u", "font", "br", "rt", "rp", "c", "v", "lang", "ruby", "span", "p", "s", "em", "strong"]
                    .contains(name) || tag.first?.isNumber == true {
                    flush()
                    switch name {
                    case "i", "em": italic = max(italic + (closing ? -1 : 1), 0)
                    case "b", "strong": bold = max(bold + (closing ? -1 : 1), 0)
                    case "u": underline = max(underline + (closing ? -1 : 1), 0)
                    case "font":
                        if closing {
                            _ = colors.popLast()
                        } else {
                            colors.append(colorAttribute(tag))
                        }
                    case "br": buffer = "\n"
                        flush()
                    case "rt", "rp": skipping = max(skipping + (closing ? -1 : 1), 0)
                    default: break
                    }
                    index = text.index(after: close)
                    continue
                }
            }
            if character == "{", text[index...].hasPrefix("{\\"), let close = text[index...].firstIndex(of: "}") {
                flush()
                for tag in text[text.index(index, offsetBy: 2)..<close].split(separator: "\\") {
                    switch tag {
                    case "i1": italic += 1
                    case "i0": italic = 0
                    case "b1": bold += 1
                    case "b0": bold = 0
                    case "u1": underline += 1
                    case "u0": underline = 0
                    default: break
                    }
                }
                index = text.index(after: close)
                continue
            }
            buffer.append(character)
            index = text.index(after: index)
        }
        flush()
        return runs
    }

    /// The color of a <font color="..."> tag: "#RRGGBB", "#RGB" or a name.
    static func colorAttribute(_ tag: String) -> UInt32? {
        guard let range = tag.range(of: #"color\s*=\s*["']?([#\w]+)"#, options: [.regularExpression, .caseInsensitive]) else {
            return nil
        }
        let value = tag[range].split(separator: "=").last.map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
        } ?? ""
        return color(value)
    }

    static func color(_ value: String) -> UInt32? {
        let lower = value.lowercased()
        if lower.hasPrefix("#") {
            let hex = lower.dropFirst()
            if hex.count == 3 {
                let doubled = hex.map { "\($0)\($0)" }.joined()
                return UInt32(doubled, radix: 16)
            }
            return hex.count == 6 ? UInt32(hex, radix: 16) : nil
        }
        let names: [String: UInt32] = [
            "white": 0xFFFFFF, "black": 0x000000, "red": 0xFF0000, "lime": 0x00FF00, "green": 0x008000,
            "blue": 0x0000FF, "yellow": 0xFFFF00, "cyan": 0x00FFFF, "aqua": 0x00FFFF, "magenta": 0xFF00FF,
            "fuchsia": 0xFF00FF, "gray": 0x808080, "grey": 0x808080, "silver": 0xC0C0C0, "orange": 0xFFA500,
        ]
        return names[lower] ?? (lower.count == 6 ? UInt32(lower, radix: 16) : nil)
    }

    static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = text
        for (entity, value) in [("&nbsp;", "\u{00A0}"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""),
                                ("&apos;", "'"), ("&#39;", "'"), ("&lrm;", ""), ("&rlm;", ""), ("&amp;", "&")] {
            result = result.replacingOccurrences(of: entity, with: value, options: .caseInsensitive)
        }
        // Numeric references such as "&#233;" or "&#xE9;".
        while let range = result.range(of: #"&#[xX]?[0-9a-fA-F]+;"#, options: .regularExpression) {
            let body = result[range].dropFirst(2).dropLast()
            let scalar = body.lowercased().hasPrefix("x")
                ? UInt32(body.dropFirst(), radix: 16) : UInt32(body)
            result.replaceSubrange(range, with: scalar.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? "")
        }
        return result
    }
}
