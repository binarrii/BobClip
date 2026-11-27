import AppShell

@main
@MainActor
struct BobClipAppEntry {
    static func main() {
        AppShellBootstrap.run()
    }
}
