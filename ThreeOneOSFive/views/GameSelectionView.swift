import SwiftUI

enum SelectedGame: String, Codable, CaseIterable {
    case ffNormal = "ff_normal"
    case ffMax = "ff_max"

    var displayName: String {
        switch self {
        case .ffNormal: return "FF NORMAL"
        case .ffMax: return "FF MAX"
        }
    }
}

struct GameSelectionView: View {
    let onSelectFreeFireNormal: () -> Void
    let onSelectFreeFireMax: () -> Void
    @ObservedObject private var catalog = PatchCatalogStore.shared
    @ObservedObject private var remoteTheme = RemoteTheme.shared
    @State private var borderPhase: Double = 0
    @State private var borderPulse = false

    private var normalEnabled: Bool {
        catalog.enabledGames.contains(SelectedGame.ffNormal.rawValue)
    }

    private var maxEnabled: Bool {
        catalog.enabledGames.contains(SelectedGame.ffMax.rawValue)
    }

    var body: some View {
        ZStack {
            ParticleFieldBackground()

            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    Spacer(minLength: 40)

                    ProxySystemLogo(size: 76)
                        .padding(.bottom, 14)

                    Text("EXTERNAL SYSTEM")
                        .font(.system(size: 27, weight: .black, design: .rounded))
                        .tracking(1.4)
                        .foregroundStyle(.white)

                    Text("Escolha seu jogo para continuar")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.62))
                        .padding(.top, 5)

                    if normalEnabled {
                        Button(action: onSelectFreeFireNormal) {
                        HStack(spacing: 16) {
                            Image("FreeFireNormal")
                                .resizable()
                                .scaledToFill()
                                .frame(width: 66, height: 66)
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .stroke(Color.white.opacity(0.16), lineWidth: 0.8)
                                }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("FF NORMAL")
                                    .font(.headline.weight(.black))
                                    .tracking(0.4)
                                    .foregroundStyle(.white)
                                Text("Free Fire Normal")
                                    .font(.subheadline)
                                    .foregroundStyle(.white.opacity(0.64))
                            }

                            Spacer(minLength: 0)

                            Image(systemName: "arrow.up.right")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(AppTheme.accent)
                                .frame(width: 36, height: 36)
                                .background(AppTheme.accent.opacity(0.12), in: Circle())
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 15)
                        .background(
                            Color(red: 0.075, green: 0.07, blue: 0.10).opacity(0.88),
                            in: RoundedRectangle(cornerRadius: 21, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 21, style: .continuous)
                                .stroke(
                                    AngularGradient(
                                        gradient: Gradient(colors: [
                                            remoteTheme.deepAccent,
                                            remoteTheme.accent,
                                            remoteTheme.deepAccent,
                                            remoteTheme.highlight,
                                            remoteTheme.deepAccent
                                        ]),
                                        center: .center,
                                        startAngle: .degrees(-90 + borderPhase * 360),
                                        endAngle: .degrees(270 + borderPhase * 360)
                                    ),
                                    lineWidth: borderPulse ? 1.9 : 1.35
                                )
                                .shadow(
                                    color: remoteTheme.accent.opacity(borderPulse ? 0.42 : 0.18),
                                    radius: borderPulse ? 10 : 4
                                )
                        }
                        .shadow(color: remoteTheme.accent.opacity(0.16), radius: 12, y: 6)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Selecionar FF NORMAL, Free Fire Normal")
                        .padding(.top, 28)
                        .padding(.horizontal, 18)
                    }

                    if maxEnabled {
                        Button(action: onSelectFreeFireMax) {
                        HStack(spacing: 16) {
                            Image("FreeFireNormal")
                                .resizable()
                                .scaledToFill()
                                .frame(width: 66, height: 66)
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .stroke(Color.white.opacity(0.16), lineWidth: 0.8)
                                }

                            VStack(alignment: .leading, spacing: 4) {
                                Text("FF MAX")
                                    .font(.headline.weight(.black))
                                    .tracking(0.4)
                                    .foregroundStyle(.white)
                                Text("Free Fire MAX")
                                    .font(.subheadline)
                                    .foregroundStyle(.white.opacity(0.64))
                            }

                            Spacer(minLength: 0)

                            Image(systemName: "arrow.up.right")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(AppTheme.accent)
                                .frame(width: 36, height: 36)
                                .background(AppTheme.accent.opacity(0.12), in: Circle())
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 15)
                        .background(
                            Color(red: 0.075, green: 0.07, blue: 0.10).opacity(0.88),
                            in: RoundedRectangle(cornerRadius: 21, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 21, style: .continuous)
                                .stroke(
                                    AngularGradient(
                                        gradient: Gradient(colors: [
                                            remoteTheme.deepAccent,
                                            remoteTheme.accent,
                                            remoteTheme.deepAccent,
                                            remoteTheme.highlight,
                                            remoteTheme.deepAccent
                                        ]),
                                        center: .center,
                                        startAngle: .degrees(-90 + borderPhase * 360),
                                        endAngle: .degrees(270 + borderPhase * 360)
                                    ),
                                    lineWidth: borderPulse ? 1.9 : 1.35
                                )
                                .shadow(
                                    color: remoteTheme.accent.opacity(borderPulse ? 0.42 : 0.18),
                                    radius: borderPulse ? 10 : 4
                                )
                        }
                        .shadow(color: remoteTheme.accent.opacity(0.16), radius: 12, y: 6)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Selecionar FF MAX, Free Fire MAX")
                        .padding(.top, normalEnabled ? 14 : 28)
                        .padding(.horizontal, 18)
                    }

                    Text(availableGamesLabel)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.42))
                        .multilineTextAlignment(.center)
                        .padding(.top, 22)
                        .padding(.horizontal, 24)

                    Spacer(minLength: 48)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear {
            withAnimation(.linear(duration: 3.6).repeatForever(autoreverses: false)) {
                borderPhase = 1
            }
            withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                borderPulse = true
            }
        }
    }

    private var availableGamesLabel: String {
        let names = SelectedGame.allCases
            .filter { catalog.enabledGames.contains($0.rawValue) }
            .map(\.displayName)
        return names.isEmpty
            ? "Nenhum jogo disponível no momento"
            : "Disponível: " + names.joined(separator: " e ")
    }
}

struct ProxySystemLogo: View {
    var size: CGFloat = 54

    var body: some View {
        Image("ProxySystem")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct ParticleFieldBackground: View {
    @ObservedObject private var remoteTheme = RemoteTheme.shared
    @Environment(\.scenePhase) private var scenePhase
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                LinearGradient(
                    colors: [
                        Color(red: 0.018, green: 0.018, blue: 0.018),
                        Color(red: 0.032, green: 0.032, blue: 0.032),
                        .black
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )

                Canvas { context, size in
                    Self.drawConstellation(in: &context, size: size, phase: 0, motionScale: 0, highlight: remoteTheme.highlight, deepAccent: remoteTheme.deepAccent)
                }

				TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: scenePhase != .active)) { timeline in
					Canvas { context, size in
						Self.drawMovingParticles(
							in: &context,
							size: size,
							seconds: timeline.date.timeIntervalSinceReferenceDate,
								accent: remoteTheme.accent,
								highlight: remoteTheme.highlight
						)
					}
				}
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
		.accessibilityHidden(true)
    }

	private static func drawMovingParticles(in context: inout GraphicsContext, size: CGSize, seconds: TimeInterval, accent: Color, highlight: Color) {
		guard size.width > 0, size.height > 0 else { return }
		let period = 14.0
		let phase = seconds.truncatingRemainder(dividingBy: period) * (2 * .pi / period)
		let bucketCount = 5
		var halos = Array(repeating: Path(), count: bucketCount)
		var dots = Array(repeating: Path(), count: bucketCount)
		for index in 0..<18 {
			let seed = Double(index)
			let baseX = 0.06 + (seed * 0.61803398875).truncatingRemainder(dividingBy: 1) * 0.88
			let baseY = 0.08 + (seed * 0.75487766625 + 0.17).truncatingRemainder(dividingBy: 1) * 0.84
			let orbit = phase + seed * 1.73
			let x = CGFloat(baseX) * size.width + CGFloat(sin(orbit) * 30)
			let y = CGFloat(baseY) * size.height + CGFloat(cos(orbit * 0.73) * 32)
			let twinkle = 0.38 + 0.62 * (0.5 + 0.5 * sin(orbit * 1.35))
			let bucket = min(bucketCount - 1, max(1, Int((twinkle * Double(bucketCount - 1)).rounded())))
			let radius: CGFloat = index.isMultiple(of: 4) ? 2.5 : 1.75
			halos[bucket].addEllipse(in: CGRect(x: x - radius * 2, y: y - radius * 2, width: radius * 4, height: radius * 4))
			dots[bucket].addEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
		}
		for bucket in 1..<bucketCount {
			let intensity = Double(bucket) / Double(bucketCount - 1)
			context.fill(halos[bucket], with: .color(accent.opacity(intensity * 0.28)))
			context.fill(dots[bucket], with: .color(highlight.opacity(intensity)))
		}
	}

    private static func drawConstellation(in context: inout GraphicsContext, size: CGSize, phase: Double, motionScale: Double, highlight: Color, deepAccent: Color) {
        guard size.width > 0, size.height > 0 else { return }
        let count = 25
        let points: [CGPoint] = (0..<count).map { index in
            let seed = Double(index)
            let baseX = 0.09 + (seed * 0.61803398875).truncatingRemainder(dividingBy: 1) * 0.82
            let baseY = 0.09 + (seed * 0.75487766625 + 0.17).truncatingRemainder(dividingBy: 1) * 0.82
            let driftX = sin(phase + seed * 1.73) * 0.09 * motionScale
            let driftY = cos(phase * 0.83 + seed * 1.21) * 0.09 * motionScale
            return CGPoint(
                x: CGFloat(min(1, max(0, baseX + driftX))) * size.width,
                y: CGFloat(min(1, max(0, baseY + driftY))) * size.height
            )
        }

        let maxDistance = min(size.width, size.height) * 0.31
        let lineBuckets = 4
        var connectionPaths = Array(repeating: Path(), count: lineBuckets)
        for first in 0..<count {
            for second in (first + 1)..<count {
                let a = points[first]
                let b = points[second]
                let dx = a.x - b.x
                let dy = a.y - b.y
                let distance = hypot(dx, dy)
                guard distance < maxDistance else { continue }
                let opacity = 0.20 * (1 - distance / maxDistance)
                let bucket = min(lineBuckets - 1, max(0, Int(opacity / 0.05)))
                connectionPaths[bucket].move(to: a)
                connectionPaths[bucket].addLine(to: b)
            }
        }
        for bucket in 0..<lineBuckets {
            let opacity = (Double(bucket) + 0.5) * 0.05
            context.stroke(connectionPaths[bucket], with: .color(deepAccent.opacity(opacity)), lineWidth: 0.65)
        }

        let dotBuckets = 4
        var dotPaths = Array(repeating: Path(), count: dotBuckets)
        for (index, point) in points.enumerated() {
            let twinkle = 0.72 + 0.28 * (0.5 + 0.5 * sin(phase * 1.7 + Double(index) * 1.9))
            let radius: CGFloat = index.isMultiple(of: 5) ? 2.2 : 1.4
            let dotOpacity = (index.isMultiple(of: 4) ? 0.52 : 0.26) * twinkle
            let bucket = min(dotBuckets - 1, max(0, Int(dotOpacity / 0.14)))
            dotPaths[bucket].addEllipse(in: CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2))
        }
        for bucket in 0..<dotBuckets {
            context.fill(dotPaths[bucket], with: .color(highlight.opacity((Double(bucket) + 0.5) * 0.14)))
        }
    }
}
