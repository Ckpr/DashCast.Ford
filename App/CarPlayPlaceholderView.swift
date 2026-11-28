import UIKit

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
}
