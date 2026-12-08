// The scan's own test: every shape it must catch, and the safe forms it must pass.
final class Leaky {
    var delegate: AnyObject?
    weak var safeDelegate: AnyObject?
    var token: Any?
    var link: CADisplayLink?
    func start() {
        token = NotificationCenter.default.addObserver(forName: .x, object: nil, queue: .main) { _ in
            self.go()
        }
        link = CADisplayLink(target: self, selector: #selector(tick))
        let ok = pub.sink { [weak self] v in self?.go(v) }
        let t = Timer(timeInterval: 1, repeats: true) { _ in self.go() }
        let safe = Timer(timeInterval: 1, repeats: true) { [weak self, weak other] _ in self?.go() }
        let named = NotificationCenter.default.addObserver(forName: .x, object: nil, queue: .main, using: handler)
    }
}
