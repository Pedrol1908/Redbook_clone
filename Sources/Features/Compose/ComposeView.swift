import PhotosUI
import SwiftUI
import UIKit

/// 发布：原生编辑器（图片 / 标题 / 正文 / 话题 / 草稿）。
/// 小红书的发布接口要创作服务平台的签名，App 里发不出去，
/// 所以「发布」是把内容填进官方创作服务平台的上传页，在那里点发布。
struct ComposeView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var model = ComposeViewModel()
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showPublish = false
    @State private var fillMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("图片") {
                    PhotosPicker(selection: $pickerItems, maxSelectionCount: 9, matching: .images) {
                        Label("选择图片（最多 9 张）", systemImage: "photo.on.rectangle.angled")
                    }

                    if !model.images.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: Theme.Spacing.s) {
                                ForEach(Array(model.images.enumerated()), id: \.offset) { pair in
                                    if let image = UIImage(data: pair.element) {
                                        Image(uiImage: image)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: 72, height: 72)
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                            .overlay(alignment: .topTrailing) {
                                                Button {
                                                    model.removeImage(at: pair.offset)
                                                } label: {
                                                    Image(systemName: "xmark.circle.fill")
                                                        .font(.system(size: 16))
                                                        .foregroundStyle(.white, .black.opacity(0.5))
                                                }
                                                .padding(2)
                                            }
                                    }
                                }
                            }
                        }
                    }
                }

                Section("标题") {
                    TextField("写个标题", text: $model.title)
                }

                Section("正文") {
                    TextEditor(text: $model.body)
                        .frame(minHeight: 120)
                }

                Section("话题") {
                    TextField("#话题，用空格分隔", text: $model.tagsText)
                }

                Section {
                    Button("存草稿") { model.saveDraft() }

                    Button("去官方发布页发布") { startPublish() }
                        .disabled(model.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } footer: {
                    Text("小红书的发布接口要创作服务平台的签名，App 里发不出去。这里会把标题和正文填进官方发布页，图片需要你在页面里再选一次。")
                }

                if !model.drafts.isEmpty {
                    Section("草稿") {
                        ForEach(model.drafts) { draft in
                            Button {
                                model.apply(draft)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(draft.title.isEmpty ? "（无标题）" : draft.title)
                                        .font(Theme.Typography.body)
                                        .foregroundStyle(Theme.Color.primaryText)
                                    Text(draft.updatedAt, style: .relative)
                                        .font(Theme.Typography.meta)
                                        .foregroundStyle(Theme.Color.secondaryText)
                                }
                            }
                            .buttonStyle(.plain)
                            .swipeActions {
                                Button("删除", role: .destructive) {
                                    model.delete(draft)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("发布")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: pickerItems) { _, items in
                Task { await load(items) }
            }
            .task { model.loadDrafts() }
            .overlay(alignment: .top) {
                if let toast = model.toastText {
                    Text(toast)
                        .font(Theme.Typography.meta)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.black.opacity(0.7), in: Capsule())
                        .padding(.top, Theme.Spacing.m)
                }
            }
            .sheet(isPresented: $showPublish) { publishSheet }
        }
    }

    private var publishSheet: some View {
        NavigationStack {
            VStack(spacing: 0) {
                WebViewHost(bridge: environment.webBridge)
                    .onAppear { environment.webBridge.userFacingActive = true }
                    .onDisappear { environment.webBridge.userFacingActive = false }

                if let fillMessage {
                    Text(fillMessage)
                        .font(Theme.Typography.meta)
                        .foregroundStyle(Theme.Color.secondaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                        .background(Theme.Color.surface)
                }
            }
            .navigationTitle("官方发布页")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("重新填入") { Task { await fill() } }
                        .font(Theme.Typography.meta)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { showPublish = false }
                }
            }
        }
    }

    private func load(_ items: [PhotosPickerItem]) async {
        for item in items {
            if let data = try? await item.loadTransferable(type: Data.self) {
                model.addImage(data)
            }
        }
    }

    private func startPublish() {
        Task {
            _ = await environment.webBridge.loadPage("https://creator.xiaohongshu.com/publish/publish")
            showPublish = true
            await fill()
        }
    }

    /// 把标题 / 正文填进官方页面的输入框；图片走 DataTransfer 注入（页面没有文件输入框就跳过）
    private func fill() async {
        let raw = await environment.webBridge.fillPublishPage(title: model.title, body: model.publishBody)
        var message = "标题/正文没找到可填的输入框，请在页面里手动填。"
        if let data = raw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let filled = obj["filled"] as? Int {
            if filled > 0 {
                message = "已填入 \(filled) 个输入框，确认后点页面里的发布。"
            }
        }

        if !model.images.isEmpty {
            let base64 = model.images.map { $0.base64EncodedString() }
            let names = (0..<base64.count).map { "xhsclone-\($0).jpg" }
            let imageRaw = await environment.webBridge.injectPublishImages(base64Images: base64, names: names)
            if let data = imageRaw.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let ok = obj["ok"] as? Bool, ok {
                message += " 图片已注入文件选择框。"
            } else {
                message += " 图片需要你在页面里点「上传图文」后手动选。"
            }
        }

        fillMessage = message
    }
}
