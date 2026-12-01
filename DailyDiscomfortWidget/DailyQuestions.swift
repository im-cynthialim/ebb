//
//  DailyQuestions.swift
//  dumbphone
//
//  Created by Cynthia Lim on 2025-08-16.
//
//  Live quote pulling (RapidAPI / Twitter timelines) has been removed.
//  Quotes will come from Instinct through the ebb endpoints instead.
//  Until then the widget shows a fixed line.
//

import Foundation

struct DailyLine {
  let text: String
  let author: String

  static let fallback = DailyLine(
    text: "Do the boring work that no one else is willing to do, and you'll never have to worry about money again.",
    author: "Alex Hormozi"
  )

  static func today() -> DailyLine { fallback }
}
