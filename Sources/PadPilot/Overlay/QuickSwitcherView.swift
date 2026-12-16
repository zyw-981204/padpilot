import SwiftUI
import PadPilotCore

struct QuickLaunchChoice: Identifiable, Equatable {
    let id: String
    let label: String
    let shortcut: OrcaQuickCommand?
    let kind: OrcaCreationKind?
    static func choices(shortcuts: [OrcaQuickCommand], workspace: OrcaWorkspaceTarget) -> [Self] {
        var seen = Set<String>()
        let saved = shortcuts.filter { $0.isApplicable(to: workspace) && seen.insert($0.id).inserted }.map {
            Self(id: "shortcut:" + $0.id, label: $0.label, shortcut: $0, kind: nil)
        }
        return saved + OrcaCreationKind.allCases.map {
            Self(id: "builtin:" + $0.rawValue, label: $0.displayName, shortcut: nil, kind: $0)
        }
    }
}

final class QuickSwitcherModel: ObservableObject {
    @Published var page: QuickSwitcherPage {
        didSet { UserDefaults.standard.set(page.rawValue, forKey: "quickSwitcherPage") }
    }
    @Published var applications = QuickApplicationSelection()
    @Published var workspace: OrcaWorkspaceTarget?
    @Published var choices: [QuickLaunchChoice] = []
    @Published var choiceID: String?
    @Published var creating = false
    @Published var creationError: String?
    @Published var message: String?
    @Published var shortcuts: [OrcaQuickCommand]?
    init() {
        page = UserDefaults.standard.string(forKey: "quickSwitcherPage").flatMap(QuickSwitcherPage.init(rawValue:)) ?? .applications
    }
    var choice: QuickLaunchChoice? { choices.first { $0.id == choiceID } }
    func moveChoice(_ offset: Int) {
        guard !choices.isEmpty else { return }
        let index = choices.firstIndex { $0.id == choiceID } ?? 0
        choiceID = choices[max(0, min(choices.count - 1, index + offset))].id
    }
}

struct QuickSwitcherView: View {
    @ObservedObject var model: QuickSwitcherModel
    @ObservedObject var sessions: SessionBrowserModel
    var onChooseSession: (SessionEntry) -> Void
    var onChooseApp: (QuickApplicationEntry) -> Void
    var onCommand: (QuickSwitcherCommand) -> Void
    var onRefresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.workspace == nil ? "快速切换" : "新建 Orca 会话").font(.title2.bold())
                    Text(model.workspace == nil ? "切换应用、找到会话，或开始新的任务。" : "选择 Orca 快捷方式或启动一个空白会话。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Button(model.workspace == nil ? "取消" : "返回") { onCommand(.cancel) }.disabled(model.creating)
            }
            Picker("切换范围", selection: $model.page) {
                Text("应用").tag(QuickSwitcherPage.applications)
                Text("Orca 会话").tag(QuickSwitcherPage.sessions)
            }.pickerStyle(.segmented).disabled(model.workspace != nil || model.creating)
            if let workspace = model.workspace {
                creation(workspace)
            } else if model.page == .applications {
                applications
            } else {
                SessionBrowserView(model: sessions, onChoose: onChooseSession, onRefresh: onRefresh)
            }
            if let message = model.message {
                Text(message).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            footer
        }
        .padding(24)
    }

    private var applications: some View {
        VStack(spacing: 12) {
            TextField("搜索应用或常用窗口", text: $model.applications.search)
                .textFieldStyle(.roundedBorder).accessibilityLabel("搜索应用或常用窗口")
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 7) {
                        if model.applications.entries.isEmpty {
                            Text("没有匹配的应用。打开应用后会自动出现在这里。")
                                .foregroundStyle(.secondary).padding(36)
                        }
                        ForEach(model.applications.entries) { entry in
                            Button { onChooseApp(entry) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: entry.target.titlePattern == nil && entry.target.tabPattern == nil ? "app" : "macwindow")
                                        .font(.title3).foregroundStyle(.secondary)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(entry.name).font(.headline).lineLimit(1)
                                        Text(entry.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                    Spacer()
                                    if !entry.isAvailable { Text("不可用").font(.caption).foregroundStyle(.orange) }
                                }
                                .padding(12).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                .background(RoundedRectangle(cornerRadius: 9).fill(model.applications.selected?.id == entry.id
                                    ? Color.accentColor.opacity(0.13) : Color.secondary.opacity(0.06)))
                            }.buttonStyle(.plain).disabled(!entry.isAvailable).id(entry.id)
                                .accessibilityLabel("切换应用：\(entry.name)，\(entry.detail)")
                        }
                    }
                }
                .onChange(of: model.applications.selected?.id) { _, id in
                    if let id { proxy.scrollTo(id, anchor: .center) }
                }
            }
            HStack {
                Text("已打开的应用自动列出；常用窗口保留精确目标。")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("刷新", action: onRefresh)
            }
        }.frame(minHeight: 280)
    }

    private func creation(_ workspace: OrcaWorkspaceTarget) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("\(workspace.groupName) / \(workspace.name)", systemImage: "folder")
                .font(.headline).lineLimit(2)
            Text("将在这个工作区新建，已有会话继续保留。")
                .font(.callout).foregroundStyle(.secondary)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(model.choices) { choice in
                            Button { model.choiceID = choice.id } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: choice.shortcut == nil ? "terminal" : "bolt")
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(choice.label).font(.headline)
                                        Text(choice.shortcut == nil ? "终端会话" : "Orca 快捷方式").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if model.choiceID == choice.id { Image(systemName: "checkmark.circle.fill") }
                                }
                                .padding(14).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                .background(RoundedRectangle(cornerRadius: 9).fill(model.choiceID == choice.id
                                    ? Color.accentColor.opacity(0.13) : Color.secondary.opacity(0.06)))
                            }.buttonStyle(.plain).disabled(model.creating).id(choice.id)
                        }
                    }
                }
                .onChange(of: model.choiceID) { _, id in if let id { proxy.scrollTo(id, anchor: .center) } }
            }
            if model.shortcuts == nil {
                Text("暂时无法读取 Orca 快捷方式；可返回刷新，或选择下方的标准启动项。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if model.creating { ProgressView("正在创建，请稍候…") }
            if let error = model.creationError { Text(error).font(.callout).foregroundStyle(.orange) }
        }.frame(minHeight: 280)
    }

    private var footer: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.workspace != nil ? "↑ ↓ 选择   A 创建   B 返回" : "LB / RB 应用与会话   ↑ ↓ 选择   A 切换   B 返回")
                if model.page == .sessions && model.workspace == nil { Text("← → 项目   LT / RT 工作区   Y 新建") }
            }.font(.caption).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if model.page == .sessions && model.workspace == nil {
                Button("Y 新建") { onCommand(.create) }
                    .disabled(sessions.loading || sessions.error != nil || sessions.selection.creationWorkspace?.canCreate != true)
                    .help("先选择本机的具体工作区或其中一个会话")
            }
            Button(model.workspace == nil ? "切换" : "创建并切换") { onCommand(.confirm) }
                .buttonStyle(.borderedProminent).disabled(!canConfirm)
        }
    }
    private var canConfirm: Bool {
        if model.creating { return false }
        if model.workspace != nil { return model.choice != nil && model.creationError == nil }
        return model.page == .applications ? model.applications.selected?.isAvailable == true
            : !sessions.loading && sessions.error == nil && sessions.selection.selected?.isAvailable == true
    }
}
