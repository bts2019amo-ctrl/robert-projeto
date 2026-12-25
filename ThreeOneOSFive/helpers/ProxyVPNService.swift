import Foundation
import NetworkExtension
import CryptoKit
import UIKit

/// Aba PROXY — serviço da VPN nativa da IPA.
/// Carrega o PacketTunnel.appex e encaminha o tráfego para o proxy configurado.
///
/// Regras do botão único (corrige ativar em dobro / ativar pela metade):
///  - O estado mostrado na tela vem SEMPRE do iOS (NEVPNStatus), nunca é
///    "adivinhado" depois de um toque.
///  - Toque durante "ligando" ou "desligando" é ignorado.
///  - Antes de ligar, lê a conexão real: se o túnel já estiver de pé, só
///    atualiza a tela (não liga uma segunda vez).
///  - Desligar espera o iOS confirmar; se não confirmar, pede de novo.
///  - Ao voltar pro app, confere o estado real (cobre VPN desligada nos Ajustes).
final class ProxyVPNService: NSObject, ObservableObject {

    enum TunnelState: Equatable {
        case inactive
        case connecting
        case active
        case stopping
        case paused
        case failed(String)
    }

    struct Option: Identifiable, Equatable {
        let port: Int
        let name: String
        var id: Int { port }
        var displayName: String { "\(name) (FFTH)" }
    }

    static let defaultServerIP = "187.127.45.32"
    static let defaultOptions: [Option] = [
        Option(port: 8881, name: "HS PESCOÇO 99"),
        Option(port: 8882, name: "HS PEITO"),
        Option(port: 8883, name: "HS ALTO + ANTENA"),
        Option(port: 8884, name: "HS PESCOÇO + ALTO"),
    ]

    /// A única porta que esta IPA usa: o BYPASS HORA.
    static let portaHora = 8881

    private enum Keys {
        static let serverIP = "proxy.serverIP"
        static let optionOrder = "proxy.optionOrder"
        static let campoH = "bypass.campoH"
        static let campoM = "bypass.campoM"
        static let campoS = "bypass.campoS"
    }

    private static let providerBundleIdentifier = "com.apple.mobile.MobileHouseArrest.PacketTunnel"
    static let shared = ProxyVPNService()

    @Published private(set) var state: TunnelState = .inactive
    @Published private(set) var activePort: Int?
    @Published private(set) var providerAvailable = false
    /// true quando o perfil VPN já foi lido do iOS. Até lá o botão não liga.
    @Published private(set) var managerReady = false
    @Published private(set) var options: [Option]
    @Published var serverIP: String {
        didSet {
            let clean = String(serverIP.filter { $0.isNumber || $0 == "." }.prefix(15))
            if clean.count != serverIP.count || clean.isEmpty {
                serverIP = clean.isEmpty ? Self.defaultServerIP : String(clean)
            }
            UserDefaults.standard.set(serverIP, forKey: Keys.serverIP)
        }
    }

    // MARK: - Bypass Hora · hora escolhida + identidade da pessoa

    /// Campo "hora" (0–23), persistido.
    @Published var campoH: String { didSet { UserDefaults.standard.set(campoH, forKey: Keys.campoH) } }
    /// Campo "minuto" (0–59), persistido.
    @Published var campoM: String { didSet { UserDefaults.standard.set(campoM, forKey: Keys.campoM) } }
    /// Campo "segundos" (0–59), persistido.
    @Published var campoS: String { didSet { UserDefaults.standard.set(campoS, forKey: Keys.campoS) } }

    @Published private(set) var ultimaSync: Date?
    @Published private(set) var syncOk = false
    @Published private(set) var erroSync: String?

    private var syncWork: DispatchWorkItem?

    /// "HH:MM:SS" a partir dos três campos.
    var horaHMS: String {
        let dois: (String) -> String = { v in
            let d = v.filter { $0.isNumber }
            return String(format: "%02d", Int(d.isEmpty ? "0" : d) ?? 0)
        }
        return "\(dois(campoH)):\(dois(campoM)):\(dois(campoS))"
    }

    /// Túnel LIGADO de verdade (confirmado pelo iOS).
    var isActive: Bool { state == .active }
    /// Em transição (ligando/desligando): o toque é ignorado.
    var isBusy: Bool { state == .connecting || state == .stopping }

    /// Chave estável desta instalação: vendor id do aparelho quando existe,
    /// senão o bundle id. É o que o VPS grava em clientes.json.
    var deviceKey: String {
        if let iv = UIDevice.current.identifierForVendor?.uuidString { return iv.lowercased() }
        let bid = Bundle.main.bundleIdentifier ?? "sem-bundle-id"
        return "bid-\(abs(bid.hashValue))"
    }

    /// Envia a hora escolhida para o VPS (POST /bh/hora) — ele casa pela IP
    /// daqui e aplica aquele horário só neste aparelho.
    func sincronizarHora() {
        guard let url = URL(string: "http://\(serverIP):\(Self.portaHora)/bh/hora") else {
            erroSync = "endereço de servidor inválido"
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 20
        let versao = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "?"
        let payload: [String: Any] = ["chave": deviceKey, "hora": horaHMS,
                                      "versao": versao, "origem": "ipa"]
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        URLSession.shared.dataTask(with: req) { [weak self] _, resp, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    self.syncOk = false
                    self.erroSync = error.localizedDescription
                    return
                }
                let cod = (resp as? HTTPURLResponse)?.statusCode ?? 0
                self.syncOk = cod == 200
                self.ultimaSync = Date()
                self.erroSync = cod == 200 ? nil : "o servidor respondeu \(cod)"
            }
        }.resume()
    }

    /// Debounce: digitar os três dígitos não dispara três requisições.
    func agendarSincronizacao(atraso: Double = 0.7) {
        syncWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.sincronizarHora() }
        syncWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + atraso, execute: work)
    }

    // MARK: - Estado interno

    private var manager: NETunnelProviderManager?
    private var observers: [NSObjectProtocol] = []
    /// Ligar pedido enquanto o iOS ainda está terminando de desligar.
    private var pendingStartPort: Int?
    private var connectWatchdog: DispatchWorkItem?
    private var stopRetryCount = 0
    private static let connectTimeout: Double = 15

    override init() {
        let defaults = UserDefaults.standard
        serverIP = defaults.string(forKey: Keys.serverIP) ?? Self.defaultServerIP
        let storedOrder = defaults.array(forKey: Keys.optionOrder) as? [Int] ?? []
        var opts = Self.defaultOptions
        if !storedOrder.isEmpty, Set(storedOrder) == Set(opts.map(\.port)) {
            opts = storedOrder.compactMap { port in opts.first(where: { $0.port == port }) }
        }
        options = opts
        campoH = defaults.string(forKey: Keys.campoH) ?? "12"
        campoM = defaults.string(forKey: Keys.campoM) ?? "34"
        campoS = defaults.string(forKey: Keys.campoS) ?? "56"
        super.init()
        observeStatus()
        observeAppLifecycle()
        setupManager()
    }

    deinit {
        let center = NotificationCenter.default
        observers.forEach { center.removeObserver($0) }
    }

    // MARK: - Leitura do perfil VPN

    private static func matches(_ manager: NETunnelProviderManager) -> Bool {
        guard let proto = manager.protocolConfiguration as? NETunnelProviderProtocol else { return false }
        return proto.providerBundleIdentifier == providerBundleIdentifier
    }

    private func setupManager(completion: (() -> Void)? = nil) {
        let extensionURL = Bundle.main.bundleURL
            .appendingPathComponent("PlugIns", isDirectory: true)
            .appendingPathComponent("PacketTunnel.appex", isDirectory: true)
        guard FileManager.default.fileExists(atPath: extensionURL.path) else {
            providerAvailable = false
            managerReady = false
            completion?()
            return
        }
        providerAvailable = true
        NETunnelProviderManager.loadAllFromPreferences { [weak self] managers, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    self.managerReady = false
                    self.state = .failed(error.localizedDescription)
                    completion?()
                    return
                }
                if let found = managers?.first(where: { Self.matches($0) }) {
                    self.manager = found
                } else if self.manager == nil {
                    self.manager = NETunnelProviderManager()
                }
                self.managerReady = true
                self.refreshStateFromStatus()
                completion?()
            }
        }
    }

    /// Relê o perfil do iOS e sincroniza a tela (sem mexer na conexão).
    func reconcile() {
        setupManager()
    }

    private func observeStatus() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: .NEVPNStatusDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshStateFromStatus()
        })
    }

    private func observeAppLifecycle() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.reconcile()
        })
    }

    private func refreshStateFromStatus() {
        guard let connection = manager?.connection else { return }
        switch connection.status {
        case .connected:
            cancelConnectWatchdog()
            stopRetryCount = 0
            activePort = Self.portaHora
            state = .active
        case .connecting, .reasserting:
            state = .connecting
        case .disconnecting:
            state = .stopping
        case .disconnected, .invalid:
            cancelConnectWatchdog()
            stopRetryCount = 0
            activePort = nil
            if let port = pendingStartPort {
                pendingStartPort = nil
                startTunnelNow(port: port)
                return
            }
            if case .failed = state {} else { state = .inactive }
        @unknown default:
            break
        }
    }

    // MARK: - Ações

    /// O botão único. Ignora toques durante "ligando/desligando".
    func alternar() {
        if isBusy { return }
        switch state {
        case .active, .paused:
            disconnect()
        case .inactive, .failed, .connecting, .stopping:
            activate()
        }
    }

    /// Liga só se o túnel não estiver de pé. Manda a hora antes.
    func activate() {
        guard providerAvailable else {
            state = .failed("Túnel de pacote não encontrado dentro da IPA. Reinstale o app e tente de novo.")
            return
        }
        sincronizarHora()
        state = .connecting
        activePort = Self.portaHora
        let go: (NETunnelProviderManager?) -> Void = { [weak self] mgr in
            guard let self, self.state == .connecting else { return }
            guard let mgr else {
                self.activePort = nil
                self.state = .failed("Túnel de pacote não encontrado dentro da IPA. Reinstale o app e tente de novo.")
                return
            }
            self.reconcileBeforeStart(mgr)
        }
        if managerReady {
            go(manager)
        } else {
            setupManager { go(self.manager) }
        }
    }

    /// Lê a conexão real antes de ligar: se já está ligada, não liga de novo.
    private func reconcileBeforeStart(_ mgr: NETunnelProviderManager) {
        mgr.loadFromPreferences { [weak self] error in
            DispatchQueue.main.async {
                guard let self, self.state == .connecting else { return }
                if error != nil {
                    // segue mesmo assim: o iOS às vezes devolve erro passageiro no 1º toque
                }
                switch mgr.connection.status {
                case .connected, .reasserting:
                    self.activePort = Self.portaHora
                    self.state = .active
                case .connecting:
                    self.armConnectWatchdog()
                case .disconnecting:
                    self.pendingStartPort = Self.portaHora
                    self.state = .stopping
                default:
                    self.startTunnelNow(port: Self.portaHora)
                }
            }
        }
    }

    private func startTunnelNow(port: Int) {
        guard let manager else {
            activePort = nil
            state = .failed("Túnel de pacote não encontrado dentro da IPA. Reinstale o app e tente de novo.")
            return
        }
        state = .connecting
        activePort = port
        let proto = NETunnelProviderProtocol()
        proto.providerBundleIdentifier = Self.providerBundleIdentifier
        proto.serverAddress = "Bloqueador de anúncios"
        proto.providerConfiguration = [
            "proxyHost": serverIP,
            "proxyPort": port
        ]
        proto.disconnectOnSleep = false
        manager.protocolConfiguration = proto
        manager.localizedDescription = "AdBlock\u{1F6AB}"
        manager.isEnabled = true
        manager.isOnDemandEnabled = false

        manager.saveToPreferences { [weak self, weak manager] error in
            DispatchQueue.main.async {
                guard let self, let manager, self.state == .connecting else { return }
                if let error {
                    self.activePort = nil
                    self.state = .failed(error.localizedDescription)
                    return
                }
                // O iOS pode manter a cópia anterior do perfil em memória.
                manager.loadFromPreferences { _ in
                    DispatchQueue.main.async {
                        guard self.state == .connecting else { return }
                        switch manager.connection.status {
                        case .connected, .connecting, .reasserting:
                            // já subindo (o iOS manteve o túnel): não chama start de novo
                            self.armConnectWatchdog()
                        default:
                            let startOptions: [String: NSObject] = [
                                "proxyHost": self.serverIP as NSString,
                                "proxyPort": NSNumber(value: port)
                            ]
                            do {
                                try manager.connection.startVPNTunnel(options: startOptions)
                                self.armConnectWatchdog()
                            } catch {
                                self.activePort = nil
                                self.state = .failed(error.localizedDescription)
                            }
                        }
                    }
                }
            }
        }
    }

    private func armConnectWatchdog() {
        cancelConnectWatchdog()
        let timeout = DispatchWorkItem { [weak self] in
            guard let self, self.state == .connecting else { return }
            self.manager?.connection.stopVPNTunnel()
            self.pendingStartPort = nil
            self.activePort = nil
            self.state = .failed("A conexão não respondeu. Tente ativar novamente.")
        }
        connectWatchdog = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.connectTimeout, execute: timeout)
    }

    private func cancelConnectWatchdog() {
        connectWatchdog?.cancel()
        connectWatchdog = nil
    }

    /// Desliga e espera o iOS confirmar. A tela só volta pra "desligado"
    /// quando o iOS disser que desligou.
    func disconnect() {
        cancelConnectWatchdog()
        pendingStartPort = nil
        guard let manager else {
            activePort = nil
            state = .inactive
            return
        }
        let status = manager.connection.status
        if status == .disconnected || status == .invalid {
            activePort = nil
            state = .inactive
            reconcile()
            return
        }
        stopRetryCount = 0
        state = .stopping
        manager.connection.stopVPNTunnel()
        retryStopIfNeeded()
    }

    /// Se o iOS não confirmar o desligamento, pede de novo (até 3 vezes).
    private func retryStopIfNeeded() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            guard let self, self.state == .stopping, let manager = self.manager else { return }
            let status = manager.connection.status
            if status == .disconnected || status == .invalid {
                self.activePort = nil
                self.state = .inactive
                return
            }
            if self.stopRetryCount < 3 {
                self.stopRetryCount += 1
                manager.connection.stopVPNTunnel()
                self.retryStopIfNeeded()
            } else {
                self.stopRetryCount = 0
                self.state = .failed("O iOS não desligou a conexão. Desligue a VPN em Ajustes › VPN.")
                self.reconcile()
            }
        }
    }

    func moveOptions(from source: IndexSet, to destination: Int) {
        options.move(fromOffsets: source, toOffset: destination)
        UserDefaults.standard.set(options.map(\.port), forKey: Keys.optionOrder)
    }

    // MARK: - Certificado

    /// Nome disfarcado do certificado: AdBlock🚫. Se alguma etapa de assinatura
    /// estragar o nome com emoji, cai nos nomes antigos antes de aceitar perder.
    var certURL: URL? {
        for nome in ["AdBlock\u{1F6AB}", "AdBlock", "FILZA-PROXY"] {
            if let u = Bundle.main.url(forResource: nome, withExtension: "cer") { return u }
        }
        let todos = Bundle.main.urls(forResourcesWithExtension: "cer", subdirectory: nil) ?? []
        return todos.sorted { $0.lastPathComponent < $1.lastPathComponent }.first
    }

    var certFingerprint: String? {
        guard let url = certURL,
              let pem = try? String(contentsOf: url, encoding: .utf8),
              let begin = pem.range(of: "-----BEGIN CERTIFICATE-----"),
              let end = pem.range(of: "-----END CERTIFICATE-----") else { return nil }
        let b64 = pem[pem.index(after: begin.upperBound)..<end.lowerBound]
            .filter { $0.isLetter || $0.isNumber || $0 == "+" || $0 == "/" || $0 == "=" }
        guard let der = Data(base64Encoded: String(b64)) else { return nil }
        let hash = Insecure.SHA1.hash(data: der)
        return hash.map { String(format: "%02X", $0) }.joined(separator: ":")
    }
}
