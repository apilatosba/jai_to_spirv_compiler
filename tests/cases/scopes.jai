// names reached through a Scope (caller.x)

#scope_file

sw: s32; @workgroup
SP :: struct { a: s32; b: [4] s32; p: *TestPair; in: struct { z: s32; }; }
SPF :: (x: *s32) -> s32 { x.* += 1; return x.*; }
SAF :: (v: [] s32) -> s32 { r: s32; for v r += it; return r; }
SAFF :: (v: [4] s32) -> s32 { r: s32; for v r += it; return r; }
C1M :: (caller := #scope_caller) #expand { caller.x += 1; caller.x = caller.x * 2; Out(caller.data, caller.x); caller.s.a = 4; caller.s.b[caller.x & 3] = 7; caller.s.in.z = caller.s.a; }
C2M :: (caller := #scope_caller) #expand { Out(caller.data, SPF(*caller.x)); Out(caller.data, SPF(*caller.s.a)); Out(caller.data, SPF(*caller.s.b[2])); }
C3M :: (caller := #scope_caller) #expand { for 0..caller.n { if it == 1 caller.n = 2; Out(caller.data, it); } for < caller.n..5 { if it == 4 caller.n = 4; Out(caller.data, it); } }
C4M :: (caller := #scope_caller) #expand { for caller.arr { caller.arr[3] = 9; Out(caller.data, it); } for * caller.arr it.* += 1; for < caller.arr Out(caller.data, it); Out(caller.data, SAFF(caller.arr)); }
C5M :: (caller := #scope_caller) #expand { using caller.s; a = 5; b[1] = 6; q := caller.data.pairs; using q; b_ := caller.s.a; Out(caller.data, b_); }
C6M :: (caller := #scope_caller) #expand { using caller.pp; a = 70; caller.pp = caller.data.pairs + 2; a = 71; }
C7M :: (caller := #scope_caller) #expand { if caller.K == 3 Out(caller.data, 1); t: [caller.K] s32; Out(caller.data, t.count); if caller.x == { case caller.K; Out(caller.data, 2); case; Out(caller.data, 3); } }
C8M :: (caller := #scope_caller) #expand { caller.x, caller.y = caller.y, caller.x; z := 6; Out(caller.data, caller.x); Out(caller.data, caller.y); Out(caller.data, z); }
C9M :: (caller := #scope_caller) #expand { caller.v.y += caller.v.x; caller.v *= 2; caller.b = !caller.b; Out(caller.data, ifx caller.b then caller.x else 9); while caller.x < 5 { caller.x += 1; } caller.x <<= 1; Out(caller.data, -caller.x); Out(caller.data, caller.F(3)); }
C10M :: (caller := #scope_caller) #expand { inner :: (c2 := #scope_caller, c1: Scope) #expand { c1.x += 5; c2.k = c1.x; } k: s32; inner(c1 = caller); Out(caller.data, k); }
C11M :: (code: Code, caller := #scope_caller) #expand { x := 100; #insert code; #insert,scope(caller) "x += 3;"; Out(caller.data, x); Out(caller.data, caller.x); }

#scope_export

Scopes_C1 :: (data: *TestData) {
   x := data.i[3];
   s: SP;
   C1M();
   Out(data, x);
   Out(data, s.b[0]);
   Out(data, s.in.z);
} @gputest

Scopes_C3 :: (data: *TestData) {
   n := data.i[4];
   C3M();
   Out(data, n);
} @gputest

Scopes_C4 :: (data: *TestData) {
   arr: [4] s32;
   C4M();
   Out(data, arr[3]);
} @gputest

Scopes_C6 :: (data: *TestData) {
   pp := data.pairs + 1;
   C6M();
   Out(data, data.pairs[1].a);
   Out(data, data.pairs[2].a);
} @gputest

Scopes_C7 :: (data: *TestData) {
   K : s32 : 3;
   x := data.i[3];
   C7M();
} @gputest

Scopes_C8 :: (data: *TestData) {
   x := data.i[3];
   y := data.i[4];
   C8M();
   Out(data, x);
} @gputest

Scopes_C9 :: (data: *TestData) {
   F :: (q: s32) -> s32 {
      return q * 7;
   }
   v := f32x2.{1,2};
   b := data.yes;
   x := data.i[3];
   C9M();
   OutF(data, v.y);
   Out(data, b);
   Out(data, x);
} @gputest

Scopes_C10 :: (data: *TestData) {
   x := data.i[3];
   C10M();
   Out(data, x);
} @gputest

Scopes_C11 :: (data: *TestData) {
   x := data.i[3];
   C11M(#code { x += 10; Out(data, x); });
   Out(data, x);
} @gputest
