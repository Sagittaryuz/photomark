import ImageIO
import SwiftUI

struct GalleryContentSearch<Item: Identifiable, Tile: View>: View {
    let items: [Item]
    let keywords: (Item) -> String
    let visualKey: (Item) -> String?
    let image: (Item) async throws -> GalleryVisualImage?
    let onOpen: (Item) -> Void
    @ViewBuilder let tile: (Item) -> Tile

    @AppStorage("native.gallery.recentSearches") private var recentData = Data()
    @Environment(\.dismiss) private var dismiss
    @FocusState private var searchFocused: Bool
    @State private var query = ""
    @State private var submittedTerm = ""
    @State private var matches: Set<Item.ID> = []
    @State private var searchRun = UUID()
    @State private var isSearching = false
    @State private var unavailable = 0
    @State private var analyzed = 0
    @State private var needsSemanticModel = false

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var recent: [String] { (try? JSONDecoder().decode([String].self, from: recentData)) ?? [] }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Buscar").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                if term.isEmpty {
                    startContent
                } else {
                    results
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) { searchBar }
        .background(.black)
        .preferredColorScheme(.dark)
        .task {
            try? await Task.sleep(for: .milliseconds(280))
            if !Task.isCancelled { searchFocused = true }
        }
        .task(id: searchRun) {
            await analyze(term: submittedTerm)
        }
        .task(id: term) {
            let value = term
            guard submittedTerm != value else { return }
            clearAnalysis()
            guard value.count >= 2 else { return }
            do {
                try await Task.sleep(for: .milliseconds(350))
                guard term == value, submittedTerm != value else { return }
                startAnalysis(value)
            } catch { return }
        }
    }

    private var startContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Busque pelo que aparece na foto. Experimente “amarelo”, “trator” ou “caminhão”.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if !recent.isEmpty {
                HStack {
                    Label("Buscas recentes", systemImage: "clock")
                        .font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Limpar") { FotomarcoHaptics.play(.gallery); recentData = Data() }
                        .foregroundStyle(.yellow)
                }
                ForEach(recent, id: \.self) { value in
                    Button {
                        FotomarcoHaptics.play(.gallery)
                        query = value
                        submit()
                    } label: {
                        HStack {
                            Text(value).lineLimit(1)
                            Spacer()
                            Image(systemName: "arrow.up.left")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .frame(minHeight: 44)
                        .modifier(GalleryControlSurface(rounded: true))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var results: some View {
        let shown = submittedTerm == term ? items.filter { matches.contains($0.id) } : []
        return VStack(alignment: .leading, spacing: 12) {
            if submittedTerm != term {
                Text(term.count < 2 ? "Digite pelo menos duas letras." : "Preparando busca…")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if isSearching {
                ProgressView("Analisando fotos…")
                    .font(.footnote)
            } else if needsSemanticModel {
                Text("Para analisar imagens com esta frase, ative a Apple Intelligence no iOS 27.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if unavailable > 0 {
                Text("Algumas fotos estavam indisponíveis para análise.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            if shown.isEmpty {
                if submittedTerm == term, !isSearching {
                    ContentUnavailableView("Nenhum resultado", systemImage: "magnifyingglass")
                        .frame(maxWidth: .infinity)
                }
            } else {
                Text(shown.count == 1 ? "1 resultado" : "\(shown.count) resultados")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(shown) { item in
                        Button {
                            FotomarcoHaptics.play(.gallery)
                            searchFocused = false
                            onOpen(item)
                        } label: {
                            Color.clear
                                .aspectRatio(1, contentMode: .fit)
                                .overlay { tile(item).accessibilityHidden(true) }
                                .clipShape(.rect(cornerRadius: 7))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Abrir resultado")
                        .accessibilityHint(keywords(item))
                    }
                }
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.yellow)
                    .accessibilityHidden(true)
                TextField("Buscar fotos", text: $query)
                    .focused($searchFocused)
                    .submitLabel(.search)
                    .onSubmit(submit)
                    .accessibilityIdentifier("gallery-content-search-field")
                if !query.isEmpty {
                    Button {
                        FotomarcoHaptics.play(.gallery)
                        query = ""
                        searchFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Limpar texto")
                }
            }
            .padding(.leading, 14).padding(.trailing, query.isEmpty ? 14 : 0)
            .frame(minHeight: 48)
            .modifier(GalleryControlSurface(rounded: true, interactive: false))

            Button {
                FotomarcoHaptics.play(.gallery)
                searchFocused = false
                dismiss()
            } label: {
                Image(systemName: "xmark").font(.body.weight(.semibold))
                    .frame(width: 48, height: 48)
                    .modifier(GalleryControlSurface(rounded: true))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Fechar busca")
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(.black)
    }

    private func submit() {
        guard !term.isEmpty else { return }
        let value = String(term.prefix(160))
        let history = [value] + recent.filter {
            $0.compare(value, options: [.caseInsensitive, .diacriticInsensitive]) != .orderedSame
        }
        if let data = try? JSONEncoder().encode(Array(history.prefix(8))) { recentData = data }
        query = value
        if submittedTerm != value { startAnalysis(value) }
        searchFocused = false
    }

    private func startAnalysis(_ value: String) {
        matches = []
        unavailable = 0
        analyzed = 0
        needsSemanticModel = false
        submittedTerm = value
        isSearching = true
        searchRun = UUID()
    }

    private func clearAnalysis() {
        guard !submittedTerm.isEmpty else { return }
        submittedTerm = ""
        matches = []
        unavailable = 0
        isSearching = false
        searchRun = UUID()
    }

    @MainActor
    private func analyze(term: String) async {
        let tokens = GalleryVisualVocabulary.query(term)
        guard !tokens.isEmpty, !Task.isCancelled else {
            if !Task.isCancelled { isSearching = false }
            return
        }
        let useModel = GalleryVisualInspector.hasSemanticModel
        let relation = tokens.count > 1
        let isColor = tokens.isSubset(of: GalleryVisualVocabulary.colors)
        let index = GalleryVisualIndex.shared
        let snapshot = await index.snapshot()
        guard !Task.isCancelled else { return }
        var pending: [(Item, String)] = []
        var found = Set<Item.ID>()
        var checked = 0
        var missing = 0
        for item in items {
            guard let key = visualKey(item) else { continue }
            if let features = snapshot[key], features.canAnswer(tokens) {
                if features.matches(tokens) { found.insert(item.id) }
                checked += 1
            } else {
                pending.append((item, key))
            }
        }
        matches = found
        analyzed = checked
        if relation && !useModel {
            needsSemanticModel = !pending.isEmpty
            isSearching = false
            return
        }
        // Analyze likely subjects first, without discarding candidates with weak Vision labels.
        if relation {
            let hint = tokens.subtracting(GalleryVisualVocabulary.colors)
            var ranked: [(position: Int, item: Item, key: String, score: Int)] = []
            for (position, entry) in pending.enumerated() {
                var score = 0
                if let labels = snapshot[entry.1]?.labels {
                    for label in labels where !label.isDisjoint(with: hint) { score += 1 }
                }
                ranked.append((position, entry.0, entry.1, score))
            }
            ranked.sort { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.position < rhs.position
            }
            pending = ranked.map { ($0.item, $0.key) }
        }
        var semanticCandidates = [(Item, String)]()
        for (item, key) in pending {
            guard !Task.isCancelled else { break }
            do {
                guard let source = try await image(item) else {
                    missing += 1
                    continue
                }
                try Task.checkCancellation()
                let features = try await GalleryVisualInspector.inspect(source, includeLabels: !isColor && !relation, includeSemantics: relation)
                await index.record(features, for: key)
                try Task.checkCancellation()
                guard features.canAnswer(tokens) else { missing += 1; continue }
                checked += 1
                if features.matches(tokens) {
                    found.insert(item.id)
                    matches = found
                } else if useModel && !isColor && !relation {
                    semanticCandidates.append((item, key))
                }
                if checked.isMultiple(of: 8) { analyzed = checked }
            } catch {
                if Task.isCancelled { break }
                missing += 1
            }
        }
        if useModel && !relation && !isColor && found.isEmpty {
            var candidates = semanticCandidates
            for item in items {
                guard let key = visualKey(item), let cached = snapshot[key], cached.phrases == nil else { continue }
                candidates.append((item, key))
            }
            for (item, key) in candidates {
                guard !Task.isCancelled else { break }
                do {
                    guard let source = try await image(item) else { continue }
                    let features = try await GalleryVisualInspector.inspect(source, includeLabels: false, includeSemantics: true)
                    await index.record(features, for: key)
                    try Task.checkCancellation()
                    if features.matches(tokens) {
                        found.insert(item.id)
                        matches = found
                    }
                } catch {
                    if Task.isCancelled { break }
                }
            }
        }
        await index.flush()
        if !Task.isCancelled {
            analyzed = checked
            unavailable = missing
            isSearching = false
        }
    }
}
