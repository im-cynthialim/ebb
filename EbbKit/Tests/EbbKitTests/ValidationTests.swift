import Foundation
import Testing
@testable import EbbKit

@Suite("Validation")
struct ValidationTests {
  /// Wraps a widget root in a minimal document.
  func document(widget: Node, habits: [String: Habit] = [:], version: Int = 1) -> EbbDocument {
    EbbDocument(version: version, surfaces: Surfaces(widget: widget), habits: habits)
  }

  func paths(_ doc: EbbDocument) -> [String] { doc.validate().map(\.path) }

  let check = Node(.check(Check(title: "gym", signal: "gym")))

  @Test func sampleDocumentIsValid() throws {
    let doc = try JSONDecoder().decode(EbbDocument.self, from: Fixture.sampleDocument)
    #expect(doc.validate().isEmpty)
  }

  @Test func rejectsWrongVersionAndNoSurfaces() {
    let doc = EbbDocument(version: 2, surfaces: Surfaces())
    #expect(paths(doc) == ["version", "surfaces"])
  }

  @Test func rejectsUnknownTypesWithTheirPath() {
    let doc = document(widget: Node(.column(Stack(children: [check, Node(.unknown(type: "Carousel"))]))))
    let issues = doc.validate()
    #expect(issues.map(\.path) == ["surfaces.widget.children[1].type"])
    #expect(issues.first?.message.contains("Carousel") == true)
  }

  @Test func rejectsBadSignalNames() {
    let doc = document(widget: Node(.check(Check(title: "gym", signal: "Gym Day"))))
    #expect(paths(doc) == ["surfaces.widget.signal"])
  }

  @Test func rejectsDuplicateIDs() {
    let doc = document(widget: Node(.column(Stack(children: [
      Node(id: "a", .divider), Node(id: "a", .spacer),
    ]))))
    #expect(paths(doc) == ["surfaces.widget.children[1].id"])
  }

  @Test func gateNeedsACheckAndCantNest() {
    let empty = document(widget: Node(.gate(Gate(children: [Node(.text(TextBlock(text: "hi")))]))))
    #expect(paths(empty) == ["surfaces.widget.children"])

    let nested = document(widget: Node(.gate(Gate(children: [
      check, Node(.gate(Gate(children: [check]))),
    ]))))
    #expect(paths(nested) == ["surfaces.widget.children[1]"])
  }

  @Test func dotTrackerMustReferenceAKnownHabit() {
    let doc = document(widget: Node(.dots(DotTracker(habit: "gym"))))
    #expect(paths(doc) == ["surfaces.widget.habit"])

    let ok = document(widget: Node(.dots(DotTracker(habit: "gym"))),
                      habits: ["gym": Habit(countsWhen: .signal("gym"))])
    #expect(ok.validate().isEmpty)
  }

  @Test func habitRulesCantUseTimeAndNeedASignal() {
    let timed = document(widget: check, habits: [
      "gym": Habit(countsWhen: .all([.signal("gym"), .days([.mon])])),
    ])
    #expect(paths(timed) == ["habits.gym.countsWhen"])

    let noSignal = document(widget: check, habits: ["gym": Habit(countsWhen: .any([]))])
    #expect(paths(noSignal).contains("habits.gym.countsWhen"))
  }

  @Test func rejectsBackwardsTimeWindows() {
    let window = Condition.between(TimeOfDay("21:00")!, TimeOfDay("17:00")!)
    let doc = document(widget: Node(visible: window, .check(Check(title: "gym", signal: "gym"))))
    #expect(paths(doc) == ["surfaces.widget.visible"])
  }

  @Test func rejectsLinksWithoutAScheme() {
    let doc = document(widget: Node(.link(LinkItem(label: "hevy", url: "hevy"))))
    #expect(paths(doc) == ["surfaces.widget.url"])

    let js = document(widget: Node(.link(LinkItem(label: "x", url: "javascript:alert(1)"))))
    #expect(paths(js) == ["surfaces.widget.url"])
  }

  @Test func enforcesDepthLimit() {
    var node = check
    for _ in 0..<DocumentLimits.maxDepth {
      node = Node(.column(Stack(children: [node])))
    }
    #expect(!document(widget: node).validate().isEmpty)
  }

  @Test func decodeValidatedThrowsReadableErrors() {
    let json = #"{"version":1,"surfaces":{"widget":{"type":"Check","title":"","signal":"gym"}}}"#
    #expect(throws: InvalidDocumentError.self) {
      try EbbDocument.decodeValidated(from: Data(json.utf8))
    }
  }
}
