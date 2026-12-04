//
// Wire
// Copyright (C) 2026 Wire Swiss GmbH
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program. If not, see http://www.gnu.org/licenses/.
//

import UIKit
import WireDesign
import WireSettingsUI
import WireSyncEngine

class SettingsBaseTableViewController: UIViewController {

    let useTypeIntrinsicSizeTableView: Bool
    var tableView: UITableView
    let topSeparator = OverflowSeparatorView()
    let footerSeparator = OverflowSeparatorView()
    private let footerContainer = UIView()
    private var footerHeightConstraint: NSLayoutConstraint?

    /// The maximum share of the safe area height the footer may take; the footer's content has to scroll beyond that.
    private let footerMaxHeightRatio: CGFloat = 0.4

    let settingsCoordinator: AnySettingsCoordinator

    var footerViewController: UIViewController? {
        didSet {
            guard isViewLoaded else { return }
            installFooterViewController()
        }
    }

    fileprivate final class IntrinsicSizeTableView: UITableView {
        override var contentSize: CGSize {
            didSet {
                invalidateIntrinsicContentSize()
            }
        }

        override var intrinsicContentSize: CGSize {
            layoutIfNeeded()
            return CGSize(width: UIView.noIntrinsicMetric, height: contentSize.height)
        }
    }

    init(
        style: UITableView.Style,
        useTypeIntrinsicSizeTableView: Bool,
        settingsCoordinator: AnySettingsCoordinator
    ) {
        self.useTypeIntrinsicSizeTableView = useTypeIntrinsicSizeTableView
        self.settingsCoordinator = settingsCoordinator
        self.tableView = if useTypeIntrinsicSizeTableView {
            IntrinsicSizeTableView(frame: .zero, style: style)
        } else {
            UITableView(frame: .zero, style: style)
        }
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        fatalError("init?(coder aDecoder: NSCoder) is not implemented")
    }

    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        fatalError()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        createTableView()
        view.addSubview(topSeparator)
        createConstraints()
        installFooterViewController()
        registerForTraitChanges(
            [UITraitPreferredContentSizeCategory.self]
        ) { (viewController: SettingsBaseTableViewController, _: UITraitCollection) in
            viewController.view.setNeedsLayout()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateFooterHeight()
    }

    private func installFooterViewController() {
        guard let footer = footerViewController else { return }

        addChild(footer)
        footer.view.translatesAutoresizingMaskIntoConstraints = false
        footerContainer.addSubview(footer.view)
        let footerHeightConstraint = footer.view.heightAnchor.constraint(equalToConstant: 0)
        self.footerHeightConstraint = footerHeightConstraint
        NSLayoutConstraint.activate([
            footer.view.topAnchor.constraint(equalTo: footerContainer.topAnchor, constant: 12),
            footer.view.leadingAnchor.constraint(equalTo: footerContainer.leadingAnchor, constant: 16),
            footer.view.trailingAnchor.constraint(equalTo: footerContainer.trailingAnchor, constant: -16),
            footer.view.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            footerHeightConstraint
        ])
        footer.didMove(toParent: self)
    }

    /// Sizes the footer to fit its content at the current width, capped so that the table view stays usable.
    private func updateFooterHeight() {
        guard let footer = footerViewController, let footerHeightConstraint else { return }

        let width = footer.view.bounds.width
        guard width > 0 else { return }

        let fittingHeight = footer.view.sizeThatFits(
            CGSize(width: width, height: .greatestFiniteMagnitude)
        ).height
        let maxHeight = view.safeAreaLayoutGuide.layoutFrame.height * footerMaxHeightRatio
        let height = min(fittingHeight, maxHeight).rounded(.up)

        if footerHeightConstraint.constant != height {
            footerHeightConstraint.constant = height
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        tableView.reloadData()
    }

    private func createTableView() {
        tableView.delegate = self
        tableView.dataSource = self
        tableView.separatorStyle = .none
        tableView.backgroundColor = SemanticColors.View.backgroundDefault
        tableView.clipsToBounds = true
        tableView.tableFooterView = UIView()
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 56
        view.addSubview(tableView)
        view.addSubview(footerContainer)
        footerContainer.backgroundColor = SemanticColors.View.backgroundDefault
        footerContainer.addSubview(footerSeparator)
        footerSeparator.inverse = true
    }

    private func createConstraints() {
        [tableView, topSeparator, footerContainer, footerSeparator].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
        }

        let footerContainerHeightConstraint = footerContainer.heightAnchor.constraint(equalToConstant: 0)
        footerContainerHeightConstraint.priority = .defaultHigh

        NSLayoutConstraint.activate([
            tableView.leftAnchor.constraint(equalTo: view.leftAnchor),
            tableView.rightAnchor.constraint(equalTo: view.rightAnchor),
            tableView.topAnchor.constraint(equalTo: view.topAnchor),

            topSeparator.leftAnchor.constraint(equalTo: tableView.leftAnchor),
            topSeparator.rightAnchor.constraint(equalTo: tableView.rightAnchor),
            topSeparator.topAnchor.constraint(equalTo: tableView.topAnchor),

            footerContainer.topAnchor.constraint(equalTo: tableView.bottomAnchor),
            footerContainer.leftAnchor.constraint(equalTo: tableView.leftAnchor),
            footerContainer.rightAnchor.constraint(equalTo: tableView.rightAnchor),
            footerContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            footerContainerHeightConstraint,

            footerSeparator.leftAnchor.constraint(equalTo: footerContainer.leftAnchor),
            footerSeparator.rightAnchor.constraint(equalTo: footerContainer.rightAnchor),
            footerSeparator.topAnchor.constraint(equalTo: footerContainer.topAnchor)
        ])
    }
}

extension SettingsBaseTableViewController: UITableViewDelegate, UITableViewDataSource {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        topSeparator.scrollViewDidScroll(scrollView: scrollView)
        footerSeparator.scrollViewDidScroll(scrollView: scrollView)
    }

    func numberOfSections(in tableView: UITableView) -> Int {
        fatalError("Subclasses need to implement this method")
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        fatalError("Subclasses need to implement this method")
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        fatalError("Subclasses need to implement this method")
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {}
}

final class SettingsTableViewController: SettingsBaseTableViewController {

    let group: SettingsInternalGroupCellDescriptorType
    fileprivate var sections: [SettingsSectionDescriptorType]
    fileprivate var selfUserObserver: NSObjectProtocol!
    private let userSession: UserSession

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        setupNavigationBarTitle(group.title)
        configureNavigationBarAppearance()
    }

    required init(
        group: SettingsInternalGroupCellDescriptorType,
        settingsCoordinator: AnySettingsCoordinator,
        userSession: UserSession
    ) {
        self.group = group
        self.userSession = userSession
        self.sections = group.visibleItems
        super.init(
            style: group.style == .plain ? .plain : .grouped,
            useTypeIntrinsicSizeTableView: true,
            settingsCoordinator: settingsCoordinator
        )

        self.group.items.flatMap(\.cellDescriptors).forEach {
            if let groupDescriptor = $0 as? SettingsGroupCellDescriptorType {
                groupDescriptor.viewController = self
            }
        }

        if let zmSession = userSession as? ZMUserSession {
            self.selfUserObserver = UserChangeInfo.add(
                observer: self,
                for: zmSession.providedSelfUser,
                in: zmSession
            )
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    @available(*, unavailable)
    required init?(coder aDecoder: NSCoder) {
        fatalError("init?(coder aDecoder: NSCoder) is not implemented")
    }

    override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        fatalError()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupTableView()

        setupNavigationBarAccessibility()
    }

    func configureNavigationBarAppearance() {
        let backIndicator = UIImage(resource: view.isRightToLeft ? .forwardArrow : .backArrow)
        navigationItem.backButtonDisplayMode = .minimal

        if #available(iOS 26.0, *) {
            navigationController?.navigationBar.backIndicatorImage = backIndicator
            navigationController?.navigationBar.backIndicatorTransitionMaskImage = backIndicator
        } else {
            let appearance = UINavigationBarAppearance()
            appearance.configureWithDefaultBackground()
            appearance.backgroundColor = ColorTheme.Backgrounds.surface
            appearance.setBackIndicatorImage(backIndicator, transitionMaskImage: backIndicator)

            navigationController?.navigationBar.standardAppearance = appearance
            navigationController?.navigationBar.scrollEdgeAppearance = appearance
            navigationController?.navigationBar.compactAppearance = appearance
        }
    }

    private func setupTableView() {
        let allCellTypes: [SettingsTableCellProtocol.Type] = [
            SettingsTableCell.self,
            SettingsButtonCell.self,
            SettingsToggleCell.self,
            SettingsValueCell.self,
            SettingsTextCell.self,
            SettingsStaticTextTableCell.self,
            SettingsLinkTableCell.self,
            IconActionCell.self,
            SettingsProfileLinkCell.self,
            SettingsAppearanceCell.self
        ]

        for aClass in allCellTypes {
            tableView.register(aClass, forCellReuseIdentifier: aClass.reuseIdentifier)
        }
    }

    private func setupNavigationBarAccessibility() {
        typealias Accessibility = L10n.Accessibility.Settings

        navigationItem.backBarButtonItem?.accessibilityLabel = group.accessibilityBackButtonText
    }

    func refreshData() {
        sections = group.visibleItems
        tableView.reloadData()
    }

    // MARK: - UITableViewDelegate & UITableViewDelegate

    override func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        let sectionDescriptor = sections[section]
        return sectionDescriptor.visibleCellDescriptors.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let sectionDescriptor = sections[(indexPath as NSIndexPath).section]
        let cellDescriptor = sectionDescriptor.visibleCellDescriptors[(indexPath as NSIndexPath).row]

        if let cell = tableView.dequeueReusableCell(
            withIdentifier: type(of: cellDescriptor).cellType.reuseIdentifier,
            for: indexPath
        ) as? SettingsTableCellProtocol {
            cell.descriptor = cellDescriptor
            cellDescriptor.featureCell(cell)
            return cell
        }

        fatalError("Cannot dequeue cell for index path \(indexPath) and cellDescriptor \(cellDescriptor)")
    }

    func tableView(_ tableView: UITableView, shouldShowMenuForRowAt indexPath: IndexPath) -> Bool {
        let sectionDescriptor = sections[(indexPath as NSIndexPath).section]
        let cellDescriptor = sectionDescriptor.visibleCellDescriptors[(indexPath as NSIndexPath).row]
        return cellDescriptor.copiableText != nil
    }

    func tableView(
        _ tableView: UITableView,
        contextMenuConfigurationForRowAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        let sectionDescriptor = sections[(indexPath as NSIndexPath).section]
        let cellDescriptor = sectionDescriptor.visibleCellDescriptors[(indexPath as NSIndexPath).row]

        guard let copiableText = cellDescriptor.copiableText else {
            return nil
        }

        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            let copy = UIAction(
                title: L10n.Localizable.Content.Message.copy,
                image: UIImage(systemName: "doc.on.doc")
            ) { _ in
                let pasteboard = UIPasteboard.general
                pasteboard.string = copiableText
            }
            return UIMenu(children: [copy])
        }
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let cell = tableView.cellForRow(at: indexPath)!
        let sectionDescriptor = sections[indexPath.section]
        let property = sectionDescriptor.visibleCellDescriptors[indexPath.row]

        if let content = property.settingsTopLevelMenuItem {
            settingsCoordinator.showSettingsContent(content)
        } else {
            property.select(SettingsPropertyValue.none, sender: cell)
        }
        tableView.deselectRow(at: indexPath, animated: false)
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        let sectionDescriptor = sections[section]
        return sectionDescriptor.header
    }

    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        let sectionDescriptor = sections[section]
        return sectionDescriptor.footer
    }

    func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) {
        if let headerFooterView = view as? UITableViewHeaderFooterView {
            headerFooterView.textLabel?.textColor = SemanticColors.Label.textSectionHeader
        }
    }

    func tableView(_ tableView: UITableView, willDisplayFooterView view: UIView, forSection section: Int) {
        if let headerFooterView = view as? UITableViewHeaderFooterView {
            headerFooterView.textLabel?.textColor = SemanticColors.Label.textSectionFooter
        }
    }

}

extension SettingsTableViewController {

    @objc
    func applicationDidBecomeActive() {
        refreshData()
    }

}

extension SettingsTableViewController: UserObserving {
    func userDidChange(_ note: UserChangeInfo) {
        if note.accentColorValueChanged || note.readReceiptsEnabledChanged {
            refreshData()
        }

        if note.imageMediumDataChanged {
            note.user.fetchProfileImage(
                session: userSession,
                imageCache: UIImage.defaultUserImageCache,
                sizeLimit: nil,
                isDesaturated: false
            ) { [weak self] _, _ in
                self?.refreshData()
            }
        }
    }
}
