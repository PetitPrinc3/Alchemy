# Builds assets/fonts/AlchemyLine.ttf: one stroke, one style.
#   pip install picosvg fonttools && npm pack lucide-static
#   python tool/icons/build.py <folder of lucide-static>
import re,json,sys
from pathlib import Path
ROOT=str(Path(__file__).resolve().parents[2])
from picosvg.svg import SVG
from picosvg.svg_transform import Affine2D
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.pens.cu2quPen import Cu2QuPen
from fontTools.svgLib.path import parse_path
from fontTools.ttLib import TTFont
L=sys.argv[1]+'/icons/'; W=1.9
def st(*d): return ''.join(f'<path d="{x}" fill="none" stroke="#000" stroke-width="{W}" stroke-linecap="round" stroke-linejoin="round"/>' for x in d)
def fl(*d): return ''.join(f'<path d="{x}"/>' for x in d)
def lu(n):
    s=open(L+n+'.svg').read(); i=s[s.index('>',s.index('<svg'))+1:s.index('</svg>')]
    return f'<g fill="none" stroke="#000" stroke-width="{W}" stroke-linecap="round" stroke-linejoin="round">{i}</g>'
C=lambda x,y,r:f'M{x-r} {y}a{r} {r} 0 1 0 {2*r} 0a{r} {r} 0 1 0 {-2*r} 0Z'
HEART='M12 20S4 15.2 4 9.5A4.3 4.3 0 0 1 12 7.3a4.3 4.3 0 0 1 8 2.2C20 15.2 12 20 12 20Z'
PLAY='M7 5.3v13.4c0 1 1.1 1.6 1.9 1l10-6.7a1.2 1.2 0 0 0 0-2l-10-6.7C8.1 3.8 7 4.3 7 5.3Z'
SH='M3 7h3.5c5 0 6 10 11 10H21M3 17h3.5c1.8 0 3-1.3 4-3M13.5 10c1-1.7 2.2-3 4-3H21M18.5 4 21.5 7l-3 3M18.5 14l3 3-3 3'
RP='M4 12V9.5A3.5 3.5 0 0 1 7.5 6H19M16.5 3 19.5 6l-3 3M20 12v2.5a3.5 3.5 0 0 1-3.5 3.5H5M7.5 21l-3-3 3-3'
HOUSE='M4 10.5 12 4l8 6.5V19a1.5 1.5 0 0 1-1.5 1.5H15V15a3 3 0 0 0-6 0v5.5H5.5A1.5 1.5 0 0 1 4 19Z'
BELL='M6 10a6 6 0 0 1 12 0c0 6 2.5 7 2.5 7h-17S6 16 6 10Z'
I={
 'house':st(HOUSE),'house_fill':fl(HOUSE)+st(HOUSE),'search':st(C(11,11,6.5),'m16 16 4 4'),'search_fill':st(C(11,11,6.5),'m16 16 4 4'),'heart':st(HEART),'heart_fill':fl(HEART)+st(HEART),
 'human':st(C(12,8,4),'M4.5 20c.5-4 3.5-6 7.5-6s7 2 7.5 6'),'human_fill':fl(C(12,8,4),'M4.5 20c.5-4 3.5-6 7.5-6s7 2 7.5 6Z')+st(C(12,8,4),'M4.5 20c.5-4 3.5-6 7.5-6s7 2 7.5 6Z'),
 'play':fl(PLAY),'pause':fl('M8 4.5h1.6a1 1 0 0 1 1 1v13a1 1 0 0 1-1 1H7.4a1 1 0 0 1-1-1v-13a1 1 0 0 1 1-1ZM14.4 4.5h2.2a1 1 0 0 1 1 1v13a1 1 0 0 1-1 1h-2.2a1 1 0 0 1-1-1v-13a1 1 0 0 1 1-1Z'),
 'skip_next_fill':fl('M5 5.8v12.4c0 .9 1 1.4 1.7.9l8.3-6.2a1.1 1.1 0 0 0 0-1.8L6.7 4.9C6 4.4 5 4.9 5 5.8ZM17 5.6a.6.6 0 0 1 .6-.6h1.3a.6.6 0 0 1 .6.6v12.8a.6.6 0 0 1-.6.6h-1.3a.6.6 0 0 1-.6-.6Z'),
 'skip_back':fl('M19 5.8v12.4c0 .9-1 1.4-1.7.9L9 12.9a1.1 1.1 0 0 1 0-1.8l8.3-6.2c.7-.5 1.7 0 1.7.9ZM4.5 5.6a.6.6 0 0 1 .6-.6h1.3a.6.6 0 0 1 .6.6v12.8a.6.6 0 0 1-.6.6H5.1a.6.6 0 0 1-.6-.6Z'),
 'shuffle':st(SH),'shuffle_active':st(SH)+fl(C(12,21.6,1.5)),'repeat':st(RP),'repeat_active':st(RP)+fl(C(12,12,1.7)),'repeat_one':st(RP,'M11 10.6l1.4-.9v4.8'),
 'more_horizontal':fl(C(5,12,1.75),C(12,12,1.75),C(19,12,1.75)),'more_vert':fl(C(12,5,1.7),C(12,12,1.7),C(12,19,1.7)),
 'chevron_end':st('M9 5l7 7-7 7'),'chevron_start':st('M15 5l-7 7 7 7'),'chevron_bottom':st('m5 9 7 7 7-7'),'cross':st('M6 6l12 12M18 6 6 18'),'plus':st('M12 5v14M5 12h14'),'minus':st('M5 12h14'),'check':st('m5 12.5 4.5 4.5L19 7.5'),
 'download':st('M12 4v11M7.5 11 12 15.5 16.5 11M5 20h14'),'offline':st('M5 5l14 14M8.5 5.2A9 9 0 0 1 21 9.5M3 9.5a13 13 0 0 1 3.3-2.2M9.8 9.7a8 8 0 0 0-3.6 2.6M14.5 10a8 8 0 0 1 3.3 2.3')+fl(C(12,18.7,1.2)),'wifi':st('M3 9.5a13 13 0 0 1 18 0M6.2 12.8a8.5 8.5 0 0 1 11.6 0')+fl(C(12,17.6,1.3)),
 'settings':st('M4 7h9M17 7h3M4 17h3M11 17h9M15 4.5v5M9 14.5v5'),'pen':st('M4 20l1-4L16 5l3 3L8 19ZM14 7l3 3'),'arrows_top_down':st('M8 20V5M4.5 8.5 8 5l3.5 3.5M16 4v15M12.5 15.5 16 19l3.5-3.5'),
 'equalizer':st('M5 20v-7M10 20V8M15 20v-9M20 20V5'),'microphone':st('M9 6a3 3 0 0 1 6 0v5a3 3 0 0 1-6 0ZM5.5 11.5a6.5 6.5 0 0 0 13 0M12 18v3'),'wave':st('M4 10v4M8 7v10M12 4v16M16 7v10M20 10v4'),'song_catcher':st('M5 10v4M9 6.5v11M13 9v6M17 4.5v15M20.5 10.5v3'),
 'moon':st('M19.5 14.5A8 8 0 0 1 9.5 4.5a8 8 0 1 0 10 10Z'),'share':st('M12 15V4M8 7.5 12 3.5l4 4M5 12.5V18a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2v-5.5'),'logout':st('M14 5H6v14h8M10.5 12H20M16.5 8.5 20 12l-3.5 3.5'),
 'clock':st(C(12,12,8.5),'M12 7v5l3.5 2'),'album':st(C(12,12,8.5),C(12,12,2.5)),'podcast':st(C(12,13.5,1.5),'M12 16.5V21M8 16a5.5 5.5 0 1 1 8 0M5.5 18.5a9 9 0 1 1 13 0'),'dashboard':st('M4 4h6.5v6.5H4ZM13.5 4H20v6.5h-6.5ZM4 13.5h6.5V20H4ZM13.5 13.5H20V20h-6.5Z'),
 'queue':st('M4 6.5h16M4 12h10M4 17.5h10','M17.5 11.5v6.5l4-3.25z'),'reorder':st('M5 9h14M5 15h14'),'sort':st('M4 6.5h16M4 12h11M4 17.5h6'),'bell':st(BELL,'M10 20.5a2.3 2.3 0 0 0 4 0'),'bell_fill':fl(BELL)+st(BELL,'M10 20.5a2.3 2.3 0 0 0 4 0'),
 'flow':st('M3 12h2.5l2-6 4 14 3.5-12 2.5 6 1.5-2H21'),'bolt':st('M13 3 5 14h6l-1 7 9-12h-6z'),'waves':st('M4 9c3-3 5 3 8 0s5 3 8 0M4 15c3-3 5 3 8 0s5 3 8 0'),'burst':st('M12 3v4M12 17v4M3 12h4M17 12h4M6 6l2.5 2.5M15.5 15.5 18 18M18 6l-2.5 2.5M8.5 15.5 6 18'),'target':st(C(12,12,7),C(12,12,2)),
 'drop':st('M12 3.5s6.5 6.7 6.5 11a6.5 6.5 0 0 1-13 0C5.5 10.2 12 3.5 12 3.5Z'),'stop':fl('M7.5 5.5h9a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2h-9a2 2 0 0 1-2-2v-9a2 2 0 0 1 2-2Z'),'arrow_top':st('M12 20V5M5.5 11.5 12 5l6.5 6.5'),'arrow_bottom':st('M12 4v15M5.5 12.5 12 19l6.500-6.500'),
}
for k,v in dict(trash='trash-2',human_circle='circle-user-round',humans='users-round',warning='triangle-alert',note_list='list-music',double_note='music',arrow_time='history',microphone_show='mic-vocal',wand='wand-sparkles',rocket='rocket',refresh='refresh-cw',phone='smartphone',open_new='external-link',music_quiz='trophy',lock='lock',copy='copy',bubble_comment='message-circle',arrows_start_end='arrow-left-right',tv='tv',square_play='square-play',replay='rotate-ccw',play_before='list-start',pin='pin',note_wave='disc-3',note_plus='list-plus',mask='venetian-mask',mail='mail',link='link',light_bulb='lightbulb',gift='gift',focus='scan',embed='code',compass='compass',camera='camera',bookmark='bookmark',audio_setting='audio-lines',add_to_queue='list-end',information='info',eye='eye',eye_hidden='eye-off',folder='folder',library='library',cloud='cloud-rain',sun='sun',sparkles='sparkles',radio='radio')  .items():
    I[k]=lu(v)
I['import']=lu('folder-input')
# pleins ajourés : on retire le motif
CUT={'download_fill':(fl(C(12,12,9.2)),st('M12 7v8.200M8.200 11.800 12 15.600 15.800 11.800')),'check_circle_fill':(fl(C(12,12,9.2)),st('m8 12.400 2.900 2.900L16.200 9.600')),'explicit':(fl('M7 4h10a3 3 0 0 1 3 3v10a3 3 0 0 1-3 3H7a3 3 0 0 1-3-3V7a3 3 0 0 1 3-3Z'),st('M14.300 8.300H10v7.400h4.300M10 12h3.700'))}
import pathops
def outline(inner):
    svg=SVG.fromstring(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">{inner}</svg>').topicosvg()
    p=pathops.Path()
    for s in svg.shapes():
        q=pathops.Path(); parse_path(s.as_path().d,q.getPen(glyphSet=None)); q.simplify(fix_winding=True); p=pathops.op(p,q,pathops.PathOp.UNION)
    return p
U=1200; K=U/24; order=['.notdef']; cmap={}; glyphs={'.notdef':TTGlyphPen(None).glyph()}; codes={}
def add(n,p,cp):
    q=pathops.Path()
    from fontTools.pens.transformPen import TransformPen
    p.draw(TransformPen(q.getPen(glyphSet=None),(K,0,0,-K,0,U)))
    q.simplify(fix_winding=True); t=TTGlyphPen(None); q.draw(Cu2QuPen(t,0.6,reverse_direction=False)); glyphs[n]=t.glyph(); order.append(n); cmap[cp]=n; codes[n]=cp
cp=0xe000
for n in sorted(I): add(n,outline(I[n]),cp); cp+=1
for n,(a,b) in CUT.items(): add(n,pathops.op(outline(a),outline(b),pathops.PathOp.DIFFERENCE),cp); cp+=1
# le logo d'Alchemy : la silhouette de l'original (770 x 1000), au propre
BODY='M211 0H559V46C516 52 490 84 490 134V424L752 838C806 924 790 1000 706 1000H64C-20 1000 -36 924 18 838L280 424V134C280 84 254 52 211 46Z'
def logo(liquid):
    m=lambda d,x='':f'<g transform="translate(3.300 1.200) scale(.0216)"><path d="{d}" {x}/></g>'
    out=outline(m(BODY,'fill="none" stroke="#000" stroke-width="58" stroke-linejoin="round"')); body=outline(m(BODY))
    p=pathops.op(out,body,pathops.PathOp.UNION); inner=pathops.op(body,out,pathops.PathOp.DIFFERENCE); ring=pathops.op(p,inner,pathops.PathOp.DIFFERENCE)
    liq=pathops.op(inner,outline(m(liquid)),pathops.PathOp.INTERSECTION); bub=outline(m('M340 545a30 27 0 1 0 60 0a30 27 0 1 0 -60 0ZM440 612a34 30 0 1 0 68 0a34 30 0 1 0 -68 0Z'))
    return pathops.op(pathops.op(ring,liq,pathops.PathOp.UNION),bub,pathops.PathOp.UNION)
add('logo',logo('M-40 640C120 740 230 740 360 690S600 640 800 740V1050H-40Z'),cp); cp+=1
# 10 seconds back and forward: the arrow turns around the number
TEN='<path d="M9.200 11.200 10.500 10.300V15.700" fill="none" stroke="#000" stroke-width="1.400" stroke-linecap="round" stroke-linejoin="round"/><path d="M13.900 10.300a1.500 1.500 0 0 1 1.500 1.500v2.400a1.500 1.500 0 0 1-3 0v-2.400a1.500 1.500 0 0 1 1.500-1.500Z" fill="none" stroke="#000" stroke-width="1.400"/>'
add('drop_fill',outline(fl('M12 2.6s7.2 7.3 7.2 12a7.2 7.2 0 0 1-14.4 0C4.8 9.9 12 2.6 12 2.6Z')),cp); cp+=1
add('back_10',outline(st('M3.100 12.600a8.900 8.900 0 1 0 2.900-6.600L3.600 8.200','M3.300 4.500v3.900h3.900')+TEN),cp); cp+=1
add('forward_10',outline(st('M20.900 12.600a8.900 8.900 0 1 1-2.900-6.600L20.400 8.200','M20.700 4.500v3.900h-3.900')+TEN),cp); cp+=1
# Added at the end: the codes of the others stay the same
add('volume',outline(lu('volume-2')),cp); cp+=1
add('speed',outline(lu('gauge')),cp); cp+=1
add('crossfade',outline(st('M3 7h2.500c6 0 7 10 13 10H21','M3 17h2.500c6 0 7-10 13-10H21')),cp); cp+=1
fb=FontBuilder(U,isTTF=True); fb.setupGlyphOrder(order); fb.setupCharacterMap(cmap); fb.setupGlyf(glyphs); glyf=fb.font['glyf']; [glyf[n].recalcBounds(glyf) for n in order]; fb.setupHorizontalMetrics({n:(U,getattr(glyf[n],'xMin',0) or 0) for n in order}); fb.setupHorizontalHeader(ascent=U,descent=0); fb.setupNameTable(dict(familyName='AlchemyLine',styleName='Regular')); fb.setupOS2(sTypoAscender=U,sTypoDescender=0,usWinAscent=U,usWinDescent=0); fb.setupPost(); fb.save(ROOT+'/assets/fonts/AlchemyLine.ttf'); json.dump(codes,open(sys.argv[2],'w')) if len(sys.argv)>2 else None; print(len(codes))
