import Foundation

public enum MediaProbeError: LocalizedError {
    case invalidImage, invalidVideo
    public var errorDescription: String? {
        switch self {
        case .invalidImage: "无法生成照片副本，请重新选取可读取的原件。"
        case .invalidVideo: "无法生成视频副本，或无法保留其声音与时长。请重试或选取其他视频。"
        }
    }
}
