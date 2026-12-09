import Foundation

/// USD per 1M tokens for one model.
public struct ModelPrice: Equatable, Sendable {
    public let input: Double
    public let cachedInput: Double
    public let output: Double

    public init(input: Double, cachedInput: Double, output: Double) {
        self.input = input
        self.cachedInput = cachedInput
        self.output = output
    }
}

/// Token counts of one call or one run. `input` counts every input token, cached ones included; `cached` is the cached part.
public struct TokenUsage: Equatable, Sendable {
    public var input: Int
    public var cached: Int
    public var output: Int

    public init(input: Int = 0, cached: Int = 0, output: Int = 0) {
        self.input = input
        self.cached = cached
        self.output = output
    }

    public static let zero = TokenUsage()
    public var total: Int { input + output }

    public static func + (a: TokenUsage, b: TokenUsage) -> TokenUsage {
        TokenUsage(input: a.input + b.input, cached: a.cached + b.cached, output: a.output + b.output)
    }
}

/// Model prices copied from codex-server (`data/models.json`, the owner's model catalogue).
/// The lab keeps its own copy at `~/.soul-lab/models.json` and refreshes it whenever the codex-server file is newer.
public struct PriceBook: Sendable {
    public let prices: [String: ModelPrice]
    public let checkedOn: String

    public init(prices: [String: ModelPrice], checkedOn: String = "") {
        self.prices = prices
        self.checkedOn = checkedOn
    }

    public static let empty = PriceBook(prices: [:])
    public static let sourceURL = URL(fileURLWithPath: NSHomeDirectory() + "/Desktop/workspace/personal/codex-server/data/models.json")

    /// Reads `models[].specs.api_price` of a codex-server `models.json`.
    public static func parse(_ data: Data) -> PriceBook {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = obj["models"] as? [[String: Any]] else { return .empty }
        var prices: [String: ModelPrice] = [:]
        for m in models {
            guard let id = m["id"] as? String,
                  let price = (m["specs"] as? [String: Any])?["api_price"] as? [String: Any],
                  let input = number(price["input_per_million"]),
                  let output = number(price["output_per_million"]) else { continue }
            let cached = number(price["cached_input_per_million"]) ?? input
            prices[id] = ModelPrice(input: input, cachedInput: cached, output: output)
        }
        return PriceBook(prices: prices, checkedOn: obj["checked_on"] as? String ?? "")
    }

    private static func number(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let n = v as? NSNumber { return n.doubleValue }
        return nil
    }

    /// Copies the codex-server catalogue into the lab when it is newer (or the lab has none), then reads the lab copy.
    public static func load(paths: LabPaths, source: URL = sourceURL) -> PriceBook {
        let local = paths.modelsCatalogURL
        let fm = FileManager.default
        if fm.fileExists(atPath: source.path) {
            let srcDate = (try? fm.attributesOfItem(atPath: source.path)[.modificationDate] as? Date) ?? .distantPast
            let localDate = (try? fm.attributesOfItem(atPath: local.path)[.modificationDate] as? Date) ?? .distantPast
            if !fm.fileExists(atPath: local.path) || srcDate > localDate, let data = fm.contents(atPath: source.path) {
                try? paths.ensureDirectories()
                try? data.write(to: local, options: .atomic)
            }
        }
        guard let data = fm.contents(atPath: local.path) else { return .empty }
        return parse(data)
    }

    /// Finds the catalogue entry for a CLI model id: full ids, the old Claude aliases, and agy ids that carry an effort suffix
    /// (`gemini-4-hydrogen-high` → `gemini-4-hydrogen`, `claude-sonnet-5-5-medium` → `claude-sonnet-5-5`).
    public func price(for model: String) -> ModelPrice? {
        var id = WorkerAdapter.normalizedModelID(model.lowercased(), provider: .claude)
        if let p = prices[id] { return p }
        for suffix in ["-low", "-medium", "-high", "-xhigh", "-max"] where id.hasSuffix(suffix) {
            id = String(id.dropLast(suffix.count))
            break
        }
        return prices[id]
    }

    /// Cost in USD, or nil when the model has no price in the catalogue.
    public func cost(model: String, usage: TokenUsage) -> Double? {
        guard let p = price(for: model) else { return nil }
        let cached = min(usage.cached, usage.input)
        let fresh = usage.input - cached
        return (Double(fresh) * p.input + Double(cached) * p.cachedInput + Double(usage.output) * p.output) / 1_000_000
    }
}

public extension Double {
    /// `$0.0042`, `$1.27`: small amounts keep four decimals so a cheap call does not read as zero.
    var usdText: String {
        if self == 0 { return "$0" }
        return self < 0.1 ? String(format: "$%.4f", self) : String(format: "$%.2f", self)
    }
}
