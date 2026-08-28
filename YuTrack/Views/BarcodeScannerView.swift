import AVFoundation
import SwiftUI
import UIKit

struct BarcodeScannerView: UIViewControllerRepresentable {
    let onCodeScanned: (String) -> Void
    let onError: (String) -> Void

    func makeUIViewController(context: Context) -> BarcodeScannerViewController {
        let viewController = BarcodeScannerViewController()
        viewController.onCodeScanned = onCodeScanned
        viewController.onError = onError
        return viewController
    }

    func updateUIViewController(_ uiViewController: BarcodeScannerViewController, context: Context) { }
}

final class BarcodeScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCodeScanned: ((String) -> Void)?
    var onError: ((String) -> Void)?

    private let captureSession = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "YuTrack.BarcodeScanner.session")
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var rotationCoordinator: Any?
    private var rotationObservation: NSKeyValueObservation?
    private var didScanCode = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        configureSession()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        startSession()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopSession()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updatePreviewLayoutAndOrientation()
    }

    override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        coordinator.animate(alongsideTransition: { [weak self] _ in
            self?.updatePreviewLayoutAndOrientation()
        }, completion: { [weak self] _ in
            self?.updatePreviewLayoutAndOrientation()
        })
    }

    private func configureSession() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard let device = AVCaptureDevice.default(for: .video) else {
                self.reportError(String(localized: "Keine Kamera verfügbar."))
                return
            }

            do {
                let input = try AVCaptureDeviceInput(device: device)
                guard self.captureSession.canAddInput(input) else {
                    self.reportError(String(localized: "Die Kamera konnte nicht gestartet werden."))
                    return
                }
                self.captureSession.addInput(input)
            } catch {
                self.reportError(String(localized: "Die Kamera konnte nicht geöffnet werden."))
                return
            }

            let metadataOutput = AVCaptureMetadataOutput()
            guard self.captureSession.canAddOutput(metadataOutput) else {
                self.reportError(String(localized: "Barcodes können auf diesem Gerät nicht gelesen werden."))
                return
            }

            self.captureSession.addOutput(metadataOutput)
            metadataOutput.setMetadataObjectsDelegate(self, queue: .main)
            metadataOutput.metadataObjectTypes = Self.supportedCodeTypes.filter {
                metadataOutput.availableMetadataObjectTypes.contains($0)
            }

            DispatchQueue.main.async {
                let layer = AVCaptureVideoPreviewLayer(session: self.captureSession)
                layer.videoGravity = .resizeAspectFill
                layer.frame = self.view.bounds
                self.view.layer.insertSublayer(layer, at: 0)
                self.previewLayer = layer
                self.configurePreviewRotation(for: device, previewLayer: layer)
                self.addOverlay()
            }
        }
    }

    private func startSession() {
        sessionQueue.async { [weak self] in
            guard let self, !self.captureSession.isRunning else { return }
            self.didScanCode = false
            self.captureSession.startRunning()
        }
    }

    private func stopSession() {
        sessionQueue.async { [weak self] in
            guard let self, self.captureSession.isRunning else { return }
            self.captureSession.stopRunning()
        }
    }

    private func configurePreviewRotation(for device: AVCaptureDevice, previewLayer: AVCaptureVideoPreviewLayer) {
        guard #available(iOS 17.0, *) else { return }

        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        rotationCoordinator = coordinator
        rotationObservation = coordinator.observe(
            \.videoRotationAngleForHorizonLevelPreview,
            options: [.initial, .new]
        ) { [weak self] coordinator, _ in
            DispatchQueue.main.async {
                self?.applyPreviewRotationAngle(coordinator.videoRotationAngleForHorizonLevelPreview)
            }
        }
    }

    private func updatePreviewLayoutAndOrientation() {
        previewLayer?.frame = view.bounds

        if #available(iOS 17.0, *),
           let coordinator = rotationCoordinator as? AVCaptureDevice.RotationCoordinator {
            applyPreviewRotationAngle(coordinator.videoRotationAngleForHorizonLevelPreview)
        }
    }

    @available(iOS 17.0, *)
    private func applyPreviewRotationAngle(_ angle: CGFloat) {
        guard let connection = previewLayer?.connection,
              connection.isVideoRotationAngleSupported(angle) else {
            return
        }
        connection.videoRotationAngle = angle
    }


    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard let object = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let code = object.stringValue else {
            return
        }

        Task { @MainActor [weak self] in
            self?.handleScannedCode(code)
        }
    }

    private func handleScannedCode(_ code: String) {
        guard !didScanCode else { return }
        didScanCode = true
		UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 1.0)
        stopSession()
        onCodeScanned?(code)
    }

    private func reportError(_ message: String) {
        DispatchQueue.main.async { [weak self] in
            self?.onError?(message)
        }
    }

    private func addOverlay() {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = String(localized: "Barcode in den Rahmen halten")
        label.textColor = .white
        label.font = .preferredFont(forTextStyle: .headline)
        label.textAlignment = .center
        label.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        label.layer.cornerRadius = 8
        label.clipsToBounds = true

        let frameView = UIView()
        frameView.translatesAutoresizingMaskIntoConstraints = false
        frameView.layer.borderColor = UIColor.systemOrange.cgColor
        frameView.layer.borderWidth = 3
        frameView.layer.cornerRadius = 12
        frameView.backgroundColor = .clear

        view.addSubview(frameView)
        view.addSubview(label)

        NSLayoutConstraint.activate([
            frameView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            frameView.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            frameView.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: 0.78),
            frameView.heightAnchor.constraint(equalToConstant: 180),

            label.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            label.bottomAnchor.constraint(equalTo: frameView.topAnchor, constant: -24),
            label.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
        ])
    }

    private static let supportedCodeTypes: [AVMetadataObject.ObjectType] = [
        .ean8,
        .ean13,
        .upce,
        .code39,
        .code39Mod43,
        .code93,
        .code128,
        .itf14,
        .interleaved2of5,
        .qr,
        .pdf417,
        .dataMatrix,
        .aztec
    ]
}
