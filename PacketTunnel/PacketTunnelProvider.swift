import Foundation
import Network
import NetworkExtension
import Darwin

/// Túnel de pacote da aba PROXY (FILZA EXTERNAL BYPASS).
///
/// Arquitetura:
///  - TCP: cada fluxo do iPhone é TERMINADO aqui — respondemos SYN/SYN-ACK/ACK
///    localmente e encaminhamos os bytes de dados para dentro de uma conexão
///    HTTP CONNECT aberta no proxy (mitmproxy no PC). É assim que qualquer app
///    passa a "enxergar" o proxy sem tocar em configuração alguma.
///  - UDP/53: encaminhado ao resolver 1.1.1.1 e a resposta devolvida ao aparelho.
///  - Demais UDP: segue direto ao destino original (sem MITM) — voz, match, etc.
///  - IPv6: descartado (o app cai no fallback IPv4 automaticamente).
final class FFProxyPacketTunnel: NEPacketTunnelProvider {

    // MARK: - Configuração

    private let dnsServer = "1.1.1.1"
    private let dnsServerIP: UInt32 = 0x01010101
    private let maxChunk = 1400                       // payload por fragmento IP
    private var proxyHost = "187.127.45.32"
    private var proxyPort: UInt16 = 8881

    // MARK: - Estado (tudo na fila serial `queue`)

    private let queue = DispatchQueue(label: "filza.proxy.tunnel", qos: .userInitiated)
    private var stopped = false
    private var dnsConn: NWConnection?
    private var dnsBroken = false
    private var dnsPending: [(ip: UInt32, port: UInt16, name: String?)] = []
    private var dnsQueued: [(data: Data, ip: UInt32, port: UInt16, name: String?)] = []
    private var dnsNameByIP: [UInt32: String] = [:]
    private var tcpFlows: [FlowKey: TCPFlow] = [:]
    private var udpFlows: [FlowKey: UDPFlow] = [:]
    private var outbox: [Data] = []
    private var fragCounter: UInt32 = 0xA110

    struct FlowKey: Hashable {
        var sip: UInt32; var sp: UInt16
        var dip: UInt32; var dp: UInt16
    }

    final class TCPFlow {
        let key: FlowKey
        let conn: NWConnection                 // conexão real com o proxy
        let appIP: UInt32; let appPort: UInt16 // lado "cliente" (aparelho)
        let dstIP: UInt32;  let dstPort: UInt16 // destino original
        enum Phase { case handshake, open, closing, dead }
        var phase: Phase = .handshake
        var canSendUpstream = false
        var synAckSent = false
        var appSendEdge: UInt32 = 0            // próximo seq esperado DO app
        var nextDownSeq: UInt32                // seq que enviamos PARA o app
        var vISNDown: UInt32                   // nosso ISN "falso" p/ o app
        var appQueue = Data()                  // dados do app aguardando CONNECT 200
        var respBuf = Data()                   // resposta HTTP do CONNECT
        var appFinished = false
        var upstreamDone = false
        var finEmitted = false

        init(key: FlowKey, conn: NWConnection, appIP: UInt32, appPort: UInt16, dstIP: UInt32, dstPort: UInt16) {
            self.key = key; self.conn = conn
            self.appIP = appIP; self.appPort = appPort
            self.dstIP = dstIP; self.dstPort = dstPort
            self.nextDownSeq = arc4random()
            self.vISNDown = self.nextDownSeq
        }
    }

    final class UDPFlow {
        let conn: NWConnection
        var clientIP: UInt32 = 0; var clientPort: UInt16 = 0
        var destIP: UInt32 = 0;  var destPort: UInt16 = 0
        var lastActivity = DispatchTime.now()
        init(conn: NWConnection) { self.conn = conn }
    }

    // MARK: - Ciclo de vida

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        stopped = false
        let configuredProtocol = protocolConfiguration as? NETunnelProviderProtocol
        let configuredValues = configuredProtocol?.providerConfiguration
        if let host = options?["proxyHost"] as? NSString {
            proxyHost = host as String
        } else if let host = configuredValues?["proxyHost"] as? String {
            proxyHost = host
        } else if let host = configuredValues?["proxyHost"] as? NSString {
            proxyHost = host as String
        } else {
            proxyHost = "187.127.45.32"
        }
        let optionPort = (options?["proxyPort"] as? NSNumber)?.intValue
        let configuredPort = (configuredValues?["proxyPort"] as? NSNumber)?.intValue
            ?? (configuredValues?["proxyPort"] as? Int)
        if let value = optionPort ?? configuredPort, (1...65535).contains(value) {
            proxyPort = UInt16(value)
        } else {
            proxyPort = 8881
        }
        NSLog("[FFPROXY] startTunnel → %@ : %d", proxyHost, proxyPort)
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: proxyHost)
        let ipv4 = NEIPv4Settings(addresses: ["10.255.0.2"], subnetMasks: ["255.255.255.0"])
        ipv4.includedRoutes = [NEIPv4Route.default()]
        ipv4.excludedRoutes = [
            NEIPv4Route(destinationAddress: proxyHost, subnetMask: "255.255.255.255"),
            NEIPv4Route(destinationAddress: dnsServer, subnetMask: "255.255.255.255")
        ]
        settings.ipv4Settings = ipv4
        settings.dnsSettings = NEDNSSettings(servers: [dnsServer])
        // O Potatso configura HTTP e HTTPS no próprio túnel. Isso permite que
        // Safari e clientes que respeitam proxy usem o CONNECT real diretamente,
        // enquanto o packetFlow continua disponível para sockets que não usam
        // as configurações de proxy do sistema.
        let systemProxy = NEProxySettings()
        systemProxy.httpEnabled = true
        systemProxy.httpServer = NEProxyServer(address: proxyHost, port: Int(proxyPort))
        systemProxy.httpsEnabled = true
        systemProxy.httpsServer = NEProxyServer(address: proxyHost, port: Int(proxyPort))
        systemProxy.excludeSimpleHostnames = true
        settings.proxySettings = systemProxy
        setTunnelNetworkSettings(settings) { error in
            guard error == nil else {
                completionHandler(error)
                return
            }
            self.queue.async {
                self.startDNS()
                self.readPackets()
            }
            completionHandler(nil)
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        NSLog("[FFPROXY] stopTunnel reason=\(reason.rawValue)")
        queue.async {
            guard !self.stopped else { return }
            self.stopped = true
            for f in self.tcpFlows.values { self.teardown(f, rst: true) }
            self.tcpFlows.removeAll()
            for f in self.udpFlows.values { f.conn.cancel() }
            self.udpFlows.removeAll()
            self.dnsConn?.cancel()
            self.dnsConn = nil
            self.dnsPending.removeAll()
            self.dnsQueued.removeAll()
            self.dnsNameByIP.removeAll()
            self.outbox.removeAll(keepingCapacity: false)
            completionHandler()
        }
    }

    private func readPackets() {
        guard !stopped else { return }
        packetFlow.readPackets { [weak self] packets, _ in
            guard let self else { return }
            self.queue.async {
                guard !self.stopped else { return }
                for d in packets { self.routeInbound(d) }
                self.flushOutbox()
                self.readPackets()
            }
        }
    }

    // MARK: - Roteamento

    private func routeInbound(_ d: Data) {
        guard let p = Self.parseIPv4(d) else { return }
        switch p.proto {
        case 6:
            routeTCP(p)
        case 17:
            if p.dport == 53 { routeDNS(p) } else { routeUDPDatagram(p) }
        default:
            break
        }
    }

    // MARK: - TCP (terminação + CONNECT)

    private func getOrCreateFlow(_ key: FlowKey) -> TCPFlow? {
        if let ex = tcpFlows[key], ex.phase != .dead { return ex }
        guard tcpFlows[key]?.phase != .dead else { return nil }
        let conn = NWConnection(host: NWEndpoint.Host(proxyHost),
                                port: NWEndpoint.Port(rawValue: proxyPort)!,
                                using: .tcp)
        let f = TCPFlow(key: key, conn: conn,
                        appIP: key.sip, appPort: key.sp,
                        dstIP: key.dip, dstPort: key.dp)
        tcpFlows[key] = f
        configureFlow(f)
        return f
    }

    private func configureFlow(_ f: TCPFlow) {
        f.conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.queue.async {
                    guard self?.tcpFlows[f.key] === f, f.phase == .handshake else { return }
                    let host = self?.dnsNameByIP[f.dstIP] ?? Self.ipString(f.dstIP)
                    let target = "\(host):\(f.dstPort)"
                    let req = "CONNECT \(target) HTTP/1.1\r\n" +
                              "Host: \(target)\r\n" +
                              "Proxy-Connection: keep-alive\r\n\r\n"
                    f.conn.send(content: Data(req.utf8), completion: .contentProcessed { [weak self] err in
                        if let err = err {
                            NSLog("[FFPROXY] CONNECT falhou: \(err.localizedDescription)")
                            self?.queue.async { self?.teardown(f, rst: true) }
                        }
                    })
                    f.canSendUpstream = true
                    self?.startUpstreamReceive(f)
                }
            case .failed(let err):
                NSLog("[FFPROXY] upstream falhou: \(err.localizedDescription)")
                self?.queue.async { self?.teardown(f, rst: true) }
            default:
                break
            }
        }
        f.conn.start(queue: queue)
    }

    private func routeTCP(_ p: IPInfo) {
        let key = FlowKey(sip: p.srcIP, sp: p.sport, dip: p.dstIP, dp: p.dport)
        let isSyn = (p.flags & 0x02) != 0 && (p.flags & 0x10) == 0
        // Nunca crie um fluxo a partir de ACK/dados sem SYN: isso acontecia
        // quando o primeiro SYN era retransmitido e deixava uma sessão órfã.
        guard tcpFlows[key] != nil || isSyn else { return }
        guard let f = getOrCreateFlow(key), f.phase != .dead else { return }
        let fl = p.flags
        if fl & 0x40 != 0 { teardown(f, rst: false); return }          // RST vindo do app
        if isSyn, f.phase == .handshake {                              // SYN puro
            f.appSendEdge = p.seq + 1
            emitSYNACK(f)
        }
        let len = p.payload.count
        if len > 0 {
            let start = Int(p.seq)
            let end = start + len
            let edge = Int(f.appSendEdge)
            if end > edge {
                let skip = max(start, edge) - start
                let fresh = p.payload.subdata(in: p.payload.index(p.payload.startIndex, offsetBy: skip)..<p.payload.endIndex)
                appendAppData(f, fresh)
                f.appSendEdge = UInt32(truncatingIfNeeded: end)
            }
            emitACK(f)
        }
        if fl & 0x01 != 0 {                                            // FIN
            f.appFinished = true
            pump(f)
            if f.upstreamDone { finishFlow(f) }
        }
    }

    private func appendAppData(_ f: TCPFlow, _ d: Data) {
        f.appQueue.append(d)
        pump(f)
    }

    private func pump(_ f: TCPFlow) {
        guard f.phase == .open, f.canSendUpstream, !f.appQueue.isEmpty else { return }
        let d = f.appQueue
        f.appQueue.removeAll(keepingCapacity: true)
        f.conn.send(content: d, completion: .contentProcessed { [weak self] err in
            if let err = err {
                NSLog("[FFPROXY] fluxo encerrado pelo proxy: \(err.localizedDescription)")
                self?.queue.async { self?.teardown(f, rst: true) }
            }
        })
    }

    private func startUpstreamReceive(_ f: TCPFlow) {
        f.conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            if let d = data, !d.isEmpty, self.tcpFlows[f.key] === f {
                self.upstreamData(f, d)
            }
            if error != nil || isComplete {
                self.upstreamEnded(f)
            } else if let d = data, !d.isEmpty {
                self.startUpstreamReceive(f)
            } else if data == nil && error == nil && !isComplete {
                self.startUpstreamReceive(f)
            }
        }
    }

    private func upstreamData(_ f: TCPFlow, _ data: Data) {
        if f.phase != .handshake {
            deliverToApp(f, data)
            // A resposta do servidor chega fora do callback de leitura do
            // packetFlow. Sem este flush, os bytes ficavam presos em outbox
            // até o iPhone enviar outro pacote, causando lentidão e travas.
            flushOutbox()
            return
        }
        f.respBuf.append(data)
        if f.respBuf.count > 8192 { teardown(f, rst: true); return }
        guard let end = f.respBuf.range(of: Data([0x0D, 0x0A, 0x0D, 0x0A])) else { return }
        let headBytes = f.respBuf.subdata(in: f.respBuf.startIndex..<end.upperBound)
        let rest = f.respBuf.subdata(in: end.upperBound..<f.respBuf.endIndex)
        f.respBuf.removeAll(keepingCapacity: true)
        let headStr = String(data: headBytes, encoding: .ascii) ?? ""
        let statusLine = headStr.split(separator: "\r\n").first.map(String.init) ?? ""
        let codeField = statusLine.split(separator: " ").dropFirst().first(where: { $0.allSatisfy { $0.isASCII && $0.isNumber } })
        let code = Int(codeField ?? "") ?? 0
        NSLog("[FFPROXY] CONNECT %@:%d → \(statusLine)", Self.ipString(f.dstIP), f.dstPort)
        if (200...299).contains(code) {
            f.phase = .open
            pump(f)
            if !rest.isEmpty { deliverToApp(f, rest) }
            flushOutbox()
        } else {
            teardown(f, rst: true)
        }
    }

    private func upstreamEnded(_ f: TCPFlow) {
        f.upstreamDone = true
        if f.appFinished { finishFlow(f) }
    }

    private func finishFlow(_ f: TCPFlow) {
        guard f.phase != .closing, f.phase != .dead else { return }
        f.phase = .closing
        if !f.finEmitted {
            emitFINACK(f)
            f.finEmitted = true
        }
        flushOutbox()
        DispatchQueue.global().asyncAfter(deadline: .now() + 2.0) { [weak self] in
            self?.queue.async {
                if self?.tcpFlows[f.key] === f {
                    self?.teardown(f, rst: false)
                }
            }
        }
    }

    private func teardown(_ f: TCPFlow, rst: Bool) {
        guard f.phase != .dead else { return }
        if rst { emitRST(f) }
        f.phase = .dead
        f.conn.cancel()
        if tcpFlows[f.key] === f { tcpFlows[f.key] = nil }
        flushOutbox()
    }

    // Segments enviados para o app ------------------------------------------------

    private func emitSYNACK(_ f: TCPFlow) {
        let opts: [UInt8] = [2, 4, 0x05, 0xB4]   // MSS 1460
        emitTCPToApp(f, seq: f.vISNDown, ack: f.appSendEdge, flags: 0x12, options: opts, payload: Data())
        // Uma retransmissão do SYN deve repetir o mesmo SYN-ACK; avançar
        // novamente quebraria a sequência que o iPhone espera do túnel.
        if !f.synAckSent {
            f.synAckSent = true
            f.nextDownSeq &+= 1
        }
    }

    private func emitACK(_ f: TCPFlow) {
        emitTCPToApp(f, seq: f.nextDownSeq, ack: f.appSendEdge, flags: 0x10, options: [], payload: Data())
    }

    private func emitFINACK(_ f: TCPFlow) {
        emitTCPToApp(f, seq: f.nextDownSeq, ack: f.appSendEdge, flags: 0x11, options: [], payload: Data())
        f.nextDownSeq &+= 1
    }

    private func emitRST(_ f: TCPFlow) {
        emitTCPToApp(f, seq: f.nextDownSeq, ack: f.appSendEdge, flags: 0x14, options: [], payload: Data())
    }

    private func emitTCPToApp(_ f: TCPFlow, seq: UInt32, ack: UInt32, flags: UInt8, options: [UInt8], payload: Data) {
        let t = Self.tcpTransport(src: f.dstPort, dst: f.appPort, seq: seq, ack: ack, flags: flags, options: options, payload: payload, srcIP: f.dstIP, dstIP: f.appIP)
        emitIPv4(srcIP: f.dstIP, dstIP: f.appIP, srcPort: f.dstPort, dstPort: f.appPort, proto: 6, transport: t, fragOffset: 0, moreFragments: false)
    }

    private func deliverToApp(_ f: TCPFlow, _ data: Data) {
        let cs = Self.chunks(data, size: maxChunk)
        guard !cs.isEmpty else { return }
        for (i, c) in cs.enumerated() {
            let last = (i == cs.count - 1)
            emitTCPToApp(f, seq: f.nextDownSeq, ack: f.appSendEdge,
                         flags: last ? 0x18 : 0x10, options: [], payload: c)
            f.nextDownSeq &+= UInt32(c.count)
        }
    }

    // MARK: - UDP direto (sem MITM)

    private func routeUDPDatagram(_ p: IPInfo) {
        let key = FlowKey(sip: p.srcIP, sp: p.sport, dip: p.dstIP, dp: p.dport)
        if let f = udpFlows[key] {
            touchUDP(f, key: key)
            f.conn.send(content: p.payload, completion: .contentProcessed { [weak self] err in
                if let err = err { self?.queue.async { self?.dropUDP(key) } }
            })
            return
        }
        let conn = NWConnection(host: NWEndpoint.Host(Self.ipString(p.dstIP)),
                                port: NWEndpoint.Port(rawValue: p.dport)!,
                                using: .udp)
        let f = UDPFlow(conn: conn)
        f.clientIP = p.srcIP; f.clientPort = p.sport
        f.destIP = p.dstIP;   f.destPort = p.dport
        conn.stateUpdateHandler = { [weak self] st in
            if case .failed = st { self?.queue.async { self?.dropUDP(key) } }
        }
        conn.start(queue: queue)
        udpFlows[key] = f
        startUDPReceive(f, key: key)
        touchUDP(f, key: key)
        conn.send(content: p.payload, completion: .contentProcessed { [weak self] err in
            if let err = err { self?.queue.async { self?.dropUDP(key) } }
        })
    }

    private func startUDPReceive(_ f: UDPFlow, key: FlowKey) {
        f.conn.receive(minimumIncompleteLength: 1, maximumLength: 65535) { [weak self] data, _, isComplete, error in
            guard let self = self else { return }
            if let d = data, !d.isEmpty, self.udpFlows[key] === f {
                touchUDP(f, key: key)
                self.emitUDPToApp(f, d)
                self.flushOutbox()
            }
            if isComplete || error != nil {
                self.dropUDP(key)
            } else {
                self.startUDPReceive(f, key: key)
            }
        }
    }

    private func touchUDP(_ f: UDPFlow, key: FlowKey) {
        f.lastActivity = DispatchTime.now()
        DispatchQueue.global().asyncAfter(deadline: .now() + 30) { [weak self] in
            self?.queue.async {
                guard let self = self, self.udpFlows[key] === f else { return }
                if DispatchTime.now().uptimeNanoseconds - f.lastActivity.uptimeNanoseconds > 25_000_000_000 {
                    self.dropUDP(key)
                }
            }
        }
    }

    private func dropUDP(_ key: FlowKey) {
        guard let f = udpFlows[key] else { return }
        f.conn.cancel()
        udpFlows[key] = nil
    }

    private func emitUDPToApp(_ f: UDPFlow, _ data: Data) {
        for c in Self.chunks(data, size: maxChunk) {
            let t = Self.udpTransport(src: f.destPort, dst: f.clientPort, payload: c, srcIP: f.destIP, dstIP: f.clientIP)
            emitIPv4(srcIP: f.destIP, dstIP: f.clientIP, srcPort: f.destPort, dstPort: f.clientPort, proto: 17, transport: t, fragOffset: 0, moreFragments: false)
        }
    }

    // MARK: - DNS

    private func startDNS() {
        let c = NWConnection(host: NWEndpoint.Host(dnsServer), port: NWEndpoint.Port(rawValue: 53)!, using: .udp)
        c.stateUpdateHandler = { [weak self] st in
            switch st {
            case .ready:
                self?.queue.async { self?.flushDNSQueue() }
            case .failed:
                self?.queue.async { self?.dnsBroken = true }
            default:
                break
            }
        }
        c.start(queue: queue)
        dnsConn = c
        startDNSReceive()
    }

    private func routeDNS(_ p: IPInfo) {
        if dnsBroken {
            let id: UInt16 = p.payload.count >= 2 ? (UInt16(p.payload[p.payload.startIndex]) << 8 | UInt16(p.payload[p.payload.index(p.payload.startIndex, offsetBy: 1)])) : 0
            emitNXDOMAIN(clientIP: p.srcIP, queryPort: p.sport, id: id)
            return
        }
        guard dnsConn?.state == .ready else {
            if dnsQueued.count < 64 {
                dnsQueued.append((p.payload, p.srcIP, p.sport, Self.dnsQuestionName(p.payload)))
            }
            return
        }
        dnsPending.append((p.srcIP, p.sport, Self.dnsQuestionName(p.payload)))
        dnsConn?.send(content: p.payload, completion: .contentProcessed { [weak self] err in
            if let err = err {
                self?.queue.async {
                    self?.dnsBroken = true
                    self?.dnsPending.removeAll()
                }
            }
        })
    }

    private func flushDNSQueue() {
        guard dnsConn?.state == .ready, !dnsQueued.isEmpty else { return }
        let queued = dnsQueued
        dnsQueued.removeAll(keepingCapacity: true)
        for item in queued {
            dnsPending.append((item.ip, item.port, item.name))
            dnsConn?.send(content: item.data, completion: .contentProcessed { [weak self] err in
                if let err {
                    self?.queue.async {
                        self?.dnsBroken = true
                        self?.dnsPending.removeAll()
                    }
                    NSLog("[FFPROXY] DNS falhou: \(err.localizedDescription)")
                }
            })
        }
    }

    private func startDNSReceive() {
        dnsConn?.receive(minimumIncompleteLength: 1, maximumLength: 65535) { [weak self] data, _, _, _ in
            guard let self = self else { return }
            if let d = data, !d.isEmpty, !self.dnsPending.isEmpty {
                let (ip, port, name) = self.dnsPending.removeFirst()
                if let name {
                    for answer in Self.dnsIPv4Answers(d) {
                        self.dnsNameByIP[answer.ip] = name
                    }
                }
                let t = Self.udpTransport(src: 53, dst: port, payload: d, srcIP: self.dnsServerIP, dstIP: ip)
                self.emitIPv4(srcIP: self.dnsServerIP, dstIP: ip, srcPort: 53, dstPort: port, proto: 17, transport: t, fragOffset: 0, moreFragments: false)
                self.flushOutbox()
            }
            self.startDNSReceive()
        }
    }

    private func emitNXDOMAIN(clientIP: UInt32, queryPort: UInt16, id: UInt16) {
        var r = Data()
        r.append(contentsOf: [UInt8(id >> 8), UInt8(id & 0xFF)])
        r.append(contentsOf: [0x81, 0x80, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])  // QR=1 RA=1, 0 respostas
        let t = Self.udpTransport(src: 53, dst: queryPort, payload: r, srcIP: dnsServerIP, dstIP: clientIP)
        emitIPv4(srcIP: dnsServerIP, dstIP: clientIP, srcPort: 53, dstPort: queryPort, proto: 17, transport: t, fragOffset: 0, moreFragments: false)
    }

    // MARK: - Montagem de pacotes

    private func emitIPv4(srcIP: UInt32, dstIP: UInt32, srcPort: UInt16, dstPort: UInt16, proto: UInt8, transport: Data, fragOffset: Int, moreFragments: Bool) {
        let id = nextFragID()
        var pkt = Data(capacity: transport.count + 20)
        pkt.append(Self.ipHeader(src: srcIP, dst: dstIP, proto: proto, totalLen: UInt16(transport.count + 20), fragOffset: fragOffset, moreFragments: moreFragments, id: id))
        pkt.append(transport)
        outbox.append(pkt)
        if outbox.count >= 512 { flushOutbox() }
    }

    private func flushOutbox() {
        guard !outbox.isEmpty else { return }
        let d = outbox
        outbox.removeAll(keepingCapacity: true)
        packetFlow.writePackets(d, withProtocols: d.map { _ in NSNumber(value: AF_INET) })
    }

    private func nextFragID() -> UInt16 {
        fragCounter = (fragCounter &+ 1) & 0xFFFF
        if fragCounter == 0 { fragCounter = 1 }
        return UInt16(truncatingIfNeeded: fragCounter)
    }

    // MARK: - Cabeçalhos (endian grande, checksum correto)

    private static func ipHeader(src: UInt32, dst: UInt32, proto: UInt8, totalLen: UInt16, fragOffset: Int, moreFragments: Bool, id: UInt16) -> Data {
        var h = [UInt8](repeating: 0, count: 20)
        h[0] = 0x45
        h[2] = UInt8(totalLen >> 8); h[3] = UInt8(totalLen & 0xFF)
        h[4] = UInt8(id >> 8);       h[5] = UInt8(id & 0xFF)
        let fragFlags = (moreFragments ? 0x2000 : 0) | UInt16(fragOffset >> 3)
        h[6] = UInt8(fragFlags >> 8); h[7] = UInt8(fragFlags & 0xFF)
        h[8] = 64
        h[9] = proto
        h[12] = UInt8((src >> 24) & 0xFF); h[13] = UInt8((src >> 16) & 0xFF)
        h[14] = UInt8((src >> 8) & 0xFF);  h[15] = UInt8(src & 0xFF)
        h[16] = UInt8((dst >> 24) & 0xFF); h[17] = UInt8((dst >> 16) & 0xFF)
        h[18] = UInt8((dst >> 8) & 0xFF);  h[19] = UInt8(dst & 0xFF)
        var sum: UInt32 = 0
        var i = 0
        while i < 20 { sum += UInt32(h[i]) << 8 | UInt32(h[i + 1]); i += 2 }
        while sum >> 16 != 0 { sum = (sum & 0xFFFF) + (sum >> 16) }
        let cs = UInt16(~sum & 0xFFFF)
        h[10] = UInt8(cs >> 8); h[11] = UInt8(cs & 0xFF)
        return Data(h)
    }

    private static func tcpTransport(src: UInt16, dst: UInt16, seq: UInt32, ack: UInt32, flags: UInt8, options: [UInt8], payload: Data, srcIP: UInt32, dstIP: UInt32) -> Data {
        var t = Data(capacity: 20 + options.count + payload.count)
        t.append(contentsOf: be16b(src)); t.append(contentsOf: be16b(dst))
        t.append(contentsOf: be32b(seq)); t.append(contentsOf: be32b(ack))
        t.append(UInt8(0x50 | UInt8(options.count / 4) << 4))
        t.append(flags)
        t.append(contentsOf: [0xFF, 0xFF, 0, 0])   // window, checksum placeholder
        t.append(contentsOf: options)
        let headerLen = t.count
        t.append(payload)
        var pseudo = Data()
        pseudo.append(contentsOf: be32b(srcIP)); pseudo.append(contentsOf: be32b(dstIP))
        pseudo.append(0); pseudo.append(6)
        pseudo.append(contentsOf: be16b(UInt16(headerLen + payload.count)))
        var all = Array(pseudo)
        all.append(contentsOf: Array(t))
        let cs = cksum(all)
        t.replaceSubrange(t.index(t.startIndex, offsetBy: 16)..<t.index(t.startIndex, offsetBy: 18), with: [UInt8(cs >> 8), UInt8(cs & 0xFF)])
        return t
    }

    private static func udpTransport(src: UInt16, dst: UInt16, payload: Data, srcIP: UInt32, dstIP: UInt32) -> Data {
        var t = Data()
        let len = payload.count + 8
        t.append(contentsOf: be16b(src)); t.append(contentsOf: be16b(dst))
        t.append(contentsOf: be16b(UInt16(len))); t.append(contentsOf: [0, 0])
        t.append(payload)
        var pseudo = Data()
        pseudo.append(contentsOf: be32b(srcIP)); pseudo.append(contentsOf: be32b(dstIP))
        pseudo.append(0); pseudo.append(17)
        pseudo.append(contentsOf: be16b(UInt16(len)))
        var all = Array(pseudo)
        all.append(contentsOf: Array(t))
        let cs = cksum(all)
        t.replaceSubrange(t.index(t.startIndex, offsetBy: 6)..<t.index(t.startIndex, offsetBy: 8), with: [UInt8(cs >> 8), UInt8(cs & 0xFF)])
        return t
    }

    private static func cksum(_ bytes: [UInt8]) -> UInt16 {
        var padded = bytes
        if padded.count % 2 == 1 { padded.append(0) }
        var sum: UInt32 = 0
        var i = 0
        while i < padded.count {
            sum += UInt32(padded[i]) << 8 | UInt32(padded[i + 1])
            i += 2
        }
        while sum >> 16 != 0 { sum = (sum & 0xFFFF) + (sum >> 16) }
        return UInt16(~sum & 0xFFFF)
    }

    private static func be16b(_ v: UInt16) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xFF)] }
    private static func be32b(_ v: UInt32) -> [UInt8] { [UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }
    private static func ipString(_ v: UInt32) -> String {
        "\(Int((v >> 24) & 0xFF)).\(Int((v >> 16) & 0xFF)).\(Int((v >> 8) & 0xFF)).\(Int(v & 0xFF))"
    }

    private static func dnsQuestionName(_ data: Data) -> String? {
        guard data.count >= 12 else { return nil }
        var offset = 12
        var labels: [String] = []
        while offset < data.count {
            let length = Int(data[data.index(data.startIndex, offsetBy: offset)])
            offset += 1
            if length == 0 { break }
            guard length <= 63, offset + length <= data.count else { return nil }
            let start = data.index(data.startIndex, offsetBy: offset)
            let end = data.index(start, offsetBy: length)
            guard let label = String(data: data[start..<end], encoding: .utf8), !label.isEmpty else { return nil }
            labels.append(label)
            offset += length
        }
        return labels.isEmpty ? nil : labels.joined(separator: ".").lowercased()
    }

    private static func dnsIPv4Answers(_ data: Data) -> [(ip: UInt32, name: String)] {
        guard data.count >= 12, let name = dnsQuestionName(data) else { return [] }
        func u16(_ offset: Int) -> UInt16 {
            let a = data.index(data.startIndex, offsetBy: offset)
            let b = data.index(a, offsetBy: 1)
            return (UInt16(data[a]) << 8) | UInt16(data[b])
        }
        func skipName(_ offset: inout Int) -> Bool {
            var p = offset
            while p < data.count {
                let length = Int(data[data.index(data.startIndex, offsetBy: p)])
                if length == 0 { offset = p + 1; return true }
                if (length & 0xC0) == 0xC0 {
                    guard p + 1 < data.count else { return false }
                    offset = p + 2; return true
                }
                guard length <= 63, p + 1 + length <= data.count else { return false }
                p += 1 + length
            }
            return false
        }
        let questionCount = Int(u16(4))
        let answerCount = Int(u16(6))
        guard questionCount > 0 else { return [] }
        var offset = 12
        for _ in 0..<questionCount {
            guard skipName(&offset), offset + 4 <= data.count else { return [] }
            offset += 4
        }
        var result: [(ip: UInt32, name: String)] = []
        for _ in 0..<answerCount {
            guard skipName(&offset), offset + 10 <= data.count else { break }
            let type = u16(offset)
            let klass = u16(offset + 2)
            let length = Int(u16(offset + 8))
            offset += 10
            guard offset + length <= data.count else { break }
            if type == 1, klass == 1, length == 4 {
                let a = UInt32(data[data.index(data.startIndex, offsetBy: offset)])
                let b = UInt32(data[data.index(data.startIndex, offsetBy: offset + 1)])
                let c = UInt32(data[data.index(data.startIndex, offsetBy: offset + 2)])
                let d = UInt32(data[data.index(data.startIndex, offsetBy: offset + 3)])
                result.append((a << 24 | b << 16 | c << 8 | d, name))
            }
            offset += length
        }
        return result
    }

    private static func chunks(_ d: Data, size: Int) -> [Data] {
        guard size > 0, !d.isEmpty else { return [] }
        var out: [Data] = []
        var i = d.startIndex
        while i < d.endIndex {
            let j = d.index(i, offsetBy: size, limitedBy: d.endIndex) ?? d.endIndex
            out.append(d.subdata(in: i..<j))
            i = j
        }
        return out
    }

    // MARK: - Parsing de entrada

    struct IPInfo {
        var srcIP: UInt32 = 0; var dstIP: UInt32 = 0
        var proto: UInt8 = 0
        var sport: UInt16 = 0; var dport: UInt16 = 0
        var seq: UInt32 = 0; var ack: UInt32 = 0
        var flags: UInt8 = 0
        var payload = Data()
    }

    private static func parseIPv4(_ d: Data) -> IPInfo? {
        let s = d.startIndex
        guard d.count >= 20, d[s] >> 4 == 4 else { return nil }
        let ihl = Int(d[s] & 0x0F) * 4
        guard ihl >= 20, d.count >= ihl else { return nil }
        func be16(_ off: Int) -> UInt16 {
            let a = d.index(s, offsetBy: off); let b = d.index(s, offsetBy: off + 1)
            return (UInt16(d[a]) << 8) | UInt16(d[b])
        }
        func be32(_ off: Int) -> UInt32 {
            return (UInt32(d[d.index(s, offsetBy: off)]) << 24) | (UInt32(d[d.index(s, offsetBy: off + 1)]) << 16) | (UInt32(d[d.index(s, offsetBy: off + 2)]) << 8) | UInt32(d[d.index(s, offsetBy: off + 3)])
        }
        var p = IPInfo()
        p.proto = d[d.index(s, offsetBy: 9)]
        p.srcIP = be32(ihl + 12)
        p.dstIP = be32(ihl + 16)
        if p.proto == 6 || p.proto == 17 {
            guard d.count >= ihl + 4 else { return nil }
            p.sport = be16(ihl); p.dport = be16(ihl + 2)
            if p.proto == 6 {
                guard d.count >= ihl + 20 else { return nil }
                p.seq = be32(ihl + 4); p.ack = be32(ihl + 8)
                p.flags = d[d.index(s, offsetBy: ihl + 13)]
            }
        }
        p.payload = d.subdata(in: d.index(s, offsetBy: ihl)..<d.endIndex)
        return p
    }
}
