import Foundation

// MARK: - Codex Local Session Log Provider

enum CodexQuotaProvider {
    static func fetch(manualFallback: ManualQuotaEntry?) -> ProviderQuota {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let sessionsDir = home.appendingPathComponent(".codex/sessions", isDirectory: true)

        if let parsed = scanLatestRateLimits(in: sessionsDir) {
            return parsed
        }

        if let manual = manualFallback, (manual.remaining5h != nil || manual.remainingWeekly != nil) {
            return ProviderQuota(
                name: "Codex",
                subtitle: "OpenAI",
                plan: manual.plan,
                primary: manual.remaining5h.map {
                    QuotaWindow(label: "5小时", usedPercent: 100.0 - $0, windowMinutes: 300, resetsAt: manual.reset5h)
                },
                secondary: manual.remainingWeekly.map {
                    QuotaWindow(label: "每周", usedPercent: 100.0 - $0, windowMinutes: 10080, resetsAt: manual.resetWeekly)
                },
                source: .manual,
                updatedAt: manual.updatedAt,
                note: "来自手动录入"
            )
        }

        return ProviderQuota(
            name: "Codex",
            subtitle: "OpenAI",
            plan: nil,
            primary: nil,
            secondary: nil,
            source: .unavailable,
            updatedAt: nil,
            note: "未在 ~/.codex/sessions 找到 rate_limits 记录"
        )
    }

    private static func scanLatestRateLimits(in sessionsDir: URL) -> ProviderQuota? {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: sessionsDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        var files: [(url: URL, mtime: Date)] = []
        for case let url as URL in enumerator {
            guard url.pathExtension == "jsonl" else { continue }
            if let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
               values.isRegularFile == true {
                files.append((url, values.contentModificationDate ?? .distantPast))
            }
        }

        files.sort { $0.mtime > $1.mtime }

        // Scan recent rollout files and pick the strictly newest rate_limits event timestamp
        // (an older session file can be touched/reopened with a newer mtime but stale events).
        var best: ProviderQuota?
        for item in files.prefix(40) {
            if let quota = parseRolloutFile(item.url, fallbackDate: item.mtime) {
                let candidateDate = quota.updatedAt ?? .distantPast
                let bestDate = best?.updatedAt ?? .distantPast
                if best == nil || candidateDate > bestDate {
                    best = quota
                }
            }
        }
        return best
    }

    private static func parseRolloutFile(_ url: URL, fallbackDate: Date) -> ProviderQuota? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        // Read from the tail first (up to 4 MB) to keep scans instant
        let fileSize = (try? handle.seekToEnd()) ?? 0
        let maxRead: UInt64 = 4 * 1024 * 1024
        let startOffset: UInt64 = fileSize > maxRead ? (fileSize - maxRead) : 0
        try? handle.seek(toOffset: startOffset)
        let data = handle.readDataToEndOfFile()
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return nil
        }

        let lines = text.split(separator: "\n", omittingEmptySubsequences: true)
        for rawLine in lines.reversed() {
            if !rawLine.contains("\"rate_limits\"") { continue }
            guard let lineData = rawLine.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let payload = obj["payload"] as? [String: Any],
                  let rateLimits = payload["rate_limits"] as? [String: Any] else {
                continue
            }

            let primaryDict = rateLimits["primary"] as? [String: Any]
            let secondaryDict = rateLimits["secondary"] as? [String: Any]
            guard primaryDict != nil || secondaryDict != nil else { continue }

            let ts = TimeFormatterHelper.parseDate(obj["timestamp"]) ?? fallbackDate
            let plan = (rateLimits["plan_type"] as? String)?.uppercased()

            let primary = parseWindow(primaryDict, defaultLabel: "5小时")
            let secondary = parseWindow(secondaryDict, defaultLabel: "每周")

            return ProviderQuota(
                name: "Codex",
                subtitle: "OpenAI",
                plan: plan,
                primary: primary,
                secondary: secondary,
                source: .codexSessionLog,
                updatedAt: ts,
                note: nil
            )
        }
        return nil
    }

    private static func parseWindow(_ dict: [String: Any]?, defaultLabel: String) -> QuotaWindow? {
        guard let dict = dict else { return nil }
        let used = (dict["used_percent"] as? NSNumber)?.doubleValue
        let windowMinutes = (dict["window_minutes"] as? NSNumber)?.intValue
        let resetsAt = TimeFormatterHelper.parseDate(dict["resets_at"])
        let label: String
        if let mins = windowMinutes {
            if mins <= 60 { label = "\(mins)分钟" }
            else if mins < 1440 { label = "\(mins / 60)小时" }
            else if mins == 10080 { label = "每周" }
            else { label = "\(mins / 1440)天" }
        } else {
            label = defaultLabel
        }
        return QuotaWindow(label: label, usedPercent: used, windowMinutes: windowMinutes, resetsAt: resetsAt)
    }
}

// MARK: - Antigravity Provider (agy CLI + Cache + Manual fallback)

enum AntigravityQuotaProvider {
    private static var cacheURL: URL {
        ConfigStore.shared.configDir.appendingPathComponent("agy_cache.json")
    }

    private static func loadCache() -> (quota: ProviderQuota, date: Date)? {
        guard let data = try? Data(contentsOf: cacheURL),
              let json = try? JSONSerialization.jsonObject(with: data),
              var quota = parseAgyJSON(json) else {
            return nil
        }
        let mtime = (try? cacheURL.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        quota.updatedAt = mtime
        return (quota, mtime ?? Date())
    }

    private static func saveCache(_ rawData: Data) {
        try? FileManager.default.createDirectory(at: ConfigStore.shared.configDir, withIntermediateDirectories: true)
        try? rawData.write(to: cacheURL, options: .atomic)
    }

    static func findAgyBinary(customPath: String?) -> String? {
        let fm = FileManager.default
        if let custom = customPath?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            if fm.isExecutableFile(atPath: custom) { return custom }
        }
        let home = fm.homeDirectoryForCurrentUser.path
        let candidates = [
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            "\(home)/.local/bin/agy",
            "\(home)/.npm-global/bin/agy",
            "\(home)/.nvm/versions/node/current/bin/agy"
        ]
        for c in candidates where fm.isExecutableFile(atPath: c) {
            return c
        }
        // Check PATH
        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = "\(dir)/agy"
                if fm.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    static func fetch(config: AppConfig, allowCachedOnly: Bool = false) -> ProviderQuota {
        // Quick cached read on initial launch so UI appears immediately
        if allowCachedOnly, let cached = loadCache() {
            return cached.quota
        }

        var lastError: String?

        // 1. Try documented `agy usage --json` CLI if installed
        if let agyPath = findAgyBinary(customPath: config.agyBinaryPath) {
            let result = runAgyUsageCLI(path: agyPath)
            if let cliQuota = result.quota {
                return cliQuota
            }
            lastError = result.error
        }

        // 2. If CLI temporarily failed/timed out, fall back to cached live data
        if let cached = loadCache() {
            var q = cached.quota
            if let err = lastError, !err.isEmpty {
                q.note = "刷新失败(\(err))，显示缓存"
            }
            return q
        }

        // 3. Fallback to manual entry saved in ~/.quota-float/config.json
        if let manual = config.antigravityManual,
           (manual.remaining5h != nil || manual.remainingWeekly != nil) {
            return ProviderQuota(
                name: "Antigravity",
                subtitle: "反重力",
                plan: manual.plan,
                primary: manual.remaining5h.map {
                    QuotaWindow(label: "5小时", usedPercent: 100.0 - $0, windowMinutes: 300, resetsAt: manual.reset5h)
                },
                secondary: manual.remainingWeekly.map {
                    QuotaWindow(label: "每周", usedPercent: 100.0 - $0, windowMinutes: 10080, resetsAt: manual.resetWeekly)
                },
                source: .manual,
                updatedAt: manual.updatedAt,
                note: nil
            )
        }

        // 4. Clean unavailable state with specific error hint
        let hasCLI = findAgyBinary(customPath: config.agyBinaryPath) != nil
        let msg: String
        if !hasCLI {
            msg = "未检测到 agy CLI，可点 ✎ 手动录入"
        } else if let err = lastError, !err.isEmpty {
            msg = "agy 读取失败: \(err)"
        } else {
            msg = "agy usage 解析失败，可点 ✎ 手动录入"
        }
        return ProviderQuota(
            name: "Antigravity",
            subtitle: "反重力",
            plan: nil,
            primary: nil,
            secondary: nil,
            source: .unavailable,
            updatedAt: nil,
            note: msg
        )
    }

    private static func runAgyUsageCLI(path: String) -> (quota: ProviderQuota?, error: String?) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = ["usage", "--json"]

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        // Inherit current env and ensure standard PATH entries exist
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extraPath = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = env["PATH"].map { "\($0):\(extraPath)" } ?? extraPath
        proc.environment = env

        let outBuffer = NSMutableData()
        let errBuffer = NSMutableData()
        let lock = NSLock()

        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                lock.lock(); outBuffer.append(chunk); lock.unlock()
            }
        }
        errPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                lock.lock(); errBuffer.append(chunk); lock.unlock()
            }
        }

        do {
            try proc.run()
        } catch {
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            return (nil, error.localizedDescription)
        }

        let deadline = Date().addingTimeInterval(15.0)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }

        if proc.isRunning {
            proc.terminate()
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            return (nil, "超时")
        }

        // Drain any remaining bytes
        let tailOut = outPipe.fileHandleForReading.readDataToEndOfFile()
        let tailErr = errPipe.fileHandleForReading.readDataToEndOfFile()
        outPipe.fileHandleForReading.readabilityHandler = nil
        errPipe.fileHandleForReading.readabilityHandler = nil
        lock.lock()
        outBuffer.append(tailOut)
        errBuffer.append(tailErr)
        let data = outBuffer as Data
        let errData = errBuffer as Data
        lock.unlock()

        guard proc.terminationStatus == 0 else {
            let errText = String(data: errData, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let errText, !errText.isEmpty {
                let firstLine = errText.split(separator: "\n").first.map(String.init) ?? errText
                return (nil, String(firstLine.prefix(40)))
            }
            return (nil, "退出码 \(proc.terminationStatus)")
        }

        guard let json = try? JSONSerialization.jsonObject(with: data),
              let quota = parseAgyJSON(json) else {
            return (nil, "JSON 格式不匹配")
        }
        saveCache(data)
        return (quota, nil)
    }

    private static func parseAgyJSON(_ json: Any) -> ProviderQuota? {
        guard let root = json as? [String: Any] else { return nil }

        // Handle real `agy usage --json` structure: command.data.groups[].buckets[]
        let command = root["command"] as? [String: Any]
        let data = (command?["data"] as? [String: Any]) ?? root

        let plan = (data["plan"] as? String)
            ?? (data["planName"] as? String)
            ?? (root["plan"] as? String)
            ?? (root["tier"] as? String)

        var parsedGroups: [QuotaGroup] = []
        var firstPrimary: QuotaWindow?
        var firstSecondary: QuotaWindow?

        if let groups = data["groups"] as? [[String: Any]] {
            for group in groups {
                let rawName = (group["name"] as? String) ?? "Models"
                let shortName = shortenGroupName(rawName)
                guard let buckets = group["buckets"] as? [[String: Any]], !buckets.isEmpty else { continue }

                var windows: [QuotaWindow] = []
                for bucket in buckets {
                    let wType = ((bucket["window"] as? String) ?? (bucket["id"] as? String) ?? "").lowercased()
                    let is5h = wType.contains("5h") || wType.contains("hour")
                    let isWeekly = wType.contains("week") || wType.contains("7d")
                    let defaultLabel = is5h ? "5小时" : (isWeekly ? "每周" : "额度")

                    var w = extractWindow(from: bucket, defaultLabel: defaultLabel)
                    w.label = defaultLabel
                    windows.append(w)
                }

                // Order 5h before weekly
                windows.sort { lhs, rhs in
                    let lScore = lhs.label == "5小时" ? 0 : 1
                    let rScore = rhs.label == "5小时" ? 0 : 1
                    return lScore < rScore
                }

                if firstPrimary == nil {
                    firstPrimary = windows.first(where: { $0.label == "5小时" }) ?? windows.first
                }
                if firstSecondary == nil {
                    firstSecondary = windows.first(where: { $0.label == "每周" })
                }

                parsedGroups.append(QuotaGroup(name: shortName, windows: windows))
            }
        }

        // Fallback for flat/alternate JSON schemas
        if parsedGroups.isEmpty {
            let arrayKeys = ["windows", "buckets", "quotas", "limits"]
            for key in arrayKeys {
                if let arr = data[key] as? [[String: Any]], !arr.isEmpty {
                    for item in arr {
                        let window = extractWindow(from: item)
                        let name = ((item["name"] as? String) ?? (item["label"] as? String) ?? (item["window"] as? String) ?? "").lowercased()
                        if firstPrimary == nil && (name.contains("5") || name.contains("hour") || name.contains("short") || name.contains("primary")) {
                            firstPrimary = window
                        } else if firstSecondary == nil && (name.contains("week") || name.contains("7d") || name.contains("long") || name.contains("secondary")) {
                            firstSecondary = window
                        } else if firstPrimary == nil {
                            firstPrimary = window
                        } else if firstSecondary == nil {
                            firstSecondary = window
                        }
                    }
                    break
                }
            }
        }

        guard !parsedGroups.isEmpty || firstPrimary != nil || firstSecondary != nil else { return nil }

        return ProviderQuota(
            name: "Antigravity",
            subtitle: "反重力",
            plan: plan?.uppercased(),
            primary: firstPrimary,
            secondary: firstSecondary,
            groups: parsedGroups,
            source: .agyCLI,
            updatedAt: Date(),
            note: nil
        )
    }

    private static func shortenGroupName(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.contains("gemini") { return "Gemini" }
        if lower.contains("claude") || lower.contains("gpt") { return "Claude / GPT" }
        return raw.replacingOccurrences(of: " models", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: " Models", with: "")
    }

    private static func extractWindow(from dict: [String: Any], defaultLabel: String = "额度") -> QuotaWindow {
        let label = (dict["label"] as? String) ?? (dict["name"] as? String) ?? defaultLabel
        var used: Double?
        if let u = (dict["usedPercent"] as? NSNumber)?.doubleValue ?? (dict["used_percent"] as? NSNumber)?.doubleValue {
            used = u
        } else if let r = (dict["remainingPercent"] as? NSNumber)?.doubleValue ?? (dict["remaining_percent"] as? NSNumber)?.doubleValue {
            used = 100.0 - r
        } else if let frac = (dict["remainingFraction"] as? NSNumber)?.doubleValue ?? (dict["remaining_fraction"] as? NSNumber)?.doubleValue {
            used = (1.0 - frac) * 100.0
        }
        let reset = TimeFormatterHelper.parseDate(dict["reset_time"])
            ?? TimeFormatterHelper.parseDate(dict["resetAt"])
            ?? TimeFormatterHelper.parseDate(dict["resetsAt"])
            ?? TimeFormatterHelper.parseDate(dict["resets_at"])
            ?? TimeFormatterHelper.parseDate(dict["resetTime"])
        return QuotaWindow(label: label, usedPercent: used, windowMinutes: nil, resetsAt: reset)
    }
}
