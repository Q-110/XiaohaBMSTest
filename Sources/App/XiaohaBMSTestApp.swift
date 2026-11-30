import SwiftUI

/**
 * 小哈天邦达 BMS 独立蓝牙探测应用入口
 */
@main
struct XiaohaBMSTestApp: App {
    @StateObject private var probeManager = BMSProbeManager()

    var body: some Scene {
        WindowGroup {
            ScanListView(probeManager: probeManager)
                .preferredColorScheme(.dark)
        }
    }
}
