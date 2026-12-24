import SwiftUI

enum AuctionSortField: String, CaseIterable {
    case producer, lots, ratio, hammer

    var label: String {
        switch self {
        case .producer: return "Producer"
        case .lots: return "Lots"
        case .ratio: return "vs Est."
        case .hammer: return "Hammer"
        }
    }
}

struct AuctionTab: View {
    @ObservedObject var dataService: DataService
    @State private var searchText = ""
    @State private var expandedProducerId: String?
    // The open producer's own state lives here, so it survives moving between the row and the detail pane.
    @State private var expandedLotId: String?
    @State private var pickedDetailTab: ProducerDetail.DetailTab?
    @State private var safariURL: URL?
    @State private var cellarDraft: CellarEntry?
    @AppStorage("auction_sortField") private var sortField: AuctionSortField = .lots
    @AppStorage("auction_sortDirection") private var sortDirection: SortDirection = .descending
    @AppStorage("auction_showLive") private var showLive = false
    @AppStorage("auction_showVintageAnalysis") private var showVintageAnalysis = false
    @AppStorage("auction_selectedRegionsData") private var auctionSelectedRegionsData: Data = {
        (try? JSONEncoder().encode(Set(["Bordeaux", "Burgundy"]))) ?? Data()
    }()

    private func decodeSet(_ data: Data) -> Set<String> {
        (try? JSONDecoder().decode(Set<String>.self, from: data)) ?? []
    }

    private func encodeSet(_ set: Set<String>) -> Data {
        (try? JSONEncoder().encode(set)) ?? Data()
    }

    private func toggleProducer(_ id: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            expandedProducerId = expandedProducerId == id ? nil : id
            expandedLotId = nil
            pickedDetailTab = nil
        }
    }

    private var auctionSelectedRegions: Set<String> {
        get { decodeSet(auctionSelectedRegionsData) }
        nonmutating set { auctionSelectedRegionsData = encodeSet(newValue) }
    }

    private let regionFilters = ["Bordeaux", "Burgundy"]

    // Recent mode only: keep lots whose vintage is strong, average or weak (the lot bar's colour).
    @AppStorage("auction_selectedStrengthsData") private var selectedStrengthsData: Data = Data()

    private var selectedStrengths: Set<String> {
        get { decodeSet(selectedStrengthsData) }
        nonmutating set { selectedStrengthsData = encodeSet(newValue) }
    }

    private let strengthFilters = ["Strong (green)", "Average (yellow)", "Weak (red)"]

    // Recent mode only: keep lots by how many bottles they hold.
    @AppStorage("auction_selectedBottlesData") private var selectedBottlesData: Data = Data()

    private var selectedBottles: Set<String> {
        get { decodeSet(selectedBottlesData) }
        nonmutating set { selectedBottlesData = encodeSet(newValue) }
    }

    private let bottleFilters = ["1 bottle", "2-5 bottles", "6+ bottles"]

    private func matchesBottles(_ lot: LiveWine) -> Bool {
        let group = lot.bottles <= 1 ? bottleFilters[0] : lot.bottles <= 5 ? bottleFilters[1] : bottleFilters[2]
        return selectedBottles.contains(group)
    }

    private func matchesStrength(_ lot: LiveWine, index: [String: [String: Double]]) -> Bool {
        guard lot.vintage > 0, let factor = index[lot.category]?[String(lot.vintage)] else { return false }
        let strength = vintageStrength(factor)
        return selectedStrengths.contains { $0.hasPrefix(strength) }
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @EnvironmentObject private var cellarService: CellarService

    /// Room for a second pane: the open producer, or the second region's vintages.
    /// Elsewhere (and on iPad) a producer opens inside its row.
    private var hasDetailPane: Bool {
        UIDevice.current.userInterfaceIdiom != .pad && horizontalSizeClass == .regular
    }

    private var showsVintageTable: Bool { showVintageAnalysis && !showLive }

    private var vintageRegions: [String] {
        regionFilters.filter { auctionSelectedRegions.isEmpty || auctionSelectedRegions.contains($0) }
    }

    @Environment(\.hasTopBand) private var hasTopBand
    // At accessibility text sizes the tab bar grows into the header's row, so keep the header below it.
    private var pullIntoTopBand: Bool { hasTopBand && !dynamicTypeSize.isAccessibilitySize }

    // Vintages backed by fewer lots than this are noise, so they are hidden everywhere.
    static let minLots = 3

    /// Region vintage index without the thinly traded vintages.
    private var vintageIndex: [String: [String: Double]] {
        let index = dataService.auctionData?.vintage_index ?? [:]
        let lots = dataService.auctionData?.vintage_index_lots ?? [:]
        return index.reduce(into: [:]) { result, entry in
            result[entry.key] = entry.value.filter { (lots[entry.key]?[$0.key] ?? 0) >= Self.minLots }
        }
    }

    private var hasActiveFilters: Bool {
        // Both regions selected is the default and filters nothing.
        (!auctionSelectedRegions.isEmpty && auctionSelectedRegions != Set(regionFilters))
            || (showLive && (!selectedStrengths.isEmpty || !selectedBottles.isEmpty))
    }

    private var liveLotsByProducer: [String: [LiveWine]] {
        guard let data = dataService.liveWinesData else { return [:] }
        let strengthFilter = showLive && !selectedStrengths.isEmpty
        let bottleFilter = showLive && !selectedBottles.isEmpty
        let index = vintageIndex
        var map: [String: [LiveWine]] = [:]
        for w in data.wines where (!strengthFilter || matchesStrength(w, index: index))
            && (!bottleFilter || matchesBottles(w)) {
            map[normalizedProducerKey(liveProducerKey(w.title)), default: []].append(w)
        }
        return map
    }

    private func liveProducerKey(_ title: String) -> String {
        var s = title
        if let r = s.range(of: #"^\d{4}(-\d{4})?\s+"#, options: .regularExpression) {
            s.removeSubrange(r)
        }
        return s.trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespaces))
    }

    private func normalizedProducerKey(_ s: String) -> String {
        let withoutParens = s.replacingOccurrences(
            of: #"\s*\([^)]*\)"#,
            with: "",
            options: .regularExpression
        )
        let folded = withoutParens.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en"))
            .lowercased()
            .replacingOccurrences(of: "-", with: " ")
        return folded.split(separator: " ").joined(separator: " ")
    }

    private var producers: [AuctionProducer] {
        guard let data = dataService.auctionData else { return [] }
        return data.producers.map { AuctionProducer(name: $0.key, data: $0.value) }
    }

    private var filtered: [AuctionProducer] {
        var list = producers
        let map = liveLotsByProducer

        if !searchText.isEmpty {
            // "haut brion" finds "Haut-Brion", "chateau" finds "Château".
            func fold(_ s: String) -> String {
                s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
                    .replacingOccurrences(of: "-", with: " ")
            }
            let query = fold(searchText)
            list = list.filter { fold($0.name).contains(query) }
        }

        if !auctionSelectedRegions.isEmpty {
            let lowered = auctionSelectedRegions.map { $0.lowercased() }
            list = list.filter { producer in
                producer.regions.contains { lowered.contains($0) }
            }
        }

        if showLive {
            list = list.filter { producer in
                guard let lots = map[normalizedProducerKey(producer.name)] else { return false }
                return !lots.isEmpty
            }
        }

        return sorted(list)
    }

    var body: some View {
        SplitPanes(
            fitsPrimary: false,
            isCollapsed: !hasDetailPane || dataService.auctionData == nil
                || (showsVintageTable ? vintageRegions.count < 2 : selectedProducer == nil)
        ) {
            VStack(spacing: 0) {
                aggregateContent
            }
            .safeAreaInset(edge: .bottom) {
                if dataService.auctionData != nil && !showsVintageTable {
                    searchBar
                }
            }
        } secondary: {
            if hasDetailPane { detailPane }
        }
        .sheet(item: $safariURL) { url in
            SafariView(url: url)
                .ignoresSafeArea()
        }
        .sheet(item: $cellarDraft) { draft in
            WineEditSheet(entry: draft, isNew: true) { entry in
                cellarService.addEntry(entry)
            }
        }
        .task {
            if dataService.auctionData == nil {
                await dataService.loadAuction()
            }
            if dataService.liveWinesData == nil {
                await dataService.loadLiveWines()
            }
        }
    }

    @ViewBuilder
    private var aggregateContent: some View {
        if let data = dataService.auctionData {
            summaryBar(data: data)

            VStack(spacing: 0) {
                filterBar
                if showsVintageTable {
                    vintageAnalysisList(regions: hasDetailPane ? Array(vintageRegions.prefix(1)) : vintageRegions)
                } else if showLive && dataService.liveWinesData == nil {
                    liveWinesStatus
                } else {
                    sortBar
                    producerList
                }
            }
            .padding(.top, pullIntoTopBand ? -15 : 0)
        } else if dataService.isLoadingAuction {
            Spacer()
            ProgressView("Loading auction data...")
            Spacer()
        } else if let error = dataService.auctionError {
            Spacer()
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text(error)
                    .foregroundStyle(.secondary)
                Button("Retry") {
                    Task { await dataService.loadAuction() }
                }
            }
            Spacer()
        }
    }

    private var selectedProducer: AuctionProducer? {
        filtered.first { $0.id == expandedProducerId }
    }

    @ViewBuilder
    private var detailPane: some View {
        if showsVintageTable {
            vintageAnalysisList(regions: Array(vintageRegions.dropFirst()))
        } else if let producer = selectedProducer {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(producer.name)
                        .font(.headline)
                        .padding(.horizontal, 28)
                    producerDetail(producer)
                }
                .padding(.top, 16)
            }
            .id(producer.id)
        }
    }

    private func producerDetail(_ producer: AuctionProducer) -> some View {
        ProducerDetail(
            producer: producer,
            liveLots: liveLotsByProducer[normalizedProducerKey(producer.name)] ?? [],
            vintageIndex: vintageIndex,
            expandedLotId: $expandedLotId,
            pickedTab: $pickedDetailTab,
            onOpenLink: { safariURL = $0 },
            onAddToCellar: { cellarDraft = $0 }
        )
    }

    // Recent mode needs live_wines.json; without it the list would just be empty.
    @ViewBuilder
    private var liveWinesStatus: some View {
        Spacer()
        if let error = dataService.liveWinesError {
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text(error)
                    .foregroundStyle(.secondary)
                Button("Retry") {
                    Task { await dataService.loadLiveWines() }
                }
            }
        } else {
            ProgressView("Loading recent lots...")
        }
        Spacer()
    }

    private var searchBar: some View {
        SearchBar(text: $searchText, placeholder: "Search producers...")
    }

    private func summaryBar(data: AuctionData) -> some View {
        // Counts follow the search and filters, so the header matches the list below it.
        let shown = filtered
        return HStack {
            Text("\(shown.count) \(shown.count == 1 ? "producer" : "producers")")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            if showLive {
                let lots = liveLotsByProducer
                Text("\(shown.reduce(0) { $0 + (lots[normalizedProducerKey($1.name)]?.count ?? 0) }) recent lots")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            } else {
                Text("\(shown.reduce(0) { $0 + $1.totalLots }) lots")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        // One line at any text size: the bar shares its row with the iPad tab bar.
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .padding(.horizontal, 24)
        .offset(y: pullIntoTopBand ? -40 : 0)
    }

    private func filterMenu(
        label: String,
        options: [String],
        selected: Set<String>,
        onToggle: @escaping (String) -> Void
    ) -> some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button {
                    onToggle(option)
                } label: {
                    HStack {
                        Text(option)
                        if selected.contains(option) {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            FilterChipLabel(label: label, isActive: !selected.isEmpty)
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                FilterChip(label: "Recent", isActive: showLive) {
                    showLive.toggle()
                    if showLive && dataService.liveWinesData == nil {
                        Task { await dataService.loadLiveWines() }
                    }
                }

                filterMenu(label: "Region", options: regionFilters, selected: auctionSelectedRegions) {
                    toggle($0, in: auctionSelectedRegions) { auctionSelectedRegions = $0 }
                }

                // Same place either way: the vintage table without Recent, a strength filter with it.
                if showLive {
                    filterMenu(label: "Vintage", options: strengthFilters, selected: selectedStrengths) {
                        toggle($0, in: selectedStrengths) { selectedStrengths = $0 }
                    }
                    filterMenu(label: "Bottles", options: bottleFilters, selected: selectedBottles) {
                        toggle($0, in: selectedBottles) { selectedBottles = $0 }
                    }
                } else {
                    FilterChip(label: "Vintage", isActive: showVintageAnalysis) {
                        showVintageAnalysis.toggle()
                    }
                }

                if hasActiveFilters {
                    Button(action: clearAllFilters) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .accessibilityLabel("Reset filters")
                            // Chip-height tap area, so the row keeps its height when the arrow shows.
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    private var sortBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(AuctionSortField.allCases, id: \.self) { field in
                    Button {
                        if sortField == field {
                            sortDirection = sortDirection == .ascending ? .descending : .ascending
                        } else {
                            sortField = field
                            sortDirection = field == .producer ? .ascending : .descending
                        }
                    } label: {
                        HStack(spacing: 2) {
                            Text(field.label)
                                .font(.system(size: 10, weight: sortField == field ? .bold : .regular))
                            if sortField == field {
                                Image(systemName: sortDirection == .ascending ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 8))
                            }
                        }
                        .foregroundStyle(sortField == field ? .primary : .tertiary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                    }
                }
            }
            .padding(.horizontal, 12)
        }
        .padding(.bottom, 2)
    }

    private var producerList: some View {
        let map = liveLotsByProducer
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(filtered) { producer in
                        let lots = map[normalizedProducerKey(producer.name)] ?? []
                        let isOpen = expandedProducerId == producer.id
                        VStack(alignment: .leading, spacing: 0) {
                            ProducerRow(producer: producer, recentCount: lots.count)
                            if isOpen && !hasDetailPane {
                                producerDetail(producer)
                            }
                        }
                        .background(isOpen && hasDetailPane ? Color(.systemGray5) : Color.clear, ignoresSafeAreaEdges: [])
                        .contentShape(Rectangle())
                        .onTapGesture { toggleProducer(producer.id) }
                        Divider().padding(.leading, 28)
                    }
                }
            }
            .contentMargins(.bottom, 16)
            .refreshable {
                await dataService.loadAuction()
                await dataService.loadLiveWines()
            }
            .overlay {
                if filtered.isEmpty {
                    NoResultsView(searchText: searchText)
                }
            }
            .onChange(of: selectedProducer?.id) { previous, id in
                // The detail pane opens over the lower part of the list; keep the tapped row in view.
                guard hasDetailPane, previous == nil, let id else { return }
                Task { withAnimation { proxy.scrollTo(id) } }
            }
        }
    }

    private func vintageAnalysisList(regions: [String]) -> some View {
        // Every vintage, thin ones included: vintageSection greys those under minLots.
        let index = dataService.auctionData?.vintage_index ?? [:]
        let lotsIndex = dataService.auctionData?.vintage_index_lots ?? [:]
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(regions, id: \.self) { region in
                    if let factors = index[region.lowercased()], !factors.isEmpty {
                        vintageSection(region: region, factors: factors, lots: lotsIndex[region.lowercased()] ?? [:])
                    }
                }
            }
        }
        .contentMargins(.bottom, 16)
        .refreshable {
            await dataService.loadAuction()
        }
    }

    private func vintageSection(region: String, factors: [String: Double], lots: [String: Int]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(region)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 6)
            ForEach(factors.keys.sorted(by: >), id: \.self) { vintage in
                if let factor = factors[vintage] {
                    let isSignal = (lots[vintage] ?? 0) >= Self.minLots
                    HStack(spacing: 8) {
                        Text(vintage)
                            .font(.caption.weight(.medium))
                        if let n = lots[vintage] {
                            Text("\(n) \(n == 1 ? "lot" : "lots")")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Text(String(format: "%.2fx", factor))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(isSignal ? vintageFactorColor(factor) : .secondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .background(isSignal ? vintageFactorColor(factor).opacity(0.08) : Color.clear, ignoresSafeAreaEdges: [])
                    Divider().padding(.leading, 16)
                }
            }
        }
    }

    private func sorted(_ list: [AuctionProducer]) -> [AuctionProducer] {
        list.sorted { x, y in
            // Descending swaps the pair; negating the result breaks on ties.
            let (a, b) = sortDirection == .ascending ? (x, y) : (y, x)
            let result: Bool
            switch sortField {
            case .producer:
                result = a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            case .lots:
                result = a.totalLots < b.totalLots
            case .hammer:
                result = a.avgHammerSek < b.avgHammerSek
            case .ratio:
                result = (a.avgRatio ?? 0) < (b.avgRatio ?? 0)
            }
            return result
        }
    }

    private func toggle(_ value: String, in set: Set<String>, update: (Set<String>) -> Void) {
        var s = set
        if s.contains(value) { s.remove(value) } else { s.insert(value) }
        update(s)
    }

    private func clearAllFilters() {
        auctionSelectedRegions = []
        selectedStrengths = []
        selectedBottles = []
        searchText = ""
    }
}

/// The words for vintageFactorColor's green, yellow and red.
func vintageStrength(_ factor: Double) -> String {
    factor >= 1 ? "Strong" : factor >= 0.8 ? "Average" : "Weak"
}

// Green at or above the reference (1.0x), yellow down to 0.8x, red below.
func vintageFactorColor(_ factor: Double) -> Color {
    if factor >= 1 { return .green }
    if factor >= 0.8 { return .yellow }
    return .red
}

/// A producer's record against estimates: within 5% either way is just "as estimated".
func recordColor(_ percent: Double?) -> Color {
    guard let percent else { return .gray }
    // Rounded like the label, so "-5%" is never grey.
    let shown = percent.rounded()
    if shown >= 5 { return .green }
    if shown <= -5 { return .red }
    return .secondary
}

// MARK: - Producer Row

struct ProducerRow: View {
    let producer: AuctionProducer
    let recentCount: Int

    var body: some View {
        HStack(spacing: 12) {
            // The region; the percentage on the right carries the green or red.
            RoundedRectangle(cornerRadius: 2)
                .fill(producer.regions.first == "burgundy" ? Color.vinslippBurgundy : .vinslippBordeaux)
                .frame(width: 4, height: 32)

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(producer.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    if recentCount > 0 {
                        Text("\(recentCount) recent")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.15))
                            .foregroundStyle(Color.accentColor)
                            .clipShape(Capsule())
                    }
                    Spacer()
                    // The producer's track record against Bukowskis' estimates, the one stats number that predicts.
                    if let prem = producer.premiumPercent {
                        // Sign from the rounded value, so a tiny plus never reads "+0%".
                        Text("\(Int(prem.rounded()) > 0 ? "+" : "")\(Int(prem.rounded()))%")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(recordColor(prem))
                            .accessibilityLabel("\(Int(prem.rounded())) percent versus estimate")
                    }
                }
                // Like a release row: the price sits under the figure on the right.
                HStack {
                    Text("\(producer.sold) sold")
                        .lineLimit(1)
                    Spacer()
                    Text("\(producer.avgHammerSek.formatted()) SEK")
                        .accessibilityLabel("Average \(producer.avgHammerSek) SEK per bottle")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
    }
}

// MARK: - Producer Detail

struct ProducerDetail: View {
    let producer: AuctionProducer
    let liveLots: [LiveWine]
    let vintageIndex: [String: [String: Double]]
    @Binding var expandedLotId: String?
    /// nil until tapped: opens on the current auction, or on the price history when nothing is for sale.
    @Binding var pickedTab: DetailTab?
    let onOpenLink: (URL) -> Void
    let onAddToCellar: (CellarEntry) -> Void

    enum DetailTab { case auction, history }

    private func vintageFactor(for lot: LiveWine) -> Double? {
        guard lot.vintage > 0 else { return nil }
        return vintageIndex[lot.category]?[String(lot.vintage)]
    }

    private var producerRegion: String? { producer.regions.first }

    private var regionIndexLabel: String {
        guard let region = producerRegion else { return "Region" }
        return region == "bordeaux" ? "Bdx" : region == "burgundy" ? "Burg" : region
    }

    @EnvironmentObject private var dataService: DataService

    // Region-level vintage index (the Vintage view's factor) for this producer's region.
    // Like vs Avg, a vintage under minLots region lots still shows, in grey.
    @ViewBuilder
    private func regionIndexText(for vintage: Int) -> some View {
        if let region = producerRegion,
           let factor = dataService.auctionData?.vintage_index?[region]?[String(vintage)] {
            let lots = dataService.auctionData?.vintage_index_lots?[region]?[String(vintage)] ?? 0
            Text(String(format: "%.2fx", factor))
                .font(.caption2.weight(.medium))
                .foregroundStyle(lots >= AuctionTab.minLots ? vintageFactorColor(factor) : .secondary)
        } else {
            Text("n/a")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }

    /// Years with at least one sale; years whose lots all went unsold have no price to show.
    private var soldVintages: [Int] {
        producer.vintages.filter { producer.vintageStats[String($0)] != nil }.sorted(by: >)
    }

    private var tab: DetailTab {
        if liveLots.isEmpty { return .history }
        if soldVintages.isEmpty { return .auction }
        return pickedTab ?? .auction
    }

    /// A vintage's past average per bottle against the producer's overall average.
    private func vintageRatio(_ vintage: Int) -> Double? {
        guard let stat = producer.vintageStats[String(vintage)],
              stat.avg_hammer_sek > 0, producer.avgHammerSek > 0 else { return nil }
        return Double(stat.avg_hammer_sek) / Double(producer.avgHammerSek)
    }

    // Same look as the app's other section titles ("Past Releases (12)").
    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()

            if let info = producer.info, !info.isEmpty {
                Text(info)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }

            if !liveLots.isEmpty && !soldVintages.isEmpty {
                // Not "for sale": the list also holds lots that already ended unsold.
                Picker("Show", selection: Binding(get: { tab }, set: { pickedTab = $0 })) {
                    Text("Current Auction (\(liveLots.count))").tag(DetailTab.auction)
                    Text("Price History").tag(DetailTab.history)
                }
                .pickerStyle(.segmented)
                .padding(.top, 6)
            } else if !liveLots.isEmpty {
                sectionHeader("Current Auction (\(liveLots.count))")
                    .padding(.top, 6)
            } else if !soldVintages.isEmpty {
                sectionHeader("Price History (\(soldVintages.count) vintages)")
                    .padding(.top, 6)
            }

            if tab == .auction && !liveLots.isEmpty {
                VStack(spacing: 0) {
                    ForEach(liveLots.sorted(by: liveLotOrder)) { lot in
                        LiveWineRow(
                            wine: lot,
                            isExpanded: expandedLotId == lot.id,
                            vintageFactor: vintageFactor(for: lot),
                            trend: lot.estimate_trend ?? 0,
                            onOpenLink: onOpenLink,
                            onAddToCellar: onAddToCellar
                        )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    expandedLotId = expandedLotId == lot.id ? nil : lot.id
                                }
                            }
                        Divider()
                    }
                }
                .padding(.horizontal, -28)
            }

            if tab == .history && !soldVintages.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Vintage / Lots / Avg Hammer per bt")
                        Spacer()
                        Text("vs Avg")
                            .frame(width: 42, alignment: .trailing)
                        Text(regionIndexLabel)
                            .frame(width: 42, alignment: .trailing)
                    }
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .textCase(.uppercase)
                    VStack(spacing: 0) {
                        ForEach(soldVintages, id: \.self) { vintage in
                            let stat = producer.vintageStats[String(vintage)]
                            let ratio = vintageRatio(vintage)
                            // Under minLots sales the ratio is shown in grey: one or two lots are no vintage signal.
                            let isSignal = (stat?.lots ?? 0) >= AuctionTab.minLots
                            HStack(spacing: 8) {
                                Text(String(vintage))
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 32, alignment: .leading)
                                if let stat {
                                    Text("\(stat.lots) \(stat.lots == 1 ? "lot" : "lots")")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                    Spacer()
                                    Text("\(stat.avg_hammer_sek.formatted()) SEK")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Group {
                                        if let ratio {
                                            Text(String(format: "%.2fx", ratio))
                                                .font(.caption2.weight(.medium))
                                                .foregroundStyle(isSignal ? vintageFactorColor(ratio) : .secondary)
                                        } else {
                                            Text("n/a")
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                    .frame(width: 42, alignment: .trailing)
                                }
                                regionIndexText(for: vintage)
                                    .frame(width: 42, alignment: .trailing)
                            }
                            .padding(.horizontal, 28)
                            .padding(.vertical, 4)
                            .background(isSignal ? ratio.map { vintageFactorColor($0).opacity(0.08) } ?? Color.clear : Color.clear, ignoresSafeAreaEdges: [])
                        }
                    }
                    .padding(.horizontal, -28)
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 10)
    }

    private func liveLotOrder(_ a: LiveWine, _ b: LiveWine) -> Bool {
        a.vintage > b.vintage
    }
}

// MARK: - Live Wine Row

struct LiveWineRow: View {
    let wine: LiveWine
    let isExpanded: Bool
    /// Region vintage index, only when backed by enough lots.
    var vintageFactor: Double?
    /// +1 likely above the estimate, -1 likely below, 0 nothing stands out (estimate_trend in the data).
    var trend: Int = 0
    let onOpenLink: (URL) -> Void
    let onAddToCellar: (CellarEntry) -> Void

    /// How strong the year is for the region: green, yellow or red like the Vintage view, grey with too little data.
    private var barColor: Color {
        vintageFactor.map(vintageFactorColor) ?? Color(.systemGray3)
    }

    private var cellarEntry: CellarEntry {
        let winery: String
        if wine.vintage > 0 {
            winery = wine.title
                .replacingOccurrences(of: " \(wine.vintage)", with: "")
                .replacingOccurrences(of: "\(wine.vintage) ", with: "")
                .trimmingCharacters(in: .whitespaces)
        } else {
            winery = wine.title
        }
        return CellarEntry(
            status: .cellar,
            winery: winery,
            vintage: wine.vintage > 0 ? String(wine.vintage) : "",
            // Auction categories are Bordeaux and Burgundy, both French red.
            region: wine.category.capitalized,
            country: "France",
            wineType: "Red Wine",
            // "No bids" and "Unsold" carry no price, so fall back to the estimate.
            price: wine.hammer_price.priceNumeric > 0 ? wine.displayHammer : wine.displayEstimate,
            count: wine.bottles,
            links: [wine.url],
            source: .auction
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(barColor)
                    .frame(width: 4, height: 32)
                    .accessibilityLabel(vintageFactor.map { "\(vintageStrength($0)) vintage" } ?? "")
                    .accessibilityHidden(vintageFactor == nil)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(wine.title)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Spacer()
                        Text(wine.hammer_price)
                            .font(.caption.weight(.medium))
                    }
                    HStack(spacing: 6) {
                        Text("Est. \(wine.estimate)\(wine.isMultiBottle ? ", \(wine.bottles) bts" : "")")
                            .lineLimit(1)
                        Spacer()
                        if trend != 0 {
                            Label(trend > 0 ? "Likely above" : "Likely below",
                                  systemImage: trend > 0 ? "arrow.up" : "arrow.down")
                                .labelStyle(.titleAndIcon)
                                .foregroundStyle(trend > 0 ? .red : .green)
                                .accessibilityLabel(trend > 0 ? "Likely to sell above estimate" : "Likely to sell below estimate")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 12)

            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    Divider()

                    if wine.isMultiBottle {
                        Text("Per bottle: est. \(wine.displayEstimate)\(wine.hammer_price.priceNumeric > 0 ? ", bid \(wine.displayHammer)" : "")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 12) {
                        if let url = URL(string: wine.url) {
                            Button { onOpenLink(url) } label: {
                                Label("Bukowskis", systemImage: "globe")
                                    .font(.caption.weight(.medium))
                            }
                        }
                        Button {
                            onAddToCellar(cellarEntry)
                        } label: {
                            Label("Cellar", systemImage: "plus.circle")
                                .font(.caption.weight(.medium))
                        }
                        Spacer()
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 10)
            }
        }
        .background(
            isExpanded ? barColor.opacity(0.15) : Color.clear,
            ignoresSafeAreaEdges: []
        )
    }
}
