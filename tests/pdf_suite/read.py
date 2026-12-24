import ctypes
from pathlib import Path
import pypdfium2 as pdf

doc = pdf.PdfDocument("_build/sample.pdf")
assert len(doc) == 2 and doc[1].get_textpage().get_text_bounded() == "Next"
assert doc.get_metadata_dict()["Title"] == "Report (1) 文"
page = doc[0]
assert page.get_textpage().get_text_bounded() == "Office report 123 中文"
raw = pdf.raw
assert raw.FPDFPage_GetAnnotCount(page) == 1
annotation = raw.FPDFPage_GetAnnot(page, 0)
action = raw.FPDFLink_GetAction(raw.FPDFAnnot_GetLink(annotation))
uri = ctypes.create_string_buffer(256)
raw.FPDFAction_GetURIPath(doc, action, uri, 256)
assert uri.value == b"https://example.org/a(b)?q=2"
raw.FPDFPage_CloseAnnot(annotation)
print("PDFium text, link and pages OK")

expected = Path("_build/sample.bgra").read_bytes()
bitmap = page.render(force_bitmap_format=raw.FPDFBitmap_BGRA)
for reader, result in (("PDFium", bytes(bitmap.buffer)), ("PDFKit", Path("_build/pdfkit.bgra").read_bytes())):
    error = [abs(a-b) for a,b in zip(expected,result,strict=True)]
    mean = sum(error)/len(error)
    large = sum(x > 40 for x in error)/len(error)
    print(reader, "mean channel error", mean, "fraction over 40", large)
    assert mean < 2 and large < .015
assert "Alive" in pdf.PdfDocument("_build/numbers.pdf")[0].get_textpage().get_text_bounded()
report = pdf.PdfDocument("_build/report.pdf")
assert "Invoice" in report[0].get_textpage().get_text_bounded()
lines = []
for n in range(1, len(report)):
    text = report[n].get_textpage().get_text_bounded()
    assert text.count("Product") == 1 and f"{n}/{len(report)-1}" in text, text
    lines.extend(text.split())
assert [word for word in lines if word.startswith("Item")] == [f"Item{i}" for i in range(18)], lines
mixed = pdf.PdfDocument("_build/mixed.pdf")
assert mixed[0].get_textpage().get_text_bounded() == "שלום עולם קישור 123!"
image_bytes = Path("_build/art.pdf").read_bytes()
for dimensions in [b"/Width 960 /Height 448", b"/Width 192 /Height 192"]:
    assert dimensions in image_bytes
