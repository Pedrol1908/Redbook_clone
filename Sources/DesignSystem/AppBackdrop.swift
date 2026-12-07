import SwiftUI

/// 极淡的暖色渐变底。玻璃与 Material 需要有东西可以采样，
/// 纯 systemGroupedBackground 上叠玻璃会显得发灰发平。
struct AppBackdrop: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            Theme.Color.background
            LinearGradient(
                colors: [
                    Color(red: 1.00, green: 0.94, blue: 0.95),
                    Color(red: 0.96, green: 0.97, blue: 1.00)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .opacity(scheme == .dark ? 0.12 : 0.55)
        }
        .ignoresSafeArea()
    }
}
