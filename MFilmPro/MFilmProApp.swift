import SwiftUI

@main
struct MFilmProApp: App {
    private var isRunningUnitTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    var body: some Scene {
        WindowGroup {
            if isRunningUnitTests {
                Color.black.ignoresSafeArea()
            } else {
                CameraScreen()
                    .statusBarHidden(false)
            }
        }
    }
}
