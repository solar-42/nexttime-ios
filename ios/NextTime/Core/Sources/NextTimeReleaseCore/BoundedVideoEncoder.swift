import Foundation
@preconcurrency import AVFoundation

/// Sequential background producer with bounded sample buffers; never loads an entire movie.
enum BoundedVideoEncoder {
    static func encode(asset: AVAsset, output: URL) async throws {
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw MediaProbeError.invalidVideo }
        let size = try await video.load(.naturalSize)
        let transform = try await video.load(.preferredTransform)
        let scale = min(1, min(1280 / max(size.width, size.height), 720 / min(size.width, size.height)))
        let width = max(2, Int(size.width * scale) / 2 * 2), height = max(2, Int(size.height * scale) / 2 * 2)
        let reader = try AVAssetReader(asset: asset)
        let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let videoOut = AVAssetReaderTrackOutput(track: video, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        videoOut.alwaysCopiesSampleData = false
        let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 2_500_000,
                AVVideoMaxKeyFrameIntervalKey: 60, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel]])
        videoIn.transform = CGAffineTransform(a: transform.a, b: transform.b, c: transform.c, d: transform.d, tx: transform.tx * scale, ty: transform.ty * scale); videoIn.expectsMediaDataInRealTime = false
        guard reader.canAdd(videoOut), writer.canAdd(videoIn) else { throw MediaProbeError.invalidVideo }
        reader.add(videoOut); writer.add(videoIn)
        var streams: [(AVAssetReaderOutput, AVAssetWriterInput)] = [(videoOut, videoIn)]
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        // Do not silently drop additional audio tracks.
        guard audioTracks.count <= 1 else { throw MediaProbeError.invalidVideo }
        if let audio = audioTracks.first {
            let audioOut = AVAssetReaderTrackOutput(track: audio, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
            let audioIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 128_000])
            audioIn.expectsMediaDataInRealTime = false
            guard reader.canAdd(audioOut), writer.canAdd(audioIn) else { throw MediaProbeError.invalidVideo }
            reader.add(audioOut); writer.add(audioIn); streams.append((audioOut, audioIn))
        }
        guard writer.startWriting(), reader.startReading() else { throw writer.error ?? reader.error ?? MediaProbeError.invalidVideo }
        writer.startSession(atSourceTime: .zero)
        do {
            var finished = Set<Int>()
            while finished.count < streams.count {
                try Task.checkCancellation()
                guard writer.status == .writing, reader.status != .failed else { throw writer.error ?? reader.error ?? MediaProbeError.invalidVideo }
                var progressed = false
                for (index, stream) in streams.enumerated() where !finished.contains(index) && stream.1.isReadyForMoreMediaData {
                    try autoreleasepool {
                        if let sample = stream.0.copyNextSampleBuffer() {
                            guard stream.1.append(sample) else { throw writer.error ?? MediaProbeError.invalidVideo }
                        } else {
                            guard reader.status != .failed else { throw reader.error ?? MediaProbeError.invalidVideo }
                            stream.1.markAsFinished(); finished.insert(index)
                        }
                    }
                    progressed = true
                }
                if !progressed { try await Task.sleep(for: .milliseconds(2)) }
            }
            await writer.finishWriting()
            try Task.checkCancellation()
            guard writer.status == .completed, reader.status == .completed else { throw writer.error ?? reader.error ?? MediaProbeError.invalidVideo }
        } catch { reader.cancelReading(); writer.cancelWriting(); throw error }
    }
}
