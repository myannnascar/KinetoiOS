import SwiftUI

@main
struct FrameInterpolationLabApp: App {
    var body: some Scene {
        WindowGroup {
            TabView {
                NavigationStack { CapabilityView() }
                    .tabItem { Label("能力检测", systemImage: "cpu") }
                NavigationStack { InterpolationTestView() }
                    .tabItem { Label("插帧测试", systemImage: "wand.and.stars") }
            }
        }
    }
}
