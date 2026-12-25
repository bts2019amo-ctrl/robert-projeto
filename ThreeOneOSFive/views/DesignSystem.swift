import SwiftUI
import UIKit
import CryptoKit

final class RemoteTheme: ObservableObject {
    static let shared = RemoteTheme()
    static let defaultHex = "#D32F2F"
    @Published private(set) var hexColor: String

    private init() {
        let saved = UserDefaults.standard.string(forKey: "PatchHub.remoteTheme.hex") ?? Self.defaultHex
        hexColor = Self.validated(saved) ?? Self.defaultHex
    }

    func apply(_ rawValue: String?) {
        guard let rawValue, let normalized = Self.validated(rawValue), normalized != hexColor else { return }
        hexColor = normalized
        UserDefaults.standard.set(normalized, forKey: "PatchHub.remoteTheme.hex")
    }

    var accent: Color { Color(hex: hexColor) }
    var highlight: Color { accent.mixed(toward: .white, amount: 0.28) }
    var deepAccent: Color { accent.mixed(toward: .black, amount: 0.48) }

    private static func validated(_ value: String) -> String? {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return normalized.range(of: "^#[A-F0-9]{6}$", options: .regularExpression) == nil ? nil : normalized
    }
}

private extension Color {
    init(hex: String) {
        let value = String(hex.dropFirst())
        let red = Double(Int(value.prefix(2), radix: 16) ?? 184) / 255
        let green = Double(Int(value.dropFirst(2).prefix(2), radix: 16) ?? 6) / 255
        let blue = Double(Int(value.suffix(2), radix: 16) ?? 22) / 255
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: 1)
    }

    func mixed(toward other: Color, amount: Double) -> Color {
        let base = UIColor(self)
        let target = UIColor(other)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        var tr: CGFloat = 0, tg: CGFloat = 0, tb: CGFloat = 0, ta: CGFloat = 0
        guard base.getRed(&r, green: &g, blue: &b, alpha: &a),
              target.getRed(&tr, green: &tg, blue: &tb, alpha: &ta) else { return self }
        let fraction = CGFloat(min(1, max(0, amount)))
        return Color(
            red: Double(r + (tr - r) * fraction),
            green: Double(g + (tg - g) * fraction),
            blue: Double(b + (tb - b) * fraction),
            opacity: Double(a + (ta - a) * fraction)
        )
    }
}

enum AppTheme {
	// Identidade geral vermelho-rubi sobre superfícies pretas.
	static var accent: Color { RemoteTheme.shared.accent }
	static var secondaryAccent: Color { RemoteTheme.shared.highlight }
	static var cyberBlue: Color { RemoteTheme.shared.deepAccent }
	static var rgbRed: Color { RemoteTheme.shared.accent }
	static var rgbGreen: Color { RemoteTheme.shared.highlight }
    static let pageBackground = Color(red: 0.004, green: 0.004, blue: 0.006)
    static let consoleBackground = Color(red: 0.035, green: 0.035, blue: 0.039)
    static let referenceCard = Color(red: 0.058, green: 0.058, blue: 0.063)
    static let controlSurface = Color(red: 0.090, green: 0.090, blue: 0.098)
	static var rgbGradient: LinearGradient { LinearGradient(colors: [RemoteTheme.shared.highlight, RemoteTheme.shared.accent, RemoteTheme.shared.deepAccent], startPoint: .topLeading, endPoint: .bottomTrailing) }
    static let panelGradient = LinearGradient(colors: [referenceCard, consoleBackground], startPoint: .topLeading, endPoint: .bottomTrailing)
    static let signalEdge = LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.04), Color.white.opacity(0.12)], startPoint: .leading, endPoint: .trailing)
    static let pageInset: CGFloat = 16
    static let rowIconSize: CGFloat = 17
    static let rowIconFrame: CGFloat = 28
    static let fileRowIconSize: CGFloat = 17
    static let fileRowIconFrame: CGFloat = 30
    static let fileRowHeight: CGFloat = 60
    static let appIconSize: CGFloat = 32
    static let emptyIconSize: CGFloat = 30
    static let selectionIconSize: CGFloat = 18
}

struct AppRowIcon: View {
    let systemName: String
    var tint: Color = AppTheme.accent
    var symbolSize: CGFloat = AppTheme.rowIconSize
    var frameSize: CGFloat = AppTheme.rowIconFrame

    var body: some View {
        ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tint.opacity(0.14))
            Image(systemName: systemName)
                .font(.system(size: symbolSize, weight: .medium))
                .foregroundStyle(tint)
        }
        .frame(width: frameSize, height: frameSize)
        .accessibilityHidden(true)
    }
}

struct AppSearchField: View {
    @Binding var text: String
    let prompt: String
    let clearLabel: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(prompt, text: $text)
                .font(.body)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(clearLabel)
            }
        }
        .padding(.horizontal, 11)
        .frame(minHeight: 38)
        .background(AppTheme.controlSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, AppTheme.pageInset)
        .padding(.vertical, 8)
        .background(AppTheme.pageBackground)
    }
}

struct AppLogo: View {
    var size: CGFloat = 44

    var body: some View {
        Group {
            if let icon = Bundle.main.path(forResource: "ProxySystem", ofType: "png")
                .flatMap(UIImage.init(contentsOfFile:)) {
                Image(uiImage: icon)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "slider.horizontal.3")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppTheme.accent)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct FilzaBrandMark: View {
    var size: CGFloat = 44

    var body: some View {
        Group {
            if let image = UIImage(named: "ProxySystem") {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                AppLogo(size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        .accessibilityLabel("EXTERNALSYSTEM")
    }
}

struct GlassPanel<Content: View>: View {
    let title: String
    let icon: String
    let accentColor: Color
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                AppRowIcon(systemName: icon, tint: accentColor, symbolSize: 15, frameSize: 32)
                Text(title)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Spacer()
            }
            content
        }
        .padding(16)
        .background(AppTheme.referenceCard, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.07), lineWidth: 1))
    }
}

struct SectionDivider: View {
    let label: String

    var body: some View {
        HStack(spacing: 12) {
            Rectangle().fill(AppTheme.accent.opacity(0.24)).frame(height: 1)
            Text(label)
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .tracking(1.4)
                .foregroundStyle(.white.opacity(0.48))
            Rectangle().fill(AppTheme.accent.opacity(0.24)).frame(height: 1)
        }
        .padding(.horizontal, 8)
    }
}

struct StatusDot: View {
    let color: Color
    var size: CGFloat = 8

    var body: some View {
        Circle().fill(color).frame(width: size, height: size)
    }
}

struct PremiumCard<Content: View>: View {
    let title: String
    let icon: String
    let accentColor: Color
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 10) {
                AppRowIcon(systemName: icon, tint: accentColor, symbolSize: 15, frameSize: 34)
                Text(title)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .tracking(0.5)
                    .foregroundStyle(.white)
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 1).fill(accentColor).frame(width: 3, height: 18)
            }
            content
        }
        .padding(16)
        .background(AppTheme.panelGradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(AppTheme.signalEdge, lineWidth: 1))
        .overlay(alignment: .topLeading) {
            HStack(spacing: 4) {
                Capsule().fill(accentColor).frame(width: 24, height: 3)
                Capsule().fill(AppTheme.secondaryAccent.opacity(0.85)).frame(width: 10, height: 3)
            }
            .padding(.leading, 16)
        }
    }
}

struct HeroStatusRow: View {
    let icon: String
    let title: String
    let value: String
    let color: Color

    var body: some View {
        HStack(spacing: 11) {
            AppRowIcon(systemName: icon, tint: color, symbolSize: 13, frameSize: 30)
            Text(title)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.58))
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.vertical, 4)
    }
}

struct PremiumLaunchButton: View {
    let title: String
    let subtitle: String
    let color: Color
    let assetName: String?
    let action: () -> Void

    init(title: String, subtitle: String, color: Color, assetName: String? = nil, action: @escaping () -> Void) {
        self.title = title
        self.subtitle = subtitle
        self.color = color
        self.assetName = assetName
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                if let assetName {
                    ZStack(alignment: .bottomTrailing) {
                        Image(assetName)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 58, height: 58)
                            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(Color.white.opacity(0.16), lineWidth: 1))
                        Circle()
                            .fill(color)
                            .frame(width: 12, height: 12)
                            .overlay(Circle().stroke(AppTheme.pageBackground, lineWidth: 2))
                            .offset(x: 3, y: 3)
                    }
                    .accessibilityHidden(true)
                } else {
                    Image(systemName: "play.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(color)
                        .frame(width: 58, height: 58)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(subtitle.uppercased())
                        .font(.system(size: 9, weight: .black, design: .monospaced))
                        .tracking(1.0)
                        .foregroundStyle(color)
                    Text(title)
                        .font(.system(size: 13, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text("ABRIR")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .tracking(0.7)
                        .foregroundStyle(.white.opacity(0.54))
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .black))
                    .foregroundStyle(.white)
                    .frame(width: 25, height: 25)
                    .background(color.opacity(0.78), in: Circle())
            }
            .frame(maxWidth: .infinity, minHeight: 82)
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .background(AppTheme.panelGradient, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous).stroke(color.opacity(0.62), lineWidth: 1))
            .overlay(alignment: .topLeading) { Capsule().fill(color).frame(width: 34, height: 3).padding(.leading, 14) }
        }
        .buttonStyle(.plain)
    }
}

struct TimerRing: View {
    let progress: Double
    let seconds: Double
    let color: Color

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().stroke(color.opacity(0.16), lineWidth: 3).frame(width: 36, height: 36)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .frame(width: 36, height: 36)
                    .rotationEffect(.degrees(-90))
                Text(String(format: "%.1f", seconds))
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("PATCH ATIVO")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(color)
                Text("Auto-restore em \(Int(seconds))s")
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.55))
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(AppTheme.controlSurface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}

private struct CutCornerPlate: Shape {
    var cut: CGFloat = 7

    func path(in rect: CGRect) -> Path {
        let c = min(cut, min(rect.width, rect.height) / 3)
        return Path { path in
            path.move(to: CGPoint(x: rect.minX + c, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - c, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + c))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - c))
            path.addLine(to: CGPoint(x: rect.maxX - c, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + c, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - c))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + c))
            path.closeSubpath()
        }
    }
}

struct PremiumPatchCard: View {
    let name: String
    let target: String
    let color: Color
    let isEnabled: Bool
    let isPending: Bool
    let isBusy: Bool
    let isOperationLocked: Bool
    let isAvailable: Bool
    let isDownloadable: Bool
	let isSpanish: Bool
		let previewURL: String?
		let metadata: String?
		let detailsAction: (() -> Void)?
		let action: () -> Void
		@State private var borderPhase = 0.0
		@State private var showingSkinIconPreview = false
		@ObservedObject private var remoteTheme = RemoteTheme.shared

    private var canStartAction: Bool { isAvailable || isDownloadable || isEnabled || isPending }
    private var displayedEnabled: Bool { isEnabled || isPending }
    private var isInteractive: Bool { !isBusy && !isOperationLocked && canStartAction }
    private var displayName: String { name }
    private var displayTarget: String {
        switch target.uppercased() {
        case "FF NORMAL": return isSpanish ? "FREE FIRE · NORMAL" : "FREE FIRE · NORMAL"
        case "FF MAX": return "FREE FIRE · MAX"
        case "CACHE": return isSpanish ? "CACHÉ" : "CACHÊ"
        case "AVATAR": return "AVATAR"
        case "SKIN": return "SKIN"
        case "EXTERNAL": return "EXTERNAL"
        case "HOLOGRAM", "HOLOGRAMA": return "HOLOGRAMA"
        default: return target.uppercased()
        }
    }
    private var monogram: String {
        let letters = name.split(separator: " ").prefix(2).compactMap { $0.first }
        return letters.isEmpty ? "•" : String(letters).uppercased()
    }
    private var stateTint: Color {
        if isBusy { return AppTheme.secondaryAccent }
        if isPending { return AppTheme.secondaryAccent }
        if isEnabled { return color }
        if isDownloadable { return AppTheme.cyberBlue }
        return isAvailable ? color : Color.white.opacity(0.42)
    }
    private var stateLabel: String {
        if isBusy {
            if isSpanish { return isEnabled ? "ACTIVANDO" : "DESACTIVANDO" }
            return isEnabled ? "ATIVANDO" : "DESATIVANDO"
        }
        if isPending { return isSpanish ? "EN ESPERA" : "AGUARDANDO" }
        if isEnabled { return isSpanish ? "ACTIVO" : "ATIVO" }
        if isDownloadable { return "REMOTO" }
        if !isAvailable { return isSpanish ? "NO DISPONIBLE" : "INDISPONÍVEL" }
        return isSpanish ? "DESACTIVADO" : "DESATIVADO"
    }
		private var isSkinTab: Bool { target.uppercased() == "SKIN" }
		private var iconSize: CGFloat { isSkinTab ? 96 : 54 }
		private let cardShape = RoundedRectangle(cornerRadius: 21, style: .continuous)

	init(name: String, target: String, color: Color, isEnabled: Bool, isPending: Bool, isBusy: Bool, isOperationLocked: Bool = false, isAvailable: Bool = true, isDownloadable: Bool = false, previewURL: String? = nil, isSpanish: Bool = false, metadata: String? = nil, detailsAction: (() -> Void)? = nil, action: @escaping () -> Void) {
        self.name = name
        self.target = target
        self.color = color
        self.isEnabled = isEnabled
        self.isPending = isPending
        self.isBusy = isBusy
        self.isOperationLocked = isOperationLocked
        self.isAvailable = isAvailable
        self.isDownloadable = isDownloadable
		self.previewURL = previewURL
		self.isSpanish = isSpanish
		self.metadata = metadata
		self.detailsAction = detailsAction
		self.action = action
    }

    var body: some View {
		ZStack(alignment: .leading) {
			Button(action: action) {
			HStack(spacing: 14) {
				ZStack {
					RoundedRectangle(cornerRadius: 16, style: .continuous)
						.fill(AppTheme.controlSurface)
					if isBusy {
							ProgressView().tint(stateTint)
						} else if let previewURL, let url = URL(string: previewURL) {
							CachedPatchIcon(url: url, contentMode: isSkinTab ? .fit : .fill) { fallbackIcon }
								.frame(width: iconSize, height: iconSize)
								.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
					} else {
						fallbackIcon
					}
					RoundedRectangle(cornerRadius: 16, style: .continuous)
						.stroke(Color.white.opacity(0.12), lineWidth: 0.8)
				}
				.frame(width: iconSize, height: iconSize)
				.accessibilityHidden(true)

				VStack(alignment: .leading, spacing: 5) {
					Text(displayName)
						.font(.system(size: 16, weight: .bold, design: .rounded))
						.foregroundStyle(.white)
						.lineLimit(2)
						.multilineTextAlignment(.leading)
						.minimumScaleFactor(0.78)
					Text(displayTarget)
						.font(.system(size: 10, weight: .black, design: .rounded))
						.tracking(1.2)
						.foregroundStyle(stateTint.opacity(0.95))
						.lineLimit(1)
					if let metadata, !metadata.isEmpty {
						Text(metadata)
							.font(.system(size: 9, weight: .medium, design: .rounded))
							.foregroundStyle(.white.opacity(0.46))
							.lineLimit(1)
					}
				}
				.frame(maxWidth: .infinity, alignment: .leading)

				selectionIndicator
				}
				.padding(.horizontal, 14)
				.padding(.vertical, 12)
					.frame(maxWidth: .infinity, minHeight: 78, alignment: .leading)
					.background(Color(red: 0.018, green: 0.020, blue: 0.025), in: cardShape)
					.overlay(cardShape.stroke(Color.white.opacity(0.11), lineWidth: 0.85))
					.overlay(cardShape.stroke(remoteTheme.deepAccent.opacity(0.92), lineWidth: 1.25))
				.overlay {
					Rectangle()
						.fill(rotatingBorder)
						.rotationEffect(.degrees(borderPhase * 360))
						.mask(cardShape.stroke(lineWidth: 1.8))
						.opacity(isEnabled || isPending ? 1.0 : 0.90)
						.allowsHitTesting(false)
				}
				.shadow(color: rotatingGlow.opacity(displayedEnabled ? 0.22 : 0.13), radius: 7, y: 3)
		}
		.buttonStyle(.plain)
		.disabled(!isInteractive)
		.opacity(isBusy ? 0.72 : (isOperationLocked || !canStartAction) ? 0.76 : 1)
		.accessibilityLabel(displayName)
			.accessibilityValue(stateLabel)
			.accessibilityHint(isInteractive ? (displayedEnabled ? "Toque para desativar este patch" : "Toque para ativar este patch") : "Patch indisponível no momento")
			.accessibilityAddTraits(.isButton)
			.accessibilityAction(.default) { if isInteractive { action() } }
			.contextMenu {
				if let detailsAction {
					Button(action: detailsAction) {
						Label("Ver detalhes", systemImage: "info.circle")
						}
					}
			}
				if isSkinTab, previewURL != nil {
					Button {
						showingSkinIconPreview = true
					} label: {
						ZStack(alignment: .bottomTrailing) {
							Rectangle().fill(Color.clear)
							Image(systemName: "magnifyingglass")
								.font(.system(size: 11, weight: .bold))
								.foregroundStyle(.white)
								.padding(5)
								.background(Circle().fill(Color.black.opacity(0.82)))
								.overlay(Circle().stroke(Color.white.opacity(0.72), lineWidth: 0.8))
								.padding(5)
						}
						.frame(width: iconSize, height: iconSize)
						.contentShape(Rectangle())
					}
					.buttonStyle(.plain)
					.padding(.leading, 14)
					.frame(maxHeight: .infinity)
					.accessibilityLabel("Visualizar ícone completo: \(name)")
					.zIndex(1)
				}
			}
			.sheet(isPresented: $showingSkinIconPreview) {
				if let previewURL, let url = URL(string: previewURL) {
					SkinIconPreviewSheet(name: name, url: url)
				} else {
					EmptyView()
				}
			}
			.onAppear {
				borderPhase = 0
				withAnimation(.linear(duration: 4).repeatForever(autoreverses: false)) {
				borderPhase = 1
			}
		}
    }

		private var rotatingGlow: Color {
			remoteTheme.accent
		}

	private var rotatingBorder: AngularGradient {
		AngularGradient(
				gradient: Gradient(stops: [
					.init(color: .clear, location: 0.00),
					.init(color: .clear, location: 0.62),
					.init(color: remoteTheme.deepAccent, location: 0.72),
					.init(color: remoteTheme.accent, location: 0.80),
					.init(color: remoteTheme.highlight, location: 0.86),
					.init(color: remoteTheme.accent, location: 0.92),
					.init(color: remoteTheme.deepAccent, location: 0.97),
				.init(color: .clear, location: 1.00)
				]),
				center: .center,
				startAngle: .degrees(-90),
				endAngle: .degrees(270)
			)
	}

	private var selectionIndicator: some View {
		ZStack {
			Circle()
				.fill(displayedEnabled ? stateTint.opacity(0.18) : Color.clear)
			Circle()
				.stroke(stateTint.opacity(displayedEnabled ? 0.95 : 0.62), lineWidth: displayedEnabled ? 2.2 : 1.8)
			if isBusy {
				ProgressView().tint(stateTint).scaleEffect(0.78)
			} else if isPending {
				Image(systemName: "clock.fill")
					.font(.system(size: 11, weight: .bold))
					.foregroundStyle(stateTint)
			} else if displayedEnabled {
				Image(systemName: "checkmark")
					.font(.system(size: 12, weight: .black))
					.foregroundStyle(stateTint)
			} else if !canStartAction {
				Image(systemName: "lock.fill")
					.font(.system(size: 10, weight: .semibold))
					.foregroundStyle(.white.opacity(0.55))
			}
		}
		.frame(width: 29, height: 29)
		.padding(.horizontal, 2)
		.accessibilityHidden(true)
	}

    private var fallbackIcon: some View {
        Group {
            if isEnabled {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 19, weight: .bold))
            } else if isPending {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 19, weight: .bold))
            } else if isAvailable || isDownloadable {
                Text(monogram)
                    .font(.system(size: 14, weight: .black, design: .monospaced))
                    .tracking(0.4)
            } else {
                Image(systemName: "lock.fill")
                    .font(.system(size: 17, weight: .bold))
            }
        }
        .foregroundStyle(stateTint)
        .frame(width: iconSize, height: iconSize)
	}
}

struct ReferencePatchCard: View {
    let name: String
    let target: String
    let isEnabled: Bool
    let isPending: Bool
    let isBusy: Bool
    let isOperationLocked: Bool
    let isAvailable: Bool
    let isDownloadable: Bool
    let previewURL: String?
    let metadata: String?
    let detailsAction: (() -> Void)?
    let action: () -> Void

    @State private var borderPhase = 0.0
    @State private var showingSkinIconPreview = false
    @ObservedObject private var remoteTheme = RemoteTheme.shared

    private var displayedEnabled: Bool { isEnabled || isPending }
    private var canStartAction: Bool { isAvailable || isDownloadable || isEnabled || isPending }
    private var isInteractive: Bool { !isBusy && !isOperationLocked && canStartAction }
    private var isSkinTab: Bool { target.uppercased() == "SKIN" }
    private var monogram: String {
        let letters = name.split(separator: " ").prefix(2).compactMap { $0.first }
        return letters.isEmpty ? "•" : String(letters).uppercased()
    }
    private var stateTint: Color {
        if isBusy || isPending { return remoteTheme.highlight }
        if isEnabled || isDownloadable { return remoteTheme.accent }
        return isAvailable ? remoteTheme.accent : Color.white.opacity(0.46)
    }
    private var stateLabel: String {
        if isBusy { return isEnabled ? "ATIVANDO" : "DESATIVANDO" }
        if isPending { return "AGUARDANDO" }
        if isEnabled { return "ATIVO" }
        if isDownloadable { return "BAIXAR" }
        if !isAvailable { return "INDISPONÍVEL" }
        return "DESATIVADO"
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Button(action: action) {
                VStack(alignment: .leading, spacing: 0) {
                    ZStack(alignment: .topTrailing) {
                        Group {
                            if isBusy {
                                ProgressView().tint(remoteTheme.highlight)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else if let previewURL, let url = URL(string: previewURL) {
                                CachedPatchIcon(url: url, contentMode: isSkinTab ? .fit : .fill) {
                                    fallbackArtwork
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else {
                                fallbackArtwork
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                        .background(AppTheme.controlSurface)

                        LinearGradient(
                            colors: [.clear, Color.black.opacity(0.14), Color.black.opacity(0.82)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .allowsHitTesting(false)

                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 5) {
                                Text(target.uppercased())
                                    .font(.system(size: 8, weight: .black, design: .monospaced))
                                    .tracking(0.7)
                                    .lineLimit(1)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(Color.black.opacity(0.70), in: Capsule())
                                Spacer(minLength: 4)
                                stateIndicator
                            }
                            Spacer(minLength: 8)
                            if let metadata, !metadata.isEmpty {
                                Text(metadata)
                                    .font(.system(size: 8, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.78))
                                    .lineLimit(1)
                            }
                        }
                        .foregroundStyle(.white)
                        .padding(9)
                    }
                    .frame(height: 128)
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))

                    VStack(alignment: .leading, spacing: 8) {
                        Text(name)
                            .font(.system(size: 13, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .minimumScaleFactor(0.78)
                            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)

                        HStack(spacing: 6) {
                            Circle().fill(stateTint).frame(width: 6, height: 6)
                            Text(stateLabel)
                                .font(.system(size: 9, weight: .black, design: .monospaced))
                                .tracking(0.45)
                                .foregroundStyle(stateTint)
                                .lineLimit(1)
                                .minimumScaleFactor(0.72)
                            Spacer(minLength: 0)
                            Image(systemName: displayedEnabled ? "checkmark" : (isDownloadable ? "arrow.down" : "chevron.right"))
                                .font(.system(size: 9, weight: .black))
                                .foregroundStyle(displayedEnabled ? .white : .white.opacity(0.58))
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.top, 10)
                    .padding(.bottom, 11)
                }
                .background(AppTheme.referenceCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.10), lineWidth: 0.8)
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(animatedBorder, lineWidth: displayedEnabled || isBusy ? 1.5 : 0.8)
                        .rotationEffect(.degrees(borderPhase * 360))
                        .mask(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(lineWidth: displayedEnabled || isBusy ? 1.5 : 0.8))
                        .allowsHitTesting(false)
                }
                .shadow(color: remoteTheme.accent.opacity(displayedEnabled ? 0.24 : 0.08), radius: displayedEnabled ? 10 : 4, y: 3)
            }
            .buttonStyle(.plain)
            .disabled(!isInteractive)
            .opacity(isBusy ? 0.84 : ((isOperationLocked || !canStartAction) ? 0.72 : 1))
            .accessibilityLabel(name)
            .accessibilityValue(stateLabel)
            .accessibilityHint(isInteractive ? (displayedEnabled ? "Toque para desativar este patch" : "Toque para ativar este patch") : "Patch indisponível no momento")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default) { if isInteractive { action() } }
            .contextMenu {
                if let detailsAction {
                    Button(action: detailsAction) { Label("Ver detalhes", systemImage: "info.circle") }
                }
            }

            if isSkinTab, previewURL != nil {
                Button { showingSkinIconPreview = true } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10, weight: .black))
                        .foregroundStyle(.white)
                        .frame(width: 27, height: 27)
                        .background(Color.black.opacity(0.80), in: Circle())
                        .overlay(Circle().stroke(Color.white.opacity(0.72), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .padding(8)
                .accessibilityLabel("Visualizar ícone completo: \(name)")
                .zIndex(1)
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.78), value: isEnabled)
        .animation(.easeOut(duration: 0.18), value: isBusy)
        .onAppear {
            borderPhase = 0
            withAnimation(.linear(duration: 4).repeatForever(autoreverses: false)) {
                borderPhase = 1
            }
        }
        .sheet(isPresented: $showingSkinIconPreview) {
            if let previewURL, let url = URL(string: previewURL) {
                SkinIconPreviewSheet(name: name, url: url)
            } else {
                EmptyView()
            }
        }
    }

    private var fallbackArtwork: some View {
        ZStack {
            AppTheme.panelGradient
            Image(systemName: displayedEnabled ? "checkmark.seal.fill" : "sparkles")
                .font(.system(size: 25, weight: .bold))
                .foregroundStyle(stateTint.opacity(0.88))
            Text(monogram)
                .font(.system(size: 13, weight: .black, design: .monospaced))
                .foregroundStyle(.white.opacity(0.92))
                .padding(8)
                .background(Color.black.opacity(0.58), in: Capsule())
                .offset(y: 37)
        }
    }

    @ViewBuilder
    private var stateIndicator: some View {
        if isBusy {
            ProgressView().tint(.white).controlSize(.mini)
                .frame(width: 25, height: 25)
                .background(Color.black.opacity(0.70), in: Circle())
        } else if displayedEnabled {
            Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .black))
                .foregroundStyle(.white)
                .frame(width: 25, height: 25)
                .background(AppTheme.rgbGradient, in: Circle())
        } else if !canStartAction {
            Image(systemName: "lock.fill")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white.opacity(0.72))
                .frame(width: 25, height: 25)
                .background(Color.black.opacity(0.70), in: Circle())
        } else {
            Circle().fill(Color.black.opacity(0.70)).frame(width: 25, height: 25)
        }
    }

    private var animatedBorder: AngularGradient {
        AngularGradient(
            gradient: Gradient(stops: [
                .init(color: .clear, location: 0.00),
                .init(color: .clear, location: 0.62),
                .init(color: remoteTheme.deepAccent, location: 0.72),
                .init(color: remoteTheme.accent, location: 0.80),
                .init(color: remoteTheme.highlight, location: 0.86),
                .init(color: remoteTheme.accent, location: 0.92),
                .init(color: .clear, location: 1.00)
            ]),
            center: .center,
            startAngle: .degrees(-90),
            endAngle: .degrees(270)
        )
    }
}

private struct SkinIconPreviewSheet: View {
	let name: String
	let url: URL
	@Environment(\.dismiss) private var dismiss

	var body: some View {
		ZStack {
			Color.black.ignoresSafeArea()
			VStack(spacing: 18) {
				HStack(spacing: 12) {
					Text(name)
						.font(.headline)
						.foregroundStyle(.white)
						.lineLimit(2)
					Spacer(minLength: 8)
					Button {
						dismiss()
					} label: {
						Image(systemName: "xmark.circle.fill")
							.font(.system(size: 28))
							.foregroundStyle(.white.opacity(0.82))
					}
					.accessibilityLabel("Fechar visualização do ícone")
				}

				AsyncImage(url: url) { phase in
					Group {
						switch phase {
						case .empty:
							ProgressView().tint(.white)
						case .success(let image):
							image.resizable().scaledToFit()
						case .failure:
							VStack(spacing: 10) {
								Image(systemName: "photo")
									.font(.system(size: 32))
								Text("Não foi possível carregar o ícone.")
									.font(.footnote)
								}
								.foregroundStyle(.white.opacity(0.72))
							@unknown default:
								EmptyView()
							}
						}
						.frame(maxWidth: .infinity, maxHeight: .infinity)
					}
					.background(Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
					.overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
				}
			.padding(20)
		}
		.preferredColorScheme(.dark)
		.presentationDetents([.large])
		.presentationDragIndicator(.visible)
	}
}

private struct CachedPatchIcon<Placeholder: View>: View {
    let url: URL
	let contentMode: ContentMode
    let placeholder: () -> Placeholder
    @StateObject private var loader = PatchIconLoader()

	init(url: URL, contentMode: ContentMode = .fill, @ViewBuilder placeholder: @escaping () -> Placeholder) {
		self.url = url
		self.contentMode = contentMode
		self.placeholder = placeholder
	}

    var body: some View {
        Group {
            if let image = loader.image {
				Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            await loader.load(url: url)
        }
    }
}

@MainActor
final class PatchIconLoader: ObservableObject {
    @Published var image: UIImage?
    private static let memory: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.countLimit = 96
        cache.totalCostLimit = 16 * 1024 * 1024
        return cache
    }()
    private static var inFlight: [URL: Task<Data?, Never>] = [:]
    private var loadedURL: URL?

    func load(url: URL) async {
        guard loadedURL != url else { return }
        loadedURL = url
        image = await Self.loadImage(url: url, priority: .userInitiated)
    }

    static func prefetch(urls: [URL]) async {
        var seen = Set<URL>()
        let uniqueURLs = urls.filter { seen.insert($0).inserted }
        guard !uniqueURLs.isEmpty else { return }

        let batchSize = 4
        for start in stride(from: 0, to: uniqueURLs.count, by: batchSize) {
            let end = min(start + batchSize, uniqueURLs.count)
            let tasks = uniqueURLs[start..<end].map { url in
                Task(priority: .utility) {
                    _ = await loadImage(url: url, priority: .utility)
                }
            }
            for task in tasks { await task.value }
        }
    }

    private static func loadImage(url: URL, priority: TaskPriority) async -> UIImage? {
        if let cached = memory.object(forKey: url as NSURL) { return cached }

        let diskURL = Self.diskURL(for: url)
        let dataTask: Task<Data?, Never>
        if let existing = inFlight[url] {
            dataTask = existing
        } else {
            let task = Task.detached(priority: priority) {
                await readOrFetchData(for: url, diskURL: diskURL)
            }
            inFlight[url] = task
            dataTask = task
        }

        let data = await dataTask.value
        inFlight[url] = nil
        guard let data, let decoded = UIImage(data: data) else { return nil }
        memory.setObject(decoded, forKey: url as NSURL, cost: data.count)
        return decoded
    }

    private nonisolated static func readOrFetchData(for url: URL, diskURL: URL) async -> Data? {
        if let data = try? Data(contentsOf: diskURL),
           let thumbnail = thumbnailData(from: data) {
            if thumbnail != data { try? thumbnail.write(to: diskURL, options: .atomic) }
            return thumbnail
        }

        do {
            var request = URLRequest(url: url)
            request.cachePolicy = .useProtocolCachePolicy
            request.timeoutInterval = 12
            request.setValue("image/*", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let thumbnail = thumbnailData(from: data) else { return nil }
            try? FileManager.default.createDirectory(
                at: diskURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? thumbnail.write(to: diskURL, options: .atomic)
            return thumbnail
        } catch {
            // The card keeps its immediate placeholder and a later refresh can retry.
            return nil
        }
    }

    private nonisolated static func thumbnailData(from data: Data) -> Data? {
        guard let source = UIImage(data: data),
              let thumbnail = source.preparingThumbnail(of: CGSize(width: 192, height: 192)) else {
            return nil
        }
        return thumbnail.pngData()
    }

    private static func diskURL(for url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
            .map { String(format: "%02x", $0) }.joined()
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PatchHubIcons", isDirectory: true)
            .appendingPathComponent(digest)
    }
}

struct StatusMessageBar: View {
    let message: String
    let isSuccess: Bool
    let isBusy: Bool

    var body: some View {
        HStack(spacing: 10) {
            if isBusy {
                ProgressView().tint(AppTheme.accent).controlSize(.small)
            } else {
                Image(systemName: isSuccess ? "checkmark.circle.fill" : "info.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isSuccess ? AppTheme.rgbGreen : AppTheme.secondaryAccent)
            }
            Text(isBusy ? "PROCESSANDO…" : message)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(.white.opacity(0.74))
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 9)
        .overlay(alignment: .top) {
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
        }
    }
}

struct PatchDetailsView: View {
    let name: String
    let target: String
    let status: String
    let metadata: String
    let packageName: String
    let source: String
    let isProtected: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(target.uppercased())
                            .font(.system(size: 10, weight: .black, design: .monospaced))
                            .foregroundStyle(AppTheme.secondaryAccent)
                        Text(name)
                            .font(.system(size: 25, weight: .black, design: .rounded))
                            .foregroundStyle(.primary)
                        Text("Informações do pacote e estado da validação")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    VStack(spacing: 0) {
                        PatchDetailRow(title: "Estado", value: status, icon: "circle.lefthalf.filled")
                        PatchDetailRow(title: "Metadados", value: metadata, icon: "tag.fill")
                        PatchDetailRow(title: "Pacote", value: packageName, icon: "doc.zipper")
                        PatchDetailRow(title: "Origem", value: source, icon: "network")
                        PatchDetailRow(title: "Proteção", value: isProtected ? "Autenticado e protegido" : "Validação pendente", icon: "checkmark.shield.fill")
                    }
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .padding(20)
            }
            .navigationTitle("Detalhes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fechar") { dismiss() }
                }
            }
        }
    }
}

private struct PatchDetailRow: View {
    let title: String
    let value: String
    let icon: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .frame(width: 22)
                .foregroundStyle(AppTheme.accent)
            Text(title)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .lineLimit(3)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5) }
    }
}
