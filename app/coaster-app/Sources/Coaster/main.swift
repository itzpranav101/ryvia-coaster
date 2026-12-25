import SwiftUI

if let flag = CommandLine.arguments.firstIndex(of: "--render-screenshots") {
    let next = flag + 1
    let path = next < CommandLine.arguments.count ? CommandLine.arguments[next] : "Screenshots"
    MainActor.assumeIsolated {
        ScreenshotRenderer.run(folder: URL(fileURLWithPath: path, isDirectory: true))
    }
} else {
    CoasterApp.main()
}
