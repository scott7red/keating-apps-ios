import XCTest

/// The four exam apps share one engine and one tour, following app-store/<id>/review-notes.txt, section 1.
/// Since November 2026 they are paid downloads with every exam included: nothing is locked and nothing is sold
/// in the app, so the tour has no free sample, paywall, purchase or Restore Purchases (and tours.json gives
/// them no StoreKit configuration). It shows setup with a profile and an exam, the study guide, flashcards and
/// the glossary, practice with an explanation after each answer, a timed practice test and its results,
/// switching exams, Terms of use, Privacy policy and Help, and deleting the profile.
class ExamTour: Tour {
    /// The exam picked during setup and the one the tour switches to later (their names in the exam lists).
    var examName: String { "" }
    var otherExamName: String { "" }
    override var tabBars: [[String]] { [["Home", "Learn", "Practice", "Tests", "Progress"]] }
    let profileName = "Alex"

    func testTour() throws {
        step("Launch from the Home Screen") {
            launchFromHomeScreen()
            waitText("Get started", timeout: 40)
            pause(2.0)
        }
        step("Welcome") {
            show("What is inside", hold: 1.5)
            show("Every exam is fully included", hold: 2.5)
            scrollDown(0.3, times: 1, hold: 1.0)
            tap("Get started", how: .exact)
        }
        step("Setup: a profile and an exam") {
            waitText("Create your profile")
            pause(1.0)
            type(profileName, into: "First name or nickname")
            hideKeyboard()
            tap("Continue", how: .exact, after: 1.3)
            waitText("Which exam are you studying for?")
            scrollDown(0.25, times: 1, hold: 1.0)
            tap(examName, how: .prefix, after: 1.2)
            tap("Continue", how: .exact, after: 1.3)
            waitText("Four steps to exam day")
            pause(1.5)
            tap("Continue", how: .exact, after: 1.3)
            tap("I do not have a date yet", how: .exact, after: 1.3)
            tap("Start studying", how: .exact, after: 2.0)
        }
        step("The study guide") {
            tab("Learn", after: 1.5)
            tap("Start reading:", how: .prefix, after: 2.0)
            scrollDown(0.35, times: 2, hold: 1.2)
            back()
            show("Topics", hold: 1.5)
        }
        step("Flashcards and the glossary") {
            tap("Flashcards", how: .prefix, after: 1.5)
            tap("Study all", how: .exact, after: 1.5)
            tap("Show answer", how: .exact, after: 2.0)
            tap("Good", how: .prefix, after: 1.5)
            tap("Close", how: .prefix, after: 1.5)
            back()
            tap("Glossary", how: .prefix, after: 1.5)
            scrollDown(0.35, times: 1, hold: 1.5)
            back()
        }
        step("Practice, with an explanation after each answer") {
            tab("Practice", after: 1.5)
            tap("Start a Quick 10", how: .exact, after: 1.5)
            answer("A")
            show("Next question", hold: 2.5)
            tap("Next question", how: .exact, after: 1.2)
            answer("B")
            show("Next question", hold: 2.0)
            tap("Close", how: .prefix, after: 1.5)
        }
        step("A timed practice test and its results") {
            tab("Tests", after: 1.5)
            tap("Practice Test 1", how: .prefix, pick: .first, after: 1.5)
            show("Exam mode", hold: 1.5)
            tap("Start Practice Test 1", how: .exact, after: 2.0)
            pause(1.5)
            answer("A")
            tap("Next", how: .exact, after: 1.2)
            answer("B")
            tap("Flag", how: .exact, after: 1.5)
            tap("All questions", how: .exact, after: 1.5)
            tap("Submit test", how: .exact, after: 1.2)
            tap("Submit test", how: .exact, kinds: [[.button]], after: 2.5)
            show("Results", hold: 1.5)
            scrollDown(0.3, times: 2, hold: 1.5)
        }
        step("Switching exams") {
            tab("Home", after: 1.5)
            // The exam pill at the top of Home ("Exam: <name>. Change exam") opens the exam switcher.
            tap("Exam:", how: .prefix, kinds: [[.button]], after: 1.5)
            show("Everything follows the exam you pick", hold: 2.0)
            tap(otherExamName, how: .prefix, after: 2.0)
            waitGone("Everything follows the exam you pick")
            if !waitOptional("Exam: \(otherExamName)", timeout: 10) {
                mark("note", "the exam pill does not name \(otherExamName) after switching")
                dumpTree("after switching exams", force: true)
            }
            pause(2.0)
        }
        step("Terms of use, Privacy policy and Help") {
            tap("Settings", how: .exact, after: 1.5)
            tap("Terms of use", how: .prefix, after: 1.5)
            scrollDown(0.35, times: 1, hold: 1.2)
            back()
            tap("Privacy policy", how: .prefix, after: 1.5)
            scrollDown(0.35, times: 1, hold: 1.2)
            back()
            tap("Help", how: .prefix, after: 1.5)
            scrollDown(0.35, times: 1, hold: 1.2)
            back()
        }
        step("Delete the profile") {
            scrollToTop()
            tap("Delete profile", how: .prefix)
            type(profileName, into: "Type \(profileName) to confirm", how: .prefix)
            hideKeyboard()
            tap("Delete profile", how: .exact, kinds: [[.button]], after: 2.5)
            pause(2.0)
        }
    }

    /// Taps an answer by its letter (the answers read "A ...", "B ...").
    func answer(_ letter: String, file: StaticString = #filePath, line: UInt = #line) {
        // The answers are a group named "Answer choices" whose items (switches) are labelled with the answer
        // text only; on some iOS versions they are buttons that start with the letter.
        let index = Int(letter.unicodeScalars.first!.value) - 65
        let group = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Answer choices'")).firstMatch
        var choice = app.webViews.firstMatch.buttons
            .matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@", letter + " ", letter + ",")).firstMatch
        if group.waitForExistence(timeout: 15) {
            let items = group.descendants(matching: .any).matching(NSPredicate(format: "elementType IN %@",
                [XCUIElement.ElementType.switch, .button, .radioButton, .checkBox].map { NSNumber(value: $0.rawValue) }))
            if items.count > index { choice = items.element(boundBy: index) }
        }
        guard choice.waitForExistence(timeout: 5) else {
            dumpTree("no answer \(letter)", force: true)
            XCTFail("No answer \(letter)", file: file, line: line)
            return
        }
        tapElement(choice, before: 1.5, after: 2.0)
    }
}

final class RealEstateTour: ExamTour {
    override var iconName: String { "RE Coach" }
    override var examName: String { "California Salesperson Exam" }
    override var otherExamName: String { "National Salesperson Exam" }
}

final class InsuranceTour: ExamTour {
    override var iconName: String { "Ins Coach" }
    override var examName: String { "Life Insurance (general knowledge)" }
    override var otherExamName: String { "California Life Agent" }
}

final class ContractorTour: ExamTour {
    override var iconName: String { "Contractor" }
    override var examName: String { "CSLB Law & Business" }
    override var otherExamName: String { "Journeyman Electrician (NEC)" }
}

final class PilotDroneTour: ExamTour {
    override var iconName: String { "Pilot+Drone" }
    override var examName: String { "FAA Part 107 Remote Pilot (UAG)" }
    override var otherExamName: String { "FAA Private Pilot (PAR)" }
}
