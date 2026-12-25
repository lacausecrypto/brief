import Foundation

/// Tarifs Anthropic en $/M tokens (doc du 2026-12-10), vérifiés contre ccusage au centime près.
/// Écriture de cache : ×1,25 du prix d'entrée (TTL 5 min), ×2 (TTL 1 h). Mode fast : ×2.
enum UsagePricing {
    struct Rate: Sendable {
        let input: Double
        let output: Double
        let cacheRead: Double
    }

    /// À incrémenter si un tarif existant ou une règle change : force un re-scan complet, qui perd l'historique
    /// des transcripts déjà purgés par Claude Code. Inutile pour un nouveau modèle : `UsageStore.repriceUnpriced`.
    static let version = "3"

    static let rates: [String: Rate] = [
        "claude-fable-5-2": Rate(input: 8, output: 40, cacheRead: 0.20),
        "claude-opus-5-6": Rate(input: 4, output: 20, cacheRead: 0.20),
        "claude-sonnet-5-6": Rate(input: 2, output: 10, cacheRead: 0.10),
        "claude-opus-5-5": Rate(input: 4, output: 20, cacheRead: 0.20),
        "claude-sonnet-5-5": Rate(input: 2, output: 10, cacheRead: 0.10),
        "claude-haiku-5-5": Rate(input: 0.10, output: 0.50, cacheRead: 0.01),
        "claude-opus-4-7": Rate(input: 5, output: 25, cacheRead: 0.50),
    ]
    /// Seuil d'alerte du contexte relu par appel (le handoff du harnais est à 250k).
    static let contextWarning: Int64 = 220_000

    /// Économie d'un dollar de cache lu, par rapport au même volume facturé au prix d'entrée.
    /// Le rapport des prix vaut aussi pour le palier long de Haiku et le mode fast (mêmes multiplicateurs).
    static func cacheReadSavingsFactor(model: String) -> Double? {
        guard let r = rates[model], r.cacheRead > 0 else { return nil }
        return r.input / r.cacheRead - 1
    }

    /// Haiku 5.5 au-delà de 100K tokens de prompt.
    static let haikuLong = Rate(input: 0.50, output: 2.50, cacheRead: 0.05)

    struct Call: Sendable, Equatable {
        var input: Int64 = 0
        var cacheWrite5m: Int64 = 0
        var cacheWrite1h: Int64 = 0
        var cacheRead: Int64 = 0
        var output: Int64 = 0
        var fast = false

        var context: Int64 { input + cacheWrite5m + cacheWrite1h + cacheRead }
    }

    /// Coût par type de token, ou `nil` pour un modèle sans tarif connu (jamais 0 $ en silence).
    static func cost(model: String, call: Call) -> (input: Double, cacheWrite: Double, cacheRead: Double, output: Double)? {
        guard var rate = rates[model] else { return nil }
        if model == "claude-haiku-5-5" && call.context > 100_000 { rate = haikuLong }
        let m = (call.fast ? 2.0 : 1.0) / 1_000_000
        return (
            Double(call.input) * rate.input * m,
            (Double(call.cacheWrite5m) * 1.25 + Double(call.cacheWrite1h) * 2) * rate.input * m,
            Double(call.cacheRead) * rate.cacheRead * m,
            Double(call.output) * rate.output * m
        )
    }
}
