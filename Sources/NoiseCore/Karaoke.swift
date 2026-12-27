import Accelerate
import AVFoundation
import CryptoKit
import NoiseORT

public enum KaraokeDSP {
    static let size = 4096, hop = 1024, bins = 2048, frames = 256
    public static let rate = 44100, block = 184 * hop, pad = rate/2
    static let stride = bins * frames
    static let window:[Float] = (0..<size).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(size))) }

    // With half a second of context on both sides the block occupies at
    // most 228 hops, leaving the first and last eight frames as margins.
    static func separate(_ input:[[Float]], predict:([Float]) throws -> [Float]) throws -> [[Float]] {
        guard input.count == 2, !input[0].isEmpty, input[0].count == input[1].count,
              input[0].count <= block + 2*pad,
              let plan = vDSP_create_fftsetup(12,FFTRadix(kFFTRadix2)) else { throw NoiseError.invalidFile }
        defer { vDSP_destroy_fftsetup(plan) }
        let length = input[0].count
        var real = [Float](repeating:0,count:size)
        var imag = real
        var tensor = [Float](repeating:0,count:4*stride)
        func transform(_ direction: FFTDirection) {
            real.withUnsafeMutableBufferPointer { r in
                imag.withUnsafeMutableBufferPointer { i in
                    var pair = DSPSplitComplex(realp:r.baseAddress!,imagp:i.baseAddress!)
                    vDSP_fft_zip(plan,&pair,1,12,direction)
                }
            }
        }
        for channel in 0..<2 {
            for f in 0..<frames {
                try Task.checkCancellation()
                let start = (f-8)*hop-size/2
                if start >= length || start+size <= 0 { continue }
                for i in 0..<size {
                    let p = start+i
                    real[i] = p >= 0 && p < length ? input[channel][p]*window[i] : 0
                    imag[i] = 0
                }
                transform(FFTDirection(FFT_FORWARD))
                for b in 0..<bins {
                    let k = channel*2*stride+b*frames+f
                    tensor[k] = real[b]
                    tensor[k+stride] = imag[b]
                }
            }
        }
        let prediction = try predict(tensor)
        guard prediction.count == tensor.count,prediction.allSatisfy({$0.isFinite}) else { throw NoiseError.invalidResponse }
        var output = Array(repeating:[Float](repeating:0,count:length),count:2)
        var weight = [Float](repeating:0,count:length)
        for channel in 0..<2 {
            for f in 8..<(frames-8) {
                try Task.checkCancellation()
                let start = (f-8)*hop-size/2
                if start >= length { break }
                for b in 0..<bins {
                    let k = channel*2*stride+b*frames+f
                    real[b] = prediction[k]
                    imag[b] = b == 0 ? 0 : prediction[k+stride]
                    if b > 0 { real[size-b] = real[b]; imag[size-b] = -imag[b] }
                }
                real[bins] = 0
                imag[bins] = 0
                transform(FFTDirection(FFT_INVERSE))
                for i in max(0,-start)..<min(size,length-start) {
                    let p = start+i
                    output[channel][p] += real[i]*window[i]/Float(size)
                    if channel == 0 { weight[p] += window[i]*window[i] }
                }
            }
            for i in 0..<length {
                let vocal = output[channel][i]/max(weight[i],1e-8)
                output[channel][i] = input[channel][i] - (vocal.isFinite ? vocal : 0)
            }
        }
        return output
    }
}

public enum KaraokeEngine {
    public static let checksum = "f4f365207c56deb115bceedff3ad8fe98a751c745f9e370cecec6226b8b47184"
    /// Development tests can explicitly supply the verified runtime built by
    /// prepare-ort.sh. Distributed applications use only their bundled library.
    private static var runtimeURL:URL? {
        #if DEBUG && os(macOS)
        if let path=ProcessInfo.processInfo.environment["NOISE_ORT_LIBRARY"],path.hasPrefix("/"){
            return URL(fileURLWithPath:path)
        }
        #endif
        return Bundle.main.privateFrameworksURL?.appendingPathComponent("libonnxruntime.dylib")
    }
    public static var runtimeAvailable:Bool{
        guard let url=runtimeURL else{return false}
        return noise_ort_available(url.path)==1
    }
    public static func modelAvailable(at url:URL)->Bool{(try? verified(url)) != nil}
    /// Validate a locally prepared backing against the actual source duration
    /// before playback. An invalid or truncated copy must never replace it.
    public static func validBacking(_ backing:URL,for source:URL)->Bool{
        guard backing.isFileURL,source.isFileURL,backing != source,
              let a=try? AVAudioFile(forReading:source),let b=try? AVAudioFile(forReading:backing),
              a.length>0,b.length>0,a.processingFormat.sampleRate>0,b.processingFormat.sampleRate>0,
              (1...2).contains(b.processingFormat.channelCount) else{return false}
        let original=Double(a.length)/a.processingFormat.sampleRate
        let derived=Double(b.length)/b.processingFormat.sampleRate
        return original.isFinite && derived.isFinite && abs(original-derived)<=0.12
    }
    public static func install(to model:URL) async throws {
        guard runtimeAvailable else{throw NoiseError.invalidConfiguration("Nøise K requiere la aplicación macOS con ONNX Runtime empaquetado.")}
        let url = URL(string:"https://huggingface.co/Politrees/UVR_resources/resolve/main/models/MDXNet/UVR_MDXNET_9482.onnx")!
        let connection = URLSession(configuration:.ephemeral)
        defer { connection.finishTasksAndInvalidate() }
        let (file,response) = try await connection.download(from:url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url?.scheme == "https" else { throw NoiseError.invalidResponse }
        let data = try verified(file)
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at:model.deletingLastPathComponent(),withIntermediateDirectories:true)
        try data.write(to:model,options:.atomic)
    }
    private static func verified(_ url:URL) throws -> Data {
        guard let size = try url.resourceValues(forKeys:[.fileSizeKey]).fileSize, (1...32_000_000).contains(size) else { throw NoiseError.invalidFile }
        let data = try Data(contentsOf:url,options:.mappedIfSafe)
        guard SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined() == checksum else { throw NoiseError.invalidFile }
        return data
    }
    public static func render(source:URL,model:URL,destination:URL,progress:@Sendable (Double)->Void) async throws {
        _ = try verified(model)
        let reader = try PCMFileReader(url:source)
        guard reader.duration.isFinite,reader.duration>0,reader.duration <= 360 else { throw NoiseError.invalidFile }
        guard let library=runtimeURL,runtimeAvailable else {throw NoiseError.invalidConfiguration("Nøise K requiere ONNX Runtime. Ejecuta la aplicación macOS empaquetada.")}
        guard let session = noise_ort_open(library.path,model.path) else {throw NoiseError.invalidConfiguration("El modelo Nøise K no pudo iniciar el motor ONNX.")}

        defer { noise_ort_close(session) }
        let folder = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let temp = folder.appendingPathComponent(UUID().uuidString+".caf")
        defer { try? FileManager.default.removeItem(at:temp) }
        let hz = Double(KaraokeDSP.rate)
        let length = Int((reader.duration*hz).rounded(.down))
        guard length>0 else{throw NoiseError.invalidFile}
        let required=Int64(length)*8+32*1024*1024
        if let free=try? folder.resourceValues(forKeys:[.volumeAvailableCapacityKey]).volumeAvailableCapacity,Int64(free)<required{
            throw NoiseError.invalidConfiguration("No hay suficiente espacio libre para el instrumental.")
        }
        guard let format = AVAudioFormat(standardFormatWithSampleRate:hz,channels:2) else { throw NoiseError.invalidFile }
        var file:AVAudioFile? = try AVAudioFile(forWriting:temp,settings:format.settings)
        var offset = 0
        while offset < length {
            try Task.checkCancellation()
            let n = min(KaraokeDSP.block,length-offset)
            let start = max(0,offset-KaraokeDSP.pad), end = min(length,offset+n+KaraokeDSP.pad)
            var stereo = [[Float](),[Float]()]
            while stereo[0].count < end-start {
                let p = start + stereo[0].count
                guard let block = try await reader.read(at:Double(p)/hz,maxFrames:min(65536,end-p),outputRate:hz),
                      let channels = block.buffer.floatChannelData else { throw NoiseError.invalidFile }
                for c in 0..<2 { stereo[c].append(contentsOf:UnsafeBufferPointer(start:channels[c],count:block.frames)) }
            }
            try autoreleasepool {
                let separated = try KaraokeDSP.separate(stereo) { features in
                    var prediction = [Float](repeating:0,count:features.count)
                    let success = features.withUnsafeBufferPointer { buffer in
                        noise_ort_run(session,UnsafeMutablePointer(mutating:buffer.baseAddress),&prediction)
                    }
                    guard success == 1 else { throw NoiseError.invalidResponse }
                    return prediction
                }
                guard let out = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(n)),
                      let channels = out.floatChannelData else { throw NoiseError.invalidFile }
                for c in 0..<2 {
                    separated[c].withUnsafeBufferPointer { ptr in channels[c].update(from:ptr.baseAddress!+(offset-start),count:n) }
                }
                out.frameLength = AVAudioFrameCount(n)
                try file?.write(from:out)
            }
            offset += n
            progress(Double(offset)/Double(length))
        }
        file = nil
        try Task.checkCancellation()
        let rendered=try AVAudioFile(forReading:temp)
        guard rendered.length==Int64(length),rendered.processingFormat.channelCount==2 else{throw NoiseError.invalidFile}
        try FileManager.default.moveItem(at:temp,to:destination)
    }
}
