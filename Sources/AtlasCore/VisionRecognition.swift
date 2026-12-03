import Foundation
import Vision

public enum VisionRecognition {
    static let reviewCategory = "识别待确认"

    public static func analyze(image: Data) async throws -> AIResult {
        try Task.checkCancellation()
        return try await Task.detached(priority: .utility) {
            try autoreleasepool {
                guard !image.isEmpty, image.count <= 8_000_000 else { throw StoreError.invalidInput }
                let classification = classificationRequest()
                let text = makeTextRequest()
                let handler = VNImageRequestHandler(data: image)
                try handler.perform([classification, text])
                let labels = classificationLabels(classification)
                let subjects = detectSubjects(using: handler, labels: labels)
                let subjectLabels = classifyPersonRegion(using: handler, subjects: subjects)
                return makeResult(labels: labels, lines: textLines(text), subjects: subjects, subjectLabels: subjectLabels)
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

    private static func classificationRequest() -> VNClassifyImageRequest {
        let request = VNClassifyImageRequest()
        if #available(macOS 14, *) { request.revision = VNClassifyImageRequestRevision2 }
        return request
    }

    private static func classificationLabels(_ request: VNClassifyImageRequest) -> [(String, Float)] {
        (request.results ?? []).map { ($0.identifier, $0.confidence) }
    }

    private static func classifyPersonRegion(using handler: VNImageRequestHandler,
                                             subjects: [DetectedSubject]) -> [(String, Float)] {
        // One extra pass at most. A close-up already fills the frame and adds little from a crop.
        guard let bounds = subjects.filter({ $0.kind == .person }).compactMap(\.bounds)
            .max(by: { $0.width * $0.height < $1.width * $1.height }),
              (0.04...0.55).contains(bounds.width * bounds.height) else { return [] }
        let request = classificationRequest()
        request.regionOfInterest = bounds.insetBy(dx: -0.03, dy: -0.03)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        guard (try? handler.perform([request])) != nil else { return [] }
        return classificationLabels(request)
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
        let bounds: CGRect?

        init(kind: SubjectKind, centerX: CGFloat, bounds: CGRect? = nil) {
            self.kind = kind
            self.centerX = centerX
            self.bounds = bounds
        }

        var horizontalRegion: String {
            centerX < 1.0 / 3 ? "左侧" : centerX > 2.0 / 3 ? "右侧" : "中央"
        }
    }

    private static func detectSubjects(using handler: VNImageRequestHandler, labels: [(String, Float)]) -> [DetectedSubject] {
        var subjects: [DetectedSubject] = []
        if labels.contains(where: { $0.1 >= 0.22 && personHints.contains($0.0) }) {
            let request = VNDetectHumanRectanglesRequest()
            request.upperBodyOnly = true
            if (try? handler.perform([request])) != nil {
                let detections = (request.results ?? []).map { ($0.boundingBox, $0.confidence) }
                subjects = distinctPersonBounds(detections).map {
                    DetectedSubject(kind: .person, centerX: $0.midX, bounds: $0)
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

    static func distinctPersonBounds(_ detections: [(CGRect, Float)]) -> [CGRect] {
        let image = CGRect(x: 0, y: 0, width: 1, height: 1)
        var distinct: [CGRect] = []
        for (rawBounds, confidence) in detections.sorted(by: { $0.1 > $1.1 }) where confidence >= 0.60 {
            let bounds = rawBounds.intersection(image)
            let area = bounds.width * bounds.height
            guard !bounds.isNull, area >= 0.01 else { continue }
            let duplicate = distinct.contains { prior in
                let overlap = bounds.intersection(prior)
                guard !overlap.isNull else { return false }
                let shared = overlap.width * overlap.height
                return shared / (area + prior.width * prior.height - shared) >= 0.55
            }
            if !duplicate { distinct.append(bounds) }
        }
        return distinct
    }

    static func makeResult(labels: [(String, Float)], lines: [String], subjects: [DetectedSubject] = [],
                           subjectLabels: [(String, Float)] = []) -> AIResult {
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
        var seenDetails = Set<String>()
        let localDetails = kinds.contains(.person) ? subjectLabels
            .filter { identifier, confidence in
                guard personDetailLabels.contains(identifier) else { return false }
                return confidence >= 0.80 || (confidence >= 0.35 && specific.contains {
                    $0.0 == identifier && $0.1 >= 0.33
                })
            }
            .sorted { $0.1 > $1.1 }
            .compactMap { translations[$0.0] }
            .filter { seenDetails.insert($0).inserted }.prefix(3) : []
        let prioritized = specific + accepted.filter { !isSpecific($0) }
        let subjectNames = kinds.map(\.rawValue) + Array(localDetails)
        var seen = Set<String>()
        var keywords = subjectNames.filter { seen.insert($0).inserted }
        for (identifier, _) in prioritized {
            if keywords.count == 10 { break }
            let name = translations[identifier] ?? identifier.replacingOccurrences(of: "_", with: " ")
            if seen.insert(name).inserted { keywords.append(name) }
        }
        let description: String
        let category: String
        if let primary = keywords.first {
            category = primary
            let describedSubjects = Set(subjectNames)
            let specificNames = Set(specific.compactMap { translations[$0.0] })
            var details = keywords.filter { specificNames.contains($0) && !describedSubjects.contains($0) }
            if details.isEmpty && kinds.isEmpty { details = Array(keywords.prefix(3)) }
            let subjectSentences = kinds.map { kind -> String in
                let matches = subjects.filter { $0.kind == kind }
                let regions = ["左侧", "中央", "右侧"].filter { region in
                    matches.contains { $0.horizontalRegion == region }
                }
                let place = "画面" + regions.joined(separator: regions.count == 2 ? "和" : "、")
                let count = matches.count > 1 ? "共可见" : "可见"
                return "\(place)\(count) \(matches.count) \(kind.counter)\(kind.rawValue)。"
            }
            let subjectDetail = localDetails.isEmpty ? "" : "人物所在区域可见" + localDetails.joined(separator: "、") + "。"
            let prefix = subjectSentences.isEmpty ? "画面中可见" : "还可见"
            let other = details.isEmpty ? "" : prefix + details.joined(separator: "、") + "。"
            description = subjectSentences.joined() + subjectDetail + other
        } else if !lines.isEmpty {
            category = "含文字"
            description = "这张照片中有可读文字。"
        } else {
            return AIResult(description: "未找到足够明确的画面标签或可读文字。",
                            keywords: ["无可用识别结果"], sensitive: false, category: reviewCategory)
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

    private static let personDetailLabels: Set<String> = [
        "backpack", "glasses", "glove", "hat", "helmet", "jacket", "scarf", "sunglasses", "uniform"
    ]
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
        "animal": "动物", "apple": "苹果", "aquarium": "水族馆", "art": "艺术", "automobile": "汽车", "baby": "婴儿", "backpack": "背包",
        "beach": "海滩", "bicycle": "自行车", "bird": "鸟", "blue_sky": "蓝天", "boat": "船", "bottle": "瓶子",
        "book": "书", "bowl": "碗", "bridge": "桥", "building": "建筑", "cabinet": "柜子", "car": "汽车", "cat": "猫", "child": "儿童",
        "cityscape": "城市景观", "cloud": "云", "coffee": "咖啡", "clothing": "服装", "coast": "海岸", "computer": "电脑",
        "concert": "演出", "cup": "杯子", "curtain": "帘子", "decoration": "装饰", "dessert": "甜点", "desert": "沙漠",
        "dog": "狗", "document": "文档", "door": "门", "drink": "饮品", "drinking_glass": "玻璃杯",
        "equipment": "设备", "eyeglasses": "眼镜", "feline": "猫科动物", "fence": "围栏",
        "fireworks": "烟花", "fish": "鱼", "flag": "旗帜", "flower": "花",
        "food": "食物", "forest": "森林", "fruit": "水果", "garden": "花园", "glasses": "眼镜", "glove": "手套", "grass": "草地", "hat": "帽子",
        "handwriting": "手写文字", "headgear": "头部装备", "helmet": "头盔", "hill": "山丘", "horse": "马",
        "house": "房屋", "house_single": "房屋", "illustrations": "插画",
        "indoor": "室内", "jacket": "外套", "jeans": "牛仔裤", "kitten": "猫", "lake": "湖泊", "land": "陆地",
        "landscape": "风景", "leaf": "叶子", "luggage": "行李",
        "mammal": "哺乳动物", "mountain": "山", "night_sky": "夜空", "ocean": "海洋", "outdoor": "户外",
        "pear": "梨", "people": "人物", "person": "人物", "plant": "植物", "plate": "盘子", "portrait": "肖像",
        "printed_page": "印刷页面", "railroad": "铁路",
        "river": "河流", "road": "道路", "rocks": "岩石", "sand": "沙地", "sand_dune": "沙丘", "scarf": "围巾", "screenshot": "截图",
        "shoes": "鞋子", "sign": "标牌", "sky": "天空", "skyscraper": "摩天大楼", "snow": "雪", "spoon": "勺子",
        "sports": "运动", "street": "街道", "sunglasses": "太阳镜", "sunset_sunrise": "日出或日落",
        "table": "桌子", "tableware": "餐具", "tea_drink": "茶饮", "train": "火车", "tree": "树", "underwater": "水下",
        "uniform": "制服", "utensil": "用具",
        "vehicle": "车辆", "water": "水域", "waterfall": "瀑布", "wedding": "婚礼",
        "wildlife": "野生动物", "window": "窗户", "wood_processed": "木材"
    ]
}
