import Foundation
import Testing

/// check the derivation matches what's actually set up and the live step is what's still owed.
@Suite("The Mac's guides")
struct MacGuideTests {
    // MARK: Rules

    @Test func rulesRunsFromTheFirstStepOnAFreshMac() {
        let guide = HalfGuide.macRules(config: Config(), finished: false)
        #expect(guide.isRunning)
        #expect(guide.live == 0)
        #expect(guide.steps[0].title == "Pick the apps that eat your day")
    }

    @Test func addingATargetMovesRulesToTheSecondStep() {
        let config = makeConfig([makeTarget("YouTube", rule: nil)])
        let guide = HalfGuide.macRules(config: config, finished: false)
        #expect(guide.steps[0].isDone)
        #expect(guide.live == 1)
    }

    @Test func savingTheFirstRuleMovesRulesToTheLastStep() {
        let config = makeConfig([makeTarget("YouTube", rule: Rule(windows: [window(540, 1320)], dailyBudgetMinutes: 45))])
        let guide = HalfGuide.macRules(config: config, finished: false)
        #expect(guide.steps[1].isDone)
        #expect(guide.live == 2)
    }

    @Test func rulesFoldsAwayOnlyOnceItsLastStepIsPressed() {
        let config = makeConfig([makeTarget("YouTube", rule: Rule(windows: [window(540, 1320)], dailyBudgetMinutes: 45))])
        #expect(HalfGuide.macRules(config: config, finished: false).isRunning)
        #expect(!HalfGuide.macRules(config: config, finished: true).isRunning)
    }

    @Test func restartingRulesComesBackOnTheThirdStep() {
        let config = makeConfig([makeTarget("YouTube", rule: Rule(windows: [window(540, 1320)], dailyBudgetMinutes: 45))])
        let guide = HalfGuide.macRules(config: config, finished: false)
        #expect(guide.live == 2)
        #expect(guide.steps[0].isDone)
        #expect(guide.steps[1].isDone)
    }

    // MARK: The Anchor

    @Test func theAnchorStartsByWaitingForThePhone() {
        let guide = HalfGuide.macAnchor(config: Config(), finished: false, hasKey: false)
        #expect(guide.live == 0)
        #expect(guide.steps[0].title == "Link this Mac and your iPhone")
    }

    @Test func hearingFromThePhoneMovesTheAnchorToTheList() {
        let guide = HalfGuide.macAnchor(config: Config(), finished: false, hasKey: true)
        #expect(guide.steps[0].isDone)
        #expect(guide.live == 1)
    }

    @Test func somethingToHoldMovesTheAnchorToTheDrop() {
        var config = Config()
        config.anchor.kinds = [.macApp(bundleID: "com.apple.Safari")]
        let guide = HalfGuide.macAnchor(config: config, finished: false, hasKey: true)
        #expect(guide.steps[1].isDone)
        #expect(guide.live == 2)
    }

    @Test func theEverythingExceptScopeIsSomethingToHoldWhileEmpty() {
        var config = Config()
        config.anchor.scope = .everythingExcept
        let guide = HalfGuide.macAnchor(config: config, finished: false, hasKey: true)
        #expect(guide.steps[1].isDone)
        #expect(guide.live == 2)
    }

    @Test func theAnchorFoldsAwayOnceItHasBeenDropped() {
        var config = Config()
        config.anchor.kinds = [.macApp(bundleID: "com.apple.Safari")]
        #expect(HalfGuide.macAnchor(config: config, finished: false, hasKey: true).isRunning)
        #expect(!HalfGuide.macAnchor(config: config, finished: true, hasKey: true).isRunning)
    }

    @Test func theDropStepDoesNotCountAnEmptyList() {
        let empty = HalfGuide.macAnchor(config: Config(), finished: false, hasKey: true)
        #expect(!empty.steps[2].detail.contains("0 items"))

        var config = Config()
        config.anchor.kinds = [.macApp(bundleID: "com.apple.Safari"), .host("youtube.com")]
        let held = HalfGuide.macAnchor(config: config, finished: false, hasKey: true)
        #expect(held.steps[2].detail.contains("2 items"))
    }

    // MARK: The card

    @Test func theCardShowsTheLiveStepsFootnote() {
        let guide = HalfGuide.macAnchor(config: Config(), finished: false, hasKey: false)
        #expect(guide.footnote == guide.steps[0].footnote)
        #expect(guide.title == "Setting up the Anchor")
    }

    @Test func aFinishedGuideHasNoFootnoteLeft() {
        let config = makeConfig([makeTarget("YouTube", rule: Rule(windows: [window(540, 1320)], dailyBudgetMinutes: 45))])
        let guide = HalfGuide.macRules(config: config, finished: true)
        #expect(guide.live == nil)
        #expect(guide.footnote == nil)
    }
}
