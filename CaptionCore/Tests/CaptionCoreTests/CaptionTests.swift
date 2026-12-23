import XCTest
@testable import CaptionCore

final class CaptionStoreTests: XCTestCase {
    func testLivePhraseIsRewrittenThenFinalised() {
        var store = CaptionStore()
        store.apply(text: "Hello", isFinal: false)
        store.apply(text: "Hello every", isFinal: false)
        store.apply(text: "Hello everyone.", isFinal: true)
        store.apply(text: "What", isFinal: false)
        XCTAssertEqual(store.segments.map(\.source), ["Hello everyone.", "What"])
        XCTAssertEqual(store.segments.map(\.isFinal), [true, false])
    }

    func testUnchangedLiveTextNeedsNoTranslation() {
        var store = CaptionStore()
        XCTAssertNotNil(store.apply(text: "Hello", isFinal: false))
        XCTAssertNil(store.apply(text: " Hello ", isFinal: false))
        XCTAssertEqual(store.apply(text: "Hello", isFinal: true)?.isFinal, true)
    }

    func testOlderTranslationCannotReplaceNewerOne() {
        var store = CaptionStore()
        let first = store.apply(text: "Hello", isFinal: false)!
        let second = store.apply(text: "Hello everyone", isFinal: false)!
        XCTAssertTrue(store.applyTranslation(id: second.id, revision: second.revision, text: "大家好"))
        XCTAssertFalse(store.applyTranslation(id: first.id, revision: first.revision, text: "你好"))
        XCTAssertEqual(store.recentTranslation(1), "大家好")
    }

    func testCapacityAndEmptyFinal() {
        var store = CaptionStore(capacity: 2)
        for text in ["one", "two", "three"] { store.apply(text: text, isFinal: true) }
        XCTAssertEqual(store.recentSource(5), "two three")
        store.apply(text: "um", isFinal: false)
        store.apply(text: "", isFinal: true)
        XCTAssertEqual(store.segments.last?.source, "three")
        XCTAssertFalse(store.applyTranslation(id: 0, revision: 1, text: "一"))
    }
}

final class LanguageSwitchTests: XCTestCase {
    func testChinesePhrasesJoinWithoutSpaces() {
        var store = CaptionStore()
        store.apply(text: "大家好，", isFinal: true)
        store.apply(text: "欢迎回来。", isFinal: false)
        XCTAssertEqual(store.recentSource(2, separator: ""), "大家好，欢迎回来。")
    }

    func testTranslationFromBeforeTheSwitchIsIgnored() {
        var store = CaptionStore()
        let old = store.apply(text: "Hello", isFinal: false)!
        store.clear()
        store.apply(text: "大家好", isFinal: false)
        XCTAssertFalse(store.applyTranslation(id: old.id, revision: old.revision, text: "你好"))
        XCTAssertEqual(store.recentTranslation(1), "")
    }

    func testSchedulerResetDropsQueuedWork() {
        var scheduler = TranslationScheduler()
        scheduler.submit(TranslationRequest(segmentID: 0, revision: 1, text: "a", isFinal: true))
        _ = scheduler.next(now: 0)
        scheduler.submit(TranslationRequest(segmentID: 1, revision: 1, text: "b", isFinal: false))
        scheduler.reset()
        XCTAssertNil(scheduler.next(now: 100))
    }
}

final class TranslationSchedulerTests: XCTestCase {
    private func request(_ id: Int, _ revision: Int, final: Bool = false) -> TranslationRequest {
        TranslationRequest(segmentID: id, revision: revision, text: "\(id)-\(revision)", isFinal: final)
    }

    func testLiveIsThrottledAndUsesNewestText() {
        var scheduler = TranslationScheduler(liveInterval: 0.8)
        scheduler.submit(request(0, 1))
        XCTAssertEqual(scheduler.next(now: 0)?.revision, 1)
        scheduler.submit(request(0, 2))
        XCTAssertNil(scheduler.next(now: 5), "one request at a time")
        scheduler.finish()
        scheduler.submit(request(0, 3))
        XCTAssertEqual(scheduler.next(now: 0.9)?.revision, 3)
        scheduler.finish()
        scheduler.submit(request(0, 4))
        XCTAssertNil(scheduler.next(now: 1.0))
    }

    func testFinalSkipsThrottleAndReplacesItsLiveRequest() {
        var scheduler = TranslationScheduler(liveInterval: 0.8)
        scheduler.submit(request(0, 1))
        _ = scheduler.next(now: 0)
        scheduler.finish()
        scheduler.submit(request(0, 2))
        scheduler.submit(request(0, 3, final: true))
        XCTAssertEqual(scheduler.next(now: 0.1)?.revision, 3)
        scheduler.finish()
        XCTAssertNil(scheduler.next(now: 10))
    }

    func testBacklogDropsOldestFinals() {
        var scheduler = TranslationScheduler(maxPendingFinals: 2)
        for id in 0..<4 { scheduler.submit(request(id, 1, final: true)) }
        XCTAssertEqual(scheduler.next(now: 0)?.segmentID, 2)
        scheduler.finish()
        XCTAssertEqual(scheduler.next(now: 0)?.segmentID, 3)
    }
}

final class TextTailTests: XCTestCase {
    func testKeepsNewestWords() {
        XCTAssertEqual(TextTail.longestFitting("one two three", fits: { $0.count <= 9 }), "two three")
        XCTAssertEqual(TextTail.longestFitting("short", fits: { $0.count <= 9 }), "short")
        XCTAssertEqual(TextTail.longestFitting("unbreakable", fits: { $0.count <= 3 }), "")
    }

    func testChineseCutsAtAnyCharacter() {
        XCTAssertEqual(TextTail.longestFitting("大家好我是小明", fits: { $0.count <= 4 }), "我是小明")
    }
}

final class StreamClockTests: XCTestCase {
    func testLatencySurvivesGapInSource() {
        var clock = StreamClock()
        clock.advance(seconds: 1, capturedAt: 101)
        XCTAssertEqual(clock.latency(ofStreamTime: 1, now: 101.5)!, 0.5, accuracy: 1e-9)
        clock.advance(seconds: 1, capturedAt: 111) // source was silent for 9 s
        XCTAssertEqual(clock.latency(ofStreamTime: 1.5, now: 111)!, 0.5, accuracy: 1e-9)
    }
}
