import Foundation

struct PreviewSet: Identifiable {
    let id = UUID()
    let items: [URL]
    let initial: URL
    let merged: Bool
}

// This position also identifies the correct photo for a number key pressed
// immediately after an arrow key, before the scrolling animation has ended.
struct Paging {
    let count: Int
    private(set) var index: Int
    init(count: Int, initial: Int) {
        self.count = count
        index = min(max(initial,0),max(0,count-1))
    }
    var previous: Bool { index > 0 }
    var next: Bool { index + 1 < count }
    func nearest(_ offset: CGFloat, width: CGFloat) -> Int {
        guard count > 0, width > 0, width.isFinite, offset.isFinite else { return index }
        return Int(min(CGFloat(count-1),max(0,(offset / width).rounded())))
    }
    @discardableResult mutating func move(to target: Int) -> Bool {
        guard target >= 0, target < count, target != index else { return false }
        index = target
        return true
    }
    static func score(for key: String) -> Int? {
        guard key.count == 1, let n = Int(key), (0...5).contains(n) else { return nil }
        return n
    }
}

// A single hardware press can reach both UIKit and the arrow-button callback.
struct ArrowGate {
    enum Input: Equatable { case command, press, hardware }
    private var last: (direction: Int, source: Input, time: TimeInterval)?
    mutating func accept(_ direction: Int, from source: Input, at time: TimeInterval) -> Bool {
        guard direction == -1 || direction == 1 else { return false }
        if let last, last.direction == direction {
            let interval = time - last.time
            if interval < 0.035 || (source != last.source && interval < 0.090) { return false }
        }
        last = (direction,source,time)
        return true
    }
}
