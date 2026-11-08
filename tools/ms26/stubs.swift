// Test stub: the DSP-side value migration is not needed to check banks, ids and filtering.
enum PanelPresetMigration {
    static func values(_ old: [Float], cables: [PanelCable]) -> [Float] { old }
    static func pwShapesEveryWaveIsSafe(_ v: [Float], cables: [PanelCable]) -> Bool { false }
}
