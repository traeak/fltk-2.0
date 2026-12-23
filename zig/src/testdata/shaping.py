#!/usr/bin/env python3
# Part of the Zig port of FLTK 2. Derived from FLTK 2.0,
# Copyright 1998-2011 by Bill Spitzak and others.
# Licensed under the FLTK Library License (GNU LGPL v2 with exceptions);
# see COPYING at the top of the repository.

# Makes shaping.ttf, a font of boxes with every kind of table for exchanging and placing glyphs.
# Needs fontTools:
#   python3 shaping.py shaping.ttf
#
# shaping.txt has pieces of text, and what HarfBuzz 15.2 makes of them with this font: the number of
# each glyph and its place, sorted. The width comes last.

import sys
from fontTools.feaLib.builder import addOpenTypeFeaturesFromString
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen

letters = {
    # Arabic
    'beh': 0x628, 'seen': 0x633, 'lam': 0x644, 'alef': 0x627, 'fatha': 0x64e, 'kasra': 0x650, 'shadda': 0x651, 'hamza': 0x654,
    # Hebrew
    'shin': 0x5e9, 'dagesh': 0x5bc, 'qamats': 0x5b8, 'shindot': 0x5c1,
    # Thai
    'koKai': 0xe01, 'saraAa': 0xe32, 'saraI': 0xe34, 'maiTho': 0xe49, 'nikhahit': 0xe4d,
    # Devanagari
    'ka': 0x915, 'ta': 0x924, 'ra': 0x930, 'ssa': 0x937, 'aaSign': 0x93e, 'iSign': 0x93f, 'uSign': 0x941, 'virama': 0x94d, 'anusvara': 0x902, 'nukta': 0x93c,
}
others = '''beh.init beh.medi beh.fina seen.init seen.medi seen.fina lam.init lam.medi alef.fina lamAlef lamAlef.fina dot dotless
    dotless.init dotless.medi dotless.fina tooth beh.wide kaSsa ka.half reph ra.below iSign.wide saraI.low shin.alt'''.split()
# Latin, with ligatures and kerning. At the end, as the numbers of the others are in shaping.txt.
latin = {'f': 0x66, 'i': 0x69, 'A': 0x41, 'V': 0x56, 'one': 0x31}
more = ['f_i', 'f_f_i']
marks = 'fatha kasra shadda hamza dot dagesh qamats shindot saraI saraI.low maiTho nikhahit uSign virama anusvara nukta reph ra.below'.split()
order = ['.notdef', 'space'] + list(letters) + others + list(latin) + more

fb = FontBuilder(1000, isTTF=True)
fb.setupGlyphOrder(order)
fb.setupCharacterMap({0x20: 'space', 0x200c: 'space', 0x200d: 'space', **{c: n for n, c in (letters | latin).items()}})
glyphs, metrics = {}, {}
for i, name in enumerate(order):
    wide = 0 if name in marks else 400 + 10 * i
    pen = TTGlyphPen(None)
    if name != 'space':
        x0, x1, y0, y1 = (-120, -20, 600, 700) if name in marks else (40, wide - 40, 0, 500)
        pen.moveTo((x0, y0)); pen.lineTo((x0, y1)); pen.lineTo((x1, y1)); pen.lineTo((x1, y0)); pen.closePath()
    glyphs[name], metrics[name] = pen.glyph(), (wide, 0)
fb.setupGlyf(glyphs)
fb.setupHorizontalMetrics({n: (w, glyphs[n].xMin if hasattr(glyphs[n], 'xMin') else 0) for n, (w, _) in metrics.items()})
fb.setupHorizontalHeader(ascent=900, descent=-300)
fb.setupNameTable(dict(familyName='Shaping', styleName='Regular'))
fb.setupOS2(sTypoAscender=900, usWinAscent=900, usWinDescent=300)
fb.setupPost()

bases = [n for n in order[2:] if n not in marks and n not in latin and n not in more and n not in ('lamAlef', 'lamAlef.fina')]
top = [n for n in marks if n in ('fatha', 'shadda', 'hamza', 'dot', 'shindot', 'saraI', 'saraI.low', 'maiTho', 'nikhahit', 'anusvara', 'reph')]
low = [n for n in marks if n not in top]
features = f'''
languagesystem DFLT dflt; languagesystem arab dflt; languagesystem hebr dflt; languagesystem thai dflt; languagesystem dev2 dflt; languagesystem latn dflt;
@TOP = [{' '.join(top)}]; @LOW = [{' '.join(low)}];
@SMALL = [hamza dot];
markClass [{' '.join(top)}] <anchor -70 600> @ABOVE;
markClass [{' '.join(low)}] <anchor -70 650> @BELOW;
table GDEF {{ GlyphClassDef [{' '.join(bases)}], [lamAlef lamAlef.fina], [{' '.join(marks)}],; }} GDEF;

lookup wide {{ sub beh.init by beh.wide; }} wide;
lookup alternate {{ sub shin from [shin.alt]; }} alternate;
lookup lower {{ sub saraI by saraI.low; }} lower;

feature ccmp {{ script arab; lookup apart {{ sub beh by dotless dot; }} apart; }} ccmp;
feature init {{ script arab; sub [seen lam dotless] by [seen.init lam.init dotless.init]; }} init;
feature medi {{ script arab; sub [seen lam dotless] by [seen.medi lam.medi dotless.medi]; }} medi;
feature fina {{ script arab; sub [seen alef dotless] by [seen.fina alef.fina dotless.fina]; }} fina;
feature rlig {{ script arab; lookup joined useExtension {{ lookupflag IgnoreMarks;
    sub lam.init alef.fina by lamAlef; sub lam.medi alef.fina by lamAlef.fina; }} joined; }} rlig;
feature calt {{ script arab;
    lookup back {{ lookupflag IgnoreMarks; rsub [seen.init seen.medi]' [seen.fina] by tooth; }} back;
    lookup around {{ lookupflag UseMarkFilteringSet @SMALL; sub dotless.init' lookup spread seen.medi; }} around;
}} calt;
lookup spread {{ sub dotless.init by beh.wide; }} spread;
feature liga {{ script hebr; sub shin' lookup alternate qamats;
    script thai; sub koKai saraI' lookup lower maiTho;
    script latn; sub f f i by f_f_i; sub f i by f_i; }} liga;

feature nukt {{ script dev2; sub ka nukta by ka.half; }} nukt;
feature akhn {{ script dev2; sub ka virama ssa by kaSsa; }} akhn;
feature rphf {{ script dev2; sub ra virama by reph; }} rphf;
feature blwf {{ script dev2; sub virama ra by ra.below; }} blwf;
feature half {{ script dev2; sub ka virama by ka.half; }} half;
feature pres {{ script dev2; sub iSign' kaSsa by iSign.wide; }} pres;

feature curs {{ script arab; lookupflag RightToLeft IgnoreMarks;
    pos cursive seen.init <anchor NULL> <anchor 0 40>; pos cursive seen.medi <anchor 500 0> <anchor 0 60>; pos cursive seen.fina <anchor 520 -20> <anchor NULL>; }} curs;
feature kern {{ script arab; pos beh.wide seen.medi -30; pos [lamAlef] [seen.init dotless.init] -40;
    script thai; enum pos koKai [saraAa] -25; pos saraAa 15;
    script dev2; pos kaSsa' -35 aaSign;
    script latn; pos A V -80; pos V A -90; pos V f -20; pos V f_i -50; pos f_f_i A -60; pos one one -40; }} kern;
feature mark {{
    pos base [{' '.join(bases)}] <anchor 200 520> mark @ABOVE <anchor 210 -30> mark @BELOW;
    pos ligature [lamAlef lamAlef.fina] <anchor 500 540> mark @ABOVE <anchor 480 -40> mark @BELOW ligComponent <anchor 120 560> mark @ABOVE <anchor 110 -50> mark @BELOW; }} mark;
feature mkmk {{ lookup stack {{ lookupflag MarkAttachmentType @TOP; pos mark [{' '.join(top)}] <anchor -65 780> mark @ABOVE; }} stack; }} mkmk;
'''
# Used before they are defined.
early = features.index('lookup spread {'); end = features.index('spread;', early) + 8
features = features.replace('lookup wide {', features[early:end] + 'lookup wide {', 1)[:]
first = features.index('lookup spread {'); second = features.index('lookup spread {', first + 5)
features = features[:second] + features[features.index('spread;', second) + 8:]
addOpenTypeFeaturesFromString(fb.font, features)
# The same every time.
fb.font['head'].created = fb.font['head'].modified = 0
fb.font.recalcTimestamp = False
fb.save(sys.argv[1])
