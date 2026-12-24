"""Rebuild the bundled blank documents, offline. Not needed to build or run PimTap.

Use python-docx 1.2.0, openpyxl 3.1.5, python-pptx 1.0.2 and lxml 6.1.1.
Keep the editor's styles and slide layouts, omit document metadata, custom data,
printer settings and previews. Stable ZIP timestamps keep rebuilds comparable.
"""
from io import BytesIO
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

from docx import Document
from lxml import etree
from openpyxl import Workbook
from pptx import Presentation
from pptx.util import Inches


def template(document, suffix):
    stream = BytesIO()
    document.save(stream)
    dest = Path(__file__).resolve().parents[1] / 'Sources' / 'FinderSupport' / 'Templates'
    with ZipFile(stream) as source, ZipFile(dest / ('Blank.' + suffix), 'w') as result:
        for name in sorted(source.namelist()):
            if name.startswith(('docProps/', 'customXml/', 'ppt/printerSettings/')):
                continue
            data = source.read(name)
            if name == '[Content_Types].xml' or name.endswith('.rels'):
                root = etree.fromstring(data)
                for node in list(root):
                    target = node.get('Target', node.get('PartName', '')).lstrip('./')
                    if (target.startswith(('docProps/', 'customXml/', 'ppt/printerSettings/', 'printerSettings/'))
                            or node.get('Extension') in ('bin', 'jpeg')):
                        root.remove(node)
                data = etree.tostring(root, xml_declaration=True, encoding='UTF-8', standalone=True)
            result.writestr(ZipInfo(name), data, compress_type=ZIP_DEFLATED, compresslevel=9)


if __name__ == '__main__':
    word = Document()
    word.add_paragraph()
    template(word, 'docx')
    excel = Workbook()
    excel.active.title = 'Sheet1'
    template(excel, 'xlsx')
    slides = Presentation()
    slides.slide_width = Inches(13 + 1/3)
    slides.slide_height = Inches(7.5)
    slides.slides.add_slide(slides.slide_layouts[6])
    template(slides, 'pptx')
