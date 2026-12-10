import AVFoundation
import CoreLocation
import Foundation

@MainActor
final class BackgroundKeepAlive: NSObject, CLLocationManagerDelegate {
    var onCoordinateUpdate: ((CLLocationCoordinate2D) -> Void)?
    var onLocationSample: ((CLLocation) -> Void)?
    var onAuthorizationChange: ((CLAuthorizationStatus) -> Void)?

    private let locationManager = CLLocationManager()
    private var audioEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var isKeepingAlive = false
    private var interruptionObserver: NSObjectProtocol?
    private var refreshTask: Task<Void, Never>?

    var authorizationStatus: CLAuthorizationStatus {
        locationManager.authorizationStatus
    }

    var cachedRealLocation: CLLocation? {
        guard let location = locationManager.location,
              location.horizontalAccuracy > 0,
              location.sourceInformation?.isSimulatedBySoftware != true
        else { return nil }
        return location
    }

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = kCLDistanceFilterNone
        locationManager.activityType = .other
        locationManager.pausesLocationUpdatesAutomatically = false
    }

    deinit {
        refreshTask?.cancel()
        if let observer = interruptionObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func forceRefreshRealLocation() {
        refreshTask?.cancel()
        locationManager.stopUpdatingLocation()
        refreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            self.locationManager.activityType = .other
            self.locationManager.desiredAccuracy = kCLLocationAccuracyHundredMeters
            let auth = self.locationManager.authorizationStatus
            if auth == .authorizedAlways || auth == .authorizedWhenInUse {
                self.locationManager.startUpdatingLocation()
                self.locationManager.requestLocation()
            }
            try? await Task.sleep(for: .milliseconds(2500))
            guard !Task.isCancelled else { return }
            self.locationManager.desiredAccuracy = kCLLocationAccuracyBest
        }
    }

    func requestLocationPermission() {
        switch locationManager.authorizationStatus {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            locationManager.startUpdatingLocation()
            locationManager.requestAlwaysAuthorization()
        case .authorizedAlways:
            locationManager.startUpdatingLocation()
        default:
            break
        }
    }

    func setKeepAliveActive(_ active: Bool) {
        guard active != isKeepingAlive else { return }
        isKeepingAlive = active

        if active {
            startSilentAudio()
            startBackgroundLocationUpdates()
        } else {
            stopSilentAudio()
            stopBackgroundLocationUpdates()
        }
    }

    private func startBackgroundLocationUpdates() {
        requestLocationPermission()
        if locationManager.authorizationStatus == .authorizedAlways
            || locationManager.authorizationStatus == .authorizedWhenInUse
        {
            locationManager.activityType = .otherNavigation
            locationManager.allowsBackgroundLocationUpdates = true
            locationManager.startUpdatingLocation()
        }
    }

    private func stopBackgroundLocationUpdates() {
        locationManager.allowsBackgroundLocationUpdates = false
        locationManager.activityType = .other
        if locationManager.authorizationStatus == .authorizedAlways
            || locationManager.authorizationStatus == .authorizedWhenInUse
        {
            locationManager.startUpdatingLocation()
        }
    }

    private func startSilentAudio() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)

            if interruptionObserver == nil {
                interruptionObserver = NotificationCenter.default.addObserver(
                    forName: AVAudioSession.interruptionNotification,
                    object: session,
                    queue: .main
                ) { [weak self] note in
                    guard let info = note.userInfo,
                          let typeVal = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                          let type = AVAudioSession.InterruptionType(rawValue: typeVal),
                          type == .ended
                    else { return }
                    Task { @MainActor [weak self] in
                        self?.resumeSilentAudio()
                    }
                }
            }

            let engine = AVAudioEngine()
            let player = AVAudioPlayerNode()
            engine.attach(player)

            guard let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100)
            else { return }
            buffer.frameLength = 44_100

            engine.connect(player, to: engine.mainMixerNode, format: format)
            engine.mainMixerNode.outputVolume = 0.0
            try engine.start()
            player.scheduleBuffer(buffer, at: nil, options: .loops)
            player.play()

            audioEngine = engine
            playerNode = player
        } catch {
            // Silent audio failure is non-fatal; location updates continue.
        }
    }

    private func resumeSilentAudio() {
        guard isKeepingAlive else { return }
        stopSilentAudio()
        startSilentAudio()
    }

    private func stopSilentAudio() {
        playerNode?.stop()
        audioEngine?.stop()
        playerNode = nil
        audioEngine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.onAuthorizationChange?(status)
            if status == .authorizedWhenInUse {
                self.locationManager.requestAlwaysAuthorization()
                self.locationManager.startUpdatingLocation()
            } else if status == .authorizedAlways {
                if self.isKeepingAlive {
                    self.locationManager.allowsBackgroundLocationUpdates = true
                }
                self.locationManager.startUpdatingLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        let coordinate = latest.coordinate
        Task { @MainActor [weak self] in
            self?.onCoordinateUpdate?(coordinate)
            self?.onLocationSample?(latest)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Required delegate method when calling requestLocation(); transient CoreLocation errors are non-fatal.
    }
}
