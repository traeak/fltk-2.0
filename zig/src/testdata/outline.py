# Part of the Zig port of FLTK 2; see COPYING at the top of the repository.
# Makes outline.otf and outline.ttc, and prints what the test "PostScript outlines" expects:
#   python3 outline.py DIRECTORY
# Glyphs of our own that use every way to draw, for the tests.
from fontTools.fontBuilder import FontBuilder
from fontTools.misc.psCharStrings import T2CharString
from fontTools.pens.boundsPen import ControlBoundsPen
from fontTools.pens.areaPen import AreaPen
from fontTools.ttLib.ttCollection import TTCollection
from fontTools.cffLib import SubrsIndex
import sys
P={
 'A':[100,0,'rmoveto',500,600,-500,'hlineto','endchar'],
 'B':[50,'hmoveto',400,700,-400,'vlineto','endchar'],
 'C':[300,0,'rmoveto',150,120,30,150,'hvcurveto',150,-120,130,-160,-90,'vhcurveto','endchar'],
 'D':[100,100,'rmoveto',20,100,50,60,100,'vvcurveto',10,100,40,60,100,100,50,-20,80,'hhcurveto','endchar'],
 'E':[100,300,'rmoveto',100,50,30,80,70,60,60,'hflex',0,-300,'rlineto','endchar'],
 'F':[100,300,'rmoveto',60,10,60,20,60,0,60,0,60,-10,60,-20,50,'flex',-30,-300,'rlineto','endchar'],
 'G':[100,300,'rmoveto',50,10,60,20,70,70,60,-10,60,'hflex1',-20,-300,'rlineto','endchar'],
 'H':[100,300,'rmoveto',50,10,60,20,70,5,70,-5,60,-10,60,'flex1',-20,-300,'rlineto','endchar'],
 'I':[100,100,'rmoveto',0,100,100,100,100,0,100,-100,'rcurveline','endchar'],
 'J':[100,100,'rmoveto',200,0,0,50,-50,100,-100,50,-50,-80,'rlinecurve','endchar'],
 'K':[0,50,'hstem',100,50,200,60,'hintmask',b'\xe0',100,0,'rmoveto',300,400,'rlineto',-300.5,'hlineto','endchar'],
 'L':[100,0,'rmoveto',-107,'callsubr','endchar'],
 'M':[200,0,'rmoveto',-107,'callgsubr'],
 'N':[100,0,'rmoveto',400,300,-100,-50,-100,-50,'hlineto','endchar'],
 'O':[300,0,'rmoveto',100,50,40,90,80,-60,50,-100,-90,-60,-50,-70,'hvcurveto','endchar'],
 'P':['endchar'],
}
order=['.notdef']+list(P)
def build(width,path):
    fb=FontBuilder(1000,isTTF=False); fb.setupGlyphOrder(order)
    cm={ord(k):k for k in P}; cm.update({0x10FFF0+i:k for i,k in enumerate('ABCP')}); cm[0x4e00]='B'; fb.setupCharacterMap(cm)
    cs={k:T2CharString(program=list(v)) for k,v in P.items()}; cs['.notdef']=T2CharString(program=['endchar'])
    fb.setupCFF('OutlineTest',{'FullName':'Outline Test'},cs,{})
    cff=fb.font['CFF '].cff; top=cff.topDictIndex[0]
    s=SubrsIndex(); s.append(T2CharString(program=[250,350,-250,'hlineto','return'],private=top.Private,globalSubrs=cff.GlobalSubrs)); top.Private.Subrs=s
    cff.GlobalSubrs.append(T2CharString(program=[150,250,-150,'hlineto','endchar'],private=top.Private,globalSubrs=cff.GlobalSubrs))
    fb.setupHorizontalMetrics({g:(width,0) for g in order}); fb.setupHorizontalHeader(ascent=800,descent=-200); fb.setupNameTable({'familyName':'Outline Test','styleName':'Regular'}); fb.setupOS2(); fb.setupPost(keepGlyphNames=False)
    fb.save(path); return fb.font
out=sys.argv[1]
f=build(700,out+'/outline.otf')
from fontTools.ttLib import TTFont
a=TTFont(out+'/outline.otf'); b=build(900,out+'/b.otf'); b=TTFont(out+'/b.otf')
c=TTCollection(); c.fonts=[a,b]; c.save(out+'/outline.ttc')
gs=TTFont(out+'/outline.otf').getGlyphSet()
for k in P:
    cb=ControlBoundsPen(gs); gs[k].draw(cb); ar=AreaPen(gs); gs[k].draw(ar); print('.{ .c = \'%s\', .box = .{ %s }, .area = %.0f },'%(k,', '.join('%g'%v for v in (cb.bounds or (0,0,0,0))),abs(ar.value)))
