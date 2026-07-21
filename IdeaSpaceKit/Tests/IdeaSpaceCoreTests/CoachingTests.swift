import Foundation
import SwiftData
import Testing
@testable import IdeaSpaceCore

// Today-view intelligence: the NextActionCoach pipeline (post-processing,
// deterministic fallback, persistent cache), the StatsEngine pace/ETA math, and
// the money-path invariant that coaching never touches the AI cap ledger.
// Everything here is model-free and deterministic — the generative path is never
// exercised (its availability is host-dependent).

@Suite("Coaching")
struct CoachingTests {

    private func tempCacheURL() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "coach-\(UUID().uuidString).json")
    }

    // MARK: - postProcess accept / reject matrix

    @Test("postProcess accepts a clean framing verbatim")
    func postProcessAcceptsClean() {
        let line = "Tonight after dinner, sit at the kitchen table and measure opening three."
        #expect(NextActionCoach.postProcess(line, stepTitle: "Order the new doors") == line)
    }

    @Test("postProcess trims and strips wrapping quotes (straight and curly)")
    func postProcessStripsQuotes() {
        #expect(NextActionCoach.postProcess("  \"Start at the desk tonight.\"  ", stepTitle: "x")
                == "Start at the desk tonight.")
        #expect(NextActionCoach.postProcess("\u{201C}Start at the desk tonight.\u{201D}", stepTitle: "x")
                == "Start at the desk tonight.")
        #expect(NextActionCoach.postProcess("\u{2018}Start at the desk.\u{2019}", stepTitle: "x")
                == "Start at the desk.")
    }

    @Test("postProcess rejects empty or whitespace-only output")
    func postProcessRejectsEmpty() {
        #expect(NextActionCoach.postProcess("", stepTitle: "x") == nil)
        #expect(NextActionCoach.postProcess("   \n  ", stepTitle: "x") == nil)
        // Quotes stripped down to nothing is also a rejection.
        #expect(NextActionCoach.postProcess("\"\"", stepTitle: "x") == nil)
    }

    @Test("postProcess rejects lines containing a link")
    func postProcessRejectsURL() {
        #expect(NextActionCoach.postProcess("Open https://example.com and order.", stepTitle: "x") == nil)
        #expect(NextActionCoach.postProcess("Check www.homedepot.com first.", stepTitle: "x") == nil)
        #expect(NextActionCoach.postProcess("Order it from homedepot.com tonight.", stepTitle: "x") == nil)
    }

    @Test("postProcess rejects a verbatim restatement of the step")
    func postProcessRejectsRestatement() {
        #expect(NextActionCoach.postProcess("Order the new doors", stepTitle: "Order the new doors") == nil)
        // Normalized: case and trailing punctuation differences still count as a restatement.
        #expect(NextActionCoach.postProcess("order the new doors.", stepTitle: "Order the New Doors") == nil)
    }

    @Test("postProcess truncates an over-long line at a word boundary")
    func postProcessTruncates() {
        let raw = String(repeating: "start the very first small step right now and keep going ", count: 5)
        #expect(raw.count > NextActionCoach.lineCharacterCap)
        let result = NextActionCoach.postProcess(raw, stepTitle: "irrelevant")
        #expect(result != nil)
        #expect((result?.count ?? .max) <= NextActionCoach.lineCharacterCap)
        #expect(result?.hasSuffix("…") == true)
    }

    // MARK: - Deterministic fallback

    @Test("Fallback is deterministic and stable for a given node and tone")
    func fallbackStable() {
        let node = UUID()
        let request = CoachingRequest(nodeID: node, stepTitle: "Order the new doors",
                                      projectTitle: "Kitchen", tone: ToneProfile(tone: .coach))
        let a = CoachingFallback.line(for: request)
        let b = CoachingFallback.line(for: request)
        #expect(a == b)
        #expect(!a.isModelGenerated)
        // Rebuilt from scratch — proves the FNV seed, not a per-process Hasher.
        let rebuilt = CoachingRequest(nodeID: node, stepTitle: "Order the new doors",
                                      projectTitle: "Kitchen", tone: ToneProfile(tone: .coach))
        #expect(CoachingFallback.line(for: rebuilt).text == a.text)
        // A short step surfaces verbatim in the framing.
        #expect(a.text.contains("Order the new doors"))
    }

    @Test("Fallback varies across nodes for the same tone")
    func fallbackVariesByNode() {
        var outputs = Set<String>()
        for _ in 0..<40 {
            let request = CoachingRequest(nodeID: UUID(), stepTitle: "Sand the wall",
                                          projectTitle: "P", tone: ToneProfile(tone: .drillSergeant))
            outputs.insert(CoachingFallback.line(for: request).text)
        }
        #expect(outputs.count > 1)
    }

    @Test("Fallback is voiced per tone")
    func fallbackPerTone() {
        let node = UUID()
        let tones: [Tone] = [.justTheFacts, .coach, .cheerleader, .drillSergeant]
        let lines = tones.map {
            CoachingFallback.line(for: CoachingRequest(
                nodeID: node, stepTitle: "Tape the trim", projectTitle: "P", tone: ToneProfile(tone: $0)
            )).text
        }
        // The same variant index into four distinct template families -> distinct lines.
        #expect(Set(lines).count >= 2)
    }

    @Test("Fallback condenses a very long step at a word boundary")
    func fallbackCondensesLongStep() {
        let longStep = "Measure every single cabinet opening across the entire kitchen including the pantry and the island before ordering anything at all"
        let request = CoachingRequest(nodeID: UUID(), stepTitle: longStep,
                                      projectTitle: "P", tone: ToneProfile(tone: .justTheFacts))
        let line = CoachingFallback.line(for: request)
        #expect(line.text.contains("…"))
        #expect(!line.text.contains(longStep))
    }

    // MARK: - Content hash

    @Test("Content hash depends on step, detail and tone — not node or project identity")
    func contentHashComposition() {
        let base = CoachingRequest(nodeID: UUID(), stepTitle: "A", stepDetail: "d",
                                   projectTitle: "P", tone: ToneProfile(tone: .coach))
        // Same content, different node -> same hash (node id is the other half of the key).
        let sameContentDifferentNode = CoachingRequest(nodeID: UUID(), stepTitle: "A", stepDetail: "d",
                                                       projectTitle: "P", tone: ToneProfile(tone: .coach))
        #expect(base.contentHash == sameContentDifferentNode.contentHash)
        // Editing the step changes the hash.
        let editedStep = CoachingRequest(nodeID: base.nodeID, stepTitle: "A2", stepDetail: "d",
                                         projectTitle: "P", tone: ToneProfile(tone: .coach))
        #expect(base.contentHash != editedStep.contentHash)
        // Changing tone changes the hash.
        let differentTone = CoachingRequest(nodeID: base.nodeID, stepTitle: "A", stepDetail: "d",
                                            projectTitle: "P", tone: ToneProfile(tone: .drillSergeant))
        #expect(base.contentHash != differentTone.contentHash)
        // Project title is NOT part of the content hash.
        let differentProject = CoachingRequest(nodeID: base.nodeID, stepTitle: "A", stepDetail: "d",
                                               projectTitle: "OTHER", tone: ToneProfile(tone: .coach))
        #expect(base.contentHash == differentProject.contentHash)
    }

    // MARK: - Cache

    @Test("Cache round-trips a hit and misses a changed content hash")
    func cacheRoundTripAndInvalidation() async {
        let cache = CoachingCache(fileURL: tempCacheURL())
        let node = UUID()
        let key1 = CoachingCache.Key(nodeID: node, contentHash: "h1")
        await cache.store("line one", for: key1)
        #expect(await cache.value(for: key1) == "line one")
        // Same node, edited content -> different hash -> miss (stale line never served).
        let key2 = CoachingCache.Key(nodeID: node, contentHash: "h2")
        #expect(await cache.value(for: key2) == nil)
        // Original still present until evicted.
        #expect(await cache.value(for: key1) == "line one")
    }

    @Test("A stored line survives a fresh cache instance at the same URL")
    func cachePersistsAcrossInstances() async {
        let url = tempCacheURL()
        let key = CoachingCache.Key(nodeID: UUID(), contentHash: "abc123")
        let first = CoachingCache(fileURL: url)
        await first.store("At 7pm, open the laptop and order.", for: key)
        // A brand-new instance reads the same on-disk file with the same stable key.
        let second = CoachingCache(fileURL: url)
        #expect(await second.value(for: key) == "At 7pm, open the laptop and order.")
    }

    @Test("removeAll clears the cache")
    func cacheRemoveAll() async {
        let cache = CoachingCache(fileURL: tempCacheURL())
        await cache.store("a", for: .init(nodeID: UUID(), contentHash: "x"))
        await cache.store("b", for: .init(nodeID: UUID(), contentHash: "y"))
        #expect(await cache.count() == 2)
        await cache.removeAll()
        #expect(await cache.count() == 0)
    }

    @Test("Cache evicts down to maxEntries, keeping the newest")
    func cacheEviction() async {
        let cache = CoachingCache(fileURL: tempCacheURL(), maxEntries: 2)
        let newest = CoachingCache.Key(nodeID: UUID(), contentHash: "3")
        await cache.store("1", for: .init(nodeID: UUID(), contentHash: "1"))
        await cache.store("2", for: .init(nodeID: UUID(), contentHash: "2"))
        await cache.store("3", for: newest)
        #expect(await cache.count() == 2)
        #expect(await cache.value(for: newest) == "3")
    }

    // MARK: - Coach-level gating (fallback path, model never invoked)

    @Test("Coach returns the deterministic fallback when generation is disabled")
    func coachFallsBackWhenDisabled() async {
        let coach = NextActionCoach(cache: CoachingCache(fileURL: tempCacheURL()))
        let request = CoachingRequest(nodeID: UUID(), stepTitle: "Cut in the edges",
                                      projectTitle: "Paint the wall", tone: ToneProfile(tone: .cheerleader))
        let line = await coach.coachingLine(for: request, generativeEnabled: false)
        #expect(!line.isModelGenerated)
        #expect(line == CoachingFallback.line(for: request))
    }

    // MARK: - Money-path invariant

    @Test("Coaching never writes to the usage ledger")
    func coachingLeavesLedgerUntouched() async throws {
        let context = try EngineTestSupport.makeContext()
        // Seed a ledger with a known count; coaching must leave it exactly as-is.
        let ledger = UsageLedger(monthKey: "2026-07")
        ledger.aiPlanCount = 2
        context.insert(ledger)
        try context.save()

        let coach = NextActionCoach(cache: CoachingCache(fileURL: tempCacheURL()))
        let request = CoachingRequest(nodeID: UUID(), stepTitle: "Order the doors", projectTitle: "Kitchen")
        let line = await coach.coachingLine(for: request, generativeEnabled: false)
        #expect(!line.isModelGenerated)

        // NextActionCoach takes no ModelContext, so it structurally cannot mutate
        // the ledger — assert the invariant holds all the same.
        let rows = try context.fetch(FetchDescriptor<UsageLedger>())
        #expect(rows.count == 1)
        #expect(rows.first?.aiPlanCount == 2)
    }

    // MARK: - StatsEngine pace

    @Test("Pace is nil with no completions")
    func paceEmpty() {
        let cal = fixedCalendar(offsetHours: 0)
        #expect(StatsEngine.completionPacePerWeek(
            completionDates: [], calendar: cal, now: utcInstant(2026, 7, 28)) == nil)
    }

    @Test("Pace is nil below the minimum sample count")
    func paceBelowMinimum() {
        let cal = fixedCalendar(offsetHours: 0)
        let now = utcInstant(2026, 7, 28, 12)
        let dates = [utcInstant(2026, 7, 27, 9), utcInstant(2026, 7, 26, 9)] // only 2 in window
        #expect(StatsEngine.completionPacePerWeek(completionDates: dates, calendar: cal, now: now) == nil)
    }

    @Test("Pace over the 28-day window is completions per four weeks")
    func paceSteady() {
        let cal = fixedCalendar(offsetHours: 0)
        let now = utcInstant(2026, 7, 28, 12)
        // Eight completions on eight distinct in-window days -> 8 / 4 weeks = 2.0/wk.
        let dates = (21...28).map { utcInstant(2026, 7, $0, 10) }
        #expect(dates.count == 8)
        let pace = StatsEngine.completionPacePerWeek(completionDates: dates, calendar: cal, now: now)
        #expect(pace != nil)
        #expect(abs((pace ?? 0) - 2.0) < 1e-9)
    }

    @Test("Exactly the minimum sample yields a pace")
    func paceAtMinimum() {
        let cal = fixedCalendar(offsetHours: 0)
        let now = utcInstant(2026, 7, 28, 12)
        let dates = [utcInstant(2026, 7, 28, 9), utcInstant(2026, 7, 27, 9), utcInstant(2026, 7, 26, 9)]
        let pace = StatsEngine.completionPacePerWeek(completionDates: dates, calendar: cal, now: now)
        // 3 / 4 weeks = 0.75/wk.
        #expect(pace != nil)
        #expect(abs((pace ?? 0) - 0.75) < 1e-9)
    }

    @Test("Window boundary: day -27 counts, day -28 does not")
    func paceWindowBoundary() {
        let cal = fixedCalendar(offsetHours: 0)
        let now = utcInstant(2026, 7, 28, 12)
        // Jul 1 is exactly 27 days before Jul 28 -> the inclusive window start.
        let inWindow = [utcInstant(2026, 7, 28, 9), utcInstant(2026, 7, 27, 9), utcInstant(2026, 7, 1, 9)]
        #expect(StatsEngine.completionPacePerWeek(completionDates: inWindow, calendar: cal, now: now) != nil)
        // Move that third completion one day earlier (28 days back) -> out of window -> only 2 -> nil.
        let outWindow = [utcInstant(2026, 7, 28, 9), utcInstant(2026, 7, 27, 9), utcInstant(2026, 6, 30, 9)]
        #expect(StatsEngine.completionPacePerWeek(completionDates: outWindow, calendar: cal, now: now) == nil)
    }

    @Test("Future-dated completions are ignored")
    func paceIgnoresFuture() {
        let cal = fixedCalendar(offsetHours: 0)
        let now = utcInstant(2026, 7, 28, 12)
        // Two in window + one future -> future excluded -> below minimum -> nil.
        let dates = [utcInstant(2026, 7, 28, 9), utcInstant(2026, 7, 27, 9), utcInstant(2026, 7, 29, 9)]
        #expect(StatsEngine.completionPacePerWeek(completionDates: dates, calendar: cal, now: now) == nil)
    }

    @Test("Pace window membership follows the calendar's timezone at the edge")
    func paceTimezoneSensitive() {
        let now = utcInstant(2026, 7, 28, 12)
        let dates = [
            utcInstant(2026, 7, 1, 5),   // edge instant: Jul 1 in UTC, Jun 30 in UTC-7
            utcInstant(2026, 7, 27, 9),
            utcInstant(2026, 7, 26, 9),
        ]
        // UTC: the edge instant lands on the window-start day -> 3 in window -> a pace.
        #expect(StatsEngine.completionPacePerWeek(
            completionDates: dates, calendar: fixedCalendar(offsetHours: 0), now: now) != nil)
        // UTC-7: the same instant is the day before the window start -> only 2 -> nil.
        #expect(StatsEngine.completionPacePerWeek(
            completionDates: dates, calendar: fixedCalendar(offsetHours: -7), now: now) == nil)
    }

    // MARK: - StatsEngine ETA

    @Test("ETA lands a whole number of calendar days out, at the day boundary")
    func etaArithmetic() {
        let cal = fixedCalendar(offsetHours: 0)
        let now = utcInstant(2026, 7, 28, 15)
        // 4 leaves at 2/wk -> 2 weeks -> 14 days -> Jul 28 + 14 = Aug 11, start of day.
        let eta = StatsEngine.estimatedFinishDate(
            remainingLeaves: 4, completionsPerWeek: 2.0, from: now, calendar: cal)
        #expect(eta == utcInstant(2026, 8, 11, 0))
    }

    @Test("ETA leans late: a partial week rounds up to a whole day")
    func etaRoundsUp() {
        let cal = fixedCalendar(offsetHours: 0)
        let now = utcInstant(2026, 7, 28, 15)
        // 5 leaves at 2/wk -> 2.5 weeks -> 17.5 days -> ceil 18 -> Jul 28 + 18 = Aug 15.
        let eta = StatsEngine.estimatedFinishDate(
            remainingLeaves: 5, completionsPerWeek: 2.0, from: now, calendar: cal)
        #expect(eta == utcInstant(2026, 8, 15, 0))
    }

    @Test("ETA is nil with no remaining work or a non-positive pace")
    func etaNilCases() {
        let cal = fixedCalendar(offsetHours: 0)
        let now = utcInstant(2026, 7, 28)
        #expect(StatsEngine.estimatedFinishDate(
            remainingLeaves: 0, completionsPerWeek: 2.0, from: now, calendar: cal) == nil)
        #expect(StatsEngine.estimatedFinishDate(
            remainingLeaves: 3, completionsPerWeek: 0, from: now, calendar: cal) == nil)
    }

    @Test("ETA day math is DST-safe across a midnight spring-forward")
    func etaAcrossDST() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Sao_Paulo")! // Nov 4 2018: 00:00 -> 01:00
        cal.locale = Locale(identifier: "en_US_POSIX")
        let now = cal.date(from: DateComponents(year: 2018, month: 11, day: 3, hour: 10))!
        // 2 leaves at 7/wk -> 2/7 week -> 2 days -> Nov 3 + 2 = Nov 5, start of day.
        let eta = StatsEngine.estimatedFinishDate(
            remainingLeaves: 2, completionsPerWeek: 7.0, from: now, calendar: cal)
        let expected = cal.startOfDay(for: cal.date(from: DateComponents(year: 2018, month: 11, day: 5))!)
        #expect(eta == expected)
    }
}
