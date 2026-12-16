import Foundation

public struct SessionPosition: Codable, Equatable {
    public var current: String?
    public var previous: String?
    public var currentTarget: WindowTarget?
    public var previousTarget: WindowTarget?

    public init(current: String? = nil, previous: String? = nil) {
        self.current = current; self.previous = previous
    }

    public mutating func record(_ target: WindowTarget) {
        let same = currentTarget.map { WindowTargetIdentity($0) == WindowTargetIdentity(target) }
            ?? (current == target.label)
        if !same {
            previous = current
            previousTarget = currentTarget
        }
        current = target.label
        currentTarget = target
    }
}
