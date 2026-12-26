import CoreGraphics
import CoreML
import Foundation
import Vision

public enum VisionService {
    private static let analysisQueue = DispatchQueue(
        label: "com.clippin.vision",
        qos: .userInitiated
    )

    public static func analyzeImage(_ cgImage: CGImage) -> OCRAnalysisResult {
        autoreleasepool {
            let textRequest = VNRecognizeTextRequest()
            textRequest.recognitionLevel = .accurate
            textRequest.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
            textRequest.usesLanguageCorrection = true
            preferLowLatencyComputeDevice(for: textRequest)

            let barcodeRequest = VNDetectBarcodesRequest()
            preferLowLatencyComputeDevice(for: barcodeRequest)

            // Perform text and barcode requests sequentially to avoid E5RT compiler
            // mutex contention between TextRecognition and Quagga on macOS.
            do {
                let textHandler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                try textHandler.perform([textRequest])
            } catch {
                // Keep going so barcode detection can still succeed.
            }

            do {
                let barcodeHandler = VNImageRequestHandler(cgImage: cgImage, options: [:])
                try barcodeHandler.perform([barcodeRequest])
            } catch {
                // Keep going with any recognized text blocks.
            }

            var blocks: [RecognizedTextBlock] = []
            if let observations = textRequest.results {
                blocks.reserveCapacity(observations.count)
                for obs in observations {
                    guard let candidate = obs.topCandidates(1).first else { continue }
                    let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    blocks.append(RecognizedTextBlock(text: text, normalizedRect: obs.boundingBox))
                }
            }

            var seenPayloads = Set<String>()
            var qrPayloads: [String] = []
            if let barcodes = barcodeRequest.results {
                for obs in barcodes {
                    guard let payload = obs.payloadStringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !payload.isEmpty,
                          seenPayloads.insert(payload).inserted else {
                        continue
                    }
                    qrPayloads.append(payload)
                }
            }

            let fullText = blocks.map(\.text).joined(separator: "\n")
            return OCRAnalysisResult(blocks: blocks, qrPayloads: qrPayloads, fullText: fullText)
        }
    }

    private static func preferLowLatencyComputeDevice(for request: VNRequest) {
        guard let stageDevices = try? request.supportedComputeStageDevices else {
            return
        }
        // Prefer GPU over ANE to avoid long/stalled on-device ANE E5 compilation
        // seen on macOS 27.x while keeping sub-second accurate CJK+Latin OCR.
        for (stage, devices) in stageDevices {
            if let gpu = devices.first(where: {
                if case .gpu = $0 { return true }
                return false
            }) {
                request.setComputeDevice(gpu, for: stage)
            } else if let cpu = devices.first(where: {
                if case .cpu = $0 { return true }
                return false
            }) {
                request.setComputeDevice(cpu, for: stage)
            }
        }
    }

    public static func analyzeImageAsync(
        _ cgImage: CGImage,
        completion: @escaping (OCRAnalysisResult) -> Void
    ) {
        analysisQueue.async {
            let result = analyzeImage(cgImage)
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }
}
