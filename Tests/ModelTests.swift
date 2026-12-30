import XCTest

@testable import Rillcut

final class ModelTests: XCTestCase {
    func testUndoDataRoundTrip() throws {
        var p = Project(name: "Trim", clips: [Clip(source: UUID(), input: 0, output: 12)])
        p.layers = [Layer(kind: .video, start: 1, length: 2)]
        p.edits[UUID()] = "yes"
        XCTAssertEqual(p, try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p)))
    }
    func testSplitKeepsDurationAndUniqueIDs() {
        var p = Project(name: "A", clips: [Clip(source: UUID(), input: 0.2, output: 5.2, speed: 2)])
        XCTAssertTrue(p.split(at: 1))
        XCTAssertFalse(p.split(at: 1.01))
        XCTAssertEqual(p.duration, 2.5, accuracy: 0.0001)
        XCTAssertEqual(p.clips[0].output, 2.2, accuracy: 0.0001)
        XCTAssertNotEqual(p.clips[0].id, p.clips[1].id)
    }
    func testRippleCutAndSafety() {
        let c = Clip(source: UUID(), input: 0, output: 5)
        var p = Project(name: "A", clips: [c, c.piece(2, 4)])
        p.layers = [Layer(kind: .text, start: 5.5, length: 1)]
        XCTAssertEqual(AutoCut.remove([Interval(start: 1, end: 3), Interval(start: 2, end: 5)], from: &p), 1)
        XCTAssertEqual(p.duration, 3, accuracy: 0.001)
        XCTAssertEqual(p.layers.first?.start, 1.5)
        XCTAssertEqual(AutoCut.remove([Interval(start: 0, end: 3)], from: &p), 0)
        XCTAssertEqual(p.duration, 3, accuracy: 0.001)
    }
    func testSilenceMargins() {
        let m = Media(
            id: UUID(), title: "A", file: "a.mov", duration: 3, bytes: 0, isAudio: false, hasSound: true,
            peaks: Array(repeating: 0.1, count: 50) + Array(repeating: 0, count: 50) + Array(repeating: 0.1, count: 50),
            frames: 0)
        let gaps = AutoCut.silence(m, pause: 0.5, threshold: -38)
        XCTAssertEqual(gaps.count, 1)
        XCTAssertEqual(gaps.first?.start ?? 0, 1.13, accuracy: 0.001)
        XCTAssertEqual(gaps.first?.end ?? 0, 1.87, accuracy: 0.001)
    }
    func testSpeechAndPhrases() {
        let words = ["Today", "we", "today", "we", "um", "begin"].enumerated().map { i, value in
            Word(start: Double(i), end: Double(i) + 0.7, text: value)
        }
        XCTAssertEqual(AutoCut.spokenCuts(words, fillers: true, repeats: true).count, 2)
        let phrases = Phrase.make(words, style: .blast)
        XCTAssertEqual(Phrase.at(2.1, in: phrases)?.words.first?.text, "today")
        XCTAssertNil(Phrase.at(6, in: phrases))
    }
    func testLocalEdits() {
        let plan = EditPlan.local("Punchy cut, neon captions, warm look, title: Ready")
        var p = Project(name: "A", clips: [Clip(source: UUID(), input: 0, output: 5)])
        _ = plan.apply(&p, media: [:])
        XCTAssertEqual(p.layers.first?.text, "Ready")
        XCTAssertTrue(p.captions && p.punch && p.look == .glow && p.brand.style == .neon)
    }
    func testRegistration() throws {
        let p = try AuthorizationAttempt(port: 25254, client: nil, host: "urn:uuid:" + UUID().uuidString)
        XCTAssertEqual(p.redirect, "http://127.0.0.1:25254/auth/callback")
        let path = "/auth/callback?state=" + p.state + "&code=sample"
        XCTAssertThrowsError(try p.accept(path: path))
        XCTAssertThrowsError(try p.accept(path: path + "&client_id=dynamic_agent_client"))
        let grant = try p.accept(path: path + "&client_id=issued")
        XCTAssertEqual(grant.form["redirect_uri"], p.redirect)
        XCTAssertEqual(grant.client, "issued")
        XCTAssertEqual(grant.form["code_verifier"], p.verifier)
        XCTAssertFalse(p.url.absoluteString.contains(p.verifier))
    }
    @MainActor func testOAuthRejections() async throws {
        let p = try AuthorizationAttempt(port: 29003, client: "issued", host: "urn:uuid:" + UUID().uuidString)
        let path = "/auth/callback?state=" + p.state + "&code=sample"
        XCTAssertEqual(try p.accept(path: path).client, "issued")
        XCTAssertThrowsError(try p.accept(path: "/auth/callback?state=wrong&code=sample"))
        XCTAssertThrowsError(try p.accept(path: path + "&state=invalid"))
        XCTAssertThrowsError(try p.accept(path: path + "&client_id=unknown"))
        XCTAssertThrowsError(try p.accept(path: path + "&error=access_denied"))
        XCTAssertFalse(Assistant.canUse("openid email"))
        XCTAssertTrue(Assistant.canUse(AuthorizationAttempt.scopes))
        XCTAssertThrowsError(
            try Identity.validate("not.signed.token", client: "issued", nonce: p.nonce, keys: .init(keys: [])))
    }
}
