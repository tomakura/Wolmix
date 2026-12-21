import SwiftUI

struct ManualEQEditor: View {
    @Binding var profile: AutoEQProfile?
    let saved: AutoEQProfile?
    let processor: ManualEQProcessor?
    var graphHeight: CGFloat = 360
    @State private var bypassed: AutoEQProfile?
    @State private var alternate: AutoEQProfile?
    @State private var comparing = false
    @State private var warn = false

    @State private var dragging = false
    @State private var selection = 0
    @State private var pending = AutoEQFilter(type: .peaking, frequency: 1000, gainDB: 0, q: 1)
    private var index: Int { min(selection, max(0, value.filters.count - 1)) }
    private var value: AutoEQProfile { profile ?? bypassed ?? saved ?? .manualDefault }
    private var rate: Double { processor?.sampleRate ?? 48000 }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Toggle("手動EQ", isOn: Binding(get: { profile != nil }, set: { enabled in
                    if enabled { profile = bypassed ?? saved ?? .manualDefault }
                    else { bypassed = profile; profile = nil }
                }))
                .toggleStyle(.switch).font(.headline)
                Spacer()
                HStack {
                    Text("プリアンプ")
                    let gain = Binding<Float>(get: { value.preampDB }, set: { profile?.preampDB = $0 })
                    Slider(value: gain, in: -24...24).frame(width: 120)
                    TextField("プリアンプ", value: Binding(get: { gain.wrappedValue }, set: {
                        if $0.isFinite { gain.wrappedValue = min(24, max(-24, $0)) }
                    }), format: .number.precision(.fractionLength(1)))
                        .monospacedDigit().frame(width: 54)
                    Text("dB")
                }.disabled(profile == nil)
                Spacer()
                Picker("比較", selection: Binding(get: { comparing }, set: { next in
                    guard comparing != next else { return }
                    let previous = value
                    profile = alternate ?? previous
                    alternate = previous
                    comparing = next
                })) {
                    Text("A").tag(false)
                    Text("B").tag(true)
                }.pickerStyle(.segmented).frame(width: 174).disabled(profile == nil)
            }.controlSize(.small).padding(.horizontal, 20).frame(height: 46)
            .background(Color.white.opacity(0.045))
            let plot = EQPlot(profile: value, rate: rate)
            ZStack {
                if let processor {
                    ManualSpectrum(processor: processor).id(ObjectIdentifier(processor))
                }
                plot.graph(selected: index, showValues: dragging)
                if value.filters.isEmpty {
                    Text(profile == nil ? LocalizedStringKey("手動EQをオンにするとバンドを追加できます。") :
                            LocalizedStringKey("グラフをダブルクリックしてバンドを追加"))
                        .foregroundStyle(.secondary).offset(y: -48).allowsHitTesting(false)
                }
                if profile != nil {
                    PlotInput(plot: plot, selected: index, select: { selection = $0 },
                              update: { i, band in
                        guard value.filters.indices.contains(i) else { return }
                        profile?.filters[i] = band
                    }, add: requestBand, onDrag: { dragging = $0 }).padding(EQPlot.insets)
                }
            }
            .frame(height: graphHeight)
            .background(Color(red: 0.047, green: 0.059, blue: 0.076))
            .opacity(profile == nil ? 0.55 : 1)
            .help("ダブルクリックで追加、ドラッグで調整、点の上でスクロールしてQを変更")
            HStack(spacing: 0) {
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            ForEach(value.filters.indices, id: \.self) { i in
                                let band = value.filters[i]
                                let tint = EQPlot.tint(i)
                                Button { selection = i } label: {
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
                Button("バンド追加", systemImage: "plus") {
                    requestBand(.init(type: .peaking, frequency: 1000, gainDB: 0, q: 1))
                }.buttonStyle(.borderless).padding(.horizontal, 16)
            }.disabled(profile == nil).frame(height: 38).background(.white.opacity(0.04))
            Divider()
            HStack {
                if !value.filters.isEmpty {
                    let i = index
                    let band = value.filters[i]
                    ManualBandRow(band: Binding(get: {
                        value.filters.indices.contains(i) ? value.filters[i] : band
                    }, set: { updated in
                        guard value.filters.indices.contains(i) else { return }
                        profile?.filters[i] = updated
                    }), upper: plot.upper, tint: EQPlot.tint(i)) {
                        guard value.filters.indices.contains(i) else { return }
                        profile?.filters.remove(at: i)
                        selection = max(0, i - 1)
                    }
                } else {
                    Text(profile == nil ? LocalizedStringKey("手動EQをオンにするとバンドを追加できます。") :
                        LocalizedStringKey("グラフをダブルクリックしてバンドを追加"))
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                }
            }.frame(height: 100).padding(.horizontal, 22).disabled(profile == nil)
        }
        .frame(maxWidth: .infinity)
        .alert("EQの処理負荷が高くなっています", isPresented: $warn) {
            Button("追加", action: append)
            Button("キャンセル", role: .cancel) {}
        } message: { Text("バンドを追加すると音が途切れる可能性があります。") }
    }

    private func append() {
        selection = value.filters.count
        profile?.filters.append(pending)
    }

    private func requestBand(_ band: AutoEQFilter) {
        pending = band
        if (processor?.loadPercent ?? 0) >= 70 { warn = true }
        else { append() }
    }
}

private struct FilterSymbol: Shape {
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
}

private struct ManualBandRow: View {
    @Binding var band: AutoEQFilter
    let upper: Double
    let tint: Color
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("有効", isOn: Binding(get: { band.disabled != true }, set: { band.disabled = !$0 }))
                    .toggleStyle(.switch).tint(tint)
                Picker("種類", selection: $band.type) {
                    Text("Peak").tag(AutoEQFilter.FilterType.peaking)
                    Text("Low Shelf").tag(AutoEQFilter.FilterType.lowShelf)
                    Text("High Shelf").tag(AutoEQFilter.FilterType.highShelf)
                    Text("Low Pass").tag(AutoEQFilter.FilterType.lowPass)
                    Text("High Pass").tag(AutoEQFilter.FilterType.highPass)
                    Text("Notch").tag(AutoEQFilter.FilterType.notch)
                }.labelsHidden().frame(width: 122)
            }
            Divider().frame(height: 62)
            Spacer()
            field("Hz", $band.frequency, 20...upper)
            if [.peaking, .lowShelf, .highShelf].contains(band.type) {
                field("dB", Binding(get: { Double(band.gainDB) }, set: { band.gainDB = Float($0) }), -24...24)
            }
            field("Q", $band.q, 0.1...20)
            Spacer()
            Button("削除", systemImage: "trash", action: remove).labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
        }
        .controlSize(.small)
    }

    private func field(_ unit: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        let bounded = Binding(get: { min(range.upperBound, max(range.lowerBound, value.wrappedValue)) },
                              set: { value.wrappedValue = min(range.upperBound, max(range.lowerBound, $0)) })
        return EQDial(unit: unit, value: bounded, limits: range, tint: tint)
    }
}

struct EQDialScale {
    let limits: ClosedRange<Double>

    func fraction(_ value: Double) -> Double {
        let lo = limits.lowerBound, hi = limits.upperBound
        return lo > 0 ? log(value / lo) / log(hi / lo) : (value - lo) / (hi - lo)
    }

    func arc(_ value: Double) -> ClosedRange<Double> {
        let origin = limits.lowerBound < 0 ? fraction(0) : 0
        let end = fraction(value)
        return (min(origin, end) * 0.75)...(max(origin, end) * 0.75)
    }

    func value(_ position: Double) -> Double {
        let t = max(0, min(1, position))
        let lo = limits.lowerBound, hi = limits.upperBound
        return lo > 0 ? lo * pow(hi / lo, t) : lo + t * (hi - lo)
    }
}

private struct EQDial: View {
    let unit: String
    @Binding var value: Double
    let limits: ClosedRange<Double>
    let tint: Color
    @State private var start: Double?

    private var scale: EQDialScale { EQDialScale(limits: limits) }
    private var fraction: Double { scale.fraction(value) }
    private func adjust(_ position: Double) { value = scale.value(position) }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().trim(from: 0, to: 0.75).stroke(.white.opacity(0.16), lineWidth: 3)
                    .rotationEffect(.degrees(135))
                let arc = scale.arc(value)
                Circle().trim(from: arc.lowerBound, to: arc.upperBound).stroke(tint, lineWidth: 3)
                    .rotationEffect(.degrees(135))
                if limits.contains(0) {
                    Rectangle().fill(.white).frame(width: 1, height: 6).offset(y: -29)
                }
                Circle().fill(.white.opacity(0.10)).padding(5)
                Capsule().fill(.white).frame(width: 2, height: 13).offset(y: -14)
                    .rotationEffect(.degrees(-135 + fraction * 270))
            }.frame(width: 56, height: 56).contentShape(Circle())
            .onTapGesture(count: 2) { value = limits.contains(0) ? 0 : (unit == "Hz" ? 1000 : 1) }
            .gesture(DragGesture(minimumDistance: 1).onChanged { drag in
                let origin = start ?? fraction
                start = origin
                adjust(origin - drag.translation.height / 180)
            }.onEnded { _ in start = nil })
            .accessibilityElement().accessibilityLabel(Text(unit))
            .accessibilityValue(Text(value.formatted()))
            .accessibilityAdjustableAction { adjust(fraction + ($0 == .increment ? 0.01 : -0.01)) }
            VStack(alignment: .leading, spacing: 4) {
                Text(unit).font(.caption.bold()).foregroundStyle(tint)
                TextField(unit, value: $value, format: .number.grouping(.never).precision(.fractionLength(unit == "Q" ? 2 : (unit == "Hz" ? 0 : 1))))
                    .textFieldStyle(.plain).font(.system(size: 17, weight: .medium, design: .monospaced))
                    .frame(width: 84)
            }
        }
    }
}

private struct ManualSpectrum: View {
    let processor: ManualEQProcessor
    @State private var before = false
    @State private var bins: [Float] = []
    @State private var clipUntil = Date.distantPast
    @State private var host: NSView?

    var body: some View {
        ZStack(alignment: .top) {
            HStack {
                Picker("FFT", selection: $before) {
                    Text("処理前").tag(true)
                    Text("処理後").tag(false)
                }.pickerStyle(.segmented).frame(width: 170)
                Spacer()
                Text("CLIP").foregroundStyle(clipUntil > Date() ? Color.red : .secondary)
            }.controlSize(.small).padding(.leading, 46).padding(.trailing, 12).padding(.top, 4)
            Canvas { context, size in
                var path = Path()
                let upper = min(20000, processor.sampleRate / 2)
                for i in bins.indices {
                    let hz = Double(i) * processor.sampleRate / Double(ManualEQAnalyzer.size)
                    guard hz >= 20 && hz <= upper else { continue }
                    let x = size.width * log(hz / 20) / log(upper / 20)
                    let y = size.height * min(1, max(0, -Double(bins[i]) / 96))
                    let point = CGPoint(x: x, y: y)
                    if path.isEmpty { path.move(to: point) } else { path.addLine(to: point) }
                }
                guard !path.isEmpty else { return }
                context.stroke(path, with: .color(.white.opacity(0.45)), lineWidth: 1)
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.addLine(to: CGPoint(x: 0, y: size.height))
                path.closeSubpath()
                context.fill(path, with: .color(.white.opacity(0.08)))
            }
            .padding(EQPlot.insets)
        }
        .background(WindowProbe(host: $host))
        .task {
            let analyzer = processor.analyzer
            defer { analyzer.stop() }
            bins = []
            var activeTap: Bool?
            while !Task.isCancelled {
                let visible = host?.window?.occlusionState.contains(.visible) == true && host?.isHiddenOrHasHiddenAncestor == false
                if activeTap != (visible ? before : nil) {
                    bins = []
                    if visible { analyzer.start(before: before) } else { analyzer.stop() }
                    activeTap = visible ? before : nil
                }
                if visible {
                    if let frame = analyzer.spectrum() { bins = frame }
                    if analyzer.takeClip() { clipUntil = Date().addingTimeInterval(1) }
                    else if clipUntil != .distantPast && clipUntil < Date() { clipUntil = .distantPast }
                }
                do { try await Task.sleep(for: .milliseconds(visible ? 33 : 200)) }
                catch { return }
            }
        }
    }

    private struct WindowProbe: NSViewRepresentable {
        @Binding var host: NSView?
        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            DispatchQueue.main.async { host = view }
            return view
        }
        func updateNSView(_ nsView: NSView, context: Context) {}
    }
}

struct EQPlot {
    static let insets = EdgeInsets(top: 34, leading: 40, bottom: 26, trailing: 22)
    let profile: AutoEQProfile
    let rate: Double
    let coefficients: [Double]
    var upper: Double { min(20_000, rate / 2 - 1) }

    init(profile: AutoEQProfile, rate: Double) {
        self.profile = profile
        self.rate = rate
        coefficients = BiquadMath.coefficientsForAutoEQFilters(
            profile.manualBands(sampleRate: rate), sampleRate: rate, profileOptimizedRate: rate)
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
        var db = Double(profile.preampDB)
        let k = coefficients
        for i in stride(from: 0, to: k.count, by: 5) {
            db += 10 * log10(power(k[i], k[i+1], k[i+2]) / power(1, k[i+3], k[i+4]))
        }
        return db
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
            for i in profile.filters.indices where profile.filters[i].disabled != true {
                var single = AutoEQProfile.manualDefault
                single.filters = [profile.filters[i]]
                let plot = EQPlot(profile: single, rate: rate)
                var shape = Path()
                shape.move(to: CGPoint(x: 0, y: size.height / 2))
                for x in stride(from: 0, through: Int(size.width), by: 2) {
                    let db = plot.response(20 * pow(upper / 20, Double(x) / size.width))
                    shape.addLine(to: CGPoint(x: Double(x), y: size.height * (0.5 - min(24, max(-24, db)) / 48)))
                }
                shape.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                shape.closeSubpath()
                ctx.fill(shape, with: .color(Self.tint(i).opacity(i == selected ? 0.32 : 0.13)))
            }
            var line = Path()
            for i in 0...Int(size.width) {
                let db = response(20 * pow(upper / 20, Double(i) / size.width))
                let p = CGPoint(x: Double(i), y: size.height * (0.5 - min(24, max(-24, db)) / 48))
                if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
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
            guard let input else { return }
            let p = convert(event.locationInWindow, from: nil)
            dragging = hit(p)
            if let dragging { input.select(dragging) }
            else if event.clickCount == 2 {
                input.add(input.plot.moved(.init(type: .peaking, frequency: 1000, gainDB: 0, q: 1),
                                           to: p, size: bounds.size))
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
