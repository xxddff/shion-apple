import Foundation
import UniformTypeIdentifiers
let all = "txt md markdown tex bib sty cls csv tsv json jsonl yaml yml toml ini cfg conf env log py ipynb r R rmd jl m js ts tsx jsx css html htm xml svg sh zsh bash swift c h cpp java kt go rs rb php sql srt vtt rst org adoc rtf gitignore dockerfile plist m4a mp3 wav aac flac aiff aif ogg opus caf mp4 mov heic heif tiff bmp webp gif png jpg pdf doc docx ppt pptx xls xlsx pages numbers key epub zip".split(separator: " ").map(String.init)
for e in all {
    let t = UTType(filenameExtension: e)
    print(e, t?.identifier ?? "没有", t?.preferredMIMEType ?? "-", (t?.conforms(to: .text) ?? false) ? "是文字" : "", (t?.conforms(to: .audio) ?? false) ? "是音频" : "", (t?.isDynamic ?? false) ? "系统不认识" : "", separator: " | ")
}
