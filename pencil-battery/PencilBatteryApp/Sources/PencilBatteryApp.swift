import Combine
import UIKit

@main
final class PencilBatteryApp: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        true
    }
}

final class PencilBatteryScene: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        scene.sizeRestrictions?.minimumSize = CGSize(width: 160, height: 90)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = PencilBatteryViewController()
        self.window = window
        window.makeKeyAndVisible()
    }

    func sceneDidBecomeActive(_ scene: UIScene) {
        (window?.rootViewController as? PencilBatteryViewController)?.setActive(true)
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        (window?.rootViewController as? PencilBatteryViewController)?.setActive(false)
    }
}

final class PencilBatteryViewController: UIViewController {
    private let monitor = AccessoryBatteryMonitor()
    private let readout = UIButton(type: .system)
    private var observation: AnyCancellable?

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Pencil Battery"
        preferredContentSize = CGSize(width: 160, height: 64)
        view.backgroundColor = .systemBackground

        readout.translatesAutoresizingMaskIntoConstraints = false
        readout.accessibilityLabel = "Apple Pencil battery"
        readout.accessibilityHint = "Updates every second. Touch and hold for connection details."
        readout.addTarget(self, action: #selector(refresh), for: .touchUpInside)
        readout.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(showStatus)))
        view.addSubview(readout)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            readout.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 6),
            readout.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -6),
            readout.topAnchor.constraint(equalTo: safe.topAnchor, constant: 2),
            readout.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -2)
        ])
        observation = Publishers.CombineLatest(monitor.$devices, monitor.$status)
            .sink { [weak self] devices, _ in
                let percentage = devices.first(where: \.isPencil)?.reading?.percentages.min()
                self?.show(percentage)
            }
    }

    func setActive(_ active: Bool) {
        monitor.setForeground(active)
        if active { monitor.refresh() }
    }

    @objc private func refresh() {
        monitor.refresh()
    }

    private func show(_ percentage: Int?) {
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "pencil.tip",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .medium))
        configuration.imagePadding = 8
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4)
        configuration.baseForegroundColor = percentage.map { $0 <= 20 } == true ? .systemOrange : .label
        configuration.title = percentage.map { "\($0)%" } ?? "—"
        configuration.subtitle = percentage == nil ? "Waiting for Pencil" : nil
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var result = attributes
            result.font = UIFont.monospacedDigitSystemFont(ofSize: 30, weight: .semibold)
            return result
        }
        configuration.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var result = attributes
            result.font = UIFont.preferredFont(forTextStyle: .caption2)
            result.foregroundColor = .secondaryLabel
            return result
        }
        readout.configuration = configuration
        readout.titleLabel?.adjustsFontSizeToFitWidth = true
        readout.titleLabel?.minimumScaleFactor = 0.65
        readout.accessibilityValue = percentage.map { "\($0) percent" } ?? "Battery percentage unavailable"
    }

    @objc private func showStatus(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, presentedViewController == nil else { return }
        let alert = UIAlertController(title: "Apple Pencil", message: monitor.status, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Close", style: .default))
        present(alert, animated: true)
    }
}
