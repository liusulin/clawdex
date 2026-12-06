import AppKit

enum OverlaySize: String, CaseIterable {
    case mini, small, standard, large

    var name: String {
        switch self {
        case .mini: return "迷你"
        case .small: return "小"
        case .standard: return "标准"
        case .large: return "大"
        }
    }

    var petScale: CGFloat {
        switch self {
        case .mini: return 0.375
        case .small: return 0.5
        case .standard: return 0.75
        case .large: return 1
        }
    }

    var bubbleScale: CGFloat {
        switch self {
        case .mini: return 0.7
        case .small: return 0.8
        case .standard: return 1
        case .large: return 1.2
        }
    }
}

enum BubbleField: String, CaseIterable {
    case session, operation, duration, message

    var name: String {
        switch self {
        case .session: return "会话名称"
        case .operation: return "当前操作或命令"
        case .duration: return "用时"
        case .message: return "Claude 的文字更新"
        }
    }
}

final class DisplayPreferences: NSObject {
    private let defaults: UserDefaults
    private(set) var petSize: OverlaySize
    private(set) var bubbleSize: OverlaySize
    private(set) var fields: Set<BubbleField>
    var didChange: (() -> Void)?
    var preview: (() -> Void)?

    init(defaults: UserDefaults) {
        self.defaults = defaults
        petSize = defaults.string(forKey: "petSize").flatMap(OverlaySize.init(rawValue:)) ?? .small
        bubbleSize = defaults.string(forKey: "bubbleSize").flatMap(OverlaySize.init(rawValue:)) ?? .small
        if let list = defaults.stringArray(forKey: "bubbleFields") {
            fields = Set(list.compactMap(BubbleField.init(rawValue:)))
            if !fields.isEmpty && !defaults.bool(forKey: "sessionFieldConfigured") { fields.insert(.session) }
        } else {
            fields = Set(BubbleField.allCases)
        }
        super.init()
    }

    func menu() -> NSMenu {
        let menu = NSMenu()
        func addGroup(_ title: String) -> NSMenu {
            let group = NSMenu(title: title)
            menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = group
            return group
        }
        for (name, selected, action) in [
            ("宠物大小", petSize, #selector(changePetSize(_:))),
            ("气泡大小", bubbleSize, #selector(changeBubbleSize(_:)))
        ] {
            let group = addGroup(name)
            for size in OverlaySize.allCases {
                let item = group.addItem(withTitle: size.name, action: action, keyEquivalent: "")
                item.target = self
                item.representedObject = size.rawValue
                item.state = size == selected ? .on : .off
            }
        }
        let contents = addGroup("显示内容")
        for field in BubbleField.allCases {
            let item = contents.addItem(withTitle: field.name, action: #selector(toggleField(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = field.rawValue
            item.state = fields.contains(field) ? .on : .off
        }
        menu.addItem(.separator())
        let sample = menu.addItem(withTitle: "预览气泡", action: #selector(showPreview), keyEquivalent: "")
        sample.target = self
        menu.autoenablesItems = false
        sample.isEnabled = !fields.isEmpty
        return menu
    }

    @objc private func changePetSize(_ item: NSMenuItem) {
        guard let key = item.representedObject as? String, let size = OverlaySize(rawValue: key) else { return }
        petSize = size
        defaults.set(key, forKey: "petSize")
        didChange?()
    }

    @objc private func changeBubbleSize(_ item: NSMenuItem) {
        guard let key = item.representedObject as? String, let size = OverlaySize(rawValue: key) else { return }
        bubbleSize = size
        defaults.set(key, forKey: "bubbleSize")
        didChange?()
    }

    @objc private func toggleField(_ item: NSMenuItem) {
        guard let key = item.representedObject as? String, let field = BubbleField(rawValue: key) else { return }
        if !fields.insert(field).inserted { fields.remove(field) }
        defaults.set(true, forKey: "sessionFieldConfigured")
        defaults.set(BubbleField.allCases.filter(fields.contains).map(\.rawValue), forKey: "bubbleFields")
        didChange?()
    }

    @objc private func showPreview() { preview?() }
}
