import SwiftUI
import UIKit

enum GallerySelectionRange {
    static func applying<ID: Hashable>(_ ids: [ID], from: Int, through: Int, initial: Set<ID>, selecting: Bool) -> Set<ID> {
        guard ids.indices.contains(from), ids.indices.contains(through) else { return initial }
        var result = initial
        for id in ids[min(from, through)...max(from, through)] {
            if selecting { result.insert(id) } else { result.remove(id) }
        }
        return result
    }
}

enum GalleryDragSelection {
    static func item<Item: Identifiable>(_ item: Item, selected: Set<Item.ID>, selecting: Bool) -> [Item] where Item.ID: Hashable {
        guard selecting, selected.contains(item.id) else { return [] }
        return [item]
    }
}

enum GalleryEndRefresh {
    static func reached(offset: CGFloat, maximum: CGFloat, initialDistance: CGFloat, fingerMovement: CGPoint) -> Bool {
        let upward = -fingerMovement.y
        return offset >= maximum - 2 && upward - initialDistance >= 64 && upward > abs(fingerMovement.x) * 1.35
    }
}

enum GalleryOlderPull {
    static func reached(offset: CGFloat, minimum: CGFloat, initialDistance: CGFloat, fingerMovement: CGPoint) -> Bool {
        let down = fingerMovement.y
        return offset <= minimum + 2 && down - initialDistance >= 48 && down > abs(fingerMovement.x) * 1.35
    }
}

private final class GalleryCollectionView: UICollectionView {
    var onLayout: (() -> Void)?
    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

/// A collection view supports pinch-to-resize and selection after entering Select mode.
struct GalleryGrid<Item: Identifiable, Tile: View>: UIViewRepresentable where Item.ID: Hashable {
    let groups: [GalleryGroup<Item>]
    @Binding var selecting: Bool
    @Binding var selected: Set<Item.ID>
    @Binding var columns: Int
    var refreshKey = 0
    var showsSectionHeaders = true
    var contentVersion: Int? = nil
    var newestScrollRequest: Int? = nil
    var bottomInset: CGFloat = 0
    let tile: (Item) -> Tile
    let open: (Item) -> Void
    var canSelect: (Item) -> Bool = { _ in true }
    var longPress: ((Item) -> Void)? = nil
    var dragItems: (([Item]) -> [UIDragItem])? = nil
    var reachedStart: (() -> Void)? = nil
    var reachedEnd: (() -> Void)? = nil
    var dragToCamera: ((CGFloat, Bool) -> Void)? = nil
    var userStartedScrolling: (() -> Void)? = nil
    var visibleItems: ((Set<Item.ID>) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UICollectionView {
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 3
        layout.minimumLineSpacing = 3
        layout.headerReferenceSize = CGSize(width: 1, height: 44)
        let view = GalleryCollectionView(frame: .zero, collectionViewLayout: layout)
        view.onLayout = { [weak coordinator = context.coordinator] in
            guard let coordinator, let request = coordinator.parent.newestScrollRequest else { return }
            coordinator.scrollToLastIfRequested(request)
        }
        view.backgroundColor = .clear
        view.alwaysBounceVertical = true
        view.contentInset.bottom = bottomInset
        view.verticalScrollIndicatorInsets.bottom = bottomInset
        view.allowsMultipleSelection = true
        view.allowsSelectionDuringEditing = true
        view.allowsMultipleSelectionDuringEditing = true
        view.register(GallerySelectionCell.self, forCellWithReuseIdentifier: "tile")
        view.register(GallerySectionHeader.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: "header")
        view.dataSource = context.coordinator
        view.delegate = context.coordinator
        if dragItems != nil {
            view.dragDelegate = context.coordinator
            view.dragInteractionEnabled = true
        }
        view.panGestureRecognizer.addTarget(context.coordinator, action: #selector(Coordinator.refreshAtEnd(_:)))
        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pinch(_:)))
        pinch.delegate = context.coordinator
        view.addGestureRecognizer(pinch)
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.preview(_:)))
        hold.minimumPressDuration = 0.55
        hold.numberOfTouchesRequired = 1
        hold.delegate = context.coordinator
        view.addGestureRecognizer(hold)
        view.panGestureRecognizer.require(toFail: hold)
        if dragToCamera != nil {
            let swipe = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.cameraSwipe(_:)))
            swipe.maximumNumberOfTouches = 1
            swipe.delegate = context.coordinator
            context.coordinator.cameraSwipeRecognizer = swipe
            view.addGestureRecognizer(swipe)
            view.panGestureRecognizer.require(toFail: swipe)
        }
        context.coordinator.collection = view
        return view
    }

    func updateUIView(_ view: UICollectionView, context: Context) {
        let coordinator = context.coordinator
        let old = coordinator.parent
        let contentChanged: Bool
        if let contentVersion {
            contentChanged = old.contentVersion != contentVersion
        } else {
            contentChanged = old.groups.map { $0.items.map(\.id) } != groups.map { $0.items.map(\.id) } ||
                old.groups.map(\.title) != groups.map(\.title)
        }
        let prepending = old.reachedStart != nil && contentChanged &&
            old.groups.first?.items.first?.id != groups.first?.items.first?.id
        let anchor = prepending ? coordinator.visibleAnchor(in: view) : nil
        coordinator.parent = self
        coordinator.updateBottomInset(bottomInset)
        if view.isEditing != selecting { view.isEditing = selecting }
        if contentChanged { coordinator.rebuildIndex() }
        if contentChanged || old.columns != columns || old.refreshKey != refreshKey ||
            old.showsSectionHeaders != showsSectionHeaders {
            view.collectionViewLayout.invalidateLayout()
            view.reloadData()
            if let anchor { coordinator.restore(anchor, in: view) }
        }
        coordinator.synchronizeSelection()
        if let request = newestScrollRequest { coordinator.scrollToLastIfRequested(request) }
    }

    static func dismantleUIView(_ uiView: UICollectionView, coordinator: Coordinator) {
        coordinator.stopAutoScroll()
    }

    final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UICollectionViewDragDelegate, UIGestureRecognizerDelegate {
        var parent: GalleryGrid
        weak var collection: UICollectionView?
        weak var cameraSwipeRecognizer: UIPanGestureRecognizer?
        private var dragOrigin: IndexPath?
        private var dragInitial: Set<Item.ID> = []
        private var dragAdds = true
        private var lastPoint: CGPoint?
        private var timer: CADisplayLink?
        private var lastHeldPhoto: Item.ID?
        private var heldForSharing: Item?
        private var holdPoint: CGPoint?
        private var holdDragging = false
        private var positions: [Item.ID: IndexPath] = [:]
        private var orderedPaths: [IndexPath] = []
        private var orderedIDs: [Item.ID] = []
        private var pathOffsets: [IndexPath: Int] = [:]
        private var scrolledRequest: Int?
        private var scheduledRequest: Int?
        private var scrollGeneration = 0
        private var refreshedThisDrag = false
        private var initialEndDistance: CGFloat?
        private var initialStartDistance: CGFloat?

        @objc func refreshAtEnd(_ pan: UIPanGestureRecognizer) {
            guard let collection, !parent.selecting, parent.reachedStart != nil || parent.reachedEnd != nil else { return }
            let maximum = maximumOffset(in: collection)
            let minimum = -collection.adjustedContentInset.top
            switch pan.state {
            case .began:
                initialEndDistance = max(0, maximum - collection.contentOffset.y)
                initialStartDistance = max(0, collection.contentOffset.y - minimum)
                refreshedThisDrag = false
            case .changed, .ended:
                guard !refreshedThisDrag else { return }
                let movement = pan.translation(in: collection.window)
                if let load = parent.reachedStart, let initialStartDistance,
                   GalleryOlderPull.reached(offset: collection.contentOffset.y, minimum: minimum,
                                            initialDistance: initialStartDistance, fingerMovement: movement) {
                    refreshedThisDrag = true
                    load()
                } else if let refresh = parent.reachedEnd, let initialEndDistance,
                          GalleryEndRefresh.reached(offset: collection.contentOffset.y, maximum: maximum,
                                                   initialDistance: initialEndDistance, fingerMovement: movement) {
                    refreshedThisDrag = true
                    refresh()
                }
            default:
                initialEndDistance = nil
                initialStartDistance = nil
            }
        }

        func visibleAnchor(in view: UICollectionView) -> (Item.ID, CGFloat)? {
            let paths = view.indexPathsForVisibleItems.sorted()
            for path in paths where parent.groups.indices.contains(path.section)
                && parent.groups[path.section].items.indices.contains(path.item) {
                guard let frame = view.layoutAttributesForItem(at: path)?.frame else { continue }
                return (parent.groups[path.section].items[path.item].id, frame.minY - view.contentOffset.y)
            }
            return nil
        }

        func restore(_ anchor: (Item.ID, CGFloat), in view: UICollectionView) {
            guard let path = positions[anchor.0] else { return }
            view.layoutIfNeeded()
            guard let frame = view.layoutAttributesForItem(at: path)?.frame else { return }
            let y = min(maximumOffset(in: view), max(-view.adjustedContentInset.top, frame.minY - anchor.1))
            view.setContentOffset(CGPoint(x: view.contentOffset.x, y: y), animated: false)
        }

        func updateBottomInset(_ inset: CGFloat) {
            guard let collection, collection.contentInset.bottom != inset else { return }
            let wasAtEnd = collection.contentOffset.y >= maximumOffset(in: collection) - 2
            collection.contentInset.bottom = inset
            collection.verticalScrollIndicatorInsets.bottom = inset
            if wasAtEnd && !collection.isDragging && !collection.isDecelerating {
                collection.contentOffset.y = maximumOffset(in: collection)
            }
        }

        private func maximumOffset(in scrollView: UIScrollView) -> CGFloat {
            max(-scrollView.adjustedContentInset.top,
                scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
        }

        func scrollToLastIfRequested(_ request: Int) {
            guard scrolledRequest != request, scheduledRequest != request, let collection,
                  collection.window != nil, collection.bounds.height > 0, !orderedPaths.isEmpty else { return }
            scheduledRequest = request
            let generation = scrollGeneration
            DispatchQueue.main.async { [weak self, weak collection] in
                guard let self else { return }
                if self.scheduledRequest == request { self.scheduledRequest = nil }
                guard let collection, self.scrollGeneration == generation,
                      self.parent.newestScrollRequest == request, let path = self.orderedPaths.last,
                      collection.numberOfSections > path.section,
                      collection.numberOfItems(inSection: path.section) > path.item else { return }
                self.scrolledRequest = request
                collection.layoutIfNeeded()
                collection.scrollToItem(at: path, at: .bottom, animated: false)
            }
        }

        init(_ parent: GalleryGrid) { self.parent = parent; super.init(); rebuildIndex() }
        func rebuildIndex() {
            positions.removeAll(); orderedPaths.removeAll(); orderedIDs.removeAll(); pathOffsets.removeAll()
            for section in parent.groups.indices {
                for index in parent.groups[section].items.indices {
                    let path = IndexPath(item: index, section: section)
                    positions[parent.groups[section].items[index].id] = path
                    pathOffsets[path] = orderedPaths.count; orderedPaths.append(path)
                    orderedIDs.append(parent.groups[section].items[index].id)
                }
            }
        }
        func numberOfSections(in collectionView: UICollectionView) -> Int { parent.groups.count }
        func collectionView(_ collectionView: UICollectionView, itemsForBeginning session: UIDragSession, at indexPath: IndexPath) -> [UIDragItem] {
            let item = parent.groups[indexPath.section].items[indexPath.item]
            guard parent.canSelect(item), let makeItems = parent.dragItems else { return [] }
            // UIKit invokes this delegate once for every selected index path.
            let selectedItems = GalleryDragSelection.item(item, selected: parent.selected, selecting: parent.selecting)
            guard !selectedItems.isEmpty else { return [] }
            heldForSharing = nil
            return makeItems(selectedItems)
        }
        func collectionView(_ collectionView: UICollectionView, dragSessionWillBegin session: UIDragSession) {
            FotomarcoHaptics.play(.galleryHold)
        }
        private var visibilityScheduled = false

        private func reportVisible(_ view: UICollectionView) {
            guard parent.visibleItems != nil, !visibilityScheduled else { return }
            visibilityScheduled = true
            DispatchQueue.main.async { [weak self, weak view] in
                guard let self, let view else { return }
                self.visibilityScheduled = false
                let ids = view.indexPathsForVisibleItems.compactMap { self.pathOffsets[$0] }.compactMap {
                    self.orderedIDs.indices.contains($0) ? self.orderedIDs[$0] : nil
                }
                self.parent.visibleItems?(Set(ids))
            }
        }

        func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell,
                            forItemAt indexPath: IndexPath) { reportVisible(collectionView) }

        func collectionView(_ collectionView: UICollectionView, didEndDisplaying cell: UICollectionViewCell,
                            forItemAt indexPath: IndexPath) { reportVisible(collectionView) }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            scrollGeneration += 1
            scrolledRequest = parent.newestScrollRequest
            scheduledRequest = nil
            parent.userStartedScrolling?()
        }
        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { parent.groups[section].items.count }
        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "tile", for: indexPath) as! GallerySelectionCell
            let item = parent.groups[indexPath.section].items[indexPath.item]
            cell.contentConfiguration = UIHostingConfiguration { parent.tile(item) }.margins(.all, 0)
            cell.selectionMode = parent.selecting && parent.canSelect(item)
            cell.showSelected(parent.selected.contains(item.id))
            if parent.longPress != nil && parent.canSelect(item) {
                cell.accessibilityCustomActions = [
                    UIAccessibilityCustomAction(name: "Selecionar foto") { [weak self] _ in
                        self?.parent.selecting = true; self?.parent.selected.insert(item.id)
                        self?.synchronizeSelection(); return true
                    },
                    UIAccessibilityCustomAction(name: "Compartilhar esta foto") { [weak self] _ in
                        guard let self, self.parent.selected.contains(item.id) else { return false }
                        self.parent.longPress?(item); return true
                    }
                ]
            } else {
                cell.accessibilityCustomActions = nil
            }
            return cell
        }
        func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String, at indexPath: IndexPath) -> UICollectionReusableView {
            let header = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: "header", for: indexPath) as! GallerySectionHeader
            header.label.text = parent.groups[indexPath.section].title
            return header
        }
        func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt indexPath: IndexPath) -> CGSize {
            let count = max(1, parent.columns)
            let side = floor((collectionView.bounds.width - CGFloat(count - 1) * 3) / CGFloat(count))
            return CGSize(width: max(1, side), height: max(1, side))
        }
        func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, referenceSizeForHeaderInSection section: Int) -> CGSize {
            guard parent.showsSectionHeaders, parent.groups.indices.contains(section) else { return .zero }
            let font = UIFont.preferredFont(forTextStyle: .headline, compatibleWith: collectionView.traitCollection)
            let width = collectionView.bounds.width
            let title = parent.groups[section].title as NSString
            let height = title.boundingRect(with: CGSize(width: max(1, width - 24), height: .greatestFiniteMagnitude),
                                            options: [.usesLineFragmentOrigin, .usesFontLeading],
                                            attributes: [.font: font], context: nil).height
            return CGSize(width: width, height: max(44, ceil(height) + 20))
        }
        func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
            FotomarcoHaptics.play(.gallery)
            let item = parent.groups[indexPath.section].items[indexPath.item]
            if parent.selecting {
                guard parent.canSelect(item) else { collectionView.deselectItem(at: indexPath, animated: false); return }
                parent.selected.insert(item.id)
                (collectionView.cellForItem(at: indexPath) as? GallerySelectionCell)?.showSelected(true)
            } else {
                collectionView.deselectItem(at: indexPath, animated: false)
                parent.open(item)
            }
        }
        func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
            guard parent.selecting else { return }
            FotomarcoHaptics.play(.gallery)
            parent.selected.remove(parent.groups[indexPath.section].items[indexPath.item].id)
            (collectionView.cellForItem(at: indexPath) as? GallerySelectionCell)?.showSelected(false)
        }
        func collectionView(_ collectionView: UICollectionView, shouldBeginMultipleSelectionInteractionAt indexPath: IndexPath) -> Bool { false }
        func synchronizeSelection() {
            guard let collection else { return }
            let paths = Set(parent.selecting ? parent.selected.compactMap { positions[$0] } : [])
            let current = Set(collection.indexPathsForSelectedItems ?? [])
            for path in current.subtracting(paths) {
                collection.deselectItem(at: path, animated: false)
            }
            for path in paths.subtracting(current) { collection.selectItem(at: path, animated: false, scrollPosition: []) }
            for case let cell as GallerySelectionCell in collection.visibleCells {
                if let path = collection.indexPath(for: cell) {
                    let item = parent.groups[path.section].items[path.item]
                    cell.selectionMode = parent.selecting && parent.canSelect(item)
                    cell.showSelected(parent.selected.contains(item.id))
                    if parent.longPress != nil && parent.canSelect(item) {
                        cell.accessibilityCustomActions = [
                            UIAccessibilityCustomAction(name: "Selecionar foto") { [weak self] _ in
                                self?.parent.selecting = true; self?.parent.selected.insert(item.id)
                                self?.synchronizeSelection(); return true
                            },
                            UIAccessibilityCustomAction(name: "Compartilhar esta foto") { [weak self] _ in
                                guard let self, self.parent.selected.contains(item.id) else { return false }
                                self.parent.longPress?(item); return true
                            }
                        ]
                    }
                }
            }
        }
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let collection else { return false }
            if let swipe = cameraSwipeRecognizer, gestureRecognizer === swipe {
                let velocity = swipe.velocity(in: collection)
                return !parent.selecting && parent.dragToCamera != nil && velocity.x > abs(velocity.y) * 1.35
            }
            if gestureRecognizer is UIPinchGestureRecognizer { return !parent.selecting }
            guard collection.indexPathForItem(at: gestureRecognizer.location(in: collection)) != nil else { return false }
            if gestureRecognizer is UILongPressGestureRecognizer { return parent.selecting || parent.longPress != nil }
            return false
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            gestureRecognizer is UIPinchGestureRecognizer
        }
        @objc func cameraSwipe(_ swipe: UIPanGestureRecognizer) {
            // The collection moves during this gesture. Measure the finger in fixed window coordinates.
            let distance = swipe.translation(in: swipe.view?.window).x
            switch swipe.state {
            case .began, .changed: parent.dragToCamera?(distance, false)
            case .ended: parent.dragToCamera?(distance, true)
            case .cancelled, .failed: parent.dragToCamera?(0, true)
            default: break
            }
        }
        @objc func pinch(_ gesture: UIPinchGestureRecognizer) {
            guard gesture.state == .ended else { return }
            parent.columns = GalleryZoom.next(columns: parent.columns, magnification: gesture.scale)
        }
        @objc func preview(_ gesture: UILongPressGestureRecognizer) {
            guard let collection else { return }
            let point = gesture.location(in: collection)
            switch gesture.state {
            case .began:
                guard let path = collection.indexPathForItem(at: point) else { return }
                let item = parent.groups[path.section].items[path.item]
                guard parent.canSelect(item) else { return }
                let wasSelecting = parent.selecting
                dragInitial = parent.selected
                dragAdds = !dragInitial.contains(item.id)
                if !wasSelecting { parent.selecting = true; parent.selected.insert(item.id) }
                else if dragAdds { parent.selected.insert(item.id) }
                synchronizeSelection()
                dragOrigin = path; holdPoint = point; holdDragging = false
                lastPoint = point
                FotomarcoHaptics.play(.galleryHold)
                heldForSharing = parent.longPress != nil && wasSelecting &&
                    dragInitial.contains(item.id) && lastHeldPhoto == item.id ? item : nil
                lastHeldPhoto = item.id
            case .changed:
                lastPoint = point
                if let start = holdPoint, hypot(point.x - start.x, point.y - start.y) > 12 {
                    heldForSharing = nil
                    lastHeldPhoto = nil
                    if !holdDragging {
                        holdDragging = true
                        let displayLink = CADisplayLink(target: self, selector: #selector(autoScroll))
                        displayLink.add(to: .main, forMode: .common); timer = displayLink
                    }
                }
                if holdDragging, let path = collection.indexPathForItem(at: point) { applyRange(to: path) }
            case .ended:
                let item = heldForSharing
                heldForSharing = nil
                if let item, parent.selecting, parent.selected.contains(item.id), !holdDragging {
                    lastHeldPhoto = nil
                    parent.longPress?(item)
                }
                holdPoint = nil
                timer?.invalidate(); timer = nil; dragOrigin = nil; lastPoint = nil
            default:
                heldForSharing = nil; lastHeldPhoto = nil; holdPoint = nil
                timer?.invalidate(); timer = nil; dragOrigin = nil; lastPoint = nil
            }
        }
        private func applyRange(to end: IndexPath) {
            guard let start = dragOrigin else { return }
            guard let a = pathOffsets[start], let b = pathOffsets[end] else { return }
            let range = GallerySelectionRange.applying(orderedIDs, from: a, through: b, initial: dragInitial, selecting: dragAdds)
            parent.selected = range.filter { id in
                guard let path = positions[id] else { return false }
                return parent.canSelect(parent.groups[path.section].items[path.item])
            }
            synchronizeSelection()
        }
        @objc private func autoScroll() {
            guard let collection, let point = lastPoint else { return }
            let visibleY = point.y - collection.contentOffset.y
            let edge: CGFloat = 52
            let speed: CGFloat = visibleY < edge ? -8 : visibleY > collection.bounds.height - edge ? 8 : 0
            guard speed != 0 else { return }
            let maximum = maximumOffset(in: collection)
            let y = min(max(-collection.adjustedContentInset.top, collection.contentOffset.y + speed), maximum)
            let delta = y - collection.contentOffset.y
            guard delta != 0 else { return }
            collection.contentOffset.y = y
            lastPoint = CGPoint(x: point.x, y: point.y + delta)
            if let next = lastPoint, let path = collection.indexPathForItem(at: next) { applyRange(to: path) }
        }
        func stopAutoScroll() { heldForSharing = nil; timer?.invalidate(); timer = nil; dragOrigin = nil; lastPoint = nil }
        deinit { timer?.invalidate() }
    }
}

private final class GallerySelectionCell: UICollectionViewCell {
    private let selectionOverlay = UIView()
    private let badge = UIView()
    private let check = UIImageView(image: UIImage(systemName: "checkmark",
        withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .bold)))

    var selectionMode = false {
        didSet {
            if !selectionMode { showSelected(false) }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        selectionOverlay.translatesAutoresizingMaskIntoConstraints = false
        selectionOverlay.isUserInteractionEnabled = false
        selectionOverlay.backgroundColor = .black.withAlphaComponent(0.15)
        selectionOverlay.isHidden = true
        addSubview(selectionOverlay)

        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.backgroundColor = .systemBlue
        badge.layer.cornerRadius = 13
        badge.layer.borderWidth = 1.5
        badge.layer.borderColor = UIColor.white.cgColor
        selectionOverlay.addSubview(badge)

        check.translatesAutoresizingMaskIntoConstraints = false
        check.tintColor = .white
        check.contentMode = .center
        badge.addSubview(check)
        NSLayoutConstraint.activate([
            selectionOverlay.leadingAnchor.constraint(equalTo: leadingAnchor),
            selectionOverlay.trailingAnchor.constraint(equalTo: trailingAnchor),
            selectionOverlay.topAnchor.constraint(equalTo: topAnchor),
            selectionOverlay.bottomAnchor.constraint(equalTo: bottomAnchor),
            badge.trailingAnchor.constraint(equalTo: selectionOverlay.trailingAnchor, constant: -6),
            badge.bottomAnchor.constraint(equalTo: selectionOverlay.bottomAnchor, constant: -6),
            badge.widthAnchor.constraint(equalToConstant: 26),
            badge.heightAnchor.constraint(equalToConstant: 26),
            check.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            check.centerYAnchor.constraint(equalTo: badge.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        bringSubviewToFront(selectionOverlay)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        selectionMode = false
    }

    func showSelected(_ selected: Bool) {
        let visible = selectionMode && selected
        selectionOverlay.isHidden = !visible
        if visible { accessibilityTraits.insert(.selected) }
        else { accessibilityTraits.remove(.selected) }
        bringSubviewToFront(selectionOverlay)
    }
}

private final class GallerySectionHeader: UICollectionReusableView {
    let label = UILabel()
    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .preferredFont(forTextStyle: .headline)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.accessibilityTraits.insert(.header)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
                                     label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
                                     label.centerYAnchor.constraint(equalTo: centerYAnchor),
                                     label.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 10),
                                     label.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -10)])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
