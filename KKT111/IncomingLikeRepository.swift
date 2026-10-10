import Foundation

struct LocalIncomingLikeRepository {
    private let defaults: UserDefaults
    private let storageKey = "incomingLikeRecords.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> [IncomingLikeRecord] {
        guard let data = defaults.data(forKey: storageKey) else { return [] }
        return (try? JSONDecoder().decode([IncomingLikeRecord].self, from: data)) ?? []
    }

    func save(_ records: [IncomingLikeRecord]) {
        guard let data = try? JSONEncoder().encode(records) else { return }
        defaults.set(data, forKey: storageKey)
    }
}
