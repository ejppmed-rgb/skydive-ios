import CoreGraphics
import Vision

enum NotificationWatch {
    // On-device recognition of the top fifth of the screen only.
    nonisolated static func read(_ image: CGImage) async -> [BannerLine] {
        await Task.detached(priority:.utility) {
            let height = image.height/5
            guard let top = image.cropping(to:CGRect(x:0,y:0,width:image.width,height:height)) else { return [] }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["pt-BR","en-US"]
            request.usesLanguageCorrection = true
            try? VNImageRequestHandler(cgImage:top).perform([request])
            return (request.results ?? []).compactMap { item in
                guard let text = item.topCandidates(1).first, text.confidence >= 0.3 else { return nil }
                return BannerLine(text:text.string,x:item.boundingBox.minX,y:(1-item.boundingBox.maxY)/5)
            }
        }.value
    }
}
