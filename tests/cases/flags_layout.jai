// the flags of the code nodes, enums, layout of structs

#scope_file

LF2 :: (x: s32) -> s32 { return x * 2; }
LFctx :: (x: s32) -> s32 { return x + 1; }
LU :: (using p: TestPair) -> s32 { return a * 10; }
LUP :: (using p: *TestPair) -> s32 { a += 1; return a * 10; }
LV :: (args: ..s32) -> s32 { r: s32; for args r = r * 10 + it; return r; }
LR :: (x: s32) -> a: s32 = 5, b: s32 = 6 { if x == 1 return 1, 2; if x == 2 return a = 9; if x == 3 return b = 8; return; }
LD :: (x: s32, y: s32 = 4, z := 7) -> s32 { return x * 100 + y * 10 + xx z; }
LBAKE :: #bake_arguments LD(y = 9);
LN :: ($N: s32, x: s32) -> s32 { return N * x; }
LNN :: ($$n: s32, x: s32) -> s32 { #if is_constant(n) return 1000 + x; else return n * x; }
LT :: (a: $T, b: T) -> T { return a * b + a; }
LSP :: struct (N: s64, T: Type) { v: [N] T; k: s32 = 3; }
LOV :: struct { a: u32; #overlay (a) b: f32; c: u32; #overlay (a) d: [2] u16; }
LAL :: struct { a: u8; b: s32 #align 16; c: u8; d: f32; }
LNP :: struct { a: u8; b: s32; c: u16; d: f32; } #no_padding
LNP2 :: struct { a: s32; b: u8; } #no_padding
LEF :: enum_flags u32 { A; B; C; D :: A | C; }
LE8 :: enum u8 { X :: 3; Y; Z :: 200; }
LES :: enum s8 { N :: -3; M; }
lglob: s32 = 5;
#no_reset lglob2: s32 = 7;
LINS :: (c: Code, x: s32) #expand { t := x; #insert c; #insert,scope(c) "Out(data, 3);"; }
LMR :: (x: s32) -> s32 #expand { if x > 3 return x * 2; y := x; y += 1; return y; }
LMD :: (x: s32) #expand { `ldecl := x * 3; defer x_ := x; }
LSIDE :: (p: *s32) -> bool { p.* += 1; return true; }

NF3 :: (k: *s32) -> s32 { k.* += 1; return k.*; }

LSC :: (d: *TestData) -> *void { d.i[0] = 5; return null; }

#scope_export

FlagsLayout_M1 :: (data: *TestData) {
   Out(data, LFctx(data.i[3],, allocator = temp));
} @gputest

FlagsLayout_M2 :: (data: *TestData) {
   Out(data, LU(data.pairs[2]));
   Out(data, LUP(*data.pairs[1]));
   Out(data, data.pairs[1].a);
} @compileerror @"a is a member of TestPair that is in scope because of using, but it is not "

FlagsLayout_M4 :: (data: *TestData) {
   Out(data, LV(1, 2, data.i[3]));
} @compileerror @"a procedure with a variable number of arguments (..T) is not supported in a"

FlagsLayout_M5 :: (data: *TestData) {
   a: [3] s32 = .[1, 2, 3];
   Out(data, LV(..a));
} @compileerror @"the local array a cant be given to a [] parameter of a procedure: an array "

FlagsLayout_M6 :: (data: *TestData) {
   for 0..3 {
      a, b := LR(cast(s32) it);
      Out(data, a);
      Out(data, b);
   }
   c := LR(3);
   Out(data, c);
   LR(2);
   _, d := LR(data.i[1]);
   Out(data, d);
} @gputest

FlagsLayout_M7 :: (data: *TestData) {
   Out(data, LD(1));
   Out(data, LD(z = 2, x = 3));
   Out(data, LBAKE(data.i[2]));
   Out(data, LN(3, data.i[2]));
   Out(data, LNN(3, data.i[2]));
   Out(data, LNN(data.i[4], data.i[2]));
} @gputest

FlagsLayout_M8 :: (data: *TestData) {
   Out(data, LT(data.i[2], 3));
   OutF(data, LT(data.f[3], 2));
   Out(data, LT(data.ubig, 3));
   Out(data, LT(data.l[3], data.l[2]));
   v := LT(f32x2.{1,2}, f32x2.{3,4});
   OutF(data, v.y);
} @gputest

FlagsLayout_M9 :: (data: *TestData) {
   s: LSP(3, s32);
   s.v[data.i[1]] = 4;
   Out(data, s.v[1]);
   Out(data, s.k);
   Out(data, s.N);
   t: LSP(2, f32);
   t.v[1] = 1.5;
   OutF(data, t.v[1]);
   Out(data, size_of(LSP(5, f32)));
} @compileerror @"N is not a member of LSP"

FlagsLayout_M10 :: (data: *TestData) {
   p := cast(*LOV) data.memory;
   p.b = 1.5;
   Out(data, p.a);
   p.c = 7;
   Out(data, cast(s32) p.d[1]);
   Out(data, p.c);
} @compileerror @"LOV.b is an #overlay of another member, the members of a spirv struct cant "

FlagsLayout_M11 :: (data: *TestData) {
   s: LOV;
   s.b = 1.5;
   Out(data, s.a);
   s.c = 8;
   Out(data, s.c);
} @compileerror @"LOV.b is an #overlay of another member, the members of a spirv struct cant "

FlagsLayout_M12 :: (data: *TestData) {
   p := cast(*LAL) data.memory;
   p[1].a = 1;
   p[1].b = 2;
   p[1].c = 3;
   p[1].d = 4;
   Out(data, p[1].b);
   Out(data, size_of(LAL));
   q := p[1];
   p[2] = q;
} @gputest

FlagsLayout_M13 :: (data: *TestData) {
   p := cast(*LNP) data.memory;
   p[1].a = 1;
   p[1].b = 2;
   p[1].c = 3;
   p[1].d = 4;
   Out(data, p[1].b);
   Out(data, size_of(LNP));
   q := p[1];
   p[2] = q;
} @gputest

FlagsLayout_M14 :: (data: *TestData) {
   p := cast(*LNP2) data.memory;
   p[1].a = 1;
   p[1].b = 2;
   p[3].a = -1;
   Out(data, size_of(LNP2));
} @gputest

FlagsLayout_M15 :: (data: *TestData) {
   e := cast(LEF) data.u[3];
   e |= .C;
   Out(data, cast(u32) e);
   e &= ~.A;
   Out(data, cast(u32) e);
   if e & .B Out(data, 1);
   Out(data, cast(u32) LEF.D);
   e ^= .D;
   Out(data, cast(u32) e);
   Out(data, e == .A | .B);
} @gputest

FlagsLayout_M16 :: (data: *TestData) {
   e := cast(LE8) data.ub8[4];
   Out(data, cast(s32) e);
   e = .Z;
   Out(data, cast(s32) e);
   if e == {
      case .X;
      Out(data, 1);
      case .Z;
      Out(data, 2);
   }
   n: LES = .M;
   Out(data, cast(s32) n);
   if n == {
      case .N;
      Out(data, 5);
      #through;
      case .M;
      Out(data, 6);
      #through;
      case;
      Out(data, 7);
   }
   f: LE8;
   Out(data, cast(s32) f);
} @gputest

FlagsLayout_M17 :: (data: *TestData) {
   Out(data, lglob);
} @compileerror @"lglob is a global variable without a note. a global variable has to be @pay"

FlagsLayout_M18 :: (data: *TestData) {
   lglob2 = 5;
} @compileerror @"lglob2 is a global variable without a note. a global variable has to be @pa"

FlagsLayout_M19 :: (data: *TestData) {
   x := 5;
   LINS(#code { Out(data, x); }, data.i[2]);
} @gputest

FlagsLayout_M20 :: (data: *TestData) {
   Out(data, LMR(data.i[5]));
   Out(data, LMR(data.i[2]) + LMR(4));
   LMD(data.i[4]);
   Out(data, ldecl);
} @gputest

FlagsLayout_M21 :: (data: *TestData) {
   Out(data, ifx data.i[0] else data.i[5]);
   Out(data, ifx data.i[3] else data.i[5]);
   Out(data, ifx data.i[3] then data.i[5]);
   Out(data, ifx data.i[0] then data.i[5]);
} @compileerror @"ifx without else is not supported"

FlagsLayout_M22 :: (data: *TestData) {
   x := data.i[1];
   k: s32;
   b := data.yes;
   b &&= LSIDE(*k);
   Out(data, b);
   Out(data, k);
   b ||= LSIDE(*k);
   Out(data, k);
   b = false;
   b ||= LSIDE(*k);
   Out(data, k);
   b = false;
   b &&= LSIDE(*k);
   Out(data, k);
} @compileerror @"operator LOGICAL_AND_ASSIGN is not supported in a shader"

FlagsLayout_M23 :: (data: *TestData) {
   Out(data, !data.i[0]);
   Out(data, !data.i[2]);
   Out(data, !data.pairs);
   Out(data, ~data.i[3]);
} @gputest

FlagsLayout_M24 :: (data: *TestData) {
   a := cast,force(u32) data.f[3];
   Out(data, a);
} @gputest

FlagsLayout_M25 :: (data: *TestData) {
   a := cast,trunc(u8) data.ubig;
   Out(data, cast(s32) a);
   b := cast,no_check(u32) data.n[3];
   Out(data, b);
   c := cast,trunc(s8) data.i[15] << 4;
   Out(data, cast(s32) c);
   d := data.n[2].(f32);
   OutF(data, d);
   e := cast(s64) data.n[2];
   Out(data, e);
   f: u8 = xx,no_check data.ubig;
   Out(data, cast(s32) f);
} @gputest

FlagsLayout_M26 :: (data: *TestData) {
   a, b := 1, 2.5;
   a, b += 3, 1;
   Out(data, a);
   OutF(data, b);
   c:, a = LR(1);
   Out(data, c);
   Out(data, a);
} @compileerror @"PLUS_ASSIGN on more than one value is not supported"

FlagsLayout_M27 :: (data: *TestData) {
   x: s32 = -5;
   y: f32 = -5;
   z: f64 = -5;
   w := -0.0;
   v: s8 = -128;
   u: u64 = 0xFFFF_FFFF_FFFF_FFFF;
   Out(data, x);
   OutF(data, y);
   OutD(data, z);
   OutF(data, 1 / w);
   Out(data, cast(s32) v);
   Out(data, u);
   q: f32 = 0h40490fdb;
   OutF(data, q);
   s: s64 = -0x7FFF_FFFF_FFFF_FFFF;
   Out(data, s);
   t: f64 = 0.1;
   OutD(data, t * 3);
} @gputest

FlagsLayout_M28 :: (data: *TestData) {
   Out(data, cast(s32) #char "a");
   K :: #run LF2(7);
   Out(data, K);
   N :: "abc".count;
   Out(data, N);
} @compileerror @"the jai compiler doesnt give the result of #run to the metaprogram, so it c"

FlagsLayout_M30 :: (data: *TestData) {
   if #compile_time Out(data, 1);
   else Out(data, 2);
} @compileerror @"#compile_time is not supported in a shader"

FlagsLayout_M31 :: (data: *TestData) {
   f := LF2;
   Out(data, f(3));
} @compileerror @"f is a procedure pointer, there are no procedure pointers in spirv. only a "

FlagsLayout_M32 :: (data: *TestData) {
   Loc :: (x: s32) -> s32 {
      return x + 40;
   }
   Out(data, Loc(data.i[2]));
   S :: struct {
      a: s32 = 3;
      F :: (s: S) -> s32 {
         return s.a;
      }
   }
   s: S;
   Out(data, S.F(s));
} @gputest

FlagsLayout_M33 :: (data: *TestData) {
   Rec :: (x: s32) -> s32 {
      if x < 2 return 1;
      return x * #this(x - 1);
   }
   Out(data, Rec(data.i[5]));
} @compileerror @"Rec calls itself (maybe through other procedures). recursion is not allowed"

FlagsLayout_M34 :: (data: *TestData) {
   a: [4] s32;
   #no_abc {
      a[data.i[2]] = 4;
   }
   Out(data, inline LF2(a[2]));
   Out(data, no_inline LF2(3));
} @gputest

FlagsLayout_M35 :: (data: *TestData) {
   for outer: 0..3 for y: 0..3 {
      if y == 2 continue outer;
      if outer == 2 break outer;
      Out(data, outer * 10 + y);
   }
} @gputest

FlagsLayout_M36 :: (data: *TestData) {
   y: s32 = ---;
   y = 3;
   Out(data, y);
   _ := LF2(4);
} @gputest

FlagsLayout_M37 :: (data: *TestData) {
   t := data.ub8[3];
   Out(data, cast(s32) (t + 10));
   s := data.b8[7];
   Out(data, cast(s32) (s * 60));
   u := data.uw16[3];
   Out(data, cast(s32)(u << 15));
   Out(data, cast(s32)(t >> 9));
   Out(data, cast(s32)(t / 7));
   Out(data, cast(s32)(data.b8[0] % 3));
} @gputest

FlagsLayout_M38 :: (data: *TestData) {
   p := data.pairs;
   p.a, p.b = 3, 4.5;
   Out(data, p.a);
   q := *p[1];
   q.a, p.a = p.a, q.a;
   Out(data, q.a);
   Out(data, p.a);
} @gputest

FlagsLayout_M39 :: (data: *TestData) {
   s := "hello";
   Out(data, s.count);
} @compileerror @"STRING has no members in a shader"

FlagsLayout_M40 :: (data: *TestData) {
   assert(data.i[1] == 1);
   Out(data, 1);
} @compileerror @"a procedure with a variable number of arguments (..T) is not supported in a"

FlagsLayout_M41 :: (data: *TestData) {
   x: Any = data.i[1];
   Out(data, 1);
} @compileerror @"a cast from s32 to ANY is not supported"

FlagsLayout_M42 :: (data: *TestData) {
   Out(data, ifx data.i[0] else data.i[5]);
   Out(data, ifx data.i[3] else data.i[5]);
} @compileerror @"ifx without else is not supported"

FlagsLayout_M43 :: (data: *TestData) {
   x := context.thread_index;
   Out(data, x);
} @compileerror @"the context is not supported in a shader"

FlagsLayout_M44 :: (data: *TestData) {
   Out(data, 1,, logger_data = LSC(data));
} @compileerror @"there is no context in a shader, the values given to it after ,, are not ev"
