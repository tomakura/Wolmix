import SwiftUI

struct ManualEQEditor: View {
    @Binding var profile: AutoEQProfile?
    let saved: AutoEQProfile?
    let processor: ManualEQProcessor?
    @State private var bypassed: AutoEQProfile?
    @State private var alternate: AutoEQProfile?
    @State private var comparing = false
    @State private var warn = false

    private var value: AutoEQProfile { profile ?? .manualDefault }
    private var rate: Double { processor?.sampleRate ?? 48000 }

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Toggle("手動EQ", isOn: Binding(get: { profile != nil }, set: { enabled in
                    if enabled { profile = bypassed ?? saved ?? .manualDefault }
                    else { bypassed = profile; profile = nil }
                }))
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
            }
            if let processor {
                ManualSpectrum(processor: processor).id(ObjectIdentifier(processor))
            }
            HStack {
                Text("プリアンプ")
                let gain = Binding<Float>(get: { value.preampDB }, set: { profile?.preampDB = $0 })
                Slider(value: gain, in: -24...24)
                TextField("プリアンプ", value: Binding(get: { gain.wrappedValue }, set: {
                    if $0.isFinite { gain.wrappedValue = min(24, max(-24, $0)) }
                }), format: .number.precision(.fractionLength(1)))
                    .monospacedDigit().frame(width: 54)
                Text("dB")
            }.disabled(profile == nil)
            if value.filters.isEmpty {
                Text(profile == nil ? LocalizedStringKey("手動EQをオンにするとバンドを追加できます。") :
                    LocalizedStringKey("「バンド追加」で最初のフィルターを選んでください。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !value.filters.isEmpty {
                HStack {
                    Text("種類").frame(width: 126, alignment: .leading)
                    Text("Hz").frame(width: 88, alignment: .trailing)
                    Text("Q").frame(width: 76, alignment: .trailing)
                    Text("dB").frame(width: 76, alignment: .trailing)
                    Spacer()
                }.padding(.leading, 24).font(.caption).foregroundStyle(.secondary)
                Divider()
                VStack(spacing: 6) {
                    ForEach(Array(value.filters.enumerated()), id: \.offset) { index, band in
                        ManualBandRow(band: Binding(get: {
                            value.filters.indices.contains(index) ? value.filters[index] : band
                        }, set: { newBand in
                            guard value.filters.indices.contains(index) else { return }
                            profile?.filters[index] = newBand
                        }), upper: min(20000, rate / 2 - 1)) {
                            guard value.filters.indices.contains(index) else { return }
                            profile?.filters.remove(at: index)
                        }
                    }
                }
            }
            HStack {
                Button("バンド追加", systemImage: "plus") {
                    if (processor?.loadPercent ?? 0) >= 70 { warn = true }
                    else { append() }
                }
                Spacer()
            }.disabled(profile == nil)
        }
        .frame(maxWidth: .infinity)
        .alert("EQの処理負荷が高くなっています", isPresented: $warn) {
            Button("追加", action: append)
            Button("キャンセル", role: .cancel) {}
        } message: { Text("バンドを追加すると音が途切れる可能性があります。") }
    }

    private func append() {
        profile?.filters.append(.init(type: .peaking, frequency: 1000, gainDB: 0, q: 1))
    }
}

private struct ManualBandRow: View {
    @Binding var band: AutoEQFilter
    let upper: Double
    let remove: () -> Void

    var body: some View {
        HStack {
            Toggle("有効", isOn: Binding(get: { band.disabled != true }, set: { band.disabled = !$0 }))
                .labelsHidden().toggleStyle(.checkbox)
            Picker("種類", selection: $band.type) {
                Text("Peak").tag(AutoEQFilter.FilterType.peaking)
                Text("Low Shelf").tag(AutoEQFilter.FilterType.lowShelf)
                Text("High Shelf").tag(AutoEQFilter.FilterType.highShelf)
                Text("Low Pass").tag(AutoEQFilter.FilterType.lowPass)
                Text("High Pass").tag(AutoEQFilter.FilterType.highPass)
                Text("Notch").tag(AutoEQFilter.FilterType.notch)
            }.labelsHidden().frame(width: 126)
            field("Hz", $band.frequency, 20...upper)
            field("Q", $band.q, 0.1...20)
            if [.peaking, .lowShelf, .highShelf].contains(band.type) {
                field("dB", Binding(get: { Double(band.gainDB) }, set: { band.gainDB = Float($0) }), -24...24)
            }
            Spacer()
            Button("削除", systemImage: "trash", action: remove).labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
        }
        .controlSize(.small)
    }

    private func field(_ unit: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        let bounded = Binding(get: { min(range.upperBound, max(range.lowerBound, value.wrappedValue)) },
                              set: { value.wrappedValue = min(range.upperBound, max(range.lowerBound, $0)) })
        return HStack(spacing: 3) {
            TextField(unit, value: bounded, format: .number.grouping(.never).precision(.fractionLength(0...2)))
                .monospacedDigit().multilineTextAlignment(.trailing)
                .frame(width: unit == "Hz" ? 88 : 76).accessibilityLabel(Text(unit))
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
        VStack {
            HStack {
                Picker("FFT", selection: $before) {
                    Text("処理前").tag(true)
                    Text("処理後").tag(false)
                }.pickerStyle(.segmented).frame(width: 170)
                Spacer()
                Text("CLIP").foregroundStyle(clipUntil > Date() ? Color.red : .secondary)
            }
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
                context.stroke(path, with: .color(.accentColor), lineWidth: 1.5)
            }
            .frame(height: 96).background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
            HStack {
                Text("20 Hz")
                Spacer()
                Text("\(Int(min(20000, processor.sampleRate / 2)) / 1000) kHz")
            }.font(.caption)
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
