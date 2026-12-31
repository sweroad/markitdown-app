import AppKit

@main
enum Main {
    static func main() {
        // Testläge utan gränssnitt: "Till Markdown" --convert utmapp fil...
        let args = CommandLine.arguments
        if args.count > 3, args[1] == "--convert" {
            Task.detached {
                let files = args.dropFirst(3).map { URL(fileURLWithPath: $0) }
                for r in await Converter().run(files, folder: URL(fileURLWithPath: args[2]), progress: { _ in }) {
                    print(r.source.lastPathComponent, r.saved?.lastPathComponent ?? "-", r.error ?? r.note ?? "", separator: " | ")
                }
                exit(0)
            }
            dispatchMain()
        }
        MainActor.assumeIsolated {
            let delegate = AppDelegate()
            NSApplication.shared.delegate = delegate
            withExtendedLifetime(delegate) { NSApplication.shared.run() }
        }
    }
}
