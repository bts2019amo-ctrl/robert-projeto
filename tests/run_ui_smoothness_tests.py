from pathlib import Path
import re
import wave

ROOT = Path(__file__).resolve().parents[1]
CONTENT = (ROOT / "ThreeOneOSFive/ContentView.swift").read_text()
DESIGN = (ROOT / "ThreeOneOSFive/views/DesignSystem.swift").read_text()
BACKGROUND = (ROOT / "ThreeOneOSFive/views/GameSelectionView.swift").read_text()
ACTIVATION = (ROOT / "ThreeOneOSFive/helpers/LicenseActivationView.swift").read_text()
PROJECT = (ROOT / "ThreeOneOSFive.xcodeproj/project.pbxproj").read_text()
CATALOG = (ROOT / "ThreeOneOSFive/helpers/PatchCatalogStore.swift").read_text()
DEVICE_PATCH = (ROOT / "ThreeOneOSFive/helpers/DevicePatchService.swift").read_text()
LICENSE = (ROOT / "ThreeOneOSFive/helpers/FilzaLicense.swift").read_text()

# Keep the constellation static; a low-cost Canvas timeline explicitly redraws moving particles.
assert "TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: scenePhase != .active))" in BACKGROUND
assert "drawConstellation(in: &context, size: size, phase: 0, motionScale: 0, highlight: remoteTheme.highlight, deepAccent: remoteTheme.deepAccent)" in BACKGROUND
assert "timeline.date.timeIntervalSinceReferenceDate" in BACKGROUND
assert "private static func drawMovingParticles" in BACKGROUND
assert "let period = 14.0" in BACKGROUND
assert "for index in 0..<18" in BACKGROUND
assert "var halos = Array(repeating: Path(), count: bucketCount)" in BACKGROUND
assert "context.fill(dots[bucket]" in BACKGROUND
assert "var connectionPaths = Array(repeating: Path(), count: lineBuckets)" in BACKGROUND
assert "context.fill(dotPaths[bucket]" in BACKGROUND
assert "remoteTheme.accent" in BACKGROUND and "remoteTheme.highlight" in BACKGROUND
assert "@State private var particlePhase" not in BACKGROUND
assert "accessibilityReduceMotion" not in BACKGROUND

# Login uses a bundled, looping anime GIF while preserving the existing license flow.
assert 'AnimatedAnimeAvatar(size: 58)' in ACTIVATION
assert 'Bundle.main.url(forResource: "LoginAnimeAvatar", withExtension: "gif")' in ACTIVATION
assert "CGImageSourceCreateWithURL" in ACTIVATION
assert "UIImage.animatedImage(with: frames, duration:" in ACTIVATION
avatar_gif = ROOT / "ThreeOneOSFive/Resources/LoginAnimeAvatar.gif"
gif_data = avatar_gif.read_bytes()
assert gif_data.startswith(b"GIF89a") and gif_data.count(b"\x21\xf9\x04") >= 2
assert PROJECT.count("LoginAnimeAvatar.gif") >= 3
assert "A9B2C3D4E5F60718293A4B5C," in PROJECT
resource_phase = PROJECT.split("/* Begin PBXResourcesBuildPhase section */", 1)[1].split("/* End PBXResourcesBuildPhase section */", 1)[0]
assert "A9B2C3D4E5F60718293A4B5C," in resource_phase

# FF Normal's card has a continuously rotating ruby outline and a breathing red glow.
assert "AngularGradient(" in BACKGROUND
assert "borderPhase" in BACKGROUND and "borderPulse" in BACKGROUND
assert "withAnimation(.linear(duration: 3.6).repeatForever(autoreverses: false))" in BACKGROUND
assert "withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true))" in BACKGROUND
assert "remoteTheme.deepAccent" in BACKGROUND and "remoteTheme.highlight" in BACKGROUND

# The whole dark card toggles on tap and uses a circular selection indicator instead of a slider.
assert "private struct DraggablePatchSwitch" not in DESIGN
card = DESIGN.split("struct PremiumPatchCard: View {", 1)[1].split("private struct CachedPatchIcon", 1)[0]
assert "Button(action: action)" in card
assert "private var isInteractive: Bool { !isBusy && !isOperationLocked && canStartAction }" in card
assert "private var displayName: String { name }" in card
assert "String(word.dropFirst()).lowercased()" not in card
assert 'private var isSkinTab: Bool { target.uppercased() == "SKIN" }' in card
assert "private var iconSize: CGFloat { isSkinTab ? 96 : 54 }" in card
assert "contentMode: isSkinTab ? .fit : .fill" in card
assert "showingSkinIconPreview = true" in card
assert "ZStack(alignment: .leading)" in card and ".overlay(alignment: .leading)" not in card
skin_preview = DESIGN.split("private struct SkinIconPreviewSheet: View {", 1)[1].split("private struct CachedPatchIcon", 1)[0]
assert "AsyncImage(url: url)" in skin_preview and ".scaledToFit()" in skin_preview
assert ".presentationDetents([.large])" in skin_preview
cached_icon = DESIGN.split("private struct CachedPatchIcon", 1)[1].split("@MainActor\nfinal class PatchIconLoader", 1)[0]
assert "aspectRatio(contentMode: contentMode)" in cached_icon
assert "private var selectionIndicator: some View" in card
assert ".frame(width: 29, height: 29)" in card
assert "Image(systemName: \"checkmark\")" in card
assert ".accessibilityAction(.default)" in card
assert "Toque para desativar este patch" in card
assert "Toque para ativar este patch" in card
assert "RoundedRectangle(cornerRadius: 21, style: .continuous)" in card
assert "AngularGradient(" in card and "repeatForever(autoreverses: false)" in card
assert ".linear(duration: 4).repeatForever(autoreverses: false)" in card
assert "borderPhase = 1" in card
assert ".rotationEffect(.degrees(borderPhase * 360))" in card
assert "startAngle: .degrees(-90)" in card
assert "remoteTheme.deepAccent.opacity(0.92)" in card
assert "remoteTheme.highlight" in card
assert "rotatingGlow" in card and "rotatingBorder" in card
assert "accessibilityReduceMotion" not in card

# Reference-style image cards preserve state, skin preview, accessibility and the animated ruby edge.
reference_card = DESIGN.split("struct ReferencePatchCard: View {", 1)[1].split("private struct SkinIconPreviewSheet", 1)[0]
assert "CachedPatchIcon(url: url, contentMode: isSkinTab ? .fit : .fill)" in reference_card
assert 'private var stateLabel: String' in reference_card
assert 'return "ATIVO"' in reference_card and 'return "BAIXAR"' in reference_card
assert "Toque para desativar este patch" in reference_card
assert "showingSkinIconPreview = true" in reference_card
assert ".linear(duration: 4).repeatForever(autoreverses: false)" in reference_card
assert ".rotationEffect(.degrees(borderPhase * 360))" in reference_card

# The remote catalog's explicit order is retained even when packages are already cached locally.
assert 'rank: (o["rank"] as? Int) ?? (o["sortOrder"] as? Int)' in LICENSE
assert "Self.orderedCatalogItems(filteredItems)" in CATALOG
assert "return leftRank < rightRank" in CATALOG
assert "private var visibleRemoteItems" in CONTENT and "private var localOnlyItems" in CONTENT
patch_section = CONTENT.split("private var patchSection: some View", 1)[1].split("private func isPackageAvailable", 1)[0]
assert "ForEach(remoteItems, id: \\.id)" in patch_section
assert "localItems.first(where:" in patch_section
assert "ForEach(localOnly)" in patch_section
assert "ForEach(localItems)" not in patch_section

# Category chips, top brand bar and fixed reference navigation coexist with the accessible drawer.
assert "private var categorySelector: some View" in CONTENT
assert "categorySelector" in CONTENT
assert "private var referenceTopBar: some View" in CONTENT
assert "private var referenceBottomNavigation: some View" in CONTENT
assert 'bottomNavigationItem(index: 0, title: "PATCHES"' in CONTENT
assert 'bottomNavigationItem(index: 1, title: "HOLOGRAMAS"' in CONTENT
assert 'bottomNavigationItem(index: 2, title: "BYPASS HORA"' in CONTENT
assert "private func canSelectBottomTab(_ index: Int) -> Bool" in CONTENT
assert "guard !selectionTapLocked, canSelectBottomTab(index) else { return }" in CONTENT
assert ".disabled(!available)" in CONTENT
assert "selectedMainPage = tab == .hologram ? 1 : 0" in CONTENT
assert "selectedMainPage = 3" in CONTENT
assert "private var drawerHandle: some View" in CONTENT
assert "private var categoryDrawer: some View" in CONTENT
assert 'accessibilityLabel("Abrir navegação e configurações")' in CONTENT
assert "width: min(280, max(220, geometry.size.width - 64))" in CONTENT
assert "PATCH CONTROL CENTER" not in CONTENT and "ExternalSystemHeaderAvatar" not in CONTENT
assert 'Image(systemName: "gearshape.fill")' not in CONTENT
assert "LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]" in CONTENT
assert "ReferencePatchCard(" in CONTENT
assert "PremiumPatchCard(" not in CONTENT
dashboard = CONTENT.split("private var dashboardPage: some View", 1)[1].split("private var manualRestorePrompt", 1)[0]
assert "if patchStore.isLoading" in dashboard
assert ".overlay(alignment: .topTrailing)" in dashboard
assert "Carregando patches" in dashboard
assert "if patchStore.isLoading {\n                        HStack" not in dashboard

# A running operation shows progress only on its own card; other cards stay stable and locked.
assert "let isOperationLocked: Bool" in DESIGN
assert ".disabled(!isInteractive)" in card
assert ".opacity(isBusy ? 0.72 : (isOperationLocked || !canStartAction) ? 0.76 : 1)" in card
assert "isBusy: onlineCatalog.activeID == remote.id" in CONTENT
assert "let busy = patchOperationBusy && activePatchID == item.uniqueID" in CONTENT
assert "let locked = (patchOperationBusy || onlineCatalog.activeID != nil) && !busy" in CONTENT

# Patch icons are warmed from cached and fresh catalogs, deduplicated, and resized off the UI thread.
assert "prefetchIcons(for: items)" in CATALOG
assert "prefetchIcons(for: incoming)" in CATALOG
assert "PatchIconLoader.prefetch(urls: urls)" in CATALOG
assert "static func prefetch(urls: [URL]) async" in DESIGN
catalog_fingerprint = CATALOG.split("private static func catalogFingerprint", 1)[1].split("static let defaultMaintenanceMessage", 1)[0]
assert 'item.img ?? ""' in catalog_fingerprint
assert all(field in catalog_fingerprint for field in (
    "packageSize", "packageSha256", "packageFormatVersion",
    "isPasswordProtected", "secureTransportVersion"))
assert "readyFilenames.remove(filename(for: item))" in CATALOG
assert 'request.cachePolicy = .useProtocolCachePolicy' in DESIGN
assert ".reloadIgnoringLocalCacheData" not in DESIGN
assert "preparingThumbnail(of: CGSize(width: 192, height: 192))" in DESIGN
assert "private static var inFlight: [URL: Task<Data?, Never>]" in DESIGN

# The first remote apply reconciles its journal-backed state into the local card,
# and the library editor uses the same stable journal ID with legacy fallback.
assert "restorePersistedPatchIDs()" in patch_section
assert "return onlineCatalog.isEnabled(remote)" in CONTENT
assert "project.id = legacyReceipt?.projectID ?? item.uniqueID" in (ROOT / "ThreeOneOSFive/views/PatchProjectsView.swift").read_text()
assert "DevicePatchService.latestReceipt(projectID: item.uniqueID)" in (ROOT / "ThreeOneOSFive/views/PatchProjectsView.swift").read_text()
assert "syncEnabledStates()" in CATALOG
assert "appliedPatchIDs.contains(item.uniqueID) || appliedPatchIDs.contains(item.id)" in CONTENT
assert "let receiptIDs: Set<UUID> = [item.uniqueID, item.id]" in CONTENT
assert "restoreAllReceipts(projectIDs: receiptIDs)" in CONTENT
assert "projectIDs: receiptIDs," in CATALOG
assert "static func restoreAllReceipts(projectIDs: Set<UUID>" in DEVICE_PATCH
assert "let stillPending = projectIDs.contains { hasPendingReceipt(projectID: $0) }" in DEVICE_PATCH
assert "patchStateSyncRevision" in CONTENT and "revision == self.patchStateSyncRevision" in CONTENT
assert "enabledStateSyncRevision" in CATALOG and "self.enabledStateSyncRevision == revision" in CATALOG
assert "@Published private(set) var enabledIDs: Set<String> = []" in CATALOG
assert "setEnabledState(!wasOn, for: itemID)" in CATALOG
assert "optimisticPatchStates[projectID] = desiredApplied" in CONTENT
assert 'return isEnabled ? "ATIVANDO" : "DESATIVANDO"' in DESIGN
assert 'return isSpanish ? "DESACTIVADO" : "DESATIVADO"' in DESIGN

# The old variable-rate speech synthesizer is replaced by cached WAV players in the app bundle.
assert "AVSpeechSynthesizer" not in CONTENT
assert "private static var activationPlayer: AVAudioPlayer?" in CONTENT
assert "private static var deactivationPlayer: AVAudioPlayer?" in CONTENT
assert 'forResource: resource, withExtension: "wav", subdirectory: "Audio"' in CONTENT
assert "PatchAudioFeedback.prepare()" in CONTENT
assert '"patch_activated"' in CONTENT and '"patch_deactivated"' in CONTENT

# Resource folder is part of the Xcode Copy Bundle Resources build phase.
assert "A0D100000000000000000001 /* Audio */" in PROJECT
assert "A0D200000000000000000001 /* Audio folder in Resources */" in PROJECT
assert "A0D200000000000000000001," in PROJECT

# Keep bundled audio small and valid (mono, 24 kHz PCM, under five seconds per cue).
audio_dir = ROOT / "ThreeOneOSFive/Audio"
expected = {"patch_activated.wav", "patch_deactivated.wav"}
assert {path.name for path in audio_dir.iterdir()} == expected
for name in sorted(expected):
    with wave.open(str(audio_dir / name), "rb") as stream:
        duration = stream.getnframes() / stream.getframerate()
        assert stream.getnchannels() == 1, (name, stream.getnchannels())
        assert stream.getframerate() == 24000, (name, stream.getframerate())
        assert 0.5 <= duration <= 5.0, (name, duration)
        assert stream.getsampwidth() == 2, (name, stream.getsampwidth())

# The global accent palette is remotely configurable and keeps dark surfaces.
assert "static var accent: Color { RemoteTheme.shared.accent }" in DESIGN
assert "static var secondaryAccent: Color { RemoteTheme.shared.highlight }" in DESIGN
assert "static let defaultHex = \"#D32F2F\"" in DESIGN

print("UI smoothness, 24 FPS particles, reference grid and fixed navigation, state/accessibility regressions, animated ruby cards and red-black palette checks passed.")
