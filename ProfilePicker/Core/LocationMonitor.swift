import AppKit
import CoreLocation
import Foundation
import Observation

/// Tracks the Mac's geographic location on demand for location-based rules.
///
/// CoreLocation is only initialized when the user enables a location rule or requests their
/// current location in the rule editor, so users without location rules never see a prompt.
@Observable
final class LocationMonitor: NSObject {
    enum AuthorizationState: Equatable {
        case notDetermined
        case authorized
        case denied
        case restricted
    }

    private(set) var authorizationState: AuthorizationState = .notDetermined
    private(set) var currentLocation: GeoCoordinate?
    private(set) var lastUpdated: Date?
    private(set) var isLocating = false
    private(set) var lastError: String?

    @ObservationIgnored private var manager: CLLocationManager?
    @ObservationIgnored private var isMonitoring = false
    @ObservationIgnored private var pendingOneShot = false
    @ObservationIgnored private var pendingContinuations: [UUID: CheckedContinuation<GeoCoordinate?, Never>] = [:]

    /// Enables or disables background significant-location monitoring.
    func setMonitoringEnabled(_ enabled: Bool) {
        if enabled == isMonitoring {
            if enabled, authorizationState == .authorized, currentLocation == nil {
                manager?.requestLocation()
            }
            return
        }
        isMonitoring = enabled
        if enabled {
            let mgr = ensureManager()
            authorizationState = Self.mapStatus(mgr.authorizationStatus)
            switch authorizationState {
            case .authorized:
                mgr.startMonitoringSignificantLocationChanges()
                if currentLocation == nil {
                    mgr.requestLocation()
                }
            case .notDetermined:
                mgr.requestAlwaysAuthorization()
            case .denied, .restricted:
                break
            }
        } else {
            manager?.stopMonitoringSignificantLocationChanges()
            if !pendingOneShot {
                manager?.stopUpdatingLocation()
            }
        }
    }

    /// Refreshes the cached authorization state without prompting the user.
    func refreshAuthorizationStatus() {
        let mgr = ensureManager()
        authorizationState = Self.mapStatus(mgr.authorizationStatus)
    }

    /// Requests a single fresh location fix (prompting for permission if needed).
    func fetchCurrentLocation() async -> GeoCoordinate? {
        let mgr = ensureManager()
        authorizationState = Self.mapStatus(mgr.authorizationStatus)

        switch authorizationState {
        case .denied, .restricted:
            lastError = "Location access is turned off for Profile Picker in System Settings."
            return nil
        case .notDetermined:
            lastError = nil
            isLocating = true
            pendingOneShot = true
            mgr.requestAlwaysAuthorization()
        case .authorized:
            lastError = nil
            isLocating = true
            pendingOneShot = true
            mgr.requestLocation()
        }

        let token = UUID()
        return await withCheckedContinuation { continuation in
            pendingContinuations[token] = continuation
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                self?.timeoutRequest(token)
            }
        }
    }

    func openLocationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Internals

    private func ensureManager() -> CLLocationManager {
        if let manager { return manager }
        let mgr = CLLocationManager()
        mgr.desiredAccuracy = kCLLocationAccuracyHundredMeters
        mgr.distanceFilter = 50
        mgr.delegate = self
        manager = mgr
        authorizationState = Self.mapStatus(mgr.authorizationStatus)
        return mgr
    }

    private func timeoutRequest(_ token: UUID) {
        guard let continuation = pendingContinuations.removeValue(forKey: token) else { return }
        if pendingContinuations.isEmpty {
            isLocating = false
            pendingOneShot = false
        }
        if lastError == nil, currentLocation == nil {
            lastError = "Timed out waiting for macOS Location Services. Make sure Wi-Fi and Location Services are enabled."
        }
        continuation.resume(returning: currentLocation)
    }

    private func resolvePending(with coordinate: GeoCoordinate?) {
        let waiting = pendingContinuations
        pendingContinuations.removeAll()
        isLocating = false
        pendingOneShot = false
        for (_, continuation) in waiting {
            continuation.resume(returning: coordinate)
        }
    }

    private func handleAuthorizationChange(_ status: CLAuthorizationStatus) {
        authorizationState = Self.mapStatus(status)
        switch authorizationState {
        case .authorized:
            lastError = nil
            if isMonitoring {
                manager?.startMonitoringSignificantLocationChanges()
            }
            if pendingOneShot || (isMonitoring && currentLocation == nil) {
                manager?.requestLocation()
            }
        case .denied, .restricted:
            if pendingOneShot {
                lastError = "Location access is turned off for Profile Picker in System Settings."
            }
            resolvePending(with: nil)
        case .notDetermined:
            break
        }
    }

    private func handleLocationUpdate(_ coordinate: GeoCoordinate, timestamp: Date) {
        currentLocation = coordinate
        lastUpdated = timestamp
        lastError = nil
        resolvePending(with: coordinate)
    }

    private func handleLocationError(message: String, isLocationUnknown: Bool, isDenied: Bool) {
        if isLocationUnknown { return }
        if isDenied {
            authorizationState = .denied
            lastError = "Location access is turned off for Profile Picker in System Settings."
        } else {
            lastError = "Could not determine your location: \(message)"
        }
        logger.error("Location error: \(message, privacy: .public)")
        resolvePending(with: nil)
    }

    private static func mapStatus(_ status: CLAuthorizationStatus) -> AuthorizationState {
        switch status {
        case .authorizedAlways:
            return .authorized
        case .denied:
            return .denied
        case .restricted:
            return .restricted
        case .notDetermined:
            return .notDetermined
        default:
            return .notDetermined
        }
    }
}

extension LocationMonitor: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            self?.handleAuthorizationChange(status)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        let coordinate = GeoCoordinate(
            latitude: latest.coordinate.latitude,
            longitude: latest.coordinate.longitude
        )
        let timestamp = latest.timestamp
        Task { @MainActor [weak self] in
            self?.handleLocationUpdate(coordinate, timestamp: timestamp)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let clError = error as? CLError
        let isLocationUnknown = clError?.code == .locationUnknown
        let isDenied = clError?.code == .denied
        let message = error.localizedDescription
        Task { @MainActor [weak self] in
            self?.handleLocationError(message: message, isLocationUnknown: isLocationUnknown, isDenied: isDenied)
        }
    }
}
