import SwiftUI
import UIKit

/// Aba PROXY — conexão VPN nativa com a hora do jogo.
struct ProxyTabView: View {
    @ObservedObject private var vpn = ProxyVPNService.shared
    @Environment(\.openURL) private var openURL
    @AppStorage("proxy.certificatePanelVisible") private var certificatePanelVisible = true
    @FocusState private var campoFocado: Bool
    @State private var mostrarGuiaDev = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 14) {
                cabecalho
                horaCard
                powerCard

                if certificatePanelVisible {
                    certificateCard
                }

                launchGameCard
                modoDesenvolvimentoCard
                statusCard
                instrucoesCard
            }
            .padding(.horizontal, AppTheme.pageInset)
            .padding(.top, 10)
            .padding(.bottom, 34)
        }
        .background(FundoAurora())
        .tint(AppTheme.cyberBlue)
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $mostrarGuiaDev) {
            GuiaModoDesenvolvedorSheet()
        }
    }

    // ══════════════════════════════════════════════════════════
    //  CABEÇALHO
    // ══════════════════════════════════════════════════════════

    private var cabecalho: some View {
        HStack(spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(AppTheme.rgbGradient)
                Image(systemName: "bolt.fill")
                    .font(.system(size: 22, weight: .black))
                    .foregroundStyle(.white)
            }
            .frame(width: 50, height: 50)

            VStack(alignment: .leading, spacing: 3) {
                Text("BYPASS HORA")
                    .font(.system(size: 19, weight: .black, design: .rounded))
                    .tracking(1.2)
                    .foregroundStyle(.white)
                Text("Escolha a hora, ligue e entre no jogo.")
                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.55))
            }
            Spacer(minLength: 0)

            Text(vpn.isActive ? "ON" : (vpn.isBusy ? "…" : "OFF"))
                .font(.system(size: 10, weight: .black, design: .monospaced))
                .tracking(1.0)
                .foregroundStyle(vpn.isActive ? .white : .white.opacity(0.45))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(vpn.isActive ? AnyShapeStyle(AppTheme.rgbGradient)
                                         : AnyShapeStyle(AppTheme.controlSurface),
                            in: Capsule())
        }
        .padding(.bottom, 2)
    }

    // ══════════════════════════════════════════════════════════
    //  HORA
    // ══════════════════════════════════════════════════════════

    private var horaCard: some View {
        VStack(spacing: 14) {
            HStack {
                Text("AO ENTRAR NO JOGO APARECE")
                    .font(.system(size: 9, weight: .black, design: .monospaced))
                    .tracking(1.2)
                    .foregroundStyle(.white.opacity(0.40))
                Spacer(minLength: 0)
                syncBadge
            }

            Text(vpn.horaHMS)
                .font(.system(size: 54, weight: .black, design: .rounded))
                .monospacedDigit()
                .minimumScaleFactor(0.7)
                .lineLimit(1)
                .foregroundStyle(AppTheme.rgbGradient)
                .shadow(color: AppTheme.cyberBlue.opacity(0.30), radius: 14, y: 2)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 2)

            LinearGradient(colors: [.clear, AppTheme.cyberBlue.opacity(0.35), .clear],
                           startPoint: .leading, endPoint: .trailing)
                .frame(height: 1)

            HStack(spacing: 10) {
                campoHora(keyPath: \.campoH, titulo: "HORA", maximo: 23)
                doisPontos
                campoHora(keyPath: \.campoM, titulo: "MIN", maximo: 59)
                doisPontos
                campoHora(keyPath: \.campoS, titulo: "SEG", maximo: 59)
            }

            Button {
                campoFocado = false
                vpn.sincronizarHora()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .black))
                    Text("APLICAR HORA")
                        .font(.system(size: 13, weight: .black, design: .rounded))
                        .tracking(1.2)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(AppTheme.rgbGradient, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Aplicar hora")
        }
        .padding(16)
        .background(AppTheme.referenceCard, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(LinearGradient(colors: [AppTheme.cyberBlue.opacity(0.45),
                                                    Color.white.opacity(0.06),
                                                    AppTheme.secondaryAccent.opacity(0.35)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 1))
        .onChange(of: vpn.horaHMS) { _ in vpn.agendarSincronizacao() }
    }

    private var syncBadge: some View {
        Group {
            if let erro = vpn.erroSync {
                Label("sem envio", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(AppTheme.secondaryAccent)
                    .accessibilityHint(erro)
            } else if vpn.syncOk {
                Label("guardado", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(AppTheme.cyberBlue)
            } else {
                Label("só neste aparelho", systemImage: "person.fill")
                    .foregroundStyle(.white.opacity(0.38))
            }
        }
        .font(.system(size: 9, weight: .black, design: .rounded))
        .tracking(0.5)
    }

    private var doisPontos: some View {
        Text(":")
            .font(.system(size: 20, weight: .black, design: .rounded))
            .foregroundStyle(.white.opacity(0.25))
            .padding(.bottom, 12)
    }

    private func campoHora(keyPath: ReferenceWritableKeyPath<ProxyVPNService, String>,
                           titulo: String,
                           maximo: Int) -> some View {
        VStack(spacing: 5) {
            Text(titulo)
                .font(.system(size: 8.5, weight: .black, design: .monospaced))
                .tracking(0.9)
                .foregroundStyle(.white.opacity(0.40))
            TextField("00", text: Binding(
                get: { vpn[keyPath: keyPath] },
                set: { novo in
                    var limpo = String(novo.filter { $0.isNumber }.prefix(2))
                    if let n = Int(limpo), n > maximo { limpo = String(maximo) }
                    vpn[keyPath: keyPath] = limpo
                }))
                .keyboardType(.numberPad)
                .focused($campoFocado)
                .multilineTextAlignment(.center)
                .font(.system(size: 28, weight: .black, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(AppTheme.consoleBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(campoFocado ? AnyShapeStyle(AppTheme.signalEdge) : AnyShapeStyle(Color.white.opacity(0.07)),
                                    lineWidth: campoFocado ? 1.5 : 1))
        }
        .frame(maxWidth: .infinity)
    }

    // ══════════════════════════════════════════════════════════
    //  ATIVAR / DESATIVAR
    // ══════════════════════════════════════════════════════════

    private var powerCard: some View {
        Button {
            campoFocado = false
            guard !vpn.isBusy else { return }
            vpn.alternar()
        } label: {
            HStack(spacing: 15) {
                ZStack {
                    Circle()
                        .fill(vpn.isActive ? AnyShapeStyle(AppTheme.rgbGradient)
                                           : AnyShapeStyle(AppTheme.controlSurface))
                        .frame(width: 56, height: 56)
                    Image(systemName: "power")
                        .font(.system(size: 23, weight: .black))
                        .foregroundStyle(vpn.isActive ? .white : AppTheme.cyberBlue)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(vpn.isBusy ? "AGUARDE" : (vpn.isActive ? "DESATIVAR" : "ATIVAR"))
                        .font(.system(size: 21, weight: .black, design: .rounded))
                        .tracking(1.2)
                        .foregroundStyle(.white)
                    Text(subtituloBotao)
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 6)

                if vpn.isBusy {
                    ProgressView()
                        .tint(AppTheme.cyberBlue)
                        .frame(width: 19, height: 19)
                } else {
                    Image(systemName: vpn.isActive ? "bolt.circle.fill" : "hand.tap.fill")
                        .font(.system(size: 19, weight: .black))
                        .foregroundStyle(vpn.isActive ? AppTheme.cyberBlue : .white.opacity(0.35))
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.referenceCard, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(vpn.isActive ? AnyShapeStyle(AppTheme.signalEdge) : AnyShapeStyle(Color.white.opacity(0.07)),
                                lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(vpn.isActive ? "Desativar bypass da hora" : "Ativar bypass da hora")
    }

    private var subtituloBotao: String {
        switch vpn.state {
        case .inactive:      return "Toque para ligar · hora \(vpn.horaHMS)"
        case .connecting:    return "Ligando… aguarde até ficar LIGADO"
        case .stopping:      return "Desligando… aguarde"
        case .active:        return "Ligado · hora aplicada \(vpn.horaHMS)"
        case .paused:        return "Em pausa"
        case .failed(let m): return m
        }
    }

    // ══════════════════════════════════════════════════════════
    //  CERTIFICADO (AdBlock)
    // ══════════════════════════════════════════════════════════

    private var certificateCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                AppRowIcon(systemName: "checkmark.shield.fill", tint: AppTheme.cyberBlue, symbolSize: 14, frameSize: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text("CERTIFICADO AdBlock\u{1F6AB}")
                        .font(.system(size: 11, weight: .black, design: .rounded))
                        .tracking(0.9)
                        .foregroundStyle(.white)
                    Text("Instalar só na primeira vez")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.50))
                }
                Spacer()
                Button("Ocultar") {
                    withAnimation(.easeInOut(duration: 0.2)) { certificatePanelVisible = false }
                }
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(AppTheme.cyberBlue)
                .buttonStyle(.plain)
            }

            if let cert = vpn.certURL {
                ShareLink(item: cert, subject: Text("AdBlock\u{1F6AB}"), message: Text("Toque para salvar e instalar o certificado.")) {
                    HStack(spacing: 10) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 17, weight: .bold))
                        Text("Salvar certificado")
                            .font(.system(size: 13, weight: .heavy, design: .rounded))
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 11, weight: .black))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(AppTheme.controlSurface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                }
            } else {
                Text("Certificado ausente nesta instalação.")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(AppTheme.secondaryAccent)
            }

            Button {
                if let url = URL(string: "App-prefs:root=About") { openURL(url) }
            } label: {
                Label("Abrir ajustes de confiança", systemImage: "gearshape.fill")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.70))
            }
            .buttonStyle(.plain)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.referenceCard, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(LinearGradient(colors: [Color.white.opacity(0.10), AppTheme.cyberBlue.opacity(0.22)],
                                           startPoint: .top, endPoint: .bottom), lineWidth: 1))
    }

    // ══════════════════════════════════════════════════════════
    //  ABRIR O JOGO
    // ══════════════════════════════════════════════════════════

    private var launchGameCard: some View {
        Button {
            guard let url = URL(string: "freefireth://") else { return }
            UIApplication.shared.open(url, options: [:])
        } label: {
            HStack(spacing: 13) {
                Image("FreeFireNormal")
                    .resizable()
                    .scaledToFill()
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text("ABRIR JOGO")
                        .font(.system(size: 9, weight: .black, design: .monospaced))
                        .tracking(1.0)
                        .foregroundStyle(AppTheme.cyberBlue)
                    Text("Free Fire — Normal")
                        .font(.system(size: 15, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                }

                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right.circle.fill")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(AppTheme.cyberBlue)
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.referenceCard, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(LinearGradient(colors: [Color.white.opacity(0.10), AppTheme.cyberBlue.opacity(0.20)],
                                           startPoint: .top, endPoint: .bottom), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Abrir Free Fire normal")
    }

    // ══════════════════════════════════════════════════════════
    //  MODO DESENVOLVIMENTO · o link direto não funciona em
    //  todas as versões do iOS (cai na tela de Apps), então a
    //  aba mostra o caminho e abre Ajustes pelo botão.
    // ══════════════════════════════════════════════════════════

    private var modoDesenvolvimentoCard: some View {
        Button {
            mostrarGuiaDev = true
        } label: {
            HStack(spacing: 12) {
                AppRowIcon(systemName: "hammer.fill", tint: AppTheme.cyberBlue, symbolSize: 14, frameSize: 32)
                VStack(alignment: .leading, spacing: 3) {
                    Text("MODO DESENVOLVIMENTO")
                        .font(.system(size: 12, weight: .black, design: .rounded))
                        .tracking(0.8)
                        .foregroundStyle(.white)
                    Text("Como desativar sem reiniciar o celular")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.50))
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .black))
                    .foregroundStyle(.white.opacity(0.40))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AppTheme.referenceCard, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(LinearGradient(colors: [Color.white.opacity(0.10), AppTheme.cyberBlue.opacity(0.20)],
                                           startPoint: .top, endPoint: .bottom), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // ══════════════════════════════════════════════════════════
    //  STATUS
    // ══════════════════════════════════════════════════════════

    private var statusCard: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: statusIcon(vpn.state))
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(statusColor(vpn.state))
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 3) {
                Text(statusTitle(vpn.state))
                    .font(.system(size: 12.5, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
                Text(statusDetail(vpn.state))
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppTheme.consoleBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // ══════════════════════════════════════════════════════════
    //  PASSO A PASSO
    // ══════════════════════════════════════════════════════════

    private var instrucoesCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("PASSO A PASSO:")
                .font(.system(size: 11, weight: .black, design: .rounded))
                .tracking(1.0)
                .foregroundStyle(.white.opacity(0.80))

            VStack(alignment: .leading, spacing: 9) {
                passo(1, "Assim que terminar a partida, feche o jogo completamente.")
                passo(2, "Baixe o certificado rapidamente e ative-o em Certificados Confiáveis.")
                passo(3, "Ajuste o horário desejado e entre no jogo novamente.")
                passo(4, "Quando aparecer a mensagem “Toque para começar”, desligue a VPN. Em seguida, no lobby, acesse Gestão de VPN e exclua o certificado “AdBlock\u{1F6AB}”.")
                passo(5, "Clique no botão “Modo Desenvolvimento”. Na tela seguinte, selecione a opção para desativar o Modo Desenvolvedor e, logo após, clique em “Cancelar”.")
            }

            Text("Pronto! Dessa forma, o Modo Desenvolvedor será desativado sem precisar reiniciar o celular.")
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .foregroundStyle(AppTheme.cyberBlue.opacity(0.95))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .background(AppTheme.referenceCard.opacity(0.7), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func passo(_ numero: Int, _ texto: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Text("\(numero)")
                .font(.system(size: 9.5, weight: .black, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 19, height: 19)
                .background(AppTheme.rgbGradient, in: Circle())
            Text(texto)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.66))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func statusColor(_ state: ProxyVPNService.TunnelState) -> Color {
        switch state {
        case .inactive: return .gray.opacity(0.75)
        case .connecting: return AppTheme.cyberBlue
        case .stopping: return .orange
        case .active: return AppTheme.cyberBlue
        case .paused: return .orange
        case .failed: return AppTheme.secondaryAccent
        }
    }

    private func statusIcon(_ state: ProxyVPNService.TunnelState) -> String {
        switch state {
        case .inactive: return "power.circle"
        case .connecting: return "arrow.triangle.2.circlepath"
        case .stopping: return "arrow.triangle.2.circlepath"
        case .active: return "checkmark.shield.fill"
        case .paused: return "pause.circle"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private func statusTitle(_ state: ProxyVPNService.TunnelState) -> String {
        switch state {
        case .inactive: return "Desligada"
        case .connecting: return "Conectando…"
        case .stopping: return "Desligando…"
        case .active: return "Conectada"
        case .paused: return "Pausada pelo sistema"
        case .failed: return "Falha ao iniciar"
        }
    }

    private func statusDetail(_ state: ProxyVPNService.TunnelState) -> String {
        switch state {
        case .inactive: return "Toque em ATIVAR para iniciar a conexão segura."
        case .connecting: return "O iOS está preparando o túnel. Aguarde alguns segundos."
        case .stopping: return "Aguardando o iOS confirmar o desligamento."
        case .active: return "O túnel está ativo e pronto para transportar o tráfego."
        case .paused: return "O sistema pausou a conexão. Desligue e ligue novamente."
        case .failed(let message): return message
        }
    }
}

// MARK: - Guia do Modo Desenvolvedor

struct GuiaModoDesenvolvedorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationView {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Para desativar o Modo Desenvolvedor sem reiniciar o celular:")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.75))

                    passo(1, "Abra Ajustes › Privacidade e Segurança › Modo Desenvolvedor.")
                    passo(2, "Desative a chave do Modo Desenvolvedor.")
                    passo(3, "Quando o iOS pedir para reiniciar, toque em “Cancelar” — não reinicie.")

                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } label: {
                        Label("Abrir Ajustes", systemImage: "gearshape.fill")
                            .font(.system(size: 13, weight: .black, design: .rounded))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(AppTheme.rgbGradient, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)

                    Text("O link direto para essa tela mudou nas versões novas do iOS, por isso o app abre Ajustes e mostra o caminho exato.")
                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.45))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(18)
            }
            .background(AppTheme.pageBackground.ignoresSafeArea())
            .navigationTitle("Modo Desenvolvedor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Fechar") { dismiss() }
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func passo(_ numero: Int, _ texto: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Text("\(numero)")
                .font(.system(size: 9.5, weight: .black, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 19, height: 19)
                .background(AppTheme.rgbGradient, in: Circle())
            Text(texto)
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.70))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Apresentacao da area em sheet (mantida para compatibilidade)
struct BypassHoraSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ZStack(alignment: .topTrailing) {
            ProxyTabView()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(14)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Fechar BYPASS HORA")
        }
        .preferredColorScheme(.dark)
    }
}

/// Fundo animado leve: dois brilhos que respiram devagar (sem blur, sem
/// sombra pesada, para nao pesar no rolar).
struct FundoAurora: View {
    @State private var fase: CGFloat = 0

    var body: some View {
        ZStack {
            AppTheme.pageBackground
            RadialGradient(colors: [AppTheme.cyberBlue.opacity(0.22), .clear],
                           center: .topTrailing, startRadius: 20, endRadius: 420)
                .offset(x: 60 * fase, y: -30 * fase)
            RadialGradient(colors: [AppTheme.secondaryAccent.opacity(0.14), .clear],
                           center: .bottomLeading, startRadius: 10, endRadius: 380)
                .offset(x: -50 * fase, y: 40 * fase)
        }
        .ignoresSafeArea()
        .onAppear {
            withAnimation(.easeInOut(duration: 7).repeatForever(autoreverses: true)) {
                fase = 1
            }
        }
    }
}
