import AppKit
import CoreLocation
import Foundation
import MapKit
import SwiftUI

struct HelperReply: Decodable {
    let success: Bool
    let changed: Bool?
    let message: String
}

struct PlaceResult: Decodable {
    let name: String
    let address: String
    let coordinate: CLLocationCoordinate2D
    private enum CodingKeys: String, CodingKey { case name, address = "display_name", latitude = "lat", longitude = "lon" }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decode(String.self, forKey: .name)
        address = try values.decode(String.self, forKey: .address)
        let latitude = try values.decode(String.self, forKey: .latitude)
        let longitude = try values.decode(String.self, forKey: .longitude)
        guard let lat = Double(latitude), let lon = Double(longitude),
              lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else {
            throw DecodingError.dataCorruptedError(forKey: .latitude, in: values, debugDescription: "The search result contains invalid coordinates.")
        }
        coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
}

@MainActor
final class LocationModel: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published var latitude = ""
    @Published var longitude = ""
    @Published var searchText = ""
    @Published var results: [PlaceResult] = []
    @Published var camera: MapCameraPosition = .automatic
    @Published var currentLocation: CLLocation?
    @Published var message = "Pick a point on the map or enter coordinates."
    @Published var busy = false
    @Published var searching = false
    @Published var verified = false
    @Published var hasApplied = false
    @Published var hasError = false
    private var searchCache: [String: [PlaceResult]] = [:]
    private var lastSearchAt = Date.distantPast
    private let manager = CLLocationManager()
    private var pendingPoint: CLLocation?
    private var pendingRestore = false
    private var operationStarted = Date.distantFuture
    private var initialCameraSet = false
    private var readingStarted = false
    private var appliedPoint: CLLocation?

    var selectedCoordinate: CLLocationCoordinate2D? {
        guard let lat = Double(latitude.trimmingCharacters(in: .whitespaces)),
              let lon = Double(longitude.trimmingCharacters(in: .whitespaces)),
              lat.isFinite, lon.isFinite, abs(lat) <= 90, abs(lon) <= 180 else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }

    var coordinateError: String? {
        if (!latitude.isEmpty || !longitude.isEmpty) && selectedCoordinate == nil {
            return "Latitude must be −90 to 90 and longitude −180 to 180."
        }
        return nil
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
        if let saved = UserDefaults.standard.array(forKey: "selectedCoordinate") as? [Double], saved.count == 2 {
            select(CLLocationCoordinate2D(latitude: saved[0], longitude: saved[1]), center: true)
        }
    }

    func startReading() {
        guard !readingStarted else { return }
        readingStarted = true
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if readingStarted && manager.authorizationStatus == .authorizedAlways {
            manager.startUpdatingLocation()
        }
    }

    func select(_ point: CLLocationCoordinate2D, center: Bool) {
        latitude = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), point.latitude)
        longitude = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), point.longitude)
        hasError = false
        verified = false
        let prefix = hasApplied ? "New location selected" : "Location selected"
        message = String(format: "%@: %.6f, %.6f. Click %@ System Location.", locale: Locale(identifier: "en_US_POSIX"),
            prefix, point.latitude, point.longitude, hasApplied ? "Update" : "Set")
        if center {
            camera = .region(MKCoordinateRegion(center: point, span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)))
            initialCameraSet = true
        }
    }

    func centerSelection() {
        if let point = selectedCoordinate { select(point, center: true) }
    }

    func centerSystemLocation() {
        guard let currentLocation else { return }
        camera = .region(MKCoordinateRegion(center: currentLocation.coordinate,
            span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)))
        initialCameraSet = true
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last, latest.horizontalAccuracy >= 0 else { return }
        if currentLocation == nil && operationStarted == Date.distantFuture {
            hasError = false
            message = "Pick a point on the map or enter coordinates."
        }
        currentLocation = latest
        if !initialCameraSet { centerSystemLocation() }
        verifyLatest()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        if (error as NSError).code == CLError.denied.rawValue && currentLocation == nil && !busy {
            message = "Allow GeoShift to read your location in System Settings so it can verify the system reading."
            hasError = true
        }
    }

    private func verifyLatest() {
        guard let currentLocation, currentLocation.timestamp >= operationStarted.addingTimeInterval(-1) else { return }
        if let pendingPoint, currentLocation.distance(from: pendingPoint) <= 25 {
            verified = true
            hasError = false
            message = "The system location has reached the selected point."
            self.pendingPoint = nil
        } else if pendingRestore {
            verified = true
            hasError = false
            message = "The original configuration is restored and a new system location was received."
            pendingRestore = false
        } else if verified, let appliedPoint, hasApplied,
                  currentLocation.distance(from: appliedPoint) > 25 {
            verified = false
            message = "The current system coordinates do not match the applied location. Check them or set the location again."
        }
    }

    func selectionDidChange() {
        guard !busy else { return }
        verified = false
        hasError = false
        if selectedCoordinate == nil { message = "Enter valid coordinates." }
        else { message = hasApplied ? "The new location is not applied yet. Click Update System Location." : "Location selected. Click Set System Location." }
    }

    func search() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, !searching else { return }
        let endpoint = UserDefaults.standard.string(forKey: "geocodingEndpoint") ?? "https://nominatim.openstreetmap.org/search"
        let cacheKey = endpoint + "|" + query
        if let cached = searchCache[cacheKey] { results = cached; return }
        guard var components = URLComponents(string: endpoint), components.scheme == "https", components.host != nil else {
            message = "The place search service address is invalid."; hasError = true; return
        }
        components.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "format", value: "jsonv2"),
            URLQueryItem(name: "limit", value: "6"), URLQueryItem(name: "accept-language", value: "en")]
        guard let url = components.url else { message = "Could not create the search request."; hasError = true; return }
        searching = true
        results = []
        Task {
            defer { searching = false }
            do {
                // The public service permits only manual searches, at most one per second.
                let delay = 1 - Date().timeIntervalSince(lastSearchAt)
                if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
                var request = URLRequest(url: url, timeoutInterval: 20)
                request.setValue("GeoShift/2.0 (macOS location utility)", forHTTPHeaderField: "User-Agent")
                lastSearchAt = Date()
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    throw NSError(domain: "PlaceSearch", code: (response as? HTTPURLResponse)?.statusCode ?? -1,
                        userInfo: [NSLocalizedDescriptionKey: "The place search service is temporarily unavailable."])
                }
                results = try JSONDecoder().decode([PlaceResult].self, from: data)
                searchCache[cacheKey] = results
                hasError = false
                if results.isEmpty { message = "No places found. Try another name or enter coordinates directly." }
            } catch {
                message = "Place search failed: \(error.localizedDescription)"
                hasError = true
            }
        }
    }

    func applySelection() {
        guard let point = selectedCoordinate, !busy else { return }
        camera = .region(MKCoordinateRegion(center: point, span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)))
        initialCameraSet = true
        UserDefaults.standard.set([point.latitude, point.longitude], forKey: "selectedCoordinate")
        perform(["action": "set", "latitude": point.latitude, "longitude": point.longitude], point: point)
    }

    func restoreOriginal() {
        guard !busy else { return }
        perform(["action": "restore"], point: nil)
    }

    private func perform(_ request: [String: Any], point: CLLocationCoordinate2D?) {
        guard let script = Bundle.main.path(forResource: "system_location", ofType: "py"),
              let data = try? JSONSerialization.data(withJSONObject: request, options: [.sortedKeys]),
              let requestText = String(data: data, encoding: .utf8) else {
            message = "The app files are incomplete. Rebuild the app."
            hasError = true
            return
        }
        busy = true
        verified = false
        hasError = false
        pendingPoint = nil
        pendingRestore = false
        operationStarted = Date()
        message = point == nil ? "Restoring the system location…" : "Setting the system location…"
        DispatchQueue.global(qos: .userInitiated).async {
            var authorizationStatus: Int32 = 0
            let raw = script.withCString { scriptPointer in
                requestText.withCString { requestPointer in
                    execute_location_request(scriptPointer, requestPointer, &authorizationStatus)
                }
            }
            let response = raw.map { String(cString: $0) }
            if let raw { free(raw) }
            let authorizationCode = authorizationStatus
            DispatchQueue.main.async {
                self.busy = false
                if authorizationCode != 0 {
                    self.message = authorizationCode == -60006 ? "Administrator authentication was canceled." : "Administrator authentication failed (\(authorizationCode))."
                    self.hasError = true
                    return
                }
                guard let response, let data = response.data(using: .utf8),
                      let reply = try? JSONDecoder().decode(HelperReply.self, from: data) else {
                    self.message = "No valid result was received. Click Restore Real Location and check the system location."
                    self.hasError = true
                    return
                }
                self.message = reply.message
                if !reply.success { self.hasError = true; return }
                if reply.changed == true {
                    if let point {
                        self.hasApplied = true
                        self.appliedPoint = CLLocation(latitude: point.latitude, longitude: point.longitude)
                        self.pendingPoint = self.appliedPoint
                        self.message = "Configuration applied. Waiting for the system location to be verified…"
                    } else {
                        self.hasApplied = false
                        self.appliedPoint = nil
                        self.pendingRestore = true
                        self.message = "Original configuration restored. Waiting for a new location reading…"
                    }
                    self.verifyLatest()
                }
            }
        }
    }
}

// The command-line macOS 27 SDK exposes SwiftUI.State as a macro but omits
// its plugin; use the public SwiftUICore property-wrapper spelling here.
private typealias MapPressDateState = SwiftUICore.State<Date?>
private typealias MapPressPointState = SwiftUICore.State<CGPoint?>
private typealias MapPressBoolState = SwiftUICore.State<Bool>

struct LocationPane: View {
    @ObservedObject var model: LocationModel
    @MapPressDateState private var mapPressStartedAt: Date?
    @MapPressPointState private var mapPressStartLocation: CGPoint?
    @MapPressBoolState private var mapPressMoved = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 330)
                .frame(maxHeight: .infinity)
            Divider()
            map
        }
        .frame(minWidth: 700, minHeight: 600)
        .onChange(of: model.latitude) { model.selectionDidChange() }
        .onChange(of: model.longitude) { model.selectionDidChange() }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    searchSection
                    coordinateSection
                    systemSection
                }
                .padding(20)
            }
            Divider()
            actionSection.padding(16)
        }
    }

    private var searchSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Search Places")
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("City, address, or landmark", text: $model.searchText)
                    .textFieldStyle(.plain)
                    .onSubmit { model.search() }
                    .accessibilityIdentifier("place-search")
                    .disabled(model.busy)
                if model.searching {
                    ProgressView().controlSize(.small)
                } else if !model.searchText.isEmpty {
                    Button { model.search() } label: { Image(systemName: "arrow.right.circle.fill") }
                        .buttonStyle(.plain)
                        .foregroundStyle(.tint)
                        .help("Search places")
                        .accessibilityLabel("Search places")
                        .disabled(model.busy)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color(nsColor: .separatorColor)))
            if !model.results.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(model.results.enumerated()), id: \.offset) { index, item in
                        if index > 0 { Divider().padding(.leading, 34) }
                        Button {
                            model.select(item.coordinate, center: true)
                            model.results = []
                        } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "mappin.circle").foregroundStyle(.red).padding(.top, 1)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name).fontWeight(.medium).lineLimit(1)
                                    Text(item.address).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(model.busy)
                    }
                }
                .cardBackground(cornerRadius: 10)
            }
            Link("Place search © OpenStreetMap", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                .font(.caption)
                .help("Search terms are sent to a global place search service. Your system location is not sent.")
        }
    }

    private var coordinateSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionTitle("Selected Coordinates")
                Spacer()
                Button("Show on Map") { model.centerSelection() }
                    .buttonStyle(.link)
                    .font(.callout)
                    .disabled(model.selectedCoordinate == nil)
            }
            VStack(spacing: 0) {
                coordinateField("Latitude", prompt: "−90 to 90", text: $model.latitude, identifier: "latitude-field")
                Divider().padding(.leading, 12)
                coordinateField("Longitude", prompt: "−180 to 180", text: $model.longitude, identifier: "longitude-field")
            }
            .cardBackground(cornerRadius: 10)
            if let error = model.coordinateError {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
    }

    private var systemSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionTitle("Current System Location")
                Spacer()
                Button("Show on Map") { model.centerSystemLocation() }
                    .buttonStyle(.link)
                    .font(.callout)
                    .disabled(model.currentLocation == nil)
            }
            HStack(spacing: 10) {
                Image(systemName: "location.fill").foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 2) {
                    if let location = model.currentLocation {
                        Text(String(format: "%.6f, %.6f", locale: Locale(identifier: "en_US_POSIX"), location.coordinate.latitude, location.coordinate.longitude))
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                            .accessibilityIdentifier("system-coordinate")
                        Text("Accuracy about \(Int(location.horizontalAccuracy)) m").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("Waiting for a location reading…").foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .cardBackground(cornerRadius: 10)
        }
    }

    private var actionSection: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                if model.busy {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: model.hasError ? "exclamationmark.triangle.fill" : model.verified ? "checkmark.circle.fill" : "info.circle")
                        .foregroundStyle(statusTint)
                }
                Text(model.message)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("operation-status")
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(statusTint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Button { model.applySelection() } label: {
                Text(model.hasApplied ? "Update System Location" : "Set System Location").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.busy || model.selectedCoordinate == nil)
            .accessibilityIdentifier("apply-location")
            Button { model.restoreOriginal() } label: {
                Text("Restore Real Location").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .disabled(model.busy)
            .accessibilityIdentifier("restore-location")
            Text("Changing the location requires administrator authentication. The setting stays after you close the window; click Restore Real Location when you are done.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var statusTint: Color {
        if model.hasError { return .orange }
        if model.verified { return .green }
        if model.busy { return .accentColor }
        return .gray
    }

    private var map: some View {
        ZStack(alignment: .topLeading) {
            MapReader { proxy in
                Map(position: $model.camera) {
                    UserAnnotation()
                    if let point = model.selectedCoordinate {
                        Annotation("Selected location", coordinate: point, anchor: .bottom) {
                            VStack(spacing: 1) {
                                Image(systemName: "mappin.circle.fill")
                                    .font(.system(size: 30, weight: .bold))
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, .red)
                                    .shadow(radius: 2)
                                Text("Selected location")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(.thinMaterial, in: Capsule())
                            }
                        }
                    }
                }
                .mapStyle(.standard)
                .mapControls { MapCompass(); MapScaleView() }
                .simultaneousGesture(SpatialTapGesture().onEnded { event in
                    if let point = proxy.convert(event.location, from: .local), !model.busy {
                        model.select(point, center: false)
                    }
                })
                // MapKit owns panning and zooming. A zero-distance drag observes
                // the same pointer stream without replacing those map gestures;
                // a press becomes a location pick only after it stays still.
                .simultaneousGesture(DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if mapPressStartedAt == nil {
                            mapPressStartedAt = value.time
                            mapPressStartLocation = value.startLocation
                            mapPressMoved = false
                        }
                        if hypot(value.translation.width, value.translation.height) > 24 {
                            mapPressMoved = true
                        }
                    }
                    .onEnded { value in
                        defer {
                            mapPressStartedAt = nil
                            mapPressStartLocation = nil
                            mapPressMoved = false
                        }
                        guard let startedAt = mapPressStartedAt,
                              let startLocation = mapPressStartLocation,
                              !mapPressMoved,
                              value.time.timeIntervalSince(startedAt) >= 0.35,
                              !model.busy,
                              let point = proxy.convert(startLocation, from: .local) else { return }
                        model.select(point, center: false)
                    })
                .disabled(model.busy)
                .accessibilityIdentifier("location-map")
            }
            if let point = model.selectedCoordinate {
                Label {
                    Text(String(format: "Selected %.6f, %.6f", locale: Locale(identifier: "en_US_POSIX"), point.latitude, point.longitude))
                        .font(.callout.weight(.semibold)).monospacedDigit()
                } icon: {
                    Image(systemName: "mappin.and.ellipse").foregroundStyle(.red)
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().stroke(.red.opacity(0.35), lineWidth: 1))
                .padding(14)
                .allowsHitTesting(false)
                .accessibilityIdentifier("selected-location-badge")
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
    }

    private func coordinateField(_ title: String, prompt: String, text: Binding<String>, identifier: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary).frame(width: 72, alignment: .leading)
            TextField(prompt, text: text)
                .textFieldStyle(.plain)
                .font(.system(.body, design: .monospaced))
                .accessibilityIdentifier(identifier)
                .disabled(model.busy)
                .onSubmit { model.centerSelection() }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }
}
