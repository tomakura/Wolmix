import AppKit
import SwiftUI

struct ManualEQEditor: View {
    @Environment(\.colorScheme) private var scheme
    @Binding var profile: AutoEQProfile?
    let saved: AutoEQProfile?
    let processor: ManualEQProcessor?
    var graphHeight: CGFloat = 360
    @Binding var bypassed: AutoEQProfile?
    var isActive = true
    @Binding var history: EditHistory<AutoEQProfile>
    @Binding var autoHeadroom: Bool
    @State private var warn = false

    @State private var dragging = false
    @State private var dragStartProfile: AutoEQProfile?
    @State private var lastDiscreteEditTime: Date = .distantPast
    @State private var lastDiscreteEditTag: String = ""
    @State private var selection = 0
    @State private var pending = AutoEQFilter(type: .peaking, frequency: 1000, gainDB: 0, q: 1)

    private var index: Int { min(selection, max(0, value.filters.count - 1)) }
    private var value: AutoEQProfile { profile ?? bypassed ?? saved ?? .manualDefault }
    private var rate: Double { processor?.sampleRate ?? 48000 }

    private var currentHeadroomDB: Double {
        guard profile != nil && autoHeadroom else { return 0 }
        return ManualEQProcessor.autoHeadroomDB(for: profile, sampleRate: rate)
    }

    var body: some View {
        let headroomDB = currentHeadroomDB
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Toggle("パラメトリックEQ", isOn: Binding(get: { profile != nil }, set: { enabled in
                    if enabled { profile = bypassed ?? saved ?? .manualDefault }
                    else { bypassed = profile; profile = nil }
                }))
                .toggleStyle(.switch).font(.headline)

                Divider().frame(height: 22)

                GainControl(title: "プリアンプ", value: Binding(
                    get: { value.preampDB },
                    set: { next in
                        mutateProfile(coalescingTag: "preamp") { $0.preampDB = next }
                    }
                ), limits: -24...24).disabled(profile == nil)

                Divider().frame(height: 22)

                Menu {
                    ForEach(AutoEQProfile.ManualPreset.all) { preset in
                        Button {
                            applyPreset(preset)
                        } label: {
                            if matchedPreset == preset {
                                Text(verbatim: "✓ ") + presetText(preset)
                            } else {
                                presetText(preset)
                            }
                        }
                    }
                } label: {
                    if let matched = matchedPreset {
                        presetText(matched)
                    } else {
                        Text("プリセット")
                    }
                }
                .menuStyle(.button)
                .fixedSize()
                .help("内蔵パラメトリックEQプリセットを適用します")

                Spacer()

                // Anti-clipping auto headroom toggle + live attenuation readout
                Toggle(isOn: $autoHeadroom) {
                    HStack(spacing: 4) {
                        LucideIcon(name: .shieldCheck, size: 13)
                            .foregroundStyle(autoHeadroom ? Color.accentColor : .secondary)
                        Text("音割れ防止")
                        if profile != nil && headroomDB < -0.05 {
                            Text(String(format: "%.1f dB", headroomDB))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .toggleStyle(.switch)
                .help("EQで持ち上げた帯域のピークに合わせて全体のゲインを自動補正し、音割れ（クリッピング）を防ぎます。")
            }
            .controlSize(.small)
            .padding(.horizontal, 20)
            .frame(height: 54)
            .background(Color.primary.opacity(0.045))

            let plot = EQPlot(
                profile: value,
                rate: rate,
                headroomDB: headroomDB
            )
            ZStack {
                if let processor {
                    ManualSpectrum(processor: processor).id(ObjectIdentifier(processor))
                }
                plot.graph(selected: index, showValues: dragging)
                if value.filters.isEmpty {
                    Text(profile == nil ? LocalizedStringKey("パラメトリックEQをオンにするとバンドを追加できます。") :
                            LocalizedStringKey("グラフをダブルクリックしてバンドを追加"))
                        .foregroundStyle(.secondary).offset(y: -48).allowsHitTesting(false)
                }
                if profile != nil {
                    PlotInput(
                        plot: plot,
                        selected: index,
                        select: { selection = $0 },
                        update: { i, band in
                            guard value.filters.indices.contains(i) else { return }
                            if dragging {
                                profile?.filters[i] = band
                            } else {
                                mutateProfile(coalescingTag: "wheel-\(i)") { current in
                                    guard current.filters.indices.contains(i) else { return }
                                    current.filters[i] = band
                                }
                            }
                        },
                        add: requestBand,
                        onDrag: { active in
                            if active && !dragging {
                                dragStartProfile = profile
                            } else if !active && dragging {
                                if let start = dragStartProfile, let current = profile, start != current {
                                    history.record(start, replacing: current)
                                }
                                dragStartProfile = nil
                            }
                            dragging = active
                        }
                    ).padding(EQPlot.insets)
                }
            }
            .frame(height: graphHeight)
            .background(Color(red: 0.047, green: 0.059, blue: 0.076))
            .environment(\.colorScheme, .dark)
            .overlay(Color.black.opacity(profile == nil ? 0.2 : 0).allowsHitTesting(false))
            .help("ダブルクリックで位置に応じたバンドを追加、ドラッグで調整、スクロールでQを変更、Deleteで削除（⌘Z / ⇧⌘Z）")

            HStack(spacing: 0) {
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            ForEach(value.filters.indices, id: \.self) { i in
                                let band = value.filters[i]
                                let tint = controlTint(i)
                                Button {
                                    NSApp.keyWindow?.makeFirstResponder(nil)
                                    selection = i
                                } label: {
                                    HStack(spacing: 8) {
                                        Text(String(i + 1)).font(.caption.bold())
                                            .foregroundStyle(tint)
                                        FilterSymbol(type: band.type).stroke(tint, lineWidth: 1.5)
                                            .frame(width: 16, height: 12)
                                        Text(verbatim: band.frequency >= 1000 ?
                                            String(format: "%g kHz", (band.frequency / 10).rounded() / 100) :
                                            String(format: "%.0f Hz", band.frequency))
                                            .monospacedDigit().strikethrough(band.disabled == true)
                                    }
                                    .frame(width: 126, height: 38)
                                    .background(i == index ? tint.opacity(0.13) : .clear)
                                    .overlay(alignment: .top) {
                                        if i == index { Rectangle().fill(tint).frame(height: 2) }
                                    }
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain).id(i)
                                .accessibilityAddTraits(i == index ? .isSelected : [])
                                Divider().frame(height: 22)
                            }
                        }
                    }.onChange(of: index) { _, next in reader.scrollTo(next) }
                }
                Button {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    requestBand(.init(type: .peaking, frequency: 1000, gainDB: 0, q: 1))
                } label: {
                    HStack(spacing: 5) {
                        LucideIcon(name: .plus, size: 13)
                        Text("バンド追加")
                    }
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 16)
            }.disabled(profile == nil).frame(height: 38).background(Color.primary.opacity(0.04))

            Divider()

            HStack {
                if !value.filters.isEmpty {
                    let i = index
                    let band = value.filters[i]
                    ManualBandRow(
                        band: Binding(
                            get: { value.filters.indices.contains(i) ? value.filters[i] : band },
                            set: { updated in
                                guard value.filters.indices.contains(i) else { return }
                                let isStructural = value.filters[i].type != updated.type
                                    || value.filters[i].disabled != updated.disabled
                                mutateProfile(coalescingTag: isStructural ? nil : "band-\(i)") { current in
                                    guard current.filters.indices.contains(i) else { return }
                                    current.filters[i] = updated
                                }
                            }
                        ),
                        upper: plot.upper,
                        tint: controlTint(i),
                        remove: { deleteSelectedBand() }
                    )
                } else {
                    Text(profile == nil ? LocalizedStringKey("パラメトリックEQをオンにするとバンドを追加できます。") :
                        LocalizedStringKey("グラフをダブルクリックしてバンドを追加"))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
            }.frame(height: 100).padding(.horizontal, 22).disabled(profile == nil)
        }
        .frame(maxWidth: .infinity)
        .background(
            EditorKeyboardMonitor(
                isActive: isActive && profile != nil,
                onUndo: performUndo,
                onRedo: performRedo,
                onDelete: deleteSelectedBandIfPossible
            )
        )
        .onAppear {
            DispatchQueue.main.async {
                NSApp.keyWindow?.makeFirstResponder(nil)
            }
        }
        .onChange(of: profile != nil) { _, enabled in
            if enabled {
                DispatchQueue.main.async {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                }
            }
        }
        .alert("EQの処理負荷が高くなっています", isPresented: $warn) {
            Button("追加", action: append)
            Button("キャンセル", role: .cancel) {}
        } message: { Text("バンドを追加すると音が途切れる可能性があります。") }
    }

    private var matchedPreset: AutoEQProfile.ManualPreset? {
        guard let current = profile else { return nil }
        return AutoEQProfile.ManualPreset.all.first(where: { $0.matches(current) })
    }

    private func presetText(_ preset: AutoEQProfile.ManualPreset) -> Text {
        preset.isLocalizedKey ? Text(LocalizedStringKey(preset.name)) : Text(verbatim: preset.name)
    }

    private func applyPreset(_ preset: AutoEQProfile.ManualPreset) {
        NSApp.keyWindow?.makeFirstResponder(nil)
        if let current = profile {
            guard !preset.matches(current) else { return }
            let before = current
            var next = current
            next.preampDB = preset.profile.preampDB
            next.filters = preset.profile.filters
            history.record(before, replacing: next)
            lastDiscreteEditTag = ""
            selection = 0
            profile = next
        } else {
            var next = AutoEQProfile.manualDefault
            next.preampDB = preset.profile.preampDB
            next.filters = preset.profile.filters
            selection = 0
            profile = next
        }
    }

    private func controlTint(_ index: Int) -> Color {
        let tint = EQPlot.tint(index)
        return scheme == .light ? tint.mix(with: .black, by: 0.4) : tint
    }

    private func mutateProfile(coalescingTag: String? = nil, _ change: (inout AutoEQProfile) -> Void) {
        guard var current = profile else { return }
        let before = current
        change(&current)
        guard current != before else { return }
        let now = Date()
        let shouldCoalesce = coalescingTag != nil
            && coalescingTag == lastDiscreteEditTag
            && now.timeIntervalSince(lastDiscreteEditTime) < 0.65
        if !shouldCoalesce {
            history.record(before, replacing: current)
        }
        lastDiscreteEditTag = coalescingTag ?? ""
        lastDiscreteEditTime = now
        profile = current
    }

    private func performUndo() -> Bool {
        guard let current = profile, let previous = history.undo(current: current) else { return false }
        lastDiscreteEditTag = ""
        profile = previous
        selection = min(selection, max(0, previous.filters.count - 1))
        return true
    }

    private func performRedo() -> Bool {
        guard let current = profile, let next = history.redo(current: current) else { return false }
        lastDiscreteEditTag = ""
        profile = next
        selection = min(selection, max(0, next.filters.count - 1))
        return true
    }

    private func deleteSelectedBand() {
        _ = deleteSelectedBandIfPossible()
    }

    @discardableResult
    private func deleteSelectedBandIfPossible() -> Bool {
        guard var current = profile, current.filters.indices.contains(index) else { return false }
        let before = current
        let removedIndex = index
        current.filters.remove(at: removedIndex)
        history.record(before, replacing: current)
        lastDiscreteEditTag = ""
        profile = current
        selection = max(0, min(removedIndex, current.filters.count - 1))
        return true
    }

    private func append() {
        guard var current = profile else { return }
        let before = current
        current.filters.append(pending)
        history.record(before, replacing: current)
        lastDiscreteEditTag = ""
        selection = current.filters.count - 1
        profile = current
    }

    private func requestBand(_ band: AutoEQFilter) {
        pending = band
        if (processor?.loadPercent ?? 0) >= 70 { warn = true }
        else { append() }
    }
}

struct FilterSymbol: Shape {
    let type: AutoEQFilter.FilterType

    func path(in rect: CGRect) -> Path {
        let values: [CGFloat]
        switch type {
        case .peaking: values = [0.8, 0.8, 0.6, 0.1, 0.6, 0.8, 0.8]
        case .notch: values = [0.2, 0.2, 0.25, 1, 0.25, 0.2, 0.2]
        case .lowShelf: values = [0.1, 0.1, 0.2, 0.6, 0.8, 0.8]
        case .highShelf: values = [0.8, 0.8, 0.6, 0.2, 0.1, 0.1]
        case .lowPass: values = [0.2, 0.2, 0.2, 0.3, 0.6, 1]
        case .highPass: values = [1, 0.6, 0.3, 0.2, 0.2, 0.2]
        }
        var path = Path()
        path.addLines(values.enumerated().map { i, y in
            CGPoint(x: rect.width * CGFloat(i) / CGFloat(values.count - 1), y: rect.height * y)
        })
        return path
    }

    @MainActor private static var imageCache: [AutoEQFilter.FilterType: NSImage] = [:]

    /// Renders a cached template NSImage so macOS native Menu items display the filter shape crisply.
    @MainActor static func menuImage(for type: AutoEQFilter.FilterType) -> NSImage {
        if let cached = imageCache[type] { return cached }
        let size = NSSize(width: 20, height: 14)
        let image = NSImage(size: size, flipped: true) { rect in
            let inset = rect.insetBy(dx: 1.5, dy: 2)
            let bezier = NSBezierPath()
            let values: [CGFloat]
            switch type {
            case .peaking: values = [0.8, 0.8, 0.6, 0.1, 0.6, 0.8, 0.8]
            case .notch: values = [0.2, 0.2, 0.25, 1, 0.25, 0.2, 0.2]
            case .lowShelf: values = [0.1, 0.1, 0.2, 0.6, 0.8, 0.8]
            case .highShelf: values = [0.8, 0.8, 0.6, 0.2, 0.1, 0.1]
            case .lowPass: values = [0.2, 0.2, 0.2, 0.3, 0.6, 1]
            case .highPass: values = [1, 0.6, 0.3, 0.2, 0.2, 0.2]
            }
            for (i, y) in values.enumerated() {
                let pt = NSPoint(
                    x: inset.minX + inset.width * CGFloat(i) / CGFloat(values.count - 1),
                    y: inset.minY + inset.height * y
                )
                if i == 0 { bezier.move(to: pt) } else { bezier.line(to: pt) }
            }
            bezier.lineWidth = 1.75
            bezier.lineCapStyle = .round
            bezier.lineJoinStyle = .round
            NSColor.labelColor.setStroke()
            bezier.stroke()
            return true
        }
        image.isTemplate = true
        imageCache[type] = image
        return image
    }
}

extension AutoEQFilter.FilterType {
    var displayName: String {
        switch self {
        case .peaking: return "Peak"
        case .lowShelf: return "Low Shelf"
        case .highShelf: return "High Shelf"
        case .highPass: return "High Pass"
        case .lowPass: return "Low Pass"
        case .notch: return "Notch"
        }
    }

    var usageSummary: String {
        switch self {
        case .peaking: return String(localized: "特定の帯域を上げ下げ")
        case .lowShelf: return String(localized: "低域全体をまとめて増減")
        case .highShelf: return String(localized: "高域全体をまとめて増減")
        case .highPass: return String(localized: "不要な超低域をカット")
        case .lowPass: return String(localized: "高域のノイズをカット")
        case .notch: return String(localized: "特定の共振を狭く除去")
        }
    }
}

private struct ManualBandRow: View {
    @Binding var band: AutoEQFilter
    let upper: Double
    let tint: Color
    let remove: () -> Void

    private static let orderedTypes: [AutoEQFilter.FilterType] = [
        .peaking, .lowShelf, .highShelf, .highPass, .lowPass, .notch
    ]

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("有効", isOn: Binding(get: { band.disabled != true }, set: { band.disabled = !$0 }))
                    .toggleStyle(.switch).tint(tint)

                IconPopUpButton(
                    items: Self.orderedTypes.map { type in
                        IconPopUpButton.Item(
                            id: type,
                            title: type.displayName,
                            image: FilterSymbol.menuImage(for: type)
                        )
                    },
                    selection: $band.type,
                    controlSize: .small,
                    accessibilityLabelText: String(localized: "種類")
                )
                .frame(width: 132, height: 22)
            }
            Divider().frame(height: 62)
            Spacer()
            field("Hz", $band.frequency, 20...upper)
            if [.peaking, .lowShelf, .highShelf].contains(band.type) {
                field("dB", Binding(get: { Double(band.gainDB) }, set: { band.gainDB = Float($0) }), -24...24)
            }
            field("Q", $band.q, 0.1...20)
            Spacer()
            Button(action: remove) {
                LucideIcon(name: .trash2, size: 14)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("バンドを削除")
            .help("選択中のバンドを削除（Delete）")
        }
        .controlSize(.small)
    }

    private func field(_ unit: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        let bounded = Binding(get: { min(range.upperBound, max(range.lowerBound, value.wrappedValue)) },
                              set: { value.wrappedValue = min(range.upperBound, max(range.lowerBound, $0)) })
        return EQDial(unit: unit, value: bounded, limits: range, tint: tint)
    }
}

private enum FFTDisplayMode: String, CaseIterable, Identifiable {
    case pre
    case diff
    case post
    var id: String { rawValue }
}

private struct ManualSpectrum: View {
    let processor: ManualEQProcessor
    @State private var mode: FFTDisplayMode = .diff
    @State private var preBins: [Float] = []
    @State private var postBins: [Float] = []
    @State private var inputLeft = MeterEnvelope()
    @State private var inputRight = MeterEnvelope()
    @State private var outputLeft = MeterEnvelope()
    @State private var outputRight = MeterEnvelope()
    @State private var clipUntil = Date.distantPast
    @State private var isWindowVisible = false

    var body: some View {
        ZStack(alignment: .top) {
            HStack(spacing: 10) {
                Picker("FFT", selection: $mode) {
                    Text("処理前").tag(FFTDisplayMode.pre)
                    Text("比較").tag(FFTDisplayMode.diff)
                    Text("処理後").tag(FFTDisplayMode.post)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 196)

                if mode == .diff {
                    HStack(spacing: 8) {
                        HStack(spacing: 3) {
                            Circle().fill(Color.cyan.opacity(0.85)).frame(width: 6, height: 6)
                            Text("増加").font(.caption2).foregroundStyle(.secondary)
                        }
                        HStack(spacing: 3) {
                            Circle().fill(Color.orange.opacity(0.85)).frame(width: 6, height: 6)
                            Text("減少").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }

                Spacer()

                Text(verbatim: "IN").font(.caption2.monospaced()).foregroundStyle(.secondary)
                stereoBar(left: inputLeft, right: inputRight)
                Text(verbatim: "OUT").font(.caption2.monospaced()).foregroundStyle(.secondary)
                stereoBar(left: outputLeft, right: outputRight)
                Text("CLIP")
                    .font(.caption2.monospaced().weight(clipUntil > Date() ? .bold : .regular))
                    .foregroundStyle(clipUntil > Date() ? Color.red : .secondary)
            }
            .controlSize(.small)
            .padding(.leading, 46)
            .padding(.trailing, 12)
            .padding(.top, 5)

            Canvas { context, size in
                let upper = min(20000, processor.sampleRate / 2)
                guard upper > 20 else { return }

                func points(for bins: [Float]) -> [CGPoint] {
                    var result: [CGPoint] = []
                    result.reserveCapacity(bins.count)
                    for i in bins.indices {
                        let hz = Double(i) * processor.sampleRate / Double(ManualEQAnalyzer.size)
                        guard hz >= 20 && hz <= upper else { continue }
                        let x = size.width * log(hz / 20) / log(upper / 20)
                        let y = size.height * min(1, max(0, -Double(bins[i]) / 96))
                        result.append(CGPoint(x: x, y: y))
                    }
                    return result
                }

                switch mode {
                case .pre:
                    let pts = points(for: preBins)
                    drawSingleSpectrum(pts, in: &context, size: size, stroke: .white.opacity(0.45), fill: .white.opacity(0.08))
                case .post:
                    let pts = points(for: postBins)
                    drawSingleSpectrum(pts, in: &context, size: size, stroke: .white.opacity(0.55), fill: .white.opacity(0.10))
                case .diff:
                    let prePts = points(for: preBins)
                    let postPts = points(for: postBins)
                    guard prePts.count == postPts.count, prePts.count >= 2 else { return }

                    // Color-coded boost (cyan: post higher than pre => smaller Y) vs cut (orange: post lower than pre => larger Y)
                    var boostPath = Path()
                    var cutPath = Path()
                    for i in 0..<(prePts.count - 1) {
                        let p0 = prePts[i], p1 = prePts[i + 1]
                        let q0 = postPts[i], q1 = postPts[i + 1]
                        let d0 = p0.y - q0.y // positive when post is louder (higher on screen)
                        let d1 = p1.y - q1.y
                        if d0 >= 0 && d1 >= 0 {
                            if d0 > 0.3 || d1 > 0.3 {
                                addQuad(&boostPath, p0, p1, q1, q0)
                            }
                        } else if d0 <= 0 && d1 <= 0 {
                            if d0 < -0.3 || d1 < -0.3 {
                                addQuad(&cutPath, p0, p1, q1, q0)
                            }
                        } else {
                            let t = d0 / (d0 - d1)
                            let mid = CGPoint(x: p0.x + (p1.x - p0.x) * t, y: p0.y + (p1.y - p0.y) * t)
                            if d0 > 0 {
                                addTri(&boostPath, p0, mid, q0)
                                addTri(&cutPath, mid, p1, q1)
                            } else {
                                addTri(&cutPath, p0, mid, q0)
                                addTri(&boostPath, mid, p1, q1)
                            }
                        }
                    }
                    context.fill(boostPath, with: .color(Color.cyan.opacity(0.32)))
                    context.fill(cutPath, with: .color(Color.orange.opacity(0.32)))

                    var preLine = Path()
                    preLine.addLines(prePts)
                    context.stroke(preLine, with: .color(.white.opacity(0.28)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))

                    var postLine = Path()
                    postLine.addLines(postPts)
                    context.stroke(postLine, with: .color(.white.opacity(0.65)), lineWidth: 1.2)
                }
            }
            .padding(EQPlot.insets)
        }
        .background(VisibilityProbe(isVisible: $isWindowVisible))
        .task(id: isWindowVisible) {
            let analyzer = processor.analyzer
            preBins = []
            postBins = []
            guard isWindowVisible else {
                analyzer.stop()
                return
            }
            defer { analyzer.stop() }
            _ = analyzer.takeStereoInputPeaks()
            _ = analyzer.takeStereoOutputPeaks()
            inputLeft = MeterEnvelope()
            inputRight = MeterEnvelope()
            outputLeft = MeterEnvelope()
            outputRight = MeterEnvelope()
            analyzer.start()
            while !Task.isCancelled {
                let inStereo = analyzer.takeStereoInputPeaks()
                let outStereo = analyzer.takeStereoOutputPeaks()
                inputLeft.advance(amplitude: inStereo.x, seconds: 0.033)
                inputRight.advance(amplitude: inStereo.y, seconds: 0.033)
                outputLeft.advance(amplitude: outStereo.x, seconds: 0.033)
                outputRight.advance(amplitude: outStereo.y, seconds: 0.033)
                if let pair = analyzer.spectrumPair() {
                    preBins = pair.pre
                    postBins = pair.post
                }
                if analyzer.takeClip() { clipUntil = Date().addingTimeInterval(1) }
                else if clipUntil != .distantPast && clipUntil < Date() { clipUntil = .distantPast }
                do { try await Task.sleep(for: .milliseconds(33)) }
                catch { return }
            }
        }
    }

    private func drawSingleSpectrum(_ pts: [CGPoint], in context: inout GraphicsContext, size: CGSize, stroke: Color, fill: Color) {
        guard pts.count >= 2 else { return }
        var path = Path()
        path.addLines(pts)
        context.stroke(path, with: .color(stroke), lineWidth: 1)
        path.addLine(to: CGPoint(x: pts.last!.x, y: size.height))
        path.addLine(to: CGPoint(x: pts.first!.x, y: size.height))
        path.closeSubpath()
        context.fill(path, with: .color(fill))
    }

    private func addQuad(_ path: inout Path, _ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) {
        path.move(to: a)
        path.addLine(to: b)
        path.addLine(to: c)
        path.addLine(to: d)
        path.closeSubpath()
    }

    private func addTri(_ path: inout Path, _ a: CGPoint, _ b: CGPoint, _ c: CGPoint) {
        path.move(to: a)
        path.addLine(to: b)
        path.addLine(to: c)
        path.closeSubpath()
    }

    /// Unified StereoMeter bar styling (L/R dual bars, green->yellow->red + peak hold tick).
    private func stereoBar(left: MeterEnvelope, right: MeterEnvelope) -> some View {
        Canvas { context, size in
            let h = (size.height - 2) / 2
            for (i, channel) in [left, right].enumerated() {
                let rect = CGRect(x: 0, y: CGFloat(i) * (h + 2), width: size.width, height: h)
                context.fill(Path(rect), with: .color(.white.opacity(0.16)))
                for (lo, hi, tint) in [(0.0, 0.8, Color.green), (0.8, 0.95, .yellow), (0.95, 1.0, .red)] {
                    let end = min(hi, Double(channel.level))
                    guard end > lo else { continue }
                    let segment = CGRect(x: lo * size.width, y: rect.minY, width: (end - lo) * size.width, height: h)
                    context.fill(Path(segment), with: .color(tint))
                }
                if channel.peak > 0 {
                    let x = max(0, CGFloat(channel.peak) * size.width - 2)
                    context.fill(Path(CGRect(x: x, y: rect.minY, width: 2, height: h)),
                                 with: .color(channel.peak >= 1 ? .red : .white))
                }
            }
        }
        .frame(width: 84, height: 8)
    }

    /// Event-driven visibility probe (zero polling when hidden or occluded).
    private struct VisibilityProbe: NSViewRepresentable {
        @Binding var isVisible: Bool

        func makeNSView(context: Context) -> ProbeView {
            let view = ProbeView()
            view.onChange = { visible in
                DispatchQueue.main.async {
                    if isVisible != visible { isVisible = visible }
                }
            }
            return view
        }

        func updateNSView(_ nsView: ProbeView, context: Context) {
            nsView.onChange = { visible in
                DispatchQueue.main.async {
                    if isVisible != visible { isVisible = visible }
                }
            }
            nsView.refresh()
        }

        static func dismantleNSView(_ nsView: ProbeView, coordinator: ()) {
            nsView.teardown()
        }

        final class ProbeView: NSView {
            var onChange: ((Bool) -> Void)?
            private var observers: [NSObjectProtocol] = []

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                teardown()
                if let window {
                    let center = NotificationCenter.default
                    let names: [NSNotification.Name] = [
                        NSWindow.didChangeOcclusionStateNotification,
                        NSWindow.didMiniaturizeNotification,
                        NSWindow.didDeminiaturizeNotification,
                        NSWindow.willCloseNotification
                    ]
                    observers = names.map { name in
                        center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                            MainActor.assumeIsolated { self?.refresh() }
                        }
                    }
                }
                refresh()
            }

            func refresh() {
                let visible = window?.occlusionState.contains(.visible) == true && !isHiddenOrHasHiddenAncestor
                onChange?(visible)
            }

            func teardown() {
                for observer in observers {
                    NotificationCenter.default.removeObserver(observer)
                }
                observers.removeAll()
            }

            deinit {
                MainActor.assumeIsolated { teardown() }
            }
        }
    }
}

struct EQPlot {
    static let insets = EdgeInsets(top: 34, leading: 40, bottom: 26, trailing: 22)
    let profile: AutoEQProfile
    let rate: Double
    let headroomDB: Double
    let coefficients: [Double]
    let activeBandIndices: [Int]
    var upper: Double { min(20_000, rate / 2 - 1) }

    init(profile: AutoEQProfile, rate: Double, headroomDB: Double = 0) {
        self.profile = profile
        self.rate = rate
        self.headroomDB = headroomDB
        var activeIndices: [Int] = []
        activeIndices.reserveCapacity(profile.filters.count)
        for i in profile.filters.indices where profile.filters[i].disabled != true {
            activeIndices.append(i)
        }
        activeBandIndices = activeIndices
        let bands = profile.manualBands(sampleRate: rate)
        coefficients = BiquadMath.coefficientsForAutoEQFilters(
            bands, sampleRate: rate, profileOptimizedRate: rate)
    }

    // Evaluate each normalized biquad on the unit circle.
    func response(_ hz: Double) -> Double {
        let w = 2 * Double.pi * hz / rate
        let c = cos(w), s = sin(w)
        func power(_ a: Double, _ b: Double, _ d: Double) -> Double {
            let real = (a + d) * c + b
            let imag = (a - d) * s
            return max(1e-24, real * real + imag * imag)
        }
        var db = Double(profile.preampDB) + headroomDB
        let k = coefficients
        for i in stride(from: 0, to: k.count, by: 5) {
            db += 10 * log10(power(k[i], k[i+1], k[i+2]) / power(1, k[i+3], k[i+4]))
        }
        return db
    }

    /// Evaluates a single active biquad section directly from precomputed `coefficients` (zero allocations).
    private func sectionResponse(sectionIndex: Int, cosW c: Double, sinW s: Double) -> Double {
        let j = sectionIndex * 5
        guard j + 4 < coefficients.count else { return 0 }
        let k = coefficients
        let numReal = (k[j] + k[j+2]) * c + k[j+1]
        let numImag = (k[j] - k[j+2]) * s
        let denReal = (1.0 + k[j+4]) * c + k[j+3]
        let denImag = (1.0 - k[j+4]) * s
        let numPow = max(1e-24, numReal * numReal + numImag * numImag)
        let denPow = max(1e-24, denReal * denReal + denImag * denImag)
        return 10 * log10(numPow / denPow)
    }

    func point(_ band: AutoEQFilter, _ size: CGSize) -> CGPoint {
        CGPoint(x: size.width * log(min(upper, max(20, band.frequency)) / 20) / log(upper / 20),
                y: size.height * (0.5 - (band.hasGain ? Double(band.gainDB) : 0) / 48))
    }

    func moved(_ band: AutoEQFilter, to p: CGPoint, size: CGSize) -> AutoEQFilter {
        var result = band
        result.frequency = 20 * pow(upper / 20, min(1, max(0, p.x / max(1, size.width))))
        if band.hasGain { result.gainDB = Float(min(24, max(-24, 24 - 48 * p.y / max(1, size.height)))) }
        return result
    }

    /// Context-aware initial filter shape when double-clicking on the EQ graph:
    /// - Far left (< 60 Hz) → High Pass
    /// - Far right (> 12 kHz) → Low Pass
    /// - Low region (< 140 Hz, |gain| >= 3.5 dB) → Low Shelf
    /// - High region (> 6 kHz, |gain| >= 3.5 dB) → High Shelf
    /// - Everywhere else → Peaking
    func suggestedBand(at p: CGPoint, size: CGSize) -> AutoEQFilter {
        let hz = 20 * pow(upper / 20, min(1, max(0, p.x / max(1, size.width))))
        let gainDB = Float(min(24, max(-24, 24 - 48 * p.y / max(1, size.height))))
        if hz < 60 {
            return AutoEQFilter(type: .highPass, frequency: hz, gainDB: 0, q: 0.71)
        }
        if hz > 12_000 {
            return AutoEQFilter(type: .lowPass, frequency: hz, gainDB: 0, q: 0.71)
        }
        if hz < 140 && abs(gainDB) >= 3.5 {
            return AutoEQFilter(type: .lowShelf, frequency: hz, gainDB: gainDB, q: 0.71)
        }
        if hz > 6_000 && abs(gainDB) >= 3.5 {
            return AutoEQFilter(type: .highShelf, frequency: hz, gainDB: gainDB, q: 0.71)
        }
        return AutoEQFilter(type: .peaking, frequency: hz, gainDB: gainDB, q: 1)
    }

    static func tint(_ i: Int) -> Color {
        let palette: [Color] = [.cyan, .orange, .mint, .pink, .purple, .yellow, .indigo]
        return palette[i % palette.count]
    }

    func graph(selected: Int, showValues: Bool) -> some View {
        Canvas { ctx, bounds in
            let margin = Self.insets
            let area = CGRect(x: margin.leading, y: margin.top,
                              width: bounds.width - margin.leading - margin.trailing,
                              height: bounds.height - margin.top - margin.bottom)
            guard area.width > 0, area.height > 0 else { return }
            let size = area.size
            ctx.translateBy(x: area.minX, y: area.minY)
            ctx.draw(Text("dB").font(.caption2).foregroundColor(.secondary),
                     at: CGPoint(x: -9, y: -17), anchor: .trailing)
            ctx.draw(Text("Hz").font(.caption2).foregroundColor(.secondary),
                     at: CGPoint(x: -9, y: size.height + 13), anchor: .trailing)

            func grid(_ start: CGPoint, _ end: CGPoint, _ major: Bool = false) {
                var line = Path()
                line.move(to: start)
                line.addLine(to: end)
                ctx.stroke(line, with: .color(.secondary.opacity(major ? 0.55 : 0.18)), lineWidth: 1)
            }
            for db in stride(from: -24, through: 24, by: 6) {
                let y = size.height * Double(24 - db) / 48
                grid(CGPoint(x: 0, y: y), CGPoint(x: size.width, y: y), db == 0)
                ctx.draw(Text(db > 0 ? "+\(db)" : "\(db)").font(.caption2).foregroundColor(.secondary),
                         at: CGPoint(x: -9, y: y), anchor: .trailing)
            }
            for hz in [20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000] where Double(hz) <= upper {
                let x = size.width * log(Double(hz) / 20) / log(upper / 20)
                grid(CGPoint(x: x, y: 0), CGPoint(x: x, y: size.height))
                ctx.draw(Text(hz >= 1000 ? "\(hz / 1000)k" : "\(hz)").font(.caption2).foregroundColor(.secondary),
                         at: CGPoint(x: x, y: size.height + 13))
            }
            for decade in [10, 100, 1000, 10000] {
                for multiplier in [3, 4, 6, 7, 8, 9] {
                    let hz = Double(decade * multiplier)
                    guard hz < upper else { continue }
                    let x = size.width * log(hz / 20) / log(upper / 20)
                    grid(CGPoint(x: x, y: 0), CGPoint(x: x, y: size.height))
                }
            }
            // Precompute trig table once for both individual band fills and composite curve.
            let widthInt = max(1, Int(size.width))
            let logSpan = log(upper / 20)
            let twoPiOverRate = 2 * Double.pi / rate
            var cosTable = [Double](repeating: 0, count: widthInt + 1)
            var sinTable = [Double](repeating: 0, count: widthInt + 1)
            for x in 0...widthInt {
                let w = twoPiOverRate * (20 * exp(logSpan * Double(x) / size.width))
                cosTable[x] = cos(w)
                sinTable[x] = sin(w)
            }
            for (sectionIdx, bandIdx) in activeBandIndices.enumerated() {
                var shape = Path()
                shape.move(to: CGPoint(x: 0, y: size.height / 2))
                for x in stride(from: 0, through: widthInt, by: 2) {
                    let db = sectionResponse(sectionIndex: sectionIdx, cosW: cosTable[x], sinW: sinTable[x])
                    shape.addLine(to: CGPoint(x: Double(x), y: size.height * (0.5 - min(24, max(-24, db)) / 48)))
                }
                shape.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                shape.closeSubpath()
                ctx.fill(shape, with: .color(Self.tint(bandIdx).opacity(bandIdx == selected ? 0.32 : 0.13)))
            }
            var line = Path()
            let baseDB = Double(profile.preampDB) + headroomDB
            for x in 0...widthInt {
                var db = baseDB
                for sectionIdx in activeBandIndices.indices {
                    db += sectionResponse(sectionIndex: sectionIdx, cosW: cosTable[x], sinW: sinTable[x])
                }
                let p = CGPoint(x: Double(x), y: size.height * (0.5 - min(24, max(-24, db)) / 48))
                if x == 0 { line.move(to: p) } else { line.addLine(to: p) }
            }
            ctx.stroke(line, with: .color(.white.opacity(0.94)), lineWidth: 2)
            for i in profile.filters.indices.filter({ $0 != selected }) + [selected] where profile.filters.indices.contains(i) {
                let band = profile.filters[i]
                let p = point(band, size)
                let dot = Path(ellipseIn: CGRect(x: p.x - 9, y: p.y - 9, width: 18, height: 18))
                let color: Color = band.disabled == true ? .secondary : Self.tint(i)
                if i == selected {
                    ctx.stroke(Path(ellipseIn: CGRect(x: p.x - 14, y: p.y - 14, width: 28, height: 28)),
                               with: .color(color.opacity(0.7)), lineWidth: 1.5)
                }
                if i == selected && showValues {
                    let hz = String(format: "%.0f Hz", band.frequency)
                    let gain = band.hasGain ? String(format: "   %+.1f dB", band.gainDB) : ""
                    let label = hz + gain + String(format: "   Q %.2f", band.q)
                    let x = min(size.width - 115, max(115, p.x))
                    let y = p.y > size.height * 0.75 ? p.y - 52 :
                        (p.y < size.height * 0.25 ? p.y + 52 : (p.y > size.height / 2 ? p.y + 52 : p.y - 52))
                    let rect = CGRect(x: x - 112, y: y - 15, width: 224, height: 30)
                    let bubble = Path(roundedRect: rect, cornerRadius: 5)
                    ctx.fill(bubble, with: .color(Color(white: 0.12)))
                    ctx.stroke(bubble, with: .color(color.opacity(0.7)), lineWidth: 1)
                    ctx.draw(Text(label).font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(.white), at: CGPoint(x: x, y: y))
                }
                ctx.fill(dot, with: .color(i == selected ? color : Color(white: 0.095)))
                ctx.stroke(dot, with: .color(color), style: StrokeStyle(lineWidth: 1.5, dash: band.disabled == true ? [3, 2] : []))
                ctx.draw(Text(String(i + 1)).font(.caption2.bold()).foregroundColor(i == selected ? .black : color), at: p)
            }
        }.allowsHitTesting(false)
    }
}

private extension AutoEQFilter {
    var hasGain: Bool { [.peaking, .lowShelf, .highShelf].contains(type) }
}

struct PlotInput: NSViewRepresentable {
    let plot: EQPlot
    let selected: Int
    let select: (Int) -> Void
    let update: (Int, AutoEQFilter) -> Void
    let add: (AutoEQFilter) -> Void
    var onDrag: (Bool) -> Void = { _ in }

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.input = self }

    final class Surface: NSView {
        var input: PlotInput?
        private var dragging: Int?
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }

        private func hit(_ p: CGPoint) -> Int? {
            guard let input else { return nil }
            let bands = input.plot.profile.filters
            func distance(_ i: Int) -> CGFloat {
                let q = input.plot.point(bands[i], bounds.size)
                return hypot(p.x - q.x, p.y - q.y)
            }
            if bands.indices.contains(input.selected), distance(input.selected) <= 9 { return input.selected }
            return bands.indices.filter { distance($0) < 13 }.min { distance($0) < distance($1) }
        }

        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            guard let input else { return }
            let p = convert(event.locationInWindow, from: nil)
            dragging = hit(p)
            if let dragging { input.select(dragging) }
            else if event.clickCount == 2 {
                input.add(input.plot.suggestedBand(at: p, size: bounds.size))
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let input, let i = dragging, input.plot.profile.filters.indices.contains(i) else { return }
            input.onDrag(true)
            input.update(i, input.plot.moved(input.plot.profile.filters[i],
                         to: convert(event.locationInWindow, from: nil), size: bounds.size))
        }

        override func mouseUp(with event: NSEvent) {
            dragging = nil
            input?.onDrag(false)
        }

        override func scrollWheel(with event: NSEvent) {
            guard let input, let i = hit(convert(event.locationInWindow, from: nil)) else {
                super.scrollWheel(with: event)
                return
            }
            var band = input.plot.profile.filters[i]
            let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.012 : 0.12)
            band.q = min(20, max(0.1, band.q * exp(delta)))
            input.select(i)
            input.update(i, band)
        }
    }
}
