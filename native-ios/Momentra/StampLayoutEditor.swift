import SwiftUI
import PhotosUI
import CoreLocation
import UIKit

struct StampLayoutEditor: View {
    @ObservedObject private var originalStore: StampProfilesStore
    @StateObject private var store: StampProfilesStore
    @Environment(\.dismiss) private var dismiss
    @State private var selectedLogo: PhotosPickerItem?
    @State private var logoLoading = false
    @State private var importLogo = false
    @State private var importMessage: String?
    @State private var showPhotoPicker = false
    @State private var previewLogo: UIImage?
    @State private var previewExtraLogos: [UIImage?] = []
    @State private var logoSlot = 0
    @State private var showLimit = false
    @State private var chooseStartup = false
    @State private var confirmRemove = false
    @State private var renameProfile = false
    @State private var namingNewProfile = false
    @State private var editNote = false
    @State private var draftName = ""
    @State private var draftNote = ""
    @State private var locationProfile: StampProfile?
    @State private var editingElement: Element
    @State private var externalSaving = false
    @State private var externalSaveError: String?
    private let externalSave: ((StampProfile) async throws -> Void)?
    private let organizationLocationStore: StampProfilesStore?
    private let organizationID: UUID?
    private let organizationUserID: String?
    enum Element: String, CaseIterable, Identifiable {
        case combined = "Carimbo", map = "Mapa", information = "Informações", logo = "Logotipo", locationQR = "QR Code"
        var id: Self { self }
    }

    init(store: StampProfilesStore, initialElement: Element? = nil, createOnOpen: Bool = false,
         organizationLocationStore: StampProfilesStore? = nil, organizationID: UUID? = nil,
         organizationUserID: String? = nil,
         externalSave: ((StampProfile) async throws -> Void)? = nil) {
        originalStore = store
        self.organizationLocationStore = organizationLocationStore
        self.organizationID = organizationID
        self.organizationUserID = organizationUserID
        self.externalSave = externalSave
        let requested = initialElement ?? (store.selected.layout.template == .original ? .map : .information)
        _editingElement = State(initialValue: requested == .combined ? (store.selected.layout.template == .original ? .map : .information) : requested)
        _namingNewProfile = State(initialValue: createOnOpen && store.canCreateProfile)
        _showLimit = State(initialValue: createOnOpen && !store.canCreateProfile)
        _store = StateObject(wrappedValue: StampProfilesStore(draftOf: store))
    }

    private var layout: Binding<StampLayout> {
        Binding(get: { store.selected.layout }, set: { store.setLayout($0) })
    }
    private func flag(_ keyPath: WritableKeyPath<StampLayout, Bool>) -> Binding<Bool> {
        Binding(get: { store.selected.layout[keyPath: keyPath] },
                set: { value in var next = store.selected.layout; next[keyPath: keyPath] = value; if keyPath != \.showsLocationQR { next.enableIndividualFixedPositions() }; store.setLayout(next) })
    }

    private func individualPosition(_ keyPath: WritableKeyPath<StampLayout, StampPoint>,
                                    element: StampLayout.IndividualElement) -> Binding<StampPoint> {
        Binding(get: { store.selected.layout.fixedPosition(for: element) ?? store.selected.layout[keyPath: keyPath] }, set: { point in
            var next = store.selected.layout
            next.setIndividualPosition(point, for: element)
            store.setLayout(next)
        })
    }

    private var importAlertPresented: Binding<Bool> {
        Binding<Bool>(
            get: { importMessage != nil },
            set: { isPresented in
                if !isPresented { importMessage = nil }
            }
        )
    }

    private func sizeControl(_ title: String, value: Binding<Double>) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "minus.magnifyingglass").foregroundStyle(.secondary)
            Slider(value: value, in: 0.5...2.0, step: 0.05).tint(.white).accessibilityLabel(title)
            Text("\(Int((value.wrappedValue * 100).rounded()))%").font(.subheadline.monospacedDigit()).frame(width: 48, alignment: .trailing)
        }
    }

    private func occupants(at corner: StampPoint, excluding element: Element) -> [String] {
        let current = layout.wrappedValue
        func sameCorner(_ position: StampPoint) -> Bool {
            position.sharesCorner(with: corner)
        }
        var result: [String] = []
        if current.template == .original && current.mode == .separate {
            if element != .map && current.showsMap && sameCorner(current.map) { result.append("Mapa") }
            if element != .information && current.showsInformation && sameCorner(current.information) { result.append("Informações") }
            if element != .logo && current.showsLogo && previewLogo != nil && sameCorner(current.logo) { result.append("Logotipo") }
        }
        if current.usesIndividualFixedPositions {
            if element != .map && current.showsMap, let position = current.fixedPosition(for: .map), sameCorner(position) { result.append("Mapa") }
            if element != .information && current.showsInformation, let position = current.fixedPosition(for: .information), sameCorner(position) { result.append("Informações") }
            if element != .logo && current.showsLogo, let position = current.fixedPosition(for: .logo), sameCorner(position) { result.append("Logotipo") }
        }
        if element != .locationQR && current.showsLocationQR && sameCorner(current.locationQR) { result.append("QR Code") }
        return result
    }

    private func cornerControl(_ point: Binding<StampPoint>, element: Element) -> some View {
        let corners: [(String, StampPoint, Alignment)] = [
            ("Superior esquerdo", StampPoint(x: 0, y: 0), .topLeading),
            ("Superior direito", StampPoint(x: 1, y: 0), .topTrailing),
            ("Inferior esquerdo", StampPoint(x: 0, y: 1), .bottomLeading),
            ("Inferior direito", StampPoint(x: 1, y: 1), .bottomTrailing)
        ]
        return VStack(alignment: .leading, spacing: 2) {
            Text("Posição na foto").font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                ForEach(0..<4, id: \.self) { index in
                    let corner = corners[index]
                    let fixedElement: StampLayout.IndividualElement? = element == .map ? .map : element == .information ? .information : element == .logo ? .logo : nil
                    let legacyGroup = (layout.wrappedValue.template == .original && layout.wrappedValue.mode == .combined && element != .locationQR) || (layout.wrappedValue.template.hasFixedRenderer && fixedElement.map { layout.wrappedValue.fixedPosition(for: $0) == nil } == true)
                    let selected = !legacyGroup && point.wrappedValue.sharesCorner(with: corner.1)
                    let existing = occupants(at: corner.1, excluding: element)
                    Button { FotomarcoHaptics.play(.editor); point.wrappedValue = corner.1 } label: {
                        RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.yellow : Color.secondary, lineWidth: selected ? 2 : 1)
                            .frame(width: 36, height: 42)
                            .overlay(alignment: corner.2) {
                                RoundedRectangle(cornerRadius: 2).fill(selected ? Color.yellow : Color.secondary)
                                    .frame(width: 12, height: 9).padding(4)
                            }
                            .overlay(alignment: .topTrailing) {
                                if !existing.isEmpty {
                                    Image(systemName: "exclamationmark.circle.fill")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundStyle(.black, .yellow)
                                        .offset(x: 5, y: -5)
                                }
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 4)
                            .contentShape(Capsule())
                            .modifier(GalleryControlSurface(rounded: true))
                    }
                    .buttonStyle(.plain).accessibilityLabel(corner.0)
                    .accessibilityValue(existing.isEmpty ? "Disponível" : "Ocupado por \(existing.joined(separator: ", "))")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            let existing = occupants(at: point.wrappedValue, excluding: element)
            if !existing.isEmpty {
                Label("Possível sobreposição: \(existing.joined(separator: ", ")).", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.yellow)
            } else if element == .locationQR && (layout.wrappedValue.template != .original || layout.wrappedValue.mode == .combined) {
                Text("Confira a prévia para evitar sobreposição com o carimbo.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func elementButton(_ element: Element) -> some View {
        Button(element.rawValue) { FotomarcoHaptics.play(.editor); editingElement = element }
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity)
            .frame(minHeight: PhotomarkControlMetrics.controlHeight)
            .contentShape(Capsule())
            .modifier(GalleryControlSurface(rounded: true))
            .overlay {
                if editingElement == element {
                    Capsule().strokeBorder(.yellow, lineWidth: 1.5).allowsHitTesting(false)
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(editingElement == element ? .isSelected : [])
    }

    private var editorContent: some View {
        VStack(spacing: 8) {
            HStack {
                Menu {
                    ForEach(store.editableStampProfiles) { item in
                        Button { FotomarcoHaptics.play(.editor); store.select(item.id) } label: {
                            if item.id == store.selectedID { Label(item.name, systemImage: "checkmark") }
                            else { Text(item.name) }
                        }
                    }
                    Divider()
                    if !store.isPersonalSelected {
                        Button("Renomear perfil") { FotomarcoHaptics.play(.editor); draftName = store.selected.name; renameProfile = true }
                        if store.profiles.count > 1 { Button("Apagar perfil", role: .destructive) { FotomarcoHaptics.play(.editor); confirmRemove = true } }
                    }
                } label: {
                    Label(store.isPersonalSelected ? "Escolher perfil" : (store.selected.name.isEmpty ? "Sem nome" : store.selected.name), systemImage: "square.on.square")
                        .font(.headline).lineLimit(1).truncationMode(.tail)
                        .padding(.horizontal, 14).frame(minHeight: 48)
                        .contentShape(Rectangle())
                        .modifier(GalleryControlSurface(rounded: true))
                }
                .accessibilityIdentifier("stamp.editor.profile")
                Spacer()
                Button {
                    FotomarcoHaptics.play(.editor)
                    if store.canCreateProfile { namingNewProfile = true } else { showLimit = true }
                } label: {
                    Image(systemName: "plus").frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                        .modifier(GalleryControlSurface(rounded: true))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Criar perfil")
                .accessibilityIdentifier("stamp.editor.create")
            }
            if !store.isPersonalSelected {
            Button {
                FotomarcoHaptics.play(.editor)
                var profile = store.selected
                if let organizationID { profile.id = organizationID }
                locationProfile = profile
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "location.circle.fill").foregroundStyle(.yellow)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ativação por localização").font(.subheadline.weight(.semibold))
                        Text(originalStore.profiles.contains(where: { $0.id == store.selectedID }) ? "Escolha os locais e raios deste perfil" : "Salve o perfil para configurar locais")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                }.padding(.horizontal, 14).frame(minHeight: 54).contentShape(Rectangle())
                    .modifier(GalleryControlSurface(rounded: true))
            }
            .buttonStyle(.plain)
            .disabled(!originalStore.profiles.contains(where: { $0.id == store.selectedID }))
            .accessibilityHint("Salve o perfil antes de configurar os locais.")
            Picker("Modelo", selection: Binding(
                get: { layout.wrappedValue.template },
                set: { value in
                    FotomarcoHaptics.play(.editor)
                    var next = layout.wrappedValue; next.selectTemplate(value); layout.wrappedValue = next
                    editingElement = value == .original ? .map : .information
                }
            )) {
                Text("Atual").tag(StampLayout.Template.original)
                Text("Relatório de trabalho").tag(StampLayout.Template.workReport)
                Text("Planilha").tag(StampLayout.Template.spreadsheet)
                Text("Localização e clima").tag(StampLayout.Template.locationWeather)
                Text("Hora e localização").tag(StampLayout.Template.timeLocation)
                Text("Personalizado").tag(StampLayout.Template.custom)
                Text("Mapa").tag(StampLayout.Template.map)
                Text("Mapa grande").tag(StampLayout.Template.largeMap)
                Text("Registro de visita").tag(StampLayout.Template.visit)
                Text("Entrega").tag(StampLayout.Template.delivery)
                Text("Limpo").tag(StampLayout.Template.clean)
                Text("Registrar entrada").tag(StampLayout.Template.checkIn)
                Text("Patrulha").tag(StampLayout.Template.patrol)
                Text("Concluído").tag(StampLayout.Template.completed)
                Text("Prova de entrega").tag(StampLayout.Template.deliveryProof)
                Text("Inspeção").tag(StampLayout.Template.inspection)
                Text("Retrato").tag(StampLayout.Template.portrait)
                Text("Shopee").tag(StampLayout.Template.shopee)
                Text("Construção").tag(StampLayout.Template.construction)
            }
            StampLayoutPreview(layout: layout, selectedElement: editingElement, logo: previewLogo, extraLogos: previewExtraLogos)
                .aspectRatio(3.0 / 4.0, contentMode: .fit)
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .frame(maxWidth: .infinity)
                .accessibilityLabel("Pré-visualização do carimbo")
            if layout.wrappedValue.template == .original {
            HStack(spacing: 4) {
                ForEach([Element.map, .information, .logo, .locationQR], id: \.self) { element in
                    elementButton(element)
                }
            }
            elementEditor.padding(10).modifier(GalleryControlSurface(interactive: false))
            } else {
                let template = layout.wrappedValue.template
                HStack(spacing: 4) {
                    if template.usesMap { elementButton(.map) }
                    elementButton(.information)
                    if template.usesLogo { elementButton(.logo) }
                    elementButton(.locationQR)
                }
                VStack(alignment: .leading, spacing: 8) {
                    if editingElement == .map {
                        cornerControl(individualPosition(\.map, element: .map), element: .map)
                    } else if editingElement == .information {
                        Toggle("Mostrar informações", isOn: flag(\.showsInformation)).toggleStyle(DirectionalSwitchStyle())
                        cornerControl(individualPosition(\.information, element: .information), element: .information)
                    } else if editingElement == .logo {
                        Toggle("Mostrar logotipo", isOn: flag(\.showsLogo)).toggleStyle(DirectionalSwitchStyle())
                        cornerControl(individualPosition(\.logo, element: .logo), element: .logo)
                    }
                    if editingElement == .locationQR {
                        Toggle("Mostrar QR Code da localização", isOn: flag(\.showsLocationQR)).toggleStyle(DirectionalSwitchStyle())
                        Text("O código abre a localização da foto no Google Maps. Sem localização válida, ele não aparece.")
                            .font(.caption).foregroundStyle(.secondary)
                        cornerControl(layout.locationQR, element: .locationQR)
                    }
                    if template.usesLogo && (editingElement == .combined || editingElement == .logo) {
                        ForEach(0..<(layout.wrappedValue.template == .construction ? 3 : 1), id: \.self) { slot in
                            Menu(layout.wrappedValue.template == .portrait ? "Escolher retrato" : "Escolher logotipo \(slot + 1)") {
                                Button { FotomarcoHaptics.play(.editor); logoSlot = slot; showPhotoPicker = true } label: { Label("Fotos", systemImage: "photo") }
                                Button { FotomarcoHaptics.play(.editor); logoSlot = slot; importLogo = true } label: { Label("Arquivos", systemImage: "folder") }
                            }.disabled(logoLoading)
                        }
                    }
                    if template.usesMap && (editingElement == .combined || editingElement == .map) {
                        Picker("Visualização do mapa", selection: Binding(
                            get: { layout.wrappedValue.mapStyle },
                            set: { value in
                                FotomarcoHaptics.play(.editor)
                                var next = layout.wrappedValue; next.mapStyle = value; layout.wrappedValue = next
                            }
                        )) {
                            Text("Mapa").tag(StampLayout.MapAppearance.map)
                            Text("Satélite").tag(StampLayout.MapAppearance.satellite)
                            Text("Híbrido").tag(StampLayout.MapAppearance.hybrid)
                        }.pickerStyle(.segmented)
                        Toggle("Mostrar mapa", isOn: flag(\.showsMap)).toggleStyle(DirectionalSwitchStyle())
                    }
                    if editingElement == .combined || editingElement == .information {
                    if template.fields.isEmpty {
                        Text("Este modelo usa as informações da captura automaticamente.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(template.fields, id: \.self) { field in
                        TextField(field, text: Binding(
                            get: { layout.wrappedValue.templateValue(field) },
                            set: { value in var next = layout.wrappedValue; next.setTemplateValue(value, for: field); layout.wrappedValue = next }
                        )).textFieldStyle(.roundedBorder)
                        if !StampRenderer.customFieldFits(layout.wrappedValue.templateValue(field), field: field, template: layout.wrappedValue.template) {
                            Text("O texto é maior que o espaço deste modelo e será abreviado na imagem. Encurte-o para exibi-lo inteiro.")
                                .font(.caption).foregroundStyle(.yellow)
                        }
                    }
                    }
                }.padding(10).modifier(GalleryControlSurface(interactive: false))
            }
            }
        }.padding(.horizontal, 12).padding(.vertical, 6)
    }

    private var editorWithImporters: some View {
        ScrollView {
            editorContent
        }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("stamp.editor.scroll")
        .onChange(of: store.selectedID) { _, _ in
            let template = layout.wrappedValue.template
            if template == .original && editingElement == .combined { editingElement = .map }
            if template != .original, (editingElement == .map && !template.usesMap) ||
                (editingElement == .logo && !template.usesLogo) { editingElement = .information }
        }
        .task(id: ([store.selected.effectiveLogoName] + store.selected.additionalLogoNames).joined(separator: "|")) {
            let name = store.selected.effectiveLogoName
            let extraNames = store.selected.additionalLogoNames
            let images = await Task.detached(priority: .utility) { (ProfileLogoStore.load(name), extraNames.map { ProfileLogoStore.load($0) }) }.value
            guard !Task.isCancelled else { return }
            previewLogo = images.0
            previewExtraLogos = images.1
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $selectedLogo, matching: .images)
        .fileImporter(isPresented: $importLogo, allowedContentTypes: [.image]) { result in
            guard let url = try? result.get() else { return }
            let profileID = store.selectedID
            let template = store.selected.layout.template
            let slot = logoSlot
            logoLoading = true
            Task {
                defer { logoLoading = false }
                do {
                    let name = try await Task.detached(priority: .utility) {
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        let file = try FileHandle(forReadingFrom: url)
                        defer { try? file.close() }
                        return try ProfileLogoStore.save(file.read(upToCount: 20_000_001) ?? Data())
                    }.value
                    store.setLogo(name, for: profileID, template: template, slot: slot)
                } catch {
                    importMessage = "Não foi possível importar o logotipo."
                }
            }
        }
        .onChange(of: selectedLogo) { _, item in
            guard let item else { return }
            let profileID = store.selectedID
            let template = store.selected.layout.template
            let slot = logoSlot
            logoLoading = true
            Task {
                defer { logoLoading = false; selectedLogo = nil }
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else { throw ProfileLogoStore.LogoError.invalid }
                    let name = try await Task.detached(priority: .utility) { try ProfileLogoStore.save(data) }.value
                    store.setLogo(name, for: profileID, template: template, slot: slot)
                } catch {
                    importMessage = "Não foi possível importar o logotipo."
                }
            }
        }
    }

    // The header is a real layout row, not a translucent navigation overlay.
    // Its height is reserved even when the sheet is dragged down to the medium detent.
    private var editorWithToolbar: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: PhotomarkControlMetrics.headerSpacing) {
                    editorBackButton
                    Spacer(minLength: 0)
                    editorTitle.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    editorSaveButton
                }
                VStack(spacing: 4) {
                    editorTitle
                    HStack(spacing: PhotomarkControlMetrics.headerSpacing) {
                        editorBackButton
                        Spacer(minLength: 0)
                        editorSaveButton
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 6)

            editorWithImporters
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private var editorTitle: some View {
        Text("Carimbos")
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
    }

    private var editorBackButton: some View {
        editorHeaderButton("Voltar", identifier: "stamp.editor.back") {
            FotomarcoHaptics.play(.editor)
            dismiss()
        }
    }

    private var editorSaveButton: some View {
        editorHeaderButton("Salvar", identifier: "stamp.editor.save") {
            FotomarcoHaptics.play(.editor)
            if let externalSave {
                guard !store.isPersonalSelected, !externalSaving else { return }
                let profile = store.selected
                externalSaving = true
                Task {
                    defer { externalSaving = false }
                    do { try await externalSave(profile); dismiss() }
                    catch { externalSaveError = "Não foi possível salvar o carimbo da organização. Confira o acesso e tente novamente." }
                }
                return
            }
            if !originalStore.isOrganizationSelected && originalStore.selectedID != store.selectedID {
                let collisions = Set(originalStore.profiles.map(\.id)).intersection(originalStore.organizationProfiles.map(\.id))
                ProfileLocationRules.shared.manualSelection(preservingUnscopedIn: collisions)
            }
            originalStore.applyDraft(store)
            dismiss()
        }
    }

    private func editorHeaderButton(_ title: String, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(PhotomarkControlMetrics.headerActionFont)
                .padding(.horizontal, 14)
                .frame(minWidth: 48, minHeight: 48)
                .fixedSize(horizontal: true, vertical: false)
                .modifier(GalleryControlSurface(rounded: true))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(logoLoading || externalSaving)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityIdentifier(identifier)
    }

    var body: some View {
        editorWithToolbar
        .sheet(item: $locationProfile) { profile in
            let realStore = organizationLocationStore ?? originalStore
            let reference = StampProfilesStore.Reference(id: profile.id, scope: organizationID == nil ? .local : .organization)
            let choices = realStore.scopedProfiles.filter { $0.reference != reference } + [.init(reference: reference, profile: profile)]
            NavigationStack {
                ProfileLocationSettingsView(profile: profile, choices: choices, scope: reference.scope, currentLocation: nil, rules: .shared,
                    canSave: {
                        guard let owner = organizationUserID else { return organizationID == nil }
                        return BusinessIdentity.shared.userID == owner && BusinessIdentity.shared.emailVerified && realStore.organizationIdentityUserID == owner
                    })
            }
        }
        .alert("Carimbo da organização", isPresented: Binding(get: { externalSaveError != nil }, set: { if !$0 { externalSaveError = nil } })) {
            Button("OK") { externalSaveError = nil }
        } message: { Text(externalSaveError ?? "") }
        .alert("Photomark", isPresented: importAlertPresented) {
            Button("OK", role: .cancel) { FotomarcoHaptics.play(.editor); importMessage = nil }
        } message: { Text(importMessage ?? "") }
        .onChange(of: layout.wrappedValue.mode) { _, mode in if mode == .separate && editingElement == .combined { editingElement = .map } }
        .sheet(isPresented: $namingNewProfile) {
            StampProfileNamingSheet { name in store.create(named: name) }
                .presentationDetents([.medium])
        }
        .alert("Renomear perfil", isPresented: $renameProfile) {
            TextField("Nome", text: $draftName)
            Button("Salvar") { FotomarcoHaptics.play(.editor); store.rename(draftName) }
            Button("Cancelar", role: .cancel) { FotomarcoHaptics.play(.editor) }
        }
        .alert("Observação na foto", isPresented: $editNote) {
            TextField("Observação", text: $draftNote)
            Button("Salvar") { FotomarcoHaptics.play(.editor); store.setNote(draftNote) }
            Button("Cancelar", role: .cancel) { FotomarcoHaptics.play(.editor) }
        }
        .alert("Limite de perfis atingido", isPresented: $showLimit) {
            Button("OK", role: .cancel) { FotomarcoHaptics.play(.editor) }
        } message: { Text("Você pode criar até cinco perfis de carimbo.") }
        .confirmationDialog("Qual perfil deve abrir com o aplicativo?", isPresented: $chooseStartup, titleVisibility: .visible) {
            Button("Usar o último perfil") { FotomarcoHaptics.play(.editor); store.setStartup("last") }
            ForEach(store.profiles) { item in
                Button("Sempre abrir com \(item.name.isEmpty ? "Sem nome" : item.name)") {
                    FotomarcoHaptics.play(.editor)
                    store.setStartup(item.id.uuidString)
                }
            }
        } message: { Text("Você poderá alterar essa escolha nas configurações.") }
        .confirmationDialog("Apagar este perfil?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Apagar perfil", role: .destructive) { FotomarcoHaptics.play(.editor); store.removeSelected() }
            Button("Cancelar", role: .cancel) { FotomarcoHaptics.play(.editor) }
        } message: { Text("As fotos existentes não serão alteradas.") }
    }

    @ViewBuilder private var elementEditor: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(editingElement.rawValue).font(.subheadline.bold())
                Spacer()
                switch editingElement {
                case .combined:
                    Menu("Posição") {
                        Picker("Vertical", selection: layout.position) { Text("Em cima").tag("top"); Text("Embaixo").tag("bottom") }
                        Picker("Largura e posição", selection: layout.horizontal) { Text("Largura total").tag("auto"); Text("Esquerda").tag("left"); Text("Direita").tag("right") }
                    }
                case .map:
                    Menu(layout.wrappedValue.mapStyle == .map ? "Mapa" : layout.wrappedValue.mapStyle == .satellite ? "Satélite" : "Híbrido") {
                        Picker("Visualização", selection: layout.mapStyle) { Text("Mapa").tag(StampLayout.MapAppearance.map); Text("Satélite").tag(StampLayout.MapAppearance.satellite); Text("Híbrido").tag(StampLayout.MapAppearance.hybrid) }
                    }
                    Toggle("Mostrar mapa", isOn: flag(\.showsMap)).labelsHidden()
                        .toggleStyle(DirectionalSwitchStyle(showsLabel: false))
                case .information:
                    Menu("Opções") {
                        Picker("Fonte", selection: layout.fontStyle) { Text("Sistema").tag("system"); Text("Serifada").tag("serif"); Text("Monoespaçada").tag("mono") }
                        Picker("Alinhamento", selection: layout.textAlignment) { Text("Automático").tag("auto"); Text("Esquerda").tag("left"); Text("Centro").tag("center"); Text("Direita").tag("right") }
                        Picker("Data e hora", selection: layout.dateFormat) { Text("Numérica").tag("numeric"); Text("Por extenso").tag("long") }
                        Toggle("Texto compacto", isOn: flag(\.compact))
                        Toggle("Incluir endereço", isOn: flag(\.showsAddress))
                        Toggle("Incluir previsão do tempo", isOn: flag(\.showsForecast))
                        Button("Observação") { FotomarcoHaptics.play(.editor); draftNote = store.selected.note; editNote = true }
                    }
                    Toggle("Mostrar informações", isOn: flag(\.showsInformation)).labelsHidden()
                        .toggleStyle(DirectionalSwitchStyle(showsLabel: false))
                case .logo:
                    Menu("Escolher") {
                        Button { FotomarcoHaptics.play(.editor); logoSlot = 0; showPhotoPicker = true } label: { Label("Fotos", systemImage: "photo") }
                        Button { FotomarcoHaptics.play(.editor); logoSlot = 0; importLogo = true } label: { Label("Arquivos", systemImage: "folder") }
                    }.disabled(logoLoading)
                    Toggle("Mostrar logotipo", isOn: flag(\.showsLogo)).labelsHidden()
                        .toggleStyle(DirectionalSwitchStyle(showsLabel: false))
                case .locationQR:
                    Toggle("Mostrar QR Code da localização", isOn: flag(\.showsLocationQR)).labelsHidden()
                        .toggleStyle(DirectionalSwitchStyle(showsLabel: false))
                }
            }
            if layout.wrappedValue.mode == .combined && editingElement != .locationQR {
                Text("Ao alterar uma posição, os elementos passam a ser posicionados individualmente e a aparência pode mudar.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            switch editingElement {
            case .map: cornerControl(individualPosition(\.map, element: .map), element: .map)
            case .information: cornerControl(individualPosition(\.information, element: .information), element: .information)
            case .logo: cornerControl(individualPosition(\.logo, element: .logo), element: .logo)
            case .locationQR: cornerControl(individualPosition(\.locationQR, element: .locationQR), element: .locationQR)
            case .combined: EmptyView()
            }
            switch editingElement {
            case .combined: sizeControl("Tamanho do carimbo", value: layout.combinedSize)
            case .map: sizeControl("Tamanho do mapa", value: layout.mapSize)
            case .information: sizeControl("Tamanho das informações", value: layout.informationSize)
            case .logo: sizeControl("Tamanho do logotipo", value: layout.logoSize)
            case .locationQR: sizeControl("Tamanho do QR Code", value: layout.locationQRSize)
            }
        }
    }
}

enum StampEditorPreviewRenderer {
    static let size = CGSize(width: 600, height: 800)
    static let address = "Central Park · Nova York"

    static func snapshot(layout: StampLayout, logo: UIImage?, extraLogos: [UIImage?], date: Date) -> StampSnapshot {
        let location = CLLocation(coordinate: CLLocationCoordinate2D(latitude: 40.7812, longitude: -73.9665),
                                  altitude: 0, horizontalAccuracy: 10, verticalAccuracy: -1, timestamp: date)
        return StampSnapshot(capturedAt: date, gpsEnabled: true, mapEnabled: layout.showsMap, addressEnabled: layout.showsAddress,
            logo: logo, extraLogos: extraLogos, compact: layout.compact, position: layout.position,
            horizontal: layout.horizontal, longDate: layout.dateFormat == "long", fontStyle: layout.fontStyle,
            mapScale: layout.mapScale, location: location, heading: nil, layout: layout)
    }

    static func overlay(snapshot: StampSnapshot, map: UIImage?) -> UIImage? {
        StampRenderer.overlay(size: size, snapshot: snapshot, map: map, address: address)
    }
}

private struct StampLayoutPreview: View {
    @Binding var layout: StampLayout
    let selectedElement: StampLayoutEditor.Element
    let logo: UIImage?
    let extraLogos: [UIImage?]

    private func highlight(_ element: StampLayoutEditor.Element) -> some View {
        RoundedRectangle(cornerRadius: 5)
            .strokeBorder(.white.opacity(selectedElement == element ? 0.9 : 0), lineWidth: 1.5)
            .shadow(color: .black.opacity(selectedElement == element ? 0.8 : 0), radius: 4)
            .allowsHitTesting(false)
    }

    private func rect(_ keyPath: WritableKeyPath<StampLayout, StampPoint>, in size: CGSize, element: CGSize) -> CGRect {
        StampRenderer.positionedRect(size: size, element: element, centre: layout[keyPath: keyPath],
                                     margin: min(size.width, size.height) * 0.025)
    }
    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            ZStack {
                Image("StampPreview").resizable().scaledToFill()
                    .frame(width: size.width, height: size.height).clipped()
                let sample = StampEditorPreviewRenderer.snapshot(layout: layout, logo: logo, extraLogos: extraLogos, date: Date())
                let map = layout.showsMap ? UIImage(named: layout.mapStyle == .map ? "StampSampleMap" : "StampSampleAerial") : nil
                if let overlay = StampEditorPreviewRenderer.overlay(snapshot: sample, map: map) {
                    Image(uiImage: overlay).resizable().frame(width: size.width, height: size.height)
                }
                // Selection outlines remain separate from the rendered image and do not affect exported pixels.
                if !layout.template.hasFixedRenderer && layout.mode == .combined {
                    HStack(alignment: .top, spacing: 8) {
                        if layout.showsMap {
                            previewMap.opacity(0).frame(width: min(size.width * 0.4, size.width * previewMapFraction * layout.mapSize * layout.combinedSize),
                                             height: min(size.width * 0.4, size.width * previewMapFraction * layout.mapSize * layout.combinedSize))
                                .overlay { highlight(.map) }
                        }
                        if layout.showsInformation { previewText.opacity(0).overlay { highlight(.information) } }
                        Spacer(minLength: 0)
                        if layout.showsLogo {
                            previewLogo.opacity(0)
                                .frame(width: min(size.width * 0.35, size.width * 0.15 * layout.logoSize * layout.combinedSize))
                                .overlay { highlight(.logo) }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: layout.horizontal == "auto" ? .infinity : size.width * 0.75, alignment: .leading)
                    .background(.clear, in: RoundedRectangle(cornerRadius: 10))
                    .overlay { highlight(.combined) }
                    .padding(10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: combinedAlignment)
                } else if !layout.template.hasFixedRenderer {
                    if layout.showsMap {
                        let margin = min(size.width, size.height) * 0.025
                        let space = StampRenderer.availableSize(size: size, anchor: layout.map, margin: margin)
                        let side = min(space.width, space.height, size.width * 0.5, size.width * previewMapFraction * layout.mapSize)
                        let box = rect(\.map, in: size, element: CGSize(width: side, height: side))
                        previewMap.opacity(0).frame(width: box.width, height: box.height)
                            .overlay { highlight(.map) }
                            .position(x: box.midX, y: box.midY)
                    }
                    if layout.showsInformation {
                        let margin = min(size.width, size.height) * 0.025
                        let space = StampRenderer.availableSize(size: size, anchor: layout.information, margin: margin)
                        let width = min(space.width, size.width * 0.60 * max(1, layout.informationSize))
                        let paragraph = NSMutableParagraphStyle()
                        let measured = StampRenderer.fitText(previewString as NSString, width: width, maxHeight: space.height,
                            initialSize: 10 * layout.informationSize, style: layout.fontStyle, paragraph: paragraph)
                        let box = rect(\.information, in: size, element: CGSize(width: width, height: measured?.height ?? 0))
                        previewText(size: measured?.font.pointSize).opacity(0).frame(width: box.width, height: box.height, alignment: layout.information.x >= 0.5 ? .topTrailing : .topLeading)
                            .overlay { highlight(.information) }
                            .position(x: box.midX, y: box.midY)
                    }
                    if layout.showsLogo {
                        let space = StampRenderer.availableSize(size: size, anchor: layout.logo, margin: min(size.width, size.height) * 0.025)
                        let side = min(space.width, space.height, size.width * 0.35, size.width * 0.15 * layout.logoSize)
                        let box = rect(\.logo, in: size, element: CGSize(width: side, height: side))
                        previewLogo.opacity(0).frame(width: box.width, height: box.height)
                            .overlay { highlight(.logo) }
                            .position(x: box.midX, y: box.midY)
                    }
                }
                if !layout.template.hasFixedRenderer && layout.showsLocationQR,
                   let image = StampLocationQR.image(for: CLLocationCoordinate2D(latitude: 40.7812, longitude: -73.9665)) {
                    let box = StampLocationQR.rect(in: size, layout: layout)
                    Image(uiImage: image).interpolation(.none).resizable().opacity(0)
                        .frame(width: box.width, height: box.height)
                        .overlay { highlight(.locationQR) }
                        .position(x: box.midX, y: box.midY)
                }
            }.allowsHitTesting(false)
        }
    }

    private var previewMapFraction: CGFloat {
        layout.mapScale == "small" ? 0.14 : layout.mapScale == "large" ? 0.27 : 0.20
    }

    private var combinedAlignment: Alignment {
        switch (layout.position, layout.horizontal) {
        case ("top", "left"): return .topLeading
        case ("top", "right"): return .topTrailing
        case ("top", _): return .top
        case (_, "left"): return .bottomLeading
        case (_, "right"): return .bottomTrailing
        default: return .bottom
        }
    }

    private var previewMap: some View {
        Image(layout.mapStyle == .map ? "StampSampleMap" : "StampSampleAerial")
            .resizable().scaledToFit()
            .overlay {
                Circle().fill(.blue).frame(width: 9, height: 9)
                    .overlay { Circle().strokeBorder(.white, lineWidth: 1.5) }
            }
            .accessibilityLabel(layout.mapStyle == .map ? "Mapa de exemplo" : "Imagem aérea de exemplo")
    }

    private var previewLogo: some View {
        Image(systemName: "building.2.crop.circle.fill").resizable().scaledToFit()
            .foregroundStyle(.white).shadow(radius: 3)
            .accessibilityLabel("Logotipo de exemplo")
    }
    private var textAlignment: TextAlignment {
        switch layout.textAlignment {
        case "left": return .leading
        case "center": return .center
        case "right": return .trailing
        default: return layout.information.x >= 0.5 ? .trailing : .leading
        }
    }

    private var previewString: String {
        (layout.showsAddress ? "Central Park · Nova York\n" : "") +
             "Lat: 40,7812  Lon: -73,9665\n" +
             (layout.dateFormat == "long" ? "17 de novembro de 2026, 08:50" : "17/11/2026 08:50")
    }

    private var previewText: some View { previewText(size: nil) }

    private func previewText(size: CGFloat?) -> some View {
        Text(previewString)
            .font(.system(size: size ?? 10 * layout.informationSize * (layout.mode == .combined ? layout.combinedSize : 1), weight: .medium))
            .fontDesign(layout.fontStyle == "mono" ? .monospaced : layout.fontStyle == "serif" ? .serif : .default)
            .foregroundStyle(.white)
            .multilineTextAlignment(textAlignment)
            .shadow(color: .black, radius: 2)
    }
}


private struct StampProfileNamingSheet: View {
    let create: (String) -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var fieldFocused: Bool
    @State private var name = ""
    @State private var message: String?
    @State private var attempts = 0

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 10) {
                Text("Escreva o nome do perfil").font(.title2.weight(.semibold))
                TextField("Nome do perfil", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .focused($fieldFocused)
                    .submitLabel(.done)
                    .onSubmit(submit)
                    .overlay {
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(message == nil ? Color.clear : Color.red, lineWidth: 1.5)
                            .allowsHitTesting(false)
                    }
                    .modifier(NameFieldShake(phase: reduceMotion ? 0 : Double(attempts)))
                    .accessibilityLabel("Nome do perfil")
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.red)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                Spacer(minLength: 0)
            }
            .padding(24)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Criar", action: submit)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .onAppear { fieldFocused = true }
        .onChange(of: name) { _, _ in message = nil }
        .sensoryFeedback(.error, trigger: attempts)
    }

    private func submit() {
        if StampProfilesStore.isReservedPersonalName(name) {
            message = "Padrão é um perfil reservado, sem carimbo."
            fieldFocused = true
            withAnimation(reduceMotion ? nil : .linear(duration: 0.32)) { attempts += 1 }
            UIAccessibility.post(notification: .announcement, argument: message)
            return
        }
        guard StampProfilesStore.requestedStampName(name) != nil else { return }
        if create(name) { dismiss() }
    }
}

private struct NameFieldShake: GeometryEffect {
    var phase: Double
    var animatableData: Double {
        get { phase }
        set { phase = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: CGFloat(sin(phase * 6 * Double.pi)) * 7, y: 0))
    }
}


#if DEBUG
/// Exercises the real editor and both camera detents without using any real profile data.
private struct StampEditorFixtureSheet: ViewModifier {
    let store: StampProfilesStore
    @Binding var presented: Bool
    @Binding var detent: PresentationDetent

    func body(content: Content) -> some View {
        content.sheet(isPresented: $presented) {
            NavigationStack { StampLayoutEditor(store: store, initialElement: .locationQR) }
                .presentationDetents([.medium, .large], selection: $detent)
                .presentationDragIndicator(.visible)
        }
    }
}

struct StampEditorLayoutFixture: View {
    @StateObject private var store: StampProfilesStore
    @State private var presented = false
    @State private var detent: PresentationDetent = .large

    init() {
        let defaults = UserDefaults(suiteName: "photomark.stamp-editor-layout-fixture.\(UUID().uuidString)")!
        let store = StampProfilesStore(defaults: defaults)
        _ = store.create(named: "Equipe de fiscalização e qualidade do Complexo Social")
        var layout = store.selected.layout
        layout.mode = .separate
        layout.showsLocationQR = true
        store.setLayout(layout)
        _store = StateObject(wrappedValue: store)
    }

    var body: some View {
        VStack {
            Button("Carimbos médio") { detent = .medium; presented = true }
            Button("Carimbos grande") { detent = .large; presented = true }
        }
        .modifier(StampEditorFixtureSheet(store: store, presented: $presented, detent: $detent))
    }
}
#endif
