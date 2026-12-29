"""Translate the approved local SVG to the same vector paths for Canvas2D.
Run from the production folder after editing the copy in assets.
"""
import json
from pathlib import Path
import re
import xml.etree.ElementTree as ET

assets = Path(__file__).resolve().parents[1] / "assets"
src = (assets / "coast.svg").read_text()
svg = ET.fromstring(src)
palette = re.findall(r"--([a-z]+): (#[a-fA-F0-9]{6})",src)
if len(palette) != 30:
    raise SystemExit("Expected the two original 15-color palettes.")
layers = []
pine = svg.find(".//*[@id='pine']").attrib["d"]
def collect(tag, fill=None, alpha=1, tr=""):
    key = tag.tag.split('}')[-1]
    if key in ['defs', 'style']: return
    alpha *= float(tag.attrib.get('opacity',1))
    tr = (tr+' '+tag.attrib.get('transform','')).strip()
    fill = tag.attrib.get('fill', fill)
    if key in ['svg','g']:
        for child in tag: collect(child,fill,alpha,tr)
    elif key in ['path','use']:
        if fill == 'none': return # The gulls have independent wing poses.
        name = re.sub(r".*?(?:--|#)([a-z]+)\)",r"\1",fill)
        shape = tag.attrib['d'] if key=='path' else pine
        art = {'ink':name,'opacity':round(alpha,4),'path':shape,'tr':tr}
        if '686 699' in tr: art['group']='sail'
        elif name == 'surf' or name == 'reflection': art['group']='ripple'
        layers.append(art)
collect(svg)
if len(layers) != 40:
    raise SystemExit("Check the geometry before replacing the 40 coastal layers.")
art = {'day':dict(palette[:15]),'dusk':dict(palette[15:]),'paths':layers}
(assets/'coast.js').write_text("// Generated from coast.svg by tools/import-coast.py\nwindow.COAST="+json.dumps(art, separators=(',',':'))+";\n")
print('Compiled',len(layers),'layers from coast.svg')
