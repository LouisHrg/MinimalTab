import AppKit

final class SwitcherContentView: NSView {
    private let contentStackView = NSStackView()
    private let itemStackView = NSStackView()
    private let pageIndicatorView = PageIndicatorView()
    private let maxVisibleItems = 8

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    override var fittingSize: NSSize {
        let stackSize = contentStackView.fittingSize
        return NSSize(width: stackSize.width + 36, height: stackSize.height + 36)
    }

    func update(candidates: [AppCandidate], selectedIndex: Int) {
        itemStackView.arrangedSubviews.forEach { view in
            itemStackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        visibleCandidates(candidates: candidates, selectedIndex: selectedIndex).forEach { item in
            let view = AppItemView()
            view.update(candidate: item.candidate, isSelected: item.index == selectedIndex)
            itemStackView.addArrangedSubview(view)
        }

        let pageCount = pageCount(for: candidates.count)
        pageIndicatorView.update(pageCount: pageCount, currentPage: pageIndex(for: selectedIndex))
        pageIndicatorView.isHidden = pageCount <= 1
    }

    private func configure() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.82).cgColor
        layer?.cornerRadius = 22
        layer?.masksToBounds = true

        contentStackView.orientation = .vertical
        contentStackView.alignment = .centerX
        contentStackView.distribution = .gravityAreas
        contentStackView.spacing = 12
        contentStackView.translatesAutoresizingMaskIntoConstraints = false

        itemStackView.orientation = .horizontal
        itemStackView.alignment = .centerY
        itemStackView.distribution = .gravityAreas
        itemStackView.spacing = 10
        itemStackView.translatesAutoresizingMaskIntoConstraints = false

        contentStackView.addArrangedSubview(itemStackView)
        contentStackView.addArrangedSubview(pageIndicatorView)

        addSubview(contentStackView)

        NSLayoutConstraint.activate([
            contentStackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            contentStackView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            contentStackView.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            contentStackView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18)
        ])
    }

    private func visibleCandidates(candidates: [AppCandidate], selectedIndex: Int) -> [(index: Int, candidate: AppCandidate)] {
        guard candidates.count > maxVisibleItems else {
            return candidates.enumerated().map { ($0.offset, $0.element) }
        }

        let start = pageIndex(for: selectedIndex) * maxVisibleItems
        let end = min(start + maxVisibleItems, candidates.count)

        return (start ..< end).map { index in
            (index, candidates[index])
        }
    }

    private func pageCount(for itemCount: Int) -> Int {
        guard itemCount > 0 else {
            return 0
        }

        return Int(ceil(Double(itemCount) / Double(maxVisibleItems)))
    }

    private func pageIndex(for selectedIndex: Int) -> Int {
        selectedIndex / maxVisibleItems
    }
}

private final class PageIndicatorView: NSView {
    private let stackView = NSStackView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    func update(pageCount: Int, currentPage: Int) {
        stackView.arrangedSubviews.forEach { view in
            stackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        guard pageCount > 1 else {
            return
        }

        for page in 0 ..< pageCount {
            let dotView = PageDotView()
            dotView.update(isCurrent: page == currentPage)
            stackView.addArrangedSubview(dotView)
        }
    }

    private func configure() {
        translatesAutoresizingMaskIntoConstraints = false

        stackView.orientation = .horizontal
        stackView.alignment = .centerY
        stackView.distribution = .gravityAreas
        stackView.spacing = 6
        stackView.translatesAutoresizingMaskIntoConstraints = false

        addSubview(stackView)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 8),

            stackView.centerXAnchor.constraint(equalTo: centerXAnchor),
            stackView.centerYAnchor.constraint(equalTo: centerYAnchor),
            stackView.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor),
            stackView.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)
        ])
    }
}

private final class PageDotView: NSView {
    private var widthConstraint: NSLayoutConstraint?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    func update(isCurrent: Bool) {
        widthConstraint?.constant = isCurrent ? 18 : 6
        layer?.backgroundColor = isCurrent
            ? NSColor.white.withAlphaComponent(0.9).cgColor
            : NSColor.white.withAlphaComponent(0.28).cgColor
    }

    private func configure() {
        wantsLayer = true
        layer?.cornerRadius = 3
        layer?.masksToBounds = true

        translatesAutoresizingMaskIntoConstraints = false

        widthConstraint = widthAnchor.constraint(equalToConstant: 6)
        widthConstraint?.isActive = true

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 6)
        ])
    }
}

private final class AppItemView: NSView {
    private let imageView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configure()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        configure()
    }

    func update(candidate: AppCandidate, isSelected: Bool) {
        imageView.image = candidate.icon
        titleLabel.stringValue = candidate.title
        subtitleLabel.stringValue = candidate.subtitle ?? ""
        subtitleLabel.isHidden = candidate.subtitle == nil

        layer?.backgroundColor = isSelected
            ? NSColor.controlAccentColor.withAlphaComponent(0.34).cgColor
            : NSColor.white.withAlphaComponent(0.07).cgColor
        layer?.borderColor = isSelected
            ? NSColor.controlAccentColor.withAlphaComponent(0.95).cgColor
            : NSColor.white.withAlphaComponent(0.12).cgColor
        layer?.borderWidth = isSelected ? 2 : 1

        titleLabel.textColor = isSelected ? .white : .labelColor
        subtitleLabel.textColor = isSelected
            ? NSColor.white.withAlphaComponent(0.82)
            : NSColor.secondaryLabelColor
    }

    private func configure() {
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.masksToBounds = true

        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.alignment = .center
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 1
        titleLabel.textColor = .labelColor
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.alignment = .center
        subtitleLabel.font = .systemFont(ofSize: 10, weight: .medium)
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.maximumNumberOfLines = 1
        subtitleLabel.textColor = .secondaryLabelColor
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(imageView)
        addSubview(titleLabel)
        addSubview(subtitleLabel)

        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 108),
            heightAnchor.constraint(equalToConstant: 104),

            imageView.topAnchor.constraint(equalTo: topAnchor, constant: 13),
            imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 48),
            imageView.heightAnchor.constraint(equalToConstant: 48),

            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            titleLabel.topAnchor.constraint(equalTo: imageView.bottomAnchor, constant: 8),

            subtitleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            subtitleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -8)
        ])
    }
}
