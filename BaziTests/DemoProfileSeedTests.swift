import Foundation
import Testing
import UIKit
@testable import MyApp

@Suite("10×6 演示资料数据集", .serialized)
@MainActor
struct DemoProfileSeedTests {
    @Test("恰好十人、每人六张、共六十个唯一资源")
    func exactCardinalityAndAssets() {
        let profiles = TestProfileSeed.candidates
        let assets = profiles.flatMap(\.orderedPhotoAssetNames)

        #expect(profiles.count == 10)
        #expect(Set(profiles.map(\.id)).count == 10)
        #expect(profiles.allSatisfy { $0.photoCount == 6 })
        #expect(profiles.allSatisfy { $0.orderedPhotoAssetNames.count == 6 })
        #expect(profiles.allSatisfy { $0.primaryPhotoIndex == 0 })
        #expect(assets.count == 60)
        #expect(Set(assets).count == 60)
        #expect(assets.allSatisfy { UIImage(named: $0) != nil })
    }

    @Test("五个国家各两人且出生地与时区有效")
    func countryAndBirthMetadata() {
        let metadata = TestProfileSeed.metadata
        let counts = Dictionary(grouping: metadata, by: \.countryCode).mapValues(\.count)

        #expect(metadata.count == 10)
        #expect(counts == ["CN": 2, "US": 2, "CA": 2, "GB": 2, "AU": 2])
        #expect(metadata.allSatisfy { $0.birthLocationID != nil })
        #expect(metadata.allSatisfy { TimeZone(identifier: $0.timeZoneID) != nil })
        #expect(TestProfileSeed.privateBirthRecords.count == 10)
    }

    @Test("年龄范围、资料字段和确定性八字摘要有效")
    func profileFieldsAndBazi() {
        let store = AppStore()

        for profile in TestProfileSeed.candidates {
            #expect((24...35).contains(profile.age))
            #expect(!profile.intro.isEmpty)
            #expect(!profile.interests.isEmpty)
            #expect(profile.cityID != nil)
            #expect(profile.hometownCityID != nil)
            #expect(profile.heightCentimeters != nil)
            let summary = store.candidateBaziSummary(profile)
            // Check for a calculated day stem rather than a Chinese-only label.
            #expect(summary.contains { "甲乙丙丁戊己庚辛壬癸".contains($0) })
        }
    }

    @Test("重复播种幂等且清理仅影响本数据集")
    func seedAndCleanupAreScopedAndIdempotent() {
        let store = AppStore()
        let outside = Candidate(
            id: UUID(),
            name: "保留项",
            age: 30,
            city: "Vancouver",
            intro: "非本数据集候选人",
            interests: [],
            goal: .longTerm,
            score: 70,
            symbol: "person.fill",
            explanation: MatchExplanation(cultural: [], shared: [], expectations: [], icebreakers: []),
            isInterested: false,
            isSkipped: false
        )
        store.candidates = [outside]

        store.seedDemoProfiles()
        store.seedDemoProfiles()
        #expect(store.candidates.count == 11)
        #expect(Set(store.candidates.map(\.id)).count == 11)

        store.cleanupDemoProfiles()
        #expect(store.candidates.map(\.id) == [outside.id])
    }
}

