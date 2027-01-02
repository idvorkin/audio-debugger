import AppKit
import AudioCore
import SwiftUI

/// Story 019: a capture set side by side. It reads only the set's files (AudioCore's `Comparison`), so a set from last
/// week opens like one just taken. It takes the main window's panels while open; Esc closes it.
extension AppModel {
    /// Loads `folder` off the main thread and shows it; a set that won't load says why.
    func openComparison(_ folder: URL) {
        let name = folder.lastPathComponent
        Task.detached(priority: .userInitiated) {
            let result = Result { try Comparison.load(folder) }
            await MainActor.run {
                switch result {
                case .success(let c): self.showComparison(c, name: name, folder: folder)
                case .failure(let error):
                    Log.app.error(
                        "comparison \(name, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                    self.comparisonError = "Could not open capture set \(name): \(error)"
                }
            }
        }
    }

    /// Shows `c` in place of the panels: a capture set from `folder`, or Wispr Flow's dictations (story 022, no
    /// folder, so ⌘R and ⇧⌘S fall back to the last sample). Logs each row (`logRows`).
    func showComparison(_ c: Comparison, name: String, folder: URL?) {
        closeReplay()
        comparisonError = nil
        playingRow = nil
        previousRow = nil
        listening = RowListening()
        comparison = c
        comparisonName = name
        comparisonFolder = folder
        let rows = c.logRows
        SessionLog.shared.event("comparison_open", ["set": name, "rows": rows, "mode": c.set.mode.rawValue])
        Log.app.info("comparison \(name, privacy: .public): \(rows.joined(separator: ", "), privacy: .public)")
    }

    /// ⌘O: choose a set under `captures/`.
    func chooseComparison() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Choose a capture set (a folder with manifest.json)"
        panel.directoryURL = SessionLog.root.appendingPathComponent("captures", isDirectory: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        openComparison(url)
    }

    func closeComparison() {
        guard comparison != nil else { return }
        closeReplay()
        comparison = nil
        playingRow = nil
        previousRow = nil
        SessionLog.shared.event("comparison_closed")
    }

    /// Digits, and a click on a mic's row or line: play row `n` (0-based) from the place on the set's timeline being
    /// heard now, or from the start once that has ended. Dictations are separate recordings, so each plays from its start. `window`: zoom there and play that
    /// stretch from its start instead (a drag across the waveforms).
    func playRow(_ n: Int, zoom window: TimeWindow? = nil) {
        guard let c = comparison, c.rows.indices.contains(n), !c.rows[n].samples.isEmpty else { return }
        let row = c.rows[n]
        if let window, window.samples(offset: row.offset, rate: row.rate, count: row.samples.count) == nil { return }
        var start: Int?
        if let current = playingRow, replayOpen, c.rows.indices.contains(current) {
            if c.kind == .captureSet {
                start = Comparison.start(switching: player.transport, from: c.rows[current], to: row)
            }
            if current != n { previousRow = current }
        }
        if let window {
            start = nil
            setZoom(window)
        } else if playingRow == nil || (c.kind == .dictations && playingRow != n) {
            setZoom(nil)  // a live replay's zoom, or another recording's
        }
        play(row: n, at: start)
        SessionLog.shared.event(
            "comparison_play",
            ["row": n + 1, c.kind == .dictations ? "dictation" : "mic": row.stream.name, "at": seconds(position)])
        Log.replay.info(
            "comparison: row \(n + 1) \(row.stream.name, privacy: .public) from \(self.seconds(self.position), format: .fixed(precision: 2), privacy: .public)s"
        )
    }

    /// ⇥: back to the row played before, at the same place, for A/B.
    func swapRows() {
        guard let other = previousRow else { return }
        playRow(other)
    }

    /// A plain click at `time` in row `n`'s lane: on the row being heard it moves the playhead there, on another it
    /// switches to that mic at the same moment.
    func clickLane(_ n: Int, at time: Double) {
        if replayOpen && playingRow == n { seek(toTime: time) } else { playRow(n) }
    }

    /// A drag across row `n`'s lane: zoom every lane there and hear that stretch of that mic.
    func selectLane(_ n: Int, _ window: TimeWindow) {
        if replayOpen && playingRow == n { zoomReplay(to: window) } else { playRow(n, zoom: window) }
    }
}

struct CompareView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let c = model.comparison {
            let dictations = c.kind == .dictations
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    if dictations {
                        // Story 022: Wispr Flow's dictations, as it saved them; not ranked, and no folder to share.
                        Text("Recent Wispr Flow dictations").font(.headline)
                        Text("\(c.rows.count) · newest first · as Wispr Flow saved them").foregroundStyle(.secondary)
                    } else {
                        Text("Capture set \(model.comparisonName ?? "")").font(.headline)
                        Text(
                            "\(c.set.mode == .together ? "at once" : "in turn") · \(c.rows.count) mics · best first"
                        ).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(
                        dictations
                            ? "1–9 or click: listen   drag: zoom   ⇥ back to the one before   W reload   Esc close"
                            : "1–9 or click: listen   drag: zoom   ⇥ A/B   ⌘O open   ⌘R reveal   ⇧⌘S share   Esc close"
                    )
                    .foregroundStyle(.secondary)
                    .font(.callout)
                }
                RowTable(comparison: c)
                Plot(title: dictations ? "Waveforms, each from its start" : "Waveforms, lined up in time") {
                    AlignedWaveforms(comparison: c)
                }
                Plot(title: "Long-term spectrum (dBFS)") { SpectrumOverlay(comparison: c) }
            }
        }
    }
}

/// Where each playable row of the table is, by its number cell.
private struct RowBounds: PreferenceKey {
    static let defaultValue: [Int: Anchor<CGRect>] = [:]
    static func reduce(value: inout [Int: Anchor<CGRect>], nextValue: () -> [Int: Anchor<CGRect>]) {
        value.merge(nextValue()) { a, _ in a }
    }
}

private struct RowTable: View {
    @Environment(AppModel.self) private var model
    let comparison: Comparison

    var body: some View {
        let dictations = comparison.kind == .dictations
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
            GridRow {
                ForEach(
                    [
                        ""
                    ] + (dictations ? ["Dictation", "Mic"] : ["Mic"]) + [
                        "Score", "SNR", "Score floor", "Clipped", "Dropouts",
                        "Peak", "Rate · top",
                    ] + (dictations ? ["Said"] : []), id: \.self
                ) { Text($0).font(.caption.bold()).foregroundStyle(.secondary) }
            }
            ForEach(Array(comparison.rows.enumerated()), id: \.offset) { i, row in
                GridRow {
                    let clickable = !row.samples.isEmpty
                    Text("\(i + 1)").font(.system(.body, design: .monospaced).bold())
                        .foregroundStyle(model.playingRow == i ? Color.white : rowColor(i))
                        .padding(.horizontal, 4)
                        .background(model.playingRow == i ? rowColor(i) : .clear, in: RoundedRectangle(cornerRadius: 3))
                        .anchorPreference(key: RowBounds.self, value: .bounds) { clickable ? [i: $0] : [:] }
                    Text(
                        dictations
                            ? "\(row.stream.name) · \(String(format: "%.1f s", row.seconds))"
                            : "\(row.stream.name) (\(row.stream.kind.rawValue))")
                    if dictations { Text(row.mic ?? "").lineLimit(1) }
                    if let r = row.reading {
                        Text("\(r.score)").font(.title3.bold()).foregroundStyle(scoreColor(r.score))
                        Text(r.snrDB.map { String(format: "%.0f dB", $0) } ?? "no speech")
                        Text(r.floorDB.map { String(format: "%.0f dB", $0) } ?? "—")
                        Text("\(r.clips) of \(r.pieces)").foregroundStyle(r.clips > 0 ? red : .primary)
                        Text("\(r.dropouts) of \(r.pieces)").foregroundStyle(r.dropouts > 0 ? red : .primary)
                        Text(String(format: "%.0f dB", r.peakDB))
                        Text(String(format: "%.0f kHz · %.0f kHz", row.rate / 1000, row.rate / 2000))
                            .foregroundStyle((row.nyquist ?? 0) < 8000 ? amber : .primary)
                    } else {
                        Text(row.problem ?? "no audio").foregroundStyle(red).textSelection(.enabled)
                            .gridCellColumns(7)
                    }
                    if dictations {
                        Text(row.text ?? "—").lineLimit(1).truncationMode(.tail).foregroundStyle(.secondary)
                            .frame(maxWidth: 420, alignment: .leading).help(row.text ?? "")
                    }
                }
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        // A click anywhere on a row plays it, as its number does: one button per row, over the grid's whole width.
        .overlayPreferenceValue(RowBounds.self) { bounds in
            GeometryReader { geo in
                ForEach(bounds.keys.sorted(), id: \.self) { i in
                    if let anchor = bounds[i] {
                        let frame = geo[anchor]
                        Button {
                            model.playRow(i)
                        } label: {
                            rowColor(i).opacity(model.playingRow == i ? 0.15 : 0).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .frame(width: geo.size.width, height: frame.height + 4)
                        .position(x: geo.size.width / 2, y: frame.midY)
                        .help(comparison.rows[i].text ?? "Hear \(comparison.rows[i].stream.name) (\(i + 1))")
                        .accessibilityLabel("Play \(comparison.rows[i].stream.name)")
                    }
                }
            }
        }
    }

    private func scoreColor(_ s: Int) -> Color { s >= 75 ? green : s >= 50 ? amber : red }
}

/// Each row's envelope on one time axis, placed by its offset; the playing row shows a playhead. Every lane has the same
/// gain (the loudest row's peak fills its lane), so a quiet mic still looks quieter. A click on a lane plays that mic (or
/// moves its playhead); a drag zooms every lane (story 028).
private struct AlignedWaveforms: View {
    @Environment(AppModel.self) private var model
    let comparison: Comparison

    var body: some View {
        let window =
            (model.rowReplay ? model.zoom : nil) ?? TimeWindow(start: 0, end: max(comparison.span, 0.001))
        let rows = comparison.rows.enumerated().filter { !$0.element.samples.isEmpty }
        let loudest = rows.map(\.element.peak).max() ?? 1
        let gain = CGFloat(1 / max(loudest, 1e-4))
        let playing = model.playingRow
        let at = model.seconds(model.position)
        let lanes = model.lanes
        GeometryReader { geo in
            Canvas { ctx, size in
                let laneHeight = size.height / CGFloat(max(1, rows.count))
                for (lane, (i, row)) in rows.enumerated() {
                    let mid = laneHeight * (CGFloat(lane) + 0.5)
                    let top = mid - laneHeight / 2
                    if playing == i {
                        ctx.fill(
                            Path(CGRect(x: 0, y: top, width: size.width, height: laneHeight)),
                            with: .color(rowColor(i).opacity(0.12)))
                    }
                    if lanes.indices.contains(i), let drawn = lanes[i] {
                        let x0 = CGFloat(window.fraction(of: drawn.window.start)) * size.width
                        let w = CGFloat(drawn.window.seconds / window.seconds) * size.width
                        var path = Path()
                        for (k, b) in drawn.envelope.enumerated() {
                            let x = x0 + w * CGFloat(k) / CGFloat(drawn.envelope.count)
                            path.move(to: CGPoint(x: x, y: mid - CGFloat(b.max) * gain * laneHeight / 2))
                            path.addLine(to: CGPoint(x: x, y: mid - CGFloat(b.min) * gain * laneHeight / 2))
                        }
                        ctx.stroke(path, with: .color(rowColor(i)), lineWidth: 1)
                    }
                    ctx.draw(
                        Text("\(i + 1) \(row.stream.name)").font(.caption).foregroundColor(rowColor(i)),
                        at: CGPoint(x: 4, y: top + 8), anchor: .leading)
                    if playing == i {
                        let x = CGFloat(window.fraction(of: row.offset + at)) * size.width
                        var head = Path()
                        head.move(to: CGPoint(x: x, y: top))
                        head.addLine(to: CGPoint(x: x, y: top + laneHeight))
                        ctx.stroke(head, with: .color(.white), lineWidth: 1.5)
                    }
                }
                drawSelection(model.selecting, in: window, ctx, size)
            }
            .contentShape(Rectangle())
            .gesture(
                model.timeDrag(
                    width: geo.size.width, in: window,
                    click: { t, p in
                        if let n = row(at: p, geo.size, rows.map(\.offset)) { model.clickLane(n, at: t) }
                    },
                    select: { w, p in
                        if let n = row(at: p, geo.size, rows.map(\.offset)) { model.selectLane(n, w) }
                    }))
        }
        .help("Click a mic to hear it; drag across to zoom in and hear that stretch; Z or Esc zooms out")
    }

    /// The row whose lane `p` is in.
    private func row(at p: CGPoint, _ size: CGSize, _ rows: [Int]) -> Int? {
        guard !rows.isEmpty, size.height > 0 else { return nil }
        return rows[min(rows.count - 1, max(0, Int(p.y / size.height * CGFloat(rows.count))))]
    }
}

/// Every row's long-term spectrum on one log-frequency axis, 40 Hz to 24 kHz, -120 to 0 dBFS; the playing row's line is
/// thicker. A click on a line plays that mic.
private struct SpectrumOverlay: View {
    @Environment(AppModel.self) private var model
    let comparison: Comparison

    private static let lo = log10(40.0), hi = log10(24_000.0)
    private static let depth: CGFloat = 120

    var body: some View {
        let playing = model.playingRow
        Canvas { ctx, size in
            func x(_ hz: Float) -> CGFloat {
                CGFloat((log10(Double(hz)) - Self.lo) / (Self.hi - Self.lo)) * size.width
            }
            func y(_ db: Float) -> CGFloat { min(Self.depth, max(0, CGFloat(-db))) / Self.depth * size.height }
            for hz: Float in [100, 1000, 8000] {
                var grid = Path()
                grid.move(to: CGPoint(x: x(hz), y: 0))
                grid.addLine(to: CGPoint(x: x(hz), y: size.height))
                ctx.stroke(grid, with: .color(.gray.opacity(0.3)), lineWidth: 1)
                ctx.draw(
                    Text(hz >= 1000 ? "\(Int(hz / 1000))k" : "\(Int(hz))").font(.caption2).foregroundColor(.gray),
                    at: CGPoint(x: x(hz) + 2, y: size.height - 6), anchor: .leading)
            }
            for (i, row) in comparison.rows.enumerated() where !row.spectrum.isEmpty {
                var path = Path()
                for (k, p) in row.spectrum.enumerated() {
                    let pt = CGPoint(x: x(p.hz), y: y(p.db))
                    if k == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                }
                ctx.stroke(path, with: .color(rowColor(i)), lineWidth: playing == i ? 3 : 1.5)
            }
        }
        .overlay {
            GeometryReader { geo in
                Color.clear.contentShape(Rectangle())
                    .onTapGesture { p in
                        let across = Double(p.x / max(1, geo.size.width))
                        let hz = Float(pow(10, Self.lo + across * (Self.hi - Self.lo)))
                        let db = Float(-p.y / max(1, geo.size.height) * Self.depth)
                        if let n = comparison.row(nearHz: hz, db: db) { model.playRow(n) }
                    }
            }
        }
        .help("Click a line to hear that mic")
    }
}
