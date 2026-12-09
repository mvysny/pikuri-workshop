# The OOXML sniff misses every DOCX LibreOffice writes

Status: **bug, reproduced (2026-11-17)** while wiring pikuri-extractors into Puri's documents
index.

`Pikuri::Extractors::Documents#sniff` claims a DOCX, XLSX or PPTX only when the leading
`FileType::SAMPLE_BYTES` (4 KB) holds `[Content_Types].xml`, then tells them apart by a `word/`,
`xl/` or `ppt/` entry name. Word zips `[Content_Types].xml` first. **LibreOffice zips it last**,
which OPC allows: the part order in the archive is free. So a LibreOffice DOCX is never claimed,
`Extractor.extractor_for` finds nothing, and pikuri-core refuses it as binary:

```
reindex Work/meeting-notes-board.docx: unindexable (… appears to be binary; cannot extract as text)
```

The file: a 6.5 KB DOCX, `docProps/app.xml` says `LibreOffice/26.2.6.3`, 12 entries, in this
order: `_rels/.rels` (at byte 30), `docProps/core.xml`, `docProps/app.xml`,
`docProps/custom.xml`, `word/_rels/document.xml.rels` (`word/` at byte 1227), …,
`[Content_Types].xml` last. On a Linux desktop that is most office files, so the whole OOXML arm
is mostly dead there. XLSX and PPTX from LibreOffice are presumably the same; unchecked.

## Fix sketch

Within the sample, a ZIP is OOXML when it holds `[Content_Types].xml` **or** `_rels/.rels` (the
package relationships every OPC package has), and the `word/` / `xl/` / `ppt/` scan then
decides as now. The ODF and EPUB arms keep their mandated first `mimetype` entry.

What the sample can still miss: a package whose first entries are big enough to push both names
past 4 KB, e.g. an embedded thumbnail or a large `docProps/custom.xml` first. Reading the central
directory at the end of the file would settle every case, but `matches?` sees only the sample,
so that means a wider seam in pikuri-core (`Extractor#matches?` given the IO, or a bigger sample
for a ZIP). Not for this fix; note it in the yardoc if it stays out.

A false claim is cheap: a ZIP that merely has a `word/` folder goes to pandoc, which fails, and
the read reports an extraction error rather than "binary".

## Done when

- `documents_spec.rb` claims a sample laid out as LibreOffice writes it (`_rels/.rels` first, a
  `word/` entry, no `[Content_Types].xml`) as `docx`, and the same for `xl/` and `ppt/`.
- A LibreOffice DOCX converts end to end (the container's pandoc arm), checked by hand or by a
  fixture made with `soffice --convert-to docx`.
- Checked whether LibreOffice's XLSX and PPTX need anything more.
