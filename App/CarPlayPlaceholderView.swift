import UIKit
import ImageIO

/// 预览与车机共用的未开启画面，并支持在手机首页实时展示本机 CarPlay 连接阶段。
final class CarPlayPlaceholderView: UIView {
    private let icon = UIImageView(image: UIImage(systemName: "car.side.fill"))
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let caption = UILabel()
    private let hint = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        overrideUserInterfaceStyle = .light
        backgroundColor = UIColor(red: 0.89, green: 0.95, blue: 0.99, alpha: 1)
        isUserInteractionEnabled = false
        icon.contentMode = .scaleAspectFit; icon.tintColor = .systemTeal
        icon.heightAnchor.constraint(equalToConstant: 34).isActive = true
        spinner.color = .systemBlue; spinner.hidesWhenStopped = true
        caption.text = "CarPlay 画面"
        caption.font = .systemFont(ofSize: 18, weight: .semibold); caption.textColor = .black
        caption.textAlignment = .center; caption.numberOfLines = 2
        hint.text = "开启后在这里显示"
        hint.textColor = .secondaryLabel; hint.font = .systemFont(ofSize: 13)
        hint.textAlignment = .center; hint.numberOfLines = 3
        let headerRow = UIStackView(arrangedSubviews: [spinner, icon])
        headerRow.axis = .horizontal; headerRow.alignment = .center; headerRow.spacing = 8
        let content = UIStackView(arrangedSubviews: [headerRow, caption, hint])
        content.axis = .vertical; content.alignment = .center; content.spacing = 8
        content.translatesAutoresizingMaskIntoConstraints = false; addSubview(content)
        NSLayoutConstraint.activate([
            content.centerXAnchor.constraint(equalTo: centerXAnchor),
            content.centerYAnchor.constraint(equalTo: centerYAnchor),
            content.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 18),
            content.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -18)
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(title: String, subtitle: String, active: Bool = false) {
        caption.text = title
        hint.text = subtitle
        icon.tintColor = active ? .systemBlue : .systemTeal
        if active { spinner.startAnimating() } else { spinner.stopAnimating() }
    }

    /// 仅在主线程绘制；采用与预览相同的布局，按目标视频尺寸等比放大。
    static func image(width: Int, height: Int) -> CGImage? {
        dispatchPrecondition(condition: .onQueue(.main))
        // [WALLPAPER] 优先加载包内自定义壁纸（Wallpaper/placeholder.jpg），
        // 按车机目标尺寸居中裁切（cover），保证铺满且比例正确；缺失时回退原绘制逻辑。
        if let custom = bundledWallpaper(width: width, height: height) { return custom }
        let scale = CGFloat(width) / 350
        let view = CarPlayPlaceholderView(frame: CGRect(x: 0, y: 0, width: 350, height: CGFloat(height) / scale))
        view.layoutIfNeeded()
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: CGFloat(width), height: CGFloat(height)), format: format)
        return renderer.image { context in
            context.cgContext.scaleBy(x: scale, y: scale)
            view.layer.render(in: context.cgContext)
        }.cgImage
    }

    /// [WALLPAPER] 读取包内 Wallpaper/placeholder.jpg 并按目标尺寸居中裁切铺满。
    private static func bundledWallpaper(width: Int, height: Int) -> CGImage? {
        guard let url = Bundle.main.url(forResource: "placeholder", withExtension: "jpg", subdirectory: "Wallpaper"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let original = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let targetAspect = CGFloat(width) / CGFloat(height)
        let sourceAspect = CGFloat(original.width) / CGFloat(original.height)
        let cropRect: CGRect
        if sourceAspect > targetAspect {
            let cropW = CGFloat(original.height) * targetAspect
            cropRect = CGRect(x: (CGFloat(original.width) - cropW) / 2, y: 0, width: cropW, height: CGFloat(original.height))
        } else {
            let cropH = CGFloat(original.width) / targetAspect
            cropRect = CGRect(x: 0, y: (CGFloat(original.height) - cropH) / 2, width: CGFloat(original.width), height: cropH)
        }
        guard let cropped = original.cropping(to: cropRect) else { return nil }
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        return renderer.image { context in
            context.cgContext.draw(cropped, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        }.cgImage
    }
}
