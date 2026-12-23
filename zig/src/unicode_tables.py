# Part of the Zig port of FLTK 2; see COPYING at the top of the repository.
# Makes unicode_tables.zig from the files of the Unicode Character Database:
#   python3 unicode_tables.py DIRECTORY > unicode_tables.zig
# The directory has BidiBrackets.txt, BidiMirroring.txt, DerivedBidiClass.txt and
# DerivedJoiningType.txt from https://www.unicode.org/Public/16.0.0/ucd/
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
    if len(base) == 1 and base[0] > 0x20: forms.setdefault(base[0], [0] * 4)[k] = c
    if len(base) == 2 and base[0] == 0x644 and base[1] in (0x622, 0x623, 0x625, 0x627): lam.setdefault(base[1], [0] * 2)[k] = c
table('forms', 'Forms', [f'.{{ {c:#x}, .{{ {", ".join(hex(x) for x in f)} }} }}' for c, f in sorted(forms.items())])
table('lam_alef', 'LamAlef', [f'.{{ {c:#x}, .{{ {", ".join(hex(x) for x in f)} }} }}' for c, f in sorted(lam.items())])
