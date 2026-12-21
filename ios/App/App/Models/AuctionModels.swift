import Foundation

struct AuctionData: Codable {
    let summary: AuctionSummary
    let producers: [String: AuctionProducerData]
    // region -> vintage year -> price index (1.0 = same wine's average price)
    let vintage_index: [String: [String: Double]]?
    // region -> vintage year -> number of sold lots behind that index value
    let vintage_index_lots: [String: [String: Int]]?
}

struct AuctionSummary: Codable {
    let total_wines: Int
    let unique_producers: Int
}

struct AuctionProducerData: Codable {
    let total_lots: Int
    let sold: Int
    let sell_rate: Double
    let avg_estimate_sek: Int
    let avg_hammer_sek: Int
    let avg_ratio: Double?
    let premium_percent: Double?
    let vintages: [Int]
    // vintage year -> sold lot count and average per-bottle hammer for this producer
    let vintage_stats: [String: AuctionVintageStat]?
    let regions: [String]?
    let info: String?
}

struct AuctionVintageStat: Codable {
    let lots: Int
    let avg_hammer_sek: Int
}

struct AuctionProducer: Identifiable {
    var id: String { name }
    let name: String
    let totalLots: Int
    let sold: Int
    let avgHammerSek: Int
    let avgRatio: Double?
    let premiumPercent: Double?
    let vintages: [Int]
    let vintageStats: [String: AuctionVintageStat]
    let regions: [String]
    let info: String?

    init(name: String, data: AuctionProducerData) {
        self.name = name
        self.totalLots = data.total_lots
        self.sold = data.sold
        self.avgHammerSek = data.avg_hammer_sek
        self.avgRatio = data.avg_ratio
        self.premiumPercent = data.premium_percent
        self.vintages = data.vintages
        self.vintageStats = data.vintage_stats ?? [:]
        self.regions = data.regions ?? []
        self.info = data.info
    }
}

// MARK: - Live Wines

struct LiveWinesData: Codable {
    let total_wines: Int
    let bordeaux_count: Int
    let burgundy_count: Int
    let wines: [LiveWine]
}

struct LiveWine: Identifiable {
    var id: String { lot_id }
    let lot_id: String
    let title: String
    let url: String
    let estimate: String
    let hammer_price: String
    let auction: String
    let category: String
    let vintage: Int
    let bottles: Int
    let estimate_per_bottle: String?
    let hammer_price_per_bottle: String?
    /// +1 likely to sell above the estimate, -1 below, 0 or nil nothing stands out (worked out on the Pi).
    let estimate_trend: Int?

    var isMultiBottle: Bool { bottles > 1 }
    var displayEstimate: String { estimate_per_bottle ?? estimate }
    var displayHammer: String {
        if hammer_price == "No bids" { return "No bids" }
        return hammer_price_per_bottle ?? hammer_price
    }
}

extension LiveWine: Codable {
    enum CodingKeys: String, CodingKey {
        case lot_id, title, url, estimate, hammer_price, auction, category
        case vintage, bottles
        case estimate_per_bottle, hammer_price_per_bottle, estimate_trend
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lot_id = try c.decode(String.self, forKey: .lot_id)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        estimate = try c.decodeIfPresent(String.self, forKey: .estimate) ?? "0 SEK"
        hammer_price = try c.decodeIfPresent(String.self, forKey: .hammer_price) ?? ""
        auction = try c.decodeIfPresent(String.self, forKey: .auction) ?? ""
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? ""
        vintage = try c.decodeIfPresent(Int.self, forKey: .vintage) ?? 0
        bottles = try c.decodeIfPresent(Int.self, forKey: .bottles) ?? 1
        estimate_per_bottle = try c.decodeIfPresent(String.self, forKey: .estimate_per_bottle)
        hammer_price_per_bottle = try c.decodeIfPresent(String.self, forKey: .hammer_price_per_bottle)
        estimate_trend = try c.decodeIfPresent(Int.self, forKey: .estimate_trend)
    }
}
