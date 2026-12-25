import SwiftUI

struct FlightRequest: Identifiable {
    let id = UUID()
    var from = ""
    var to = ""
    var departure = Calendar.current.date(byAdding: .day, value: 7, to: Date())!
    var returning = Calendar.current.date(byAdding: .day, value: 14, to: Date())!
    var roundTrip = true
    var passengers = 1
    var source = ""
    var datesChecked = false
    var safari = false
    var assumed = ""

    static func parse(_ raw: String) -> Self? {
        let line = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.range(of: #"^(?:(?:can you |please )?(?:search(?: for)?|show(?: me)?|look (?:up|for)|find(?: me)?|compare|check|i (?:want|need)(?: to find)?) )?(?:(?:the |a |cheap |cheapest |return |round[- ]trip |direct |one[- ]way |nonstop )*)flights?\b"#, options: .regularExpression) != nil else { return nil }
        var result = FlightRequest()
        result.source = raw
        result.roundTrip = !line.contains("one way") && !line.contains("one-way")
        func city(_ key: String) -> String {
            guard let start = line.range(of: " " + key + " ") else { return "" }
            let tail = String(line[start.upperBound...])
            let end = tail.range(of: #"\s+(?:from|to|on|for|this|tomorrow|today|in|next|leaving|departing|returning|one|round|with|anytime|any time|whenever|sometime|cheapest|during|around|between|before|after|by|at|\d)\b|[,.?!]"#, options: .regularExpression)?.lowerBound ?? tail.endIndex
            let name = String(tail[..<end]).trimmingCharacters(in: .whitespaces)
            return name.count == 3 ? name.uppercased() : name.capitalized
        }
        result.to = city("to")
        result.from = city("from")
        result.datesChecked = true
        result.assumed = result.applyDates(line)
        return result
    }


    /// Country or region names people use for "where": the usual big airport city.
    static let hubs = ["thailand": "Bangkok", "vietnam": "Hanoi", "spain": "Madrid", "japan": "Tokyo", "france": "Paris", "italy": "Rome", "portugal": "Lisbon", "germany": "Berlin", "uk": "London", "united kingdom": "London", "england": "London", "usa": "New York", "us": "New York", "united states": "New York", "america": "New York", "canada": "Toronto", "mexico": "Mexico City", "brazil": "Sao Paulo", "argentina": "Buenos Aires", "australia": "Sydney", "new zealand": "Auckland", "india": "Delhi", "china": "Beijing", "south korea": "Seoul", "korea": "Seoul", "indonesia": "Jakarta", "philippines": "Manila", "malaysia": "Kuala Lumpur", "cambodia": "Phnom Penh", "greece": "Athens", "turkey": "Istanbul", "egypt": "Cairo", "morocco": "Casablanca", "netherlands": "Amsterdam", "ireland": "Dublin", "switzerland": "Zurich", "austria": "Vienna", "poland": "Warsaw", "sweden": "Stockholm", "norway": "Oslo", "denmark": "Copenhagen", "finland": "Helsinki", "czech republic": "Prague", "hungary": "Budapest", "colombia": "Bogota", "peru": "Lima", "chile": "Santiago", "south africa": "Johannesburg", "kenya": "Nairobi", "uae": "Dubai", "singapore": "Singapore", "bali": "Denpasar"]
    static func hub(_ name: String) -> String {
        let key = name.lowercased().trimmingCharacters(in: .whitespaces)
        return hubs[key] ?? (name.count == 3 ? name.uppercased() : name.capitalized)
    }

    /// Reads the dates people actually say. Anything unstated gets a sensible default that the reply spells out.
    mutating func applyDates(_ line: String) -> String {
        let cal = Calendar.current, today = cal.startOfDay(for: Date())
        func day(_ n: Int) -> Date { cal.date(byAdding: .day, value: n, to: today)! }
        var start = day(30), note = "no dates given, so I picked about a month out, which is usually cheaper"
        let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        if line.contains("tomorrow") { start = day(1); note = "tomorrow" }
        else if line.contains("today") { start = day(0); note = "today" }
        else if line.contains("next week") { start = day(7); note = "next week" }
        else if line.contains("next month") { start = day(30); note = "next month" }
        else if line.contains("this weekend") {
            let wd = cal.component(.weekday, from: today)
            start = day((7 - wd) % 7 == 0 ? 7 : (7 - wd)); note = "this weekend"
        } else if let m = line.range(of: #"\b(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?(?: (\d{1,2}))?\b"#, options: .regularExpression) {
            let word = String(line[m]), idx = months.firstIndex { word.hasPrefix($0) }! + 1
            let dayNum = Int(word.split(separator: " ").last.flatMap { String($0) } ?? "") ?? 15
            var c = cal.dateComponents([.year], from: today); c.month = idx; c.day = min(max(dayNum, 1), 28)
            if let d = cal.date(from: c) { start = d < today ? cal.date(byAdding: .year, value: 1, to: d)! : d; note = "around " + word }
        }
        departure = start
        var stay = 7
        if let m = line.range(of: #"(\d{1,2}) ?(day|night|week)"#, options: .regularExpression) {
            let t = String(line[m]); let n = Int(t.prefix { $0.isNumber }) ?? 7
            stay = t.contains("week") ? n * 7 : n
        }
        returning = cal.date(byAdding: .day, value: stay, to: start)!
        return note
    }

    var ready: Bool {
        let cities = [from, to].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return datesChecked && cities.allSatisfy { $0.count >= 2 && $0.count <= 80 } &&
            cities[0].lowercased() != cities[1].lowercased() &&
            departure >= Calendar.current.startOfDay(for: .now) &&
            (!roundTrip || returning >= Calendar.current.startOfDay(for: departure))
    }

    var query: String {
        let date = DateFormatter()
        date.calendar = Calendar(identifier: .gregorian)
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "yyyy-MM-dd"
        let trip = roundTrip ? " returning " + date.string(from: returning) : " one way"
        return "Flights from \(from) to \(to) on \(date.string(from: departure))\(trip) for \(passengers) adult" + (passengers == 1 ? "" : "s")
    }

    var url: URL {
        var c = URLComponents(string: "https://www.google.com/travel/flights")!
        c.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "hl", value: "en")]
        return c.url!
    }

    func report(url: URL, text: String) throws -> String {
        guard url.scheme == "https", ["www.google.com", "google.com"].contains(url.host ?? ""),
              url.path.hasPrefix("/travel/flights") else {
            throw ActionError("Bring the Google Flights results tab to the front. Complete any consent or sign-in steps yourself.")
        }
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let joined = lines.joined(separator: " ").lowercased()
        guard let origin = joined.range(of: from.lowercased()), joined[origin.upperBound...].contains(to.lowercased()) else {
            throw ActionError("I couldn’t match the requested route in the visible results.")
        }
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "MMM d"
        let dates = roundTrip ? [departure, returning] : [departure]
        guard dates.allSatisfy({ joined.contains(date.string(from: $0).lowercased()) }),
              joined.contains(roundTrip ? "round trip" : "one way") else {
            throw ActionError("I couldn’t verify the displayed dates and trip type. Check the browser filters.")
        }
        var offers = [String]()
        let price = #"^(?:[$€£]\s*\d[\d,.]*|\d[\d,.]*\s*(?:USD|EUR|GBP|€|£))$"#
        for i in lines.indices where i >= 4 && i + 2 < lines.count {
            guard lines[i].range(of: price, options: .regularExpression) != nil,
                  lines[i-1].range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil,
                  lines[i-3].range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil,
                  [lines[i-4], lines[i-2]].allSatisfy({ $0.range(of: #"^\d{1,2}:\d{2}"#, options: .regularExpression) != nil }) else { continue }
            let details = lines[i+2].replacingOccurrences(of: #"(?i)^(nonstop|direct|\d+ stops?)(?=\d)"#, with: "$1 · ", options: .regularExpression)
                .replacingOccurrences(of: #"(min|hr)(?=[A-Za-z])"#, with: "$1 · ", options: .regularExpression)
            guard details.count < 240, details.range(of: #"(?i)^(nonstop|direct|\d+ stops?)"#, options: .regularExpression) != nil else { continue }
            let snippet = "\(lines[i]) \(lines[i+1])  •  \(lines[i-3]) \(lines[i-4]) → \(lines[i-1]) \(lines[i-2])\n\(details)"
            if !offers.contains(snippet) { offers.append(snippet) }
            if offers.count == 3 { break }
        }
        guard !offers.isEmpty else { throw ActionError("No matching flight rows with times, stops and prices were visible. Check the dates and filters, then try again.") }
        return ([query, "Visible excerpts • " + Date().formatted(), "Check dates, passenger count and fares on the site before booking."] + offers + [url.absoluteString]).joined(separator: "\n\n")
    }
}

struct ActionError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct FlightForm: View {
    @State var trip: FlightRequest
    let submit: (FlightRequest) -> Void
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("Search flights", systemImage: "airplane").font(.title2.weight(.semibold))
            Text(trip.source).foregroundStyle(.secondary).lineLimit(3)
            HStack {
                TextField("Departure city or airport", text: $trip.from)
                Image(systemName: "arrow.right")
                TextField("Destination", text: $trip.to)
            }.textFieldStyle(.roundedBorder)
            HStack {
                Picker("Trip", selection: $trip.roundTrip) {
                    Text("Return").tag(true)
                    Text("One way").tag(false)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 185)
                Spacer()
                Stepper("Adults  \(trip.passengers)", value: $trip.passengers, in: 1...9)
            }
            DatePicker("Depart", selection: $trip.departure, in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date)
            if trip.roundTrip {
                DatePicker("Return", selection: $trip.returning, in: Calendar.current.startOfDay(for: trip.departure)..., displayedComponents: .date)
            }
            Toggle("I’ve checked the suggested dates and passenger count", isOn: $trip.datesChecked)
            Picker("Open in", selection: $trip.safari) {
                Text("Safari").tag(true)
                Text("NOCA browser").tag(false)
            }
            Text("Google Flights receives the search details. Verify the filters on the results page.").font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Search Google Flights") { dismiss(); submit(trip) }.keyboardShortcut(.defaultAction).disabled(!trip.ready)
            }
        }.padding(26).frame(width: 500)
    }
}
