// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// The preview's actual sample rate and the parameter order belong to the stock engine.
/// This is a test signal through an isolated DSP instance, not a simulated staircase.
func nativeSuperSamplerDesign(sampleRate: Double) -> SuperSamplerNativeDesign {
    let preview = SuperSamplerPreview()
    return SuperSamplerNativeDesign { params in
        let values = SuperSampler.params.map { params.value($0.spec.id.rawValue) }
        let wave = preview.wave(values: values, sampleRate: sampleRate)
        return SuperSamplerFaceWave(input: wave.input, output: wave.output)
    }
}
