// pointer casts, default values of members, #as members and using filters

#scope_file

BInner :: struct { a: s32 = 7; b: f32 = 2.5; }
BUsing :: struct { using inner: BInner = .{ a = 9 }; c: s32 = 3; }

BMulti :: struct { a, b: s32 = 5; c: s32; }

BIf :: struct { #if true { a: s32 = 5; } c: s32 = 2; }

BIns :: struct { #insert "a: s32 = 5;"; c: s32 = 2; }

BOver :: struct { using inner: BInner; a = 11; }

BOver2 :: struct { #as using inner: BInner; inner.a = 12; c := 4.5; }

BPoly :: struct (T: Type, N: s32) { a: T = 5; b: [N] T; c: s32 = N; }

BNest :: struct { a: struct { x: s32 = 4; y: s32 = 8; } b: s32 = 1; }

BNest2 :: struct { struct { x: s32 = 4; y: s32 = 8; } b: s32 = 1; }

BArr :: struct { a: [3] BInner; b: s32 = 1; c: [3] s32 = .[1,2,3]; }

BUni :: struct { union { a: s32 = 3; b: f32; } c: s32 = 2; }

BVec :: struct { v: f32x3 = .{1,2,3}; m := 4; w: Vector3 = .{4,5,6}; e: enum { A; B; C; } = .C; }

BMix :: struct { #if false { a: s32 = 5; } else { z: s32 = 9; } #insert -> string { return "q: s32 = 77;"; } }

BPolyIn :: struct (T: Type) { using i: BInner; x: T; a = 3; }

BNested2 :: struct { in: BOver; k: BOver = .{ a = 1 }; }

BNo :: struct { a: s32 = ---; b: s32 = 4; }

CBase :: struct { a: s32; b: s32; }
CDer :: struct { pre: s32; #as using base: CBase; post: s32; }
CF :: (p: *CBase) -> s32 { return p.a * 10 + p.b; }
CV :: (p: CBase) -> s32 { return p.a * 10 + p.b; }

CDerP :: struct { pre: s32; #as using base: *CBase; }

CH :: struct { v: s32; #as h: s32; }
CS :: (x: s32) -> s32 { return x + 1; }

DN :: (data: *TestData) -> s32 { data.i[0] += 1; return ifx data.i[0] < 4 then data.i[0] else 0; }

EA :: struct { x: s32 = 1; y: s32 = 2; }
EB :: struct { x: s32 = 3; y: s32 = 4; }

EC :: struct { using,except(x) a: EA; using,except(y) b: EB; }

ED :: struct { using,only(y) a: EA; x: s32 = 88; }

EMap :: (names: [] string) { #import "Basic"; for * names it.* = tprint("a_%", it.*); }

PAL :: struct { k: s32; p: [2] *TestPair; }
PAL_NULLS :: (*TestPair).[null, null];
PAL_NULL :: cast(*TestPair) null;
PALSum :: (p: [2] *TestPair) -> s32 { return p[0].a + p[1].a; }
PALGive :: (data: *TestData) -> [2] *TestPair { return .[data.pairs, data.pairs + 2]; }

#scope_export

PointersDefaultsUsing_A1 :: (data: *TestData) {
   Out(data, cast(u64) *data.ulbig != 0xFFFF_FFFF_FFFF_FFFF);
} @compileerror @"a cast of a pointer to u64 is not supported, a pointer can only be cast to "

PointersDefaultsUsing_A2 :: (data: *TestData) {
   x := cast(bool) *data.no;
   Out(data, x);
} @gputest

PointersDefaultsUsing_A3 :: (data: *TestData) {
   p := *data.l[0];
   Out(data, cast(s64) p == data.l[0]);
} @compileerror @"a cast of a pointer to s64 is not supported, a pointer can only be cast to "

PointersDefaultsUsing_A4 :: (data: *TestData) {
   Out(data, cast(s64) *data.l[0] == data.l[0]);
} @compileerror @"a cast of a pointer to s64 is not supported, a pointer can only be cast to "

PointersDefaultsUsing_A5 :: (data: *TestData) {
   x := data.no;
   Out(data, cast(bool) *x);
} @compileerror @"taking the address of something in Function storage class is not allowed in"

PointersDefaultsUsing_B1 :: (data: *TestData) {
   x: BUsing;
   Out(data, x.a);
   Out(data, x.c);
   OutF(data, x.b);
} @gputest

PointersDefaultsUsing_B2 :: (data: *TestData) {
   x: BMulti;
   Out(data, x.a);
   Out(data, x.b);
   Out(data, x.c);
} @gputest

PointersDefaultsUsing_B3 :: (data: *TestData) {
   x: BIf;
   Out(data, x.a);
   Out(data, x.c);
} @gputest

PointersDefaultsUsing_B4 :: (data: *TestData) {
   x: BIns;
   Out(data, x.a);
   Out(data, x.c);
} @gputest

PointersDefaultsUsing_B5 :: (data: *TestData) {
   x: BOver;
   Out(data, x.a);
   OutF(data, x.b);
} @compileerror @"BOver changes the default value of a member of its member inner, this is no"

PointersDefaultsUsing_B6 :: (data: *TestData) {
   x: BOver2;
   Out(data, x.a);
   OutF(data, x.b);
   OutF(data, x.c);
} @compileerror @"BOver2 changes the default value of a member of its member inner, this is n"

PointersDefaultsUsing_B7 :: (data: *TestData) {
   x: BPoly(s32, 3);
   Out(data, x.a);
   Out(data, x.c);
   Out(data, x.b[1]);
} @gputest

PointersDefaultsUsing_B8 :: (data: *TestData) {
   L :: struct {
      a: s32 = 6;
      b: s32;
   }
   x: L;
   Out(data, x.a);
   Out(data, x.b);
} @gputest

PointersDefaultsUsing_B9 :: (data: *TestData) {
   x: BNest;
   Out(data, x.a.x);
   Out(data, x.a.y);
   Out(data, x.b);
} @gputest

PointersDefaultsUsing_B10 :: (data: *TestData) {
   x: BNest2;
   Out(data, x.x);
   Out(data, x.y);
   Out(data, x.b);
} @gputest

PointersDefaultsUsing_B11 :: (data: *TestData) {
   x: BArr;
   for x.a Out(data, it.a);
   for x.c Out(data, it);
} @gputest

PointersDefaultsUsing_B12 :: (data: *TestData) {
   x: BUsing = .{ c = 1 };
   Out(data, x.a);
   Out(data, x.c);
} @gputest

PointersDefaultsUsing_B13 :: (data: *TestData) {
   x: BOver = .{ b = 1 };
   Out(data, x.a);
   OutF(data, x.b);
} @compileerror @"struct BOver has no member named b"

PointersDefaultsUsing_B14 :: (data: *TestData) {
   x: [2] BOver;
   Out(data, x[1].a);
   OutF(data, x[1].b);
} @compileerror @"BOver changes the default value of a member of its member inner, this is no"

PointersDefaultsUsing_B15 :: (data: *TestData) {
   x: BUni;
   Out(data, x.a);
   Out(data, x.c);
} @compileerror @"union  has no tag but its members have default values, jai doesnt define wh"

PointersDefaultsUsing_B16 :: (data: *TestData) {
   x: BVec;
   OutF(data, x.v.y);
   Out(data, x.m);
   OutF(data, x.w.z);
   Out(data, cast(s32) x.e);
} @compileerror @"Vector3.xy is an #overlay of another member, the members of a spirv struct "

PointersDefaultsUsing_B17 :: (data: *TestData) {
   x: BMix;
   Out(data, x.z);
   Out(data, x.q);
} @gputest

PointersDefaultsUsing_B18 :: (data: *TestData) {
   x: BPolyIn(f32);
   Out(data, x.a);
   OutF(data, x.b);
   OutF(data, x.x);
} @compileerror @"BPolyIn changes the default value of a member of its member i, this is not "

PointersDefaultsUsing_B19 :: (data: *TestData) {
   x: BPoly(f32, 2);
   OutF(data, x.a);
   Out(data, x.c);
} @gputest

PointersDefaultsUsing_B20 :: (data: *TestData) {
   x: BNested2;
   Out(data, x.in.a);
   OutF(data, x.in.b);
   Out(data, x.k.a);
   OutF(data, x.k.b);
} @compileerror @"BOver changes the default value of a member of its member inner, this is no"

PointersDefaultsUsing_B21 :: (data: *TestData) {
   x: BNo;
   Out(data, x.b);
} @gputest

PointersDefaultsUsing_C1 :: (data: *TestData) {
   p := cast(*CDer) data.memory;
   p.pre = 1;
   p.a = 2;
   p.b = 3;
   p.post = 4;
   Out(data, CF(p));
} @gputest

PointersDefaultsUsing_C3 :: (data: *TestData) {
   x: CDer = .{ pre = 1, a = 2, b = 3, post = 4 };
   Out(data, CV(x));
   y: CBase = x;
   Out(data, y.b);
} @compileerror @"struct CDer has no member named a"

PointersDefaultsUsing_C4 :: (data: *TestData) {
   x: CDer;
   x.pre = 1;
   x.a = 2;
   x.b = 3;
   Out(data, CF(*x));
} @compileerror @"taking the address of something in Function storage class is not allowed in"

PointersDefaultsUsing_C5 :: (data: *TestData) {
   p := cast(*CDer) data.memory;
   p.pre = 1;
   p.a = 2;
   p.b = 3;
   q := cast(*CBase) p;
   Out(data, q.a);
   Out(data, q.b);
} @gputest

PointersDefaultsUsing_C6 :: (data: *TestData) {
   p := cast(*CBase) data.memory;
   p.a = 2;
   p.b = 3;
   x: CDerP;
   x.base = p;
   Out(data, CF(x));
} @compileerror @"a cast of CDerP to a pointer is not supported, only a pointer can be cast t"

PointersDefaultsUsing_C7 :: (data: *TestData) {
   x: CH = .{ 5, 9 };
   Out(data, CS(x));
   y: s32 = x;
   Out(data, y);
} @compileerror @"using a CH as a s32 because of an #as member is not supported, only a point"

PointersDefaultsUsing_C8 :: (data: *TestData) {
   x: CH = .{ 5, 9 };
   Out(data, x.h + 1);
} @gputest

PointersDefaultsUsing_D1 :: (data: *TestData) {
   while x := DN(data) {
      Out(data, x);
   }
} @gputest

PointersDefaultsUsing_D2 :: (data: *TestData) {
   while x := DN(data) {
      if x == 2 continue;
      Out(data, x);
   }
   Out(data, 99);
} @gputest

PointersDefaultsUsing_D3 :: (data: *TestData) {
   while x := DN(data) {
      if x == 2 break x;
      Out(data, x);
   }
   Out(data, 99);
} @gputest

PointersDefaultsUsing_D4 :: (data: *TestData) {
   while cond := data.i[0] < 5 {
      data.i[0] += 1;
      Out(data, cond);
   }
} @gputest

PointersDefaultsUsing_D5 :: (data: *TestData) {
   if data.i[2] Out(data, 5);
   if data.i[0] Out(data, 6);
   if data.ints Out(data, 7);
   if !data.ints Out(data, 8);
   if data.f[1] > 0 && data.i[3] Out(data, 9);
} @gputest

PointersDefaultsUsing_D6 :: (data: *TestData) {
   while data.i[5] {
      data.i[5] -= 1;
      Out(data, data.i[5]);
   }
} @gputest

PointersDefaultsUsing_E1 :: (data: *TestData) {
   a: EA;
   b: EB;
   using,only(x) a;
   using,except(x) b;
   Out(data, x);
   Out(data, y);
} @gputest

PointersDefaultsUsing_E2 :: (data: *TestData) {
   a: EA;
   b: EB;
   using,except(x) a;
   using,except(y) b;
   Out(data, x);
   Out(data, y);
} @gputest

PointersDefaultsUsing_E3 :: (data: *TestData) {
   a: EA;
   b: EB;
   using,only(y) a;
   using,only(x) b;
   Out(data, x);
   Out(data, y);
} @gputest

PointersDefaultsUsing_E4 :: (data: *TestData) {
   c: EC;
   Out(data, c.x);
   Out(data, c.y);
   c.x = 50;
   c.y = 60;
   Out(data, c.a.x);
   Out(data, c.a.y);
   Out(data, c.b.x);
   Out(data, c.b.y);
} @gputest

PointersDefaultsUsing_E5 :: (data: *TestData) {
   c: EC;
   using c;
   Out(data, x);
   Out(data, y);
} @gputest

PointersDefaultsUsing_E6 :: (data: *TestData) {
   x := 100;
   {
      a: EA;
      using,except(x) a;
      Out(data, x);
      Out(data, y);
   }
} @gputest

PointersDefaultsUsing_E7 :: (data: *TestData) {
   d: ED;
   Out(data, d.x);
   Out(data, d.y);
} @gputest

PointersDefaultsUsing_E8 :: (data: *TestData) {
   a: EA;
   b: EB;
   using,map(EMap) a;
   Out(data, a_x);
   Out(data, a_y);
} @compileerror @"a_x is a member of EA that is in scope because of using, but it is not a us"

PointersDefaultsUsing_F1 :: (data: *TestData) { x: s32; @workgroup @other
 x = 4; Out(data, x); } @compileerror @"x has 2 notes, a variable that is @workgroup cant have another note"

PointersDefaultsUsing_G1 :: (data: *TestData) {
   arr: [4] EA;
   arr[2].x = 30;
   i := 0;
   using arr[i];
   i = 2;
   Out(data, x);
} @gputest

PointersDefaultsUsing_G2 :: (data: *TestData) {
   p := *data.pairs[1];
   {
      using p;
      p = *data.pairs[2];
      Out(data, a);
   }
} @gputest

PointersDefaultsUsing_G3 :: (data: *TestData) {
   p := *data.pairs[1];
   q := *p.a;
   p = *data.pairs[2];
   Out(data, q.*);
} @gputest

PointersDefaultsUsing_G4 :: (data: *TestData) {
   idx := 1;
   using q := data.pairs[idx];
   idx = 2;
   Out(data, a);
} @gputest

// array literals of pointers

PointersDefaultsUsing_PointerArrayLiteral :: (data: *TestData) {
   a := (*TestPair).[*data.pairs[1], data.pairs + 2, null];
   Out(data, a[0].a);
   Out(data, a[data.i[1]].a);
   Out(data, a[2] == null);
   a[1].a = 77;
   Out(data, data.pairs[2].a);
} @gputest

PointersDefaultsUsing_PointerArrayLiteralUntyped :: (data: *TestData) {
   a: [2] *TestPair = .[data.pairs, data.pairs + 2];
   Out(data, a[1].a);
   a = .[data.pairs + 3, null];
   Out(data, a[0].a);
   Out(data, a[1] == null);
   for a  if it Out(data, it.a);
} @gputest

PointersDefaultsUsing_PointerArrayLiteralNested :: (data: *TestData) {
   a: [2] [2] *s32 = .[.[data.ints, data.ints + 1], .[data.ints + 2, *data.i[5]]];
   Out(data, a[0][1].*);
   Out(data, a[data.i[1]][data.i[1]].*);
   a[1][0].* += 4;
   Out(data, data.ints[2]);
} @gputest

PointersDefaultsUsing_PointerArrayLiteralInStruct :: (data: *TestData) {
   s := PAL.{ k = 3, p = .[data.pairs + 1, data.pairs + 2] };
   Out(data, s.k);
   Out(data, s.p[1].a);
   t := cast(*PAL) data.memory;
   t.* = s;
   Out(data, t.p[0].a);
   t.p = .[null, null]; // the memory is compared, the addresses are not the same on the cpu
} @gputest

PointersDefaultsUsing_PointerArrayLiteralOfNulls :: (data: *TestData) {
   a := (*TestPair).[null, null];
   Out(data, a[0] == null && a[1] == null);
   c := PAL_NULLS;
   Out(data, c[1] == null);
   p := data.pairs;
   p = PAL_NULL;
   Out(data, p == null);
} @gputest

PointersDefaultsUsing_PointerArrayLiteralArgument :: (data: *TestData) {
   Out(data, PALSum(.[data.pairs + 1, data.pairs + 3]));
   p := PALGive(data);
   Out(data, p[1].a);
} @gputest

PointersDefaultsUsing_PointerArrayLiteralLocal :: (data: *TestData) {
   x: s32 = 4;
   a := (*s32).[*x, data.ints];
   Out(data, a[0].*);
} @compileerror @"taking the address of something in Function storage class is not allowed in"
