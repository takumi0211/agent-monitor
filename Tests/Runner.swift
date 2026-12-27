import Foundation

@main @MainActor
struct Runner {
    static func main() throws {
        try AgyChecks.main()
        try EventChecks.run()
        try LunaCheck.run()
        NavigationChecks.run()
        try MonitorChecks.run()
        try WorkChecks.run()
        if CommandLine.arguments.contains("--ui") { WindowChecks.run() }
        if CommandLine.arguments.contains("--local") { Checks.main() }
    }
}
