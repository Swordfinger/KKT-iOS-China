import Foundation

struct CountryOption: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
}

struct RegionOption: Identifiable, Hashable, Sendable {
    let id: String
    let countryCode: String
    let name: String
    let alternateName: String
}

struct CityOption: Identifiable, Hashable, Sendable {
    let id: String
    let countryCode: String
    let regionID: String
    let name: String
    let alternateNames: [String]
    let timeZoneID: String
    let featureCode: String
    let population: Int

    var displayName: String {
        let region = LocationCatalog.regionByID[regionID]?.name ?? regionID
        let country = LocationCatalog.countryByID[countryCode]?.name ?? countryCode
        return "\(name)，\(region)，\(country)"
    }

    var searchableText: String {
        ([name, displayName] + alternateNames).joined(separator: " ").folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
    }
}

/// GeoNames `cities500` 的离线快照。稳定标识使用 GeoNames ID，避免展示名称变化破坏已有选择。
/// 数据只在首次访问时解析；搜索先按行政区过滤，并限制单页数量，避免把五万条结果同时渲染。
enum LocationCatalog {
    static let countries = [
        CountryOption(id: "CN", name: "中国"),
        CountryOption(id: "US", name: "美国"),
        CountryOption(id: "CA", name: "加拿大"),
        CountryOption(id: "GB", name: "英国"),
        CountryOption(id: "AU", name: "澳大利亚")
    ]

    static let countryByID = Dictionary(uniqueKeysWithValues: countries.map { ($0.id, $0) })

    static let regions: [RegionOption] = loadLines(resource: "GeoNamesAdmin1").compactMap { line in
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard fields.count >= 3 else { return nil }
        let key = fields[0].split(separator: ".", maxSplits: 1).map(String.init)
        guard key.count == 2 else { return nil }
        return RegionOption(id: "\(key[0])-\(key[1])", countryCode: key[0], name: fields[1], alternateName: fields[2])
    }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

    static let regionByID = Dictionary(uniqueKeysWithValues: regions.map { ($0.id, $0) })

    static let cities: [CityOption] = loadLines(resource: "GeoNamesLocalities").compactMap { line in
        let fields = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard fields.count >= 9, TimeZone(identifier: fields[8]) != nil else { return nil }
        return CityOption(
            id: "GN-\(fields[0])",
            countryCode: fields[4],
            regionID: "\(fields[4])-\(fields[5])",
            name: fields[1],
            alternateNames: ([fields[2]] + fields[3].split(separator: ",").map(String.init)).filter { !$0.isEmpty },
            timeZoneID: fields[8],
            featureCode: fields[6],
            population: Int(fields[7]) ?? 0
        )
    }

    private static let cityByID = Dictionary(uniqueKeysWithValues: cities.map { ($0.id, $0) })
    private static let citiesByRegion = Dictionary(grouping: cities, by: \.regionID)

    static func regions(countryCode: String) -> [RegionOption] {
        regions.filter { $0.countryCode == countryCode }
    }

    static func cities(regionID: String, query: String = "", page: Int = 0, pageSize: Int = 100) -> [CityOption] {
        let normalized = query.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        let matches = (citiesByRegion[regionID] ?? []).filter { normalized.isEmpty || $0.searchableText.contains(normalized) }
            .sorted { lhs, rhs in
                lhs.population == rhs.population ? lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending : lhs.population > rhs.population
            }
        let start = max(0, page * pageSize)
        guard start < matches.count else { return [] }
        return Array(matches[start..<min(matches.count, start + pageSize)])
    }

    static func city(id: String?) -> CityOption? {
        guard let id else { return nil }
        if let exact = cityByID[id] { return exact }
        // 旧版标识只在名称和国家/行政区能唯一确认时迁移；歧义时返回 nil，要求用户重选。
        let legacyName = legacyNames[id]
        guard let legacyName else { return nil }
        let matches = cities.filter { $0.searchableText.contains(legacyName.lowercased()) }
        return matches.count == 1 ? matches[0] : nil
    }

    private static let legacyNames: [String: String] = [
        "CN-11-BEIJING": "beijing", "CN-31-SHANGHAI": "shanghai", "CN-44-GUANGZHOU": "guangzhou",
        "CN-44-SHENZHEN": "shenzhen", "CN-51-CHENGDU": "chengdu", "US-CA-LOS_ANGELES": "los angeles",
        "US-CA-SAN_FRANCISCO": "san francisco", "US-NY-NEW_YORK": "new york", "US-WA-SEATTLE": "seattle",
        "CA-BC-VANCOUVER": "vancouver", "CA-ON-TORONTO": "toronto", "CA-QC-MONTREAL": "montreal",
        "GB-ENG-LONDON": "london", "GB-ENG-MANCHESTER": "manchester", "GB-SCT-EDINBURGH": "edinburgh",
        "AU-NSW-SYDNEY": "sydney", "AU-VIC-MELBOURNE": "melbourne", "AU-QLD-BRISBANE": "brisbane"
    ]

    private static func loadLines(resource: String) -> [String] {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(whereSeparator: \.isNewline).map(String.init)
    }
}

struct TimeZoneOption: Identifiable, Hashable {
    let id: String

    var displayName: String {
        let localized = TimeZone(identifier: id)?.localizedName(for: .standard, locale: Locale(identifier: "zh-Hans"))
        return localized.map { "\($0)（\(id)）" } ?? id
    }
}

enum TimeZoneCatalog {
    static let supported = TimeZone.knownTimeZoneIdentifiers.map(TimeZoneOption.init(id:))

    static func search(_ query: String) -> [TimeZoneOption] {
        guard !query.isEmpty else { return supported }
        return supported.filter { $0.id.localizedCaseInsensitiveContains(query) || $0.displayName.localizedCaseInsensitiveContains(query) }
    }
}
