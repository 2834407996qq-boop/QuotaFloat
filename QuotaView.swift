import SwiftUI
import Combine

// MARK: - View Model

@MainActor
final class QuotaViewModel: ObservableObject {
    @Published var codex: ProviderQuota
    @Published var antigravity: ProviderQuota
    @Published var now: Date = Date()
    @Published var isRefreshing: Bool = false
    @Published var isCompact: Bool = false
    @Published var showEditor: Bool = false

    // Editor fields for Antigravity manual entry
    @Published var editAgy5hPct: String = ""
    @Published var editAgy5hReset: String = ""
    @Published var editAgyWeekPct: String = ""
    @Published var editAgyWeekReset: String = ""
    @Published var editAgyPlan: String = ""
    @Published var editAgyPath: String = ""

    private var config: AppConfig
    private var tickTimer: Timer?
    private var refreshTimer: Timer?

    init() {
        self.config = ConfigStore.shared.load()
        self.codex = CodexQuotaProvider.fetch(manualFallback: config.codexManual)
        self.antigravity = AntigravityQuotaProvider.fetch(config: config, allowCachedOnly: true)
        loadEditorFields()
        startTimers()
        refresh()
    }

    var menuBarTitle: String {
        let cStr = codex.primary?.remainingPercent.map { String(format: "%.0f%%", $0) } ?? "--"
        let gStr = antigravity.primary?.remainingPercent.map { String(format: "%.0f%%", $0) } ?? "--"
        return "C \(cStr) · G \(gStr)"
    }

    var menuBarTooltip: String {
        var lines: [String] = []
        if let p = codex.primary, let rem = p.remainingPercent {
            let cd = TimeFormatterHelper.countdownString(to: p.resetsAt, now: now)
            lines.append(String(format: "Codex 5h: %.0f%% (%@)", rem, cd))
        }
        if let p = antigravity.primary, let rem = p.remainingPercent {
            let cd = TimeFormatterHelper.countdownString(to: p.resetsAt, now: now)
            lines.append(String(format: "Gemini 5h: %.0f%% (%@)", rem, cd))
        }
        return lines.isEmpty ? "QuotaFloat 额度监控" : lines.joined(separator: "\n")
    }

    func startTimers() {
        tickTimer?.invalidate()
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.now = Date()
            }
        }

        let interval = max(15, config.refreshIntervalSeconds ?? 60)
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
    }

    func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        let currentConfig = self.config
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let newCodex = CodexQuotaProvider.fetch(manualFallback: currentConfig.codexManual)
            let newAgy = AntigravityQuotaProvider.fetch(config: currentConfig)
            Task { @MainActor in
                self?.codex = newCodex
                self?.antigravity = newAgy
                self?.now = Date()
                self?.isRefreshing = false
            }
        }
    }

    func loadEditorFields() {
        let m = config.antigravityManual
        editAgy5hPct = m?.remaining5h.map { String(format: "%.0f", $0) } ?? ""
        editAgy5hReset = m?.reset5h.map { Self.editorDateFormatter.string(from: $0) } ?? ""
        editAgyWeekPct = m?.remainingWeekly.map { String(format: "%.0f", $0) } ?? ""
        editAgyWeekReset = m?.resetWeekly.map { Self.editorDateFormatter.string(from: $0) } ?? ""
        editAgyPlan = m?.plan ?? ""
        editAgyPath = config.agyBinaryPath ?? ""
    }

    func saveEditor() {
        let r5 = Double(editAgy5hPct.trimmingCharacters(in: .whitespaces))
        let rw = Double(editAgyWeekPct.trimmingCharacters(in: .whitespaces))
        let d5 = Self.parseEditorDate(editAgy5hReset)
        let dw = Self.parseEditorDate(editAgyWeekReset)
        let plan = editAgyPlan.trimmingCharacters(in: .whitespaces)
        let path = editAgyPath.trimmingCharacters(in: .whitespaces)

        config.agyBinaryPath = path.isEmpty ? nil : path
        if r5 != nil || rw != nil || d5 != nil || dw != nil {
            config.antigravityManual = ManualQuotaEntry(
                remaining5h: r5.map { max(0, min(100, $0)) },
                reset5h: d5,
                remainingWeekly: rw.map { max(0, min(100, $0)) },
                resetWeekly: dw,
                plan: plan.isEmpty ? nil : plan.uppercased(),
                updatedAt: Date()
            )
        } else {
            config.antigravityManual = nil
        }

        ConfigStore.shared.save(config)
        showEditor = false
        refresh()
    }

    func clearManualAgy() {
        config.antigravityManual = nil
        editAgy5hPct = ""
        editAgy5hReset = ""
        editAgyWeekPct = ""
        editAgyWeekReset = ""
        editAgyPlan = ""
        ConfigStore.shared.save(config)
        refresh()
    }

    static let editorDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        return df
    }()

    static func parseEditorDate(_ raw: String) -> Date? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }

        // Support shorthand "HH:mm" (today or tomorrow if already passed)
        let hm = DateFormatter()
        hm.dateFormat = "HH:mm"
        if let timeOnly = hm.date(from: s) {
            let cal = Calendar.current
            let comps = cal.dateComponents([.hour, .minute], from: timeOnly)
            if let today = cal.date(bySettingHour: comps.hour ?? 0, minute: comps.minute ?? 0, second: 0, of: Date()) {
                return today > Date() ? today : cal.date(byAdding: .day, value: 1, to: today)
            }
        }

        // Support "MM-dd HH:mm" or "yyyy-MM-dd HH:mm"
        let full = DateFormatter()
        full.dateFormat = "yyyy-MM-dd HH:mm"
        if let d = full.date(from: s) { return d }

        let md = DateFormatter()
        md.dateFormat = "MM-dd HH:mm"
        if let d = md.date(from: s) {
            let cal = Calendar.current
            let yr = cal.component(.year, from: Date())
            var comps = cal.dateComponents([.month, .day, .hour, .minute], from: d)
            comps.year = yr
            return cal.date(from: comps)
        }

        return nil
    }
}

// MARK: - Views

struct FloatingQuotaView: View {
    @ObservedObject var vm: QuotaViewModel
    var onClose: () -> Void
    var onQuit: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerView

            ProviderCardView(
                quota: vm.codex,
                accentColor: Color(red: 0.22, green: 0.80, blue: 0.56),
                now: vm.now,
                onEditTap: nil
            )

            Divider()
                .background(Color.white.opacity(0.10))

            ProviderCardView(
                quota: vm.antigravity,
                accentColor: Color(red: 0.42, green: 0.62, blue: 1.00),
                now: vm.now,
                onEditTap: {
                    vm.loadEditorFields()
                    withAnimation(.easeInOut(duration: 0.18)) {
                        vm.showEditor.toggle()
                    }
                }
            )

            if vm.showEditor {
                Divider()
                    .background(Color.white.opacity(0.12))
                editorView
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if let onQuit = onQuit {
                Divider()
                    .background(Color.white.opacity(0.08))
                HStack {
                    Button(action: {
                        let dir = ConfigStore.shared.configDir
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(dir)
                    }) {
                        Text("配置目录")
                            .font(.system(size: 10.5))
                            .foregroundColor(.white.opacity(0.45))
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Button(action: onQuit) {
                        Text("退出")
                            .font(.system(size: 10.5))
                            .foregroundColor(.white.opacity(0.45))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 296)
        .background(
            VisualEffectBlur(material: .popover, blendingMode: .behindWindow)
                .overlay(Color.black.opacity(0.22))
        )
    }

    private var headerView: some View {
        HStack(spacing: 6) {
            Image(systemName: "gauge.with.dots.needle.33percent")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white.opacity(0.85))
            Text("额度监控")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white.opacity(0.92))
            Spacer()

            Button(action: { vm.refresh() }) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(vm.isRefreshing ? 0.35 : 0.72))
            }
            .buttonStyle(.plain)
            .help("刷新数据")

            Button(action: {
                vm.loadEditorFields()
                withAnimation(.easeInOut(duration: 0.18)) {
                    vm.showEditor.toggle()
                }
            }) {
                Image(systemName: "pencil.line")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(vm.showEditor ? Color(red: 0.42, green: 0.62, blue: 1.0) : .white.opacity(0.72))
            }
            .buttonStyle(.plain)
            .help("设置 / 手动录入反重力额度")

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white.opacity(0.55))
            }
            .buttonStyle(.plain)
            .help("收起面板")
        }
    }

    private var compactRow: some View {
        HStack(spacing: 12) {
            compactPill(label: "Codex", color: Color(red: 0.22, green: 0.80, blue: 0.56), window: vm.codex.primary)
            Spacer()
            compactPill(label: "反重力", color: Color(red: 0.42, green: 0.62, blue: 1.00), window: vm.antigravity.primary)
        }
        .padding(.vertical, 2)
    }

    private func compactPill(label: String, color: Color, window: QuotaWindow?) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white.opacity(0.8))
            if let rem = window?.remainingPercent {
                Text(String(format: "%.0f%%", rem))
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundColor(barColor(remaining: rem, defaultColor: color))
            } else {
                Text("--")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.4))
            }
        }
    }

    private var editorView: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Antigravity 手动录入 / CLI 路径")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.white.opacity(0.85))

            HStack(spacing: 6) {
                TextField("5h 剩余%", text: $vm.editAgy5hPct)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .frame(width: 78)
                TextField("重置 (如 18:30)", text: $vm.editAgy5hReset)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
            }

            HStack(spacing: 6) {
                TextField("周剩余%", text: $vm.editAgyWeekPct)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .frame(width: 78)
                TextField("MM-dd HH:mm", text: $vm.editAgyWeekReset)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
            }

            HStack(spacing: 6) {
                TextField("套餐 (PRO)", text: $vm.editAgyPlan)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                    .frame(width: 78)
                TextField("agy 路径 (可选)", text: $vm.editAgyPath)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
            }

            HStack {
                Button("清空") { vm.clearManualAgy() }
                    .font(.system(size: 11))
                    .buttonStyle(.borderless)
                    .foregroundColor(.white.opacity(0.6))
                Spacer()
                Button("取消") {
                    withAnimation(.easeInOut(duration: 0.15)) { vm.showEditor = false }
                }
                .font(.system(size: 11))
                .buttonStyle(.borderless)
                .foregroundColor(.white.opacity(0.75))

                Button("保存") { vm.saveEditor() }
                    .font(.system(size: 11, weight: .semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .padding(.top, 2)
        }
    }
}

struct ProviderCardView: View {
    let quota: ProviderQuota
    let accentColor: Color
    let now: Date
    let onEditTap: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Circle()
                    .fill(accentColor)
                    .frame(width: 7, height: 7)
                Text(quota.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                Text(quota.subtitle)
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.45))

                if let plan = quota.plan, !plan.isEmpty {
                    Text(plan)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(accentColor)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(accentColor.opacity(0.18))
                        .clipShape(Capsule())
                }

                Spacer()

                Text(quota.source.rawValue)
                    .font(.system(size: 9.5))
                    .foregroundColor(.white.opacity(0.42))
            }

            if quota.groups.isEmpty && quota.primary == nil && quota.secondary == nil {
                HStack {
                    Text(quota.note ?? "暂无数据")
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.55))
                    Spacer()
                    if let onEditTap = onEditTap {
                        Button("录入", action: onEditTap)
                            .font(.system(size: 10.5, weight: .medium))
                            .buttonStyle(.borderless)
                            .foregroundColor(accentColor)
                    }
                }
                .padding(.vertical, 3)
            } else {
                if !quota.groups.isEmpty {
                    ForEach(Array(quota.groups.enumerated()), id: \.offset) { idx, group in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(group.name)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(accentColor.opacity(0.92))
                                .padding(.top, idx == 0 ? 1 : 4)
                            ForEach(Array(group.windows.enumerated()), id: \.offset) { _, win in
                                QuotaRowView(window: win, accentColor: accentColor, now: now)
                            }
                        }
                    }
                } else {
                    if let primary = quota.primary {
                        QuotaRowView(window: primary, accentColor: accentColor, now: now)
                    }
                    if let secondary = quota.secondary {
                        QuotaRowView(window: secondary, accentColor: accentColor, now: now)
                    }
                }
                if let updatedAt = quota.updatedAt {
                    Text("更新于 \(TimeFormatterHelper.shortTime(updatedAt))")
                        .font(.system(size: 9.5))
                        .foregroundColor(.white.opacity(0.35))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
    }
}

struct QuotaRowView: View {
    let window: QuotaWindow
    let accentColor: Color
    let now: Date

    var body: some View {
        let remaining = window.remainingPercent
        let color = remaining.map { barColor(remaining: $0, defaultColor: accentColor) } ?? accentColor

        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(window.label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.82))

                Spacer()

                if let rem = remaining {
                    Text(String(format: "剩余 %.0f%%", rem))
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(color)
                } else {
                    Text("--")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.white.opacity(0.45))
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.12))
                        .frame(height: 5)
                    Capsule()
                        .fill(color)
                        .frame(width: max(0, geo.size.width * CGFloat((remaining ?? 0) / 100.0)), height: 5)
                }
            }
            .frame(height: 5)

            HStack {
                if let reset = window.resetsAt {
                    let cd = TimeFormatterHelper.countdownString(to: reset, now: now)
                    let abs = TimeFormatterHelper.absoluteResetString(for: reset, now: now)
                    Text("重置: \(cd) (\(abs))")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(window.isExpired ? .orange.opacity(0.85) : .white.opacity(0.55))
                } else {
                    Text("重置时间: --")
                        .font(.system(size: 9.5))
                        .foregroundColor(.white.opacity(0.40))
                }
                Spacer()
            }
        }
    }
}

private func barColor(remaining: Double, defaultColor: Color) -> Color {
    if remaining <= 15 {
        return Color(red: 1.0, green: 0.36, blue: 0.36)
    } else if remaining <= 35 {
        return Color(red: 1.0, green: 0.72, blue: 0.24)
    } else {
        return defaultColor
    }
}

// MARK: - NSVisualEffectView Wrapper

struct VisualEffectBlur: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}
