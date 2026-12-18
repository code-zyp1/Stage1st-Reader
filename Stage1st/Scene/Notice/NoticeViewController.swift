//
//  NoticeViewController.swift
//  Stage1st
//
//  Created by Zheng Li on 2018/10/21.
//  Copyright © 2018 Renaissance. All rights reserved.
//

import SnapKit
import ReactiveSwift
import Alamofire

class NoticeViewController: UIViewController {
    enum State {
        case loading
        enum LoadError {
            case networkError(Error)
        }
        case error(LoadError)
        case loaded([Notice])
        case fetchingMore([Notice])
        case allLoaded([Notice])
    }
    
    let state = MutableProperty<State>(.loading)
    let cellViewModels = MutableProperty<[NoticeCell.ViewModel]>([])
    let isEmptyViewHidden = MutableProperty<Bool>(false)
    let isLoadingIndicatorAnimating = MutableProperty<Bool>(false)
    let shouldShowErrorView = MutableProperty<Bool>(false)

    let layout = UICollectionViewFlowLayout()
    let navigationBar = UINavigationBar()
    let collectionView: UICollectionView
    private let emptyView = EmptyView()
    private let errorView = ErrorView()
    let refreshHUD = Hud(frame: .zero)
    private let refreshControl = UIRefreshControl()

    let loadingIndicator = UIActivityIndicatorView(style: .medium)

    init() {
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: self.layout)

        super.init(nibName: nil, bundle: nil)

        title = "回复提醒"
        navigationItem.leftBarButtonItem = UIBarButtonItem(image: UIImage(systemName: "chevron.left"), style: .plain, target: self, action: #selector(backAction))
        
        setupViewModel()
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        setupSubviews()
        setupAutoLayout()
        setupBindings()

        NotificationCenter.default.reactive.notifications(forName: .APPaletteDidChange).producer
            .map { _ in () }
            .prefix(value: ())
            .startWithValues { [weak self] (_) in
                guard let strongSelf = self else { return }
                let colorManager = AppEnvironment.current.colorManager
                strongSelf.loadingIndicator.style = .medium
                strongSelf.view.backgroundColor = colorManager.colorForKey("notice.background")
                strongSelf.collectionView.backgroundColor = colorManager.colorForKey("notice.background")

                let barTint = colorManager.colorForKey("appearance.navigationbar.bartint")
                let tint = colorManager.colorForKey("appearance.navigationbar.tint")
                let titleColor = colorManager.colorForKey("appearance.navigationbar.title")
                strongSelf.navigationBar.barTintColor = barTint
                strongSelf.navigationBar.tintColor = tint
                strongSelf.navigationBar.titleTextAttributes = [
                    .foregroundColor: titleColor,
                    .font: UIFont.boldSystemFont(ofSize: 17.0)
                ]
                if #available(iOS 13.0, *) {
                    let appearance = UINavigationBarAppearance()
                    appearance.configureWithOpaqueBackground()
                    appearance.backgroundColor = barTint
                    appearance.titleTextAttributes = [.foregroundColor: titleColor, .font: UIFont.boldSystemFont(ofSize: 17.0)]
                    strongSelf.navigationBar.standardAppearance = appearance
                    strongSelf.navigationBar.scrollEdgeAppearance = appearance
                }

                strongSelf.collectionView.reloadData()

                strongSelf.setNeedsStatusBarAppearanceUpdate()
            }
    }

    override var preferredStatusBarStyle: UIStatusBarStyle {
        return AppEnvironment.current.colorManager.isDarkTheme() ? .lightContent : .default
    }
}

// MARK: - Setup

extension NoticeViewController {

    private func setupSubviews() {

        navigationBar.isTranslucent = false
        navigationBar.delegate = self
        navigationBar.pushItem(self.navigationItem, animated: false)
        view.addSubview(navigationBar)

        layout.estimatedItemSize = UICollectionViewFlowLayout.automaticSize
        layout.minimumLineSpacing = 0.0
        layout.minimumInteritemSpacing = 0.0

        collectionView.backgroundColor = .white
        collectionView.alwaysBounceVertical = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(NoticeCell.self, forCellWithReuseIdentifier: "notice")
        refreshControl.addTarget(self, action: #selector(refreshAction), for: .valueChanged)
        collectionView.refreshControl = refreshControl
        view.addSubview(collectionView)

        view.addSubview(emptyView)

        let retryTap = UITapGestureRecognizer(target: self, action: #selector(refreshAction))
        errorView.addGestureRecognizer(retryTap)
        view.addSubview(errorView)

        view.addSubview(loadingIndicator)
        view.addSubview(refreshHUD)
    }

    private func setupAutoLayout() {
        navigationBar.snp.makeConstraints({ (make) in
            make.top.equalTo(self.view.safeAreaLayoutGuide.snp.top)
            make.leading.trailing.equalTo(self.view)
        })

        collectionView.snp.makeConstraints { (make) in
            make.top.equalTo(navigationBar.snp.bottom)
            make.leading.trailing.bottom.equalTo(self.view)
        }

        loadingIndicator.snp.makeConstraints { (make) in
            make.center.equalTo(collectionView)
        }

        emptyView.snp.makeConstraints { (make) in
            make.edges.equalTo(collectionView)
        }

        errorView.snp.makeConstraints { (make) in
            make.edges.equalTo(collectionView)
        }

        refreshHUD.snp.makeConstraints { (make) in
            make.center.equalTo(view)
            make.width.lessThanOrEqualTo(view.snp.width).offset(-20.0)
            make.height.lessThanOrEqualTo(view.snp.height).offset(-20.0)
        }
    }

    private func setupBindings() {

        state.producer.startWithValues { [weak self] (_) in
            guard let strongSelf = self else { return }
            strongSelf.collectionView.reloadData()
        }

        emptyView.reactive.isHidden <~ isEmptyViewHidden
        loadingIndicator.reactive.isAnimating <~ isLoadingIndicatorAnimating
        errorView.reactive.isHidden <~ shouldShowErrorView.map { !$0 }
        
        state.producer.startWithValues { [weak self] (state) in
            guard let strongSelf = self else { return }
            switch state {
            case .loading:
                S1LogDebug("state -> loading")
            case .loaded(let data):
                S1LogDebug("state -> laoded(\(data.count))")
            case .fetchingMore(let data):
                S1LogDebug("state -> fetchingMore(\(data.count))")
            case .allLoaded(let data):
                S1LogDebug("state -> allLoaded(\(data.count))")
            case .error(let error):
                S1LogDebug("state -> error(\(error))")
                switch error {
                case .networkError(let networkError):
                    if case AFError.responseSerializationFailed(.decodingFailed(let decodingError)) = networkError {
                        AppEnvironment.current.eventTracker.recordError(decodingError, withAdditionalUserInfo: ["S1Context": "Fetch Notice List"])
                    }
                    strongSelf.errorView.configure(with: networkError.localizedDescription)
                }
            }
        }
    }
    
    private func setupViewModel() {
        cellViewModels <~ state
            .map { (state) -> [Notice] in
                switch state {
                case .loading, .error:
                    return []
                case .loaded(let notice), .fetchingMore(let notice), .allLoaded(let notice):
                    return notice
                }
            }
            .map { (models) in
                models.compactMap { try? NoticeCell.ViewModel(notice: $0) }
            }

        isEmptyViewHidden <~ state.combineLatest(with: cellViewModels).map { state, items in
            switch state {
            case .loaded, .allLoaded:
                return !items.isEmpty
            case .loading, .error, .fetchingMore:
                return true
            }
        }
        .skipRepeats()

        isLoadingIndicatorAnimating <~ state.map { state in
            switch state {
            case .loaded, .allLoaded, .error, .fetchingMore:
                return false
            case .loading:
                return true
            }
        }
        .skipRepeats()

        shouldShowErrorView <~ state.map { (state) in
            switch state {
            case .error:
                return true
            default:
                return false
            }
        }
        .skipRepeats()

        let hasAuthCookie = (AppEnvironment.current.cookieStorage.cookies ?? []).contains {
            NetworkSessionPolicy.cookieMatchesCurrentForum($0)
                && $0.name.lowercased().hasSuffix("_auth")
                && !$0.value.isEmpty
        }
        if AppEnvironment.current.settings.currentUsername.value != nil || hasAuthCookie {
            loadNotices()
        } else {
            state.value = .allLoaded([])
        }
    }

    private func loadNotices() {
        AppEnvironment.current.apiService.notices(page: 1) { [weak self] result in
            guard let strongSelf = self else { return }
            DispatchQueue.main.async {
                strongSelf.refreshControl.endRefreshing()
                switch result {
                case .success(let noticeList):
                    let notices = noticeList.list.sorted(by: { $0.dateline > $1.dateline })
                    strongSelf.state.value = .loaded(notices)
                case .failure(let error):
                    strongSelf.state.value = .error(.networkError(error))
                }
            }
        }
    }
}

// MARK: - UINavigationBarDelegate

extension NoticeViewController: UINavigationBarDelegate {
    func position(for bar: UIBarPositioning) -> UIBarPosition {
        return .topAttached
    }
}
// MARK: - Actions

extension NoticeViewController {

    @objc func backAction(_ sender: Any) {
        navigationController?.popViewController(animated: true)
    }

    @objc func refreshAction(_ sender: Any) {
        if case .error = state.value {
            state.value = .loading
        }
        loadNotices()
    }
}

// MARK: - UICollectionViewDataSource

extension NoticeViewController: UICollectionViewDataSource {

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        return 1
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        return cellViewModels.value.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "notice", for: indexPath) as! NoticeCell
        let cellViewModel = cellViewModels.value[indexPath.item]
        cell.configure(with: cellViewModel)
        return cell
    }
}

// MARK: - UICollectionViewDelegateFlowLayout

extension NoticeViewController: UICollectionViewDelegateFlowLayout {
    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
        return CGSize(width: collectionView.frame.width, height: 100.0)
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)

        guard indexPath.item < cellViewModels.value.count else { return }
        let cellViewModel = cellViewModels.value[indexPath.item]

        refreshHUD.showLoadingIndicator()
        AppEnvironment.current.apiService.findPost(withPath: cellViewModel.path) { [weak self] (result) in
            guard let strongSelf = self else { return }
            DispatchQueue.main.async {
                switch result {
                case .success(let resolvedTopic):
                    strongSelf.refreshHUD.hide(delay: 0.0)
                    let targetTopic = S1Topic.mergedWithTraced(resolvedTopic, convertWebPageToAppPage: true)
                    let contentViewModel = ContentViewModel(topic: targetTopic)
                    let contentViewController = ContentViewController(viewModel: contentViewModel)
                    strongSelf.navigationController?.pushViewController(contentViewController, animated: true)
                case .failure(let error):
                    strongSelf.refreshHUD.show(message: "\(error.localizedDescription)")
                    strongSelf.refreshHUD.hide(delay: 2.0)
                }
            }
        }
    }
}

import Combine

private class EmptyView: UIView {
    let label = UILabel()

    private var bag = Set<AnyCancellable>()

    override init(frame: CGRect) {
        super.init(frame: frame)

        label.numberOfLines = 0

        AppEnvironment.current.settings.currentUsername
            .receive(on: DispatchQueue.main)
            .map { (username) -> String in
                let hasAuthCookie = (AppEnvironment.current.cookieStorage.cookies ?? []).contains {
                    NetworkSessionPolicy.cookieMatchesCurrentForum($0)
                        && $0.name.lowercased().hasSuffix("_auth")
                        && !$0.value.isEmpty
                }
                return (username == nil && !hasAuthCookie) ? "未登录" : "暂无回复提醒"
            }
            .assign(to: \.text, on: label)
            .store(in: &bag)

        label.textColor = AppEnvironment.current.colorManager.colorForKey("appearance.toolbar.tint")
        label.font = .boldSystemFont(ofSize: 18.0)
        addSubview(label)

        label.snp.makeConstraints { (make) in
            make.center.equalTo(self)
            make.left.greaterThanOrEqualTo(self)
        }
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private class ErrorView: UIView {
    let label = UILabel()
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        
        label.numberOfLines = 0
        label.textAlignment = .center
        label.textColor = AppEnvironment.current.colorManager.colorForKey("appearance.toolbar.tint")
        label.font = .systemFont(ofSize: 16.0)
        addSubview(label)
        
        label.snp.makeConstraints { (make) in
            make.center.equalTo(self)
            make.left.greaterThanOrEqualTo(self).offset(20)
            make.right.lessThanOrEqualTo(self).offset(-20)
        }
    }
    
    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func configure(with errorMessage: String) {
        label.text = "\(errorMessage)"
    }
}

import SwiftUI

struct NoticeView: UIViewControllerRepresentable {
    let initialState: NoticeViewController.State?
    
    init(initialState: NoticeViewController.State? = nil) {
        self.initialState = initialState
    }

    func makeUIViewController(context: UIViewControllerRepresentableContext<NoticeView>) -> NoticeViewController {
        let controller = NoticeViewController()
        if let state = initialState {
            controller.state.value = state
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: NoticeViewController, context: UIViewControllerRepresentableContext<NoticeView>) {
    }
}

struct NoticeView_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            NoticeView()
                .previewDisplayName("Default")
            
            NoticeView(initialState: .loading)
                .previewDisplayName("Loading")
            
            NoticeView(initialState: .error(.networkError(URLError(.notConnectedToInternet))))
                .previewDisplayName("Network Error")
            
            NoticeView(initialState: .error(.networkError(NSError(domain: "DecodingError", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to decode JSON response"]))))
                .previewDisplayName("Decode Error")
            
            NoticeView(initialState: .allLoaded([]))
                .previewDisplayName("Empty State")
        }
    }
}
