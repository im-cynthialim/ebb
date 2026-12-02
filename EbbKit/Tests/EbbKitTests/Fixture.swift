import Foundation

enum Fixture {
  static var sampleDocument: Data {
    let url = Bundle.module.url(forResource: "sample-document", withExtension: "json", subdirectory: "Fixtures")!
    return try! Data(contentsOf: url)
  }
}
