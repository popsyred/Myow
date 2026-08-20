import SwiftUI

/// Weather from Open-Meteo.
///
/// Deliberately not WeatherKit: that needs a paid Apple Developer account, which
/// is a bad dependency for an open-source app. Open-Meteo needs no key at all.
@Observable
@MainActor
final class WeatherModel: WidgetModel, Configurable {
    var temperature: Double?
    var code = 0
    var place = "Paris"
    var failed = false

    override var refresh: Refresh { .seconds(900) }   // 15 minutes

    private var latitude = 48.8566
    private var longitude = 2.3522

    func configure(_ placement: Placement) {
        // Accept both "48.85" and "48,85" — a French keyboard produces the comma.
        func number(_ key: String) -> Double? {
            guard let raw = placement.options[key]?.replacingOccurrences(of: ",", with: "."),
                  !raw.isEmpty else { return nil }
            return Double(raw)
        }
        if let value = number("latitude") { latitude = value }
        if let value = number("longitude") { longitude = value }
        if let name = placement.options["place"], !name.isEmpty { place = name }
        run()   // refetch for the new location straight away
    }

    override func tick() async {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            .init(name: "latitude", value: String(latitude)),
            .init(name: "longitude", value: String(longitude)),
            .init(name: "current", value: "temperature_2m,weather_code"),
            .init(name: "timezone", value: "auto"),
        ]
        guard let url = components.url else { return }

        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let current = object?["current"] as? [String: Any]
            temperature = current?["temperature_2m"] as? Double
            code = current?["weather_code"] as? Int ?? 0
            failed = false
        } catch {
            // Keep showing the last good reading rather than blanking the widget.
            failed = true
        }
    }

    /// WMO weather codes → SF Symbols.
    var symbol: String {
        switch code {
        case 0:        "sun.max"
        case 1, 2:     "cloud.sun"
        case 3:        "cloud"
        case 45, 48:   "cloud.fog"
        case 51...57:  "cloud.drizzle"
        case 61...67:  "cloud.rain"
        case 71...77:  "cloud.snow"
        case 80...82:  "cloud.heavyrain"
        case 85, 86:   "cloud.snow"
        case 95...99:  "cloud.bolt.rain"
        default:       "thermometer.medium"
        }
    }
}

enum WeatherWidget {
    static let kind = WidgetKind.of(
        "weather", "Weather", icon: "cloud.sun",
        detail: "Current conditions from Open-Meteo. No API key needed.",
        cadence: "Every 15 minutes", category: "Info",
        size: CGSize(width: 190, height: 110),
        model: { WeatherModel() }
    ) { model in
        VStack(alignment: .leading, spacing: 4) {
            Caption(text: model.place)
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: model.symbol)
                    .font(.system(size: 24))
                    .symbolRenderingMode(.multicolor)
                if let temperature = model.temperature {
                    Text("\(Int(temperature.rounded()))°")
                        .font(.system(size: 34, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                } else {
                    Text("—").font(.system(size: 34, weight: .semibold, design: .rounded))
                }
            }
            if model.failed {
                Text("Offline").font(.system(size: 10)).foregroundStyle(Theme.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
