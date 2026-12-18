//
//  Toast.swift
//  Stage1st
//
//  Created by Zheng Li on 1/11/17.
//  Copyright © 2017 Renaissance. All rights reserved.
//

import Ainoaibo
import SnapKit

class Toast: UIWindow {
    enum State {
        case hidden
        case appearing
        case presenting
        case hiding
    }
    static var shared = Toast(frame: .zero)

    let backgroundView = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
    let textLabel = UILabel(frame: .zero)
    let decorationLine = UIView(frame: .zero)
    var state: State = .hidden {
        didSet {
            S1LogDebug("\(state)")
        }
    }
    var currentHidingToken = ""

    override init(frame: CGRect) {
        super.init(frame: CGRect(x: 0, y: 0, width: UIScreen.main.bounds.width, height: 88.0))

        isUserInteractionEnabled = false
        backgroundColor = .clear

        addSubview(backgroundView)
        backgroundView.snp.makeConstraints { (make) in
            make.edges.equalTo(self)
        }

        textLabel.textAlignment = .center
        textLabel.numberOfLines = 2
        textLabel.font = UIFont.systemFont(ofSize: 14.0, weight: .medium)
        textLabel.textColor = AppEnvironment.current.colorManager.colorForKey("reply.text")
        backgroundView.contentView.addSubview(textLabel)
        textLabel.snp.makeConstraints { (make) in
            make.leading.equalTo(backgroundView.contentView).offset(16.0)
            make.trailing.equalTo(backgroundView.contentView).offset(-16.0)
            make.bottom.equalTo(backgroundView.contentView).offset(-4.0)
            make.height.greaterThanOrEqualTo(36.0)
        }

        decorationLine.backgroundColor = AppEnvironment.current.colorManager.colorForKey("reply.text")
        addSubview(decorationLine)
        decorationLine.snp.makeConstraints { (make) in
            make.leading.trailing.bottom.equalTo(self)
            make.height.equalTo(1.0 / UIScreen.main.scale)
        }

        windowLevel = UIWindow.Level.statusBar - 1.0
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func updateBannerFrame() {
        var topInset: CGFloat = 44.0
        var width: CGFloat = UIScreen.main.bounds.width
        if #available(iOS 13.0, *) {
            let activeScene = windowScene
                ?? UIApplication.shared.connectedScenes
                    .compactMap { $0 as? UIWindowScene }
                    .first { $0.activationState == .foregroundActive }
                ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
            if let scene = activeScene {
                if windowScene == nil {
                    windowScene = scene
                }
                width = scene.coordinateSpace.bounds.width
                if let appWindow = scene.windows.first(where: { !($0 is Toast) && $0.isKeyWindow })
                    ?? scene.windows.first(where: { !($0 is Toast) }) {
                    topInset = max(appWindow.safeAreaInsets.top, 20.0)
                }
            }
        }
        let targetFrame = CGRect(x: 0.0, y: 0.0, width: width, height: topInset + 44.0)
        if self.frame != targetFrame {
            self.frame = targetFrame
        }
    }

    func post(message: String, duration: Duration = .forever, animated: Bool = true) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.post(message: message, duration: duration, animated: animated)
            }
            return
        }

        updateBannerFrame()
        isUserInteractionEnabled = false

        let colorManager = AppEnvironment.current.colorManager
        self.overrideUserInterfaceStyle = colorManager.resolvedUserInterfaceStyle.value
        self.textLabel.textColor = colorManager.colorForKey("reply.text")
        self.decorationLine.backgroundColor = colorManager.colorForKey("reply.text")
        self.textLabel.text = message

        switch state {
        case .presenting, .appearing:
            isHidden = false
            alpha = 1.0
            state = .presenting
            hide(after: duration, animated: animated)
        case .hidden, .hiding:
            layer.removeAllAnimations()
            isHidden = false
            if animated {
                self.state = .appearing
                UIView.animate(withDuration: 0.3, delay: 0.0, usingSpringWithDamping: 0.6, initialSpringVelocity: 10.0, options: [.beginFromCurrentState], animations: {
                    self.alpha = 1.0
                }) { [weak self] (_) in
                    guard let strongSelf = self else { return }
                    if strongSelf.state == .appearing {
                        strongSelf.state = .presenting
                    }
                    strongSelf.hide(after: duration, animated: animated)
                }
            } else {
                self.alpha = 1.0
                self.state = .presenting
                hide(after: duration, animated: animated)
            }
        }
    }

    private func hide(after duration: Duration, animated: Bool) {
        if case .second(let time) = duration {
            let token = UUID().uuidString
            self.currentHidingToken = token
            DispatchQueue.main.asyncAfter(deadline: .now() + time) { [weak self] in
                guard let strongSelf = self else { return }
                guard strongSelf.currentHidingToken == token else { return }
                strongSelf.hide(animated: animated)
            }
        } else {
            self.currentHidingToken = ""
        }
    }

    func hide(animated: Bool = true) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.hide(animated: animated)
            }
            return
        }

        guard state == .presenting || state == .appearing else {
            return
        }

        currentHidingToken = ""

        if animated {
            self.state = .hiding
            UIView.animate(withDuration: 0.25, delay: 0.0, options: [.beginFromCurrentState], animations: {
                self.alpha = 0.0
            }, completion: { [weak self] finished in
                guard let strongSelf = self, finished, strongSelf.state == .hiding else { return }
                strongSelf.state = .hidden
                strongSelf.isHidden = true
            })
        } else {
            self.alpha = 0.0
            state = .hidden
            isHidden = true
        }
    }

    enum Duration: ExpressibleByFloatLiteral {
        case second(TimeInterval)
        case forever

        public init(floatLiteral value: Double) {
            self = .second(value)
        }
    }
}
