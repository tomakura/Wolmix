import Foundation

var book = MixBook()
let base = MixSnapshot(volumes: ["chrome": 0.7])
precondition(book.switchTo("Mac", live: base, initial: .init()) == base)
let blank = MixSnapshot()
precondition(book.switchTo("AG03", live: base, initial: blank) == blank)
let phones = MixSnapshot(volumes: ["chrome": 0.4], mutes: ["music": true],
                         curves: ["music": EQSettings(bandGains: [2])],
                         manual: AutoEQProfile(id: "1", name: "Test", source: .imported, preampDB: -3,
                         filters: [.init(type: .peaking, frequency: 200, gainDB: 3, q: 1)]), manualEnabled: true)
let original = book.selected["AG03"]!
let speaker = book.duplicate("Speaker", live: phones)!
precondition(book.duplicate(" speaker ", live: phones) == nil)
precondition(book.duplicate("  ", live: phones) == nil)
precondition(book.switchTo("AG03", id: speaker, live: phones, initial: blank) == phones)
let loud = MixSnapshot(volumes: ["chrome": 0.6])
precondition(book.switchTo("Mac", live: loud, initial: blank) == base)
book = try JSONDecoder().decode(MixBook.self, from: JSONEncoder().encode(book))
precondition(book.switchTo("AG03", live: base, initial: blank) == loud)
precondition(book.switchTo("AG03", id: original, live: loud, initial: blank) == phones)
precondition(book.switchTo("Mac", id: speaker, live: phones, initial: blank) == nil)
for _ in 0..<500 {
    precondition(book.switchTo("Mac", live: phones, initial: blank) == base)
    precondition(book.switchTo("AG03", live: base, initial: blank) == phones)
}
print("PASS: mix snapshot, clone, validation, serialization, 1000 switches")
