/// Measures what the popup waits on, on generated histories: loading, saving, adding a copy, and
/// searching as each letter is typed. Run in release: `swift run -c release PlasmaBench`.
/// `PlasmaBench --home DIR N` also saves an N-clip history (test key "harness") into DIR's
/// Plasma folder, for measuring the app itself.
import Foundation
import PlasmaCore

func ms(_ f: () -> Void) -> Double {
    let t = DispatchTime.now().uptimeNanoseconds
    f()
    return Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6
}

/// Clips like real ones: prose, links, code, JSON, paths, emails, the odd password and accented word.
func generate(_ n: Int) -> History {
    var rng = SystemRandomNumberGenerator()
    let words = ["the", "invoice", "meeting", "project", "deploy", "review", "budget", "customer", "release", "notes", "draft",
                 "report", "plasma", "clipboard", "search", "école", "café", "naïve", "quarterly", "roadmap", "design", "server"]
    func sentence(_ k: Int) -> String { (0..<k).map { _ in words.randomElement(using: &rng)! }.joined(separator: " ") }
    var h = History()
    let start: UInt64 = 1_767_000_000
    for i in 0..<n {
        let text: String = switch i % 10 {
        case 0: "https://github.com/org\(i % 500)/repo-\(i)/pull/\(i)?utm_source=mail"
        case 1: "func handler\(i)(req: Request) -> Response {\n    let id = req.param(\"id\")\n    return .ok(\(i))\n}"
        case 2: #"{"id":\#(i),"name":"item \#(i)","tags":["a","b"],"price":\#(i % 97).5}"#
        case 3: "/Users/me/Documents/\(sentence(2).replacingOccurrences(of: " ", with: "-"))-\(i).pdf"
        case 4: "person\(i)@example.com"
        case 5: "sk-proj-\(UInt64.random(in: 1...UInt64.max, using: &rng))abcDEF\(i)"
        case 6: sentence(Int.random(in: 40...300, using: &rng))
        default: sentence(Int.random(in: 3...30, using: &rng)) + " \(i)"
        }
        h.add(text, app: "/Applications/App\(i % 20).app", at: start + UInt64(i) * 30)
    }
    return h
}

func median(_ xs: [Double]) -> Double { xs.sorted()[xs.count / 2] }

func bench(_ n: Int) {
    var h = History()
    let build = ms { h = generate(n) }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plasma-bench-\(n)")
    try? FileManager.default.removeItem(at: dir)
    let store = HistoryStore(dir: dir, sealer: AESSealer(passphrase: "harness"))
    let save = ms { try! store.save(h) }
    let size = (try? FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent("history.json").path)[.size] as? Int) ?? 0
    var loaded = History()
    let load = ms { loaded = store.load().history }
    if ProcessInfo.processInfo.environment["SLOW"] != nil {
        let file = try! String(contentsOf: dir.appendingPathComponent("history.json"), encoding: .utf8)
        print("  decrypt: \(ms { _ = AESSealer(passphrase: "harness").open(text: file)! }) ms")
        print("  rebuild History from clips: \(ms { _ = History(clips: h.clips, nextId: h.nextId) }) ms")
    }
    precondition(loaded.clips.count == h.clips.count)
    if ProcessInfo.processInfo.environment["LOADLOOP"] != nil {
        // For profiling: load the saved history over and over.
        for _ in 0..<40 { _ = store.load() }
        exit(0)
    }

    if let loop = ProcessInfo.processInfo.environment["LOOP"] {
        // For profiling: one query, searched from scratch over and over.
        let q = Query(loop)
        for _ in 0..<2_000 { var s = Search(); _ = s.find(q, in: h, today: 1) }
        exit(0)
    }
    // Typing, letter by letter, as the popup searches: each keystroke narrows the last.
    let today: UInt64 = 1_767_000_000
    var typed: [Double] = [], fresh: [Double] = []
    for word in ["github", "invoice total", "école", "handler9", "zqxw", "is:link deploy", "from:app7 notes"] {
        var s = Search()
        for k in 1...word.count {
            let q = Query(String(word.prefix(k)))
            let t = ms { _ = s.find(q, in: h, today: today) }
            typed.append(t)
            var cold = Search()
            var hits = 0
            let c = ms { hits = cold.find(q, in: h, today: today).count }
            fresh.append(c)
            if ProcessInfo.processInfo.environment["SLOW"] != nil, max(t, c) > 3 { print("  slow: \"\(word.prefix(k))\" narrowing \(t) ms, fresh \(c) ms, \(hits) hits") }
        }
    }
    var adds: [Double] = []
    for i in 0..<200 { adds.append(ms { h.add("a new copy \(i) of something", at: today + UInt64(i)) }) }

    func f(_ x: Double) -> String { String(format: "%7.2f", x) }
    print("\(String(n).padding(toLength: 7, withPad: " ", startingAt: 0)) clips | generate \(f(build)) ms | save \(f(save)) ms (\(size / 1024) KB) | load \(f(load)) ms")
    print("        keystroke (narrowing) median \(f(median(typed))) ms, max \(f(typed.max()!)) ms | from scratch median \(f(median(fresh))) ms, max \(f(fresh.max()!)) ms | add copy median \(String(format: "%.3f", median(adds))) ms")
    try? FileManager.default.removeItem(at: dir)
}

// The popup searches on the main thread, which macOS runs at user-interactive priority (on the
// performance cores); measure under the same conditions.
pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0)
let args = CommandLine.arguments
if args.count == 4, args[1] == "--home", let n = Int(args[3]) {
    let dir = URL(fileURLWithPath: args[2]).appendingPathComponent("Library/Application Support/Plasma")
    // Never over a history that's there: it may be someone's real one.
    guard !FileManager.default.fileExists(atPath: dir.path) else {
        print("\(dir.path) already exists; give a home folder without a Plasma history")
        exit(1)
    }
    try! HistoryStore(dir: dir, sealer: AESSealer(passphrase: "harness")).save(generate(n))
    print("saved \(n) clips to \(dir.path)")
} else {
    for n in ProcessInfo.processInfo.environment["N"].flatMap(Int.init).map({ [$0] }) ?? [10_000, 50_000, 100_000] { bench(n) }
}
