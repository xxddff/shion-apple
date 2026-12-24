import UniformTypeIdentifiers
// 系统给各种后缀报的类型，照 Core 里 Depot.mediaType(of:) 的写法
let names = "md markdown txt text csv tsv json jsonl ndjson yaml yml toml xml html htm css js mjs jsx ts tsx py ipynb rb go rs c h cpp hpp m mm java kt swift php pl lua r R sql sh zsh bash command ps1 bat ini conf cfg env properties plist tex bib cls sty srt vtt ass lrc log diff patch rtf eml ics vcf svg org rst adoc tcl gradle vue scss less graphql proto lock gitignore Makefile Dockerfile README opml bibtex ris nfo webloc epub pages numbers key docx xlsx pptx odt pdf heic avif gif webp".split(separator: " ").map(String.init)
for n in names { let t = UTType(filenameExtension: n); print("类型 .\(n) \(t?.identifier ?? "-") \(t?.preferredMIMEType ?? "没有")") }
