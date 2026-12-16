import CoreAudioKit
import SwiftUI
import UIKit

public final class AudioUnitViewController: AUViewController, AUAudioUnitFactory {
    private let viewModel = StudioViewModel()
    private var hostingController: UIHostingController<StudioView>?
    private var audioUnit: WsSyncDelayAudioUnit?

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 14/255, green: 17/255, blue: 22/255, alpha: 1)

        let host = UIHostingController(rootView: StudioView(vm: viewModel))
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        host.didMove(toParent: self)
        self.hostingController = host

        if let au = audioUnit {
            viewModel.attach(audioUnit: au)
        }
    }

    public func createAudioUnit(with componentDescription: AudioComponentDescription) throws -> AUAudioUnit {
        let au = try WsSyncDelayAudioUnit(componentDescription: componentDescription, options: [])
        self.audioUnit = au
        DispatchQueue.main.async { [weak self] in
            self?.viewModel.attach(audioUnit: au)
        }
        return au
    }
}
