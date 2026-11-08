import Foundation

struct AccessoryBatteryReading: Equatable {
    let percentages: [Int]
    let receivedAt: Date

    static func isPencilName(_ name: String?) -> Bool {
        name?.localizedCaseInsensitiveContains("Apple Pencil") == true
    }

    init?(percentages: [Int], receivedAt: Date) {
        guard !percentages.isEmpty, percentages.allSatisfy({ (0...100).contains($0) }) else { return nil }
        self.percentages = percentages
        self.receivedAt = receivedAt
    }
}
