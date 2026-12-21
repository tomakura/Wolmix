// Run next to the built WolmixPluginHost. Pass an installed stereo VST3 path to test both formats.
import Foundation

let chain = PluginChain()
// Reopen the persisted slot in a fresh process without touching installed plug-ins.
if CommandLine.arguments.dropFirst().first == "--reopen" {
    let file = URL(fileURLWithPath: CommandLine.arguments[2])
    let saved = try Data(contentsOf: file)
    let slot = try JSONDecoder().decode(PluginSlot.self, from: saved)
    UserDefaults.standard.register(defaults: [PluginDescriptor.cacheKey: Data("[]".utf8)])
    chain.configure([slot], sampleRate: 48000)
    var dry: [Float] = [0.25, -0.5]
    chain.process(&dry, frames: 1)
    precondition(dry == [0.25, -0.5] && chain.latencyFrames == 0)
    let catalog = try Data(contentsOf: file.appendingPathExtension("catalog"))
    UserDefaults.standard.register(defaults: [PluginDescriptor.cacheKey: catalog])
    NotificationCenter.default.post(name: PluginDescriptor.catalogChanged, object: nil)
    for _ in 0..<500 where chain.latencyFrames == 0 { usleep(10000) }
    precondition(chain.latencyFrames >= 1024)
    let unchanged = try Data(contentsOf: file)
    precondition(saved == unchanged)
    print(slot.name, "restart, missing catalog, dry bypass and reload passed")
    exit(0)
}
var candidates = [("AU", "AudioUnit:Effects/aufx,lpas,appl")]
if CommandLine.arguments.count > 1 { candidates.append(("VST3", CommandLine.arguments[1])) }
for (format, path) in candidates {
    let data = try PluginHost().request("scan", format, candidate: path)
    let effects = try JSONDecoder().decode([PluginDescriptor].self, from: data)
    guard let descriptor = effects.first else { throw PluginFailure("No stereo effect: \(path)") }
    var slot = descriptor.slot
    let host = try PluginHost()
    try host.prepare(slot, descriptor: descriptor, rate: 48000)
    slot.state = try host.request("snapshot", format)
    precondition(!slot.state.isEmpty)
    let encoded = try JSONEncoder().encode(slot)
    let restored = try JSONDecoder().decode(PluginSlot.self, from: encoded)
    precondition(slot == restored)
    let executable = URL(fileURLWithPath: CommandLine.arguments[0])
    let file = executable.deletingLastPathComponent().appendingPathComponent(slot.id.uuidString)
    try encoded.write(to: file)
    try data.write(to: file.appendingPathExtension("catalog"))
    let restart = try Process.run(executable, arguments: ["--reopen", file.path])
    restart.waitUntilExit()
    precondition(restart.terminationStatus == 0)
    UserDefaults.standard.register(defaults: [PluginDescriptor.cacheKey: Data("[]".utf8)])
    chain.configure([restored], sampleRate: 48000)
    precondition(chain.latencyFrames == 0)
    UserDefaults.standard.register(defaults: [PluginDescriptor.cacheKey: data])
    NotificationCenter.default.post(name: PluginDescriptor.catalogChanged, object: nil)
    for _ in 0..<500 where chain.latencyFrames == 0 { usleep(10000) }
    precondition(chain.latencyFrames >= 1024, PluginChain.status(slot.id) ?? "not started")
    var audio = [Float](repeating: 0, count: 512)
    var output = [Float]()
    for i in 0..<40 {
        audio.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
        if i == 0 { audio[0] = 0.5; audio[1] = 0.5 }
        chain.process(&audio, frames: 256)
        usleep(5500)
        if i >= 4 { output += audio }
    }
    precondition(output.contains { abs($0) > 0.00001 } && output.allSatisfy(\.isFinite))
    print(descriptor.name, PluginChain.status(slot.id) ?? "", "peak", output.map(abs).max()!)
    let originalLatency = chain.latencyFrames
    var large = [Float](repeating: 0, count: 4096)
    for i in 0..<10 {
        large[0] = i == 8 ? 0.5 : 0
        chain.process(&large, frames: 2048)
        usleep(45000)
    }
    precondition(chain.latencyFrames == originalLatency + 1024)
    precondition(large.contains { abs($0) > 0.00001 })
    let isolated = try PluginStage(slot, descriptor, 48000)
    for _ in 0..<500 where isolated.latency == 0 { usleep(10000) }
    precondition(isolated.latency > 0)
    isolated.simulateCrash()
    for _ in 0..<100 where isolated.latency > 0 { usleep(10000) }
    precondition(isolated.latency == 0)
    audio[0] = 0.8
    isolated.render(&audio, 256)
    precondition(audio[0] == 0.8)
    var bypass = slot
    bypass.bypassed = true
    chain.configure([bypass], sampleRate: 48000)
    audio[0] = 0.7
    chain.process(&audio, frames: 256)
    precondition(audio[0] == 0.7 && chain.latencyFrames == 0)
}
