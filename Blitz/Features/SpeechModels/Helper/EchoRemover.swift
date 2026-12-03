import CoreML
import Foundation

/// LocalVQE, 256 ms a call, its recurrent state carried between calls as FluidAudio carries it.
final class EchoRemover {
    static let samplesPerCall = 4_096
    private static let stateInput = "in_"
    private static let stateOutput = "out_"

    private let model: MLModel
    private let callShape: [Int]
    private let stateShapes: [String: (shape: [Int], type: MLMultiArrayDataType)]
    private var states: [String: MLMultiArray] = [:]

    init(directory: URL) throws {
        model = try SpeechTensor.load(
            String(SpeechModel.echoModel.dropLast(".mlmodelc".count)), at: directory, units: .cpuOnly)
        let description = model.modelDescription
        guard
            let microphone = description.inputDescriptionsByName["mic"]?.multiArrayConstraint,
            microphone.shape.map(\.intValue).reduce(1, *) == Self.samplesPerCall,
            description.inputDescriptionsByName["ref"]?.multiArrayConstraint?.shape == microphone.shape,
            description.outputDescriptionsByName["enhanced"] != nil
        else { throw SpeechInferenceError.incompatibleModel }
        var shapes: [String: (shape: [Int], type: MLMultiArrayDataType)] = [:]
        for (name, input) in description.inputDescriptionsByName where name.hasPrefix(Self.stateInput) {
            let state = String(name.dropFirst(Self.stateInput.count))
            guard let constraint = input.multiArrayConstraint,
                description.outputDescriptionsByName[Self.stateOutput + state] != nil
            else { throw SpeechInferenceError.incompatibleModel }
            shapes[state] = (constraint.shape.map(\.intValue), constraint.dataType)
        }
        guard !shapes.isEmpty else { throw SpeechInferenceError.incompatibleModel }
        callShape = microphone.shape.map(\.intValue)
        stateShapes = shapes
    }

    /// Whole calls only; the output keeps the input's length, a hop late on its clock.
    func clean(microphone: ArraySlice<Float>, speakers: ArraySlice<Float>, resets: Bool) throws -> [Float] {
        guard microphone.count == speakers.count, microphone.count % Self.samplesPerCall == 0 else {
            throw SpeechInferenceError.invalidAudio
        }
        if resets { states = [:] }
        var output: [Float] = []
        output.reserveCapacity(microphone.count)
        var start = microphone.startIndex
        let offset = speakers.startIndex - microphone.startIndex
        do {
            while start < microphone.endIndex {
                let end = start + Self.samplesPerCall
                try autoreleasepool {
                    output += try call(microphone[start..<end], speakers[start + offset..<end + offset])
                }
                start = end
            }
        } catch {
            states = [:]
            throw error
        }
        return output
    }

    private func call(_ microphone: ArraySlice<Float>, _ speakers: ArraySlice<Float>) throws -> [Float] {
        if states.isEmpty {
            for (name, state) in stateShapes {
                states[name] = try SpeechTensor.zeros(state.shape, type: state.type)
            }
        }
        var inputs: [String: MLMultiArray] = [
            "mic": try array(microphone), "ref": try array(speakers)
        ]
        for (name, state) in states { inputs[Self.stateInput + name] = state }
        let features = try SpeechTensor.predict(model, inputs)
        for name in stateShapes.keys {
            states[name] = try SpeechTensor.array(Self.stateOutput + name, from: features)
        }
        let enhanced = try SpeechTensor.array("enhanced", from: features)
        guard enhanced.count == Self.samplesPerCall else { throw SpeechInferenceError.incompatibleModel }
        return (0..<Self.samplesPerCall).map { enhanced[$0].floatValue }
    }

    private func array(_ samples: ArraySlice<Float>) throws -> MLMultiArray {
        let array = try SpeechTensor.zeros(callShape)
        array.withUnsafeMutableBufferPointer(ofType: Float.self) { buffer, _ in
            for (index, sample) in samples.enumerated() { buffer[index] = sample }
        }
        return array
    }
}
