import Foundation

/// ExtendedVersionUnlock — camada de desbloqueio de versões estendidas.
///
/// Libera versões cobertas pelo 3105 free path + builds estendidos deste projeto.
/// É consultado por ExploitSupportPolicy.isSupported.
enum ExtendedVersionUnlock {
    static let extendedIOS16Range = "16.0–16.7.x"
    static let extendedIOS18Range = "18.0–18.7.10"
    static let extendedIOS26Range = "26.0–26.7.2"
    static let extendedIOS27Range = "27.0–27.2.1 + 27.3 beta1"

    /// Retorna true se a versão deve ser liberada pela camada estendida (free path).
    static func isUnlocked(major: Int, minor: Int, patch: Int, build: String) -> Bool {
        guard minor >= 0, patch >= 0 else { return false }

        // iOS 16: qualquer patch até 16.7.x
        if major == 16 { return minor <= 7 }

        // iOS 17: até 17.7.x
        if major == 17 { return minor <= 7 }

        // iOS 18: até 18.7.10 (3105 tinha 18.7.1, estendido aqui)
        if major == 18 {
            return minor < 7 || (minor == 7 && patch <= 10)
        }

        // iOS 26: até 26.7.2
        if major == 26 {
            return minor < 7 || (minor == 7 && patch <= 2)
        }

        // iOS 27
        if major == 27 {
            if minor == 0 && patch == 0 {
                // builds beta verificados (3105 + este projeto)
                let verifiedBuilds: Set<String> = [
                    "24A5355q", "24A5355c",
                    "24A5370h", "24A5380h", "24A5390f"
                ]
                return verifiedBuilds.contains(build)
            }
            // 27.1 e 27.2: aceitar (beta)
            if minor == 1 || (minor == 2 && patch <= 1) { return true }
            // 27.3 beta 1 específico
            if minor == 3 && patch == 0 && build == "24C5037i" { return true }
            return false
        }

        return false
    }

    static func displaySummary() -> String {
        return "iOS 16.0–18.7.10 · 26.0–26.7.2 · 27.0–27.2.1 + 27.3β1 (free path)"
    }
}
