#!/usr/bin/env python3
#
# random programs: writes jai procedures with nested loops, for_expansions, switches, defers, macros, pointers and every integer size, and runs them with run.jai (cpu and gpu have to agree).
# the same seed is always the same programs.
#
#    ./fuzz.py                       20 seeds of 40 programs
#    ./fuzz.py 1000 50               50 seeds, the first one is 1000
#    ./fuzz.py 1000 50 device=1
#
# the programs of a seed are in build/fuzz/<seed>/cases.jai, and what happened is in the log next to it.
#
import os, random, re, shutil, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

PROGRAMS = 40
R = random.Random()

IT=['s32','u32','s64','u64','s16','u16','s8','u8']
SRC={'s32':['data.i[%d]','data.n[%d]'],'u32':['data.u[%d]'],'s64':['data.l[%d]'],'u64':['cast(u64) data.u[%d]'],'s16':['data.w16[%d]'],'u16':['data.uw16[%d]'],'s8':['data.b8[%d]'],'u8':['data.ub8[%d]']}
signed=lambda t:t[0]=='s'
bits=lambda t:int(t[1:])
class G:
    def __init__(s): s.vars=[('mem[2].a','s32',False),('mem[data.i[1]].b','u8',False),('mem[1].c','bool',False),('data.pairs[data.u[2]].a','s32',False),('data.ints[4]','s32',False),('data.yes','bool',False),('data.ub8[3]','u8',False),('data.w16[data.i[2]]','s16',False),('data.ulbig','u64',False),('mem[3].e[1]','bool',False)]; s.n=0; s.depth=0; s.loops=[]; s.inmacro=False
    def new(s,p='v'): s.n+=1; return '%s%d'%(p,s.n)
    def lvals(s,t): return [v for v,vt,ro in s.vars if vt==t and not ro]
    def leaf(s,t):
        c=[v for v,vt,ro in s.vars if vt==t]
        if c and R.random()<.7: return R.choice(c)
        if R.random()<.5: return '(cast(%s) %d)'%(t,R.randint(0,100))
        return '(%s)'%(R.choice(SRC[t])%R.randint(0,7))
    def e(s,t,d):
        if t=='bool': return s.b(d)
        if t=='f32':
            if d<=0 or R.random()<.3:
                c=[v for v,vt,ro in s.vars if vt=='f32']
                return R.choice(c) if c and R.random()<.6 else 'data.f[%d]'%R.randint(0,7)
            return R.choice(['(%s + %s)','(%s - %s)','(%s * 0.5 + %s * 0.25)'])%(s.e('f32',d-1),s.e('f32',d-1))
        if d<=0 or R.random()<.2: return s.leaf(t)
        k=R.randint(0,11)
        if k<=2: return '(%s %s %s)'%(s.e(t,d-1),R.choice('+-*'),s.e(t,d-1))
        if k==3: return '(%s %s %s)'%(s.e(t,d-1),R.choice('&|^'),s.e(t,d-1))
        if k==4: return '(%s %s ((%s & 7) + 3))'%(s.e(t,d-1),R.choice('/%'),s.e(t,d-1))
        if k==5: return '(%s %s (%s & %d))'%(s.e(t,d-1),R.choice(['<<','>>','<<<','>>>']),s.e(t,d-1),bits(t)-1)
        if k==6:
            f=R.randint(0,5)
            if f==0: return '(ifx %s then %s)'%(s.b(d-1),s.e(t,d-1))
            if f==1: return '(ifx %s %s %s else %s)'%(s.subject(t,d-1),R.choice(['<','>','<=','>=','==','!=']),s.e(t,d-1),s.e(t,d-1))
            if f==2: return '(ifx %s%s else %s)'%(R.choice(['','!']),s.subject(t,d-1),s.e(t,d-1))
            return '(ifx %s then %s else %s)'%(s.b(d-1),s.e(t,d-1),s.e(t,d-1))
        if k==7 or k==8:
            f=R.choice(IT); return '(cast,no_check(%s) %s)'%(t,s.e(f,d-1))
        if k==9: return '(~%s)'%s.e(t,d-1)
        if k==10 and t=='s32': return R.choice(['HA(%s, %s)','HB(%s, %s)','HM(%s, %s)'])%(s.e(t,d-1),s.e(t,d-1))
        if k==11 and t=='s32': return 'HS(FS.{a = %s, b = %s, c = %s})'%(s.e('s32',d-1),s.e('u8',d-1),s.b(d-1))
        return s.leaf(t)
    # the condition of an ifx without then. the value of a call in it is its first argument, so that has to be of type t (HS takes a struct), and jai 0.3.003 crashes if it is a constant
    def subject(s,t,d):
        x=s.e(t,d)
        return s.leaf(t) if 'HS(' in x or re.search(r'H[ABM]\(\(cast\(\w+\) \d',x) else x
    def b(s,d):
        if d<=0: 
            c=[v for v,vt,ro in s.vars if vt=='bool']
            return R.choice(c) if c and R.random()<.5 else R.choice(['data.yes','data.no'])
        k=R.randint(0,5)
        if k<=2:
            t=R.choice(IT); return '(%s %s %s)'%(s.e(t,d-1),R.choice(['<','>','<=','>=','==','!=']),s.e(t,d-1))
        if k==3: return '(%s %s %s)'%(s.b(d-1),R.choice(['&&','||']),s.b(d-1))
        if k==4: return '(!%s)'%s.b(d-1)
        return '(cast(bool) %s)'%s.e(R.choice(IT),d-1)
    def out(s):
        t=R.choice(IT+['bool','f32'])
        if t=='f32': return 'OF(data, %s);'%s.e(t,2)
        if t=='bool': return 'O(data, ifx %s then 1 else 0);'%s.b(2)
        return 'O(data, cast,no_check(s64) %s);'%s.e(t,3)
    def block(s,ind,n):
        save=list(s.vars); r=[]
        for _ in range(n):
            r+=s.st(ind)
            if r and r[-1].strip() in('return;',) or r and r[-1].strip().startswith(('break','continue')): break
        s.vars=save; return r
    def st(s,ind):
        p='   '*ind; k=R.randint(0,18); s.depth+=1
        try:
            if s.depth>5 or k<=2: return [p+s.out()]
            if k<=4:
                t=R.choice(IT+['bool','f32']); v=s.new(); x=s.e(t,3); s.vars.append((v,t,False)); return [p+'%s: %s = %s;'%(v,t,x)]
            if k<=6:
                t=R.choice(IT+['bool']); l=s.lvals(t)
                if not l: return [p+s.out()]
                op=R.choice(['=','&&=','||='] if t=='bool' else ['=','+=','-=','*=','^=','|=','&=','<<<=','>>>='])
                return [p+'%s %s %s;'%(R.choice(l),op,s.e(t,3))]
            if k<=8:
                r=[p+'if %s {'%s.b(2)]+s.block(ind+1,R.randint(1,3))
                if R.random()<.5: r+=[p+'} else {']+s.block(ind+1,R.randint(1,3))
                return r+[p+'}']
            if k<=10:
                v=s.new('it'); s.loops.append(v); sv=list(s.vars); rng=R.choice(['0..%d'%R.randint(0,4),'data.u[%d]..data.u[%d]'%(R.randint(0,3),R.randint(0,6)),'data.i[%d]..data.i[%d]'%(R.randint(0,3),R.randint(0,6)),'data.b8[%d]..data.b8[%d]'%(R.randint(0,3),R.randint(2,7))])
                t='s64' if rng[0]=='0' else {'u':'u32','i':'s32','b':'s8'}[rng[5]]
                s.vars.append((v,t,True))
                r=[p+'for %s%s: %s {'%(R.choice(['','< ']),v,rng)]+s.block(ind+1,R.randint(1,4))+[p+'}']; s.loops.pop(); s.vars=sv; return r
            if k==11:
                v=s.new('w'); s.loops.append(None); r=[p+'%s: s32 = 0;'%v,p+'while %s < %d {'%(v,R.randint(1,4)),p+'   %s += 1;'%v]; sv=list(s.vars); s.vars.append((v,'s32',True)); r+=s.block(ind+1,R.randint(1,3))+[p+'}']; s.loops.pop(); s.vars=sv+[(v,'s32',True)]; return r
            if k==12 and s.loops:
                x=[l for l in s.loops if l]; g=(' '+R.choice(x)) if x and R.random()<.5 else ''
                return [p+'if %s %s%s;'%(s.b(2),R.choice(['break','continue']),g)]
            if k==13:
                sl,s.loops=s.loops,[]; b=s.out(); s.loops=sl
                return [p+'defer %s'%b]
            if k==14:
                t=R.choice(['s32','u8','u32']); r=[p+'if cast(s32) (%s & 3) == {'%s.e(t,2)]
                for c in R.sample([0,1,2,3],R.randint(1,3)):
                    r.append(p+'   case %d;'%c); r+=s.block(ind+2,R.randint(1,2))
                    if R.random()<.25 and not r[-1].strip().startswith(('break','continue','return')): r.append(p+'      #through;')
                r.append(p+'   case;'); r+=s.block(ind+2,1); return r+[p+'}']
            if k==15:
                a=s.new('a'); t=R.choice(IT); r=[p+'%s: [4] %s;'%(a,t)]
                for i in range(R.randint(1,3)): r.append(p+'%s[%s & 3] = %s;'%(a,s.e('s32',1),s.e(t,2)))
                s.vars.append((a+'[2]',t,False)); s.vars.append((a+'[data.i[1]]',t,False))
                r.append(p+'for %s O(data, cast,no_check(s64) it);'%a); return r
            if k==16:
                a=s.new('rec'); r=[p+'%s := FS.{a = %s, b = %s, c = %s};'%(a,s.e('s32',2),s.e('u8',2),s.b(1))]
                s.vars+= [(a+'.a','s32',False),(a+'.b','u8',False),(a+'.c','bool',False)]; return r
            if k==17 and R.random()<.5:
                c=R.randint(0,4)
                if c==0: return [p+'HP(*mem[%d].a, %s);'%(R.randint(0,3),s.e('s32',2))]
                if c==1: return [p+'mem[%d] = %s;'%(R.randint(0,3),R.choice(['mem[data.i[%d]]'%R.randint(0,3),'FS.{a = %s, c = %s}'%(s.e('s32',1),s.b(1))]))]
                if c==2: return [p+'for * mem[%d].e { it.* = %s; if %s break; }'%(R.randint(0,3),s.b(1),s.b(1))]
                if c==3: 
                    q=s.new('q'); s.vars+=[(q+'.a','s32',False),(q+'.b','u8',False),(q+'.c','bool',False)]; return [p+'%s := mem + %d;'%(q,R.randint(0,3)),p+'O(data, %s.a);'%q]
                if c==4: return [p+'{ using mem[%d]; a = %s; c = !c; O(data, a + cast(s32) b); }'%(R.randint(0,3),s.e('s32',2))]
            if k==18:
                # a loop with a for_expansion, see FOR_EXPANSIONS
                v=s.new('it'); m,x=R.choice([('','g'),(':FEPlain ','g'),(':FESwap ','g'),(':FEScope ','g'),(':FEScopePlain ','g'),('','o'),(':FOPlain ','o'),(':FOScope ','o')])
                s.loops.append(v); sv=list(s.vars); s.vars.append((v,'s32',True))
                r=[p+'for %s%s: f%s {'%(m,v,x)]+s.block(ind+1,R.randint(1,4))+[p+'}']; s.loops.pop(); s.vars=sv; return r
            if k==17 and s.depth>2 and R.random()<.3: return [p+'if %s return;'%s.b(1)]
            return [p+'HX(%s);'%s.e('s32',2)]
        finally: s.depth-=1


# for_expansions that replace break and continue (FEPlain and FEScopePlain dont). the ones of FO loop over an FE, so the replacements are replaced too.
# FESwap is the old way (backticks, deprecated in jai), the others the new one (scopes).
FOR_EXPANSIONS = '''FE :: struct { n: s32; a: [3] s32; data: *TestData; }
FO :: struct { g: FE; }
for_expansion :: (g: FE, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand { for y: 0..g.n { defer O(g.data, 41); for x: 0..1 { it := cast(s32) (y * 10 + x); it_index := x; #scope_bind(iterators)(it, it_index); defer O(g.data, 42); #insert,scope(body_scope) (break=break y, continue=continue y) body; O(g.data, 43); } O(g.data, 44); } }
FEPlain :: (g: FE, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand { for it, it_index: g.a { #scope_bind(iterators)(it, it_index); for x: 0..1 { #insert,scope(body_scope) body; O(g.data, 45); } O(g.data, 46); } }
FESwap :: (g: FE, body: Code, flags: For_Flags) #expand { for y: 0..g.n { for x: 0..1 { `it := cast(s32) (y * 10 + x); `it_index := x; #insert (break={ continue; }, continue=break) body; O(g.data, 47); } O(g.data, 48); } }
FEScope :: (g: FE, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand { for y: 0..g.n { for x: 0..1 { it := cast(s32) (y * 10 + x); it_index := x; #scope_bind(iterators)(it, it_index); #insert,scope(body_scope) (break=break y, continue={}) body; O(g.data, 49); } O(g.data, 50); } }
FEScopePlain :: (g: FE, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand { y := 0; while go := y <= g.n { y += 1; for x: 0..1 { it := cast(s32) (y * 10 + x); it_index := x; #scope_bind(iterators)(it, it_index); #insert,scope(body_scope) (continue=continue go) body; O(g.data, 51); } O(g.data, 52); } }
for_expansion :: (o: FO, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand { for t: 0..1 { for q: o.g { it := cast(s32) t * 100 + q; it_index := 0; #scope_bind(iterators)(it, it_index); #insert,scope(body_scope) (break=break q, continue=break t) body; O(o.g.data, 53); } O(o.g.data, 54); } }
FOPlain :: (o: FO, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand { for t: 0..1 { for :FESwap q: o.g { it := cast(s32) t * 100 + q; it_index := 0; #scope_bind(iterators)(it, it_index); if q == 1 continue; #insert,scope(body_scope) body; O(o.g.data, 55); } O(o.g.data, 56); } }
FOScope :: (o: FO, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand { for t: 0..1 { for :FEScope q: o.g { it := cast(s32) t * 100 + q; it_index := 0; #scope_bind(iterators)(it, it_index); for z: 0..1 { #insert,scope(body_scope) (break=break q, continue=continue t) body; } O(o.g.data, 57); } O(o.g.data, 58); } }
'''

def generate(seed):
    R.seed(seed); N = PROGRAMS; lines = []; w = lines.append
    w('''FS :: struct { a: s32; b: u8; c: bool; e: [3] bool; }
HP :: (p: *s32, v: s32) { p.* = v - p.*; }
O :: (data: *TestData, x: s64) { if data.count < 250 { data.out[data.count] = x; data.count += 1; } }
OF :: (data: *TestData, x: f32) { if data.fcount < 120 { data.fout[data.fcount] = x; data.fcount += 1; } }
HA :: (a: s32, b: s32) -> s32 { if a > b return a - b; for 0..2 { if b == it return 7; } return a ^ b; }
HB :: inline (a: s32, b: s32) -> s32 { x := a; while x > b { x = x / 2; if x < 3 break; } return x; }
HM :: (a: s32, b: s32) -> s32 #expand { if a > 5 return b; x := a; for 0..1 { x += b; if x > 100 return 3; } return x; }
HS :: (s: FS) -> s32 { return ifx s.c then s.a else cast(s32) s.b; }
HX :: (a: s32, caller := #scope_caller) #expand { defer O(caller.data, a); if a < 0 return; O(caller.data, 1000); defer O(caller.data, 2000); if a & 1 return; O(caller.data, 3000); }
''' + FOR_EXPANSIONS)
    for i in range(N):
        g=G(); w('Z%d_%d :: (data: *TestData) {\n   mem := cast(*FS) data.memory;\n   fg: FE; fg.n = data.i[1]; fg.a[1] = data.n[2]; fg.data = data; fo: FO; fo.g = fg;'%(seed,i)); w('\n'.join(g.block(1,R.randint(5,12)))); w('} @gputest\n')
    return '\n'.join(lines) + '\n'

def run(seed):
    folder = 'build/fuzz/%d' % seed
    try: r = subprocess.run(['jai', 'run.jai', '-', device, 'no_errors'], cwd=folder, capture_output=True, timeout=300); text = (r.stdout + r.stderr).decode(errors='replace'); ok = r.returncode == 0 and '%d cases, 0 failed' % PROGRAMS in text
    except subprocess.TimeoutExpired: text = 'timeout'; ok = False
    open(folder + '/log', 'w').write(text)
    return seed, ok, [l for l in text.split('\n') if l.startswith('FAIL') or 'Assertion failed' in l or 'Error:' in l or 'Exception' in l or l == 'timeout'][:3]

os.chdir(os.path.dirname(os.path.abspath(__file__)))
numbers = [int(a) for a in sys.argv[1:] if a.isdigit()]
device = next((a for a in sys.argv[1:] if a.startswith('device=')), 'device=0')
first = numbers[0] if numbers else 1
seeds = range(first, first + (numbers[1] if len(numbers) > 1 else 20))
for seed in seeds:
    folder = 'build/fuzz/%d' % seed
    shutil.rmtree(folder, ignore_errors=True); os.makedirs(folder)
    for f in ('run.jai', 'main.jai', 'gpu.jai', 'data.jai'): shutil.copy(f, folder)
    open(folder + '/cases.jai', 'w').write(generate(seed))

failed = 0
with ThreadPoolExecutor(6) as pool:
    for seed, ok, lines in pool.map(run, seeds):
        if ok: continue
        failed += 1
        print('FAIL seed %d (tests/build/fuzz/%d)' % (seed, seed)); print('\n'.join('   ' + l[:240] for l in lines))
print('%d programs, %d of %d seeds failed' % (len(seeds) * PROGRAMS, failed, len(seeds)))
sys.exit(1 if failed else 0)
