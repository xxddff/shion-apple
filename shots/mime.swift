import UniformTypeIdentifiers
for e in ["m4a", "mp3", "wav", "aac", "aiff", "caf", "m4b", "flac", "ogg", "opus", "amr", "mp4", "mov", "heic", "avif", "webp", "gif", "tiff", "bmp", "dng", "md", "txt", "csv", "json", "swift", "py", "tex", "srt", "vtt", "html", "rtf", "pdf", "docx", "yaml", "log"] {
    let t = UTType(filenameExtension: e)
    print(e, t?.identifier ?? "-", t?.preferredMIMEType ?? "没有", (t?.tags[.mimeType] ?? []).joined(separator: ","))
}
