import SwiftUI
import UIKit

/// "Local Network is off" and the way to fix it, for the Devices tab and the
/// pairing sheet. Open Settings lands on Settings › ClipLink, which has the
/// Local Network switch.
struct LocalNetworkOffNotice: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label {
                Text("Local Network is off")
                    .font(.headline)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange)
            }
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            } label: {
                Label("Open Settings", systemImage: "gear")
            }
            .buttonStyle(.bordered)
        }
    }
}
