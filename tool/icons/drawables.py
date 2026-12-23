# Writes the Android drawables of the widgets, the notification and the car from
# the font of the app, so that they look the same everywhere.
#   pip install fonttools && python tool/icons/drawables.py
import re
from pathlib import Path

from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen
from fontTools.ttLib import TTFont

ROOT = Path(__file__).resolve().parents[2]
RES = ROOT / 'packages/alchemy_surfaces/android/src/main/res/drawable'
NAMES = dict(
    ic_album='album', ic_artist='human_circle', ic_back_10='back_10',
    ic_check='check', ic_forward_10='forward_10',
    ic_download='download', ic_heart='heart', ic_heart_fill='heart_fill',
    ic_heart_gold='heart_fill', ic_heart_on_gold='heart_fill',
    ic_history='arrow_time', ic_home='house', ic_library='library',
    ic_next='skip_next_fill', ic_offline='offline', ic_pause='pause', ic_phone='phone',
    ic_play='play', ic_playlist='note_list', ic_podcast='podcast',
    ic_previous='skip_back', ic_search='search', ic_shuffle='shuffle',
    ic_shuffle_on='shuffle_active', ic_wave='flow', ic_wave_on_liquid='flow')

font = TTFont(ROOT / 'assets/fonts/AlchemyLine.ttf')
glyphs, codes, units = font.getGlyphSet(), font.getBestCmap(), font['head'].unitsPerEm
source = (ROOT / 'lib/fonts/line_icons.dart').read_text()
for drawable, icon in NAMES.items():
    code = int(re.search(rf'IconData {icon} = IconData\((0x\w+)', source)[1], 16)
    pen = SVGPathPen(glyphs, lambda v: f'{v:.2f}'.rstrip('0').rstrip('.'))
    scale = 24 / units
    glyphs[codes[code]].draw(TransformPen(pen, (scale, 0, 0, -scale, 0, 24)))
    file = RES / f'{drawable}.xml'
    text = file.read_text()
    text = re.sub(r'pathData="[^"]*"', f'pathData="{pen.getCommands()}"', text)
    file.write_text(text)
print(len(NAMES), 'drawables')
