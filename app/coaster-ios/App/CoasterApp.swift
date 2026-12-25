import SwiftUI

@main struct CoasterApp: App {
    @State private var model = AppModel.shared
    var body: some Scene { WindowGroup { RootView().environment(model) } }
}
