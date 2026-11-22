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
                try VNImageRequestHandler(data: image).perform([classification, text])
                let labels = (classification.results ?? []).map { ($0.identifier, $0.confidence) }
                return makeResult(labels: labels, lines: textLines(text))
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
        request.recognitionLanguages = ["zh-Hans", "en-US"]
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

    static func makeResult(labels: [(String, Float)], lines: [String]) -> AIResult {
        let sorted = labels.sorted { $0.1 > $1.1 }
        let minimumConfidence = max(0.15, (sorted.first?.1 ?? 0) * 0.35)
        let tags = sorted.lazy.filter { $0.1 >= minimumConfidence }.prefix(8).map { identifier, _ in
            translations[identifier] ?? identifier.replacingOccurrences(of: "_", with: " ")
        }
        var seen = Set<String>()
        var keywords = Array(tags.filter { seen.insert($0).inserted })
        let description: String
        let category: String
        if !keywords.isEmpty {
            category = keywords[0]
            description = "画面标签：" + keywords.joined(separator: "、")
        } else if !lines.isEmpty {
            category = "含文字"
            description = "含可见文字"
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

    private static let translations = [
        "adult": "成人", "adult_cat": "成年猫", "aircraft": "飞行器", "airplane": "飞机", "airport": "机场",
        "animal": "动物", "aquarium": "水族馆", "art": "艺术", "automobile": "汽车", "baby": "婴儿",
        "beach": "海滩", "bicycle": "自行车", "bird": "鸟", "blue_sky": "蓝天", "boat": "船",
        "book": "书", "bridge": "桥", "building": "建筑", "cat": "猫", "child": "儿童",
        "cityscape": "城市景观", "cloud": "云", "clothing": "服装", "coast": "海岸", "computer": "电脑",
        "concert": "演出", "cup": "杯子", "decoration": "装饰", "dessert": "甜点", "desert": "沙漠",
        "dog": "狗", "document": "文档", "drink": "饮品", "equipment": "设备", "feline": "猫科动物",
        "fireworks": "烟花", "fish": "鱼", "flag": "旗帜", "flower": "花",
        "food": "食物", "forest": "森林", "fruit": "水果", "garden": "花园", "grass": "草地",
        "handwriting": "手写文字", "headgear": "头部装备", "helmet": "头盔", "horse": "马", "house": "房屋", "illustrations": "插画",
        "indoor": "室内", "lake": "湖泊", "land": "陆地", "landscape": "风景", "leaf": "叶子",
        "mammal": "哺乳动物", "mountain": "山", "night_sky": "夜空", "ocean": "海洋", "outdoor": "户外",
        "people": "人物", "person": "人物", "plant": "植物", "plate": "盘子", "portrait": "肖像",
        "printed_page": "印刷页面", "railroad": "铁路",
        "river": "河流", "road": "道路", "sand": "沙地", "sand_dune": "沙丘", "screenshot": "截图",
        "sign": "标牌", "sky": "天空", "skyscraper": "摩天大楼", "snow": "雪", "spoon": "勺子",
        "sports": "运动", "street": "街道", "structure": "构筑物", "sunset_sunrise": "日出或日落",
        "tableware": "餐具", "train": "火车", "tree": "树", "underwater": "水下", "utensil": "用具",
        "vehicle": "车辆", "water": "水域", "waterfall": "瀑布", "wedding": "婚礼",
        "wildlife": "野生动物", "wood_processed": "木材"
    ]
}
