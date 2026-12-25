// arrays and range bounds reached through a Scope

#scope_file

sw3: s32; @workgroup
sw4: [4] s32; @workgroup
SM :: (v: [] s32) -> s32 #expand { r: s32; for v r += it; return r; }
SP5 :: struct { aa: s32; bb: [4] s32; p: *TestPair; }
SWP :: (x: *s32) { x.* += 1; }
C30M :: (caller := #scope_caller) #expand { Out(caller.data, SM(caller.arr)); for caller.i..caller.n { caller.n = 3; caller.i = 9; Out(caller.data, it); } }
C5M :: (caller := #scope_caller) #expand { using caller.s; aa = 5; bb[1] = 6; q := caller.data.pairs; q2 := caller.s.aa; Out(caller.data, q2); for 0..aa { aa = 2; Out(caller.data, it); } for 0..caller.s.aa { caller.s.aa = 1; Out(caller.data, it); } }

C33M :: (caller := #scope_caller) #expand { SWP(*sw3); Out(caller.data, sw3); Out(caller.data, SM(sw4)); }

C34M :: (n: s32, caller := #scope_caller) #expand { for 0..n { caller.k += 1; if caller.k > 20 break; Out(caller.data, it); } m := n; for 0..m { m = 1; Out(caller.data, it); } }

#scope_export

ScopesArraysRanges_C31 :: (data: *TestData) {
   arr: [4] s32;
   arr[data.i[1]] = 5;
   i := data.i[0];
   n := data.i[5];
   C30M();
   Out(data, n);
} @gputest

ScopesArraysRanges_C32 :: (data: *TestData) {
   s: SP5;
   C5M();
   Out(data, s.aa);
   Out(data, s.bb[1]);
} @gputest

ScopesArraysRanges_C33 :: (data: *TestData) {
   sw3 = data.i[3];
   for 0..3 sw4[it] = cast(s32) it;
   C33M();
} @gputest

ScopesArraysRanges_C34 :: (data: *TestData) {
   k: s32;
   C34M(k + 2);
   C34M(k);
   Out(data, k);
} @gputest
