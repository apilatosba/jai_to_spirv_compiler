// for_expansion

#scope_file

PIT :: struct { n: s32; }
for_expansion :: (p: PIT, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand { for i: 0..p.n - 1 { it := i * 2; it_index := i; #scope_bind(iterators)(it, it_index); #insert,scope(body_scope) body; } }
MCL :: (x: s32, caller := #scope_caller) #expand { Out(caller.data, x); for 0..1 { if it == 1 break; Out(caller.data, it); } }

#scope_export

ForExpansion_Q11 :: (data: *TestData) {
   p: PIT;
   p.n = 4;
   for p {
      if it == 2 continue;
      if it_index == 3 break;
      Out(data, it);
   }
   for v: p Out(data, v);
} @gputest

ForExpansion_Q20 :: (data: *TestData) {
   p := data;
   q := p.self;
   Out(data, ifx q == null then 1 else 0);
} @gputest

ForExpansion_Q21 :: (data: *TestData) {
   using data.pairs[2];
   Out(data, a);
   f := cast(f64) data.ulbig;
   OutD(data, f);
   OutF(data, cast(f32) data.ulbig);
   OutF(data, cast(f32) data.big);
} @gputest

ForExpansion_Q22 :: (data: *TestData) {
   x := data.i[1];
   Out(data, min(x, 5));
   Out(data, max(x, 5));
   OutF(data, abs(data.f[4]));
} @gputest

ForExpansion_Q23 :: (data: *TestData) {
   p: PIT;
   p.n = data.i[3];
   for * p Out(data, 1);
} @gputest

ForExpansion_Q24 :: (data: *TestData) {
   p: PIT;
   p.n = data.i[3];
   for < p Out(data, it);
} @gputest

ForExpansion_Q25 :: (data: *TestData) {
   p: PIT;
   p.n = data.i[3];
   for p {
      MCL(it);
      defer Out(data, 50);
      if it == 2 return;
   }
   Out(data, 99);
} @gputest

#scope_file

// #insert (break=..., continue=..., remove=...), see FindLoopControlTarget
// the body never removes anything here: a remove in it is generated as what replaces it, for example as continue y
LGrid :: struct { n: s32; data: *TestData; }
for_expansion :: (g: LGrid, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
   for y: 0..g.n - 1 {
      defer Out(g.data, 200 + y);
      for x: 0..2 {
         defer Out(g.data, 300 + x);
         it := cast(s32) (y * 10 + x); it_index := x; #scope_bind(iterators)(it, it_index);
         #insert,scope(body_scope) (break=break y, continue={ continue x; }, remove=continue y) body;
         Out(g.data, 400 + x);
      }
      Out(g.data, 500 + y);
   }
   Out(g.data, 600);
}
LSwap :: (g: LGrid, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
   for y: 0..g.n - 1 { for x: 0..2 { it := cast(s32) (y * 10 + x); it_index := x; #scope_bind(iterators)(it, it_index); #insert,scope(body_scope) (break=continue, continue=break, remove={}) body; Out(g.data, 400 + x); } Out(g.data, 500 + y); }
}
LPlain :: (g: LGrid, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
   for y: 0..g.n - 1 { for x: 0..2 { it := cast(s32) (y * 10 + x); it_index := x; #scope_bind(iterators)(it, it_index); #insert,scope(body_scope) body; Out(g.data, 400 + x); } Out(g.data, 500 + y); }
}
// continue isnt supported (it is replaced by code), it is only an error if the body has one
LUnused :: (g: LGrid, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
   for y: 0..g.n - 1 { for x: 0..2 { it := cast(s32) (y * 10 + x); it_index := x; #scope_bind(iterators)(it, it_index); #insert,scope(body_scope) (break=break y, remove=#assert(false), continue={ zz := 4; Out(g.data, zz); }) body; Out(g.data, 400 + x); } }
}
LOuter :: struct { g: LGrid; }
for_expansion :: (o: LOuter, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
   for t: 0..1 {
      for q: o.g { it := cast(s32) t * 100 + q; it_index := 0; #scope_bind(iterators)(it, it_index); #insert,scope(body_scope) (break=break q, continue=break t, remove=continue q) body; }
      Out(o.g.data, 700 + t);
   }
}
LOuterPlain :: (o: LOuter, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
   for t: 0..1 { for q: o.g { it := cast(s32) t * 100 + q; it_index := 0; #scope_bind(iterators)(it, it_index); #insert,scope(body_scope) body; } Out(o.g.data, 700 + t); }
}
LShadow :: (g: LGrid, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
   for y: 0..1 { for q: 0..1 { for y: 0..1 { it := cast(s32) y; it_index := 0; #scope_bind(iterators)(it, it_index); #insert,scope(body_scope) (break=break y) body; } Out(g.data, 400 + q); } }
}
LWhile :: (g: LGrid, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
   t := 0;
   while go := t < 3 { t += 1; for x: 0..2 { it := cast(s32) (t * 10 + x); it_index := 0; #scope_bind(iterators)(it, it_index); #insert,scope(body_scope) (break=break go, continue=continue go) body; } }
}
LTwo :: (g: LGrid, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
   for y: 0..2 { it := cast(s32) y; it_index := 0; #scope_bind(iterators)(it, it_index); for z: 0..1 { #insert,scope(body_scope) (break=break y) body; } for w: 0..1 { #insert,scope(body_scope) (break=continue y) body; } Out(g.data, 400 + y); }
}
LScope :: (g: LGrid, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand {
   for y: 0..g.n - 1 { for x: 0..2 { it := cast(s32) (y * 10 + x); it_index := x; #scope_bind(iterators)(it, it_index); #insert,scope(body_scope) (break=break y, remove=continue) body; } Out(g.data, 500 + y); }
}
LMacro :: (x: s32, caller := #scope_caller) #expand { if x == 1 break; Out(caller.data, 800); }
// the old way (without scopes, deprecated in jai). a return in the body is from the procedure, not from the macro the loop is in (see GetInsertReturnDepth)
LOld :: (g: LGrid, body: Code, flags: For_Flags) #expand {
   for y: 0..g.n - 1 { for x: 0..2 { `it := cast(s32) (y * 10 + x); `it_index := x; #insert (break=break y, remove=continue) body; Out(g.data, 400 + x); } Out(g.data, 500 + y); }
}
LReturnOld :: (g: LGrid) #expand { for :LOld g { Out(g.data, it); if it == 11 return; } Out(g.data, 850); }
LReturnNew :: (g: LGrid) #expand { for :LScope g { Out(g.data, it); if it == 11 return; } Out(g.data, 851); }
LReturnNew2 :: (g: LGrid) #expand { for :LScope p: g { for :LScope q: g { Out(g.data, q); if q == 11 return; } } Out(g.data, 852); }
LCount :: (data: *TestData, n: s32) -> s32 {
   g: LGrid; g.n = n; g.data = data; count: s32;
   for g { count += 1; if it == 11 break; if it == 2 return count; }
   return 100 + count;
}
// these are only possible in the old way: a name with a backtick, and a name that isnt a loop (jai gives an error for it in the new way)
LTick :: (g: LGrid, body: Code, flags: For_Flags) #expand { for y: 0..2 { `it := y; `it_index := y; #insert (break=break `o) body; } }
LName :: (g: LGrid, body: Code, flags: For_Flags) #expand { for g.n..g.n + 2 { for z: 0..1 { `it := cast(s32) z; `it_index := z; #insert (break=break it) body; } } }
LG :: (data: *TestData) -> LGrid { g: LGrid; g.n = data.i[3]; g.data = data; return g; }
MIT :: struct { a: [4] s32; data: *TestData; }
for_expansion :: (m: MIT, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand { for it, it_index: m.a { #scope_bind(iterators)(it, it_index); for z: 0..2 { #insert,scope(body_scope) body; Out(m.data, 50 + z); } } }
MSM :: struct { data: *TestData; }
for_expansion :: (m: MSM, body: Code, flags: For_Flags, iterators: Scope, body_scope: Scope) #expand { for y: 0..1 { it := y; it_index := y; #scope_bind(iterators)(it, it_index); for z: 0..2 { #insert,scope(body_scope) body; Out(m.data, 50 + z); } } }

#scope_export

ForExpansion_Basic :: (data: *TestData) { g := LG(data); for g { defer Out(data, 900); Out(data, it); if it == 11 break; if it == 1 continue; Out(data, 901); } } @gputest
ForExpansion_Remove :: (data: *TestData) { g := LG(data); for g { defer Out(data, 900); Out(data, it); if it == 11 remove it; Out(data, 901); } } @gputest
ForExpansion_Swap :: (data: *TestData) { g := LG(data); for :LSwap g { Out(data, it); if it == 0 break; if it == 11 continue; if it == 20 remove it; Out(data, 901); } } @gputest
ForExpansion_Named :: (data: *TestData) { g := LG(data); for q: g { defer Out(data, 900); Out(data, q); for j: 0..2 { defer Out(data, 902); if j == 1 && q == 1 continue q; if q == 2 && j == 1 remove q; if q == 11 break q; if j == 1 break; Out(data, 903); } } } @gputest
ForExpansion_NamedPlain :: (data: *TestData) { g := LG(data); for :LPlain q: g { Out(data, q); for j: 0..2 { if q == 1 break q; if j == 1 && q == 10 continue q; if j == 1 break; } } } @gputest
ForExpansion_Unused :: (data: *TestData) { g := LG(data); for :LUnused g { Out(data, it); for 0..1 { if it == 1 continue; } if it == 11 break; } } @gputest
ForExpansion_Nested :: (data: *TestData) { o: LOuter; o.g = LG(data); for o { if it == 1 break; if it == 101 remove it; if it == 110 continue; } } @gputest
ForExpansion_NestedNamed :: (data: *TestData) { o: LOuter; o.g = LG(data); for p: o { for 0..1 { if p == 1 break p; if p == 101 remove p; if p == 110 continue p; } } } @gputest
ForExpansion_NestedPlain :: (data: *TestData) { o: LOuter; o.g = LG(data); for :LOuterPlain p: o { if p == 1 break; if p == 100 continue; for 0..1 { if p == 110 break p; } } } @gputest
ForExpansion_BodyInBody :: (data: *TestData) { g := LG(data); for p: g { if p == 2 continue; for q: g { if q == 1 break; if p == 11 break p; } if p == 12 break; } } @gputest
ForExpansion_BodyInBodyNamed :: (data: *TestData) { g := LG(data); for p: g { for q: g { for 0..1 { if q == 1 break q; if p == 1 && it == 1 break p; } } } } @gputest
ForExpansion_BodyInBodyReturn :: (data: *TestData) { g := LG(data); for p: g { for q: g { if p == 1 return; if q == 1 break; } } Out(data, 999); } @gputest
ForExpansion_NestedReturn :: (data: *TestData) { o: LOuter; o.g = LG(data); for o { if it == 1 return; } Out(data, 999); } @gputest
ForExpansion_OuterLoop :: (data: *TestData) { g := LG(data); for y: 0..2 { Out(data, y); for g { if it == 1 break; if it == 0 && y == 1 break y; if y == 0 && it == 0 continue y; } Out(data, 998); } } @gputest
ForExpansion_Shadow :: (data: *TestData) { g := LG(data); for :LShadow g { Out(data, it); if it == 0 break; } } @gputest
ForExpansion_While :: (data: *TestData) { g := LG(data); n := 0; for :LWhile g { n += 1; Out(data, n); if n == 7 break; if n % 2 == 0 continue; } } @gputest
ForExpansion_Two :: (data: *TestData) { g := LG(data); n: s32 = 0; for :LTwo q: g { n += 1; Out(data, q); Out(data, n); for 0..1 if n == 4 break q; if n == 6 break; } } @gputest
ForExpansion_Scope :: (data: *TestData) { g := LG(data); for :LScope g { Out(data, it); if it == 0 remove it; if it == 11 break; Out(data, 901); } for :LScope q: g { Out(data, q); for 0..1 if q == 11 break q; } } @gputest
ForExpansion_Macro :: (data: *TestData) { g := LG(data); for g { LMacro(it); Out(data, it); } } @gputest
ForExpansion_Defer :: (data: *TestData) { g := LG(data); for i: 0..1 { defer { for :LPlain q: g { for 0..1 { if q == 1 break q; } } } if i == 0 continue; Out(data, i); } } @gputest
ForExpansion_Return :: (data: *TestData) { g := LG(data); Out(data, LCount(data, data.i[1])); Out(data, LCount(data, data.i[2])); LReturnNew(g); Out(data, 990); LReturnNew2(g); Out(data, 991); } @gputest
ForExpansion_Old :: (data: *TestData) { g := LG(data); for :LOld q: g { Out(data, q); if q == 0 remove q; for 0..1 if q == 11 break q; } } @gputest
ForExpansion_ReturnOld :: (data: *TestData) { g := LG(data); LReturnOld(g); Out(data, 990); } @gputest
ForExpansion_ReturnInBody :: (data: *TestData) { g := LG(data); for :LScope p: g { if p == 2 break; LReturnNew(g); Out(data, 992); } Out(data, 993); } @gputest
ForExpansion_ReturnInBodyOld :: (data: *TestData) { g := LG(data); for :LOld p: g { LReturnOld(g); Out(data, 992); } Out(data, 993); } @gputest
ForExpansion_ReturnTwoNew :: (data: *TestData) { g := LG(data); for :LScope p: g { for :LScope q: g { Out(data, q); if q == 1 && p == 1 return; } } Out(data, 993); } @gputest
ForExpansion_Procedure :: (data: *TestData) { g := LG(data); for g { x := LCount(data, it); Out(data, x); if x > 2 break; } } @gputest
ForExpansion_Tick :: (data: *TestData) { g := LG(data); for o: 0..1 { for :LTick g { if it == 1 break; } } } @compileerror @"names a loop outside of the macro is not supported"
ForExpansion_Name :: (data: *TestData) { g := LG(data); for :LName g { Out(data, it); if it == 1 break; } } @compileerror @"the name of a variable of the macro"
ForExpansion_Code :: (data: *TestData) { g := LG(data); for :LUnused g { if it == 1 continue; } } @compileerror @"this CONTINUE is replaced by code"
ForExpansion_Named1 :: (data: *TestData) { m: MIT; m.data = data; for 0..3 m.a[it] = data.i[it]; for q: m { Out(data, q); for 0..1 { if q == 1 break q; } } } @gputest
ForExpansion_Named2 :: (data: *TestData) { m: MSM; m.data = data; for q: m { Out(data, q); for 0..1 { if q == 1 break q; } } } @gputest
ForExpansion_RemoveNotReplaced :: (data: *TestData) { v: [] s32; v.data = data.ints; v.count = 4; for v { if it == 101 remove it; } } @compileerror @"remove is not supported"
