import SwiftUI
import AppKit
import TokeiUpdateSecurity

final class ProjectTrailStore: ObservableObject {
    @Published private(set) var index: TrailProjectIndex?
    @Published private(set) var ports: [String: [Int]] = [:]
    @Published private(set) var loading = false
    @Published private(set) var failed = false
    private var loadingCached = false
    private var refreshPending = false

    func load(preferCache: Bool = false) {
        if loading {
            if !preferCache && loadingCached { refreshPending = true }
            return
        }
        loading = true
        failed = false
        loadingCached = preferCache
        DispatchQueue.global(qos: .utility).async {
            var args = ["--projects", "--stream-ports"]
            if preferCache { args.append("--prefer-cache") }
            var receivedRows = false
            let result = DataLoader.runScriptRaw(args: args, timeout: 90) { pipe in
                ProjectTrailOutput.readPorts(from: pipe) { data in
                    guard let rows = try? JSONDecoder().decode([TrailProject].self, from: data) else { return }
                    let index = TrailProjectIndex(rows)
                    receivedRows = true
                    DispatchQueue.main.async {
                        if !self.ports.isEmpty { self.ports = [:] }
                        self.index = index
                    }
                }
            }
            let ports = result.stdoutData.isEmpty ? [:] : try? JSONDecoder().decode([String: [Int]].self, from: result.stdoutData)
            let success = receivedRows && result.exitCode == 0 && !result.timedOut && ports != nil
            DispatchQueue.main.async {
                if success, let ports, !ports.isEmpty { self.ports = ports }
                self.loading = false
                if self.refreshPending {
                    self.refreshPending = false
                    self.load()
                } else if !success {
                    self.failed = true
                }
            }
        }
    }
}


struct ProjectTrailView: View {
    @ObservedObject var store: ProjectTrailStore
    var measuring = false
    @State private var query = ""
    @State private var lastFailedAt: Date?
    @AppStorage("pinnedProjects") private var pinnedRaw = ""

    private var pinned: Set<String> {
        Set(pinnedRaw.split(separator: "\n").map(String.init))
    }

    private func togglePin(_ path: String) {
        var s = pinned
        if s.contains(path) { s.remove(path) } else { s.insert(path) }
        pinnedRaw = s.sorted().joined(separator: "\n")
    }

    private var filtered: [TrailProject] {
        let q = query.lowercased()
        let list = q.isEmpty ? projects : projects.filter {
            $0.name.lowercased().contains(q) || $0.path.lowercased().contains(q)
        }
        return list.sorted { a, b in
            let ap = pinned.contains(a.path), bp = pinned.contains(b.path)
            if ap != bp { return ap }
            return a.last_active > b.last_active
        }
    }

    private enum Group: String, CaseIterable { case attention, pinned, today, week, earlier, dormant }

    private func group(for p: TrailProject) -> Group {
        if p.status?.needsAttention == true { return .attention }
        if pinned.contains(p.path) { return .pinned }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        guard let d = Self.parseDate(p.last_active) else { return .dormant }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: today).day ?? 999
        if days == 0 { return .today }
        if days <= 7 { return .week }
        if days > 14 { return .dormant }
        return .earlier
    }

    private func groupLabel(_ g: Group) -> String {
        switch g {
        case .attention: return L("待我判断")
        case .pinned: return L("置顶")
        case .today: return L("今天")
        case .week: return L("本周")
        case .earlier: return L("更早")
        case .dormant: return L("沉睡")
        }
    }

    var body: some View {
        let pins = pinned
        LazyVStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                searchBar
                Button { store.load() } label: {
                    if store.loading && store.index != nil {
                        ProgressView().controlSize(.small).frame(width: 24, height: 24)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: Theme.fontSize(10), weight: .medium))
                            .foregroundStyle(Theme.tTertiary)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.primary.opacity(0.06)))
                            .contentShape(Circle())
                    }
                }
                .buttonStyle(.plain)
                .tip(L("刷新"))
            }
            attentionSummary
            if loading || cached == nil {
                HStack { Spacer(); ProgressView().controlSize(.small); Spacer() }
                    .frame(height: 120)
            } else if let index = store.index {
                let display = index.display(query: query, pins: pins)
                if display.groups.isEmpty {
                    HStack { Spacer(); Text(L("无匹配项目")).font(.system(size: Theme.fontSize(11))).foregroundStyle(Theme.tTertiary); Spacer() }
                        .frame(height: 80)
                }
                ForEach(TrailProjectIndex.Group.allCases, id: \.self) { g in
                    if let items = display.groups[g], !items.isEmpty {
                        sectionHeader(groupLabel(g), dormant: g == .dormant)
                        ForEach(items) { p in
                            projectRow(p, isPinned: g == .pinned, daysAgo: display.ages[p.last_active])
                        }
                    }
                }
                if !display.groups.isEmpty { footer(count: index.count, earliest: display.earliest) }
            }
        }
        .onAppear {
            if cached == nil || cached?.isEmpty == true { loadData() }
        }
    }

    var searchBar: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: Theme.fontSize(10), weight: .medium))
                .foregroundStyle(Theme.tTertiary)
            TextField(L("搜索项目…"), text: $query)
                .font(.system(size: Theme.fontSize(11)))
                .textFieldStyle(.plain)
                .foregroundStyle(Theme.tPrimary)
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: Theme.fontSize(10))).foregroundStyle(Theme.tTertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color.primary.opacity(0.06)))
    }

    func sectionHeader(_ title: String, dormant: Bool = false) -> some View {
        HStack(spacing: 5) {
            if dormant {
                Text("💤").font(.system(size: Theme.fontSize(10)))
            }
            if title == L("待我判断") {
                Text("🧑‍⚖️").font(.system(size: Theme.fontSize(10)))
            }
            Text(title)
                .font(.system(size: Theme.fontSize(11), weight: .semibold))
                .foregroundStyle(dormant ? Theme.tTertiary : Theme.tSecondary)
        }
        .padding(.top, 4)
    }

    func projectRow(_ p: TrailProject, isPinned: Bool, daysAgo: Int?) -> some View {
        HStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: Theme.fontSize(10), weight: .medium))
                        .foregroundStyle(Theme.claude.opacity(0.8))
                    Text(p.name)
                        .font(.system(size: Theme.fontSize(12), weight: .semibold))
                        .foregroundStyle(Theme.tPrimary)
                        .lineLimit(1)
                    ForEach(p.tools, id: \.self) { t in
                        Circle().fill(toolColor(t)).frame(width: 5, height: 5)
                    }
                }
                Text(abbreviatePath(p.path))
                    .font(.system(size: Theme.fontSize(9), design: .monospaced))
                    .foregroundStyle(Theme.tTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let s = p.status {
                    statusBlock(s)
                }
                HStack(spacing: 6) {
                    Text(Fmt.relativeDate(p.last_active, days: daysAgo))
                        .font(.system(size: Theme.fontSize(9))).foregroundStyle(Theme.tTertiary)
                    Text("·").foregroundStyle(Theme.tTertiary).font(.system(size: Theme.fontSize(9)))
                    Text("\(p.sessions) sessions")
                        .font(.system(size: Theme.fontSize(9))).foregroundStyle(Theme.tTertiary)
                    Text("·").foregroundStyle(Theme.tTertiary).font(.system(size: Theme.fontSize(9)))
                    Text(nativeMoney(p.cost, p.cost_cny))
                        .font(.system(size: Theme.fontSize(9), weight: .medium)).foregroundStyle(Theme.tSecondary)
                    if !p.top_model.isEmpty {
                        Text(L10n.data(p.top_model))
                            .font(.system(size: Theme.fontSize(8), design: .monospaced))
                            .foregroundStyle(Theme.tTertiary)
                            .lineLimit(1)
                    }
                }
                if let ports = store.ports[p.path] ?? p.ports, !ports.isEmpty {
                    ScrollView(.horizontal, showsIndicators: ports.count > 4) {
                        HStack(spacing: 5) {
                            ForEach(ports, id: \.self) { port in
                                Button {
                                    if let url = URL(string: "http://localhost:\(port)") {
                                        NSWorkspace.shared.open(url)
                                    }
                                } label: {
                                    HStack(spacing: 3) {
                                        Circle().fill(.green).frame(width: 5, height: 5)
                                        Text("localhost:\(port)")
                                            .font(.system(size: Theme.fontSize(9), weight: .medium, design: .monospaced))
                                            .foregroundStyle(Theme.hermes)
                                            .lineLimit(1)
                                    }
                                    .fixedSize(horizontal: true, vertical: false)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Capsule().fill(Theme.hermes.opacity(0.12)))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .frame(height: 22)
                }
            }
            Spacer(minLength: 4)
            Button { togglePin(p.path) } label: {
                Image(systemName: isPinned ? "star.fill" : "star")
                    .font(.system(size: Theme.fontSize(10), weight: .medium))
                    .foregroundStyle(isPinned ? Theme.qoder : Theme.tTertiary)
            }
            .buttonStyle(.plain)
            .tip(isPinned ? L("取消置顶") : L("置顶"))
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.primary.opacity(0.04)))
        .contentShape(Rectangle())
        .onTapGesture { openInITerm(p.path) }
        .contextMenu {
            if p.status != nil {
                Button(L("打开 STATUS.md")) { openFile(p.path, "STATUS.md") }
                Button(L("打开 ACCEPTANCE.md")) { openFile(p.path, "ACCEPTANCE.md") }
                Button(L("打开 DECISIONS.md")) { openFile(p.path, "DECISIONS.md") }
                Divider()
            }
            Button(L("在终端打开")) { openInTerminal(p.path) }
            Button(L("在 Ghostty 打开")) { openInGhostty(p.path) }
            Button(L("在 iTerm 打开")) { openInITerm(p.path) }
            Divider()
            Button(L("在 Finder 中显示")) { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: p.path) }
            Button(L("用 VS Code 打开")) { openInVSCode(p.path) }
            Divider()
            Button(L("复制路径")) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(p.path, forType: .string)
            }
        }
    }

    // MARK: - henry-hq 状态

    @ViewBuilder
    var attentionSummary: some View {
        let tracked = projects.compactMap(\.status)
        let needs = tracked.reduce(0) { $0 + $1.needs_you.count }
        let blocked = tracked.reduce(0) { $0 + $1.blocked.count }
        let failing = tracked.filter { !$0.verify_failed.isEmpty }.count
        if !tracked.isEmpty {
            HStack(spacing: 6) {
                statusChip(L("❓ %@ 待判断", needs), needs > 0 ? Theme.qoder : Theme.tTertiary)
                statusChip(L("⛔ %@ 阻塞", blocked), blocked > 0 ? Theme.zed : Theme.tTertiary)
                statusChip(failing > 0 ? L("✗ %@ 验收失败", failing) : L("✓ 验收无失败"),
                           failing > 0 ? Theme.zed : Theme.hermes)
                Spacer(minLength: 0)
            }
            .help(L("来自已接入 henry-hq 的 %@ 个项目（STATUS.md / .hq/verify.json）", tracked.count))
        }
    }

    func statusBlock(_ s: TrailStatus) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                if !s.theme.isEmpty {
                    statusChip(s.value.isEmpty ? s.theme : "\(s.theme) · \(s.value)", Theme.tSecondary)
                }
                if s.state != "active" {
                    statusChip(s.state == "parked" ? L("搁置") : s.state, Theme.tTertiary)
                }
                if !s.needs_you.isEmpty { statusChip("❓\(s.needs_you.count)", Theme.qoder) }
                if !s.blocked.isEmpty { statusChip("⛔\(s.blocked.count)", Theme.zed) }
                if s.verify_total > 0 {
                    let ok = s.verify_failed.isEmpty
                    statusChip("\(ok ? "✓" : "✗") \(s.verify_passed)/\(s.verify_total)", ok ? Theme.hermes : Theme.zed)
                        .help(ok ? L("机器验收全部通过 · %@", s.verify_at) : L("未通过：%@", s.verify_failed.joined(separator: ", ")))
                }
                if s.answered > 0 { statusChip(L("已答复 %@", s.answered), Theme.tTertiary) }
                if s.gate_gave_up_24h > 0 {
                    statusChip(L("闸门放弃 %@", s.gate_gave_up_24h), Theme.zed)
                        .help(L("近 24 小时 agent 两次没能通过验收闸门，被迫放行"))
                }
            }
            if !s.summary.isEmpty {
                Text(s.summary)
                    .font(.system(size: Theme.fontSize(10)))
                    .foregroundStyle(Theme.tSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array((s.blocked.map { "⛔ " + $0 } + s.needs_you.map { "❓ " + $0 }).prefix(3).enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.system(size: Theme.fontSize(9.5)))
                    .foregroundStyle(Theme.tTertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.top, 2)
    }

    func statusChip(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: Theme.fontSize(9), weight: .semibold))
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
    }

    func openFile(_ dir: String, _ name: String) {
        NSWorkspace.shared.open(URL(fileURLWithPath: dir).appendingPathComponent(name))
    }

    var footer: some View {
        let earliest = projects.compactMap({ Self.parseDate($0.last_active) }).min()
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        let earliestStr = earliest.map { fmt.string(from: $0) } ?? "?"
        return Text(L("共 %@ 个项目 · 最远 %@", projects.count, earliestStr))
            .font(.system(size: Theme.fontSize(9))).foregroundStyle(Theme.tTertiary)
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
    }

    // MARK: - Helpers

    func toolColor(_ t: String) -> Color {
        switch t {
        case "claude": return Theme.claude
        case "codex": return Theme.codex
        case "grok": return Theme.grok
        case "hermes": return Theme.hermes
        case "zcode": return Theme.zcode
        case "mimocode": return Theme.mimocode
        case "deveco": return Theme.deveco
        case "pi": return Theme.pi
        case "prime_agent": return Theme.primeAgent
        case "workbuddy": return Theme.workbuddy
        case "workbuddy_ai": return Theme.workbuddyAI
        case "codebuddy": return Theme.codebuddy
        case "deepseek_harness": return Theme.deepseekHarness
        case "opencode": return Theme.opencode
        case "kimicode": return Theme.kimicode
        case "musecode": return Theme.musecode
        case "cmdcode": return Theme.cmdcode
        case "copilot": return Theme.copilot
        case "devin": return Theme.devin
        case "minimax": return Theme.minimax
        default: return Theme.tTertiary
        }
    }

    func abbreviatePath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) { return "~" + path.dropFirst(home.count) }
        return path
    }

    func openInTerminal(_ path: String) {
        let command = "cd -- \(ShellEscaping.singleQuoted(path))"
        runAppleScript(
            """
            on run argv
                tell application "Terminal"
                    do script (item 1 of argv)
                    activate
                end tell
            end run
            """,
            argument: command
        )
    }

    func openInGhostty(_ path: String) {
        let escaped = ShellEscaping.singleQuoted(path)
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["ghostty", "-e", "/bin/zsh", "-c", "cd -- \(escaped) && exec zsh"]
        try? proc.run()
    }

    func openInITerm(_ path: String) {
        let shellCommand = "cd -- \(ShellEscaping.singleQuoted(path)) && exec /bin/zsh"
        let launchCommand = "/bin/zsh -c \(ShellEscaping.singleQuoted(shellCommand))"
        runAppleScript(
            """
            on run argv
                tell application "iTerm"
                    create window with default profile command (item 1 of argv)
                    activate
                end tell
            end run
            """,
            argument: launchCommand
        )
    }

    private func runAppleScript(_ source: String, argument: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", source, argument]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
    }

    func openInVSCode(_ path: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        proc.arguments = ["code", path]
        try? proc.run()
    }

    static func parseDate(_ s: String) -> Date? {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        return f.date(from: s)
    }

    func loadData() {
        guard !loading else { return }
        loading = true
        DispatchQueue.global(qos: .utility).async {
            let data = DashboardView.runScript(["--projects"])
            // 解析失败(超时/空输出)时保留旧值并稍后自动重试。之前失败会把
            // 空数组写进 cached,而 onAppear 只在 cached == nil 时重载,一次
            // 失败就让面板永远空着——2026-10 面板「无匹配项目」卡死就是这么来的。
            let list = try? JSONDecoder().decode([TrailProject].self, from: data)
            DispatchQueue.main.async {
                if let list {
                    cached = list
                    lastFailedAt = nil
                } else {
                    lastFailedAt = Date()
                    DataLoader.logScriptFailure("--projects returned no decodable payload")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 90) {
                        if !loading, cached == nil || cached?.isEmpty == true { loadData() }
                    }
                }
                loading = false
            }
        }
    }
}
