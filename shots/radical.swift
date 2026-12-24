import AppKit
import PDFKit
// 在 Mac 上存成 PDF 再取字，常用字会不会变成部首字
let samples = [("ja", "HiraginoSans-W3", "長い青年が西日本で食品を見た。大きな馬と魚と鳥、黄色い門、一人の父と母、日本の山田、龍と亀、歯と骨、竹と糸"),
               ("ja-serif", "HiraMinProN-W3", "長期の青い西の食品、車と馬、金と石、風と雨、母、龍"),
               ("zh", "PingFangSC-Regular", "长期的青年在西边看见门、页、风、马、鱼、鸟、齐、龙、龟、麦、卤、车、贝、飞、韦、黄、食、母、日本、山、一、人、言、金、骨、鬼"),
               ("zh-serif", "STSongti-SC-Regular", "长、见、门、页、风、马、鱼、鸟、齐、龙、龟、车、贝、飞、青、食、西、母")]
for (name, font, text) in samples {
    let data = NSMutableData(), consumer = CGDataConsumer(data: data)!; var box = CGRect(x: 0, y: 0, width: 600, height: 400)
    let context = CGContext(consumer: consumer, mediaBox: &box, nil)!; context.beginPDFPage(nil)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    NSAttributedString(string: text, attributes: [.font: NSFont(name: font, size: 18) ?? .systemFont(ofSize: 18)]).draw(in: CGRect(x: 20, y: 20, width: 560, height: 360))
    context.endPDFPage(); context.closePDF()
    let got = PDFDocument(data: data as Data)?.string ?? "", odd = got.unicodeScalars.filter { (0x2E80...0x2FDF).contains($0.value) }
    print("部首 \(name) \(NSFont(name: font, size: 18) == nil ? "没有这个字体" : font)：\(odd.count) 个", odd.map { "\($0)U+\(String($0.value, radix: 16).uppercased())" }.joined(separator: " "))
}
