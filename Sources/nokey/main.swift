import AppKit
import NokeyCore

umask(0o077)
let options = Array(CommandLine.arguments.dropFirst())
if options == ["--catalog"] {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    FileHandle.standardOutput.write(try encoder.encode(Provider.all))
} else if options.isEmpty || options == ["--mcp"] {
    MainActor.assumeIsolated {
        let mcp = !options.isEmpty
        let application = NSApplication.shared
        application.setActivationPolicy(mcp ? .accessory : .regular)
        let delegate = Application(mcp: mcp)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
} else {
    FileHandle.standardError.write(Data("Usage: nokey [--catalog | --mcp]\n".utf8))
    exit(64)
}
