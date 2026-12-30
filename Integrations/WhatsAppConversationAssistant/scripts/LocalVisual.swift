import CoreImage
// On-device only. Receives 1–4 re-encoded JPEGs on stdin. No files, OCR, face
// recognition or network clients. Return only coarse labels from a closed list.
import Foundation
import Vision

struct Observation: Encodable {
  var subject = ""
  var color = ""
  var smile = false
  var review = false
}

let subjects: Set<String> = [
  "dog", "cat", "bird", "rabbit", "horse", "butterfly", "fish", "balloon", "pizza", "cake",
  "coffee", "salad", "sandwich", "pasta", "dessert", "ice_cream", "fruit", "flower", "rose",
  "sunflower", "waterfall", "lake", "beach", "ocean", "mountain", "rainbow", "snow", "sun",
  "moon", "tree", "palm_tree", "car", "motorcycle", "bicycle", "train", "boat", "bridge",
  "tower", "airplane", "guitar", "piano", "painting", "toy", "sunglasses", "hat", "shoe",
]
let review: Set<String> = [
  "passport", "credit_card", "currency", "money", "receipt", "medicine",
  "ambulance", "syringe", "hospital", "weapon", "gun",
]
let detector = CIDetector(
  ofType: CIDetectorTypeFace, context: nil,
  options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])

// Report a color only for a large, clearly dominant hue. Avoid assigning
// background or letterbox colors to objects or people.
func dominant(_ image: CGImage) -> String {
  let size = 40
  var pixels = [UInt8](repeating: 0, count: size * size * 4)
  let drew = pixels.withUnsafeMutableBytes { p -> Bool in
    guard
      let ctx = CGContext(
        data: p.baseAddress, width: size, height: size, bitsPerComponent: 8,
        bytesPerRow: size * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return false }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    return true
  }
  if !drew { return "" }
  var counts: [String: Int] = [:]
  for i in stride(from: 0, to: pixels.count, by: 4) {
    let r = Double(pixels[i])
    let g = Double(pixels[i + 1])
    let b = Double(pixels[i + 2])
    let high = max(r, g, b)
    let delta = high - min(r, g, b)
    guard high > 70 && delta > 40 && delta / high > 0.3 else { continue }
    var h =
      (high == r ? (g - b) / delta : (high == g ? 2 + (b - r) / delta : 4 + (r - g) / delta)) * 60
    if h < 0 { h += 360 }
    let name: String
    switch h {
    case 0..<15, 345...360: name = "red"
    case 15..<47: name = "orange"
    case 47..<69: name = "yellow"
    case 69..<163: name = "green"
    case 163..<195: name = "turquoise"
    case 195..<253: name = "blue"
    case 253..<302: name = "purple"
    default: name = "pink"
    }
    counts[name, default: 0] += 1
  }
  guard let best = counts.max(by: { $0.value < $1.value }), best.value > size * size * 3 / 5 else {
    return ""
  }
  return best.key
}

func analyze(_ jpeg: Data) -> Observation {
  var result = Observation()
  guard jpeg.count <= 320 * 1024, let src = CGImageSourceCreateWithData(jpeg as CFData, nil),
    let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
    let width = props[kCGImagePropertyPixelWidth] as? Int, (1...1152).contains(width),
    let height = props[kCGImagePropertyPixelHeight] as? Int, (1...896).contains(height),
    let image = CGImageSourceCreateImageAtIndex(src, 0, nil)
  else { return result }
  let tiled = width == 1152 && height == 384
  var scores: [String: Float] = [:]
  var colors: Set<String> = []
  for n in 0..<(tiled ? 3 : 1) {
    guard
      let frame = tiled
        ? image.cropping(to: CGRect(x: n * 384, y: 0, width: 384, height: 384)) : image
    else { continue }
    let classify = VNClassifyImageRequest()
    let handler = VNImageRequestHandler(cgImage: frame)
    do { try handler.perform([classify]) } catch { continue }
    let hits = classify.results ?? []
    if hits.contains(where: { review.contains($0.identifier) && $0.confidence > 0.45 }) {
      return Observation(review: true)
    }
    if hits.contains(where: {
      ["document", "screenshot", "chart"].contains($0.identifier) && $0.confidence > 0.65
    }) {
      return Observation()
    }
    for hit in hits where subjects.contains(hit.identifier) && hit.confidence >= 0.82 {
      scores[hit.identifier] = max(scores[hit.identifier] ?? 0, hit.confidence)
    }
    if let faces = detector?.features(in: CIImage(cgImage: frame), options: [CIDetectorSmile: true])
      as? [CIFaceFeature],
      faces.contains(where: { $0.hasSmile && $0.bounds.width >= CGFloat(frame.width) * 0.15 })
    {
      result.smile = true
    }
    let color = dominant(frame)
    if !color.isEmpty { colors.insert(color) }
  }
  if colors.count == 1 { result.color = colors.first! }
  if let label = scores.max(by: { $0.value < $1.value })?.key {
    result.subject = label.replacingOccurrences(of: "_", with: " ")
  }
  return result
}

let input = FileHandle.standardInput.readDataToEndOfFile()
guard input.count <= 1_800_000, let images = try? JSONDecoder().decode([Data].self, from: input),
  (1...4).contains(images.count)
else { exit(1) }
let observations = images.map { jpeg in autoreleasepool { analyze(jpeg) } }
FileHandle.standardOutput.write(try JSONEncoder().encode(observations))
