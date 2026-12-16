import Foundation
import PDFKit
import UIKit
import Vision

/// What the user attached to a message, and the text pulled out of it on
/// device so text-only providers can still use it.
enum Attachment: Identifiable {
    case image(UIImage, name: String)
    case pdf(URL, name: String = "")
    case textFile(URL, name: String = "")      // .txt, .md, .csv, .json, .rtf

    var id: String {
        switch self {
        case .image(_, let name): return "image-" + name
        case .pdf(let url, _): return "pdf-" + url.lastPathComponent
        case .textFile(let url, _): return "text-" + url.lastPathComponent
        }
    }

    var label: String {
        switch self {
        case .image(_, let name): return name
        case .pdf(let url, let name), .textFile(let url, let name): return name.isEmpty ? url.lastPathComponent : name
        }
    }

    var thumbnail: UIImage? {
        switch self {
        case .image(let image, _): return image
        case .pdf(let url, _):
            guard let page = PDFDocument(url: url)?.page(at: 0) else { return nil }
            return page.thumbnail(of: CGSize(width: 120, height: 160), for: .mediaBox)
        case .textFile: return nil
        }
    }

    /// OCR for images, text extraction for PDFs. Empty when nothing is readable.
    func extractText() async -> String {
        switch self {
        case .textFile(let url, _):
            if url.pathExtension.lowercased() == "rtf", let data = try? Data(contentsOf: url),
               let rich = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) {
                return rich.string.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard let data = try? Data(contentsOf: url) else { return "" }
            let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            return String(text.prefix(20_000)).trimmingCharacters(in: .whitespacesAndNewlines)
        case .pdf(let url, _):
            guard let document = PDFDocument(url: url) else { return "" }
            var text = ""
            for index in 0..<min(document.pageCount, 6) {
                if let page = document.page(at: index), let content = page.string { text += content + "\n" }
            }
            return text.trimmingCharacters(in: .whitespacesAndNewlines)
        case .image(let image, _):
            guard let cgImage = Attachment.downscaled(image, to: 1600).cgImage else { return "" }
            return await withCheckedContinuation { continuation in
                let request = VNRecognizeTextRequest { request, _ in
                    let lines = (request.results as? [VNRecognizedTextObservation])?.compactMap { $0.topCandidates(1).first?.string } ?? []
                    continuation.resume(returning: lines.joined(separator: "\n"))
                }
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                DispatchQueue.global(qos: .userInitiated).async {
                    do { try handler.perform([request]) } catch { continuation.resume(returning: "") }
                }
            }
        }
    }

    var jpegData: Data? {
        guard case .image(let image, _) = self else { return nil }
        return Attachment.downscaled(image, to: 1024).jpegData(compressionQuality: 0.8)
    }

    static func downscaled(_ image: UIImage, to maxSide: CGFloat) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > maxSide else { return image }
        let scale = maxSide / longest
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return UIGraphicsImageRenderer(size: size).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}
