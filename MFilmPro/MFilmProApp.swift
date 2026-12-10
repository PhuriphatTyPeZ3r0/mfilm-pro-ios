import SwiftUI

@main
struct MFilmProApp: App {
    var body: some Scene {
        WindowGroup {
            CameraScreen()
                .statusBarHidden(false)
        }
    }
}
