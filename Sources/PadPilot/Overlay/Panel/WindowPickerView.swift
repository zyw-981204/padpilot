import SwiftUI
import PadPilotCore

struct WindowPickerView: View {
    @ObservedObject var state: AppState
    let mode: TargetPickerMode
    var onScan: () -> Void
    var onSave: (DiscoveredTarget, String) -> Bool
    @Environment(\.dismiss) private var dismiss
    @StateObject private var browser = SessionBrowserModel()
    @State private var orcaSource = true
    @State private var search = ""
    @State private var specific = true
    @State private var selected: DiscoveredTarget?
    @State private var name = ""

    private var candidates: [DiscoveredTarget] {
        state.discovered.filter {
            $0.orcaSession == nil && $0.isWholeApp != specific && (search.isEmpty ||
                "\($0.appName) \($0.title)".localizedCaseInsensitiveContains(search))
        }.sorted { "\($0.appName) \($0.title)".localizedStandardCompare("\($1.appName) \($1.title)") == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(mode.title).font(.title2.bold())
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let selected {
                Text(selected.isWholeApp ? selected.appName : selected.title).font(.headline).lineLimit(2)
                Text("\(selected.appName) · \(selected.detail)").font(.subheadline).foregroundStyle(.secondary)
                TextField("会话名称", text: $name).textFieldStyle(.roundedBorder).accessibilityLabel("会话名称")
                HStack {
                    Button("重新选择") { self.selected = nil }
                    Spacer()
                    Button("保存会话") { _ = onSave(selected, name) }
                        .buttonStyle(.borderedProminent)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } else {
                Picker("会话来源", selection: $orcaSource) {
                    Text("Orca 会话").tag(true)
                    Text("其他窗口 / 应用").tag(false)
                }.pickerStyle(.segmented)
                if orcaSource {
                    SessionBrowserView(model: browser, onChoose: { choose(.session($0)) }, onRefresh: scan)
                        .frame(height: 360)
                    Text("选择后可命名并收藏；临时切换请用首页「快速选择」。")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    nativeCandidates
                }
            }
            if let message = state.scanMessage {
                Text(message).foregroundStyle(.orange).font(.subheadline)
            }
        }
        .padding(24).frame(width: selected == nil && orcaSource ? 760 : 570)
        .onAppear {
            state.isBrowsingSessions = true
            if case .replace(_, let target) = mode {
                orcaSource = target.orca != nil
                specific = target.titlePattern != nil || target.tabPattern != nil
            }
            scan()
        }
        .onDisappear { state.isBrowsingSessions = false }
        .onChange(of: state.isLoadingOrca) { _, loading in
            if !loading { browser.receive(state.sessionGroups, error: state.orcaError, notice: state.sessionCatalogNotice) }
        }
    }

    private var nativeCandidates: some View {
        VStack(spacing: 12) {
            Picker("切换范围", selection: $specific) {
                Text("整个应用").tag(false)
                Text("具体窗口或标签页").tag(true)
            }.pickerStyle(.segmented)
            TextField("搜索应用或窗口", text: $search).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(spacing: 8) {
                    if state.isScanning {
                        ProgressView("正在查找已打开的应用…").padding(30)
                    } else if candidates.isEmpty {
                        Text("没有找到目标。请先打开对应应用或窗口，再刷新。")
                            .foregroundStyle(.secondary).padding(30)
                    } else {
                        ForEach(candidates) { item in
                            Button { choose(item) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: item.isWholeApp ? "app" : "macwindow")
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(item.isWholeApp ? item.appName : item.title).font(.headline).lineLimit(2)
                                        Text("\(item.appName) · \(item.detail)").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                    }
                                    Spacer()
                                    Text("选择").foregroundStyle(Color.accentColor)
                                }
                                .padding(12).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.06)))
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }.frame(minHeight: 220, maxHeight: 380)
            HStack { Spacer(); Button("刷新", action: scan).disabled(state.isScanning) }
        }
    }

    private func choose(_ item: DiscoveredTarget) {
        selected = item
        if case .replace(_, let expected) = mode { name = expected.label }
        else { name = item.windowTarget.label }
    }

    private func scan() { browser.beginLoading(); onScan() }
}
