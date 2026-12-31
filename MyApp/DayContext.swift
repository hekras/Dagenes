import Foundation
import EventKit
import CoreLocation
import MapKit
import WeatherKit

/// The template placeholders that are filled in from Apple's apps and services when a template is used:
///
/// - `{{calendar}}`: the day's events from the Calendar app, one line each (`- 09:00–10:00 Meeting (Office)`).
/// - `{{location}}`: where you are now, as a town and country (`Aarhus, Danmark`).
/// - `{{weather}}`: the weather where you are: now, for today's page; the day's forecast or history for
///   other days (from August 2021 until 10 days ahead), with the attribution Apple Weather asks for.
///
/// Each is only looked up (and permission only asked for) when the template has it. Anything that can't be
/// found (permission not given, no network) is left empty.
enum DayContext {
    static let placeholderNames: Set<String> = ["calendar", "location", "weather"]

    /// The values for the placeholders above that `template` uses, for the page of `date`.
    static func values(for template: String, date: Date) async -> [String: String] {
        let used = DiaryTemplates.placeholders(in: template).intersection(placeholderNames)
        guard !used.isEmpty else { return [:] }
        var values: [String: String] = [:]
        if used.contains("calendar") {
            values["calendar"] = await calendarText(for: date)
        }
        if used.contains("location") || used.contains("weather") {
            let location = await currentLocation()
            if used.contains("location") {
                values["location"] = await location.asyncMap(placeName) ?? ""
            }
            if used.contains("weather") {
                values["weather"] = await location.asyncMap { await weatherText(at: $0, on: date) } ?? ""
            }
        }
        return values
    }

    // MARK: - Calendar

    /// The day's events, one Markdown list line each, all-day events first. Empty if there are none or the
    /// calendar can't be read.
    private static func calendarText(for date: Date) async -> String {
        let store = EKEventStore()
        guard (try? await store.requestFullAccessToEvents()) == true else { return "" }
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: date)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return "" }
        let predicate = store.predicateForEvents(withStart: dayStart, end: dayEnd, calendars: nil)
        let events = store.events(matching: predicate).sorted {
            ($0.isAllDay ? 0 : 1, $0.startDate ?? dayStart) < ($1.isAllDay ? 0 : 1, $1.startDate ?? dayStart)
        }
        return events.map { event in
            let title = event.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var line = "- " + timeText(for: event, dayStart: dayStart, dayEnd: dayEnd) + " " + title
            if let place = event.location?.split(separator: "\n").first, !place.isEmpty {
                line += " (\(place))"
            }
            return line
        }
        .joined(separator: "\n")
    }

    /// "09:00–10:00", or "All day" for all-day events and events that last the whole day. An event that
    /// starts before or ends after the day shows "…" on that side.
    private static func timeText(for event: EKEvent, dayStart: Date, dayEnd: Date) -> String {
        guard let start = event.startDate, let end = event.endDate else { return "" }
        if event.isAllDay || (start <= dayStart && end >= dayEnd) {
            return String(localized: "All day:")
        }
        let format = Date.FormatStyle.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
        let from = start < dayStart ? "…" : start.formatted(format)
        let to = end > dayEnd ? "…" : end.formatted(format)
        return from + "–" + to
    }

    // MARK: - Location

    /// Where the device is now, or `nil` if location isn't allowed or can't be found within 15 seconds.
    private static func currentLocation() async -> CLLocation? {
        #if os(macOS)
        // The Mac has no service sessions: permission is asked for with a location manager.
        let manager = CLLocationManager()
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        defer { withExtendedLifetime(manager) {} }
        #endif
        return await withTaskGroup(of: CLLocation?.self) { group in
            group.addTask {
                #if os(iOS)
                // Asks for "while using the app" permission the first time, and keeps it while looking.
                let session = CLServiceSession(authorization: .whenInUse)
                defer { session.invalidate() }
                #endif
                do {
                    for try await update in CLLocationUpdate.liveUpdates() {
                        if let location = update.location {
                            return location
                        }
                        if update.authorizationDenied || update.authorizationDeniedGlobally || update.authorizationRestricted {
                            return nil
                        }
                    }
                } catch {}
                return nil
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(15))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// The town, with the country ("Aarhus C, Danmark"), or `nil`.
    private static func placeName(at location: CLLocation) async -> String? {
        guard let request = MKReverseGeocodingRequest(location: location),
              let item = try? await request.mapItems.first
        else { return nil }
        return item.addressRepresentations?.cityWithContext(.full) ?? item.name
    }

    // MARK: - Weather

    /// "3 °C, Partly Cloudy (−1 °C to 5 °C) · [Apple Weather](legal page)", or empty if there's no weather for
    /// that day. Apple Weather's terms ask for its name and a link to its legal page wherever its data is shown.
    private static func weatherText(at location: CLLocation, on date: Date) async -> String {
        let service = WeatherService.shared
        let calendar = Calendar.current
        let temperature = Measurement<UnitTemperature>.FormatStyle(
            width: .narrow,
            usage: .weather,
            numberFormatStyle: .number.precision(.fractionLength(0))
        )
        var parts: [String] = []
        do {
            if calendar.isDateInToday(date) {
                let (current, daily) = try await service.weather(for: location, including: .current, .daily)
                var text = current.temperature.formatted(temperature) + ", " + current.condition.description
                if let today = daily.forecast.first(where: { calendar.isDate($0.date, inSameDayAs: date) }) {
                    text += " (" + range(today, temperature) + ")"
                }
                parts.append(text)
            } else {
                let start = calendar.startOfDay(for: date)
                guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return "" }
                let daily = try await service.weather(for: location, including: .daily(startDate: start, endDate: end))
                guard let day = daily.forecast.first else { return "" }
                parts.append(day.condition.description + ", " + range(day, temperature))
            }
        } catch {
            return ""
        }
        if let attribution = try? await service.attribution {
            parts.append("[\(attribution.serviceName)](\(attribution.legalPageURL.absoluteString))")
        }
        return parts.joined(separator: " · ")
    }

    private static func range(_ day: DayWeather, _ style: Measurement<UnitTemperature>.FormatStyle) -> String {
        day.lowTemperature.formatted(style) + " – " + day.highTemperature.formatted(style)
    }
}

private extension Optional {
    func asyncMap<T>(_ transform: (Wrapped) async -> T?) async -> T? {
        guard let self else { return nil }
        return await transform(self)
    }
}
