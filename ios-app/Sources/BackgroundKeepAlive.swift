import AVFoundation
import CoreLocation
import Foundation

final class BackgroundKeepAlive: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var liveCoordinate: CLLocationCoordinate2D?
    @Published var authStatus: CLAuthorizationStatus = .notDetermined

    private let locationManager = CLLocationManager()
    private var audioEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var isKeepingAlive = false
    private var interruptionObserver: NSObjectProtocol?

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = kCLDistanceFilterNone
        locationManager.pausesLocationUpdatesAutomatically = false
        authStatus = locationManager.authorizationStatus
    }

    deinit {
        if let observer = interruptionObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func requestLocationPermission() {
        switch locationManager.authorizationStatus {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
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
            locationManager.allowsBackgroundLocationUpdates = true
            locationManager.startUpdatingLocation()
        }
    }

    private func stopBackgroundLocationUpdates() {
        locationManager.allowsBackgroundLocationUpdates = false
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
                    guard let self, self.isKeepingAlive,
                          let info = note.userInfo,
                          let typeVal = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                          let type = AVAudioSession.InterruptionType(rawValue: typeVal),
                          type == .ended
                    else { return }
                    self.resumeSilentAudio()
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

            self.audioEngine = engine
            self.playerNode = player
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

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        DispatchQueue.main.async {
            self.authStatus = manager.authorizationStatus
            if manager.authorizationStatus == .authorizedWhenInUse {
                manager.requestAlwaysAuthorization()
                manager.startUpdatingLocation()
            } else if manager.authorizationStatus == .authorizedAlways {
                if self.isKeepingAlive {
                    manager.allowsBackgroundLocationUpdates = true
                }
                manager.startUpdatingLocation()
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        DispatchQueue.main.async {
            self.liveCoordinate = latest.coordinate
        }
    }
}
