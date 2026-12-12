import SwiftUI
import UIKit

/// This view has no delivery, indexing, team cache, export or mutation path.
struct BusinessOwnerArchiveView: View {
    let api: BusinessAPIClient
    let organizationID: String
    let ownerID: String
    @ObservedObject private var identity = BusinessIdentity.shared
    @Environment(\.scenePhase) private var phase
    @State private var photos: [BusinessAPIClient.ArchivePhoto] = []
    @State private var selected: BusinessAPIClient.ArchivePhoto?
    @State private var generation = UUID()
    @State private var loading = true
    @State private var failed = false

    private var authorized: Bool {
        phase == .active && identity.userID == ownerID && identity.emailVerified
    }

    var body: some View {
        ScrollView {
            if authorized {
                if loading {
                    ProgressView("Consultando o Google Drive…").padding()
                } else if failed {
                    ContentUnavailableView("Acervo indisponível", systemImage: "lock",
                        description: Text("Não foi possível confirmar o acesso ao acervo."))
                    Button("Tentar novamente") { Task { await load() } }
                } else if photos.isEmpty {
                    ContentUnavailableView("Nenhuma foto acessível", systemImage: "photo.on.rectangle",
                        description: Text("O Drive não retornou cópias verificadas para o Photomark. Os arquivos podem continuar na pasta privada."))
                } else {
                    Text("\(photos.count) fotos · Somente você").font(.subheadline).foregroundStyle(.secondary)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                        ForEach(photos) { photo in
                            Button { selected = photo } label: {
                                Color.black.aspectRatio(1, contentMode: .fit)
                                    .overlay { picture(photo, thumbnail: true) }.clipped()
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text(photo.date, style: .date))
                        }
                    }.id(generation)
                }
            }
        }
        .navigationTitle("Meu acervo anterior")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task(id: authorized) { await load() }
        .fullScreenCover(item: $selected) { photo in
            ZStack(alignment: .topLeading) {
                Color.black.ignoresSafeArea()
                if authorized { picture(photo, thumbnail: false) }
                Button { selected = nil } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: Circle())
                }.accessibilityLabel("Fechar").padding()
            }
        }
    }

    private func picture(_ photo: BusinessAPIClient.ArchivePhoto, thumbnail: Bool) -> some View {
        OwnerArchiveImage(api: api, organizationID: organizationID, ownerID: ownerID, photo: photo, thumbnail: thumbnail)
    }

    @MainActor private func load() async {
        let request = UUID()
        generation = request
        selected = nil
        photos = []
        failed = false
        loading = true
        guard authorized else { return }
        defer { if generation == request { loading = false } }
        do {
            let token = try await identity.verifiedToken(expectedUserID: ownerID)
            let result = try await api.ownerPhotos(organizationID: organizationID, token: token)
            guard !Task.isCancelled, authorized, generation == request else { return }
            photos = result
        } catch {
            if generation == request && authorized { failed = true }
        }
    }
}

private struct OwnerArchiveImage: View {
    let api: BusinessAPIClient
    let organizationID: String
    let ownerID: String
    let photo: BusinessAPIClient.ArchivePhoto
    let thumbnail: Bool
    @ObservedObject private var identity = BusinessIdentity.shared
    @Environment(\.scenePhase) private var phase
    @State private var image: UIImage?
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        ZStack {
            Color.black
            if phase == .active && identity.userID == ownerID && identity.emailVerified {
                if let image {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: thumbnail ? .fill : .fit)
                } else if failed {
                    if thumbnail { Image(systemName: "photo") }
                    else { Button("Tentar abrir novamente") { retry += 1 } }
                } else { ProgressView() }
            }
        }
        .task(id: retry) {
            failed = false
            guard identity.userID == ownerID, identity.emailVerified, phase == .active else { return }
            do {
                let token = try await BusinessTokenBinding.acquire(expectedUserID: ownerID,
                    currentUserID: { identity.userID }, operation: { try await identity.cachedVerifiedToken() })
                let data = try await api.ownerImage(organizationID: organizationID, photo: photo, thumbnail: thumbnail, token: token)
                guard !Task.isCancelled, identity.userID == ownerID, identity.emailVerified, phase == .active else { return }
                guard let decoded = UIImage(data: data) else { throw BusinessAPIClient.Failure.invalidResponse }
                image = decoded
            } catch { if !Task.isCancelled { failed = true } }
        }
    }
}
