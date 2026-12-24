"""Validate the packaged Office files without requiring Microsoft Office."""
from pathlib import Path
from posixpath import dirname, join, normpath
from sys import argv
from xml.etree import ElementTree as XML
from zipfile import ZipFile

root = Path(argv[1]) if len(argv) > 1 else Path(__file__).resolve().parents[2] / 'Sources' / 'FinderSupport' / 'Templates'
relationship = '{http://schemas.openxmlformats.org/officeDocument/2006/relationships}'
for suffix, main, content in [('docx', 'word/document.xml', 'wordprocessingml.document'),
                              ('xlsx', 'xl/workbook.xml', 'spreadsheetml.sheet'),
                              ('pptx', 'ppt/presentation.xml', 'presentationml.presentation')]:
    with ZipFile(root / ('Blank.' + suffix)) as archive:
        assert archive.testzip() is None
        names = set(archive.namelist())
        assert len(names) == len(archive.namelist())
        assert all(n.endswith(('.xml', '.rels')) and not n.startswith(('/', 'customXml/', 'docProps/')) for n in names)
        documents = {n: XML.fromstring(archive.read(n)) for n in names}
        types = {node.get('PartName', '').lstrip('/'): node.get('ContentType')
                 for node in documents['[Content_Types].xml'] if node.get('PartName')}
        assert types.keys() <= names
        assert types[main] == 'application/vnd.openxmlformats-officedocument.' + content + '.main+xml'
        assert not any('macro' in t.lower() for t in types.values())
        ids = {}
        for name, tree in documents.items():
            if not name.endswith('.rels'):
                continue
            folder = dirname(dirname(name))
            owner = join(folder, name.split('/')[-1][:-5])
            ids[owner] = {}
            for rel in tree:
                assert rel.get('TargetMode', 'Internal') == 'Internal'
                path = normpath(join(folder, rel.attrib['Target'])).lstrip('/')
                assert path in names, (suffix, name, path)
                assert rel.attrib['Id'] not in ids[owner]
                ids[owner][rel.attrib['Id']] = path
        assert list(ids[''].values()) == [main]
        for name, tree in documents.items():
            for node in tree.iter():
                for key, value in node.attrib.items():
                    if key.startswith(relationship):
                        assert value in ids.get(name, {}), (suffix, name, value)
        if suffix == 'docx':
            assert documents[main].find('.//{*}body/{*}p') is not None
            assert not documents[main].findall('.//{*}t')
        elif suffix == 'xlsx':
            assert len(documents[main].findall('.//{*}sheet')) == 1
            assert not documents['xl/worksheets/sheet1.xml'].findall('.//{*}c')
        else:
            assert len(documents[main].findall('.//{*}sldId')) == 1
            assert not documents['ppt/slides/slide1.xml'].findall('.//{*}t')
            assert 'ppt/slideMasters/slideMaster1.xml' in names
        print(suffix, len(names), 'parts, blank content and valid relationships')
