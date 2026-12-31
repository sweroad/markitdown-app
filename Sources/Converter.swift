import AppKit
import NaturalLanguage
import PDFKit
import Vision

struct Conversion {
    let source: URL
    var saved: URL?
    var markdown = ""
    var note: String?
    var error: String?

    // Grov uppskattning: svensk text ger ungefär en token per 3,5 tecken.
    var tokens: Int { Int(Double(markdown.count) / 3.5) }
}

struct Failure: Error { let message: String }

/// Kör markitdown i en egen process, läser skannade sidor med Vision och sparar utan att skriva över.
final class Converter {
    static let images: Set = ["png", "jpg", "jpeg", "heic", "tif", "tiff", "bmp", "gif", "webp"]
    static let documents: Set = ["pdf", "docx", "pptx", "xlsx", "xls", "msg", "epub", "html", "htm", "csv", "txt", "md", "json", "xml", "ipynb", "zip"]
    static let python = "/opt/homebrew/bin/python3.14"

    private struct Reply: Decodable {
        let path: String
        let markdown, warning, error: String?
        let blank: [Int]?
    }

    /// All textigenkänning går hit, en i taget. Vision blockerar tråden och kan låsa sig
    /// om två anrop körs samtidigt från Swifts egna trådar.
    private let vision = DispatchQueue(label: "vision", qos: .userInitiated)
    private func onVision<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { done in vision.async { done.resume(returning: work()) } }
    }

    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false

    func cancel() {
        lock.withLock { cancelled = true; process?.terminate() }
    }

    private var isCancelled: Bool { lock.withLock { cancelled } }

    /// `folder` nil betyder bredvid originalet. `progress` får namnet på filen som bearbetas.
    func run(_ files: [URL], folder: URL?, progress: @escaping (String) -> Void) async -> [Conversion] {
        lock.withLock { cancelled = false }
        var results: [String: Conversion] = [:]
        var forEngine: [URL] = []
        var scans: [(file: URL, convert: () throws -> (String, String?))] = [] // Tas sist, så att vanliga filer slipper vänta.

        for file in files {
            let ext = file.pathExtension.lowercased()
            if (try? file.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                results[file.path] = Conversion(source: file, error: "Det här är en mapp. Dra in filerna i stället.")
            } else if Self.images.contains(ext) {
                scans.append((file, {
                    let text = try Self.recognize(VNImageRequestHandler(url: file))
                    if text.isEmpty { throw Failure(message: "Ingen text hittades i bilden.") }
                    return (text, "Texten är avläst från en bild. Kontrollera viktiga siffror.")
                }))
            } else if Self.documents.contains(ext) {
                forEngine.append(file)
            } else {
                let old = ["doc": "docx", "ppt": "pptx"][ext]
                results[file.path] = Conversion(source: file, error: old.map { "Äldre format. Spara filen som .\($0) först." } ?? "Filtypen stöds inte.")
            }
        }

        if !forEngine.isEmpty && !isCancelled {
            progress(forEngine[0].lastPathComponent)
            do {
                var done = 0
                try await engine(forEngine.map(\.path)) { reply in
                    let file = URL(fileURLWithPath: reply.path)
                    if reply.blank?.isEmpty == false {
                        scans.append((file, { try self.combine(reply, file) }))
                    } else {
                        results[reply.path] = self.finish(file, folder: folder) { try self.combine(reply, file) }
                    }
                    done += 1
                    if done < forEngine.count { progress(forEngine[done].lastPathComponent) }
                }
            } catch {
                let message = (error as? Failure)?.message ?? error.localizedDescription
                for file in forEngine where results[file.path] == nil && !scans.contains(where: { $0.file == file }) { results[file.path] = Conversion(source: file, error: message) }
            }
        }
        for scan in scans where !isCancelled {
            progress("\(scan.file.lastPathComponent) (textavläsning)")
            results[scan.file.path] = await onVision { self.finish(scan.file, folder: folder, scan.convert) }
        }
        let missing = isCancelled ? "Avbruten." : "Konverteringen avbröts oväntat."
        return files.map { results[$0.path] ?? Conversion(source: $0, error: missing) }
    }

    /// Laddar Python-biblioteken och Visions modell, som annars gör den första konverteringen långsam.
    func warmUp() async {
        try? await engine([]) { _ in }
        guard let context = CGContext(data: nil, width: 400, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 100))
        context.textPosition = CGPoint(x: 20, y: 35)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: "Uppvärmning", attributes: [.font: NSFont.systemFont(ofSize: 40)])), context)
        guard let image = context.makeImage() else { return }
        await onVision { _ = try? Self.recognize(VNImageRequestHandler(cgImage: image)) }
    }

    private func engine(_ paths: [String], reply: (Reply) -> Void) async throws {
        guard FileManager.default.isExecutableFile(atPath: Self.python) else {
            throw Failure(message: "Python 3.14 saknas. Kör: brew install python@3.14")
        }
        let script = Bundle.main.resourceURL!.appending(path: "engine/engine.py").path
        let output = Pipe()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: Self.python)
        // -B: skriv inga cachefiler i appen, det skulle bryta signaturen.
        p.arguments = ["-I", "-B", script] + paths
        p.standardOutput = output
        p.standardError = FileHandle.nullDevice
        try p.run()
        if !paths.isEmpty { lock.withLock { process = p } }
        for try await line in output.fileHandleForReading.bytes.lines {
            if let r = try? JSONDecoder().decode(Reply.self, from: Data(line.utf8)) { reply(r) }
        }
        p.waitUntilExit()
        if !paths.isEmpty { lock.withLock { process = nil } }
    }

    private func combine(_ reply: Reply, _ file: URL) throws -> (String, String?) {
        let blank = reply.blank ?? []
        guard !blank.isEmpty, let pdf = PDFDocument(url: file) else {
            if let text = reply.markdown { return (text, reply.warning) }
            throw Failure(message: reply.error ?? "Filen kunde inte konverteras.")
        }
        var pages: [String] = []
        for i in blank {
            if isCancelled { throw Failure(message: "Avbruten.") }
            let text = try autoreleasepool { () -> String in
                guard let page = pdf.page(at: i), let image = Self.render(page) else { return "" }
                return try Self.recognize(VNImageRequestHandler(cgImage: image))
            }
            if !text.isEmpty { pages.append("## Sida \(i + 1) (textavläst)\n\n\(text)") }
        }
        if pages.isEmpty {
            if let text = reply.markdown { return (text, nil) } // Sidorna var helt enkelt tomma.
            throw Failure(message: "Ingen läsbar text hittades, varken i filen eller i bilderna.")
        }
        // Avlästa sidor hamnar sist när resten av filen har vanlig text.
        let text = ([reply.markdown].compactMap { $0 } + pages).joined(separator: "\n\n")
        return (text, "\(pages.count) \(pages.count == 1 ? "sida är textavläst" : "sidor är textavlästa"). Kontrollera viktiga siffror.")
    }

    private func finish(_ file: URL, folder: URL?, _ convert: () throws -> (String, String?)) -> Conversion {
        var result = Conversion(source: file)
        do {
            (result.markdown, result.note) = try convert()
            result.saved = try Self.save(result.markdown, name: file.deletingPathExtension().lastPathComponent, in: folder ?? file.deletingLastPathComponent())
        } catch let e as Failure {
            result.error = e.message
        } catch {
            result.error = error.localizedDescription
        }
        return result
    }

    /// rapport.md, rapport (2).md och så vidare. `.withoutOverwriting` gör att en befintlig fil aldrig kan skrivas över.
    static func save(_ text: String, name: String, in folder: URL) throws -> URL {
        var n = 1
        while true {
            let url = folder.appending(path: n == 1 ? "\(name).md" : "\(name) (\(n)).md")
            do {
                try Data(text.utf8).write(to: url, options: .withoutOverwriting)
                return url
            } catch CocoaError.fileWriteFileExists {
                n += 1
            }
        }
    }

    private static func render(_ page: PDFPage) -> CGImage? {
        let box = page.bounds(for: .cropBox)
        let turned = page.rotation % 180 != 0
        let size = turned ? CGSize(width: box.height, height: box.width) : box.size
        let scale = min(300 / 72, 5000 / max(size.width, size.height)) // 300 dpi, men begränsa jättesidor.
        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(.white)
        context.fill(CGRect(x: 0, y: 0, width: context.width, height: context.height))
        context.scaleBy(x: scale, y: scale)
        page.draw(with: .cropBox, to: context)
        return context.makeImage()
    }

    private static func recognize(_ handler: VNImageRequestHandler) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["sv-SE", "en-US"]
        try handler.perform([request])
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        return DispatchQueue.main.sync { restoreSwedishLetters(text) } // NSSpellChecker hör hemma på huvudtråden.
    }

    /// Vision tappar ibland ringen över å ("paverkar"). Byt bara ord som inte finns i svenska ordlistan
    /// mot ett förslag med exakt samma bokstäver bortsett från prickar och ringar, och bara i svensk text.
    static func restoreSwedishLetters(_ text: String) -> String {
        guard NLLanguageRecognizer.dominantLanguage(for: text) == .swedish else { return text }
        func plain(_ s: String) -> String { s.folding(options: .diacriticInsensitive, locale: nil) }
        let checker = NSSpellChecker.shared
        var result = text as NSString
        var start = 0
        while start < result.length {
            let word = checker.checkSpelling(of: result as String, startingAt: start, language: "sv", wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
            guard word.location != NSNotFound, word.length > 0 else { break }
            let wrong = result.substring(with: word)
            let guesses = checker.guesses(forWordRange: word, in: result as String, language: "sv", inSpellDocumentWithTag: 0) ?? []
            if let right = guesses.first(where: { plain($0) == plain(wrong) }) {
                result = result.replacingCharacters(in: word, with: right) as NSString
            }
            start = NSMaxRange(word)
        }
        // "ar" (ytmåttet) godkänns av ordlistan men är i praktiken alltid ett feltolkat "år".
        return (result as String).replacingOccurrences(of: #"\bar\b"#, with: "år", options: .regularExpression)
    }
}
