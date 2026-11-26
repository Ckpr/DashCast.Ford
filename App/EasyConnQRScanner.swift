import UIKit
import AVFoundation

final class EasyConnQRScanner: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onResult: ((String) -> Void)?
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "TDSCarKit.qrCamera")
    private var preview: AVCaptureVideoPreviewLayer?
    private var consumed = false
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }
    override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = .black; title = "扫描仪表二维码"
        let appearance = UINavigationBarAppearance()
        appearance.configureWithOpaqueBackground(); appearance.backgroundColor = .black
        appearance.titleTextAttributes = [.foregroundColor: UIColor.white]
        appearance.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        navigationItem.standardAppearance = appearance; navigationItem.scrollEdgeAppearance = appearance
        navigationItem.compactAppearance = appearance
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "取消", style: .done, target: self, action: #selector(cancel))
        navigationItem.rightBarButtonItem?.tintColor = .white
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self, self.view.window != nil else { return }
                if granted { self.configure() }
                else { self.message("未获得相机权限。可在系统设置中允许相机，或返回手动输入电脑 IP。") }
            }
        }
    }
    private func configure() {
        do {
            guard let device = AVCaptureDevice.default(for: .video) else { throw EasyConnWire.Failure.invalid("没有可用相机") }
            let input = try AVCaptureDeviceInput(device: device), output = AVCaptureMetadataOutput()
            guard session.canAddInput(input), session.canAddOutput(output) else { throw EasyConnWire.Failure.invalid("相机无法启动") }
            session.addInput(input); session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main); output.metadataObjectTypes = [.qr]
            let preview = AVCaptureVideoPreviewLayer(session: session); preview.videoGravity = .resizeAspectFill; preview.frame = view.bounds
            view.layer.addSublayer(preview); self.preview = preview
            queue.async { [weak self] in self?.session.startRunning() }
        } catch { message("相机启动失败，请返回手动输入电脑 IP。") }
    }
    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); preview?.frame = view.bounds }
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); queue.async { [weak self] in self?.session.stopRunning() } }
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !consumed, let value = (metadataObjects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
        consumed = true; let callback = onResult
        dismiss(animated: true) { callback?(value) }
    }
    private func message(_ text: String) { let label = UILabel(frame: view.bounds.insetBy(dx: 24, dy: 80)); label.text = text; label.numberOfLines = 0; label.textColor = .white; view.addSubview(label) }
    @objc private func cancel() { dismiss(animated: true) }
}
