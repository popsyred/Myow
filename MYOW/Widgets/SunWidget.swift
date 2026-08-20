import SwiftUI

/// Sunrise, sunset and the moon phase — all of it arithmetic.
///
/// The cheapest widget in the app: no network, no files, no system calls. It
/// only wakes up to re-word "in 3 hours", and could honestly do with less.
@Observable
@MainActor
final class SunModel: WidgetModel, Configurable {
    var latitude = 48.8566
    var longitude = 2.3522
    var place = "Paris"
    var now = Date()

    override var refresh: Refresh { .seconds(900) }

    func configure(_ placement: Placement) {
        latitude = Double(placement.options["lat"] ?? "") ?? 48.8566
        longitude = Double(placement.options["lon"] ?? "") ?? 2.3522
        place = placement.options["place"] ?? "Paris"
        now = Date()
    }

    override func tick() async { now = Date() }

    var sunrise: Date? { Self.solarEvent(.rise, now, latitude, longitude) }
    var sunset: Date? { Self.solarEvent(.set, now, latitude, longitude) }

    /// Whichever comes next, and how it should be labelled.
    var next: (label: String, date: Date)? {
        let events = [("Sunrise", sunrise), ("Sunset", sunset)]
            .compactMap { name, date in date.map { (name, $0) } }
            .filter { $0.1 > now }
            .sorted { $0.1 < $1.1 }
        if let first = events.first { return first }
        // Both already happened today: tomorrow's sunrise is next.
        guard let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: now),
              let rise = Self.solarEvent(.rise, tomorrow, latitude, longitude)
        else { return nil }
        return ("Sunrise", rise)
    }

    var daylight: String? {
        guard let sunrise, let sunset, sunset > sunrise else { return nil }
        let minutes = Int(sunset.timeIntervalSince(sunrise) / 60)
        return "\(minutes / 60)h \(minutes % 60)m of daylight"
    }

    // MARK: - Moon

    /// Fraction through the synodic month, 0 and 1 being new moon.
    var moonPhase: Double {
        let synodic = 29.530588853
        // A known new moon: 2000-01-06 18:14 UTC.
        let age = (Self.julian(now) - 2451550.1).truncatingRemainder(dividingBy: synodic)
        return (age < 0 ? age + synodic : age) / synodic
    }

    var moonName: String {
        switch moonPhase {
        case ..<0.03, 0.97...: "New moon"
        case ..<0.22: "Waxing crescent"
        case ..<0.28: "First quarter"
        case ..<0.47: "Waxing gibbous"
        case ..<0.53: "Full moon"
        case ..<0.72: "Waning gibbous"
        case ..<0.78: "Last quarter"
        default: "Waning crescent"
        }
    }

    var moonSymbol: String {
        switch moonPhase {
        case ..<0.03, 0.97...: "moonphase.new.moon"
        case ..<0.22: "moonphase.waxing.crescent"
        case ..<0.28: "moonphase.first.quarter"
        case ..<0.47: "moonphase.waxing.gibbous"
        case ..<0.53: "moonphase.full.moon"
        case ..<0.72: "moonphase.waning.gibbous"
        case ..<0.78: "moonphase.last.quarter"
        default: "moonphase.waning.crescent"
        }
    }

    // MARK: - The sunrise equation

    nonisolated private static func julian(_ date: Date) -> Double {
        date.timeIntervalSince1970 / 86400 + 2440587.5
    }

    /// The standard sunrise equation, to the minute. Good enough for a widget,
    /// and it needs no data at all — which is the point.
    nonisolated private static func solarEvent(
        _ event: Event, _ date: Date, _ latitude: Double, _ longitude: Double
    ) -> Date? {
        let rad = Double.pi / 180
        let n = (julian(date) - 2451545.0 + 0.0008).rounded(.down)
        let meanSolarNoon = n - longitude / 360

        let anomaly = (357.5291 + 0.98560028 * meanSolarNoon)
            .truncatingRemainder(dividingBy: 360)
        let center = 1.9148 * sin(anomaly * rad)
            + 0.0200 * sin(2 * anomaly * rad)
            + 0.0003 * sin(3 * anomaly * rad)
        let ecliptic = (anomaly + center + 180 + 102.9372)
            .truncatingRemainder(dividingBy: 360)

        let transit = 2451545.0 + meanSolarNoon
            + 0.0053 * sin(anomaly * rad) - 0.0069 * sin(2 * ecliptic * rad)
        let declination = asin(sin(ecliptic * rad) * sin(23.44 * rad))

        // -0.833° accounts for refraction and the sun's disc.
        let cosHourAngle = (sin(-0.833 * rad) - sin(latitude * rad) * sin(declination))
            / (cos(latitude * rad) * cos(declination))
        // Polar day or polar night: there is no sunrise to report.
        guard cosHourAngle >= -1, cosHourAngle <= 1 else { return nil }

        let hourAngle = acos(cosHourAngle) / rad
        let julianDay = event == .rise ? transit - hourAngle / 360 : transit + hourAngle / 360
        return Date(timeIntervalSince1970: (julianDay - 2440587.5) * 86400)
    }
}

/// At file scope so its `Equatable` conformance isn't main-actor isolated —
/// the solar maths runs anywhere.
private nonisolated enum Event { case rise, set }

enum SunWidget {
    static let kind = WidgetKind.of(
        "sun", "Sun & Moon", icon: "sun.horizon",
        detail: "Sunrise, sunset and tonight's moon. No network — it's pure arithmetic.",
        cadence: "Every 15 minutes", category: "Info",
        size: CGSize(width: 220, height: 130),
        model: { SunModel() }
    ) { model in
        VStack(alignment: .leading, spacing: 5) {
            Caption(text: model.place)

            if let next = model.next {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: next.label == "Sunrise" ? "sunrise.fill" : "sunset.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.orange)
                    Text(next.date, format: .dateTime.hour().minute())
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text(next.label)
                        .font(.system(size: 11)).foregroundStyle(Theme.secondary)
                }
            } else {
                Text("Polar day or night")
                    .font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }

            if let daylight = model.daylight {
                Text(daylight).font(.system(size: 10)).foregroundStyle(Theme.tertiary)
            }

            Divider().opacity(0.35)

            HStack(spacing: 6) {
                Image(systemName: model.moonSymbol).font(.system(size: 13))
                Text(model.moonName).font(.system(size: 11))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.secondary)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
