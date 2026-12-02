import Foundation
import Testing
@testable import EbbKit

@Suite("Document decoding")
struct DocumentDecodingTests {
  @Test func decodesTheSampleDocument() throws {
    let doc = try JSONDecoder().decode(EbbDocument.self, from: Fixture.sampleDocument)
    #expect(doc.version == 1)
    #expect(doc.habits.keys.sorted() == ["devo", "gym", "read"])
    #expect(doc.habits["gym"]?.countsWhen == .any([.signal("gym"), .signal("rest")]))
    #expect(doc.habits["devo"]?.countsWhen == .signal("devo"))

    let widget = try #require(doc.surfaces.widget)
    guard case .column(let stack) = widget.component else {
      Issue.record("widget root should be a Column"); return
    }
    #expect(stack.children.count == 4)

    let morning = stack.children[0]
    #expect(morning.id == "morning")
    guard case .gate(let gate) = morning.component else {
      Issue.record("first child should be a Gate"); return
    }
    #expect(gate.locks?.except == ["bible"])
    #expect(morning.visible == .all([
      .between(TimeOfDay("05:00")!, TimeOfDay("24:00")!),
      .not(.signal("devo")),
    ]))
  }

  @Test func roundTripsWithoutLosingAnything() throws {
    let doc = try JSONDecoder().decode(EbbDocument.self, from: Fixture.sampleDocument)
    let encoded = try JSONEncoder().encode(doc)
    let again = try JSONDecoder().decode(EbbDocument.self, from: encoded)
    #expect(again == doc)
  }

  @Test func appListAcceptsMineOrAList() throws {
    let mine = try JSONDecoder().decode(Node.self, from: Data(#"{"type":"AppList","apps":"mine"}"#.utf8))
    #expect(mine.component == .apps(AppList(apps: .mine)))

    let missing = try JSONDecoder().decode(Node.self, from: Data(#"{"type":"AppList"}"#.utf8))
    #expect(missing.component == .apps(AppList(apps: .mine)))

    #expect(throws: DecodingError.self) {
      try JSONDecoder().decode(Node.self, from: Data(#"{"type":"AppList","apps":"yours"}"#.utf8))
    }
  }

  @Test func unknownTypesDecodeSoValidationCanReportThem() throws {
    let node = try JSONDecoder().decode(Node.self, from: Data(#"{"type":"Carousel","items":[]}"#.utf8))
    #expect(node.component == .unknown(type: "Carousel"))
  }
}

@Suite("Conditions")
struct ConditionTests {
  func decode(_ json: String) throws -> Condition {
    try JSONDecoder().decode(Condition.self, from: Data(json.utf8))
  }

  @Test func shorthandStringIsASignal() throws {
    #expect(try decode(#""gym""#) == .signal("gym"))
  }

  @Test func decodesEveryForm() throws {
    #expect(try decode(#"{"signal":"gym"}"#) == .signal("gym"))
    #expect(try decode(#"{"between":["17:00","21:00"]}"#) == .between(TimeOfDay("17:00")!, TimeOfDay("21:00")!))
    #expect(try decode(#"{"days":["mon","fri"]}"#) == .days([.mon, .fri]))
    #expect(try decode(#"{"any":["gym","rest"]}"#) == .any([.signal("gym"), .signal("rest")]))
    #expect(try decode(#"{"all":["a",{"not":"b"}]}"#) == .all([.signal("a"), .not(.signal("b"))]))
  }

  @Test func rejectsMalformedConditions() {
    #expect(throws: DecodingError.self) { try decode(#"{}"#) }
    #expect(throws: DecodingError.self) { try decode(#"{"signal":"a","not":"b"}"#) }
    #expect(throws: DecodingError.self) { try decode(#"{"between":["17:00"]}"#) }
    #expect(throws: DecodingError.self) { try decode(#"{"between":["5pm","9pm"]}"#) }
    #expect(throws: DecodingError.self) { try decode(#"{"days":["monday"]}"#) }
  }

  @Test func reportsSignalsAndTimeUse() {
    let rule = Condition.all([.any([.signal("gym"), .signal("rest")]), .not(.between(TimeOfDay("00:00")!, TimeOfDay("06:00")!))])
    #expect(rule.signalNames == ["gym", "rest"])
    #expect(rule.usesTime)
    #expect(!Condition.any([.signal("gym"), .signal("rest")]).usesTime)
  }
}

@Suite("Primitives")
struct PrimitiveTests {
  @Test func localDateParsesAndRejectsImpossibleDays() {
    #expect(LocalDate("2026-12-01")?.description == "2026-12-01")
    #expect(LocalDate("2028-02-29") != nil)   // leap year
    #expect(LocalDate("2026-02-29") == nil)
    #expect(LocalDate("2026-13-01") == nil)
    #expect(LocalDate("2026-1-01") == nil)
    #expect(LocalDate("2026-11-30")! < LocalDate("2026-12-01")!)
  }

  @Test func timeOfDayAllowsEndOfDayOnly() {
    #expect(TimeOfDay("17:05")?.minutesSinceMidnight == 17 * 60 + 5)
    #expect(TimeOfDay("24:00") == .endOfDay)
    #expect(TimeOfDay("24:01") == nil)
    #expect(TimeOfDay("7:00") == nil)
    #expect(TimeOfDay("12:60") == nil)
  }

  @Test func weekdayMapsFromCalendarNumbers() {
    #expect(Weekday(calendarWeekday: 1) == .sun)
    #expect(Weekday(calendarWeekday: 2) == .mon)
    #expect(Weekday(calendarWeekday: 7) == .sat)
  }
}
