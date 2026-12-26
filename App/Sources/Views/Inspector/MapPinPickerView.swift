import CoreLocation
import DashCutCore
import MapKit
import SwiftUI

/// Interactive Kaohsiung map sheet for dropping a pin and reverse-geocoding it into
/// a district, Sanmin precinct classification, and formatted street address (`○○路○○號前`).
@MainActor
public struct MapPinPickerView: View {
    public static let defaultKaohsiungCenter = GeoCoordinate(
        latitude: 22.6396,
        longitude: 120.3140
    )

    @Environment(\.dismiss) private var dismiss

    @Binding public var lastCoordinate: GeoCoordinate?
    public let initialCoordinate: GeoCoordinate?
    public let onApply: @MainActor (ResolvedLocation) -> Void
    public let onCancel: (@MainActor () -> Void)?

    @State private var cameraPosition: MapCameraPosition
    @State private var selectedCoordinate: GeoCoordinate?
    @State private var resolvedLocation: ResolvedLocation?
    @State private var searchQuery: String = ""
    @State private var isSearching: Bool = false
    @State private var searchErrorMessage: String?
    @State private var isResolving: Bool = false
    @State private var geocodeTask: Task<Void, Never>?
    @State private var searchTask: Task<Void, Never>?

    private let resolver = LocationResolver()

    public init(
        lastCoordinate: Binding<GeoCoordinate?>,
        initialCoordinate: GeoCoordinate? = nil,
        onApply: @escaping @MainActor (ResolvedLocation) -> Void,
        onCancel: (@MainActor () -> Void)? = nil
    ) {
        self._lastCoordinate = lastCoordinate
        self.initialCoordinate = initialCoordinate
        self.onApply = onApply
        self.onCancel = onCancel

        let startCoordinate = initialCoordinate ?? lastCoordinate.wrappedValue ?? Self.defaultKaohsiungCenter
        let initialSpan = initialCoordinate != nil ? 0.008 : (lastCoordinate.wrappedValue != nil ? 0.02 : 0.06)
        self._cameraPosition = State(
            initialValue: .region(
                MKCoordinateRegion(
                    center: CLLocationCoordinate2D(
                        latitude: startCoordinate.latitude,
                        longitude: startCoordinate.longitude
                    ),
                    span: MKCoordinateSpan(latitudeDelta: initialSpan, longitudeDelta: initialSpan)
                )
            )
        )
        self._selectedCoordinate = State(initialValue: initialCoordinate)
    }

    public var body: some View {
        VStack(spacing: 0) {
            searchBar
            Divider()
            mapCanvas
            Divider()
            bottomStatusBar
        }
        .frame(width: 540, height: 420)
        .task {
            if let initialCoordinate {
                resolvePin(at: initialCoordinate)
            }
        }
        .onDisappear {
            geocodeTask?.cancel()
            searchTask?.cancel()
        }
    }

    // MARK: - Top Search Bar

    private var searchBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)

                TextField("搜尋高雄路名、路口或地標（例：民族一路、巨蛋）", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .onSubmit {
                        performSearch()
                    }

                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                        searchErrorMessage = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("清除搜尋關鍵字")
                }

                Button("前往") {
                    performSearch()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearching)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            if let searchErrorMessage {
                Text(searchErrorMessage)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Interactive Map

    private var mapCanvas: some View {
        ZStack(alignment: .topLeading) {
            MapReader { proxy in
                Map(position: $cameraPosition) {
                    if let pin = selectedCoordinate {
                        Marker(
                            resolvedLocation?.matchedAddress ?? "已選取地點",
                            coordinate: CLLocationCoordinate2D(
                                latitude: pin.latitude,
                                longitude: pin.longitude
                            )
                        )
                        .tint(.red)
                    }
                }
                .mapStyle(.standard)
                .mapControls {
                    MapCompass()
                    MapZoomStepper()
                    MapScaleView()
                }
                .onTapGesture { screenPoint in
                    guard let coordinate = proxy.convert(screenPoint, from: .local),
                          CLLocationCoordinate2DIsValid(coordinate) else {
                        return
                    }
                    let geo = GeoCoordinate(
                        latitude: coordinate.latitude,
                        longitude: coordinate.longitude
                    )
                    dropPin(at: geo, moveCamera: false)
                }
            }

            if selectedCoordinate == nil {
                Label("點擊地圖任意位置放置紅針", systemImage: "hand.tap")
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .padding(10)
            }
        }
    }

    // MARK: - Bottom Status Bar

    private var bottomStatusBar: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if isResolving {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在解析地址與轄區…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if let resolved = resolvedLocation {
                        if let district = resolved.district, !district.isEmpty {
                            Text(district)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                        }

                        if let precinct = resolved.precinctArea, !precinct.isEmpty {
                            Text(precinct)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    precinct.hasPrefix("三民")
                                        ? Color.blue.opacity(0.14)
                                        : Color.secondary.opacity(0.14),
                                    in: RoundedRectangle(cornerRadius: 4)
                                )
                        }

                        if resolved.isNearSanminBoundary {
                            Label("近三民一／二界線", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
                        }
                    } else {
                        Text("尚未選取地點")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let address = resolvedLocation?.matchedAddress, !address.isEmpty {
                    Text(address)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else if let pin = selectedCoordinate {
                    Text(String(format: "%.5f, %.5f", pin.latitude, pin.longitude))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("請搜尋地標或點擊地圖放置紅針")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 8) {
                Button("取消") {
                    onCancel?()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("套用此地點") {
                    applySelection()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(selectedCoordinate == nil || isResolving)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Actions

    private func dropPin(at coordinate: GeoCoordinate, moveCamera: Bool) {
        selectedCoordinate = coordinate
        lastCoordinate = coordinate
        if moveCamera {
            withAnimation(.easeInOut(duration: 0.25)) {
                cameraPosition = .region(
                    MKCoordinateRegion(
                        center: CLLocationCoordinate2D(
                            latitude: coordinate.latitude,
                            longitude: coordinate.longitude
                        ),
                        span: MKCoordinateSpan(latitudeDelta: 0.006, longitudeDelta: 0.006)
                    )
                )
            }
        }
        resolvePin(at: coordinate)
    }

    private func resolvePin(at coordinate: GeoCoordinate) {
        geocodeTask?.cancel()
        isResolving = true

        geocodeTask = Task {
            let result = await resolver.reverseGeocode(
                coordinate: coordinate,
                appendFrontSuffix: true
            )
            guard !Task.isCancelled else { return }
            self.resolvedLocation = result
            self.isResolving = false
        }
    }

    private func performSearch() {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        searchTask?.cancel()
        isSearching = true
        searchErrorMessage = nil

        let query = LocationResolver.buildSearchQuery(address: trimmed, cityHint: "高雄市")

        searchTask = Task {
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = query
            request.region = MKCoordinateRegion(
                center: CLLocationCoordinate2D(
                    latitude: Self.defaultKaohsiungCenter.latitude,
                    longitude: Self.defaultKaohsiungCenter.longitude
                ),
                span: MKCoordinateSpan(latitudeDelta: 0.35, longitudeDelta: 0.35)
            )

            do {
                let search = MKLocalSearch(request: request)
                let response = try await search.start()
                guard !Task.isCancelled else { return }

                if let item = response.mapItems.first,
                   CLLocationCoordinate2DIsValid(item.placemark.coordinate) {
                    let coord = GeoCoordinate(
                        latitude: item.placemark.coordinate.latitude,
                        longitude: item.placemark.coordinate.longitude
                    )
                    self.isSearching = false
                    self.dropPin(at: coord, moveCamera: true)
                } else {
                    self.isSearching = false
                    self.searchErrorMessage = "找不到符合「\(trimmed)」的地點，請嘗試其他路名或直接點擊地圖。"
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.isSearching = false
                self.searchErrorMessage = "搜尋失敗，請確認網路連線或直接點擊地圖選點。"
            }
        }
    }

    private func applySelection() {
        guard let selectedCoordinate else { return }
        lastCoordinate = selectedCoordinate
        let output = resolvedLocation ?? ResolvedLocation(coordinate: selectedCoordinate)
        onApply(output)
        dismiss()
    }
}
