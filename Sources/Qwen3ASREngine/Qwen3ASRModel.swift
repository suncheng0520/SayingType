import Foundation
import MLX

/// What `config.json` says about a Qwen3-ASR model. Only the fields this code acts on.
struct Qwen3ASRConfiguration: Decodable {

    struct Audio: Decodable {
        var numMelBins: Int
        var encoderLayers: Int
        var encoderAttentionHeads: Int
        var dModel: Int
        /// Half the number of frames the encoder convolves at a time.
        var nWindow: Int
        /// How many frames may see each other in the encoder's attention.
        var nWindowInfer: Int
    }

    struct Text: Decodable {
        var hiddenSize: Int
        var numHiddenLayers: Int
        var numAttentionHeads: Int
        var numKeyValueHeads: Int
        var headDim: Int
        var rmsNormEps: Float
        var ropeTheta: Float
    }

    struct Thinker: Decodable {
        var audioConfig: Audio
        var textConfig: Text
    }

    /// Present when the weights are stored in a few bits each.
    struct Quantization: Decodable {
        var groupSize: Int
        var bits: Int
    }

    var thinkerConfig: Thinker
    var quantization: Quantization?

    init(folder: URL) throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let data = try Data(contentsOf: folder.appendingPathComponent("config.json"))
        self = try decoder.decode(Self.self, from: data)
    }
}

enum Qwen3ASRModelError: Error, CustomStringConvertible {
    case missingWeight(String)

    var description: String {
        switch self {
        case .missingWeight(let name):
            "the model file has no “\(name)”, so it is incomplete or not a Qwen3-ASR model"
        }
    }
}

/// The arrays in a weights file, by name, where a missing one is an error with the name in
/// it rather than a crash further on.
private struct WeightFile {
    let arrays: [String: MLXArray]
    let quantization: Qwen3ASRConfiguration.Quantization?

    func array(_ name: String) throws -> MLXArray {
        guard let array = arrays[name] else { throw Qwen3ASRModelError.missingWeight(name) }
        return array
    }

    func projection(_ prefix: String, bias: Bool) throws -> Projection {
        let weight = try array(prefix + ".weight")
        let bias = bias ? try array(prefix + ".bias") : nil
        // A quantised matrix is stored as packed integers with a scale and an offset for
        // every group of them, and those two extra arrays are how one is recognised.
        if let quantization, arrays[prefix + ".scales"] != nil {
            return Projection(
                weight: weight, bias: bias,
                packing: .init(
                    scales: try array(prefix + ".scales"),
                    offsets: try array(prefix + ".biases"),
                    groupSize: quantization.groupSize, bits: quantization.bits))
        }
        return Projection(weight: weight, bias: bias, packing: nil)
    }
}

/// A matrix the input is multiplied by, stored either plainly or packed.
private struct Projection {
    struct Packing {
        let scales: MLXArray
        let offsets: MLXArray
        let groupSize: Int
        let bits: Int
    }

    let weight: MLXArray
    let bias: MLXArray?
    let packing: Packing?

    func callAsFunction(_ input: MLXArray) -> MLXArray {
        let product =
            if let packing {
                quantizedMM(
                    input, weight, scales: packing.scales, biases: packing.offsets,
                    transpose: true, groupSize: packing.groupSize, bits: packing.bits)
            } else {
                matmul(input, weight.T)
            }
        return bias.map { product + $0 } ?? product
    }

    /// The rows for the given indices: the matrix read as a lookup table.
    func rows(_ indices: MLXArray) -> MLXArray {
        guard let packing else { return weight.take(indices, axis: 0) }
        return dequantized(
            weight.take(indices, axis: 0),
            scales: packing.scales.take(indices, axis: 0),
            biases: packing.offsets.take(indices, axis: 0),
            groupSize: packing.groupSize, bits: packing.bits)
    }
}

private func gelu(_ x: MLXArray) -> MLXArray {
    x * (1 + erf(x / Float(2).squareRoot())) / 2
}

// MARK: - Audio encoder

/// Turns the spectrogram into the sequence the language model reads in place of words:
/// thirteen vectors for every second of audio.
///
/// Three strided convolutions shrink the picture eightfold in time and in pitch, a stack of
/// transformer layers lets each moment see its surroundings, and a final projection puts the
/// result in the language model's own space.
///
/// Two things about it are unusual and matter for getting the same answer as the original.
/// The convolutions run on one second of audio at a time, each second on its own with its
/// own position numbering starting from zero, and a last second that is short is padded out
/// to full length first. And attention is confined to windows of eight seconds: a frame sees
/// the others in its window and nothing outside it.
private struct AudioEncoder {

    struct Layer {
        let attentionNorm: (weight: MLXArray, bias: MLXArray)
        let query: Projection
        let key: Projection
        let value: Projection
        let output: Projection
        let feedForwardNorm: (weight: MLXArray, bias: MLXArray)
        let expand: Projection
        let contract: Projection
    }

    let convolutions: [(weight: MLXArray, bias: MLXArray)]
    let flatten: Projection
    let layers: [Layer]
    let finalNorm: (weight: MLXArray, bias: MLXArray)
    let project: [Projection]
    let heads: Int
    let width: Int
    /// Frames convolved together: one second.
    let chunkFrames: Int
    /// Seconds of audio whose frames may attend to each other.
    let chunksPerWindow: Int

    init(weights: WeightFile, configuration: Qwen3ASRConfiguration.Audio) throws {
        func norm(_ prefix: String) throws -> (weight: MLXArray, bias: MLXArray) {
            (try weights.array(prefix + ".weight"), try weights.array(prefix + ".bias"))
        }
        let root = "audio_tower."
        convolutions = try (1...3).map {
            (
                try weights.array("\(root)conv2d\($0).weight"),
                try weights.array("\(root)conv2d\($0).bias")
            )
        }
        flatten = try weights.projection(root + "conv_out", bias: false)
        layers = try (0..<configuration.encoderLayers).map { index in
            let layer = "\(root)layers.\(index)."
            return Layer(
                attentionNorm: try norm(layer + "self_attn_layer_norm"),
                query: try weights.projection(layer + "self_attn.q_proj", bias: true),
                key: try weights.projection(layer + "self_attn.k_proj", bias: true),
                value: try weights.projection(layer + "self_attn.v_proj", bias: true),
                output: try weights.projection(layer + "self_attn.out_proj", bias: true),
                feedForwardNorm: try norm(layer + "final_layer_norm"),
                expand: try weights.projection(layer + "fc1", bias: true),
                contract: try weights.projection(layer + "fc2", bias: true))
        }
        finalNorm = try norm(root + "ln_post")
        project = [
            try weights.projection(root + "proj1", bias: true),
            try weights.projection(root + "proj2", bias: true),
        ]
        heads = configuration.encoderAttentionHeads
        width = configuration.dModel
        chunkFrames = configuration.nWindow * 2
        chunksPerWindow = max(1, configuration.nWindowInfer / chunkFrames)
    }

    /// - Parameter features: `[bands, frames]` from `LogMelSpectrogram`.
    /// - Returns: `[tokens, hidden]`, with `Qwen3ASRModel.audioTokenCount(frames:)` tokens.
    func callAsFunction(_ features: MLXArray) -> MLXArray {
        let frames = features.dim(1)
        let chunkCount = (frames + chunkFrames - 1) / chunkFrames
        let lastLength = frames - (chunkCount - 1) * chunkFrames
        // Every chunk is as long as the longest, which is a full second unless the whole
        // recording is shorter than that.
        let chunkLength = chunkCount > 1 ? chunkFrames : lastLength
        let padded =
            chunkLength * chunkCount > frames
            ? MLX.padded(features, widths: [[0, 0], [0, chunkLength * chunkCount - frames]])
            : features
        // [bands, chunks, length] to [chunks, bands, length, 1]: a batch of one-channel
        // pictures, pitch down the side and time along the bottom.
        var x =
            padded
            .reshaped(features.dim(0), chunkCount, chunkLength)
            .transposed(1, 0, 2)
            .expandedDimensions(axis: -1)
        for convolution in convolutions {
            x = gelu(conv2d(x, convolution.weight, stride: 2, padding: 1) + convolution.bias)
        }
        // [chunks, pitch, time, channels] to one vector per moment.
        let (chunks, pitch, time, channels) = x.shape4
        x = flatten(x.transposed(0, 2, 3, 1).reshaped(chunks, time, channels * pitch))
        x = x + Self.positions(count: time, width: width)

        // The padded end of the last chunk produced frames for audio that is not there.
        let lastValid = Self.convolvedLength(lastLength)
        var sequence = x.reshaped(chunks * time, width)
        if lastValid < time { sequence = sequence[0..<((chunks - 1) * time + lastValid)] }
        let total = sequence.dim(0)

        let window = time * chunksPerWindow
        let mask: MLXArray? = total > window ? Self.windowMask(total: total, window: window) : nil
        var hidden = sequence.expandedDimensions(axis: 0)
        for layer in layers {
            hidden = hidden + attention(layer, normalised(hidden, layer.attentionNorm), mask: mask)
            let inner = gelu(layer.expand(normalised(hidden, layer.feedForwardNorm)))
            hidden = hidden + layer.contract(inner)
        }
        hidden = normalised(hidden.squeezed(axis: 0), finalNorm)
        return project[1](gelu(project[0](hidden)))
    }

    private func normalised(_ x: MLXArray, _ norm: (weight: MLXArray, bias: MLXArray)) -> MLXArray {
        MLXFast.layerNorm(x, weight: norm.weight, bias: norm.bias, eps: 1e-5)
    }

    private func attention(_ layer: Layer, _ x: MLXArray, mask: MLXArray?) -> MLXArray {
        let (batch, length, _) = x.shape3
        let headWidth = width / heads
        func split(_ array: MLXArray) -> MLXArray {
            array.reshaped(batch, length, heads, headWidth).transposed(0, 2, 1, 3)
        }
        let scale = 1 / Float(headWidth).squareRoot()
        let attended = MLXFast.scaledDotProductAttention(
            queries: split(layer.query(x) * scale), keys: split(layer.key(x)),
            values: split(layer.value(x)), scale: 1, mask: mask)
        return layer.output(attended.transposed(0, 2, 1, 3).reshaped(batch, length, width))
    }

    /// How many frames are left of `frames` after the three convolutions, each of which
    /// halves and rounds up.
    static func convolvedLength(_ frames: Int) -> Int {
        (0..<3).reduce(frames) { length, _ in (length + 1) / 2 }
    }

    /// Sine and cosine position numbering, as `[count, width]`: sines in the first half of
    /// each row, cosines in the second, wavelengths from 2π up to 10000 · 2π.
    static func positions(count: Int, width: Int) -> MLXArray {
        let half = width / 2
        let step = log(10000.0) / Double(half - 1)
        var values = [Float](repeating: 0, count: count * width)
        for position in 0..<count {
            for index in 0..<half {
                let angle = Double(position) * exp(-step * Double(index))
                values[position * width + index] = Float(sin(angle))
                values[position * width + half + index] = Float(cos(angle))
            }
        }
        return MLXArray(values, [count, width])
    }

    /// Zero where two frames share a window and a large negative number where they do not,
    /// which attention adds before choosing what to look at.
    static func windowMask(total: Int, window: Int) -> MLXArray {
        var values = [Float](repeating: -1e9, count: total * total)
        for row in 0..<total {
            let start = row / window * window
            for column in start..<min(total, start + window) { values[row * total + column] = 0 }
        }
        return MLXArray(values, [1, 1, total, total])
    }
}

// MARK: - Language model

/// What one layer remembers of the tokens already read, so that reading the next one does
/// not mean reading all of them again.
private struct AttentionMemory {
    private var keys: MLXArray?
    private var values: MLXArray?
    /// How many tokens are remembered.
    private(set) var length = 0

    /// Adds the newest tokens and returns everything now held.
    mutating func extended(keys newKeys: MLXArray, values newValues: MLXArray)
        -> (keys: MLXArray, values: MLXArray)
    {
        let allKeys = keys.map { concatenated([$0, newKeys], axis: 2) } ?? newKeys
        let allValues = values.map { concatenated([$0, newValues], axis: 2) } ?? newValues
        keys = allKeys
        values = allValues
        length += newKeys.dim(2)
        return (allKeys, allValues)
    }
}

/// Qwen3, the language model that reads the encoded audio and writes the transcript.
///
/// An ordinary decoder-only transformer of the current kind: pre-normalised layers, rotary
/// position encoding, grouped-query attention with the queries and keys each normalised
/// first, and a gated feed-forward block. Its input and output share one table of token
/// vectors.
private struct LanguageModel {

    struct Layer {
        let attentionNorm: MLXArray
        let query: Projection
        let key: Projection
        let value: Projection
        let output: Projection
        let queryNorm: MLXArray
        let keyNorm: MLXArray
        let feedForwardNorm: MLXArray
        let gate: Projection
        let expand: Projection
        let contract: Projection
    }

    let tokens: Projection
    let layers: [Layer]
    let finalNorm: MLXArray
    let configuration: Qwen3ASRConfiguration.Text

    init(weights: WeightFile, configuration: Qwen3ASRConfiguration.Text) throws {
        self.configuration = configuration
        tokens = try weights.projection("model.embed_tokens", bias: false)
        layers = try (0..<configuration.numHiddenLayers).map { index in
            let layer = "model.layers.\(index)."
            return Layer(
                attentionNorm: try weights.array(layer + "input_layernorm.weight"),
                query: try weights.projection(layer + "self_attn.q_proj", bias: false),
                key: try weights.projection(layer + "self_attn.k_proj", bias: false),
                value: try weights.projection(layer + "self_attn.v_proj", bias: false),
                output: try weights.projection(layer + "self_attn.o_proj", bias: false),
                queryNorm: try weights.array(layer + "self_attn.q_norm.weight"),
                keyNorm: try weights.array(layer + "self_attn.k_norm.weight"),
                feedForwardNorm: try weights.array(layer + "post_attention_layernorm.weight"),
                gate: try weights.projection(layer + "mlp.gate_proj", bias: false),
                expand: try weights.projection(layer + "mlp.up_proj", bias: false),
                contract: try weights.projection(layer + "mlp.down_proj", bias: false))
        }
        finalNorm = try weights.array("model.norm.weight")
    }

    func newMemory() -> [AttentionMemory] {
        [AttentionMemory](repeating: AttentionMemory(), count: layers.count)
    }

    /// The vectors for a run of tokens, as `[count, hidden]`.
    func embed(_ numbers: [Int]) -> MLXArray {
        embed(MLXArray(numbers.map(Int32.init)))
    }

    /// The same for token numbers that are still an array, possibly one not yet computed.
    func embed(_ numbers: MLXArray) -> MLXArray {
        tokens.rows(numbers)
    }

    /// Reads `[count, hidden]` on top of whatever `memory` already holds and returns what
    /// the model makes of each position, as `[count, hidden]`.
    ///
    /// More than one vector at a time is only allowed on an empty memory, which is all
    /// that is needed: the whole prompt at once, then one token at a time.
    func read(_ input: MLXArray, memory: inout [AttentionMemory]) -> MLXArray {
        precondition(input.dim(0) == 1 || memory.allSatisfy { $0.length == 0 })
        let eps = configuration.rmsNormEps
        var hidden = input.expandedDimensions(axis: 0)
        for (index, layer) in layers.enumerated() {
            let attended = attention(
                layer, MLXFast.rmsNorm(hidden, weight: layer.attentionNorm, eps: eps),
                memory: &memory[index])
            hidden = hidden + attended
            let inner = MLXFast.rmsNorm(hidden, weight: layer.feedForwardNorm, eps: eps)
            let gate = layer.gate(inner)
            hidden = hidden + layer.contract(gate * sigmoid(gate) * layer.expand(inner))
        }
        return hidden.squeezed(axis: 0)
    }

    /// For each position given, as `[count, hidden]`, the score of every token in the
    /// vocabulary as the one to come next: `[count, vocabulary]`.
    ///
    /// Separate from `read` because scoring a position is a multiplication by the whole
    /// vocabulary, and of all the positions in a prompt only one or two need it.
    func scores(_ hidden: MLXArray) -> MLXArray {
        tokens(MLXFast.rmsNorm(hidden, weight: finalNorm, eps: configuration.rmsNormEps))
    }

    private func attention(_ layer: Layer, _ x: MLXArray, memory: inout AttentionMemory) -> MLXArray
    {
        let (batch, length, _) = x.shape3
        let headWidth = configuration.headDim
        let eps = configuration.rmsNormEps
        func heads(_ array: MLXArray, _ count: Int) -> MLXArray {
            array.reshaped(batch, length, count, headWidth)
        }
        func placed(_ array: MLXArray) -> MLXArray {
            MLXFast.RoPE(
                array.transposed(0, 2, 1, 3), dimensions: headWidth, traditional: false,
                base: configuration.ropeTheta, scale: 1, offset: memory.length)
        }
        let queries = placed(
            MLXFast.rmsNorm(
                heads(layer.query(x), configuration.numAttentionHeads), weight: layer.queryNorm,
                eps: eps))
        let keys = placed(
            MLXFast.rmsNorm(
                heads(layer.key(x), configuration.numKeyValueHeads), weight: layer.keyNorm,
                eps: eps))
        let values = heads(layer.value(x), configuration.numKeyValueHeads).transposed(0, 2, 1, 3)
        let all = memory.extended(keys: keys, values: values)
        // Reading several tokens at once, each may look only at those before it. One token
        // on its own is by construction the last, and may look at everything.
        let attended = MLXFast.scaledDotProductAttention(
            queries: queries, keys: all.keys, values: all.values,
            scale: 1 / Float(headWidth).squareRoot(), mask: length > 1 ? .causal : .none)
        return layer.output(attended.transposed(0, 2, 1, 3).reshaped(batch, length, -1))
    }
}

// MARK: - The model

/// Qwen3-ASR: an audio encoder feeding a language model, loaded from one folder.
///
/// Not `Sendable`. MLX arrays are not, so one of these belongs to whoever made it, which
/// here is the engine actor.
final class Qwen3ASRModel {

    /// What came back from one decode.
    struct Answer {
        /// The tokens the model wrote, without the one that ended it. Empty when it heard
        /// no speech.
        var tokens: [Int] = []
        /// Whether the model itself said there was no speech in the recording.
        var heardNothing = false
        /// Whether it stopped because it ran out of allowance and not because it finished.
        var truncated = false
        /// Whether it stopped because the task asking was cancelled. The tokens are then
        /// only as far as it had got, and are not a transcript.
        var abandoned = false
        /// How likely the model thought it that there was no speech, as a natural-log
        /// probability: 0 is certain there was none.
        var noSpeechLogProbability: Float?
    }

    /// The places in a decode where MLX is made to compute. Everything between them only
    /// writes down what is to be computed.
    ///
    /// They are where a failure of MLX's shows itself: a command buffer the graphics
    /// processor refused is recorded by MLX when the buffer ends and thrown to whoever
    /// next waits for a result. MLX's own answer to an error nobody has asked to hear of
    /// is to end the program, which here is the app gone in the middle of a sentence. So
    /// each place asks, and throws what MLX said before anything reads what was to be
    /// computed. An error anywhere else in a decode ends the program as it always did.
    enum Compute: CaseIterable, Sendable {
        /// The prompt read through, and whether anybody spoke. The first and the longest.
        case verdict
        /// The step after a token, begun before that token is read.
        case nextStep
        /// A token read.
        case token
    }

    /// Something put in the way of one of those places, so that what follows a failure
    /// there can be rehearsed with a real error of MLX's. Nil except in a test.
    var spoiling: ((Compute, MLXArray) -> MLXArray)?

    let prompt: Qwen3Prompt
    let features: LogMelSpectrogram
    private let encoder: AudioEncoder
    private let language: LanguageModel

    /// How sure the model must be that nobody spoke before a recording is treated as
    /// silence: more likely than not, as a natural-log probability.
    ///
    /// Not tuned, because nothing measured sits anywhere near it. Seven recordings with
    /// no speech in them, three of them room tone cut from real dictation, all scored
    /// above -0.02, which is 98% sure. Twenty-five spoken sentences scored below -17
    /// with no vocabulary in the prompt and below -13 with thirty terms. Synthesised
    /// one-second phrases, the hardest case, scored below -7.6 without vocabulary; with
    /// thirty terms one of them reached -1.6, which is the reason to be wary of a long
    /// vocabulary when the utterance is short.
    static let silenceThreshold = Float(log(0.5))

    /// The files a model folder must have before loading it is worth trying.
    static let requiredFiles = [
        "config.json", "tokenizer_config.json", "vocab.json", "merges.txt", "model.safetensors",
    ]

    init(folder: URL) throws {
        let configuration = try Qwen3ASRConfiguration(folder: folder)
        let weights = WeightFile(
            arrays: try loadArrays(url: folder.appendingPathComponent("model.safetensors")),
            quantization: configuration.quantization)
        prompt = try Qwen3Prompt(tokenizer: try ByteLevelTokenizer(folder: folder))
        features = LogMelSpectrogram(bandCount: configuration.thinkerConfig.audioConfig.numMelBins)
        encoder = try AudioEncoder(
            weights: weights, configuration: configuration.thinkerConfig.audioConfig)
        language = try LanguageModel(
            weights: weights, configuration: configuration.thinkerConfig.textConfig)
    }

    /// How many vectors the encoder produces for a number of spectrogram frames: thirteen
    /// for each full second, and for a remainder what three halvings leave of it.
    static func audioTokenCount(frames: Int) -> Int {
        frames / 100 * 13 + (frames % 100 == 0 ? 0 : AudioEncoder.convolvedLength(frames % 100))
    }

    /// The recording as the language model will read it: `[tokens, hidden]`.
    func encodedAudio(for samples: [Float]) -> MLXArray {
        let heard = encoder(features(samples))
        assert(
            heard.dim(0)
                == Self.audioTokenCount(
                    frames: LogMelSpectrogram.frameCount(sampleCount: samples.count)))
        return heard
    }

    /// Transcribes one recording.
    ///
    /// Greedy: at every step the likeliest token is taken, so the same audio and the same
    /// context always give the same text.
    ///
    /// - Parameters:
    ///   - samples: 16 kHz mono, longer than half a spectrogram window.
    ///   - context: words to listen for, as plain text.
    ///   - languageName: the model's name for the language, or nil to let it decide.
    ///   - tokenLimit: the most tokens it may write.
    ///
    /// - Throws: `MLXError`, when MLX could not compute; see `Compute`. A decode changes
    ///   nothing of the model, so it may be asked again; that the next answer is then
    ///   right is shown for a rehearsed error only (`InstalledModelTests`).
    func transcribe(
        samples: [Float], context: String, languageName: String?, tokenLimit: Int
    ) throws -> Answer {
        try decode(
            samples: samples, context: context, languageName: languageName,
            tokenLimit: tokenLimit, stoppingAtSilence: true)
    }

    /// Runs every kind of step a decode is made of, once, on a second of silence.
    ///
    /// The first time each is run, the weights it touches are read from disk and its GPU
    /// kernels are compiled, which takes several times longer than the step itself.
    /// Silence would normally end the decode at the verdict, before the steps that write
    /// text, so the verdict is ignored here.
    func warmUp() throws {
        _ = try decode(
            samples: [Float](repeating: 0, count: LogMelSpectrogram.sampleRate), context: "",
            languageName: "Chinese", tokenLimit: 2, stoppingAtSilence: false)
    }

    /// Has MLX compute `array` now, and throws what MLX says if it cannot.
    ///
    /// The asking is inside `withError` and nothing else is: the handler it sets only keeps
    /// MLX's words and lets the work go on, so anything that went on to read a result that
    /// was never computed would be reading what is not there. Here nothing does. What is
    /// returned has been computed.
    private func computed(_ array: MLXArray, at place: Compute) throws -> MLXArray {
        let array = spoiling?(place, array) ?? array
        try withError { eval(array) }
        return array
    }

    /// Waits for what an earlier decode began and nobody waited for, and hears what MLX has
    /// to say of it, so that it is not said to this one.
    ///
    /// A decode that writes text ends with a step begun and thrown away; see `decode`. MLX
    /// keeps a failure for whoever waits next, so when that step was the one that failed,
    /// the sentence it belonged to was written and the next one was refused for nothing.
    /// That step has as a rule ended long ago, and then there is nothing to wait for.
    private static func settle() {
        for stream in [MLX.Stream.defaultStream, MLX.Stream.cpu] {
            try? withError { stream.synchronize() }
        }
    }

    private func decode(
        samples: [Float], context: String, languageName: String?, tokenLimit: Int,
        stoppingAtSilence: Bool
    ) throws -> Answer {
        Self.settle()
        let heard = encodedAudio(for: samples)
        // The prompt is read in one pass with the language already written into it. That
        // is sound because a position sees only what precedes it: the model's verdict at
        // "language" is the same whether or not a name follows.
        let opening = prompt.opening(audioTokenCount: heard.dim(0), context: context)
        let numbers = opening + (languageName.map(prompt.naming) ?? [])
        // The placeholders are one run, so the encoder's output goes in as one piece.
        var input = language.embed(numbers)
        if let first = numbers.firstIndex(of: prompt.audioPlaceholder) {
            let after = first + heard.dim(0)
            input = concatenated(
                [input[0..<first], heard.asType(input.dtype), input[after...]], axis: 0)
        }

        var memory = language.newMemory()
        let read = language.read(input, memory: &memory)
        let verdictAt = opening.count - 1
        let lastAt = numbers.count - 1
        let scored = language.scores(
            verdictAt == lastAt
                ? read[verdictAt...]
                : concatenated([read[verdictAt..<(verdictAt + 1)], read[lastAt...]], axis: 0))
        var answer = Answer()

        // After "language" the model would name one, or say there was none to name; see
        // `Qwen3Prompt`.
        if let noLanguage = prompt.noLanguage {
            let verdict = scored[0].asType(.float32)
            let likelihood = try computed(
                verdict[noLanguage] - logSumExp(verdict), at: .verdict
            ).item(Float.self)
            answer.noSpeechLogProbability = likelihood
            if likelihood > Self.silenceThreshold, stoppingAtSilence {
                answer.heardNothing = true
                return answer
            }
        }

        var token = scored[-1].argMax()
        while true {
            // Looked at before every token, which is every hundredth of a second. An
            // attempt made for a preview is abandoned the moment the key is released, and
            // the decode that matters is waiting for this one to get out of the way.
            if Task.isCancelled {
                answer.abandoned = true
                break
            }
            // The step after this one is started before this one's token is read. Reading
            // waits for the GPU, and this way the GPU already has its next job when it
            // finishes; otherwise it would sit idle while the next step was being set up.
            // The price is one step computed and thrown away at the end.
            var following = language.scores(
                language.read(language.embed(token.reshaped(1)), memory: &memory)
            ).argMax()
            following = spoiling?(.nextStep, following) ?? following
            // Beginning a step is also where MLX looks at what the steps before it left.
            try withError { asyncEval(following) }
            let number = Int(try computed(token, at: .token).item(Int32.self))
            if prompt.endings.contains(number) { break }
            answer.tokens.append(number)
            if answer.tokens.count >= tokenLimit {
                answer.truncated = true
                break
            }
            token = following
        }
        return answer
    }
}
