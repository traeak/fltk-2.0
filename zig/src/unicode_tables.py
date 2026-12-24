# Part of the Zig port of FLTK 2; see COPYING at the top of the repository.
# Makes unicode_tables.zig from the files of the Unicode Character Database:
#   python3 unicode_tables.py DIRECTORY > unicode_tables.zig
# The directory has BidiBrackets.txt, BidiMirroring.txt, DerivedBidiClass.txt,
# DerivedJoiningType.txt, IndicSyllabicCategory.txt and IndicPositionalCategory.txt from https://www.unicode.org/Public/16.0.0/ucd/
import re, sys, unicodedata

def rows(name):
    for line in open(sys.argv[1] + '/' + name, encoding='utf-8'):
        missing = line.startswith('# @missing:')
        if missing: line = line[len('# @missing:'):]
        fields = [f.strip() for f in line.split('#')[0].split(';')]
        if len(fields) < 2: continue
        a, _, b = fields[0].partition('..')
        yield missing, int(a, 16), int(b or a, 16), fields[1:]

def ranges(name, default, short={}):
    of = [default] * 0x110000
    for wanted in (True, False):
        for missing, a, b, f in rows(name):
            if missing == wanted: of[a:b + 1] = [short.get(f[0], f[0])] * (b + 1 - a)
    out = []
    for c, v in enumerate(of):
        if not out or out[-1][1] != v: out.append((c, v))
    return out

def table(name, type, items):
    print(f'pub const {name} = [_]{type}{{')
    for i in range(0, len(items), 6): print('    ' + ' '.join(x + ',' for x in items[i:i + 6]))
    print('};\n')

print('''//! Made by unicode_tables.py from the Unicode Character Database 16.0. Do not edit.
//! Copyright 1991-2024 Unicode, Inc., see https://www.unicode.org/license.txt

pub const Class = enum(u8) { L, R, AL, EN, ES, ET, AN, CS, NSM, BN, B, S, WS, ON, LRE, LRO, RLE, RLO, PDF, LRI, RLI, FSI, PDI };
/// How a letter joins its neighbors: on both sides, only the one before it, only the one after
/// it, as a line that joins (causing), not at all, or as if it were not there (transparent).
pub const Joining = enum(u8) { D, R, L, C, U, T };

/// Each goes on until the next one.
pub const ClassRange = struct { u21, Class };
pub const JoiningRange = struct { u21, Joining };
/// The other one of a pair of brackets.
pub const Pair = struct { u21, u21 };
pub const Bracket = struct { u21, u21, enum { open, close } };
/// A letter as it looks alone, at the end, at the start, and in the middle. 0 if there is none.
pub const Forms = struct { u21, [4]u21 };
/// The canonical combining class of a mark, which tells the order of several marks.
pub const Combining = struct { u21, u8 };
/// Two characters that are the same as one.
pub const Composition = struct { u21, u21, u21 };
/// What a character of an Indic script consists of. 0 if there are less than three.
pub const Parts = struct { u21, [3]u21 };
/// What a character does in a syllable of an Indic script. SM are signs at the end of a syllable
/// such as anusvara, H is the virama, N the nukta, CM a medial consonant.
pub const Category = enum(u8) { X, C, V, N, H, ZWNJ, ZWJ, M, SM, A, PLACEHOLDER, RS, MPst, Repha, Ra, CM, Symbol, CS };
/// Where it goes, in this order.
pub const Position = enum(u8) { START, RA_TO_BECOME_REPH, PRE_M, PRE_C, BASE_C, AFTER_MAIN, ABOVE_C, BEFORE_SUB, BELOW_C, AFTER_SUB, BEFORE_POST, POST_C, AFTER_POST, SMVD, END };
pub const IndicRange = struct { u21, Category, Position };
/// Lam and an alef: the alef, and both together, alone and at the end.
pub const LamAlef = struct { u21, [2]u21 };
''')
long = dict(Left_To_Right='L', Right_To_Left='R', Arabic_Letter='AL', European_Terminator='ET', Boundary_Neutral='BN', Non_Joining='U')
table('classes', 'ClassRange', [f'.{{ {c:#x}, .{v} }}' for c, v in ranges('DerivedBidiClass.txt', 'L', long)])
table('joining', 'JoiningRange', [f'.{{ {c:#x}, .{v} }}' for c, v in ranges('DerivedJoiningType.txt', 'U', long)])
table('mirrored', 'Pair', [f'.{{ {a:#x}, {int(f[0], 16):#x} }}' for m, a, _, f in rows('BidiMirroring.txt') if not m])
table('brackets', 'Bracket', [f'.{{ {a:#x}, {int(f[0], 16):#x}, .{dict(o="open", c="close")[f[1]]} }}' for m, a, _, f in rows('BidiBrackets.txt') if not m])

forms, lam = {}, {}
kinds = ['<isolated>', '<final>', '<initial>', '<medial>']
for c in [*range(0xfb50, 0xfe00), *range(0xfe70, 0xfefd)]:
    d = unicodedata.decomposition(chr(c)).split()
    if not d or d[0] not in kinds: continue
    k, base = kinds.index(d[0]), [int(x, 16) for x in d[1:]]
    if len(base) == 1 and 0x20 < base[0]: forms.setdefault(base[0], [0] * 4)[k] = c
    if len(base) == 2 and base[0] == 0x644 and base[1] in (0x622, 0x623, 0x625, 0x627): lam.setdefault(base[1], [0] * 2)[k] = c
table('forms', 'Forms', [f'.{{ {c:#x}, .{{ {", ".join(hex(x) for x in f)} }} }}' for c, f in sorted(forms.items())])
table('lam_alef', 'LamAlef', [f'.{{ {c:#x}, .{{ {", ".join(hex(x) for x in f)} }} }}' for c, f in sorted(lam.items())])

table('combining', 'Combining', [f'.{{ {c:#x}, {unicodedata.combining(chr(c))} }}' for c in range(0x590, 0xf00) if unicodedata.combining(chr(c))])

pairs, parts = [(0x9af, 0x9bc, 0x9df)], []
for c in range(0x590, 0xe00):
    d = unicodedata.decomposition(chr(c)).split()
    if not d or d[0][0] == '<' or len(d) != 2: continue
    a, b = (int(x, 16) for x in d)
    # Some are never put together.
    if unicodedata.normalize('NFC', chr(a) + chr(b)) == chr(c): pairs.append((a, b, c))
    # These are letters of their own.
    if 0x900 <= c and c not in (0x931, 0x9dc, 0x9dd, 0x9df, 0xb94):
        all = [ord(x) for x in unicodedata.normalize('NFD', chr(c))]
        parts.append((c, all + [0] * (3 - len(all))))
table('compositions', 'Composition', [f'.{{ {a:#x}, {b:#x}, {c:#x} }}' for a, b, c in sorted(pairs)])
table('indic_parts', 'Parts', [f'.{{ {c:#x}, .{{ {", ".join(hex(x) for x in p)} }} }}' for c, p in parts])

# The categories are those that shapers agree on, which differ from Unicode's for some characters.
categories = dict(Avagraha='Symbol', Bindu='SM', Brahmi_Joining_Number='PLACEHOLDER', Cantillation_Mark='A', Consonant='C',
    Consonant_Dead='C', Consonant_Final='CM', Consonant_Head_Letter='C', Consonant_Initial_Postfixed='C', Consonant_Killer='M',
    Consonant_Medial='CM', Consonant_Placeholder='PLACEHOLDER', Consonant_Preceding_Repha='Repha', Consonant_Subjoined='CM',
    Consonant_Succeeding_Repha='CM', Consonant_With_Stacker='CS', Gemination_Mark='SM', Invisible_Stacker='H', Nukta='N',
    Number='PLACEHOLDER', Number_Joiner='PLACEHOLDER', Pure_Killer='M', Reordering_Killer='M', Register_Shifter='RS',
    Syllable_Modifier='SM', Tone_Mark='N', Virama='H', Visarga='SM', Vowel='V', Vowel_Dependent='M', Vowel_Independent='V')
special = {c: 'Ra' for c in (0x930, 0x9b0, 0x9f0, 0xa30, 0xab0, 0xb30, 0xbb0, 0xc30, 0xcb0, 0xd30)}
special |= {0x953: 'SM', 0x954: 'SM', 0xa72: 'C', 0xa73: 'C', 0xa51: 'M', 0xa40: 'MPst', 0x980: 'PLACEHOLDER', 0x9fc: 'PLACEHOLDER', 0xc80: 'PLACEHOLDER', 0xd04: 'PLACEHOLDER'}
sides = dict(Left='PRE_C', Top='ABOVE_C', Bottom='BELOW_C', Right='POST_C', Bottom_And_Left='POST_C', Bottom_And_Right='POST_C',
    Left_And_Right='POST_C', Top_And_Bottom='BELOW_C', Top_And_Bottom_And_Left='BELOW_C', Top_And_Bottom_And_Right='POST_C',
    Top_And_Left='ABOVE_C', Top_And_Left_And_Right='POST_C', Top_And_Right='POST_C', Overstruck='AFTER_MAIN')
# By script: Devanagari, Bengali, Gurmukhi, Gujarati, Oriya, Tamil, Telugu, Kannada, Malayalam.
right = ['AFTER_SUB'] + ['AFTER_POST'] * 5 + [None, None, 'AFTER_POST']
top = ['AFTER_SUB', 'AFTER_SUB', 'AFTER_POST', 'AFTER_SUB', 'AFTER_MAIN', 'AFTER_SUB', 'BEFORE_SUB', 'BEFORE_SUB', 'AFTER_SUB']
bottom = ['AFTER_SUB', 'AFTER_SUB', 'AFTER_POST', 'AFTER_POST', 'AFTER_SUB', 'AFTER_POST', 'BEFORE_SUB', 'BEFORE_SUB', 'AFTER_POST']
syllabic, positional = {}, {}
for name, to in (('IndicSyllabicCategory.txt', syllabic), ('IndicPositionalCategory.txt', positional)):
    for missing, a, b, f in rows(name):
        if not missing:
            for c in range(a, b + 1): to[c] = f[0]
indic = []
for c in range(0x900, 0xd80):
    block = (c - 0x900) >> 7
    category = special.get(c) or categories.get(syllabic.get(c), 'X')
    side = sides.get(positional.get(c), 'END')
    if category in ('C', 'CS', 'Ra', 'CM', 'V', 'PLACEHOLDER'): side = 'BASE_C'
    elif category in ('M', 'MPst'):
        if side == 'PRE_C': side = 'PRE_M'
        elif side == 'POST_C':
            side = right[block]
            if block == 6: side = 'BEFORE_SUB' if c <= 0xc42 else 'AFTER_SUB'
            if block == 7: side = 'BEFORE_SUB' if c < 0xcc3 or 0xcd6 < c else 'AFTER_SUB'
        elif side == 'ABOVE_C': side = top[block]
        elif side == 'BELOW_C': side = bottom[block]
    elif category in ('SM', 'A', 'Symbol'): side = 'SMVD'
    if c == 0xa51: side = 'BELOW_C'
    if c == 0xb01: side = 'BEFORE_SUB'
    if not indic or indic[-1][1:] != (category, side): indic.append((c, category, side))
table('indic', 'IndicRange', [f'.{{ {c:#x}, .{a}, .{b} }}' for c, a, b in indic])
