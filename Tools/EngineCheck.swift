import Foundation

@main struct EngineCheck {
    static var checks = 0
    static func expect(_ value: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        if !value() { fatalError(message) }
    }
    static func main() throws {
        let media = Media(
            id: UUID(), title: "Synthetic clip", file: "test.mov", duration: 5, bytes: 0, isAudio: false,
            hasSound: true,
            peaks: [Float](repeating: 0.08, count: 100) + [Float](repeating: 0, count: 50)
                + [Float](repeating: 0.11, count: 100), frames: 0)
        let source = Clip(source: media.id, input: 0, output: 5)
        var p = Project(name: "Test edit", clips: [source])
        let original = p
        p.layers.append(Layer(kind: .text, start: 3.4, length: 1.2, text: "Check"))
        let gaps = AutoCut.apply(to: &p, media: [media.id: media], pause: 0.55)
        expect(gaps == 1 && p.clips.count == 2, "gap count")
        expect(abs(p.duration - 4.26) < 0.0001, "speech padding")
        expect(abs(p.layers[0].start - 2.66) < 0.001, "ripple layers")
        expect(p.clips[0].output <= p.clips[1].input, "time order")
        expect(original.duration == 5 && original.layers.isEmpty, "immutable undo snapshot")
        expect(!p.split(at: p.duration) && !p.split(at: 0), "invalid split")
        expect(p.split(at: 0.25), "split inside")
        expect(abs(p.duration - 4.26) < 0.0001, "duration after split")
        p.edits[UUID()] = "check"
        let data = try JSONEncoder().encode(p)
        let read = try JSONDecoder().decode(Project.self, from: data)
        expect(p == read, "save and load")
        var voice = media
        voice.words = ["Go", "to", "go", "to", "um", "school."].enumerated().map { i, s in
            let time = Double(i) * 0.7
            return Word(start: time, end: time + 0.37, text: s)
        }
        let words = voice.words
        let spoken = AutoCut.spokenCuts(words, fillers: true, repeats: true)
        expect(spoken.count == 2, "fillers and retakes")
        var q = original
        let lookup = [voice.id: voice]
        _ = AutoCut.apply(to: &q, media: lookup, fillers: true, repeats: true)
        expect(q.transcript(lookup).map(\.key) == ["go", "to", "school"], "remaining words and order")
        q.edits[words.last!.id] = "town."
        expect(q.transcript(lookup).last?.text == "town.", "caption correction")
        for style in CaptionStyle.allCases {
            let phrases = Phrase.make(words, style: style)
            expect(phrases.flatMap(\.words) == words, "word preservation")
            expect(Phrase.at(-0.1, in: phrases) == nil, "early phrase")
            expect(Phrase.at(4.3, in: phrases) == nil, "late phrase")
            for word in words {
                expect(Phrase.at(word.start + 0.1, in: phrases)?.words.contains(word) == true, "timed highlight")
            }
        }
        let subtitle = Phrase.subtitles(q.transcript(lookup), style: .blast, duration: q.duration)
        expect(
            subtitle.contains("town.") && !subtitle.contains("school") && !subtitle.contains("um"),
            "SRT corrections and cuts")
        expect(subtitle.components(separatedBy: " --> ").count == 4, "SRT cue count")
        let stopped = Phrase.subtitles(
            [Word(start: 3601.12, end: 3601.99, text: "Stop\nnow")], style: .classic, duration: 3602)
        expect(stopped == "1\r\n01:00:01,120 --> 01:00:02,000\r\nStop now\r\n", "SRT hours and duration cap")
        expect(Phrase.subtitles([], style: .pop, duration: 2).isEmpty, "empty subtitles")
        for recipe in Recipe.all {
            var r = original
            let plan = EditPlan.local(recipe.style.rawValue + " captions, warm look, title: Example")
            _ = plan.apply(&r, media: lookup)
            expect(
                r.captions && r.brand.style == recipe.style && r.look == .glow && r.layers.last?.text == "Example",
                "recipe prompt")
        }
        for a in Aspect.allCases {
            for v in [720, 1080, 1440, 2160] {
                let size = a.size(short: v)
                expect(abs(Double(size.width / size.height) - a.ratio) < 0.002, "canvas ratio")
                expect(Int(size.height) % 2 == 0 && Int(size.width) % 2 == 0, "encoder bounds")
            }
        }
        var s: UInt64 = 849501
        func random() -> Double {
            s = 6_364_136_223_846_793_005 &* s &+ 1_442_695_040_888_963_407
            return Double(s >> 32) / 4294967296.0
        }
        for _ in 0..<2000 {
            var doc = original
            for _ in 0..<3 { _ = doc.split(at: random() * 5) }
            let before = doc.duration
            let cuts = (0..<6).map { _ in
                let t = random() * 7 - 1
                return Interval(start: t, end: t + random() * 1.4)
            }
            _ = AutoCut.remove(cuts, from: &doc)
            expect(doc.duration > 0 && doc.duration <= before + 0.00001, "duration invariant")
            expect(doc.clips.allSatisfy { $0.input >= 0 && $0.output <= 5.00001 && $0.length > 0 }, "source bounds")
            expect(doc.boundaries.count == doc.clips.count + 1, "timeline boundary count")
            expect(Set(doc.clips.map(\.id)).count == doc.clips.count, "unique tracks")
            expect(doc.boundaries == doc.boundaries.sorted(), "ordered boundaries")
        }
        let quiet = AudioEnvelope.quietSpans(original, media: [media.id: media])
        expect(quiet.count == 1, "speech gate intervals")
        for main in [true, false] {
            for speed in [0.5, 1, 1.5, 2] {
                var edit = original
                edit.clips[0].speed = speed
                let spans = AudioEnvelope.quietSpans(edit, media: [media.id: media])
                let gain = AudioEnvelope.gain(
                    start: 0, length: edit.duration, volume: 0.8, quiet: spans, voice: main, enabled: true)
                expect(gain.first?.level == 0 && gain.last?.level == 0, "ramp endpoints")
                expect(gain.map(\.t) == gain.map(\.t).sorted(), "ordered ramps")
                expect(gain.allSatisfy { $0.level >= 0 && $0.level <= 1 }, "valid volume")
                expect(gain.filter { $0.level > 0 }.count >= 4, "volume automation")
                expect(abs((spans.first?.start ?? 0) * speed - 2.1092) < 0.02, "speed-mapped audio")
            }
        }
        let callback = "/auth/callback?state=fixture&code=demo"
        let first = try CallbackCheck.resolve(path: callback + "&client_id=issued", state: "fixture", client: nil)
        expect(first.id == "issued" && first.code == "demo", "register with issued client")
        let next = try CallbackCheck.resolve(path: callback, state: "fixture", client: "issued")
        expect(next.id == first.id, "returning account")
        for path in [
            callback, callback + "&client_id=dynamic_agent_client", callback + "&client_id=a&client_id=b",
            callback + "&state=x&client_id=issued", callback + "&error=access_denied&client_id=issued",
            callback + "&error&client_id=issued", callback + "&client_id=issued#invalid",
            "/auth/callback?state=wrong&code=demo&client_id=issued", "/other?state=fixture&code=demo&client_id=issued",
        ] {
            let outcome = try? CallbackCheck.resolve(path: path, state: "fixture", client: nil)
            expect(outcome == nil, "reject invalid registration")
        }
        let mismatch = try? CallbackCheck.resolve(
            path: callback + "&client_id=another", state: "fixture", client: "issued")
        expect(mismatch == nil, "wrong account")
        expect(!CallbackCheck.canUse("openid profile email"), "insufficient permission")
        expect(CallbackCheck.canUse("resource.invoke chatgpt.tokens.use.direct"), "plan scope")
        var stream = PlanStream()
        try stream.receive("event: response.output_text.delta")
        try stream.receive(#"data: {"type":"response.output_text.delta","delta":"{\"style\":"}"#)
        try stream.receive(#"data: {"type":"response.output_text.delta","delta":"\"Neon\"}"}"#)
        expect((try? stream.result()) == nil, "no incomplete edits")
        try stream.receive(#"data: {"type":"response.completed"}"#)
        let plan = try stream.result()
        expect(plan.style == "Neon", "complete streamed response")
        for item in ["response.failed", "error", "response.incomplete"] {
            var rejected = PlanStream()
            do {
                try rejected.receive("data: {\"type\":\"" + item + "\"}")
                expect(false, "server error")
            } catch { expect(!rejected.done, "reject failed response") }
        }
        let bounds = (0...4000).map { Double($0) * 0.25 }
        for i in 0...1500 {
            let anchor = Double(i) / 1.5
            let visible = TimelineIndex.visible(bounds, time: anchor, radius: 1.25)
            expect(visible.lowerBound >= 0 && visible.upperBound <= 4000, "window bounds")
            expect(visible.count <= 12 && !visible.isEmpty, "bounded visible strip")
            expect(visible.contains(min(3999, Int(anchor * 4))), "playhead inside window")
        }
        for code in [500, 502, 503, 504, 520] {
            expect(ReadRetry.delay(method: "GET", status: code, attempt: 0) != nil, "retry temporary reads")
            expect(ReadRetry.delay(method: "GET", status: code, attempt: 2) == nil, "bounded retries")
            expect(ReadRetry.delay(method: "POST", status: code, attempt: 0) == nil, "never retry billed requests")
        }
        for code in [200, 400, 401, 403, 429] {
            expect(
                ReadRetry.delay(method: "GET", status: code, attempt: 0) == nil,
                "never retry credentials or rate limits")
        }
        var noLoss = original
        expect(
            AutoCut.remove([Interval(start: -4, end: 999)], from: &noLoss) == 0 && noLoss == original,
            "protect last clip")
        print("PASS \(checks) checks including 2000 randomized timeline trials")
    }
}
