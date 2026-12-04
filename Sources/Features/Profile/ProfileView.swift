import SwiftUI

struct ProfileView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showWebSource = false

    var body: some View {
        @Bindable var settings = environment.settings

        NavigationStack {
            List {
                Section("数据源") {
                    Toggle("使用本地样例数据", isOn: $settings.useFixtures)
                        .onChange(of: settings.useFixtures) { _, _ in
                            environment.reloadDataSource()
                        }
                    LabeledContent("中转服务", value: settings.relayBaseURL.host() ?? "-")
                    Text("JustOneAPI Token 只放在中转服务里，客户端不持有。详见 Tools/relay-worker.js")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                }

                Section("小红书网页数据源") {
                    Button("打开网页并登录") { showWebSource = true }
                    Text("借官方网页的登录态与签名取数据：先在网页里登录小红书账号，再用底部按钮验证首页 / 搜索 / 详情 / 评论能否取到。")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                }

                Section("外观") {
                    Toggle("关闭玻璃效果", isOn: $settings.prefersReducedGlass)
                    Text("玻璃只用于导航层与浮层；开启后会退回不透明 Material。")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                }

                Section("关于") {
                    LabeledContent("版本", value: "0.1.0 (M4)")
                    LabeledContent("接口来源", value: "JustOneAPI 只读四接口")
                    LabeledContent("设计规范", value: "iOS 26 Liquid Glass")
                }

                Section("本版本范围") {
                    Text("只读浏览：搜索 / 笔记详情 / 评论。发布、私信、点赞需要登录态，不在当前版本。")
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                }
            }
            .navigationTitle("我")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showWebSource) {
                WebSourceView()
            }
        }
    }
}
