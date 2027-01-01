// Các hành động AI có sẵn trên bàn phím: tên hiện cho người dùng, tốc độ model cần dùng,
// và câu lệnh gửi cho model. Nguyên tắc chung: chỉ trả kết quả, không giải thích vòng vo,
// không bọc trong dấu ngoặc kép hay khối mã — kết quả chèn thẳng vào ô nhập liệu.
import Foundation

enum AIAction: String, CaseIterable, Identifiable {
    case fix
    case rewritePolite
    case rewritePro
    case rewriteCasual
    case shorten
    case translateJA
    case translateEN
    case translateVI
    case email
    case summarize
    case replySuggest
    case grammarJA

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fix: return "Sửa lỗi & thêm dấu"
        case .rewritePolite: return "Viết lại lịch sự"
        case .rewritePro: return "Viết lại chuyên nghiệp"
        case .rewriteCasual: return "Viết lại thân mật"
        case .shorten: return "Rút gọn"
        case .translateJA: return "Dịch sang tiếng Nhật"
        case .translateEN: return "Dịch sang tiếng Anh"
        case .translateVI: return "Dịch sang tiếng Việt"
        case .email: return "Soạn email tiếng Nhật"
        case .summarize: return "Tóm tắt"
        case .replySuggest: return "Gợi ý trả lời"
        case .grammarJA: return "Giải thích ngữ pháp Nhật"
        }
    }

    /// Việc nhẹ/nhanh dùng model nhanh; việc cần chất lượng văn phong dùng model mạnh.
    var speed: AITaskSpeed {
        switch self {
        case .fix, .shorten, .translateJA, .translateEN, .translateVI, .summarize:
            return .fast
        case .rewritePolite, .rewritePro, .rewriteCasual, .email, .replySuggest, .grammarJA:
            return .strong
        }
    }

    var system: String {
        let onlyResult = "Chỉ trả về văn bản kết quả, không giải thích, không thêm lời dẫn, "
            + "không bọc trong dấu ngoặc kép hay khối mã."
        switch self {
        case .fix:
            return "Bạn là biên tập viên tiếng Việt và tiếng Nhật. Sửa lỗi chính tả, ngữ pháp, "
                + "thêm dấu tiếng Việt còn thiếu, giữ nguyên ý và giọng điệu gốc. "
                + "Không viết lại thành câu khác nếu câu gốc đã đúng. \(onlyResult)"
        case .rewritePolite:
            return "Viết lại đoạn văn sau theo giọng lịch sự, nhã nhặn, giữ nguyên ngôn ngữ gốc "
                + "và đầy đủ ý. Nếu là tiếng Nhật, dùng kính ngữ (丁寧語) phù hợp. \(onlyResult)"
        case .rewritePro:
            return "Viết lại đoạn văn sau theo phong cách chuyên nghiệp, rõ ràng, súc tích, "
                + "giữ nguyên ngôn ngữ gốc và đầy đủ ý. \(onlyResult)"
        case .rewriteCasual:
            return "Viết lại đoạn văn sau theo giọng thân mật, tự nhiên như nhắn tin với bạn bè, "
                + "giữ nguyên ngôn ngữ gốc và đầy đủ ý. \(onlyResult)"
        case .shorten:
            return "Rút gọn đoạn văn sau cho ngắn nhất có thể mà vẫn giữ đủ ý chính, "
                + "giữ nguyên ngôn ngữ gốc. \(onlyResult)"
        case .translateJA:
            return "Dịch đoạn văn sau sang tiếng Nhật tự nhiên, đúng ngữ cảnh. "
                + "Giữ nguyên tên riêng, số liệu và định dạng dòng. \(onlyResult)"
        case .translateEN:
            return "Dịch đoạn văn sau sang tiếng Anh tự nhiên, đúng ngữ cảnh. "
                + "Giữ nguyên tên riêng, số liệu và định dạng dòng. \(onlyResult)"
        case .translateVI:
            return "Dịch đoạn văn sau sang tiếng Việt tự nhiên, đúng ngữ cảnh, có đầy đủ dấu. "
                + "Giữ nguyên tên riêng, số liệu và định dạng dòng. \(onlyResult)"
        case .email:
            return "Từ các gạch đầu dòng/ý chính người dùng đưa, soạn một email tiếng Nhật "
                + "lịch sự, hoàn chỉnh theo đúng khuôn email công việc Nhật Bản: dòng 件名 (tiêu đề), "
                + "lời chào mở đầu (お世話になっております。), nội dung rõ ràng từng ý, "
                + "lời kết và chữ ký để trống chỗ tên. \(onlyResult)"
        case .summarize:
            return "Tóm tắt đoạn văn sau bằng tiếng Việt, ngắn gọn, nêu ý chính và số liệu/mốc "
                + "thời gian quan trọng nếu có. Dùng gạch đầu dòng nếu có nhiều ý. \(onlyResult)"
        case .replySuggest:
            return "Người dùng đưa một tin nhắn họ vừa nhận được. Hãy gợi ý đúng 3 cách trả lời, "
                + "đánh số 1. 2. 3., theo thứ tự: lịch sự, thân mật, ngắn gọn. "
                + "Trả lời bằng cùng ngôn ngữ với tin nhắn gốc. "
                + "Chỉ trả 3 gợi ý, không giải thích thêm."
        case .grammarJA:
            return "Giải thích câu tiếng Nhật sau bằng tiếng Việt, theo đúng các mục: "
                + "1) Cấu trúc câu (thành phần, trợ từ, chia động từ/tính từ). "
                + "2) Mẫu ngữ pháp đáng chú ý — ghi rõ nếu là mẫu thuộc JLPT N1, kèm ý nghĩa và cách dùng. "
                + "3) Độ tự nhiên: câu có tự nhiên như người Nhật nói/viết không, chỗ nào gượng. "
                + "4) Bản viết lại tự nhiên hơn (nếu câu gốc chưa tự nhiên). "
                + "Giải thích ngắn gọn, dễ hiểu cho người đang luyện thi JLPT N1."
        }
    }

    func userPrompt(for text: String) -> String {
        switch self {
        case .replySuggest:
            return "Tin nhắn nhận được:\n\(text)"
        case .email:
            return "Ý chính cần viết thành email:\n\(text)"
        case .grammarJA:
            return "Câu tiếng Nhật cần giải thích:\n\(text)"
        default:
            return text
        }
    }
}
