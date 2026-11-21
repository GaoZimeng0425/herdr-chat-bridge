import CoreImage
import Foundation

/// 配对二维码的 CoreImage 封装：CIQRCodeGenerator 出码（纠错 M），
/// CIDetector 解码（测试自证用）。视图层负责白底静区与最近邻放大——
/// 这里输出的原生 CIImage 是每模块 1px。
public enum QrCode {

  public static func image(for text: String) -> CIImage? {
    let filter = CIFilter(name: "CIQRCodeGenerator")
    // kCIInputMessageKey 未对 Swift 暴露，用字面量（CIQRCodeGenerator 的入参名）
    filter?.setValue(Data(text.utf8), forKey: "inputMessage")
    filter?.setValue("M", forKey: "inputCorrectionLevel")
    return filter?.outputImage
  }

  public static func decode(_ image: CIImage) -> String? {
    guard
      let detector = CIDetector(
        ofType: CIDetectorTypeQRCode,
        context: nil,
        options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
      )
    else { return nil }
    let features = detector.features(in: image)
    return features.compactMap { $0 as? CIQRCodeFeature }.first?.messageString
  }
}
