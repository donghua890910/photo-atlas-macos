import SwiftUI
import Photos
import AtlasCore

struct ScanPanel: View {
    @ObservedObject private var scan = ScanController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var progress: ScanProgress? { scan.progress }
    @State private var preparing = false
    @State private var wholeLibrary = false

    private var database: URL { scan.database }
    private var scanning: Bool { scan.workerRunning && progress?.enabled == true }

    private var recognitionFraction: Double {
        guard let progress else { return 0 }
        let finished = progress.done + progress.skipped
        let total = finished + progress.pending + progress.running
        return total > 0 ? Double(finished) / Double(total) : 0
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                hero
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 12) { stages }
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 12) { stages }
                }
                controls
                Label("关闭窗口后后台继续扫描。写回会保留原有说明，并跳过手动禁止写入的照片。", systemImage: "lock.shield")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: 1040, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("智能扫描")
    }

    private var hero: some View {
        let needsAttention = scan.recovering || scan.waitingForOperation || scan.noRecentProgress
            || (!scanning && (progress?.uncertainWrites ?? 0) > 0)
        let statusTint: Color = needsAttention ? Color(red: 1, green: 0.78, blue: 0.45)
            : scanning ? Color(red: 0.48, green: 0.94, blue: 0.82) : .white.opacity(0.7)
        return HStack(spacing: 20) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 7) {
                    Circle().fill(statusTint).frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text(scan.status)
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(statusTint)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.white.opacity(0.09), in: Capsule())

                Text("智能扫描")
                    .font(.system(size: 34, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(scan.message)
                    .font(.callout)
                    .foregroundStyle(.white.opacity(0.78))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ZStack {
                Circle().strokeBorder(.white.opacity(0.14), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: recognitionFraction)
                    .stroke(
                        AngularGradient(colors: [.cyan, .mint, .cyan], center: .center),
                        style: StrokeStyle(lineWidth: 6, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .padding(3)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.45), value: recognitionFraction)
                VStack(spacing: 3) {
                    Text(recognitionFraction.formatted(.percent.precision(.fractionLength(1))))
                        .font(.title3.monospacedDigit().weight(.semibold))
                    Text("识别队列")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .frame(width: 96, height: 96)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("识别队列进度")
            .accessibilityValue(recognitionFraction.formatted(.percent.precision(.fractionLength(1))))
        }
        .padding(24)
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .background {
            LinearGradient(
                colors: [Color(red: 0.06, green: 0.12, blue: 0.23), Color(red: 0.08, green: 0.29, blue: 0.32)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        .clipShape(RoundedRectangle(cornerRadius: 20))
    }

    @ViewBuilder private var stages: some View {
        let recognized = max(0, (progress?.done ?? 0) - (progress?.unclassified ?? 0))
        ScanStageCard(
            title: "照片识别", symbol: "sparkles", tint: .blue,
            count: recognized, countLabel: "已识别", pending: progress?.pending ?? 0, running: progress?.running ?? 0,
            otherFinished: (progress?.unclassified ?? 0) + (progress?.skipped ?? 0),
            detail: queueNotes([
                ("无可用识别结果", progress?.unclassified ?? 0),
                ("预览失败", progress?.skipped ?? 0),
                ("等待重试", progress?.retriedPending ?? 0)
            ]),
            active: scanning
        )
        ScanStageCard(
            title: "GPS 地点", symbol: "location.fill", tint: .teal,
            count: progress?.located ?? 0, countLabel: "已获取地点", pending: progress?.pendingLocations ?? 0,
            running: progress?.runningLocations ?? 0,
            otherFinished: progress?.locationsWithoutAddress ?? 0,
            detail: queueNotes([("无可用地点", progress?.locationsWithoutAddress ?? 0)]),
            active: scanning
        )
        ScanStageCard(
            title: "照片写回", symbol: "square.and.arrow.down", tint: .indigo,
            count: progress?.verifiedWrites ?? 0, countLabel: "已核验", pending: progress?.pendingWrites ?? 0,
            running: progress?.runningWrites ?? 0,
            unfinished: progress?.uncertainWrites ?? 0,
            detail: queueNotes([
                ("待核验", progress?.uncertainWrites ?? 0),
                ("待补地点", progress?.pendingLocationWrites ?? 0)
            ]),
            active: scanning
        )
    }

    private func queueNotes(_ counts: [(String, Int)]) -> String? {
        let notes = counts.compactMap { label, count in count > 0 ? "\(label) \(count.formatted())" : nil }
        return notes.isEmpty ? nil : notes.joined(separator: " · ")
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("扫描全部照片", isOn: $wholeLibrary)
                .toggleStyle(.switch)
                .disabled(preparing || progress?.enabled == true)
            Text(wholeLibrary ? "从新到旧补齐识别和地点关键词，已有识别结果直接复用。" : "处理最近 10 张照片，已有识别结果直接复用。")
                .font(.caption)
                .foregroundStyle(.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { scanButtons }
                VStack(alignment: .leading, spacing: 8) { scanButtons }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder private var scanButtons: some View {
        Button(preparing ? "正在建立队列…" : "开始扫描并写入") { Task { await start() } }
            .buttonStyle(.borderedProminent)
            .disabled(preparing || scan.preparingAccess || progress?.enabled == true)
        Button("暂停") { scan.pause() }
            .disabled(progress?.enabled != true)
        Button("继续已有队列") { scan.resume() }
            .disabled(preparing || !scan.canResume)
        Button("重试未识别照片") { scan.retryUnrecognized() }
            .disabled(preparing || scan.preparingAccess || !scan.canRetryUnrecognized)
    }

    @MainActor private func start() async {
        guard !AppEnvironment.isUITest else { scan.report("独立界面测试不会扫描真实照片。"); return }
        guard !preparing else { return }
        guard await scan.prepareAccess() else { return }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { scan.report("请先在总览中授权照片访问。"); return }
        preparing = true
        defer { preparing = false }
        let url = database, all = wholeLibrary
        do {
            let added = try await Task.detached(priority: .utility) {
                let db = try Store(url: url)
                try DiskSpace.read(at: url.deletingLastPathComponent()).requireCapacity()
                let options = PHFetchOptions()
                options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
                let assets = PHAsset.fetchAssets(with: .image, options: options)
                var batch: [String] = [], added = 0, selected = 0
                for index in 0..<assets.count {
                    try Task.checkCancellation()
                    let id = assets.object(at: index).localIdentifier
                    batch.append(id)
                    selected += 1
                    if batch.count == 500 {
                        try DiskSpace.read(at: url.deletingLastPathComponent()).requireCapacity()
                        added += try db.enqueueAIAssets(batch, priority: 10, automaticallyWrite: true)
                        added += try db.enqueueIndexAssets(batch)
                        batch.removeAll(keepingCapacity: true)
                    }
                    if !all && selected == 10 { break }
                }
                added += try db.enqueueAIAssets(batch, priority: 10, automaticallyWrite: true)
                added += try db.enqueueIndexAssets(batch)
                return added
            }.value
            scan.report("已新增 \(added) 项任务，已有队列和结果保留。")
            scan.resume()
        } catch ResourceError.diskSpaceLow { scan.report("可用空间不足 1 GB，停止建立队列。已保存的任务保留，请释放空间后继续。") }
        catch { scan.report("建立队列未完成，已保存的任务保留，可以重试。") }
    }

}

private struct ScanStageCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let symbol: String
    let tint: Color
    let count: Int
    let countLabel: String
    let pending: Int
    let running: Int
    var otherFinished = 0
    var unfinished = 0
    let detail: String?
    let active: Bool

    private var working: Bool { active && running > 0 }
    private var fraction: Double {
        let finished = count + otherFinished
        let total = finished + pending + running + unfinished
        return total > 0 ? Double(finished) / Double(total) : 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .foregroundStyle(tint)
                    .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
                Text(title).font(.headline)
                Spacer(minLength: 0)
                if working {
                    Circle().fill(tint).frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                countText
                Text(countLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)

            GeometryReader { geometry in
                Capsule().fill(tint.opacity(0.14))
                    .overlay(alignment: .leading) {
                        Capsule().fill(tint)
                            .frame(width: geometry.size.width * fraction)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.45), value: fraction)
                    }
            }
            .frame(height: 4)
            .accessibilityHidden(true)

            HStack(spacing: 8) {
                Text("排队 \(pending.formatted())")
                Text("处理中 \(running.formatted())")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
            if let detail {
                Text(detail)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(minWidth: 145, idealWidth: 151, maxWidth: .infinity,
               minHeight: 174, maxHeight: .infinity, alignment: .topLeading)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(tint.opacity(working ? 0.48 : 0.12))
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: working)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder private var countText: some View {
        let text = Text(count.formatted())
            .font(.system(size: 28, weight: .semibold, design: .rounded).monospacedDigit())
        if #available(macOS 14, *), !reduceMotion {
            text.contentTransition(.numericText())
                .animation(.easeOut(duration: 0.35), value: count)
        } else {
            text
        }
    }
}
