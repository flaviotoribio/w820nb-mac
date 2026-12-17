import AppKit

let arguments = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-psn") }

MainActor.assumeIsolated {
    if arguments == [CLI.helperArgument] {
        CLI.runHelper()
    } else if !arguments.isEmpty {
        CLI.run(Array(arguments))
    }
    let controller = MenuBarController()
    controller.start()
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(controller) { app.run() }
}
