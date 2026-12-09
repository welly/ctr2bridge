import Foundation
import Testing
@testable import CTR2Core

private let repo = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

private func read(_ path: String) throws -> String {
    try String(contentsOf: repo.appendingPathComponent(path), encoding: .utf8)
}

@Suite("README matches the code")
struct ReadmeTests {
    @Test func theActionListIsCurrent() throws {
        let readme = try read("README.md")
        let start = try #require(readme.range(of: "<!-- actions:start -->\n"))
        let end = try #require(readme.range(of: "<!-- actions:end -->"))
        let inReadme = String(readme[start.upperBound..<end.lowerBound])
        #expect(inReadme == ActionReference.markdown(),
                "README's action list is out of date: replace it with the output of `ctr2bridge actions`")
    }

    @Test func listsEveryActionAndFeature() {
        let md = ActionReference.markdown()
        for a in Action.allCases { #expect(md.contains("`\(a.rawValue)`"), "\(a.rawValue)") }
        for f in CIVCatalogue.ic7300MK2.features where Action(rawValue: f.id) == nil {
            #expect(md.contains("`\(f.id)`"), "\(f.id)")
        }
    }
}

@Suite("The configurator only offers valid actions")
struct ConfiguratorTests {
    /// The configurator's ACT entries: (key, label, kind).
    private func entries() throws -> [(key: String, label: String, kind: String)] {
        let html = try read("tools/configurator.html")
        let start = try #require(html.range(of: "const ACT = {"))
        let end = try #require(html.range(of: "\n};", range: start.upperBound..<html.endIndex))
        let block = html[start.upperBound..<end.lowerBound]
        let re = try NSRegularExpression(pattern: #"^\s*'?([A-Za-z0-9=\-]+)'?:\['([^']*)','[^']*','(knob|btn|ptt)'"#,
                                         options: .anchorsMatchLines)
        let ns = String(block) as NSString
        return re.matches(in: String(block), range: NSRange(location: 0, length: ns.length)).map {
            (ns.substring(with: $0.range(at: 1)), ns.substring(with: $0.range(at: 2)), ns.substring(with: $0.range(at: 3)))
        }
    }

    @Test func hasEntries() throws {
        #expect(try entries().count > 50)
    }

    @Test func labelsFitTheQuad() throws {
        for e in try entries() { #expect(e.label.count <= 8, "\(e.key): \"\(e.label)\"") }
    }

    /// Builds the controls the configurator would write for every entry and runs the bridge's start-up check on them.
    @Test func everyEntryPassesTheBridgesChecks() throws {
        var controls: [String] = []
        for (i, e) in try entries().enumerated() {
            let parts = e.key.split(separator: "=", maxSplits: 1).map(String.init)
            let set = parts.count > 1 ? #", "set": "\#(parts[1])""# : ""
            switch e.kind {
            case "knob":
                let encoder = (parts[0] == "rit" || parts[0] == "xit") ? "SliderB" : "WheelA"
                controls.append(#"{ "midi": { "type": "cc", "channel": 1, "number": \#(i) }, "action": "\#(parts[0])"\#(set), "encoder": "\#(encoder)" }"#)
            default:
                controls.append(#"{ "midi": { "type": "note", "channel": 1, "number": \#(i) }, "action": "\#(parts[0])"\#(set) }"#)
            }
        }
        _ = try EngineHarness(controls.joined(separator: ","))
    }

    @Test func knobsAndButtonsAreTheRightKind() throws {
        let cat = CIVCatalogue.ic7300MK2
        for e in try entries() {
            let action = ControlAction(String(e.key.split(separator: "=")[0]))
            let isKnob: Bool
            switch action {
            case .builtIn(let a): isKnob = a.isKnob
            case .feature(let id):
                switch cat[id]?.kind {
                case .level?, .number?: isKnob = true
                default: isKnob = false
                }
            }
            if e.kind == "ptt" { #expect(action == .builtIn(.ptt)) }
            else { #expect(isKnob == (e.kind == "knob"), "\(e.key) is listed as \(e.kind)") }
        }
    }

    @Test func offersEveryFeatureAndBuiltInAction() throws {
        let keys = Set(try entries().map { String($0.key.split(separator: "=")[0]) })
        for f in CIVCatalogue.ic7300MK2.features { #expect(keys.contains(f.id), "\(f.id)") }
        for a in Action.allCases where a != .civ { #expect(keys.contains(a.rawValue), "\(a.rawValue)") }
    }

    @Test func listensToTheQuad() throws {
        #expect(try read("tools/configurator.html").contains("midiSource:'M5STACK'"))
    }
}
