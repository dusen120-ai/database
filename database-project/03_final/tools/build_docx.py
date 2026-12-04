"""report.md → report.docx (pandoc + python-docx 후처리)"""
import subprocess, sys
from docx import Document
from docx.shared import Pt, Cm, RGBColor
from docx.oxml.ns import qn
from docx.oxml import OxmlElement
REF, OUT = sys.argv[1], sys.argv[2]
KF = "맑은 고딕"
def font(st, size=None, bold=None, color=None, mono=False):
    f = st.font; name = "Consolas" if mono else KF
    f.name = name; rpr = st.element.get_or_add_rPr(); rf = rpr.find(qn('w:rFonts'))
    if rf is None: rf = OxmlElement('w:rFonts'); rpr.append(rf)
    for a in ('w:ascii','w:hAnsi','w:eastAsia','w:cs'): rf.set(qn(a), KF if (a=='w:eastAsia') else name)
    for a in ('w:asciiTheme','w:hAnsiTheme','w:eastAsiaTheme','w:cstheme'):
        if rf.get(qn(a)) is not None: del rf.attrib[qn(a)]
    if size: f.size = Pt(size)
    if bold is not None: f.bold = bold
    if color: f.color.rgb = RGBColor.from_string(color)
ref = Document(REF)
sec = ref.sections[0]; sec.page_height, sec.page_width = Cm(29.7), Cm(21.0)
for m in ('left_margin','right_margin'): setattr(sec, m, Cm(1.9))
sec.top_margin = sec.bottom_margin = Cm(1.7)
S = {st.name: st for st in ref.styles}
for n in ['Normal','Body Text','First Paragraph','Compact','Table']:
    if n in S: font(S[n], 9.5)
for n,sz in [('Title',17),('Subtitle',11),('Heading 1',13),('Heading 2',11),('Heading 3',10)]:
    font(S[n], sz, True, '1F3B5C')
for n in ['Source Code','Verbatim Char']:
    if n in S: font(S[n], 7.5, mono=True)
for n in ['Body Text','First Paragraph','Compact']:
    pf = S[n].paragraph_format; pf.space_before = Pt(0); pf.space_after = Pt(3); pf.line_spacing = 1.15
for n in ['Heading 1','Heading 2']:
    S[n].paragraph_format.space_before = Pt(9); S[n].paragraph_format.space_after = Pt(3)
ref.save('/tmp/claude-0/docx/ref2.docx')
md = open('report.md').read()
# 제목 블록을 pandoc 메타데이터로
lines = md.split('\n'); title = lines[0][2:]; sub = lines[2].strip('*'); who = lines[4]
body = '\n'.join(lines[7:])
open('/tmp/claude-0/docx/body.md','w').write(f"---\ntitle: \"{title}\"\nsubtitle: \"{sub}\"\nauthor: \"{who}\"\n---\n\n" + body)
subprocess.run(['pandoc','/tmp/claude-0/docx/body.md','-o',OUT,'--reference-doc','/tmp/claude-0/docx/ref2.docx','--resource-path','.'],check=True)
d = Document(OUT)
def shade(cell, hexc):
    tcPr = cell._tc.get_or_add_tcPr(); sh = OxmlElement('w:shd'); sh.set(qn('w:val'),'clear'); sh.set(qn('w:fill'),hexc); tcPr.append(sh)
for t in d.tables:
    tblPr = t._tbl.tblPr
    b = OxmlElement('w:tblBorders')
    for e in ('top','bottom','insideH','left','right','insideV'):
        x = OxmlElement(f'w:{e}'); x.set(qn('w:val'),'single'); x.set(qn('w:sz'),'4'); x.set(qn('w:color'),'BFC7D1'); b.append(x)
    tblPr.append(b)
    for old in tblPr.findall(qn('w:tblW')): tblPr.remove(old)
    tw = OxmlElement('w:tblW'); tw.set(qn('w:w'),'5000'); tw.set(qn('w:type'),'pct'); tblPr.append(tw)
    for i,row in enumerate(t.rows):
        for c in row.cells:
            if i == 0: shade(c, 'E8EEF5')
            for p in c.paragraphs:
                p.paragraph_format.space_after = Pt(0); p.paragraph_format.space_before = Pt(0)
                for r in p.runs:
                    r.font.size = Pt(8.5)
                    if i == 0: r.font.bold = True
for p in d.paragraphs:
    if p.style.name == 'Source Code':
        p.paragraph_format.space_after = Pt(4)
    for r in p.runs:
        if r._r.xpath('.//w:drawing'):
            ext = r._r.xpath('.//wp:extent')
print('shapes', len(d.inline_shapes))
for s in d.inline_shapes:
    ratio = s.height / s.width; s.width = Cm(17.2); s.height = int(Cm(17.2) * ratio)
d.save(OUT)
print('saved', OUT)
