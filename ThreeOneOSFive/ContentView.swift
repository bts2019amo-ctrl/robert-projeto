import SwiftUI
import UIKit
import AVFoundation


struct ContentView: View {
    let selectedGame: SelectedGame
    let onBackToGameSelection: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var appState: AppState
    @State private var showSettings = false
    @State private var isMenuExpanded = false
    @StateObject private var patchStore = PatchProjectStore.shared
    @StateObject private var onlineCatalog = PatchCatalogStore.shared
    @State private var patchOperationBusy = false
    @State private var pairingRecoveryBusy = false
    @State private var fileAccessMessage: String?
    @State private var fileAccessChecking = false
    @State private var resetInProgress = false
    @State private var patchMessage = "PRONTO — TOQUE EM UM PATCH"
    @State private var activationFailureDetails = ""
    @State private var showActivationFailureAlert = false
    @State private var selectedGameTab: GameTab = .cache
    @State private var activePatchID: UUID?
    @State private var selectionTapLocked = false
    @State private var appliedPatchIDs: Set<UUID> = []
    @State private var patchStateSyncRevision: UInt64 = 0
    @State private var optimisticPatchStates: [UUID: Bool] = [:]
    @State private var showManualRestorePrompt = false
    @State private var selectedMainPage = 0
    @State private var selectedPatchDetails: PatchDetailsData?

    enum GameTab: String, CaseIterable {
        case cache = "CACHE"
        case avatar = "AVATAR"
        case skin = "SKIN"
        case external = "EXTERNAL"
        case hologram = "HOLOGRAM"

        var category: PatchCatalog.Category {
            switch self {
            case .cache: return .cache
            case .avatar: return .avatar
            case .skin: return .skin
            case .external: return .external
            case .hologram: return .hologram
            }
        }

        var icon: String {
            switch self {
            case .cache: return "internaldrive.fill"
            case .avatar: return "person.crop.circle.fill"
            case .skin: return "tshirt.fill"
            case .external: return "square.and.arrow.up"
            case .hologram: return "wand.and.stars"
            }
        }

        var displayTitle: String {
            switch self {
            case .cache: return "Cachê"
            case .avatar: return "Avatar"
            case .skin: return "Skin"
            case .external: return "External"
            case .hologram: return "Holograma"
            }
        }

        var gradientColors: [Color] {
            switch self {
            case .cache: return [AppTheme.secondaryAccent, AppTheme.accent]
            case .avatar: return [AppTheme.rgbRed, AppTheme.accent]
            case .skin: return [AppTheme.secondaryAccent, AppTheme.cyberBlue]
            case .external: return [AppTheme.rgbRed, AppTheme.accent]
            case .hologram: return [AppTheme.secondaryAccent, AppTheme.cyberBlue]
            }
        }
    }

    var filteredLocalItems: [PatchLibraryItem] {
            patchStore.items.filter { item in
            matchesSelectedGame(item) && matchesSelectedCategory(item)
        }
    }

    private var visibleGameTabs: [GameTab] {
        GameTab.allCases.filter { onlineCatalog.enabledFeatures.contains($0.category) }
    }

    private func selectValidGameTab() {
        guard !visibleGameTabs.contains(selectedGameTab), let first = visibleGameTabs.first else { return }
        selectedGameTab = first
        selectedMainPage = first == .hologram ? 1 : 0
    }

    private var visibleRemoteItems: [FilzaLicense.CatalogItem] {
        onlineCatalog.items.filter { remote in
            guard matchesSelectedGame(remote) else { return false }
            guard PatchCatalog.Category(remoteFeature: remote.cat) == selectedGameTab.category else { return false }
            return true
        }
    }

    private var localOnlyItems: [PatchLibraryItem] {
        filteredLocalItems.filter { item in
            !onlineCatalog.items.contains { $0.localFilename == item.packageURL.lastPathComponent }
        }
    }

    private func matchesSelectedCategory(_ item: PatchLibraryItem) -> Bool {
        let filename = item.packageURL.lastPathComponent

        if let remote = onlineCatalog.items.first(where: {
            $0.localFilename == filename
        }) {
            return PatchCatalog.Category(remoteFeature: remote.cat) == selectedGameTab.category
        }

        if let directEntry = PatchCatalog.entry(forBundledFile: filename) {
            return directEntry.category == selectedGameTab.category
        }

        return false
    }

    private func matchesSelectedGame(_ remote: FilzaLicense.CatalogItem) -> Bool {
        (remote.game ?? SelectedGame.ffNormal.rawValue) == selectedGame.rawValue
    }

    private func matchesSelectedGame(_ item: PatchLibraryItem) -> Bool {
        let filename = item.packageURL.lastPathComponent
        guard let remote = onlineCatalog.items.first(where: { $0.localFilename == filename }) else {
            return selectedGame == .ffNormal
        }
        return matchesSelectedGame(remote)
    }

    private let persistedPatchIDsKey = "com.hyperregedit.appliedPatchIDs"

    private func restorePersistedPatchIDs() {
        patchStateSyncRevision &+= 1
        let revision = patchStateSyncRevision
        DispatchQueue.global(qos: .utility).async {
            let receiptIDs = Set(DevicePatchService.pendingReceipts().map(\.projectID))
            var pending = receiptIDs
            for item in PatchProjectLibrary.load() where receiptIDs.contains(item.id) {
                pending.insert(item.uniqueID)
            }
            DispatchQueue.main.async {
                guard revision == self.patchStateSyncRevision, !self.patchOperationBusy else { return }
                self.appliedPatchIDs = pending
                self.persistAppliedPatchIDs()
                self.onlineCatalog.syncEnabledStates()
            }
        }
    }

    private func persistAppliedPatchIDs() {
        UserDefaults.standard.set(appliedPatchIDs.map(\.uuidString), forKey: persistedPatchIDsKey)
    }

    private var selectedBottomTab: Int? {
        selectedMainPage == 3 ? nil : selectedMainPage
    }

    private var catalogStatusText: String {
        guard !onlineCatalog.items.isEmpty else {
            if onlineCatalog.isRefreshing { return "CONECTANDO" }
            return onlineCatalog.downloadError == nil ? "AGUARDANDO" : "OFFLINE"
        }
        return "\(onlineCatalog.items.count) PATCHES"
    }

    private var catalogStatusColor: Color {
        onlineCatalog.items.isEmpty && onlineCatalog.downloadError != nil ? .orange : AppTheme.secondaryAccent
    }

    private func canSelectBottomTab(_ index: Int) -> Bool {
        guard !visibleGameTabs.isEmpty else { return index != 1 }
        switch index {
        case 0: return visibleGameTabs.contains { $0 != .hologram }
        case 1: return visibleGameTabs.contains(.hologram)
        default: return true
        }
    }

    private func selectBottomTab(_ index: Int) {
        guard !selectionTapLocked, canSelectBottomTab(index) else { return }
        withAnimation(.easeInOut(duration: 0.22)) {
            switch index {
            case 0:
                if selectedGameTab == .hologram {
                    guard let firstPatchTab = visibleGameTabs.first(where: { $0 != .hologram }) else { return }
                    selectedGameTab = firstPatchTab
                }
                selectedMainPage = 0
            case 1:
                selectedGameTab = .hologram
                selectedMainPage = 1
            default:
                selectedMainPage = 2
            }
        }
    }

    private var referenceTopBar: some View {
        HStack(spacing: 10) {
            FilzaBrandMark(size: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text("PROXY EXTERNAL")
                    .font(.system(size: 13, weight: .black, design: .rounded))
                    .tracking(0.8)
                    .foregroundStyle(.white)
                Text(topBarSubtitle)
                    .font(.system(size: 8, weight: .black, design: .monospaced))
                    .tracking(0.65)
                    .foregroundStyle(AppTheme.secondaryAccent)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            HStack(spacing: 5) {
                StatusDot(color: catalogStatusColor, size: 6)
                Text(catalogStatusText)
                    .font(.system(size: 8, weight: .black, design: .monospaced))
                    .tracking(0.35)
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 29)
            .background(AppTheme.controlSurface, in: Capsule())
            .overlay(Capsule().stroke(catalogStatusColor.opacity(0.42), lineWidth: 0.8))

            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                    isMenuExpanded.toggle()
                }
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 13, weight: .black))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(AppTheme.referenceCard, in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.12), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Abrir navegação e configurações")
        }
        .padding(.horizontal, 15)
        .padding(.top, 8)
        .padding(.bottom, 9)
        .background(AppTheme.pageBackground)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.7) }
    }

    private var topBarSubtitle: String {
        switch selectedMainPage {
        case 1: return "HOLOGRAMAS · \(selectedGame.displayName)"
        case 2: return "BYPASS HORA"
        case 3: return "CENTRAL DE TUTORIAIS"
        default: return "PATCHES · \(selectedGame.displayName)"
        }
    }

    private var referenceBottomNavigation: some View {
        HStack(spacing: 5) {
            bottomNavigationItem(index: 0, title: "PATCHES", icon: "square.grid.2x2.fill")
            bottomNavigationItem(index: 1, title: "HOLOGRAMAS", icon: "wand.and.stars")
            bottomNavigationItem(index: 2, title: "BYPASS HORA", icon: "clock.arrow.circlepath")
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 5)
        .background(AppTheme.pageBackground.ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.10)).frame(height: 0.7) }
    }

    private func bottomNavigationItem(index: Int, title: String, icon: String) -> some View {
        let selected = selectedBottomTab == index
        let available = canSelectBottomTab(index)
        return Button { selectBottomTab(index) } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .black))
                Text(title)
                    .font(.system(size: 8, weight: .black, design: .monospaced))
                    .tracking(0.3)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            .foregroundStyle(selected ? .white : .white.opacity(available ? 0.54 : 0.28))
            .frame(maxWidth: .infinity, minHeight: 47)
            .padding(.horizontal, 4)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 13, style: .continuous).fill(AppTheme.rgbGradient)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .stroke(selected ? AppTheme.secondaryAccent.opacity(0.48) : Color.clear, lineWidth: 0.8)
            }
        }
        .buttonStyle(.plain)
        .disabled(!available)
        .accessibilityLabel(title)
    }

    private var dashboardPage: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(selectedGame.displayName)
                                .font(.system(size: 19, weight: .black, design: .rounded))
                                .foregroundStyle(.white)
                            Text("Jogo selecionado")
                                .font(.system(size: 10, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.52))
                        }
                        Spacer(minLength: 8)
                        Button(action: onBackToGameSelection) {
                            Label("Trocar jogo", systemImage: "arrow.left.circle.fill")
                                .font(.system(size: 12, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 40)
                                .background(AppTheme.rgbRed.opacity(0.22), in: Capsule())
                                .overlay(Capsule().stroke(AppTheme.rgbRed.opacity(0.76), lineWidth: 0.9))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Voltar à seleção de jogo")
                    }
                    categorySelector
                    if shouldShowPairingRecovery {
                        pairingRecoveryPanel
                    }
                    patchSection
                    if showManualRestorePrompt && !isPersistentCategory(selectedGameTab.category) {
                        manualRestorePrompt
                            .id("manualRestorePrompt")
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
            .overlay(alignment: .topTrailing) {
                if patchStore.isLoading {
                    ProgressView()
                        .tint(AppTheme.rgbRed)
                        .scaleEffect(0.82)
                        .padding(8)
                        .background(AppTheme.consoleBackground, in: Circle())
                        .overlay(Circle().stroke(AppTheme.rgbRed.opacity(0.78), lineWidth: 0.9))
                        .padding(.top, 7)
                        .padding(.trailing, 20)
                        .transition(.opacity)
                        .accessibilityLabel("Carregando patches")
                }
            }
            .animation(.easeOut(duration: 0.16), value: patchStore.isLoading)
            .onChange(of: showManualRestorePrompt) { isVisible in
                guard isVisible else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    withAnimation(.easeInOut(duration: 0.20)) {
                        proxy.scrollTo("manualRestorePrompt", anchor: .center)
                    }
                }
            }
        }
    }

    private var categorySelector: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(visibleGameTabs, id: \.self) { tab in
                    let selected = selectedGameTab == tab
                    Button {
                        guard !selectionTapLocked else { return }
                        withAnimation(.easeInOut(duration: 0.18)) {
                            selectedGameTab = tab
                            selectedMainPage = tab == .hologram ? 1 : 0
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 10, weight: .black))
                            Text(tab.displayTitle.uppercased())
                                .font(.system(size: 9, weight: .black, design: .monospaced))
                                .tracking(0.35)
                                .lineLimit(1)
                        }
                        .foregroundStyle(selected ? .white : .white.opacity(0.66))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .background {
                            Capsule().fill(AppTheme.referenceCard)
                            if selected {
                                Capsule().fill(AppTheme.rgbGradient)
                            }
                        }
                        .overlay(Capsule().stroke(selected ? AppTheme.secondaryAccent.opacity(0.58) : Color.white.opacity(0.08), lineWidth: 0.8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.vertical, 2)
        }
        .accessibilityLabel("Categorias de patches")
    }

    private var manualRestorePrompt: some View {
        HStack(alignment: .top, spacing: 12) {
            Capsule().fill(AppTheme.rgbRed).frame(width: 3, height: 76)
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 7) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(AppTheme.rgbRed)
                    Text("Restauração manual")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                }
                Text("Depois da injeção, use este botão para restaurar o original salvo no aparelho.")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(.white.opacity(0.62))
                    .fixedSize(horizontal: false, vertical: true)
                if isFreeFireGameTab {
                    Button { forceOriginalFileInSelectedGame() } label: {
                        Label(forceOriginalButtonTitle, systemImage: "arrow.down.doc.fill")
                            .font(.system(size: 12, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(AppTheme.rgbGradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .background(AppTheme.panelGradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(AppTheme.rgbRed.opacity(0.52), lineWidth: 0.9))
    }

    private var drawerHandle: some View {
        Button {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                isMenuExpanded = true
            }
        } label: {
            VStack(spacing: 8) {
                Capsule()
                    .fill(LinearGradient(colors: [AppTheme.secondaryAccent, AppTheme.rgbRed, AppTheme.accent], startPoint: .top, endPoint: .bottom))
                    .frame(width: 3, height: 38)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .black))
                    .foregroundStyle(AppTheme.secondaryAccent)
            }
            .frame(width: 27, height: 82)
            .background(Color.black.opacity(0.96), in: Capsule())
            .overlay(Capsule().stroke(AppTheme.rgbRed.opacity(0.82), lineWidth: 1))
            .shadow(color: AppTheme.rgbRed.opacity(0.34), radius: 9)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            DragGesture(minimumDistance: 8).onEnded { value in
                if value.translation.width > 18 {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                        isMenuExpanded = true
                    }
                }
            }
        )
        .accessibilityLabel("Puxe para abrir as categorias")
    }

    private var categoryDrawer: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("NAVEGAÇÃO")
                        .font(.system(size: 10, weight: .black, design: .monospaced))
                        .tracking(1.2)
                        .foregroundStyle(AppTheme.secondaryAccent)
                    Spacer()
                    Button {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                            isMenuExpanded = false
                        }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .black))
                            .foregroundStyle(.white.opacity(0.76))
                            .frame(width: 30, height: 30)
                            .background(Color.white.opacity(0.07), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Fechar menu")
                }
                .padding(.bottom, 4)

                ForEach(visibleGameTabs, id: \.self) { tab in
                    let selected = (selectedMainPage == 0 || selectedMainPage == 1) && selectedGameTab == tab
                    Button {
                        guard !selectionTapLocked else { return }
                        withAnimation(.easeInOut(duration: 0.18)) {
                            selectedGameTab = tab
                            selectedMainPage = tab == .hologram ? 1 : 0
                            isMenuExpanded = false
                        }
                    } label: {
                        HStack(spacing: 11) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 14, weight: .bold))
                                .frame(width: 22)
                            Text(tab.displayTitle)
                                .font(.system(size: 13, weight: selected ? .bold : .medium, design: .rounded))
                            Spacer(minLength: 0)
                            if selected {
                                Circle()
                                    .fill(AppTheme.secondaryAccent)
                                    .frame(width: 7, height: 7)
                                    .shadow(color: AppTheme.rgbRed.opacity(0.8), radius: 5)
                            }
                        }
                        .foregroundStyle(selected ? .white : .white.opacity(0.72))
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .padding(.horizontal, 12)
                        .background(selected ? AppTheme.rgbRed.opacity(0.17) : Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(selected ? AppTheme.rgbRed.opacity(0.74) : Color.white.opacity(0.07), lineWidth: 0.9))
                    }
                    .buttonStyle(.plain)
                }

                Rectangle()
                    .fill(AppTheme.rgbRed.opacity(0.38))
                    .frame(height: 1)
                    .padding(.vertical, 6)

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        selectedMainPage = 3
                        isMenuExpanded = false
                    }
                } label: {
                    Label("Tutoriais", systemImage: "play.rectangle.fill")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.84))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.horizontal, 12)
                        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        selectedMainPage = 2
                        isMenuExpanded = false
                    }
                } label: {
                    Label("Bypass Hora", systemImage: "bolt.fill")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.84))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.horizontal, 12)
                        .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { isMenuExpanded = false }
                    showSettings = true
                } label: {
                    HStack {
                        Text("Configurações")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.78))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 12)
                    .background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .buttonStyle(.plain)

                Text("TOQUE FORA OU DESLIZE PARA FECHAR")
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .tracking(0.7)
                    .foregroundStyle(.white.opacity(0.38))
                    .padding(.top, 8)
            }
            .padding(.horizontal, 15)
            .padding(.top, 18)
            .padding(.bottom, 18)
        }
        .background(AppTheme.pageBackground)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(LinearGradient(colors: [AppTheme.secondaryAccent, AppTheme.rgbRed, AppTheme.accent], startPoint: .top, endPoint: .bottom))
                .frame(width: 1.4)
        }
        .shadow(color: AppTheme.rgbRed.opacity(0.2), radius: 16, x: 7)
        .accessibilityLabel("Menu lateral de categorias")
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                ParticleFieldBackground()

                VStack(spacing: 0) {
                    referenceTopBar
                    Group {
                        if selectedMainPage == 0 || selectedMainPage == 1 {
                            dashboardPage
                                .transition(.opacity)
                        } else if selectedMainPage == 3 {
                            TutorialsView()
                                .transition(.opacity)
                        } else {
                            ProxyTabView()
                                .transition(.opacity)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    referenceBottomNavigation
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if isMenuExpanded {
                    Color.black.opacity(0.48)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                                isMenuExpanded = false
                            }
                        }
                        .transition(.opacity)
                        .zIndex(1)

                    categoryDrawer
                        .frame(width: min(280, max(220, geometry.size.width - 64)), height: geometry.size.height, alignment: .topLeading)
                        .transition(.move(edge: .leading))
                        .zIndex(2)
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 12).onEnded { value in
                                if value.translation.width < -40 {
                                    withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                                        isMenuExpanded = false
                                    }
                                }
                            }
                        )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.spring(response: 0.32, dampingFraction: 0.84), value: isMenuExpanded)
            .animation(.easeInOut(duration: 0.22), value: selectedMainPage)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .sheet(item: $selectedPatchDetails) { details in
            PatchDetailsView(
                name: details.name,
                target: details.target,
                status: details.status,
                metadata: details.metadata,
                packageName: details.packageName,
                source: details.source,
                isProtected: details.isProtected
            )
        }
        .sheet(item: $patchStore.passwordRequest, onDismiss: patchStore.cancelUnlock) { _ in
            PatchUnlockPrompt(store: patchStore)
        }
        .onAppear {
            // Migrate installations that previously persisted automatic patch mode.
            PatchAudioFeedback.prepare()
            UserDefaults.standard.set(false, forKey: "filzaBypass.automaticPatchMode")
            restorePersistedPatchIDs()
            patchStore.reload()
            Task { await onlineCatalog.refresh() }
            selectValidGameTab()
            reconnectSavedAirLiftIfNeeded()
        }
        .onChange(of: onlineCatalog.enabledFeatures) { _ in
            selectValidGameTab()
        }
        .onChange(of: scenePhase, perform: { phase in
            if phase == .background {
                BackgroundTaskKeeper.shared.appDidEnterBackground()
                // Keep the verified, hidden session cache so returning to the app
                // does not redownload every package. It remains outside Documents,
                // excluded from backup, protected at rest, and cleared on explicit cleanup.
                patchStore.reload()
                return
            }
            guard phase == .active, !patchOperationBusy else { return }
            BackgroundTaskKeeper.shared.appWillEnterForeground()
            reconnectSavedAirLiftIfNeeded()
            patchStore.reload()
            Task { await onlineCatalog.refresh() }
        })
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 300_000_000_000)
                guard !Task.isCancelled else { continue }
                await onlineCatalog.refresh()
            }
        }
        .alert("Falha na operação do patch", isPresented: $showActivationFailureAlert) {
            Button("Copiar detalhes") {
                UIPasteboard.general.string = activationFailureDetails
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(activationFailureDetails)
        }
    }

    // MARK: - Patch Section

    private var patchSection: some View {
        let localItems = filteredLocalItems
        let remoteItems = visibleRemoteItems
        let localOnly = localOnlyItems

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(selectedMainPage == 1 ? "HOLOGRAMAS" : "PATCHES")
                    .font(.system(size: 21, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                Spacer()
                Text("\(remoteItems.count + localOnly.count) OPÇÕES")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(AppTheme.secondaryAccent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(AppTheme.accent.opacity(0.11), in: Capsule())
            }

            Text("Ativação manual: toque em um patch para ativar ou desativar.")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.63))
                .fixedSize(horizontal: false, vertical: true)

            if let downloadError = onlineCatalog.downloadError {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.orange)
                    Text(downloadError)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.74))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AppTheme.referenceCard, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(Color.orange.opacity(0.26), lineWidth: 0.8))
            }

            if remoteItems.isEmpty && localOnly.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(AppTheme.secondaryAccent)
                    Text("Nenhum patch nesta categoria")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.86))
                    Text("Os patches disponíveis aparecerão aqui.")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.50))
                }
                .frame(maxWidth: .infinity, minHeight: 170)
                .multilineTextAlignment(.center)
                .padding(16)
                .background(AppTheme.referenceCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 0.8))
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 12) {
                    ForEach(remoteItems, id: \.id) { remote in
                        if let local = localItems.first(where: { $0.packageURL.lastPathComponent == remote.localFilename }) {
                            patchCardView(for: local)
                        } else {
                            ReferencePatchCard(
                                name: remote.name,
                                target: selectedGameTab.rawValue,
                                isEnabled: onlineCatalog.isEnabled(remote),
                                isPending: false,
                                isBusy: onlineCatalog.activeID == remote.id,
                                isOperationLocked: patchOperationBusy || (onlineCatalog.activeID != nil && onlineCatalog.activeID != remote.id),
                                isAvailable: false,
                                isDownloadable: true,
                                previewURL: remote.img,
                                metadata: "Catálogo remoto\(remote.rank.map { " · #\($0)" } ?? "")",
                                detailsAction: {
                                    selectedPatchDetails = PatchDetailsData(
                                        name: remote.name,
                                        target: selectedGameTab.displayTitle,
                                        status: onlineCatalog.isEnabled(remote) ? "Ativo" : "Disponível para baixar",
                                        metadata: "Catálogo remoto",
                                        packageName: remote.localFilename,
                                        source: URL(string: remote.url)?.host ?? "PatchHub",
                                        isProtected: true
                                    )
                                }
                            ) {
                                // Download/activation/restoration is initiated only by this tap.
                                let wasEnabled = onlineCatalog.isEnabled(remote)
                                onlineCatalog.toggle(remote) { message in
                                    patchMessage = message
                                    if message == "CONCLUÍDO" || message.hasPrefix("DESATIVADO — NENHUM PATCH ATIVO") {
                                        if wasEnabled {
                                            PatchAudioFeedback.originalRestored()
                                        } else {
                                            PatchAudioFeedback.bypassActivated()
                                        }
                                    }
                                    patchStore.reload()
                                    restorePersistedPatchIDs()
                                }
                            }
                        }
                    }
                    ForEach(localOnly) { item in
                        patchCardView(for: item)
                    }
                }
            }

            if patchOperationBusy || patchMessage != "PRONTO — TOQUE EM UM PATCH" {
                StatusMessageBar(
                    message: patchMessage,
                    isSuccess: isSuccessMessage(patchMessage),
                    isBusy: patchOperationBusy
                )
            }
        }
    }

    // MARK: - Helpers

    private func isPackageAvailable(_ item: PatchLibraryItem) -> Bool {
        guard FileManager.default.fileExists(atPath: item.packageURL.path),
              let attributes = try? FileManager.default.attributesOfItem(atPath: item.packageURL.path),
              let size = attributes[.size] as? NSNumber,
              size.int64Value > 0 else { return false }
        return true
    }

    private func isReadyToSelect(_ item: PatchLibraryItem) -> Bool {
        isPackageAvailable(item) && item.project != nil
    }

    private func isPatchApplied(_ item: PatchLibraryItem) -> Bool {
        // Receipts remain the source of truth; the catalog state bridges the
        // first remote apply while the library reloads the newly cached package.
        if let optimistic = optimisticPatchStates[item.uniqueID] ?? optimisticPatchStates[item.id] {
            return optimistic
        }
        if appliedPatchIDs.contains(item.uniqueID) || appliedPatchIDs.contains(item.id) { return true }
        guard let remote = remoteCatalogItem(for: item) else { return false }
        return onlineCatalog.isEnabled(remote)
    }

    private func remoteCatalogItem(for item: PatchLibraryItem) -> FilzaLicense.CatalogItem? {
        let filename = item.packageURL.lastPathComponent
        return onlineCatalog.items.first { remote in
            remote.localFilename == filename
        }
    }

    @ViewBuilder
    private func patchCardView(for item: PatchLibraryItem) -> some View {
        let isPending = false
        let enabled = isPatchApplied(item)
        let busy = patchOperationBusy && activePatchID == item.uniqueID
        let locked = (patchOperationBusy || onlineCatalog.activeID != nil) && !busy
        let remote = remoteCatalogItem(for: item)
        ReferencePatchCard(
            name: remote?.name ?? item.displayName,
            target: selectedGameTab.rawValue,
            isEnabled: enabled,
            isPending: isPending,
            isBusy: busy,
            isOperationLocked: locked,
            isAvailable: enabled || isPackageAvailable(item),
            isDownloadable: false,
            previewURL: remote?.img,
            metadata: item.isLocked ? "Protegido · desbloqueio necessário" : "Schema \(item.summary.schemaVersion) · pacote verificado",
            detailsAction: {
                selectedPatchDetails = PatchDetailsData(
                    name: remote?.name ?? item.displayName,
                    target: selectedGameTab.displayTitle,
                    status: enabled ? "Ativo" : (item.isLocked ? "Protegido" : "Pronto"),
                    metadata: "Schema \(item.summary.schemaVersion)",
                    packageName: item.packageURL.lastPathComponent,
                    source: remote == nil ? "Armazenamento protegido" : (URL(string: remote?.url ?? "")?.host ?? "PatchHub"),
                    isProtected: item.summary.isPasswordProtected || !item.isLocked
                )
            }
        ) {
            if item.isLocked && !isPatchApplied(item) {
                patchStore.requestUnlock(for: item)
            } else {
                toggleLocalPatch(item)
            }
        }
    }
    private func category(for item: PatchLibraryItem) -> PatchCatalog.Category? {
        let filename = item.packageURL.lastPathComponent
        if let remote = onlineCatalog.items.first(where: {
            $0.localFilename == filename
        }) {
            return PatchCatalog.Category(remoteFeature: remote.cat)
        }
        return PatchCatalog.entry(forBundledFile: filename)?.category
    }

    private func isPersistentCategory(_ category: PatchCatalog.Category) -> Bool {
        // Every PatchHub category requires explicit activation and restoration.
        switch category {
        case .cache, .avatar, .skin, .external, .hologram:
            return false
        }
    }

    private var shouldShowPairingRecovery: Bool {
        let v = AppInfo.versionTuple
        let wasNativelyUnsupported = !ExploitSupportPolicy.isSupported(
            major: v.major,
            minor: v.minor,
            patch: v.patch,
            build: AppInfo.osBuild
        )
        guard wasNativelyUnsupported else { return false }
        let store = AirLiftPairingStore.shared
        return appState.isSupported || store.hasPersistentResetRecoveryAfterPairing
    }

    private var pairingRecoveryPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Vai usar outra opção?")
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            Text("Caso deseje usar outra opção, clique nesse botão, feche e abra a IPA")
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.68))
                .fixedSize(horizontal: false, vertical: true)
            Button { restoreOriginals(reconnect: true) } label: {
                HStack(spacing: 8) {
                    if pairingRecoveryBusy { ProgressView().tint(.white) }
                    else { Image(systemName: "arrow.triangle.2.circlepath") }
                    Text(pairingRecoveryBusy ? "Reconectando e restaurando…" : "Reconectar e restaurar originais")
                        .font(.system(size: 12, weight: .semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(AppTheme.accent)
            .disabled(patchOperationBusy || onlineCatalog.activeID != nil)

            Button { checkFileAccess(forceReconnect: false) } label: {
                HStack(spacing: 8) {
                    if fileAccessChecking { ProgressView().tint(.white) }
                    else { Image(systemName: "doc.text.magnifyingglass") }
                    Text(fileAccessChecking ? "Verificando acesso…" : "Verificar acesso aos arquivos")
                        .font(.system(size: 12, weight: .semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(.bordered)
            .tint(AppTheme.secondaryAccent)
            if let fileAccessMessage {
                Text(fileAccessMessage)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(fileAccessMessage.hasPrefix("OK") ? .green : .orange)
                    .fixedSize(horizontal: false, vertical: true)
                Button { checkFileAccess(forceReconnect: true) } label: {
                    Label("Reconectar e obter acesso aos arquivos", systemImage: "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                .tint(AppTheme.accent)
                Text("O emparelhamento está salvo, mas a sessão de arquivos ainda não respondeu. Mantenha o LocalDevVPN ligado e toque no botão para tentar novamente.")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.58))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                resetFromZero()
            } label: {
                HStack(spacing: 8) {
                    if resetInProgress { ProgressView().tint(AppTheme.rgbRed) }
                    else { Image(systemName: "trash.slash") }
                    Text(resetInProgress ? "Resetando e aguardando…" : "Resetar do zero")
                        .font(.system(size: 12, weight: .semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(.bordered)
            .tint(AppTheme.rgbRed)
            // A reset may be requested while the recovery button is still
            // finishing. It is serialized on operationQueue instead of being
            // silently ignored by the old patchOperationBusy guard.
            .disabled(resetInProgress || onlineCatalog.activeID != nil)
        }
        .padding(14)
        .background(AppTheme.panelGradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(AppTheme.signalEdge, lineWidth: 0.8))
    }

    private func checkFileAccess(forceReconnect: Bool) {
        guard !fileAccessChecking else { return }
        fileAccessChecking = true
        fileAccessMessage = nil
        DevicePatchService.operationQueue.async {
            do {
                if WorseQueryAccess.isRequired {
                    let bundleID = "com.dts.freefireth"
                    try DevicePatchService.verifyDirectFileAccess(bundleID: bundleID)
                    DispatchQueue.main.async {
                        self.fileAccessMessage = "OK — COM ACESSO AOS ARQUIVOS"
                        self.fileAccessChecking = false
                    }
                    return
                }

                if forceReconnect || AirLiftTransport.shared.state != .connected {
                    guard AirLiftTransport.shared.connectWithRecovery(pin: nil, attempts: 5) else {
                        throw AirLiftTransportError.tunnelUnavailable
                    }
                }
                let target = ("com.dts.freefireth", "Documents/contentcache/Compulsory/ios/gameassetbundles/avatar/assetindexer.U6Zffc4YIR3DslNj3cXvYGAqz58~3D")
                try AirTrafficPatchTransaction.verifyFileAccess(bundleID: target.0, relativePath: target.1)
                DispatchQueue.main.async { self.fileAccessMessage = "OK — COM ACESSO AOS ARQUIVOS"; self.fileAccessChecking = false }
            } catch {
                DispatchQueue.main.async { self.fileAccessMessage = "PAIRING — PAREADO, MAS SEM ACESSO AOS ARQUIVOS\n\(error.localizedDescription)"; self.fileAccessChecking = false }
            }
        }
    }

    private func forceRestoreAll() {
        restoreOriginals(reconnect: false)
    }

    /// Returns this installation to the first-run state without uninstalling.
    private func resetFromZero() {
        guard !resetInProgress, onlineCatalog.activeID == nil else {
            patchMessage = "AGUARDE O RESET ATUAL TERMINAR"
            return
        }
        patchOperationBusy = true
        pairingRecoveryBusy = true
        resetInProgress = true
        activePatchID = nil
        patchMessage = "RESTAURANDO E RESETANDO..."

        DevicePatchService.operationQueue.async {
            let result = DevicePatchService.restorePendingOriginals(reconnect: true)
            DispatchQueue.main.async {
                guard result.failures.isEmpty else {
                    self.patchOperationBusy = false
                    self.pairingRecoveryBusy = false
                    self.resetInProgress = false
                    self.patchMessage = "RESET INCOMPLETO — TENTE NOVAMENTE"
                    self.activationFailureDetails = "Antes de resetar, todos os originais precisam ser confirmados.\n\n" + result.failures.joined(separator: "\n\n")
                    self.showActivationFailureAlert = true
                    return
                }
                DevicePatchService.discardResolvedJournals()
                self.appliedPatchIDs.removeAll()
                self.persistAppliedPatchIDs()
                self.clearTemporaryPatchState()
                self.showManualRestorePrompt = false
                AirLiftPairingStore.shared.clearConnectionConfirmationForThisInstallation()
                AirLiftPairingStore.shared.deletePairingFile()
                AirLiftTransport.shared.disconnect()
                self.patchOperationBusy = false
                self.pairingRecoveryBusy = false
                self.resetInProgress = false
                self.patchMessage = "FECHE E ABRA O EXTERNAL NOVAMENTE PARA PODER USAR OUTRA OPÇÃO"
                self.patchStore.reload()
                self.onlineCatalog.clearEnabledStates()
                self.onlineCatalog.syncEnabledStates()
                self.appState.refreshAirLiftConnectionState()
                // O iOS não permite que uma IPA encerre o próprio processo
                // de forma suportada. O estado abaixo deixa o reset concluído
                // e exige fechar e abrir a IPA para iniciar novamente.
            }
        }
    }

    /// Cancel future timers, but never overlap a write already in progress.
    private func restoreOriginals(reconnect: Bool, onlyIDs: Set<UUID>? = nil) {
        guard !patchOperationBusy, onlineCatalog.activeID == nil else {
            patchMessage = "AGUARDE A OPERAÇÃO ATUAL TERMINAR"
            return
        }
        patchOperationBusy = true
        pairingRecoveryBusy = reconnect
        activePatchID = nil
        patchMessage = reconnect ? "RECONECTANDO E RESTAURANDO..." : "RESTAURANDO ORIGINAIS..."

        DevicePatchService.operationQueue.async {
            let result = DevicePatchService.restorePendingOriginals(reconnect: reconnect, projectIDs: onlyIDs)
            DispatchQueue.main.async {
                if result.failures.isEmpty {
                    if let onlyIDs { self.appliedPatchIDs.subtract(onlyIDs) }
                    else { self.appliedPatchIDs.removeAll() }
                    self.clearTemporaryPatchState()
                    self.showManualRestorePrompt = false
                    self.patchMessage = reconnect
                        ? "CONEXÃO PRONTA — ESCOLHA OUTRO PATCH"
                        : (result.restoredTransactions > 0 ? "ORIGINAIS RESTAURADOS" : "NENHUM PATCH ATIVO")
                } else {
                    self.appliedPatchIDs.subtract(result.restoredIDs)
                    self.appliedPatchIDs.formUnion(result.remainingIDs)
                    self.showManualRestorePrompt = !result.remainingIDs.isEmpty
                    self.patchMessage = "RESTAURAÇÃO INCOMPLETA — TENTE NOVAMENTE"
                    self.activationFailureDetails = "Não foi possível restaurar todos os originais. Os patches pendentes continuam marcados.\n\n" + result.failures.joined(separator: "\n\n")
                    self.showActivationFailureAlert = true
                }
                self.persistAppliedPatchIDs()
                self.patchOperationBusy = false
                self.pairingRecoveryBusy = false
                self.patchStore.reload()
                self.onlineCatalog.syncEnabledStates()
                self.appState.refreshAirLiftConnectionState()
            }
        }
    }

    /// Restores the selected feature-category patches through the manual FF button.
    private func forceRestoreFFOnly() {
        let ffIDs = Set(patchStore.items.compactMap { item -> UUID? in
            guard let itemCategory = category(for: item), !isPersistentCategory(itemCategory) else { return nil }
            return item.uniqueID
        })
        restoreOriginals(reconnect: false, onlyIDs: ffIDs)
    }

    /// Restore the journaled bytes directly, like the Amazon reference IPA.
    /// DevicePatchService restores the AirTraffic connection only when the
    /// actual journal operation needs it, so a stale session does not block
    /// an otherwise valid restore before it starts.
    private func restoreManualOriginalFromDevice() {
        // A recuperação manual deve descobrir o journal real no disco. O
        // conjunto em memória pode ficar desatualizado após reinício ou
        // atualização e, nesse caso, o botão aparecia mas não restaurava nada.
        restoreOriginals(reconnect: true, onlyIDs: nil)
    }

    private var forceOriginalButtonTitle: String {
        "FORÇAR ARQUIVO NO FREE FIRE"
    }

    private var isFreeFireGameTab: Bool {
        true
    }

    private func forceOriginalFileInSelectedGame() {
        guard isFreeFireGameTab, !patchOperationBusy, onlineCatalog.activeID == nil else {
            patchMessage = "AGUARDE A OPERAÇÃO ATUAL TERMINAR"
            return
        }
        let bundleID = "com.dts.freefireth"
        let gameName = "FREE FIRE"
        patchOperationBusy = true
        pairingRecoveryBusy = true
        patchMessage = "FORZANDO ARCHIVO EN \(gameName)..."
        DevicePatchService.operationQueue.async {
            var lastError: Error?
            var completed = false
            for attempt in 1...8 {
                do {
                    try DevicePatchService.forceOriginalForCurrentBackend(bundleID: bundleID)
                    completed = true
                    break
                } catch {
                    lastError = error
                    if attempt < 8 { Thread.sleep(forTimeInterval: 0.6) }
                }
            }
            DispatchQueue.main.async {
                self.patchOperationBusy = false
                self.pairingRecoveryBusy = false
                if completed {
                    self.patchMessage = "COMPLETADO — ARCHIVO FORZADO EN \(gameName)"
                } else {
                    self.patchMessage = "NO COMPLETADO — NO SE CONFIRMÓ EL ARCHIVO"
                    self.activationFailureDetails = lastError?.localizedDescription ?? "No fue posible confirmar la escritura."
                    self.showActivationFailureAlert = true
                }
            }
        }
    }

    private func toggleLocalPatch(_ item: PatchLibraryItem) {
        guard !patchOperationBusy, onlineCatalog.activeID == nil, !selectionTapLocked,
              isPatchApplied(item) || isReadyToSelect(item) else {
            patchMessage = "AGUARDE O CARREGAMENTO DO PATCH TERMINAR"
            return
        }
        // Trava até a operação terminar (antes eram só 0,35 s: o 2º toque
        // entrava no meio do apply e injetava duas vezes).
        selectionTapLocked = true
        let rememberedApplied = isPatchApplied(item)
        let desiredApplied = !rememberedApplied
        let selectedCategory = category(for: item) ?? selectedGameTab.category
        let projectID = item.uniqueID
        let receiptIDs: Set<UUID> = [item.uniqueID, item.id]
        let localFilename = item.packageURL.lastPathComponent
        optimisticPatchStates[projectID] = desiredApplied
        onlineCatalog.setEnabledState(desiredApplied, localFilename: localFilename)
        let project = item.project
        let displayName = item.displayName
        patchOperationBusy = true
        activePatchID = item.uniqueID
        patchMessage = "PROCESSANDO..."

        DevicePatchService.operationQueue.async {
            // Estado real: qualquer journal pendente = patch já injetado.
            let onDiskApplied = receiptIDs.contains { DevicePatchService.hasPendingReceipt(projectID: $0) }
            let wasApplied = rememberedApplied || onDiskApplied

            if !wasApplied, let project {
                var message: String
                do {
                    var p = project
                    p.id = projectID
                    _ = try DevicePatchService.apply(project: p)
                    message = "ATIVO — " + displayName
                } catch {
                    message = "ERROR — " + error.localizedDescription
                }
                DispatchQueue.main.async { [self] in
                    if message.hasPrefix("ATIVO") {
                        appliedPatchIDs.insert(projectID)
                        onlineCatalog.setEnabledState(true, localFilename: localFilename)
                        if !isPersistentCategory(selectedCategory) {
                            showManualRestorePrompt = true
                        }
                        PatchAudioFeedback.bypassActivated()
                    } else {
                        appliedPatchIDs.subtract(receiptIDs)
                        onlineCatalog.setEnabledState(false, localFilename: localFilename)
                    }
                    optimisticPatchStates[projectID] = nil
                    persistAppliedPatchIDs()
                    patchMessage = message.hasPrefix("ATIVO") ? "PATCH ATIVO" : "NÃO FOI POSSÍVEL ATIVAR"
                    if !message.hasPrefix("ATIVO") {
                        activationFailureDetails = message.replacingOccurrences(of: "ERROR — ", with: "")
                        showActivationFailureAlert = true
                        showManualRestorePrompt = false
                    }
                    patchOperationBusy = false
                    activePatchID = nil
                    selectionTapLocked = false
                    restorePersistedPatchIDs()
                }
                return
            }

            // Já aplicado: desliga TUDO (todos os journals do projeto).
            let result = DevicePatchService.restoreAllReceipts(projectIDs: receiptIDs)
            DispatchQueue.main.async { [self] in
                if result.ok {
                    PatchAudioFeedback.originalRestored()
                    appliedPatchIDs.subtract(receiptIDs)
                    onlineCatalog.setEnabledState(false, localFilename: localFilename)
                    persistAppliedPatchIDs()
                    showManualRestorePrompt = false
                    patchMessage = "PATCH DESATIVADO"
                } else {
                    appliedPatchIDs.formUnion(receiptIDs)
                    onlineCatalog.setEnabledState(true, localFilename: localFilename)
                    persistAppliedPatchIDs()
                    patchMessage = "NÃO FOI POSSÍVEL DESATIVAR"
                    activationFailureDetails = result.error ?? "No fue posible confirmar la restauración."
                    showActivationFailureAlert = true
                }
                optimisticPatchStates[projectID] = nil
                patchOperationBusy = false
                activePatchID = nil
                selectionTapLocked = false
                restorePersistedPatchIDs()
            }
        }
    }

    private func clearTemporaryPatchState() {
        UserDefaults.standard.removeObject(forKey: "temporaryPatchID")
        UserDefaults.standard.removeObject(forKey: "temporaryPatchRestoreDeadline")
    }

    private func reconnectSavedAirLiftIfNeeded() {
        guard !patchOperationBusy,
              AirLiftPairingStore.shared.hasPairingFile else { return }
        DispatchQueue.global(qos: .utility).async {
            let connected = AirLiftTransport.shared.reconnectSavedPairingIfNeeded()
            DispatchQueue.main.async {
                guard connected else { return }
                // A saved pairing plus an active LocalDevVPN is enough to
                // restore compatibility on the next launch; no second manual
                // pairing action is needed.
                AirLiftPairingStore.shared.markConnectionConfirmedForThisInstallation()
                self.appState.refreshAirLiftConnectionState()
            }
        }
    }

    private func openGame(scheme: String) {
        guard !patchOperationBusy, onlineCatalog.activeID == nil,
              let url = URL(string: "\(scheme)://") else { return }
        UIApplication.shared.open(url, options: [:]) { success in
            log("launch: \(scheme) success=\(success)")
        }
    }
    private func isSuccessMessage(_ message: String) -> Bool {
        let markers = ["ATIVADO", "DESATIVADO", "RESTAURADOS", "RESTAURAÇÃO CONCLUÍDA", "COMPLETADO", "CONECTADO", "PRONTO", "IMPORTADO", "CRIADO", "ATUALIZADO", "DESBLOQUEADO"]
        return markers.contains { message.localizedCaseInsensitiveContains($0) }
    }
}

private struct PatchDetailsData: Identifiable {
    let id = UUID()
    let name: String
    let target: String
    let status: String
    let metadata: String
    let packageName: String
    let source: String
    let isProtected: Bool
}
@MainActor
private enum PatchAudioFeedback {
    private static var activationPlayer: AVAudioPlayer?
    private static var deactivationPlayer: AVAudioPlayer?
    private static var didPrepare = false

    static func prepare() {
        guard !didPrepare else { return }
        didPrepare = true
        activationPlayer = makePlayer(named: "patch_activated")
        deactivationPlayer = makePlayer(named: "patch_deactivated")
    }

    static func bypassActivated() {
        play(activationPlayer, impact: .rigid)
    }

    static func originalRestored() {
        play(deactivationPlayer, impact: .soft)
    }

    private static func makePlayer(named resource: String) -> AVAudioPlayer? {
        guard let url = Bundle.main.url(forResource: resource, withExtension: "wav", subdirectory: "Audio"),
              let player = try? AVAudioPlayer(contentsOf: url) else { return nil }
        player.volume = 0.92
        player.prepareToPlay()
        return player
    }

    private static func play(_ player: AVAudioPlayer?, impact style: UIImpactFeedbackGenerator.FeedbackStyle) {
        let feedback = UIImpactFeedbackGenerator(style: style)
        feedback.prepare()
        feedback.impactOccurred(intensity: 0.78)

        guard let player else { return }
        if player.isPlaying { player.stop() }
        player.currentTime = 0
        player.play()
    }
}
