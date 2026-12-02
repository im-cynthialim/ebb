import Foundation
import Testing
@testable import EbbKit

// Shared by the engine tests.

/// Mon 2026-11-30 is a Monday.
let monday = LocalDate("2026-11-30")!

/// A context at `time` on `day`.
func at(_ day: LocalDate, _ time: String, log: SignalLog = SignalLog(),
        overrides: HabitOverrides = [:]) -> DayContext {
  DayContext(date: day, time: TimeOfDay(time)!, weekday: day.weekday, log: log, overrides: overrides)
}

/// The sample document, validated.
func sample() throws -> EbbDocument {
  try EbbDocument.decodeValidated(from: Fixture.sampleDocument)
}
