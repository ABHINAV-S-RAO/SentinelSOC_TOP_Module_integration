#!/usr/bin/env python3
"""Generate zero-delay behavioural Verilog for the Nangate45 cells our netlist
uses, straight from the Liberty functions. Functional only (no timing/SDF)."""
import re, sys

LIB = sys.argv[1]      # NangateOpenCellLibrary_typical.lib
NETLIST = sys.argv[2]  # post-P&R netlist; cells to model are read from it
OUT = sys.argv[3]

txt = open(LIB).read()

# cells actually instantiated in the netlist (e.g. "   DFFR_X1 \u_foo (")
NEEDED = sorted(set(re.findall(r'^\s+([A-Z][A-Z0-9]*_X\d+)\s', open(NETLIST).read(), re.M)))
print('cells used by netlist:', len(NEEDED))

def cell_block(name):
    m = re.search(r'\n  cell \(' + re.escape(name) + r'\) \{', txt)
    if not m: return None
    i = m.end(); depth = 1; start = i
    while depth:
        c = txt[i]
        if c == '{': depth += 1
        elif c == '}': depth -= 1
        i += 1
    return txt[start:i-1]

def pins(block):
    """ordered list of (pin, direction)"""
    out = []
    for m in re.finditer(r'\n\s*pin \((\w+)\) \{', block):
        seg = block[m.end():m.end()+400]
        d = re.search(r'direction\s*:\s*(\w+)', seg)
        out.append((m.group(1), d.group(1) if d else 'input'))
    return out

def func_of(block, pin):
    m = re.search(r'pin \(' + re.escape(pin) + r'\) \{', block)
    if not m: return None
    seg = block[m.end():m.end()+600]
    f = re.search(r'function\s*:\s*"([^"]*)"', seg)
    return f.group(1) if f else None

def lib2v(expr):
    if expr is None: return None
    s = expr
    s = s.replace('*', '&').replace('+', '|')
    s = re.sub(r'(\w+)\'', r'(~\1)', s)   # postfix prime
    s = s.replace('!', '~')
    s = re.sub(r'\s+', ' ', s).strip()
    return s

def ff_group(block):
    m = re.search(r'ff \("?(\w+)"?\s*,\s*"?(\w+)"?\) \{', block)
    if not m: return None
    iq, iqn = m.group(1), m.group(2)
    seg = block[m.end():m.end()+500]
    def g(k):
        x = re.search(k + r'\s*:\s*"([^"]*)"', seg)
        return x.group(1) if x else None
    return dict(IQ=iq, IQN=iqn,
                nxt=g('next_state'), clk=g('clocked_on'),
                clr=g('clear'), pre=g('preset'))

lines = ['// Auto-generated zero-delay Nangate45 cell models (functional GLS).',
         '// Source: NangateOpenCellLibrary_typical.lib functions. Do not edit.',
         '`timescale 1ns/1ps', '']

def emit_comb(name, block):
    ps = pins(block)
    port = ', '.join(p for p, _ in ps)
    lines.append(f'module {name} ({port});')
    for p, d in ps:
        lines.append(f'  {"output" if d=="output" else "input"} {p};')
    for p, d in ps:
        if d == 'output':
            fn = lib2v(func_of(block, p))
            lines.append(f'  assign {p} = {fn};')
    lines.append('endmodule\n')

def emit_ff(name, block):
    ps = pins(block); ff = ff_group(block)
    port = ', '.join(p for p, _ in ps)
    lines.append(f'module {name} ({port});')
    for p, d in ps:
        lines.append(f'  {"output" if d=="output" else "input"} {p};')
    lines.append('  reg IQ;')
    nxt = lib2v(ff['nxt']); clk = lib2v(ff['clk'])
    clr = lib2v(ff['clr']); pre = lib2v(ff['pre'])
    def edge(expr):
        m = re.fullmatch(r'\(?~(\w+)\)?', expr)
        return f'negedge {m.group(1)}' if m else f'posedge {expr}'
    sens = [f'posedge {clk}']
    if clr: sens.append(edge(clr))
    if pre: sens.append(edge(pre))
    lines.append(f'  always @({" or ".join(sens)})')
    ind = '    '
    if clr and pre:
        lines.append(f'{ind}if ({clr}) IQ <= 1\'b0;')
        lines.append(f'{ind}else if ({pre}) IQ <= 1\'b1;')
        lines.append(f'{ind}else IQ <= {nxt};')
    elif clr:
        lines.append(f'{ind}if ({clr}) IQ <= 1\'b0; else IQ <= {nxt};')
    elif pre:
        lines.append(f'{ind}if ({pre}) IQ <= 1\'b1; else IQ <= {nxt};')
    else:
        lines.append(f'{ind}IQ <= {nxt};')
    for p, d in ps:
        if d == 'output':
            f = func_of(block, p)  # "IQ" or "IQN"
            lines.append(f'  assign {p} = {"IQ" if f==ff["IQ"] else "~IQ"};')
    lines.append('endmodule\n')

def emit_icg(name, block):
    # CK E SE -> GCK, low-transparent latch of (E|SE), GCK = CK & IQ
    lines.append(f'module {name} (CK, E, SE, GCK);')
    lines.append('  input CK, E, SE;')
    lines.append('  output GCK;')
    lines.append('  reg IQ;')
    lines.append('  always @(*) if (~CK) IQ <= E | SE;')
    lines.append('  assign GCK = CK & IQ;')
    lines.append('endmodule\n')

for name in NEEDED:
    base = re.sub(r'_X\d+$', '', name)
    block = cell_block(name)
    if base == 'LOGIC0':
        lines += [f'module {name} (Z); output Z; assign Z = 1\'b0; endmodule\n']; continue
    if base == 'LOGIC1':
        lines += [f'module {name} (Z); output Z; assign Z = 1\'b1; endmodule\n']; continue
    if block is None:
        print('MISSING in lib:', name); continue
    if base == 'CLKGATETST':
        emit_icg(name, block); continue
    if ff_group(block):
        emit_ff(name, block)
    else:
        emit_comb(name, block)

open(OUT, 'w').write('\n'.join(lines))
print('wrote', OUT, 'with', sum(1 for l in lines if l.startswith('module')), 'modules')