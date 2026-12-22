import Foundation
import Testing

struct QuitGraceTests {
    private let pid: pid_t = 501

    @Test func aSettledProcessGetsTheFullGrace() {
        var grace = QuitGrace()
        let now = at(8, 12, 0)
        let step = grace.step(pid: pid, age: 10 * 60, now: now)
        #expect(step == .ask(deadline: now.addingTimeInterval(QuitGrace.full)))
    }

    @Test func aFreshlyLaunchedProcessGetsOnlyTheBriefOne() {
        var grace = QuitGrace()
        let now = at(8, 12, 0)
        let step = grace.step(pid: pid, age: 3, now: now)
        #expect(step == .ask(deadline: now.addingTimeInterval(QuitGrace.brief)))
    }

    @Test func theGraceIsHeldUntilItRunsOut() {
        var grace = QuitGrace()
        let now = at(8, 12, 0)
        _ = grace.step(pid: pid, age: QuitGrace.settled, now: now)
        let deadline = now.addingTimeInterval(QuitGrace.full)
        #expect(grace.step(pid: pid, age: QuitGrace.settled, now: now.addingTimeInterval(1)) == .wait(deadline: deadline))
        #expect(grace.step(pid: pid, age: QuitGrace.settled, now: deadline.addingTimeInterval(-0.5)) == .wait(deadline: deadline))
        #expect(grace.step(pid: pid, age: QuitGrace.settled, now: deadline) == .force(first: true))
    }

    @Test func forcingIsAnnouncedOnce() {
        var grace = QuitGrace()
        let now = at(8, 12, 0)
        _ = grace.step(pid: pid, age: QuitGrace.settled, now: now)
        let after = now.addingTimeInterval(QuitGrace.full + 5)
        #expect(grace.step(pid: pid, age: QuitGrace.settled, now: after) == .force(first: true))
        #expect(grace.step(pid: pid, age: QuitGrace.settled, now: after) == .force(first: false))
    }

    @Test func relaunchingDoesNotBuyAnotherFullGrace() {
        var grace = QuitGrace()
        let now = at(8, 12, 0)
        _ = grace.step(pid: pid, age: 10 * 60, now: now)
        grace.forget(except: [])

        let relaunched: pid_t = 502
        let step = grace.step(pid: relaunched, age: 1, now: now.addingTimeInterval(60))
        #expect(step == .ask(deadline: now.addingTimeInterval(60 + QuitGrace.brief)))
    }

    @Test func aDeadProcessIsForgotten() {
        var grace = QuitGrace()
        let now = at(8, 12, 0)
        _ = grace.step(pid: pid, age: QuitGrace.settled, now: now)
        #expect(grace.deadline(for: pid) != nil)

        grace.forget(except: [999])
        #expect(grace.deadline(for: pid) == nil)

        let later = now.addingTimeInterval(QuitGrace.full * 2)
        #expect(grace.step(pid: pid, age: QuitGrace.settled, now: later) == .ask(deadline: later.addingTimeInterval(QuitGrace.full)))
    }

    @Test func aLivingProcessKeepsItsDeadline() {
        var grace = QuitGrace()
        let now = at(8, 12, 0)
        _ = grace.step(pid: pid, age: QuitGrace.settled, now: now)
        grace.forget(except: [pid, 999])
        #expect(grace.deadline(for: pid) == now.addingTimeInterval(QuitGrace.full))
    }

    @Test(arguments: [0.0, 1.0, QuitGrace.settled - 1])
    func anythingYoungerThanSettledIsBrief(age: TimeInterval) {
        #expect(QuitGrace.duration(age: age) == QuitGrace.brief)
    }

    @Test(arguments: [QuitGrace.settled, QuitGrace.settled + 1, 3600.0])
    func anythingSettledIsFull(age: TimeInterval) {
        #expect(QuitGrace.duration(age: age) == QuitGrace.full)
    }
}
