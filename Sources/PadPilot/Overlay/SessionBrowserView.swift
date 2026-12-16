import SwiftUI
import PadPilotCore

final class SessionBrowserModel: ObservableObject {
    @Published var selection = SessionSelection()
    @Published var loading = true
    @Published var error: String?
    @Published var notice: String?
    @Published var updatedAt: Date?
    @Published var message: String?

    func beginLoading(reset: Bool = false) {
        if reset { selection = SessionSelection() }
        loading = selection.groups.isEmpty
        error = nil; message = nil
    }
    func receive(_ groups: [SessionGroup], error: String?, notice: String?) {
        if error == nil { selection.refresh(groups); updatedAt = Date() }
        self.error = error; self.notice = notice; loading = false
    }
}

struct SessionBrowserView: View {
    @ObservedObject var model: SessionBrowserModel
    var onChoose: (SessionEntry) -> Void
    var onRefresh: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            TextField("搜索所有分组的会话", text: $model.selection.search)
                .textFieldStyle(.roundedBorder).accessibilityLabel("搜索所有会话")
            if let current = model.selection.current {
                HStack(spacing: 6) {
                    Image(systemName: "location.fill")
                    Text("当前：\(current.name)").lineLimit(1)
                    Spacer(minLength: 0)
                }.font(.caption).foregroundStyle(.secondary)
            }
            if model.loading {
                ProgressView("正在读取 Orca 会话…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = model.error {
                VStack(spacing: 12) {
                    Text(error).foregroundStyle(.secondary)
                    Button("重试", action: onRefresh)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    ScrollView {
                        VStack(spacing: 5) {
                            ForEach(model.selection.groups) { group in
                                VStack(alignment: .leading, spacing: 3) {
                                Button { model.selection.selectGroup(group.id) } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: group.id == SessionGroup.recentID ? "clock" : "folder")
                                        Text(group.name).lineLimit(2).multilineTextAlignment(.leading)
                                        Spacer(minLength: 0)
                                        Text("\(group.entries.count)").font(.caption).foregroundStyle(.secondary)
                                    }
                                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                    .background(RoundedRectangle(cornerRadius: 8).fill(
                                        model.selection.group?.id == group.id ? Color.accentColor.opacity(0.13) : .clear))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("分组：\(group.name)，\(group.entries.count) 个会话")
                                if model.selection.group?.id == group.id && group.id != SessionGroup.recentID {
                                    ForEach(group.workspaces) { workspace in
                                        Button { model.selection.selectWorkspace(workspace.id) } label: {
                                            HStack {
                                                Text(workspace.name).lineLimit(2).multilineTextAlignment(.leading)
                                                Spacer(minLength: 2)
                                                Text("\(workspace.entries.count)").foregroundStyle(.secondary)
                                            }.padding(.vertical, 7).padding(.horizontal, 10)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .background(RoundedRectangle(cornerRadius: 7).fill(
                                                    model.selection.workspaceID == workspace.id ? Color.accentColor.opacity(0.12) : .clear))
                                        }.buttonStyle(.plain).font(.caption).padding(.leading, 20)
                                            .accessibilityLabel("工作区：\(workspace.name)，\(workspace.entries.count) 个会话")
                                    }
                                }
                                }
                            }
                        }
                    }.frame(width: 174)
                    Divider()
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 7) {
                                if model.selection.entries.isEmpty {
                                    Text(model.selection.search.isEmpty ? "这个分组暂无会话，选择其他分组即可。" : "没有匹配的会话。")
                                        .foregroundStyle(.secondary).padding(.vertical, 38)
                                        .frame(maxWidth: .infinity)
                                }
                                ForEach(model.selection.sections) { section in
                                    VStack(alignment: .leading, spacing: 7) {
                                        if model.selection.group?.id != SessionGroup.recentID && model.selection.search.isEmpty {
                                            Text("\(section.name) · \(section.entries.count)")
                                                .font(.caption.bold()).foregroundStyle(.secondary).padding(.top, 8)
                                        }
                                        if section.entries.isEmpty && model.selection.group?.id != SessionGroup.recentID {
                                            Text("尚无已打开的终端会话").font(.caption).foregroundStyle(.secondary).padding(10)
                                        }
                                        ForEach(section.entries) { entry in sessionRow(entry).id(entry.id) }
                                    }
                                }
                            }
                        }
                        .onChange(of: model.selection.selected?.id) { _, id in
                            if let id { proxy.scrollTo(id, anchor: .center) }
                        }
                    }
                }
            }
            HStack {
                Text(model.message ?? model.notice ?? "每 2 秒自动更新；保留选中项和已有顺序。")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer()
                Button("刷新", action: onRefresh).disabled(model.loading)
            }
        }
        .frame(minHeight: 280)
    }

    private func sessionRow(_ entry: SessionEntry) -> some View {
        Button { onChoose(entry) } label: {
            HStack(spacing: 10) {
                Image(systemName: "terminal").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 5) {
                    Text(entry.name).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                    Text(entry.detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if let alias = entry.favoriteName, alias != entry.name {
                        Text("收藏名：\(alias)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if !entry.isAvailable {
                    Text("已关闭").font(.caption).foregroundStyle(.orange)
                } else if entry.isCurrent {
                    Text("当前").font(.caption).foregroundStyle(.secondary)
                } else if let usedAt = entry.lastUsed {
                    Text(Date(timeIntervalSince1970: usedAt), style: .relative)
                        .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            .background(RoundedRectangle(cornerRadius: 9).fill(
                model.selection.selected?.id == entry.id ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(
                model.selection.selected?.id == entry.id ? Color.accentColor.opacity(0.5) : .clear))
        }
        .buttonStyle(.plain)
        .disabled(!entry.isAvailable)
        .accessibilityLabel("选择会话：\(entry.name)，\(entry.detail)")
    }
}
