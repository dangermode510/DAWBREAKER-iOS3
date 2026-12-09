// Display text is not under test here.
enum PanReadout { static func text(_ v: Double) -> String { "" } }
enum ParameterDisplay {
    static let mutesAtMinimum: Set<ParameterID> = []
    static func text(_ s: ParameterSpec, _ v: Double, context: Double?) -> String? { nil }
    static func db(_ v: Double) -> String { "" }
    static func hz(_ v: Double) -> String { "" }
    static func ms(_ v: Double) -> String { "" }
    static func context(_ id: ParameterID) -> ParameterID? { nil }
}
