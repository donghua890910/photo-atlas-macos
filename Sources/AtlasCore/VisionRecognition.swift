import Foundation
import Vision

public enum VisionRecognition {
    static let reviewCategory = "识别待确认"

    public static func analyze(image: Data) async throws -> AIResult {
        try Task.checkCancellation()
        return try await Task.detached(priority: .utility) {
            try autoreleasepool {
                guard !image.isEmpty, image.count <= 8_000_000 else { throw StoreError.invalidInput }
                let classification = VNClassifyImageRequest()
                if #available(macOS 14, *) {
                    classification.revision = VNClassifyImageRequestRevision2
                } else {
                    classification.revision = VNClassifyImageRequestRevision1
                }
                let text = makeTextRequest()
                let handler = VNImageRequestHandler(data: image)
                try handler.perform([classification, text])
                let labels = (classification.results ?? []).map { ($0.identifier, $0.confidence) }
                let subjects = detectSubjects(using: handler, labels: labels)
                return makeResult(labels: labels, lines: textLines(text), subjects: subjects)
            }
        }.value
    }

    public static func analyzeInHelper(image: Data, executable: URL) async throws -> AIResult {
        try await Task.detached(priority: .utility) {
            let output = try ScriptProcess.run(executable: executable, arguments: ["--recognize"], input: image,
                                               timeout: 45, maximumOutput: 32_768, maximumInput: 8_000_000)
            return try JSONDecoder().decode(AIResult.self, from: output)
        }.value
    }

    static func makeTextRequest() -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.revision = VNRecognizeTextRequestRevision3
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        request.usesLanguageCorrection = true
        return request
    }

    static func textLines(_ request: VNRecognizeTextRequest) -> [String] {
        var budget = 2000
        var lines: [String] = []
        for observation in request.results ?? [] {
            guard budget > 0 else { break }
            guard let text = observation.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { continue }
            let line = String(text.prefix(budget))
            lines.append(line)
            budget -= line.count
        }
        return lines
    }

    enum SubjectKind: String, CaseIterable {
        case person = "人物"
        case cat = "猫"
        case dog = "狗"

        var counter: String { self == .person ? "名" : "只" }
    }

    struct DetectedSubject {
        let kind: SubjectKind
        let centerX: CGFloat
    }

    private static func detectSubjects(using handler: VNImageRequestHandler, labels: [(String, Float)]) -> [DetectedSubject] {
        var subjects: [DetectedSubject] = []
        if labels.contains(where: { $0.1 >= 0.22 && personHints.contains($0.0) }) {
            let request = VNDetectHumanRectanglesRequest()
            request.upperBodyOnly = true
            if (try? handler.perform([request])) != nil {
                for result in request.results ?? [] where result.confidence >= 0.60 {
                    let bounds = result.boundingBox
                    guard bounds.width * bounds.height >= 0.01 else { continue }
                    subjects.append(DetectedSubject(kind: .person, centerX: bounds.midX))
                }
            }
        }
        if labels.contains(where: { $0.1 >= 0.22 && petHints.contains($0.0) }) {
            let request = VNRecognizeAnimalsRequest()
            if (try? handler.perform([request])) != nil {
                for result in request.results ?? [] {
                    guard let label = result.labels.first else { continue }
                    let kind: SubjectKind
                    switch label.identifier.lowercased() {
                    case "cat": kind = .cat
                    case "dog": kind = .dog
                    default: continue
                    }
                    let agreed = labels.contains { $0.1 >= 0.30 && translations[$0.0] == kind.rawValue }
                    let threshold: Float = agreed ? 0.60 : 0.80
                    if label.confidence >= threshold {
                        subjects.append(DetectedSubject(kind: kind, centerX: result.boundingBox.midX))
                    }
                }
            }
        }
        return subjects
    }

    static func makeResult(labels: [(String, Float)], lines: [String], subjects: [DetectedSubject] = []) -> AIResult {
        let sorted = labels.sorted { $0.1 > $1.1 }
        let minimumConfidence = max(0.15, (sorted.first?.1 ?? 0) * 0.35)
        let kinds = SubjectKind.allCases.filter { kind in subjects.contains { $0.kind == kind } }
        let accepted = sorted.filter { identifier, confidence in
            guard confidence >= minimumConfidence, identifier != "structure", identifier != "material" else { return false }
            if !kinds.isEmpty && (identifier == "art" || identifier == "decoration") { return false }
            if kinds.contains(.person) && ageLabels.contains(identifier) { return false }
            return !beverageLabels.contains(identifier) || confidence >= 0.60
        }
        let isSpecific: ((String, Float)) -> Bool = { !broadLabels.contains($0.0) && translations[$0.0] != nil }
        let specific = accepted.filter(isSpecific)
        let prioritized = specific + accepted.filter { !isSpecific($0) }
        var seen = Set<String>()
        let names = kinds.map(\.rawValue) + prioritized.prefix(12).map {
            translations[$0.0] ?? $0.0.replacingOccurrences(of: "_", with: " ")
        }
        var keywords = Array(names.filter { seen.insert($0).inserted }.prefix(10))
        seen = Set(keywords)
        let description: String
        let category: String
        if let primary = keywords.first {
            category = primary
            let detectedNames = Set(kinds.map(\.rawValue))
            var presented = Set<String>()
            var details = specific.compactMap { translations[$0.0] }.filter {
                !detectedNames.contains($0) && presented.insert($0).inserted
            }
            if details.isEmpty && kinds.isEmpty { details = Array(keywords.prefix(3)) }
            let subjectSentences = kinds.map { kind -> String in
                let matches = subjects.filter { $0.kind == kind }
                let place: String
                if matches.count == 1, let center = matches.first?.centerX {
                    place = center < 1.0 / 3 ? "画面左侧" : center > 2.0 / 3 ? "画面右侧" : "画面中央"
                } else {
                    place = "画面中"
                }
                return "\(place)可见 \(matches.count) \(kind.counter)\(kind.rawValue)。"
            }
            let prefix = subjectSentences.isEmpty ? "画面中可见" : "还可见"
            let other = details.isEmpty ? "" : prefix + details.prefix(5).joined(separator: "、") + "。"
            description = subjectSentences.joined() + other
        } else if !lines.isEmpty {
            category = "含文字"
            description = "这张照片中有可读文字。"
        } else {
            return AIResult(description: "未找到足够明确的画面标签或可读文字。",
                            keywords: ["待人工确认"], sensitive: false, category: reviewCategory)
        }

        var fullDescription = description
        if !lines.isEmpty {
            fullDescription += "\n照片文字：\n" + lines.joined(separator: "\n")
            for line in lines {
                var rest = line[...]
                while !rest.isEmpty {
                    let word = String(rest.prefix(60))
                    if seen.insert(word).inserted { keywords.append(word) }
                    rest = rest.dropFirst(word.count)
                }
            }
        }
        let sensitive = SensitiveContent.requiresReview(description: fullDescription, keywords: keywords, category: category)
        return AIResult(description: fullDescription, keywords: keywords, sensitive: sensitive, category: category)
    }

    private static let personHints: Set<String> = ["people", "person", "portrait", "adult", "child", "teen", "baby"]
    private static let petHints: Set<String> = ["dog", "cat", "adult_cat", "kitten", "feline", "canine", "domestic_animal"]
    private static let ageLabels: Set<String> = ["adult", "child", "teen", "baby"]
    private static let beverageLabels: Set<String> = ["coffee", "tea_drink"]
    private static let broadLabels: Set<String> = [
        "animal", "mammal", "feline", "canine", "land", "landscape", "outdoor", "indoor",
        "tableware", "utensil", "wood_processed", "clothing", "headgear", "decoration", "art", "liquid",
        "vehicle", "water", "equipment", "plant", "people", "person"
    ]

    private static let translations = [
        "adult": "成人", "adult_cat": "猫", "aircraft": "飞行器", "airplane": "飞机", "airport": "机场",
        "animal": "动物", "aquarium": "水族馆", "art": "艺术", "automobile": "汽车", "baby": "婴儿",
        "beach": "海滩", "bicycle": "自行车", "bird": "鸟", "blue_sky": "蓝天", "boat": "船",
        "book": "书", "bridge": "桥", "building": "建筑", "cat": "猫", "child": "儿童",
        "cityscape": "城市景观", "cloud": "云", "coffee": "咖啡", "clothing": "服装", "coast": "海岸", "computer": "电脑",
        "concert": "演出", "cup": "杯子", "decoration": "装饰", "dessert": "甜点", "desert": "沙漠",
        "dog": "狗", "document": "文档", "drink": "饮品", "equipment": "设备", "feline": "猫科动物",
        "fireworks": "烟花", "fish": "鱼", "flag": "旗帜", "flower": "花",
        "food": "食物", "forest": "森林", "fruit": "水果", "garden": "花园", "grass": "草地",
        "handwriting": "手写文字", "headgear": "头部装备", "helmet": "头盔", "horse": "马", "house": "房屋", "illustrations": "插画",
        "indoor": "室内", "jacket": "外套", "kitten": "猫", "lake": "湖泊", "land": "陆地", "landscape": "风景", "leaf": "叶子",
        "mammal": "哺乳动物", "mountain": "山", "night_sky": "夜空", "ocean": "海洋", "outdoor": "户外",
        "people": "人物", "person": "人物", "plant": "植物", "plate": "盘子", "portrait": "肖像",
        "printed_page": "印刷页面", "railroad": "铁路",
        "river": "河流", "road": "道路", "sand": "沙地", "sand_dune": "沙丘", "screenshot": "截图",
        "sign": "标牌", "sky": "天空", "skyscraper": "摩天大楼", "snow": "雪", "spoon": "勺子",
        "sports": "运动", "street": "街道", "sunset_sunrise": "日出或日落",
        "tableware": "餐具", "tea_drink": "茶饮", "train": "火车", "tree": "树", "underwater": "水下", "utensil": "用具",
        "vehicle": "车辆", "water": "水域", "waterfall": "瀑布", "wedding": "婚礼",
        "wildlife": "野生动物", "wood_processed": "木材"
    ]
}
